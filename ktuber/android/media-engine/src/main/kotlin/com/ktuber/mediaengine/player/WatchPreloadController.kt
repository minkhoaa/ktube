package com.ktuber.mediaengine.player

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.SimpleCache
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.extractor.isCurrentFor
import com.ktuber.mediaengine.extractor.preloadManifest
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.sabr.SabrCircuitBreaker
import com.ktuber.mediaengine.sabr.cache.SabrPrefetcher
import com.ktuber.mediaengine.sabr.cache.SabrSegmentCache
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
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
import java.io.IOException
import java.io.InterruptedIOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.coroutineContext

@OptIn(UnstableApi::class)
internal class PreloadAbortHandle {
    @Volatile
    var isAborted: Boolean = false
        private set
    private val upstreams = CopyOnWriteArrayList<DataSource>()

    fun wrap(factory: DataSource.Factory): DataSource.Factory = DataSource.Factory {
        val delegate = factory.createDataSource()
        upstreams.add(delegate)
        if (isAborted) {
            runCatching { delegate.close() }
        }
        AbortablePreloadDataSource(delegate, this)
    }

    fun abort(scope: CoroutineScope, synchronous: Boolean = false) {
        isAborted = true
        val snapshot = upstreams.toList()
        if (snapshot.isEmpty()) return
        val closeAll = {
            for (ds in snapshot) {
                runCatching { ds.close() }
            }
        }
        val onMain = runCatching { Looper.myLooper() == Looper.getMainLooper() }.getOrDefault(false)
        if (!synchronous && onMain && scope.coroutineContext[Job]?.isActive == true) {
            scope.launch(Dispatchers.IO) { closeAll() }
        } else {
            closeAll()
        }
    }
}

@OptIn(UnstableApi::class)
private class AbortablePreloadDataSource(
    private val delegate: DataSource,
    private val abortHandle: PreloadAbortHandle,
) : DataSource {
    override fun addTransferListener(transferListener: TransferListener) {
        delegate.addTransferListener(transferListener)
    }

    @Throws(IOException::class)
    override fun open(dataSpec: DataSpec): Long {
        if (abortHandle.isAborted) {
            throw InterruptedIOException("Preload cancelled before open")
        }
        return delegate.open(dataSpec)
    }

    @Throws(IOException::class)
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (abortHandle.isAborted) {
            throw InterruptedIOException("Preload cancelled")
        }
        return delegate.read(buffer, offset, length)
    }

    override fun getUri(): Uri? = delegate.uri

    override fun getResponseHeaders(): Map<String, List<String>> = delegate.responseHeaders

    @Throws(IOException::class)
    override fun close() {
        delegate.close()
    }
}

enum class PrefetchStage {
    ACCEPTED,
    EXTRACTING,
    CACHED,
    PREPARED,
    FRAME_READY,
    FAILED,
    CANCELLED,
}

internal class PrefetchStageHistory(private val lock: Any, private val generation: AtomicLong) {
    private val history = LinkedHashMap<String, PrefetchStage>(256, 0.75f, true)
    private var active = emptySet<String>()
    private var released = false

    fun get(id: String) = synchronized(lock) { history[id] }
    fun snapshot() = synchronized(lock) { history.toMap() }

    fun pin(ids: List<String>, owner: Long) = synchronized(lock) {
        if (!released && generation.get() == owner) active = ids.take(2).toSet()
    }

    fun set(id: String, stage: PrefetchStage, owner: Long = generation.get()) = synchronized(lock) {
        if (released || id.isBlank() || owner != generation.get()) return@synchronized
        if (stage == PrefetchStage.CANCELLED && history[id] != PrefetchStage.EXTRACTING) return@synchronized
        history[id] = stage
        if (history.size > MAX_ENTRIES) history.remove(history.keys.first { it !in active })
        Unit
    }

    fun cancelActive() = synchronized(lock) {
        for (id in active) {
            when (history[id]) {
                PrefetchStage.ACCEPTED, PrefetchStage.EXTRACTING -> history[id] = PrefetchStage.CANCELLED
                else -> Unit
            }
        }
        active = emptySet()
    }

    fun release() = synchronized(lock) {
        released = true
        active = emptySet()
        history.clear()
    }

