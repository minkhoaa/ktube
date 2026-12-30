package com.ktuber.mediaengine.upstream

import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.potoken.PoTokenBundle
import java.io.EOFException
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong

internal data class ChunkRequestSpec(
    val url: String,
    val position: Long,
    val length: Long,
    val httpMethod: Int,
    val httpBody: ByteArray?,
    val headers: Map<String, String>,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ChunkRequestSpec) return false
        return url == other.url &&
            position == other.position &&
            length == other.length &&
            httpMethod == other.httpMethod &&
            (httpBody?.contentEquals(other.httpBody ?: return false) ?: (other.httpBody == null)) &&
            headers == other.headers
    }

    override fun hashCode(): Int {
        var result = url.hashCode()
        result = 31 * result + position.hashCode()
        result = 31 * result + length.hashCode()
        result = 31 * result + httpMethod
        result = 31 * result + (httpBody?.contentHashCode() ?: 0)
        result = 31 * result + headers.hashCode()
        return result
    }
}

internal class RangeSatisfiabilityException(
    message: String,
    cause: Throwable? = null,
    val resourceLength: Long? = null,
) : IOException(message, cause)

internal interface ChunkUpstream {
    @Throws(IOException::class)
    fun open(spec: ChunkRequestSpec): Long

    @Throws(IOException::class)
    fun read(buffer: ByteArray, offset: Int, length: Int): Int

    val currentUrl: String?

    val responseHeaders: Map<String, List<String>>

    @Throws(IOException::class)
    fun close()
}

