package com.ktuber.mediaengine.player

import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.SimpleCache
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.dash.VideoCodecFamily
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import com.ktuber.mediaengine.upstream.RedirectUrlCache
import com.ktuber.mediaengine.upstream.YouTubeRangeDataSourceFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.coroutineContext

/**
 * Controlled 2-tier Shorts preloader sharing the single `:media-engine` [SimpleCache]:
 * - `N+1` (`videoIds[0]`): extracts manifest, prewarms dual media CDN sockets, and downloads the
 *   full Segment-0 budget (`512–768 KiB` dynamic video + `192 KiB` audio) of the preferred
 *   `<= 30fps` SDR 720p/480p VP9/AV1 video + preferred audio streams into [SimpleCache] using the
 *   exact same [InMemoryDashBuilder.buildCacheKey] keys read by [InMemoryDashBuilder] / ExoPlayer.
 * - `N+2` (`videoIds[1]`): prefetches manifest JSON only (zero media byte congestion).
 *
 * Cancels stale in-flight [CacheWriter] downloads immediately on rapid swipes to avoid
 * starving the active Short or saturating HTTP/3 streams.
 */
@OptIn(UnstableApi::class)
class ShortsPreloadController(
    private val extractor: InnerTubeExtractor,
    private val httpEngine: UnifiedHttpEngine,
    private val poTokenProvider: PoTokenProvider,
    private val simpleCache: SimpleCache,
    private val codecSelector: HardwareCodecSelector,
    private val preloadBytes: Long = DEFAULT_PRELOAD_BYTES,
    private val isUnmeteredWifiProvider: () -> Boolean = { false },
    private val shouldSkipBytePrecache: (String) -> Boolean = { false },
    private val redirectCache: RedirectUrlCache = RedirectUrlCache(),
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val preloadGeneration = AtomicLong(0L)
    private val activeJobRef = AtomicReference<Job?>(null)
    private val activeWriters = mutableSetOf<CacheWriter>()

    internal fun currentGeneration(): Long = preloadGeneration.get()

    fun preloadShorts(
        videoIds: List<String>,
        preferVietnameseAudio: Boolean = true,
    ) {
        val cleaned = videoIds.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        val generation = cancelActivePreloadsInternal()
        if (cleaned.isEmpty()) return

        val nextOne = cleaned[0]
        val nextTwo = cleaned.getOrNull(1)

        // N+2: lightweight manifest-only prefetch.
        if (nextTwo != null) {
            runCatching { extractor.prefetchManifest(nextTwo, PlaybackRole.SHORTS) }
        }

        // If the dedicated standby Shorts ExoPlayer is already preparing/holding N+1, avoid
        // spawning a competing CacheWriter on the exact same SimpleCache span.
        if (shouldSkipBytePrecache(nextOne)) {
            return
        }

        // N+1: manifest + full Segment-0 video (512-768 KiB) & audio (192 KiB) into SimpleCache.
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                if (preloadGeneration.get() != generation) return@launch
                val manifest = extractor.getManifest(nextOne, PlaybackRole.SHORTS)
                if (preloadGeneration.get() != generation) return@launch
                if (!isUnmeteredWifiProvider()) return@launch
                prewarmMediaHost(manifest)
                precacheInitialBytes(manifest, preferVietnameseAudio, generation)
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.w(TAG, "Shorts preload failed for $nextOne: ${t.message}")
            }
        }
        val accepted = synchronized(activeWriters) {
            if (preloadGeneration.get() == generation) {
                activeJobRef.getAndSet(job)?.cancel()
                true
            } else {
                false
            }
        }
        if (accepted) {
            job.start()
        } else {
            job.cancel()
        }
    }

    private fun prewarmMediaHost(manifest: EngineStreamManifest) {
        val sampleUrl = manifest.videoStreams.firstOrNull()?.url
            ?: manifest.audioStreams.firstOrNull()?.url
            ?: manifest.progressiveStreams.firstOrNull()?.url
            ?: return
        val host = runCatching { Uri.parse(sampleUrl).host }.getOrNull()
        if (!host.isNullOrBlank()) {
            runCatching { httpEngine.prewarmDualSockets(host) }
        }
    }

    private suspend fun precacheInitialBytes(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
        generation: Long,
    ) = coroutineScope {
        if (manifest.isLive || generation != preloadGeneration.get()) return@coroutineScope

        val videoStream = selectPreferredShortsVideo(manifest)
        val audioStream = selectPreferredShortsAudio(manifest, preferVietnameseAudio)
        val targets = listOfNotNull(
            videoStream?.let { it to resolveStreamBudgetBytes(it) },
            audioStream?.let { it to resolveStreamBudgetBytes(it) },
        )
        if (targets.isEmpty()) return@coroutineScope

        val maxBudget = targets.maxOf { it.second }.coerceAtLeast(MIN_VIDEO_PRECACHE_BYTES)
        val upstreamHttp = httpEngine.getMedia3DataSourceFactory(manifest.userAgent)
        val rangeFactory = YouTubeRangeDataSourceFactory(
            upstreamFactory = upstreamHttp,
            poTokenProvider = poTokenProvider,
            initialChunkBytes = maxBudget,
            expectedVisitorData = manifest.visitorDataUsed,
            redirectCache = redirectCache,
        )
        val stableUpstreamFactory = StableUriDataSourceFactory(rangeFactory)
        val cacheDataSourceFactory = CacheDataSource.Factory()
            .setCache(simpleCache)
            .setUpstreamDataSourceFactory(stableUpstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

        targets.map { (stream, budgetBytes) ->
            async(Dispatchers.IO) {
                precacheStreamHead(
                    videoId = manifest.videoId,
                    stream = stream,
                    cacheDataSourceFactory = cacheDataSourceFactory,
                    generation = generation,
                    targetBytes = budgetBytes,
                )
            }
        }.awaitAll()
    }

    internal suspend fun precacheStreamHead(
        videoId: String,
        stream: EngineStreamFormat,
        cacheDataSourceFactory: CacheDataSource.Factory,
        generation: Long = preloadGeneration.get(),
        targetBytes: Long = resolveStreamBudgetBytes(stream),
    ) {
        if (stream.url.isBlank()) return
        if (generation != preloadGeneration.get() || !coroutineContext.isActive) return
        val cacheKey = InMemoryDashBuilder.buildCacheKey(videoId, stream)
        val desiredBytes = stream.contentLength
            ?.takeIf { it > 0L }
            ?.let { minOf(it, targetBytes) }
            ?: targetBytes
        if (desiredBytes <= 0L) return

        val alreadyCached = runCatching {
            simpleCache.getCachedBytes(cacheKey, 0L, desiredBytes)
        }.getOrDefault(0L)
        if (alreadyCached >= desiredBytes) {
            return
        }

        val dataSpec = DataSpec.Builder()
            .setUri(stream.url)
            .setPosition(0L)
            .setLength(desiredBytes)
            .setKey(cacheKey)
            .build()

        val cacheDataSource = cacheDataSourceFactory.createDataSourceForDownloading()
        val writer = CacheWriter(cacheDataSource, dataSpec, null, null)
        val registered = synchronized(activeWriters) {
            if (generation == preloadGeneration.get() && coroutineContext.isActive) {
                activeWriters.add(writer)
                true
            } else {
                false
            }
        }
        if (!registered) return
        try {
            writer.cache()
            Log.d(TAG, "Precached ${desiredBytes / 1024}KiB for $videoId itag=${stream.itag}")
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            // Isolate per-stream I/O errors so a failing audio track never cancels video Seg-0
            // precaching (or vice versa) inside the enclosing coroutineScope.
            if (generation == preloadGeneration.get() && coroutineContext.isActive) {
                Log.w(TAG, "Shorts stream precache failed for $videoId itag=${stream.itag}: ${t.message}")
            }
        } finally {
            synchronized(activeWriters) {
                activeWriters.remove(writer)
            }
        }
    }

    private fun resolveStreamBudgetBytes(stream: EngineStreamFormat): Long {
        if (preloadBytes != DEFAULT_PRELOAD_BYTES) {
            val overridden = preloadBytes.coerceAtLeast(1L)
            return stream.contentLength?.takeIf { it > 0L }?.let { minOf(it, overridden) } ?: overridden
        }
        return if (stream.isVideo && !stream.isAudio) {
            computeVideoPrecacheBytes(stream)
        } else {
            computeAudioPrecacheBytes(stream)
        }
    }

    /**
     * Checks whether any adaptive video stream of [manifest] already has initial bytes cached
     * in [simpleCache] (preferring the canonical Shorts target stream first) so Shorts playback
     * can steer `DefaultTrackSelector` straight onto the precached representation (100% cache hit).
     */
    fun findPrecachedVideoStream(manifest: EngineStreamManifest): EngineStreamFormat? {
        if (manifest.isLive || manifest.videoStreams.isEmpty()) return null
        val dashVideos = manifest.videoStreams.filter(::hasValidDashRanges)
        if (dashVideos.isEmpty()) return null
        val preferred = selectPreferredShortsVideo(manifest)
        if (preferred != null && hasValidDashRanges(preferred) &&
            hasCachedHeadBytes(simpleCache, manifest.videoId, preferred)
        ) {
            return preferred
        }
        val profile = codecSelector.getProfile()
        val eligible = InMemoryDashBuilder.filterEligibleVideoStreams(dashVideos, profile)
        val sdrFirst = eligible.filterNot(InMemoryDashBuilder::isHdrOrTenBitStream).ifEmpty { eligible }
        val ranked = codecSelector.selectAndRankVideoStreams(
            streams = sdrFirst,
            targetHeight = PREFERRED_SHORTS_HEIGHT,
            profile = profile,
        )
        return ranked.firstOrNull { hasCachedHeadBytes(simpleCache, manifest.videoId, it) }
    }

    internal fun selectPreferredShortsVideo(manifest: EngineStreamManifest): EngineStreamFormat? {
        return selectPreferredPrecacheVideo(
            manifest = manifest,
            codecSelector = codecSelector,
            targetHeight = PREFERRED_SHORTS_HEIGHT,
        )
    }

    internal fun selectPreferredShortsAudio(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
    ): EngineStreamFormat? {
        return selectPreferredPrecacheAudio(manifest, preferVietnameseAudio)
    }

    fun cancelActivePreloads() {
        cancelActivePreloadsInternal()
    }

    private fun cancelActivePreloadsInternal(): Long {
        val (generation, previousJob, writersSnapshot) = synchronized(activeWriters) {
            val nextGen = preloadGeneration.incrementAndGet()
            val prevJob = activeJobRef.getAndSet(null)
            val copy = activeWriters.toList()
            activeWriters.clear()
            Triple(nextGen, prevJob, copy)
        }
        previousJob?.cancel()
        writersSnapshot.forEach { writer ->
            runCatching { writer.cancel() }
        }
        return generation
    }

    fun release() {
        cancelActivePreloads()
        scope.cancel()
    }

    companion object {
        private const val TAG = "ShortsPreloadController"
        const val MIN_VIDEO_PRECACHE_BYTES = 512L * 1024L
        const val MAX_VIDEO_PRECACHE_BYTES = 768L * 1024L
        const val AUDIO_PRECACHE_BYTES = 192L * 1024L
        const val DEFAULT_PRELOAD_BYTES = MIN_VIDEO_PRECACHE_BYTES
        private const val PREFERRED_SHORTS_HEIGHT = 720
        private const val MAX_LOW_FPS = 30
        private const val SEG0_ESTIMATE_SECONDS = 5L
        private val HIGH_FPS_LABEL_REGEX = Regex("""p(?:48|50|60|120)\b""", RegexOption.IGNORE_CASE)

        internal fun hasValidDashRanges(stream: EngineStreamFormat): Boolean =
            InMemoryDashBuilder.hasValidDashRanges(stream)

        internal fun isLowFpsStream(stream: EngineStreamFormat): Boolean {
            val fps = stream.fps?.takeIf { it > 0 }
            if (fps != null) return fps <= MAX_LOW_FPS
            val label = stream.qualityLabel
            if (!label.isNullOrBlank() && HIGH_FPS_LABEL_REGEX.containsMatchIn(label)) {
                return false
            }
            return true
        }

        /**
         * Dynamically estimates the byte budget required to hold 100% of
         * `initRange + indexRange + Segment 0 (~5s)` in [SimpleCache], clamped to `[512 KiB, 768 KiB]`.
         */
        internal fun computeVideoPrecacheBytes(stream: EngineStreamFormat): Long {
            val initEnd = stream.initRange?.end?.coerceAtLeast(0L) ?: 0L
            val indexEnd = stream.indexRange?.end?.coerceAtLeast(0L) ?: 0L
            val effectiveBitrate = (stream.bitrate.takeIf { it > 0 } ?: stream.averageBitrate ?: 0)
                .coerceAtLeast(0)
                .toLong()
            val estimated = initEnd + indexEnd + (effectiveBitrate * SEG0_ESTIMATE_SECONDS / 8L)
            val clamped = estimated.coerceIn(MIN_VIDEO_PRECACHE_BYTES, MAX_VIDEO_PRECACHE_BYTES)
            return stream.contentLength
                ?.takeIf { it > 0L }
                ?.let { minOf(it, clamped) }
                ?: clamped
        }

        internal fun computeAudioPrecacheBytes(stream: EngineStreamFormat): Long {
            return stream.contentLength
                ?.takeIf { it > 0L }
                ?.let { minOf(it, AUDIO_PRECACHE_BYTES) }
                ?: AUDIO_PRECACHE_BYTES
        }

        internal fun hasCachedHeadBytes(
            simpleCache: SimpleCache,
            videoId: String,
            stream: EngineStreamFormat,
        ): Boolean {
            if (stream.url.isBlank()) return false
            val cacheKey = InMemoryDashBuilder.buildCacheKey(videoId, stream)
            val initEndBytes = stream.initRange?.let { it.end + 1L } ?: 0L
            val indexEndBytes = stream.indexRange?.let { it.end + 1L } ?: 0L
            val headerBytes = maxOf(initEndBytes, indexEndBytes, 0L)
            val minMediaBytes = 64L * 1024L
            val requiredBytes = stream.contentLength?.takeIf { it > 0L }
                ?.let { minOf(it, headerBytes + minMediaBytes) }
                ?: (headerBytes + minMediaBytes)
            return runCatching {
                simpleCache.getCachedBytes(cacheKey, 0L, requiredBytes) >= requiredBytes
            }.getOrDefault(false)
        }

        /**
         * Selects the optimal 8-bit SDR VP9/AV1 720p/480p stream for Segment-0 disk precaching:
         * prefers `fps <= 30` (720p30 / 480p30) before 60fps so Segment 0 fits completely inside
         * the disk precache budget, falling back to 60fps only when no `<= 30fps` stream exists.
         */
        internal fun selectPreferredPrecacheVideo(
            manifest: EngineStreamManifest,
            codecSelector: HardwareCodecSelector,
            targetHeight: Int = PREFERRED_SHORTS_HEIGHT,
        ): EngineStreamFormat? {
            val profile = codecSelector.getProfile()
            val dashVideos = manifest.videoStreams.filter(::hasValidDashRanges)
            val baseCandidates = dashVideos.ifEmpty { manifest.videoStreams }
            val eligible = InMemoryDashBuilder.filterEligibleVideoStreams(baseCandidates, profile)
            val sdrFirst = eligible.filterNot(InMemoryDashBuilder::isHdrOrTenBitStream).ifEmpty { eligible }
            val ranked = codecSelector.selectAndRankVideoStreams(
                streams = sdrFirst,
                targetHeight = targetHeight,
                profile = profile,
            )
            val tier480To720 = ranked.filter { HardwareCodecSelector.effectiveResolutionTier(it) in 480..720 }
            val tier480To720LowFps = tier480To720.filter(::isLowFpsStream)
            val tierUpTo1080 = ranked.filter { HardwareCodecSelector.effectiveResolutionTier(it) in 1..1080 }
            val tierUpTo1080LowFps = tierUpTo1080.filter(::isLowFpsStream)

            return pickBestModernTier(tier480To720LowFps, profile)
                ?: pickBestModernTier(tier480To720, profile)
                ?: pickBestModernTier(tierUpTo1080LowFps, profile)
                ?: pickBestModernTier(tierUpTo1080, profile)
                ?: ranked.firstOrNull()
        }

        internal fun selectPreferredPrecacheAudio(
            manifest: EngineStreamManifest,
            preferVietnameseAudio: Boolean,
        ): EngineStreamFormat? {
            val candidates = manifest.audioStreams.filter {
                it.url.isNotBlank() && it.initRange != null && it.indexRange != null
            }.ifEmpty { manifest.audioStreams.filter { it.url.isNotBlank() } }

            return candidates.sortedWith(
                compareByDescending<EngineStreamFormat> {
                    InMemoryDashBuilder.audioPreferenceScore(it, preferVietnameseAudio)
                }.thenByDescending { it.averageBitrate ?: it.bitrate },
            ).firstOrNull()
        }

        private fun pickBestModernTier(
            candidates: List<EngineStreamFormat>,
            profile: HardwareCodecProfile,
        ): EngineStreamFormat? {
            if (candidates.isEmpty()) return null
            val modernHw = candidates.filter { stream ->
                when (HardwareCodecSelector.classifyCodec(stream.codecs, stream.mimeType)) {
                    VideoCodecFamily.VP9 -> profile.hwVp9
                    VideoCodecFamily.AV1 -> profile.hwAv1
                    else -> false
                }
            }
            val pool = modernHw.ifEmpty { candidates }
            val bestTier = pool.maxOf { HardwareCodecSelector.effectiveResolutionTier(it) }
            return pool.first { HardwareCodecSelector.effectiveResolutionTier(it) == bestTier }
        }
    }
}
