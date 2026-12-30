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
import com.ktuber.mediaengine.extractor.isCurrentFor
import com.ktuber.mediaengine.extractor.preloadManifest
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.sabr.cache.SabrPrefetcher
import com.ktuber.mediaengine.sabr.cache.SabrSegmentCache
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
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
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.coroutineContext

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
    private val activeWriters = mutableMapOf<CacheWriter, PreloadAbortHandle?>()
    private val outstandingWriters = ConcurrentHashMap<CacheWriter, String>()
    private val stages = PrefetchStageHistory(activeWriters, preloadGeneration)

    internal fun currentGeneration(): Long = preloadGeneration.get()

    fun getPrefetchStage(videoId: String): PrefetchStage? = stages.get(videoId.trim())

    fun getPrefetchStages(): Map<String, PrefetchStage> = stages.snapshot()

    fun outstandingWriterCount(): Int = outstandingWriters.size

    fun getOutstandingWriterVideoIds(): Set<String> = outstandingWriters.values.toSet()

    internal fun markPrepared(videoId: String) = stages.set(videoId.trim(), PrefetchStage.PREPARED)

    internal fun markFrameReady(videoId: String) = stages.set(videoId.trim(), PrefetchStage.FRAME_READY)

    fun preloadShorts(
        videoIds: List<String>,
        preferVietnameseAudio: Boolean = true,
    ) {
        val cleaned = videoIds.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        val generation = cancelActivePreloadsInternal()
        if (cleaned.isEmpty()) return

        stages.pin(cleaned, generation)
        fun setStage(id: String, stage: PrefetchStage) = stages.set(id, stage, generation)

        val nextOne = cleaned[0]
        val nextTwo = cleaned.getOrNull(1)

        if (nextTwo != null) {
            setStage(nextTwo, PrefetchStage.ACCEPTED)
            runCatching { extractor.prefetchManifest(nextTwo, PlaybackRole.SHORTS) }
        }

        if (shouldSkipBytePrecache(nextOne)) {
            setStage(nextOne, PrefetchStage.PREPARED)
            return
        }

        setStage(nextOne, PrefetchStage.ACCEPTED)

        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                if (preloadGeneration.get() != generation) return@launch
                setStage(nextOne, PrefetchStage.EXTRACTING)
                val manifest = extractor.preloadManifest(nextOne, PlaybackRole.SHORTS)
                if (preloadGeneration.get() != generation) return@launch
                if (!isUnmeteredWifiProvider()) {
                    setStage(nextOne, PrefetchStage.CACHED)
                    return@launch
                }
                prewarmMediaHost(manifest)
                precacheInitialBytes(manifest, preferVietnameseAudio, generation)
                if (preloadGeneration.get() == generation) {
                    setStage(nextOne, PrefetchStage.CACHED)
                }
            } catch (ce: CancellationException) {
                setStage(nextOne, PrefetchStage.CANCELLED)
                throw ce
            } catch (t: Throwable) {
                setStage(nextOne, PrefetchStage.FAILED)
                Log.w(TAG, "Shorts preload failed for $nextOne: ${t.javaClass.simpleName}")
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
        if (manifest.shouldBypassByteCache(PlaybackRole.SHORTS) || generation != preloadGeneration.get()) return@coroutineScope

        val videoStream = selectPreferredShortsVideo(manifest)
        val audioStream = selectPreferredShortsAudio(manifest, preferVietnameseAudio)

        val configStore: com.ktuber.mediaengine.extractor.ClientConfigStore? =
            runCatching { extractor.getClientConfigStore() }.getOrNull()
        if (configStore != null && configStore.sabrEnabled && !manifest.serverAbrStreamingUrl.isNullOrBlank() &&
            !manifest.isActiveLive && (videoStream != null || audioStream != null) &&
            manifest.isCurrentFor(extractor)
        ) {
            val sabrCache = SabrSegmentCache(videoId = manifest.videoId, diskCache = simpleCache)
            val transport = object : SabrHttpPostTransport {
                override fun post(url: String, body: ByteArray, shouldCancel: () -> Boolean): ByteArray =
                    postStream(url, body, shouldCancel) { it.readBytes() }

                override fun <T> postStream(
                    url: String,
                    body: ByteArray,
                    shouldCancel: () -> Boolean,
                    onAbortHandle: (() -> Unit) -> Unit,
                    onStream: (java.io.InputStream) -> T,
                ): T {
                    val headers = mapOf(
                        "Content-Type" to "application/x-protobuf",
                        "Accept" to "application/vnd.yt-ump",
                        "Accept-Encoding" to "identity",
                        "User-Agent" to manifest.userAgent,
                        "Origin" to "https://www.youtube.com",
                    )
                    return httpEngine.postStream(url, headers, body, shouldCancel) { statusCode, stream, abort ->
                        onAbortHandle(abort)
                        if (statusCode !in 200..299) {
                            throw java.io.IOException("SABR Shorts prefetch HTTP $statusCode for ${manifest.videoId}")
                        }
                        onStream(stream)
                    }
                }
            }
            val res = SabrPrefetcher.prefetchInitialSegments(
                manifest = manifest,
                clientConfigStore = configStore,
                segmentCache = sabrCache,
                transport = transport,
                selectedVideo = videoStream,
                selectedAudio = audioStream,
                resumePositionMs = 0L,
                shouldCancel = { generation != preloadGeneration.get() || !coroutineContext.isActive },
            )
            if (res.succeeded) return@coroutineScope
        }

        val targets = listOfNotNull(
            videoStream?.let { it to resolveStreamBudgetBytes(it) },
            audioStream?.let { it to resolveStreamBudgetBytes(it) },
        )
        if (targets.isEmpty()) return@coroutineScope

        val maxBudget = targets.maxOf { it.second }.coerceAtLeast(MIN_VIDEO_PRECACHE_BYTES)
        if (!manifest.isCurrentFor(extractor)) return@coroutineScope
        val upstreamHttp = httpEngine.getMedia3DataSourceFactory(manifest.userAgent)
        val rangeFactory = YouTubeRangeDataSourceFactory(
            upstreamFactory = upstreamHttp,
            poTokenProvider = poTokenProvider,
            initialChunkBytes = maxBudget,
            expectedVisitorData = manifest.visitorDataUsed,
            redirectCache = redirectCache,
            injectPoToken = manifest.supportsWebPoToken,
        )
        val stableUpstreamFactory = StableUriDataSourceFactory(rangeFactory)

        targets.map { (stream, budgetBytes) ->
            async(Dispatchers.IO) {
                val abortHandle = PreloadAbortHandle()
                val cacheDataSourceFactory = CacheDataSource.Factory()
                    .setCache(simpleCache)
                    .setUpstreamDataSourceFactory(abortHandle.wrap(stableUpstreamFactory))
                    .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                precacheStreamHead(
                    videoId = manifest.videoId,
                    stream = stream,
                    cacheDataSourceFactory = cacheDataSourceFactory,
                    generation = generation,
                    targetBytes = budgetBytes,
                    abortHandle = abortHandle,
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
        abortHandle: PreloadAbortHandle? = null,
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
                activeWriters[writer] = abortHandle
                outstandingWriters[writer] = videoId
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
            if (generation == preloadGeneration.get() && coroutineContext.isActive) {
                Log.w(TAG, "Shorts stream precache failed for $videoId itag=${stream.itag}: ${t.javaClass.simpleName}")
            }
        } finally {
            runCatching { cacheDataSource.close() }
            synchronized(activeWriters) {
                activeWriters.remove(writer)
            }
            outstandingWriters.remove(writer)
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

    fun findPrecachedVideoStream(manifest: EngineStreamManifest): EngineStreamFormat? {
        if (manifest.shouldBypassByteCache(PlaybackRole.SHORTS) || manifest.videoStreams.isEmpty()) return null
        val dashVideos = manifest.videoStreams.filter(::hasValidDashRanges)
        if (dashVideos.isEmpty()) return null
        val preferred = selectPreferredShortsVideo(manifest)
        if (preferred != null && hasValidDashRanges(preferred) &&
            hasCachedHeadBytes(simpleCache, manifest.videoId, preferred)
        ) {
            return preferred
        }
        val profile = codecSelector.getProfile()
        val ranked = InMemoryDashBuilder(codecSelector).rankVideoStreams(dashVideos, PREFERRED_SHORTS_HEIGHT, profile)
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
        return InMemoryDashBuilder.selectPreferredAudio(manifest, preferVietnameseAudio)
    }

    fun cancelActivePreloads() {
        cancelActivePreloadsInternal()
    }

    private fun cancelActivePreloadsInternal(synchronousAbort: Boolean = false): Long {
        val (generation, previousJob, writersSnapshot) = synchronized(activeWriters) {
            stages.cancelActive()
            val nextGen = preloadGeneration.incrementAndGet()
            val prevJob = activeJobRef.getAndSet(null)
            val copy = activeWriters.entries.map { it.key to it.value }
            activeWriters.clear()
            Triple(nextGen, prevJob, copy)
        }
        previousJob?.cancel()
        for ((writer, abortHandle) in writersSnapshot) {
            runCatching { writer.cancel() }
            abortHandle?.abort(scope, synchronous = synchronousAbort)
        }
        return generation
    }

    fun release() {
        stages.release()
        cancelActivePreloadsInternal(synchronousAbort = true)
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
            val effectiveBitrate = (stream.bitrate.takeIf { it > 0 } ?: stream.averageBitrate ?: 0).toLong()
            val mediaBytes = (effectiveBitrate * 1_500L / 8_000L).coerceIn(128L * 1024, 384L * 1024)
            val headBytes = headerBytes + mediaBytes
            val requiredBytes = stream.contentLength?.takeIf { it > 0L }?.let { minOf(it, headBytes) } ?: headBytes
            return runCatching {
                simpleCache.isCached(cacheKey, 0L, requiredBytes)
            }.getOrDefault(false)
        }

        internal fun selectPreferredPrecacheVideo(
            manifest: EngineStreamManifest,
            codecSelector: HardwareCodecSelector,
            targetHeight: Int = PREFERRED_SHORTS_HEIGHT,
        ): EngineStreamFormat? {
            val profile = codecSelector.getProfile()
            val dashVideos = manifest.videoStreams.filter(::hasValidDashRanges)
            val baseCandidates = dashVideos.ifEmpty { manifest.videoStreams }
            val eligible = InMemoryDashBuilder(codecSelector).rankVideoStreams(baseCandidates, targetHeight, profile)
            val ranked = eligible.filterNot(InMemoryDashBuilder::isHdrOrTenBitStream).ifEmpty { eligible }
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