internal class RangeChunkEngine(
    private val upstream: ChunkUpstream,
    private val poTokenSupplier: () -> String? = { null },
    private val requestCounter: AtomicLong,
    initialChunkBytes: Long = DEFAULT_INITIAL_CHUNK_BYTES,
    subsequentChunkBytes: Long = DEFAULT_SUBSEQUENT_CHUNK_BYTES,
    private val usePostBody: Boolean = false,
    private val poTokenBundleSupplier: (() -> PoTokenBundle?)? = null,
    private val expectedVisitorData: String? = null,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
    private val redirectCache: RedirectUrlCache? = null,
    private val injectPoToken: Boolean = true,
) {
    val effectiveInitialChunkBytes: Long = initialChunkBytes.coerceIn(MIN_CHUNK_BYTES, MAX_SAFE_CHUNK_BYTES)
    val effectiveSubsequentChunkBytes: Long = subsequentChunkBytes.coerceIn(MIN_CHUNK_BYTES, MAX_SAFE_CHUNK_BYTES)

    private var isOpen = false
    private var passthrough = false
    private var upstreamCleanupRequired = false
    @Volatile private var aborted = false
    private val closeLock = Any()
    @Volatile private var activeOpThread: Thread? = null
    private var inflightOps = 0
    private var originalSpec: ChunkRequestSpec? = null
    private var originalUrlHasPot = false
    private var singleBoundedRequest = false
    private var sessionRedirectedBaseUrl: String? = null
    private var redirectCacheKey: String? = null
    private var sessionVisitorData: String? = null
    private var currentPosition = 0L
    private var resourceLength: Long? = null
    private var redirectEpoch = 0L
    private var pendingRedirect: String? = null
    private var callerEndExclusive = LENGTH_UNSET
    private var chunkIndex = 0
    private var currentChunkRequestedBytes = 0L
    private var currentChunkUpstreamLength = LENGTH_UNSET
    private var currentChunkBytesRead = 0L
    private var currentChunkUpstreamOpened = false
    private var lastResponseHeaders: Map<String, List<String>> = emptyMap()
    private var reachedEof = false

    @Throws(IOException::class)
    fun open(spec: ChunkRequestSpec): Long {
        close()
        synchronized(closeLock) {
            aborted = false
            activeOpThread = Thread.currentThread()
            inflightOps++
        }
        try {
            return openInternal(spec)
        } finally {
            synchronized(closeLock) {
                inflightOps = (inflightOps - 1).coerceAtLeast(0)
                if (inflightOps == 0) activeOpThread = null
            }
        }
    }

    @Throws(IOException::class)
    private fun openInternal(spec: ChunkRequestSpec): Long {
        if (aborted) {
            Thread.interrupted()
            throw java.io.InterruptedIOException("RangeChunkEngine aborted")
        }

        if (!YouTubeUrlRewriter.supportsQueryRanges(spec.url) || spec.httpMethod != HTTP_METHOD_GET) {
            passthrough = true
            isOpen = true
            upstreamCleanupRequired = true
            return try {
                val len = upstream.open(spec)
                lastResponseHeaders = upstream.responseHeaders
                len
            } catch (t: Throwable) {
                closeUpstreamAndResetState(primaryFailure = t)
                throw t
            }
        }

        if (spec.position < 0L) {
            throw IOException("Invalid negative DataSpec position: ${spec.position}")
        }
        if (spec.length < 0L && spec.length != LENGTH_UNSET) {
            throw IOException("Invalid DataSpec length: ${spec.length}")
        }

        passthrough = false
        originalSpec = spec
        originalUrlHasPot = YouTubeUrlRewriter.hasNonEmptyQueryParam(spec.url, "pot")
        singleBoundedRequest = spec.length != LENGTH_UNSET && spec.length <= SINGLE_REQUEST_MAX_BYTES
        redirectCacheKey = redirectCache?.let { redirectBaseUrl(spec.url) }
        redirectEpoch = redirectCache?.currentNetworkEpoch?.invoke() ?: 0L
        sessionRedirectedBaseUrl = redirectCacheKey?.let { redirectCache?.get(it, redirectEpoch) }
        sessionVisitorData = null
        currentPosition = spec.position
        chunkIndex = 0
        currentChunkRequestedBytes = 0L
        currentChunkUpstreamLength = LENGTH_UNSET
        currentChunkBytesRead = 0L
        currentChunkUpstreamOpened = false
        lastResponseHeaders = emptyMap()
        reachedEof = false

        val clen = YouTubeUrlRewriter.extractContentLength(spec.url)
        resourceLength = clen
        if (clen != null && spec.position > clen) {
            resetLocalState()
            throw RangeSatisfiabilityException("Read position exceeds resource length")
        }
        if (spec.length == 0L) {
            isOpen = true
            reachedEof = true
            return 0L
        }

        callerEndExclusive = when {
            spec.length != LENGTH_UNSET -> {
                val requestedEnd = addClampingOverflow(spec.position, spec.length)
                if (clen != null) minOf(requestedEnd, clen) else requestedEnd
            }
            clen != null -> clen
            else -> LENGTH_UNSET
        }

        if (callerEndExclusive != LENGTH_UNSET && currentPosition >= callerEndExclusive) {
            isOpen = true
            reachedEof = true
            return 0L
        }

        isOpen = true
        val openedBytes = try {
            openNextChunk()
        } catch (t: Throwable) {
            closeUpstreamAndResetState(primaryFailure = t)
            throw t
        }

        if (!openedBytes.opened) {
            return 0L
        }

        return when {
            spec.length != LENGTH_UNSET -> spec.length
            callerEndExclusive != LENGTH_UNSET -> (callerEndExclusive - spec.position).coerceAtLeast(0L)
            else -> LENGTH_UNSET
        }
    }

    @Throws(IOException::class)
    fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        synchronized(closeLock) {
            if (aborted) throw java.io.InterruptedIOException("RangeChunkEngine aborted")
            if (!isOpen) throw IOException("RangeChunkEngine is not open")
            activeOpThread = Thread.currentThread()
            inflightOps++
        }
        try {
            return readInternal(buffer, offset, length)
        } finally {
            synchronized(closeLock) {
                inflightOps = (inflightOps - 1).coerceAtLeast(0)
                if (inflightOps == 0) activeOpThread = null
            }
        }
    }

    @Throws(IOException::class)
    private fun readInternal(buffer: ByteArray, offset: Int, length: Int): Int {
        if (aborted) throw java.io.InterruptedIOException("RangeChunkEngine aborted")
        if (passthrough) {
            return upstream.read(buffer, offset, length)
        }
        if (reachedEof) {
            return RESULT_END_OF_INPUT
        }

        while (true) {
            if (aborted) throw java.io.InterruptedIOException("RangeChunkEngine aborted")
            if (!currentChunkUpstreamOpened) {
                val result = openNextChunk()
                if (!result.opened) {
                    return RESULT_END_OF_INPUT
                }
            }

            val remainingInChunk = currentChunkRequestedBytes - currentChunkBytesRead
            if (remainingInChunk <= 0L) {
                closeCurrentChunkOnly()
                continue
            }

            val toRead = minOf(length.toLong(), remainingInChunk).toInt()
            val bytesRead = try {
                upstream.read(buffer, offset, toRead)
            } catch (e: IOException) {
                if (aborted) {
                    Thread.interrupted()
                    throw if (e is java.io.InterruptedIOException) e
                    else java.io.InterruptedIOException("RangeChunkEngine aborted").apply { initCause(e) }
                }
                discardRedirect()
                throw e
            }
            if (aborted) {
                Thread.interrupted()
                throw java.io.InterruptedIOException("RangeChunkEngine aborted")
            }

            if (bytesRead > 0) {
                currentPosition += bytesRead.toLong()
                currentChunkBytesRead += bytesRead.toLong()
                if (currentChunkBytesRead == currentChunkRequestedBytes) {
                    pendingRedirect?.let { target ->
                        sessionRedirectedBaseUrl = target
                        redirectCacheKey?.let { redirectCache?.put(it, target, redirectEpoch) }
                        pendingRedirect = null
                    }
                }

                if (callerEndExclusive != LENGTH_UNSET && currentPosition >= callerEndExclusive) {
                    closeCurrentChunkOnly()
                    reachedEof = true
                } else if (currentChunkBytesRead >= currentChunkRequestedBytes) {
                    closeCurrentChunkOnly()
                }
                return bytesRead
            }

            val expectedUpstreamLen = currentChunkUpstreamLength
            val bytesReadThisChunk = currentChunkBytesRead
            val requestedThisChunk = currentChunkRequestedBytes
            closeCurrentChunkOnly()
            if (bytesReadThisChunk == 0L) discardRedirect()
            if (expectedUpstreamLen != LENGTH_UNSET && bytesReadThisChunk < expectedUpstreamLen) {
                discardRedirect()
                throw EOFException(
                    "Premature EOF inside chunk: read $bytesReadThisChunk of $expectedUpstreamLen promised bytes",
                )
            }
            val wasShortChunk = bytesReadThisChunk < requestedThisChunk
            if (wasShortChunk) {
                if (resourceLength != null && currentPosition < resourceLength!!) {
                    discardRedirect()
                    throw EOFException("Early end of known-length resource")
                }
                reachedEof = true
                return RESULT_END_OF_INPUT
            }
        }
    }

    val currentUrl: String?
        get() = if (!isOpen) null else upstream.currentUrl ?: sessionRedirectedBaseUrl ?: originalSpec?.url

    val responseHeaders: Map<String, List<String>>
        get() = if (!isOpen) {
            emptyMap()
        } else {
            val live = upstream.responseHeaders
            if (live.isNotEmpty()) live else lastResponseHeaders
        }

    @Throws(IOException::class)
    fun close() {
        val otherThread: Thread?
        val shouldAbortUpstreamNow: Boolean
        synchronized(closeLock) {
            aborted = true
            otherThread = activeOpThread?.takeIf { it !== Thread.currentThread() }
            shouldAbortUpstreamNow = otherThread != null
        }
        if (shouldAbortUpstreamNow) {
            runCatching { upstream.close() }
            otherThread?.interrupt()
            return
        }
        var thrown: IOException? = null
        try {
            if (aborted) Thread.interrupted()
            if (upstreamCleanupRequired || passthrough || currentChunkUpstreamOpened) {
                upstreamCleanupRequired = false
                currentChunkUpstreamOpened = false
                upstream.close()
            }
        } catch (e: IOException) {
            thrown = e
        } finally {
            resetLocalState()
            synchronized(closeLock) {
                aborted = false
            }
        }
        if (thrown != null) throw thrown
    }

    private fun closeUpstreamAndResetState(primaryFailure: Throwable) {
        try {
            if (upstreamCleanupRequired || passthrough || currentChunkUpstreamOpened) {
                upstreamCleanupRequired = false
                currentChunkUpstreamOpened = false
                upstream.close()
            }
        } catch (cleanupFailure: Throwable) {
            if (cleanupFailure !== primaryFailure) {
                primaryFailure.addSuppressed(cleanupFailure)
            }
        } finally {
            resetLocalState()
        }
    }

    private fun resetLocalState() {
        isOpen = false
        passthrough = false
        upstreamCleanupRequired = false
        originalSpec = null
        originalUrlHasPot = false
        singleBoundedRequest = false
        sessionRedirectedBaseUrl = null
        redirectCacheKey = null
        pendingRedirect = null
        resourceLength = null
        sessionVisitorData = null
        currentPosition = 0L
        callerEndExclusive = LENGTH_UNSET
        chunkIndex = 0
        currentChunkRequestedBytes = 0L
        currentChunkUpstreamLength = LENGTH_UNSET
        currentChunkBytesRead = 0L
        currentChunkUpstreamOpened = false
        lastResponseHeaders = emptyMap()
        reachedEof = false
    }

    private data class ChunkOpenOutcome(
        val opened: Boolean,
        val upstreamLength: Long,
    )

    @Throws(IOException::class)
    private fun openNextChunk(): ChunkOpenOutcome {
        closeCurrentChunkOnly()

        val spec = originalSpec ?: run {
            reachedEof = true
            return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
        }

        if (callerEndExclusive != LENGTH_UNSET && currentPosition >= callerEndExclusive) {
            reachedEof = true
            return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
        }

        val desiredBytes = if (singleBoundedRequest && callerEndExclusive != LENGTH_UNSET) {
            callerEndExclusive - currentPosition
        } else {
            val chunkBudget = if (chunkIndex == 0) effectiveInitialChunkBytes else effectiveSubsequentChunkBytes
            if (callerEndExclusive != LENGTH_UNSET) {
                minOf(chunkBudget, callerEndExclusive - currentPosition)
            } else {
                chunkBudget
            }
        }
        if (desiredBytes <= 0L) {
            reachedEof = true
            return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
        }

        val rangeStart = currentPosition
        if (desiredBytes > Long.MAX_VALUE - rangeStart) throw IOException("Range end overflow")
        val rangeEnd = rangeStart + desiredBytes - 1L
        val currentCacheEpoch = redirectCache?.currentNetworkEpoch?.invoke() ?: redirectEpoch
        if (redirectCache != null && redirectEpoch != currentCacheEpoch) {
            sessionRedirectedBaseUrl = null
            redirectEpoch = currentCacheEpoch
        }
        var effectiveRewrittenUrl: String
        var upstreamLen: Long
        while (true) {
            if (aborted) throw java.io.InterruptedIOException("RangeChunkEngine aborted")
            val edge = sessionRedirectedBaseUrl
            effectiveRewrittenUrl = buildRewrittenChunkUrl(edge ?: spec.url, spec, rangeStart, rangeEnd)
            try {
                upstreamCleanupRequired = true
                val opened = upstream.open(buildUpstreamSpec(spec, effectiveRewrittenUrl))
                if (aborted) throw java.io.InterruptedIOException("RangeChunkEngine aborted")
                upstreamLen = validateResponse(opened, rangeStart, rangeEnd)
                if (upstreamLen != 0L) break
                if (edge != null) throw EOFException("Empty edge response")
                safeCloseUpstreamQuietly()
                reachedEof = true
                return ChunkOpenOutcome(false, 0L)
            } catch (error: Throwable) {
                safeCloseUpstreamQuietly(error)
                if (aborted) {
                    Thread.interrupted()
                    throw if (error is java.io.InterruptedIOException) error
                    else java.io.InterruptedIOException("RangeChunkEngine aborted").apply { initCause(error) }
                }
                if (error is IOException && edge != null) {
                    discardRedirect()
                    continue
                }
                if (error is RangeSatisfiabilityException && resourceLength == null &&
                    (error.resourceLength == rangeStart || (error.resourceLength == null &&
                        chunkIndex > 0 && callerEndExclusive == LENGTH_UNSET))
                ) {
                    reachedEof = true
                    return ChunkOpenOutcome(false, 0L)
                }
                throw error
            }
        }

        val resolvedUpstreamUrl = upstream.currentUrl
        if (!resolvedUpstreamUrl.isNullOrBlank() &&
            resolvedUpstreamUrl != effectiveRewrittenUrl &&
            YouTubeUrlRewriter.isGoogleVideoPlaybackUrl(resolvedUpstreamUrl) &&
            !YouTubeUrlRewriter.isSabrPlaybackUrl(resolvedUpstreamUrl)
        ) {
            val redirectedBase = redirectBaseUrl(resolvedUpstreamUrl)
            if (redirectedBase != redirectBaseUrl(effectiveRewrittenUrl)) {
                pendingRedirect = redirectedBase
            }
        }

        val liveHeaders = upstream.responseHeaders
        if (liveHeaders.isNotEmpty()) {
            lastResponseHeaders = liveHeaders
        }

        if (upstreamLen != LENGTH_UNSET && upstreamLen < desiredBytes) {
            val inferredEnd = addClampingOverflow(rangeStart, upstreamLen)
            callerEndExclusive = if (callerEndExclusive == LENGTH_UNSET) {
                inferredEnd
            } else {
                minOf(callerEndExclusive, inferredEnd)
            }
            currentChunkRequestedBytes = upstreamLen
        } else {
            currentChunkRequestedBytes = desiredBytes
        }
        currentChunkUpstreamLength = upstreamLen
        currentChunkBytesRead = 0L
        currentChunkUpstreamOpened = true
        chunkIndex++
        return ChunkOpenOutcome(opened = true, upstreamLength = upstreamLen)
    }

    private fun validateResponse(opened: Long, start: Long, end: Long): Long {
        fun header(name: String): String? {
            val values = upstream.responseHeaders.entries.filter { it.key.equals(name, true) }
                .flatMap { it.value }.map { it.trim() }.distinct()
            if (values.size > 1) throw IOException("Conflicting $name")
            return values.firstOrNull()
        }
        fun number(value: String): Long = value.toLongOrNull()?.takeIf { it >= 0 }
            ?: throw IOException("Invalid range response number")
        var length = opened
        fun reconcile(bytes: Long) {
            if (length != LENGTH_UNSET && length != bytes) throw IOException("Conflicting response length")
            length = bytes
        }
        header("Content-Length")?.let { reconcile(number(it)) }
        var total = resourceLength
        header("Content-Range")?.let { raw ->
            val match = CONTENT_RANGE.matchEntire(raw) ?: throw IOException("Invalid Content-Range")
            val (from, to, size) = match.destructured
            val last = number(to)
            if (number(from) != start || last !in start..end) throw IOException("Incorrect range coordinates")
            reconcile(last - start + 1)
            if (size != "*") {
                val reported = number(size)
                if (last >= reported || (total != null && total != reported)) throw IOException("Resource length mismatch")
                total = reported
            }
        }
        val requested = end - start + 1
        if (length > requested || length < LENGTH_UNSET) throw IOException("Response exceeds requested range")
        total?.let { known ->
            if (length != LENGTH_UNSET && length < minOf(requested, known - start)) {
                throw EOFException("Short range before resource end")
            }
            resourceLength = known
            callerEndExclusive = if (callerEndExclusive == LENGTH_UNSET) known else minOf(known, callerEndExclusive)
        }
        return length
    }

    private fun redirectBaseUrl(url: String): String {
        val base = YouTubeUrlRewriter.stripQueryParam(YouTubeUrlRewriter.stripQueryParam(url, "range"), "rn")
        return if (originalUrlHasPot) base else YouTubeUrlRewriter.stripQueryParam(base, "pot")
    }

    private fun discardRedirect() {
        val target = sessionRedirectedBaseUrl ?: return
        redirectCacheKey?.let { redirectCache?.remove(it, target, redirectEpoch) }
        sessionRedirectedBaseUrl = null
    }

    private fun buildUpstreamSpec(spec: ChunkRequestSpec, rewrittenUrl: String): ChunkRequestSpec {
        val cleanedHeaders = LinkedHashMap<String, String>(spec.headers.size + 1)
        var hasContentType = false
        for ((k, v) in spec.headers) {
            if (k.equals("Range", ignoreCase = true)) continue
            if (k.equals("Content-Type", ignoreCase = true)) hasContentType = true
            cleanedHeaders[k] = v
        }

        val finalMethod: Int
        val finalBody: ByteArray?
        if (usePostBody && spec.httpMethod == HTTP_METHOD_GET) {
            finalMethod = HTTP_METHOD_POST
            finalBody = POST_BODY_X0.copyOf()
            if (!hasContentType) {
                cleanedHeaders["Content-Type"] = "application/octet-stream"
            }
        } else {
            finalMethod = spec.httpMethod
            finalBody = spec.httpBody
        }

        return ChunkRequestSpec(
            url = rewrittenUrl,
            position = 0L,
            length = LENGTH_UNSET,
            httpMethod = finalMethod,
            httpBody = finalBody,
            headers = cleanedHeaders,
        )
    }

    private fun buildRewrittenChunkUrl(
        baseUrl: String,
        originalSpec: ChunkRequestSpec,
        rangeStart: Long,
        rangeEnd: Long,
    ): String {
        val rn = requestCounter.incrementAndGet()
        val poToken = resolveValidPoToken(
            baseUrl = baseUrl,
            originalUrl = originalSpec.url,
            headers = originalSpec.headers,
        )
        return YouTubeUrlRewriter.rewritePlaybackUrl(
            url = baseUrl,
            rangeStart = rangeStart,
            rangeEnd = rangeEnd,
            requestNumber = rn,
            poToken = poToken,
        )
    }

    private fun resolveValidPoToken(
        baseUrl: String,
        originalUrl: String,
        headers: Map<String, String>,
    ): String? {
        if (!injectPoToken) return null
        val baseUrlVd = YouTubeUrlRewriter.extractVisitorData(baseUrl)
        val originalUrlVd = if (originalUrl == baseUrl) {
            baseUrlVd
        } else {
            YouTubeUrlRewriter.extractVisitorData(originalUrl)
        }
        val headerVd = headers.entries.firstOrNull { (k, _) ->
            k.equals("X-Goog-Visitor-Id", ignoreCase = true)
        }?.value?.takeIf { it.isNotBlank() }
        val explicitVd = expectedVisitorData?.takeIf { it.isNotBlank() }

        val bundleSupplier = poTokenBundleSupplier
        if (bundleSupplier != null) {
            val bundle = bundleSupplier.invoke() ?: return null
            if (bundle.expiresAtMs <= clockMs()) return null
            if (bundle.visitorData.isBlank()) return null
            if (!BotGuardChallengeParser.isPlausiblePoToken(bundle.poToken)) return null

            if (baseUrlVd != null && !YouTubeUrlRewriter.visitorDataMatches(baseUrlVd, bundle.visitorData)) {
                return null
            }
            if (originalUrlVd != null && !YouTubeUrlRewriter.visitorDataMatches(originalUrlVd, bundle.visitorData)) {
                return null
            }
            if (explicitVd != null && !YouTubeUrlRewriter.visitorDataMatches(explicitVd, bundle.visitorData)) {
                return null
            }
            if (headerVd != null && !YouTubeUrlRewriter.visitorDataMatches(headerVd, bundle.visitorData)) {
                return null
            }
            val pinnedVd = sessionVisitorData
            if (pinnedVd != null && !YouTubeUrlRewriter.visitorDataMatches(pinnedVd, bundle.visitorData)) {
                return null
            }
            if (sessionVisitorData == null) {
                sessionVisitorData = baseUrlVd ?: originalUrlVd ?: explicitVd ?: headerVd ?: bundle.visitorData
            }
            return bundle.poToken.trim()
        }

        val rawToken = poTokenSupplier()?.takeIf { it.isNotBlank() } ?: return null
        if (baseUrlVd != null || originalUrlVd != null || explicitVd != null || headerVd != null) {
            return null
        }
        return rawToken.trim()
    }

    private fun addClampingOverflow(first: Long, second: Long): Long {
        return if (second > Long.MAX_VALUE - first) Long.MAX_VALUE else first + second
    }

    @Throws(IOException::class)
    private fun closeCurrentChunkOnly() {
        if (!upstreamCleanupRequired && !currentChunkUpstreamOpened) return
        upstreamCleanupRequired = false
        currentChunkUpstreamOpened = false
        currentChunkUpstreamLength = LENGTH_UNSET
        upstream.close()
    }

    private fun safeCloseUpstreamQuietly(primaryFailure: Throwable? = null) {
        if (!upstreamCleanupRequired && !currentChunkUpstreamOpened) return
        upstreamCleanupRequired = false
        currentChunkUpstreamOpened = false
        currentChunkUpstreamLength = LENGTH_UNSET
        try {
            upstream.close()
        } catch (cleanupFailure: Throwable) {
            if (primaryFailure != null && cleanupFailure !== primaryFailure) {
                primaryFailure.addSuppressed(cleanupFailure)
            }
        }
    }

    companion object {
        private val CONTENT_RANGE = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE)
        const val DEFAULT_INITIAL_CHUNK_BYTES: Long = 256L * 1024L
        const val DEFAULT_SUBSEQUENT_CHUNK_BYTES: Long = 2L * 1024L * 1024L
        const val SINGLE_REQUEST_MAX_BYTES: Long = 4L * 1024L * 1024L
        const val MIN_CHUNK_BYTES: Long = 16L * 1024L
        const val MAX_SAFE_CHUNK_BYTES: Long = 8L * 1024L * 1024L

        const val LENGTH_UNSET: Long = -1L
        const val RESULT_END_OF_INPUT: Int = -1
        const val HTTP_METHOD_GET: Int = 1
        const val HTTP_METHOD_POST: Int = 2

        val POST_BODY_X0: ByteArray = byteArrayOf(120, 0)
    }
}
