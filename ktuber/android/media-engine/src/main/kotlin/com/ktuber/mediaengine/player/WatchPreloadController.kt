package com.ktuber.mediaengine.player

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.SimpleCache
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import com.ktuber.mediaengine.upstream.RedirectUrlCache
import com.ktuber.mediaengine.upstream.YouTubeRangeDataSourceFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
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
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.coroutineContext

/**
 * Viewport-idle Watch feed smart prefetcher sharing the single `:media-engine` [SimpleCache]:
 * - Hard-capped at at most 2 videos (`videoIds.take(2)`).
 * - Cancels stale generations and in-flight [CacheWriter]s when the viewport changes or `"main"`
 *   starts playback, but hands off an active byte preload for the tapped video.
 * - Skips completely when `"main"` is currently preparing/loading (`isMainBusyProvider() == true`)
 *   so prefetching NEVER competes with active video startup.
 * - Prefetches InnerTube manifests under each candidate's playback role on any network
 *   (automatically triggering dual-socket `/generate_204` prewarm on the GGC host).
 * - On unmetered Wi-Fi, warms the primary video's Segment 0 and then a smaller head for video #2.
 *   On fast metered networks, warms a compact primary head; other metered idle prefetch is manifest-only.
 */
@OptIn(UnstableApi::class)
class WatchPreloadController(
    context: Context,
    private val extractor: InnerTubeExtractor,
    private val httpEngine: UnifiedHttpEngine,
    private val poTokenProvider: PoTokenProvider,
    private val simpleCache: SimpleCache,
    private val codecSelector: HardwareCodecSelector,
    private val videoPrecacheBytes: Long = DEFAULT_WATCH_VIDEO_PRECACHE_BYTES,
    private val audioPrecacheBytes: Long = DEFAULT_WATCH_AUDIO_PRECACHE_BYTES,
    private val isUnmeteredWifiProvider: () -> Boolean = { isUnmeteredWifi(context.applicationContext) },
    private val isMainBusyProvider: () -> Boolean = { false },
    private val redirectCache: RedirectUrlCache = RedirectUrlCache(),
    private val isFastMeteredProvider: () -> Boolean = { isFastNonDataSaverMetered(context.applicationContext) },
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val preloadGeneration = AtomicLong(0L)
    private val activeWriters = mutableSetOf<CacheWriter>()
    // Guard the job, active head and writer registration with the same lock.
    private var activeJob: Job? = null
    private var activeHead: HeadPrecache? = null

    private class HeadPrecache(val videoId: String, val primary: PrimaryPrecache?) {
        val closed = CompletableDeferred<Unit>()
        var handingOff = false
    }

    private data class PrimaryPrecache(
        val videoId: String,
        val role: PlaybackRole,
        val qualityHeight: Int,
        val preferVietnamese: Boolean,
    )

    private enum class HeadBudget { PRIMARY_WIFI, SECONDARY_WIFI, FAST_METERED, POINTER_DOWN_METERED }

    internal fun currentGeneration(): Long = preloadGeneration.get()

    fun prefetchWatch(
        videoIds: List<String>,
        precacheFirst: Boolean = true,
        preferVietnameseAudio: Boolean = true,
        roles: Map<String, PlaybackRole> = emptyMap(),
        preferredQualityHeight: Int = 0,
        allowMeteredHeadPrecache: Boolean = false,
    ): Boolean {
        val cleaned = videoIds
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .take(MAX_WATCH_PREFETCH_VIDEOS)
        if (isMainBusyProvider()) return false
        if (cleaned.isEmpty()) {
            cancelActivePreloads()
            return false
        }

        val firstId = cleaned[0]
        val firstRole = roles[firstId] ?: PlaybackRole.WATCH
        val secondId = cleaned.getOrNull(1)
        val secondRole = secondId?.let(roles::get) ?: PlaybackRole.WATCH
        val primary = PrimaryPrecache(firstId, firstRole, preferredQualityHeight, preferVietnameseAudio)
        val preservePrimary = primary.takeIf { precacheFirst && secondId == null }
        val generation = cancelActivePreloadsInternal(preservePrimary) ?: return true

        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                if (preloadGeneration.get() != generation || isMainBusyProvider()) return@launch
                coroutineScope {
                    val secondDeferred = if (secondId != null) {
                        async(Dispatchers.IO) {
                            if (preloadGeneration.get() != generation || isMainBusyProvider()) return@async null
                            try {
                                extractor.getManifest(secondId, secondRole).also { manifest ->
                                    if (preloadGeneration.get() == generation && !isMainBusyProvider()) {
                                        prewarmMediaHost(manifest)
                                    }
                                }
                            } catch (ce: CancellationException) {
                                throw ce
                            } catch (t: Throwable) {
                                Log.w(TAG, "Watch manifest prefetch failed for $secondId: ${t.message}")
                                null
                            }
                        }
                    } else {
                        null
                    }

                    val firstManifest = try {
                        if (preloadGeneration.get() != generation || isMainBusyProvider()) {
                            null
                        } else {
                            extractor.getManifest(firstId, firstRole)
                        }
                    } catch (ce: CancellationException) {
                        throw ce
                    } catch (t: Throwable) {
                        Log.w(TAG, "Watch manifest prefetch failed for $firstId: ${t.message}")
                        null
                    }

                    if (firstManifest != null &&
                        preloadGeneration.get() == generation &&
                        !isMainBusyProvider()
                    ) {
                        prewarmMediaHost(firstManifest)
                        val budget = when {
                            isUnmeteredWifiProvider() -> HeadBudget.PRIMARY_WIFI
                            isFastMeteredProvider() -> HeadBudget.FAST_METERED
                            allowMeteredHeadPrecache -> HeadBudget.POINTER_DOWN_METERED
                            else -> null
                        }
                        if (precacheFirst && firstRole != PlaybackRole.LIVE && !firstManifest.isLive && budget != null) {
                            precacheHead(firstManifest, preferVietnameseAudio, preferredQualityHeight, budget, generation, primary)
                        }
                    }

                    val secondManifest = secondDeferred?.await()
                    if (precacheFirst && secondManifest != null && !secondManifest.isLive &&
                        secondRole != PlaybackRole.LIVE && preloadGeneration.get() == generation &&
                        !isMainBusyProvider() && isUnmeteredWifiProvider()
                    ) {
                        precacheHead(secondManifest, preferVietnameseAudio, preferredQualityHeight, HeadBudget.SECONDARY_WIFI, generation)
                    }
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.w(TAG, "Watch prefetch failed for $firstId: ${t.message}")
            }
        }

        val accepted = synchronized(activeWriters) {
            if (preloadGeneration.get() == generation && !isMainBusyProvider()) {
                activeJob = job
                true
            } else {
                false
            }
        }
        if (accepted) {
            job.start()
            return true
        }
        job.cancel()
        return false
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

    private suspend fun precacheHead(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
        preferredQualityHeight: Int,
        budget: HeadBudget,
        generation: Long,
        primary: PrimaryPrecache? = null,
    ) {
        val head = synchronized(activeWriters) {
            if (generation != preloadGeneration.get() || isMainBusyProvider() || activeHead != null) return
            HeadPrecache(manifest.videoId, primary).also { activeHead = it }
        }
        try {
            precacheInitialBytes(manifest, preferVietnameseAudio, preferredQualityHeight, budget, generation)
        } finally {
            // coroutineScope has joined both CacheWriters, including their DataSource.close().
            synchronized(activeWriters) {
                if (activeHead === head && !head.handingOff) activeHead = null
            }
            head.closed.complete(Unit)
        }
    }

    private suspend fun precacheInitialBytes(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
        preferredQualityHeight: Int,
        budget: HeadBudget,
        generation: Long,
    ) = coroutineScope {
        val metered = budget == HeadBudget.FAST_METERED || budget == HeadBudget.POINTER_DOWN_METERED
        val videoHeight = if (metered && preferredQualityHeight == 0) {
            KtuberMedia3Engine.COLD_FAST_START_METERED_MAX_HEIGHT
        } else {
            preferredQualityHeight
        }
        val videoStream = selectPreferredWatchVideo(manifest, videoHeight, capStartupFps = metered && videoHeight == 480)
        val audioStream = selectPreferredWatchAudio(manifest, preferVietnameseAudio)
        val targets = listOfNotNull(
            videoStream?.let { stream ->
                stream to when (budget) {
                    HeadBudget.PRIMARY_WIFI -> if (videoPrecacheBytes == DEFAULT_WATCH_VIDEO_PRECACHE_BYTES) {
                        computeVideoPrecacheBytes(stream)
                    } else {
                        videoPrecacheBytes
                    }
                    HeadBudget.SECONDARY_WIFI -> SECONDARY_VIDEO_PRECACHE_BYTES
                    HeadBudget.FAST_METERED -> 256L * 1024L
                    HeadBudget.POINTER_DOWN_METERED -> 128L * 1024L
                }
            },
            audioStream?.let { stream ->
                stream to when (budget) {
                    HeadBudget.PRIMARY_WIFI -> audioPrecacheBytes
                    HeadBudget.SECONDARY_WIFI -> SECONDARY_AUDIO_PRECACHE_BYTES
                    HeadBudget.FAST_METERED -> 64L * 1024L
                    HeadBudget.POINTER_DOWN_METERED -> 32L * 1024L
                }
            },
        )
        if (targets.isEmpty()) return@coroutineScope

        val maxBudget = targets.maxOf { it.second }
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
                    targetBytes = budgetBytes,
                    generation = generation,
                )
            }
        }.awaitAll()
    }

    internal suspend fun precacheStreamHead(
        videoId: String,
        stream: EngineStreamFormat,
        cacheDataSourceFactory: CacheDataSource.Factory,
        targetBytes: Long,
        generation: Long = preloadGeneration.get(),
    ) {
        if (stream.url.isBlank() || targetBytes <= 0L) return
        if (generation != preloadGeneration.get() || !coroutineContext.isActive) {
            return
        }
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
            if (generation == preloadGeneration.get() &&
                coroutineContext.isActive &&
                (!isMainBusyProvider() || (activeHead?.videoId == videoId && activeHead?.handingOff == true))
            ) {
                activeWriters.add(writer)
                true
            } else {
                false
            }
        }
        if (!registered) return
        try {
            writer.cache()
            Log.d(TAG, "Watch precached ${desiredBytes / 1024}KiB for $videoId itag=${stream.itag}")
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            // Isolate per-stream I/O failures so an audio/video hiccup never aborts its sibling
            // stream or the second video's manifest prefetch inside the enclosing coroutineScope.
            if (generation == preloadGeneration.get() && coroutineContext.isActive && !isMainBusyProvider()) {
                Log.w(TAG, "Watch stream precache failed for $videoId itag=${stream.itag}: ${t.message}")
            }
        } finally {
            // CacheWriter closes on success and IOException; also release the hole on unexpected errors.
            runCatching { cacheDataSource.close() }
            synchronized(activeWriters) {
                activeWriters.remove(writer)
            }
        }
    }

    /**
     * Checks whether any adaptive video stream has a useful media head cached so `"main"`
     * can use that representation on the first chunk without changing the adaptive group.
     * With a requested quality, only steer to the representation picked for that quality.
     */
    fun findPrecachedVideoStream(manifest: EngineStreamManifest, preferredQualityHeight: Int = 0): EngineStreamFormat? {
        if (manifest.isLive || manifest.videoStreams.isEmpty()) return null
        val dashVideos = manifest.videoStreams.filter(ShortsPreloadController::hasValidDashRanges)
        if (dashVideos.isEmpty()) return null
        val preferred = selectPreferredWatchVideo(manifest, preferredQualityHeight)
        if (preferred != null && ShortsPreloadController.hasValidDashRanges(preferred) &&
            ShortsPreloadController.hasCachedHeadBytes(simpleCache, manifest.videoId, preferred)
        ) {
            return preferred
        }
        if (preferredQualityHeight > 0) return null
        val profile = codecSelector.getProfile()
        val ranked = InMemoryDashBuilder(codecSelector).rankVideoStreams(dashVideos, PREFERRED_WATCH_PRECACHE_HEIGHT, profile)
        return ranked.firstOrNull {
            ShortsPreloadController.hasCachedHeadBytes(simpleCache, manifest.videoId, it)
        }
    }

    internal fun selectPreferredWatchVideo(
        manifest: EngineStreamManifest,
        preferredQualityHeight: Int = 0,
        capStartupFps: Boolean = false,
    ): EngineStreamFormat? {
        if (preferredQualityHeight > 0) {
            val profile = codecSelector.getProfile()
            val eligible = InMemoryDashBuilder(codecSelector).rankVideoStreams(
                manifest.videoStreams.filter(ShortsPreloadController::hasValidDashRanges),
                preferredQualityHeight,
                profile,
            ).filter { HardwareCodecSelector.effectiveResolutionTier(it) in 1..preferredQualityHeight }
            val startup = if (capStartupFps) eligible.filter(ShortsPreloadController::isLowFpsStream).ifEmpty { eligible }
            else eligible
            val target = startup.maxOfOrNull(HardwareCodecSelector::effectiveResolutionTier) ?: return null
            return startup.firstOrNull { HardwareCodecSelector.effectiveResolutionTier(it) == target }
        }
        return ShortsPreloadController.selectPreferredPrecacheVideo(
            manifest = manifest,
            codecSelector = codecSelector,
            targetHeight = PREFERRED_WATCH_PRECACHE_HEIGHT,
        )
    }

    internal fun selectPreferredWatchAudio(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
    ): EngineStreamFormat? {
        return InMemoryDashBuilder.selectPreferredAudio(manifest, preferVietnameseAudio)
    }

    suspend fun handoffOrCancelForPlayback(videoId: String, maxWaitMs: Long = 150L) {
        val (generation, head) = synchronized(activeWriters) {
            preloadGeneration.get() to activeHead?.takeIf { it.videoId == videoId }?.also { it.handingOff = true }
        }
        if (head == null) {
            cancelActivePreloadsInternal(expectedGeneration = generation)
            return
        }
        val committed = try {
            withTimeoutOrNull(maxWaitMs) { head.closed.await() } != null
        } finally {
            // Also stops unrelated manifest prefetches and prevents starting the next head.
            cancelActivePreloadsInternal(expectedGeneration = generation)
        }
        if (!committed) withTimeoutOrNull(50L) { head.closed.await() }
    }

    fun cancelActivePreloads() {
        cancelActivePreloadsInternal()
    }

    private fun cancelActivePreloadsInternal(
        preservePrimary: PrimaryPrecache? = null,
        expectedGeneration: Long? = null,
    ): Long? {
        val (generation, previousJob) = synchronized(activeWriters) {
            if (expectedGeneration != null && expectedGeneration != preloadGeneration.get()) return null
            if (preservePrimary != null && activeHead?.primary == preservePrimary &&
                activeJob?.isActive == true && !isMainBusyProvider()
            ) return null

            val nextGen = preloadGeneration.incrementAndGet()
            val prevJob = activeJob
            activeJob = null
            activeHead = null
            activeWriters.forEach(CacheWriter::cancel)
            activeWriters.clear()
            nextGen to prevJob
        }
        previousJob?.cancel()
        return generation
    }

    fun release() {
        cancelActivePreloads()
        scope.cancel()
    }

    companion object {
        private const val TAG = "WatchPreloadController"
        const val MAX_WATCH_PREFETCH_VIDEOS = 2
        const val DEFAULT_WATCH_VIDEO_PRECACHE_BYTES = 512L * 1024L
        const val DEFAULT_WATCH_AUDIO_PRECACHE_BYTES = 128L * 1024L
        private const val MAX_WATCH_VIDEO_PRECACHE_BYTES = 896L * 1024L
        private const val SECONDARY_VIDEO_PRECACHE_BYTES = 384L * 1024L
        private const val SECONDARY_AUDIO_PRECACHE_BYTES = 96L * 1024L
        private const val SEGMENT_ZERO_SECONDS = 5L
        private const val PREFERRED_WATCH_PRECACHE_HEIGHT = 720

        internal fun computeVideoPrecacheBytes(stream: EngineStreamFormat): Long {
            val initEnd = stream.initRange?.end?.coerceAtLeast(0L) ?: 0L
            val indexEnd = stream.indexRange?.end?.coerceAtLeast(0L) ?: 0L
            val headerEnd = maxOf(initEnd, indexEnd) + if (initEnd > 0L || indexEnd > 0L) 1L else 0L
            val effectiveBitrate = (stream.bitrate.takeIf { it > 0 } ?: stream.averageBitrate ?: 0)
                .coerceAtLeast(0).toLong()
            val estimate = headerEnd + effectiveBitrate * SEGMENT_ZERO_SECONDS / 8L
            val budget = estimate.coerceIn(DEFAULT_WATCH_VIDEO_PRECACHE_BYTES, MAX_WATCH_VIDEO_PRECACHE_BYTES)
            return stream.contentLength?.takeIf { it > 0L }?.let { minOf(it, budget) } ?: budget
        }

        internal fun isFastNonDataSaverMetered(context: Context): Boolean = runCatching {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return@runCatching false
            val network = cm.activeNetwork ?: return@runCatching false
            val caps = cm.getNetworkCapabilities(network) ?: return@runCatching false
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) &&
                cm.restrictBackgroundStatus != ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_CONGESTED) &&
                caps.linkDownstreamBandwidthKbps >= 5_000
        }.getOrDefault(false)

        internal fun isUnmeteredWifi(context: Context): Boolean {
            return runCatching {
                val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                    ?: return@runCatching false
                val activeNetwork = cm.activeNetwork ?: return@runCatching false
                val caps = cm.getNetworkCapabilities(activeNetwork) ?: return@runCatching false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            }.getOrDefault(false)
        }
    }
}
