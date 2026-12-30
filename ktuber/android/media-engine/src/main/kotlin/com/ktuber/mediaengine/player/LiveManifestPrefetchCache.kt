package com.ktuber.mediaengine.player

import android.net.Uri
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.transport.TransportRequestPolicy
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@OptIn(UnstableApi::class)
class LiveManifestPrefetchCache(
    private val httpEngine: UnifiedHttpEngine,
    private val clockMs: () -> Long = { SystemClock.elapsedRealtime() },
    private val ttlMs: Long = DEFAULT_TTL_MS,
    private val networkEpochProvider: () -> Long = { 0L },
    private val masterTtlMs: Long = DEFAULT_MASTER_TTL_MS,
) {
    private data class CachedEntry(
        val url: String,
        val bytes: ByteArray,
        val responseHeaders: Map<String, List<String>>,
        val fetchedAtMs: Long,
        val networkEpoch: Long,
        val reusable: Boolean,
        val entryTtlMs: Long,
    )

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()
    private val entries = LinkedHashMap<String, CachedEntry>(MAX_ENTRIES + 2, 0.75f, true)
    private class Flight(val url: String, val generation: Long, val epoch: Long) {
        lateinit var job: Job
        val done = CountDownLatch(1)
        var published: CachedEntry? = null
        var joinDeadlineNs: Long? = null
    }

    private val inFlight = mutableMapOf<String, Flight>()
    private var generation = 0L
    private var released = false

    private fun ownsLocked(flight: Flight): Boolean =
        !released && generation == flight.generation && inFlight[flight.url] === flight &&
            flight.epoch == networkEpochProvider() &&
            flight.joinDeadlineNs?.let { System.nanoTime() - it >= 0L } != true

    private fun revokeLocked(flight: Flight) {
        if (inFlight[flight.url] !== flight) return
        inFlight.remove(flight.url)
        flight.done.countDown()
        flight.job.cancel()
    }

    fun clear() = synchronized(lock) {
        generation++
        entries.clear()
        inFlight.values.toList().forEach(::revokeLocked)
    }

    fun release() {
        synchronized(lock) {
            released = true
            clear()
        }
        scope.cancel()
    }

    fun prefetchForManifest(
        manifest: EngineStreamManifest,
        preferDash: Boolean = false,
        startupMaxHeight: Int = DEFAULT_HLS_STARTUP_MAX_HEIGHT,
    ) {
        if (!manifest.isActiveLive && !manifest.isUncertainLiveManifest) return
        val dashUrl = manifest.dashManifestUrl?.takeIf { it.isNotBlank() }
        val hlsUrl = manifest.hlsManifestUrl?.takeIf { it.isNotBlank() }
        val primaryUrl = if (preferDash && dashUrl != null) dashUrl else (hlsUrl ?: dashUrl) ?: return
        val isHls = primaryUrl == hlsUrl && !(preferDash && dashUrl != null)

        prefetchUrl(primaryUrl, manifest.userAgent, followHlsVariant = isHls, startupMaxHeight = startupMaxHeight)
    }

    fun prefetchUrl(
        url: String,
        userAgent: String,
        followHlsVariant: Boolean = false,
        startupMaxHeight: Int = DEFAULT_HLS_STARTUP_MAX_HEIGHT,
        followHlsSegment: Boolean = false,
        isSegment: Boolean = false,
    ) {
        synchronized(lock) {
            prefetchLocked(url, userAgent, followHlsVariant, startupMaxHeight, followHlsSegment,
                isSegment, networkEpochProvider())
        }
    }

    private fun prefetchLocked(
        url: String,
        userAgent: String,
        followHlsVariant: Boolean,
        startupMaxHeight: Int,
        followHlsSegment: Boolean,
        isSegment: Boolean,
        epoch: Long,
    ) {
        if (released || url.isBlank() || epoch != networkEpochProvider()) return
        inFlight[url]?.let {
            if (ownsLocked(it)) return
            revokeLocked(it)
        }
        val existing = freshEntryLocked(url)
        if (existing != null) {
            if (!isSegment) scope.launch {
                val plan = dependencies(existing, followHlsVariant, startupMaxHeight, followHlsSegment)
                synchronized(lock) {
                    if (freshEntryLocked(url) === existing) scheduleDependenciesLocked(existing, userAgent, plan)
                }
            }
            return
        }

        val flight = Flight(url, generation, epoch)
        inFlight[url] = flight
        flight.job = scope.launch {
            try {
                val maxBytes = if (isSegment) MAX_SEGMENT_BYTES else MAX_PLAYLIST_BYTES
                val policy = TransportRequestPolicy.DEFAULT_EXTRACTION.copy(
                    maxResponseBytes = maxBytes,
                    maxDecodedResponseBytes = maxBytes,
                )
                val headers = buildMap {
                    if (userAgent.isNotBlank()) put("User-Agent", userAgent)
                    if (!isSegment) put("Accept-Encoding", "gzip")
                }
                if (!synchronized(lock) { ownsLocked(flight) }) return@launch
                val res = httpEngine.get(url, headers, policy)
                if (res.statusCode !in 200..299 || res.bodyBytes.size !in 1..maxBytes) return@launch
                if (!synchronized(lock) { ownsLocked(flight) }) return@launch
                val master = followHlsVariant && !isSegment && isHlsMasterPlaylist(res.bodyBytes)
                val bytes = if (master) reorderMasterM3u8ForStartup(res.bodyBytes, startupMaxHeight)
                    else res.bodyBytes
                val cached = CachedEntry(url, bytes, res.headers, clockMs(), epoch, master,
                    if (master) maxOf(ttlMs, masterTtlMs) else ttlMs)
                val plan = if (isSegment) null else
                    dependencies(cached, followHlsVariant, startupMaxHeight, followHlsSegment)
                synchronized(lock) {
                    if (!ownsLocked(flight)) return@launch
                    entries[url] = cached
                    if (entries.size > MAX_ENTRIES) entries.remove(entries.keys.first())
                    flight.published = cached
                    if (plan != null) scheduleDependenciesLocked(cached, userAgent, plan)
                    finishLocked(flight)
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.d(TAG, "Live ${if (isSegment) "segment" else "playlist"} prefetch skipped: ${t.javaClass.simpleName}")
            } finally {
                if (flight.done.count != 0L) synchronized(lock) { finishLocked(flight) }
            }
        }
    }

    private fun finishLocked(flight: Flight) {
        if (inFlight[flight.url] === flight) inFlight.remove(flight.url)
        flight.done.countDown()
    }

    private data class Dependencies(
        val host: String?,
        val variants: HlsPrefetchPlan?,
        val segments: List<String>,
    )

    private fun dependencies(
        entry: CachedEntry,
        followHlsVariant: Boolean,
        startupMaxHeight: Int,
        followHlsSegment: Boolean,
    ) = Dependencies(
        host = GGC_MEDIA_HOST_REGEX.find(entry.bytes.decodeToString())?.groupValues?.get(1),
        variants = if (followHlsVariant) pickHlsPrefetchPlan(entry.bytes, startupMaxHeight) else null,
        segments = if (!followHlsVariant && followHlsSegment) {
            pickHlsInitialLiveSegmentUrls(entry.bytes, entry.url)
        } else emptyList(),
    )

    private fun scheduleDependenciesLocked(entry: CachedEntry, userAgent: String, plan: Dependencies) {
        if (entry.networkEpoch != networkEpochProvider()) return
        plan.host?.let { runCatching { httpEngine.prewarmDualSockets(it) } }
        if (entries[entry.url] !== entry) return
        plan.variants?.let { variants ->
            for (child in variants.allUrls) {
                if (child != entry.url) prefetchLocked(child, userAgent, followHlsVariant = false,
                    startupMaxHeight = DEFAULT_HLS_STARTUP_MAX_HEIGHT, followHlsSegment = child in variants.segmentUrls,
                    isSegment = false, epoch = entry.networkEpoch)
            }
        }
        for (segment in plan.segments) {
            if (segment != entry.url) prefetchLocked(segment, userAgent, followHlsVariant = false,
                startupMaxHeight = DEFAULT_HLS_STARTUP_MAX_HEIGHT, followHlsSegment = false,
                isSegment = true, epoch = entry.networkEpoch)
        }
    }

    private fun freshEntryLocked(url: String): CachedEntry? {
        val entry = entries[url] ?: return null
        if (entry.networkEpoch == networkEpochProvider() && clockMs() - entry.fetchedAtMs < entry.entryTtlMs) {
            return entry
        }
        entries.remove(url)
        return null
    }

    internal fun hasEntryOrInFlight(url: String): Boolean = synchronized(lock) {
        inFlight[url]?.let(::ownsLocked) == true || freshEntryLocked(url) != null
    }

    private fun consumeLocked(entry: CachedEntry): Pair<ByteArray, Map<String, List<String>>> {
        if (!entry.reusable) entries.remove(entry.url)
        return entry.bytes to entry.responseHeaders
    }

    internal fun consumeOrJoin(url: String): Pair<ByteArray, Map<String, List<String>>>? {
        val flight = synchronized(lock) {
            freshEntryLocked(url)?.let { return consumeLocked(it) }
            val current = inFlight[url] ?: return null
            if (!ownsLocked(current)) {
                revokeLocked(current)
                return null
            }
            if (current.joinDeadlineNs == null) {
                current.joinDeadlineNs = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(JOIN_WAIT_MS)
            }
            current
        }
        val completed = try {
            flight.done.await(flight.joinDeadlineNs!! - System.nanoTime(), TimeUnit.NANOSECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            throw java.io.InterruptedIOException("Live manifest prefetch interrupted")
        }
        return synchronized(lock) {
            if (!completed) revokeLocked(flight)
            val published = flight.published ?: return@synchronized null
            if (entries[url] !== published || freshEntryLocked(url) == null) return@synchronized null
            consumeLocked(published)
        }
    }

    fun wrap(upstreamFactory: DataSource.Factory): DataSource.Factory {
        return DataSource.Factory {
            LivePrefetchDataSource(this, upstreamFactory.createDataSource())
        }
    }

    private class LivePrefetchDataSource(
        private val cache: LiveManifestPrefetchCache,
        private val upstream: DataSource,
    ) : DataSource {
        private val listeners = ArrayList<androidx.media3.datasource.TransferListener>(2)
        private var usingUpstream = false
        private var cachedBytes: ByteArray? = null
        private var cachedHeaders: Map<String, List<String>> = emptyMap()
        private var cachedUri: Uri? = null
        private var cachedDataSpec: DataSpec? = null
        private var offset = 0
        private var remaining = 0

        override fun addTransferListener(transferListener: androidx.media3.datasource.TransferListener) {
            if (transferListener !in listeners) listeners.add(transferListener)
            upstream.addTransferListener(transferListener)
        }

        @Throws(IOException::class)
        override fun open(dataSpec: DataSpec): Long {
            val url = dataSpec.uri.toString()
            val canServeFromCache = dataSpec.httpMethod == DataSpec.HTTP_METHOD_GET &&
                dataSpec.position == 0L &&
                dataSpec.length == C.LENGTH_UNSET.toLong() &&
                (isLivePlaylistUrl(url) || cache.hasEntryOrInFlight(url))

            if (canServeFromCache) {
                val hit = cache.consumeOrJoin(url)
                if (hit != null) {
                    usingUpstream = false
                    cachedBytes = hit.first
                    cachedHeaders = hit.second
                    cachedUri = dataSpec.uri
                    cachedDataSpec = dataSpec
                    offset = 0
                    remaining = hit.first.size
                    for (listener in listeners) {
                        listener.onTransferInitializing(this, dataSpec, false)
                        listener.onTransferStart(this, dataSpec, false)
                    }
                    return remaining.toLong()
                }
            }
            usingUpstream = true
            return upstream.open(dataSpec)
        }

        @Throws(IOException::class)
        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (usingUpstream) return upstream.read(buffer, offset, length)
            if (length == 0) return 0
            if (remaining <= 0) return C.RESULT_END_OF_INPUT
            val src = cachedBytes ?: return C.RESULT_END_OF_INPUT
            val toRead = minOf(length, remaining)
            System.arraycopy(src, this.offset, buffer, offset, toRead)
            this.offset += toRead
            remaining -= toRead
            val spec = cachedDataSpec
            if (spec != null) {
                for (listener in listeners) {
                    listener.onBytesTransferred(this, spec, false, toRead)
                }
            }
            return toRead
        }

        override fun getUri(): Uri? = if (usingUpstream) upstream.uri else cachedUri

        override fun getResponseHeaders(): Map<String, List<String>> =
            if (usingUpstream) upstream.responseHeaders else cachedHeaders

        @Throws(IOException::class)
        override fun close() {
            if (usingUpstream) {
                usingUpstream = false
                upstream.close()
            } else if (cachedBytes != null) {
                val spec = cachedDataSpec
                cachedBytes = null
                cachedHeaders = emptyMap()
                cachedUri = null
                cachedDataSpec = null
                offset = 0
                remaining = 0
                if (spec != null) {
                    for (listener in listeners) {
                        listener.onTransferEnd(this, spec, false)
                    }
                }
            }
        }
    }

    companion object {
        private const val TAG = "LiveManifestPrefetch"
        private const val MAX_ENTRIES = 24
        private const val MAX_PLAYLIST_BYTES = 2 * 1024 * 1024
        internal const val MAX_SEGMENT_BYTES = 1 * 1024 * 1024
        private const val DEFAULT_TTL_MS = 8_000L
        private const val DEFAULT_MASTER_TTL_MS = 60_000L
        private const val JOIN_WAIT_MS = 1_500L
        private const val MAX_STARTUP_FPS = 35.0
        private const val SHORT_SEGMENT_TARGET_DURATION_SECS = 2
        internal const val DEFAULT_HLS_STARTUP_MAX_HEIGHT = 360

        private val GGC_MEDIA_HOST_REGEX = Regex(
            """https?://(rr[a-zA-Z0-9._-]+\.googlevideo\.com)(?:/|:|["'<\s])""",
            RegexOption.IGNORE_CASE,
        )
        private val RESOLUTION_REGEX = Regex("""RESOLUTION=(\d+)x(\d+)""", RegexOption.IGNORE_CASE)
        private val BANDWIDTH_REGEX = Regex("""BANDWIDTH=(\d+)""", RegexOption.IGNORE_CASE)
        private val FRAME_RATE_REGEX = Regex("""FRAME-RATE=([0-9]+(?:\.[0-9]+)?)""", RegexOption.IGNORE_CASE)
        private val TARGET_DURATION_REGEX = Regex("""#EXT-X-TARGETDURATION:(\d+)""", RegexOption.IGNORE_CASE)
        private val AUDIO_MEDIA_LINE_REGEX = Regex("""#EXT-X-MEDIA:[^\n]*TYPE=AUDIO[^\n]*""", RegexOption.IGNORE_CASE)
        private val URI_ATTR_REGEX = Regex("""URI="([^"]+)"""", RegexOption.IGNORE_CASE)

        internal fun isLivePlaylistUrl(url: String): Boolean {
            return url.contains("/api/manifest/dash/") ||
                url.contains("/api/manifest/hls_variant/") ||
                url.contains("/api/manifest/hls_playlist/") ||
                url.contains(".m3u8") ||
                url.contains(".mpd")
        }

        internal fun isHlsMasterPlaylist(bytes: ByteArray): Boolean {
            val text = runCatching { String(bytes, Charsets.UTF_8) }.getOrNull() ?: return false
            return text.contains("#EXT-X-STREAM-INF:")
        }

        private data class ParsedVariantBlock(
            val startLineIdx: Int,
            val endLineIdxExclusive: Int,
            val url: String,
            val tier: Int,
            val fps: Double,
            val bandwidth: Long,
        )

        private fun parseVariantBlocks(lines: List<String>): List<ParsedVariantBlock> {
            val blocks = ArrayList<ParsedVariantBlock>()
            var i = 0
            while (i < lines.size) {
                val line = lines[i].trim()
                if (line.startsWith("#EXT-X-STREAM-INF:")) {
                    var j = i + 1
                    while (j < lines.size) {
                        val candidate = lines[j].trim()
                        if (candidate.isNotEmpty() && !candidate.startsWith("#")) {
                            if (candidate.startsWith("http://") || candidate.startsWith("https://")) {
                                val resMatch = RESOLUTION_REGEX.find(line)
                                val w = resMatch?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0
                                val h = resMatch?.groupValues?.getOrNull(2)?.toIntOrNull() ?: 0
                                val tier = if (w > 0 && h > 0) minOf(w, h) else maxOf(w, h)
                                val fps = FRAME_RATE_REGEX.find(line)?.groupValues?.getOrNull(1)?.toDoubleOrNull() ?: 30.0
                                val bw = BANDWIDTH_REGEX.find(line)?.groupValues?.getOrNull(1)?.toLongOrNull() ?: Long.MAX_VALUE
                                blocks.add(ParsedVariantBlock(i, j + 1, candidate, tier, fps, bw))
                            }
                            break
                        }
                        j++
                    }
                    i = j + 1
                } else {
                    i++
                }
            }
            return blocks
        }

        private fun selectStartupVariantBlock(
            blocks: List<ParsedVariantBlock>,
            maxHeight: Int,
        ): ParsedVariantBlock? {
            if (blocks.isEmpty()) return null
            val lowFps = blocks.filter { it.tier in 1..maxHeight && it.fps <= MAX_STARTUP_FPS }
            val capped = lowFps.ifEmpty { blocks.filter { it.tier in 1..maxHeight } }
            return capped.maxWithOrNull(compareBy<ParsedVariantBlock> { it.tier }.thenBy { it.bandwidth })
                ?: blocks.minByOrNull { it.bandwidth }
        }

        internal fun reorderMasterM3u8ForStartup(masterBytes: ByteArray, maxHeight: Int): ByteArray {
            val text = runCatching { String(masterBytes, Charsets.UTF_8) }.getOrNull() ?: return masterBytes
            if (!text.contains("#EXT-X-STREAM-INF:")) return masterBytes
            val lines = text.split("\n")
            val blocks = parseVariantBlocks(lines)
            if (blocks.size <= 1) return masterBytes
            val target = selectStartupVariantBlock(blocks, maxHeight) ?: return masterBytes
            if (target === blocks.first()) return masterBytes

            val out = ArrayList<String>(lines.size)
            val firstStart = blocks.first().startLineIdx
            for (idx in 0 until firstStart) {
                out.add(lines[idx])
            }
            for (idx in target.startLineIdx until target.endLineIdxExclusive) {
                out.add(lines[idx])
            }
            for (idx in firstStart until lines.size) {
                if (idx in target.startLineIdx until target.endLineIdxExclusive) continue
                out.add(lines[idx])
            }
            return out.joinToString("\n").toByteArray(Charsets.UTF_8)
        }

        internal data class HlsPrefetchPlan(
            val allUrls: List<String>,
            val segmentUrls: Set<String>,
        )

        internal fun pickHlsPrefetchPlan(masterBytes: ByteArray, maxHeight: Int): HlsPrefetchPlan {
            val text = runCatching { String(masterBytes, Charsets.UTF_8) }.getOrNull()
                ?: return HlsPrefetchPlan(emptyList(), emptySet())
            if (!text.contains("#EXT-X-STREAM-INF:")) return HlsPrefetchPlan(emptyList(), emptySet())
            val lines = text.split("\n")
            val blocks = parseVariantBlocks(lines)
            val firstUrl = blocks.firstOrNull()?.url
            val startupUrl = selectStartupVariantBlock(blocks, maxHeight)?.url

            val audioMatches = AUDIO_MEDIA_LINE_REGEX.findAll(text).map { it.value }.toList()
            val preferredAudioLine = audioMatches.firstOrNull { it.contains("DEFAULT=YES", ignoreCase = true) }
                ?: audioMatches.firstOrNull()
            val audioUrl = preferredAudioLine?.let { URI_ATTR_REGEX.find(it)?.groupValues?.getOrNull(1) }
                ?.takeIf { it.startsWith("http://") || it.startsWith("https://") }

            val all = linkedSetOf<String>().apply {
                firstUrl?.let(::add)
                startupUrl?.let(::add)
                audioUrl?.let(::add)
            }.toList()
            val segmentUrls = linkedSetOf<String>().apply {
                startupUrl?.let(::add)
                audioUrl?.let(::add)
            }
            return HlsPrefetchPlan(allUrls = all, segmentUrls = segmentUrls)
        }

        internal fun pickHlsPrefetchVariantUrls(masterBytes: ByteArray, maxHeight: Int): List<String> =
            pickHlsPrefetchPlan(masterBytes, maxHeight).allUrls

        internal fun pickHlsInitialLiveSegmentUrls(playlistBytes: ByteArray, baseUrl: String): List<String> {
            val text = runCatching { String(playlistBytes, Charsets.UTF_8) }.getOrNull() ?: return emptyList()
            if (text.contains("#EXT-X-STREAM-INF")) return emptyList()
            val targetDuration = TARGET_DURATION_REGEX.find(text)?.groupValues?.getOrNull(1)?.toIntOrNull()
            val baseUri = runCatching { java.net.URI(baseUrl) }.getOrNull()
            val segments = ArrayList<String>()
            for (rawLine in text.lineSequence()) {
                val line = rawLine.trim()
                if (line.isEmpty() || line.startsWith("#")) continue
                val resolved = if (line.startsWith("http://") || line.startsWith("https://")) {
                    line
                } else {
                    baseUri?.let { runCatching { it.resolve(line).toString() }.getOrNull() }
                }
                if (resolved != null && (resolved.startsWith("http://") || resolved.startsWith("https://"))) {
                    segments.add(resolved)
                }
            }
            if (segments.isEmpty()) return emptyList()
            val startIdx = (segments.size - 3).coerceAtLeast(0)
            val result = linkedSetOf(segments[startIdx])
            if (targetDuration != null && targetDuration <= SHORT_SEGMENT_TARGET_DURATION_SECS &&
                startIdx + 1 < segments.size
            ) {
                result.add(segments[startIdx + 1])
            }
            return result.toList()
        }

        internal fun pickHlsInitialLiveSegmentUrl(playlistBytes: ByteArray, baseUrl: String): String? =
            pickHlsInitialLiveSegmentUrls(playlistBytes, baseUrl).firstOrNull()

        internal fun pickHlsStartupVariantUrl(masterBytes: ByteArray, maxHeight: Int): String? =
            pickHlsPrefetchVariantUrls(masterBytes, maxHeight).lastOrNull()
    }
}