    companion object {
        const val MAX_ENTRIES = 256
    }
}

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
    private val liveManifestPrefetchCache: LiveManifestPrefetchCache? = null,
    private val sabrCircuitBreaker: SabrCircuitBreaker? = null,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val preloadGeneration = AtomicLong(0L)
    private val activeWriters = mutableMapOf<CacheWriter, PreloadAbortHandle?>()
    private val outstandingWriters = ConcurrentHashMap<CacheWriter, String>()
    private val stages = PrefetchStageHistory(activeWriters, preloadGeneration)
    private var activeJob: Job? = null
    private var activeHead: HeadPrecache? = null
    private val pendingManifests = mutableSetOf<PrimaryPrecache>()
    private var primaryReady: ((EngineStreamManifest) -> Unit)? = null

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

    fun getPrefetchStage(videoId: String): PrefetchStage? = stages.get(videoId.trim())

    fun getPrefetchStages(): Map<String, PrefetchStage> = stages.snapshot()

    fun outstandingWriterCount(): Int = outstandingWriters.size

    fun getOutstandingWriterVideoIds(): Set<String> = outstandingWriters.values.toSet()

    internal fun markPrepared(videoId: String) = stages.set(videoId.trim(), PrefetchStage.PREPARED)

    internal fun markFrameReady(videoId: String) = stages.set(videoId.trim(), PrefetchStage.FRAME_READY)

    fun prefetchWatch(
        videoIds: List<String>,
        precacheFirst: Boolean = true,
        preferVietnameseAudio: Boolean = true,
        roles: Map<String, PlaybackRole> = emptyMap(),
        preferredQualityHeight: Int = 0,
        allowMeteredHeadPrecache: Boolean = false,
        primaryStartPositionMs: Long = 0L,
        primaryPrepared: Boolean = false,
        onSecondaryHeadReady: ((EngineStreamManifest) -> Unit)? = null,
        onPrimaryReady: ((EngineStreamManifest) -> Unit)? = null,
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
        val secondary = secondId?.let { PrimaryPrecache(it, secondRole, preferredQualityHeight, preferVietnameseAudio) }
        val preservePrimary = primary.takeIf { !primaryPrepared && precacheFirst && secondId == null && primaryStartPositionMs == 0L }
        val generation = cancelActivePreloadsInternal(
            preservePrimary, pointerDown = allowMeteredHeadPrecache, onReady = onPrimaryReady,
        ) ?: return true

        fun setStage(id: String, stage: PrefetchStage) = stages.set(id, stage, generation)

        suspend fun fetch(target: PrimaryPrecache): EngineStreamManifest {
            setStage(target.videoId, PrefetchStage.EXTRACTING)
            return try {
                extractor.preloadManifest(target.videoId, target.role)
            } catch (ce: CancellationException) {
                setStage(target.videoId, PrefetchStage.CANCELLED)
                throw ce
            } catch (t: Throwable) {
                setStage(target.videoId, PrefetchStage.FAILED)
                throw t
            } finally {
                synchronized(activeWriters) {
                    if (generation == preloadGeneration.get()) pendingManifests.remove(target)
                }
            }
        }

        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                if (preloadGeneration.get() != generation || isMainBusyProvider()) return@launch
                coroutineScope {
                    val secondDeferred = if (secondary != null) {
                        async(Dispatchers.IO) {
                            if (preloadGeneration.get() != generation || isMainBusyProvider()) return@async null
                            try {
                                fetch(secondary).also { manifest ->
                                    if (preloadGeneration.get() == generation && !isMainBusyProvider()) {
                                        prewarmMediaHost(manifest)
                                    }
                                }
                            } catch (ce: CancellationException) {
                                throw ce
                            } catch (t: Throwable) {
                                Log.w(TAG, "Watch manifest prefetch failed for $secondId: ${t.javaClass.simpleName}")
                                null
                            }
                        }
                    } else {
                        null
                    }

                    val firstManifest = try {
                        if (primaryPrepared || preloadGeneration.get() != generation || isMainBusyProvider()) {
                            null
                        } else {
                            fetch(primary)
                        }
                    } catch (ce: CancellationException) {
                        throw ce
                    } catch (t: Throwable) {
                        Log.w(TAG, "Watch manifest prefetch failed for $firstId: ${t.javaClass.simpleName}")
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
                        if (precacheFirst && firstRole != PlaybackRole.LIVE && !firstManifest.shouldBypassByteCache(firstRole) && budget != null) {
                            fun readyCallback() = synchronized(activeWriters) {
                                primaryReady.takeIf {
                                    preloadGeneration.get() == generation && firstRole == PlaybackRole.WATCH &&
                                        isActive && !isMainBusyProvider()
                                }
                            }
                            val direct = if (budget == HeadBudget.PRIMARY_WIFI &&
                                InMemoryDashBuilder.hasDashCandidates(firstManifest)
                            ) readyCallback() else null
                            if (direct != null) {
                                setStage(firstId, PrefetchStage.CACHED)
                                direct(firstManifest)
                            } else if (primaryStartPositionMs == 0L || runCatching { extractor.getClientConfigStore() }.getOrNull()?.sabrEnabled == true) {
                                if (!allowMeteredHeadPrecache || findPrecachedVideoStream(firstManifest, preferredQualityHeight) == null) {
                                    precacheHead(
                                        firstManifest,
                                        preferVietnameseAudio,
                                        preferredQualityHeight,
                                        budget,
                                        generation,
                                        primary,
                                        resumePositionMs = primaryStartPositionMs,
                                    )
                                }
                                if (findPrecachedVideoStream(firstManifest, preferredQualityHeight) != null ||
                                    hasSabrCachedHead(firstManifest)
                                ) {
                                    setStage(firstId, PrefetchStage.CACHED)
                                }
                                val ready = readyCallback()
                                if (ready != null && budget != HeadBudget.POINTER_DOWN_METERED &&
                                    findPrecachedVideoStream(firstManifest, preferredQualityHeight) != null
                                ) ready(firstManifest)
                            }
                        } else {
                            if (firstRole == PlaybackRole.LIVE || firstManifest.isActiveLive || firstManifest.isUncertainLiveManifest) {
                                liveManifestPrefetchCache?.prefetchForManifest(firstManifest)
                            }
                            setStage(firstId, PrefetchStage.CACHED)
                        }
                    }

                    val secondManifest = secondDeferred?.await()
                    if (secondManifest != null && preloadGeneration.get() == generation && !isMainBusyProvider()) {
                        if (precacheFirst && !secondManifest.shouldBypassByteCache(secondRole) &&
                            secondRole != PlaybackRole.LIVE && isUnmeteredWifiProvider()
                        ) {
                            precacheHead(secondManifest, preferVietnameseAudio, preferredQualityHeight, HeadBudget.SECONDARY_WIFI, generation)
                            if (findPrecachedVideoStream(secondManifest, preferredQualityHeight) != null) {
                                setStage(secondManifest.videoId, PrefetchStage.CACHED)
                            }
                            if (onSecondaryHeadReady != null && secondRole == PlaybackRole.WATCH && isActive &&
                                generation == preloadGeneration.get() && !isMainBusyProvider() && isUnmeteredWifiProvider() &&
                                findPrecachedVideoStream(secondManifest, preferredQualityHeight) != null
                            ) onSecondaryHeadReady(secondManifest)
                        } else {
                            if (secondRole == PlaybackRole.LIVE || secondManifest.isActiveLive || secondManifest.isUncertainLiveManifest) {
                                liveManifestPrefetchCache?.prefetchForManifest(secondManifest)
                            }
                            setStage(secondManifest.videoId, PrefetchStage.CACHED)
                        }
                    }
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.w(TAG, "Watch prefetch failed for $firstId: ${t.javaClass.simpleName}")
            }
        }

        val accepted = synchronized(activeWriters) {
            if (preloadGeneration.get() == generation && !isMainBusyProvider()) {
                stages.pin(cleaned, generation)
                activeJob = job
                if (!primaryPrepared) {
                    pendingManifests.add(primary)
                    setStage(primary.videoId, PrefetchStage.ACCEPTED)
                }
                if (secondary != null) {
                    pendingManifests.add(secondary)
                    setStage(secondary.videoId, PrefetchStage.ACCEPTED)
                }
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
            ?: manifest.dashManifestUrl
            ?: manifest.hlsManifestUrl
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
        resumePositionMs: Long = 0L,
    ) {
        val head = synchronized(activeWriters) {
            if (generation != preloadGeneration.get() || isMainBusyProvider() || activeHead != null) return
            HeadPrecache(manifest.videoId, primary).also { activeHead = it }
        }
        try {
            precacheInitialBytes(
                manifest,
                preferVietnameseAudio,
                preferredQualityHeight,
                budget,
                generation,
                resumePositionMs,
            )
        } finally {
            synchronized(activeWriters) {
                if (activeHead === head && !head.handingOff) activeHead = null
            }
            head.closed.complete(Unit)
        }
    }

    private fun hasSabrCachedHead(manifest: EngineStreamManifest): Boolean {
        val prefix = "sabr:${manifest.videoId}:"
        return runCatching { simpleCache.keys.any { it.startsWith(prefix) } }.getOrDefault(false)
    }

    private suspend fun precacheInitialBytes(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
        preferredQualityHeight: Int,
        budget: HeadBudget,
        generation: Long,
        resumePositionMs: Long = 0L,
    ) = coroutineScope {
        val metered = budget == HeadBudget.FAST_METERED || budget == HeadBudget.POINTER_DOWN_METERED
        val videoHeight = if (metered && preferredQualityHeight == 0) {
            KtuberMedia3Engine.COLD_FAST_START_METERED_MAX_HEIGHT
        } else {
            preferredQualityHeight
        }
        val videoStream = selectPreferredWatchVideo(
            manifest,
            videoHeight,
            capStartupFps = metered && videoHeight == KtuberMedia3Engine.COLD_FAST_START_METERED_MAX_HEIGHT,
            fallbackToLowest = metered && preferredQualityHeight == 0,
        )
        val audioStream = selectPreferredWatchAudio(manifest, preferVietnameseAudio)

        val configStore: com.ktuber.mediaengine.extractor.ClientConfigStore? =
            runCatching { extractor.getClientConfigStore() }.getOrNull()
        if (configStore != null && configStore.sabrEnabled &&
            (sabrCircuitBreaker == null || sabrCircuitBreaker.isAllowed()) &&
            !manifest.serverAbrStreamingUrl.isNullOrBlank() &&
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
                    return httpEngine.postStream(
                        url = url,
                        headers = headers,
                        bodyBytes = body,
                        shouldCancel = shouldCancel,
                        onCallCreated = onAbortHandle,
                    ) { statusCode, stream, abort ->
                        onAbortHandle(abort)
                        if (statusCode !in 200..299) {
                            throw java.io.IOException("SABR prefetch HTTP $statusCode for ${manifest.videoId}")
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
                resumePositionMs = resumePositionMs,
                shouldCancel = { generation != preloadGeneration.get() || !coroutineContext.isActive },
            )
            if (res.succeeded) return@coroutineScope
        }
        if (resumePositionMs > 0L) return@coroutineScope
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
                    targetBytes = budgetBytes,
                    generation = generation,
                    abortHandle = abortHandle,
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
        abortHandle: PreloadAbortHandle? = null,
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
            Log.d(TAG, "Watch precached ${desiredBytes / 1024}KiB for $videoId itag=${stream.itag}")
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            if (generation == preloadGeneration.get() && coroutineContext.isActive && !isMainBusyProvider()) {
                Log.w(TAG, "Watch stream precache failed for $videoId itag=${stream.itag}: ${t.javaClass.simpleName}")
            }
        } finally {
            runCatching { cacheDataSource.close() }
            synchronized(activeWriters) {
                activeWriters.remove(writer)
            }
            outstandingWriters.remove(writer)
        }
    }

    fun findPrecachedVideoStream(manifest: EngineStreamManifest, preferredQualityHeight: Int = 0): EngineStreamFormat? {
        if (manifest.shouldBypassByteCache(PlaybackRole.WATCH) || manifest.videoStreams.isEmpty()) return null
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
        fallbackToLowest: Boolean = false,
    ): EngineStreamFormat? {
        if (preferredQualityHeight > 0) {
            val profile = codecSelector.getProfile()
            val ranked = InMemoryDashBuilder(codecSelector).rankVideoStreams(
                manifest.videoStreams.filter(ShortsPreloadController::hasValidDashRanges),
                preferredQualityHeight,
                profile,
            )
            val eligible = ranked.filter { HardwareCodecSelector.effectiveResolutionTier(it) in 1..preferredQualityHeight }
                .ifEmpty {
                    if (!fallbackToLowest) return null
                    val minTier = ranked.filter { HardwareCodecSelector.effectiveResolutionTier(it) > 0 }
                        .minOfOrNull(HardwareCodecSelector::effectiveResolutionTier) ?: return null
                    ranked.filter { HardwareCodecSelector.effectiveResolutionTier(it) == minTier }
                }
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

    suspend fun handoffOrCancelForPlayback(videoId: String, maxWaitMs: Long = 16L) {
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
            cancelActivePreloadsInternal(expectedGeneration = generation)
        }
        if (!committed) withTimeoutOrNull(8L) { head.closed.await() }
    }

    fun cancelActivePreloads() {
        cancelActivePreloadsInternal()
    }

    private fun cancelActivePreloadsInternal(
        preservePrimary: PrimaryPrecache? = null,
        expectedGeneration: Long? = null,
        pointerDown: Boolean = false,
        onReady: ((EngineStreamManifest) -> Unit)? = null,
        synchronousAbort: Boolean = false,
    ): Long? {
        val (generation, previousJob, writersSnapshot) = synchronized(activeWriters) {
            if (expectedGeneration != null && expectedGeneration != preloadGeneration.get()) return null
            if (preservePrimary != null && activeJob?.isActive == true && !isMainBusyProvider() &&
                (activeHead?.primary == preservePrimary ||
                    (pointerDown && (preservePrimary in pendingManifests || activeHead?.videoId == preservePrimary.videoId)))
            ) {
                if (onReady != null) primaryReady = onReady
                return null
            }

            primaryReady = onReady
            stages.cancelActive()
            val nextGen = preloadGeneration.incrementAndGet()
            val prevJob = activeJob
            activeJob = null
            activeHead = null
            pendingManifests.clear()
            val snapshot = activeWriters.entries.map { it.key to it.value }
            activeWriters.clear()
            Triple(nextGen, prevJob, snapshot)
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
