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

/**
 * Pure-JVM bounded-range chunking engine modeled after PureTuber's `YTDSResolver`
 * plus open-ended request splitting:
 * - Never sends an HTTP `Range:` header or open-ended `Range: bytes=0-` to GGC.
 * - Never exceeds [MAX_SAFE_CHUNK_BYTES] (8 MiB, strictly below YouTube GGC's ~10 MiB throttle cliff).
 * - Bounded DASH segments (`spec.length != LENGTH_UNSET && spec.length <= 4 MiB`) are sent in ONE
 *   single `&range=` request without splitting at 256 KiB (saving +1-2 RTTs per DASH segment!).
 * - Open-ended (`LENGTH_UNSET`) or `> 4 MiB` requests ramp up: `initialChunkBytes` (default 256 KiB),
 *   then `subsequentChunkBytes` (default 2 MiB).
 * - Reuses 302 targets within a session and, when supplied a factory cache, across `open()` calls.
 *   Fails back to the signed origin URL if a redirect target cannot serve the requested range.
 * - Rewrites range into `&range=start-end&rn=N` and injects `&pot=<poToken>` ONLY when valid and
 *   consistent with URL/session `visitorData`.
 * - Optional `usePostBody = true` sends `POST` with `byteArrayOf(120, 0)` (`x\0`) and `Content-Type: application/octet-stream`.
 */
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
) {
    val effectiveInitialChunkBytes: Long = initialChunkBytes.coerceIn(MIN_CHUNK_BYTES, MAX_SAFE_CHUNK_BYTES)
    val effectiveSubsequentChunkBytes: Long = subsequentChunkBytes.coerceIn(MIN_CHUNK_BYTES, MAX_SAFE_CHUNK_BYTES)

    private var isOpen = false
    private var passthrough = false
    private var originalSpec: ChunkRequestSpec? = null
    private var originalUrlHasPot = false
    private var singleBoundedRequest = false
    private var sessionRedirectedBaseUrl: String? = null
    private var redirectCacheKey: String? = null
    private var sessionVisitorData: String? = null
    private var currentPosition = 0L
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
        // Ensure clean state if open() is called back-to-back without close().
        close()

        if (!YouTubeUrlRewriter.isGoogleVideoPlaybackUrl(spec.url) ||
            spec.httpMethod != HTTP_METHOD_GET ||
            YouTubeUrlRewriter.isSabrPlaybackUrl(spec.url)
        ) {
            passthrough = true
            isOpen = true
            return try {
                val len = upstream.open(spec)
                lastResponseHeaders = upstream.responseHeaders
                len
            } catch (e: IOException) {
                isOpen = false
                passthrough = false
                lastResponseHeaders = emptyMap()
                throw e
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
        // Scope reuse to the signed origin, so a refreshed manifest cannot inherit an old edge.
        redirectCacheKey = redirectCache?.let { redirectBaseUrl(spec.url) }
        sessionRedirectedBaseUrl = redirectCacheKey?.let { redirectCache?.get(it) }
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
        if (spec.length == 0L) {
            isOpen = true
            reachedEof = true
            return 0L
        }

        callerEndExclusive = when {
            spec.length != LENGTH_UNSET -> {
                val requestedEnd = safeAdd(spec.position, spec.length)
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
        } catch (e: IOException) {
            close()
            throw e
        }

        if (!openedBytes.opened) {
            return 0L
        }

        return when {
            callerEndExclusive != LENGTH_UNSET -> (callerEndExclusive - spec.position).coerceAtLeast(0L)
            else -> LENGTH_UNSET
        }
    }

    @Throws(IOException::class)
    fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (!isOpen) {
            throw IOException("RangeChunkEngine is not open")
        }
        if (passthrough) {
            return upstream.read(buffer, offset, length)
        }
        if (reachedEof) {
            return RESULT_END_OF_INPUT
        }

        while (true) {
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
                discardRedirect()
                throw e
            }

            if (bytesRead > 0) {
                currentPosition += bytesRead.toLong()
                currentChunkBytesRead += bytesRead.toLong()

                if (callerEndExclusive != LENGTH_UNSET && currentPosition >= callerEndExclusive) {
                    closeCurrentChunkOnly()
                    reachedEof = true
                } else if (currentChunkBytesRead >= currentChunkRequestedBytes) {
                    // Close current chunk cleanly; next chunk opens lazily only if caller reads further.
                    closeCurrentChunkOnly()
                }
                return bytesRead
            }

            // Upstream returned RESULT_END_OF_INPUT (-1)
            val expectedUpstreamLen = currentChunkUpstreamLength
            val bytesReadThisChunk = currentChunkBytesRead
            val requestedThisChunk = currentChunkRequestedBytes
            closeCurrentChunkOnly()
            if (bytesReadThisChunk == 0L) discardRedirect()
            if (expectedUpstreamLen != LENGTH_UNSET && bytesReadThisChunk < expectedUpstreamLen) {
                discardRedirect()
                // Server promised Content-Length = expectedUpstreamLen but stream truncated mid-chunk.
                // Surface EOFException instead of silently caching a corrupted/partial stream.
                throw EOFException(
                    "Premature EOF inside chunk: read $bytesReadThisChunk of $expectedUpstreamLen promised bytes",
                )
            }
            val wasShortChunk = bytesReadThisChunk < requestedThisChunk
            if (wasShortChunk) {
                reachedEof = true
                return RESULT_END_OF_INPUT
            }
            // Exact chunk boundary reached; loop to open the subsequent chunk.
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
        var thrown: IOException? = null
        try {
            if (passthrough || currentChunkUpstreamOpened) {
                upstream.close()
            }
        } catch (e: IOException) {
            thrown = e
        } finally {
            isOpen = false
            passthrough = false
            originalSpec = null
            originalUrlHasPot = false
            singleBoundedRequest = false
            sessionRedirectedBaseUrl = null
            redirectCacheKey = null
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
        if (thrown != null) throw thrown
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
            // Bounded DASH segment <= 4 MiB (well below GGC's ~10 MiB throttle cliff):
            // fetch the entire segment in ONE single &range= request instead of splitting at 256 KiB.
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
        val rangeEnd = rangeStart + desiredBytes - 1L
        val initialUsingRedirect = sessionRedirectedBaseUrl != null
        val initialBaseUrl = sessionRedirectedBaseUrl ?: spec.url

        var effectiveRewrittenUrl = buildRewrittenChunkUrl(
            baseUrl = initialBaseUrl,
            originalSpec = spec,
            rangeStart = rangeStart,
            rangeEnd = rangeEnd,
        )
        val initialUpstreamSpec = buildUpstreamSpec(spec, effectiveRewrittenUrl)

        var shouldFallbackToOrigin = false
        var upstreamLen = LENGTH_UNSET
        try {
            upstreamLen = upstream.open(initialUpstreamSpec)
            if (upstreamLen == 0L) {
                safeCloseUpstreamQuietly()
                if (initialUsingRedirect) {
                    // Let the origin confirm EOF rather than trusting an empty cached edge response.
                    shouldFallbackToOrigin = true
                } else {
                    reachedEof = true
                    return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
                }
            }
        } catch (rse: RangeSatisfiabilityException) {
            safeCloseUpstreamQuietly()
            if (initialUsingRedirect) {
                // A cached edge can reject a new range even while the origin can still serve it.
                shouldFallbackToOrigin = true
            } else if (chunkIndex > 0 && callerEndExclusive == LENGTH_UNSET) {
                // Continuation past unknown-length EOF (HTTP 416 / POSITION_OUT_OF_RANGE).
                reachedEof = true
                return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
            } else {
                throw rse
            }
        } catch (e: IOException) {
            safeCloseUpstreamQuietly()
            if (!initialUsingRedirect) {
                throw e
            }
            shouldFallbackToOrigin = true
        }

        if (shouldFallbackToOrigin) {
            // Cached 302 redirect target failed -> drop it and fall back cleanly to originalSpec.url.
            discardRedirect()
            effectiveRewrittenUrl = buildRewrittenChunkUrl(
                baseUrl = spec.url,
                originalSpec = spec,
                rangeStart = rangeStart,
                rangeEnd = rangeEnd,
            )
            val fallbackUpstreamSpec = buildUpstreamSpec(spec, effectiveRewrittenUrl)
            upstreamLen = try {
                upstream.open(fallbackUpstreamSpec)
            } catch (rse2: RangeSatisfiabilityException) {
                safeCloseUpstreamQuietly()
                if (chunkIndex > 0 && callerEndExclusive == LENGTH_UNSET) {
                    reachedEof = true
                    return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
                }
                throw rse2
            } catch (e2: IOException) {
                safeCloseUpstreamQuietly()
                throw e2
            }
            if (upstreamLen == 0L) {
                safeCloseUpstreamQuietly()
                reachedEof = true
                return ChunkOpenOutcome(opened = false, upstreamLength = 0L)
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
                sessionRedirectedBaseUrl = redirectedBase
                redirectCacheKey?.let { redirectCache?.put(it, redirectedBase) }
            }
        }

        val liveHeaders = upstream.responseHeaders
        if (liveHeaders.isNotEmpty()) {
            lastResponseHeaders = liveHeaders
        }

        if (upstreamLen != LENGTH_UNSET && upstreamLen < desiredBytes) {
            // Server returned fewer bytes than requested -> definitive EOF at rangeStart + upstreamLen.
            val inferredEnd = safeAdd(rangeStart, upstreamLen)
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

    private fun redirectBaseUrl(url: String): String {
        val base = YouTubeUrlRewriter.stripQueryParam(YouTubeUrlRewriter.stripQueryParam(url, "range"), "rn")
        // Strip echoed client tokens; keep server-provided ones scoped to their signed origin.
        return if (originalUrlHasPot) base else YouTubeUrlRewriter.stripQueryParam(base, "pot")
    }

    private fun discardRedirect() {
        val target = sessionRedirectedBaseUrl ?: return
        redirectCacheKey?.let { redirectCache?.remove(it, target) }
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

        // Legacy raw-token supplier path (without bundle visitorData metadata).
        val rawToken = poTokenSupplier()?.takeIf { it.isNotBlank() } ?: return null
        if (baseUrlVd != null || originalUrlVd != null || explicitVd != null || headerVd != null) {
            // Do not blindly inject a raw token when URL/session declares a specific visitorData.
            return null
        }
        return rawToken.trim()
    }

    private fun safeAdd(a: Long, b: Long): Long {
        return if (b > Long.MAX_VALUE - a) Long.MAX_VALUE else a + b
    }

    @Throws(IOException::class)
    private fun closeCurrentChunkOnly() {
        if (!currentChunkUpstreamOpened) return
        currentChunkUpstreamOpened = false
        currentChunkUpstreamLength = LENGTH_UNSET
        upstream.close()
    }

    private fun safeCloseUpstreamQuietly() {
        currentChunkUpstreamOpened = false
        currentChunkUpstreamLength = LENGTH_UNSET
        try {
            upstream.close()
        } catch (_: Throwable) {
        }
    }

    companion object {
        const val DEFAULT_INITIAL_CHUNK_BYTES: Long = 256L * 1024L
        const val DEFAULT_SUBSEQUENT_CHUNK_BYTES: Long = 2L * 1024L * 1024L
        const val SINGLE_REQUEST_MAX_BYTES: Long = 4L * 1024L * 1024L
        const val MIN_CHUNK_BYTES: Long = 16L * 1024L
        // Strictly below YouTube GGC's ~10 MiB open-request pacing cliff.
        const val MAX_SAFE_CHUNK_BYTES: Long = 8L * 1024L * 1024L

        const val LENGTH_UNSET: Long = -1L
        const val RESULT_END_OF_INPUT: Int = -1
        const val HTTP_METHOD_GET: Int = 1
        const val HTTP_METHOD_POST: Int = 2

        val POST_BODY_X0: ByteArray = byteArrayOf(120, 0)
    }
}
