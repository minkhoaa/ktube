package com.ktuber.mediaengine.player

import android.content.Context
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.ForwardingTimeline
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.source.WrappingMediaSource
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.Allocator
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.sabr.HlsAndProgressiveStreamSourceProvider
import com.ktuber.mediaengine.sabr.InMemoryDashStreamSourceProvider
import com.ktuber.mediaengine.sabr.KtuberLoadErrorHandlingPolicy
import com.ktuber.mediaengine.sabr.SabrStreamSourceProvider
import com.ktuber.mediaengine.sabr.StreamSourceResolver
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import com.ktuber.mediaengine.upstream.RedirectUrlCache
import com.ktuber.mediaengine.upstream.YouTubeRangeDataSourceFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicBoolean

data class PlayVideoRequest(
    val slot: String,
    val videoId: String,
    val role: PlaybackRole = PlaybackRole.WATCH,
    val title: String? = null,
    val author: String? = null,
    val thumbnailUrl: String? = null,
    val preferredQualityHeight: Int? = null,
    val preferVietnameseAudio: Boolean = true,
    val autoPlay: Boolean = true,
    val loop: Boolean = false,
    val localUri: String? = null,
    val isAudioOnly: Boolean = false,
    val forceRefresh: Boolean = false,
    val startPositionMs: Long = 0L,
)

data class PrepareNextShortRequest(
    val videoId: String,
    val title: String? = null,
    val author: String? = null,
    val thumbnailUrl: String? = null,
    val preferVietnameseAudio: Boolean = true,
)

data class ActivatePreparedShortRequest(
    val videoId: String,
    val title: String? = null,
    val author: String? = null,
    val thumbnailUrl: String? = null,
    val preferVietnameseAudio: Boolean = true,
    val loop: Boolean = true,
)

data class SlotInitializeInfo(
    val transport: String,
    val hwAv1: Boolean,
    val hwVp9: Boolean,
)

interface EngineEventListener {
    fun onEngineEvent(event: Map<String, Any?>)
    fun onVideoSizeChanged(slot: String, width: Int, height: Int) {}
    fun onPlaybackActiveChanged(slot: String, isPlaying: Boolean) {}
    @OptIn(UnstableApi::class)
    fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {}
    fun onSlotPlayerDisposed(slot: String) {}
}

/**
 * Process-wide singleton holder so Flutter's [KtuberPlayerPlugin] and Android's
 * [KtuberMediaSessionService] bind to the exact same [KtuberMedia3Engine] instance
 * (enabling seamless background playback, lockscreen controls, and PiP without duplicating
 * caches, QUIC engines, or ExoPlayer instances).
 */
@OptIn(UnstableApi::class)
object KtuberEngineHolder {
    @Volatile
    private var instance: KtuberMedia3Engine? = null
    private val lock = Any()

    fun getOrCreate(context: Context): KtuberMedia3Engine {
        instance?.let { return it }
        return synchronized(lock) {
            instance ?: KtuberMedia3Engine(context.applicationContext).also { instance = it }
        }
    }

    fun getOrNull(): KtuberMedia3Engine? = instance

    fun release() {
        synchronized(lock) {
            instance?.releaseAll()
            instance = null
        }
    }
}

/**
 * Standalone Kotlin Media3 playback engine for Option B+ (zero Flutter imports!).
 *
 * Manages 2 independent playback slots (`"main"` and `"shorts"`) sharing ONE:
 * - [UnifiedHttpEngine] (API 34+ HttpEngine / GMS Cronet / OkHttp H2)
 * - [PoTokenProvider] (background BotGuard GVS token)
 * - [InnerTubeExtractor] (manifest cache + single-flight dedup)
 * - [SimpleCache] (150 MB LRU)
 * - [DefaultBandwidthMeter]
 * - [HardwareCodecSelector] (warmed on background thread)
 *
 * Enforces strict main-looper confinement for all [ExoPlayer] calls and strict audio
 * exclusivity between `"main"` and `"shorts"` so audio NEVER overlaps.
 */
@OptIn(UnstableApi::class)
class KtuberMedia3Engine internal constructor(
    context: Context,
    cacheDir: File? = null,
    httpEngineOverride: UnifiedHttpEngine? = null,
    poTokenProviderOverride: PoTokenProvider? = null,
    extractorOverride: InnerTubeExtractor? = null,
    codecSelectorOverride: HardwareCodecSelector? = null,
    telemetryOverride: PlaybackTelemetry? = null,
    isUnmeteredWifiOverride: (() -> Boolean)? = null,
    private val playerFactoryOverride: (() -> ExoPlayer)? = null,
) {
    constructor(
        context: Context,
        cacheDir: File? = null,
    ) : this(
        context = context,
        cacheDir = cacheDir,
        httpEngineOverride = null,
        poTokenProviderOverride = null,
        extractorOverride = null,
        codecSelectorOverride = null,
        telemetryOverride = null,
        isUnmeteredWifiOverride = null,
    )

    private val appContext: Context = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val engineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val httpEngine: UnifiedHttpEngine = httpEngineOverride ?: UnifiedHttpEngine(appContext)
    val poTokenProvider: PoTokenProvider = poTokenProviderOverride
        ?: PoTokenProvider(appContext, httpEngine, isPlaybackStarting = ::isPlaybackStarting)
    val extractor: InnerTubeExtractor = extractorOverride ?: InnerTubeExtractor(appContext, httpEngine, poTokenProvider)
    val bandwidthMeter: DefaultBandwidthMeter = DefaultBandwidthMeter.Builder(appContext).build()
    val codecSelector: HardwareCodecSelector = codecSelectorOverride ?: HardwareCodecSelector(
        displayHdrSupported = { probeDisplayHdrSupport(appContext) },
    )
    val telemetry: PlaybackTelemetry = telemetryOverride ?: PlaybackTelemetry()

    val simpleCache: SimpleCache = createSimpleCache(appContext, cacheDir)
    private val redirectCache = RedirectUrlCache()
    val dashBuilder: InMemoryDashBuilder = InMemoryDashBuilder(codecSelector)
    val sabrProvider: SabrStreamSourceProvider = SabrStreamSourceProvider(enabled = false)

    private val unmeteredWifi = isUnmeteredWifiOverride ?: { WatchPreloadController.isUnmeteredWifi(appContext) }
    fun canPreloadShortsBytes() = unmeteredWifi()

    val shortsPreloadController: ShortsPreloadController = ShortsPreloadController(
        extractor = extractor,
        httpEngine = httpEngine,
        poTokenProvider = poTokenProvider,
        simpleCache = simpleCache,
        codecSelector = codecSelector,
        isUnmeteredWifiProvider = unmeteredWifi,
        shouldSkipBytePrecache = { videoId -> isStandbyShortsHoldingOrPreparing(videoId) },
        redirectCache = redirectCache,
    )

    val watchPreloadController: WatchPreloadController = WatchPreloadController(
        context = appContext,
        extractor = extractor,
        httpEngine = httpEngine,
        poTokenProvider = poTokenProvider,
        simpleCache = simpleCache,
        codecSelector = codecSelector,
        isUnmeteredWifiProvider = unmeteredWifi,
        isMainBusyProvider = { isMainSlotLoading() },
        redirectCache = redirectCache,
    )

    private val listeners = CopyOnWriteArraySet<EngineEventListener>()
    private val slots = ConcurrentHashMap<String, SlotHolder>()

    // Allocated on the main looper across holders, including Shorts swaps and slot recreation.
    private var nextGeneration = 0L

    private inner class SlotHolder(
        @Volatile var slot: String,
    ) {
        var player: ExoPlayer? = null
        var trackSelector: DefaultTrackSelector? = null
        var effects = SessionAudioEffects()
        @Volatile var isAudioOnly = false
        var attachedSurface: Surface? = null
        var surfaceAttachedToPlayer: Surface? = null
        var textureId: Long? = null
        var currentManifest: EngineStreamManifest? = null
        @Volatile var currentVideoId: String? = null
        var currentTitle: String? = null
        var currentAuthor: String? = null
        var currentThumbnailUrl: String? = null
        var currentRole: PlaybackRole = PlaybackRole.WATCH
        var lastPlayRequest: PlayVideoRequest? = null
        @Volatile var preparedVideoId: String? = null
        @Volatile var isPreparingNewSource: Boolean = false
        @Volatile var pausedWhilePreparing: Boolean = false
        var resumedWhilePreparing: Boolean = false
        var isOfflinePlayback: Boolean = false
        var isRefreshingPausedFrame: Boolean = false
        @Volatile var isFirstFrameRendered: Boolean = false
        var isExplicitQualitySelection: Boolean = false
        @Volatile var terminalErrorMessage: String? = null
        var awaitingRecoveryPlayback = false
        var tracksDiscovered = false
        var mutedForStandby: Boolean = false
        var recoveryJob: Job? = null
        var selectedQualityLabel: String = QUALITY_AUTO
        var selectedAudioTrackId: String? = null
        var requestedAudioTrackId: String? = null
        var requestedAudioLanguage: String? = null
        var appliedAudioOverrideKey: String? = null
        var precachedStartupVideo: EngineStreamFormat? = null
        var coldFastStartCapActive: Boolean = false
        var standbyCodec: String? = null
        var standbyDecoderInitDurationMs: Long? = null
        var standbyVideoFormat: Format? = null
        var standbyRetryCount = 0
        var standbySourceProvider: String? = null
        var standbyManifestCacheHit: Boolean = false
        var standbyPoTokenPresent: Boolean = false
        @Volatile var standbyFirstByteReceived: Boolean = false
        var preferredQualityHeight: Int = 0
        var preferVietnameseAudio: Boolean = true
        var lastVideoWidth: Int = 0
        var lastVideoHeight: Int = 0
        @Volatile var lastEmittedStatus: String = STATUS_IDLE
        @Volatile var playGeneration = 0L
            private set

        fun beginGeneration(): Long {
            playGeneration = ++nextGeneration
            terminalErrorMessage = null
            awaitingRecoveryPlayback = false
            coldFastStartCapActive = false
            return playGeneration
        }

        var progressTickerRunning: Boolean = false

        val progressRunnable: Runnable = object : Runnable {
            override fun run() {
                val p = player
                if (!progressTickerRunning || p == null || isPreparingNewSource || slot == SLOT_SHORTS_NEXT) {
                    progressTickerRunning = false
                    return
                }
                emitProgress(this@SlotHolder, p)
                if (p.isPlaying || p.playbackState == Player.STATE_BUFFERING) {
                    mainHandler.postDelayed(this, PROGRESS_INTERVAL_MS)
                } else {
                    progressTickerRunning = false
                }
            }
        }
    }

    init {
        // Warm codec cache (NORM_PRIORITY) and YouTube QUIC host on startup (0ms critical path).
        // PoToken WebView warm-up is deferred ~1.2s by KtuberPlayerPlugin after attach so it
        // never contends with Flutter cold-start Frame 1.
        codecSelector.warmUpAsync()
        runCatching { httpEngine.prewarmHost("www.youtube.com") }
    }

    fun addListener(listener: EngineEventListener) {
        listeners.add(listener)
    }

    fun removeListener(listener: EngineEventListener) {
        listeners.remove(listener)
    }

    private var wakeMode = C.WAKE_MODE_NETWORK
    private val releaseIdleStandby = Runnable { releaseStandbyShorts() }

    fun setBackgroundPlaybackEnabled(enabled: Boolean) {
        postOrRunOnMain {
            wakeMode = if (enabled) C.WAKE_MODE_NETWORK else C.WAKE_MODE_NONE
            slots[SLOT_MAIN]?.player?.setWakeMode(wakeMode)
        }
    }

    fun getCacheSizeBytes(): Long = simpleCache.cacheSpace

    // A lookup only. Opening the download sheet must never start extraction here.
    fun getCachedManifestFormats(videoId: String): EngineStreamManifest? {
        val id = videoId.trim()
        val active = slots.values.firstNotNullOfOrNull { holder ->
            holder.currentManifest?.takeIf {
                it.videoId == id && it.expiresAtMs > System.currentTimeMillis()
            }
        }
        return active ?: extractor.getCachedManifest(id)
    }

    fun clearCache(): Boolean {
        shortsPreloadController.cancelActivePreloads()
        watchPreloadController.cancelActivePreloads()
        extractor.clearCache()
        // Keep the live SimpleCache and its database open for existing readers.
        simpleCache.keys.toList().forEach(simpleCache::removeResource)
        return true
    }

    fun setAudioOnlyMode(slot: String, enabled: Boolean): Boolean {
        val key = normalizeSlot(slot)
        runOnMainBlocking {
            val player = getOrCreatePlayerOnMain(key)
            val holder = slots.getValue(key)
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, enabled).build()
            holder.isAudioOnly = enabled
            if (key == SLOT_MAIN && enabled) watchPreloadController.cancelActivePreloads()
            emitTracksChanged(holder, player.currentTracks)
        }
        return true
    }

    fun getCodecProfile(): HardwareCodecProfile = codecSelector.getProfile()

    /**
     * Initializes (or returns existing) slot resources. Safe to call from main thread.
     */
    fun initializeSlot(slot: String): SlotInitializeInfo {
        val normalized = normalizeSlot(slot)
        runOnMainBlocking {
            getOrCreatePlayerOnMain(normalized)
        }
        val profile = codecSelector.getCachedProfileOrFallback()
        return SlotInitializeInfo(
            transport = httpEngine.activeTransport,
            hwAv1 = profile.hwAv1,
            hwVp9 = profile.hwVp9,
        )
    }

    /**
     * Returns an active playback snapshot for [slot] if it currently holds a non-idle video
     * (used to seamlessly restore Flutter Watch / Miniplayer UI after Activity recreation during
     * Background Play), or `null` if the slot is idle or empty.
     */
    fun getSlotSnapshot(slot: String): Map<String, Any?>? {
        val normalized = normalizeSlot(slot)
        var snapshot: Map<String, Any?>? = null
        runOnMainBlocking {
            val holder = slots[normalized] ?: return@runOnMainBlocking
            val videoId = holder.currentVideoId?.takeIf { it.isNotBlank() } ?: return@runOnMainBlocking
            val player = holder.player
            val status = when {
                holder.terminalErrorMessage != null -> STATUS_ERROR
                holder.isPreparingNewSource -> STATUS_LOADING
                player != null -> derivePlayerStatus(player)
                else -> holder.lastEmittedStatus
            }
            if (status == STATUS_IDLE) return@runOnMainBlocking

            val manifest = holder.currentManifest
            val positionMs = player?.currentPosition?.coerceAtLeast(0L) ?: 0L
            val durationMs = player?.duration?.takeIf { it != C.TIME_UNSET && it >= 0L }
                ?: manifest?.durationMs?.takeIf { it > 0L }
                ?: 0L
            val width = holder.lastVideoWidth.takeIf { it > 0 }
                ?: player?.videoSize?.width?.coerceAtLeast(0)
                ?: 0
            val height = holder.lastVideoHeight.takeIf { it > 0 }
                ?: player?.videoSize?.height?.coerceAtLeast(0)
                ?: 0
            val tracks = player?.currentTracks ?: Tracks.EMPTY
            val availableQualities = availableQualities(holder, tracks)
            val availableAudioTracks = availableAudioTracks(holder, tracks)

            snapshot = linkedMapOf<String, Any?>(
                "videoId" to videoId,
                "playGeneration" to holder.playGeneration,
                "playbackRate" to (player?.playbackParameters?.speed?.toDouble() ?: 1.0),
                "isLooping" to (player?.repeatMode == Player.REPEAT_MODE_ONE),
                "isOffline" to holder.isOfflinePlayback,
                "localUri" to holder.lastPlayRequest?.localUri,
                "isLive" to (manifest?.isLive ?: (holder.currentRole == PlaybackRole.LIVE)),
                "errorMessage" to holder.terminalErrorMessage,
                "title" to (holder.currentTitle ?: manifest?.title),
                "author" to holder.currentAuthor,
                "thumbnailUrl" to holder.currentThumbnailUrl,
                "status" to status,
                "positionMs" to positionMs,
                "durationMs" to durationMs,
                "width" to width,
                "height" to height,
                "selectedQuality" to holder.selectedQualityLabel,
                "selectedAudioTrackId" to holder.selectedAudioTrackId,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
                "isFirstFrameRendered" to holder.isFirstFrameRendered,
                "isAudioOnly" to holder.isAudioOnly,
            )
        }
        return snapshot
    }

    /**
     * Returns or creates the [ExoPlayer] for [slot]. MUST be called on the main looper
     * (used by [KtuberMediaSessionService] for `"main"`).
     */
    fun getOrCreatePlayer(slot: String): ExoPlayer {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "getOrCreatePlayer($slot) must be called on the main thread"
        }
        return getOrCreatePlayerOnMain(normalizeSlot(slot))
    }

    /**
     * Returns the existing [ExoPlayer] for [slot] without creating one. MUST be called on main looper.
     */
    fun getPlayerOrNull(slot: String): ExoPlayer? {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "getPlayerOrNull($slot) must be called on the main thread"
        }
        return slots[normalizeSlot(slot)]?.player
    }

    /**
     * Refreshes the paused video frame on [slot] after a new Surface is attached (e.g. returning
     * from background or PiP on Android ImageReader surfaces), while suppressing transient
     * `STATE_BUFFERING` loading-spinner flashes on Dart UI. MUST be called on main looper.
     */
    fun refreshPausedFrame(slot: String): Boolean {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "refreshPausedFrame($slot) must be called on the main thread"
        }
        val holder = slots[normalizeSlot(slot)] ?: return false
        val player = holder.player ?: return false
        if (holder.isPreparingNewSource) return false
        holder.isRefreshingPausedFrame = true
        val refreshed = refreshPausedFrameOnMain(player)
        if (!refreshed) {
            holder.isRefreshingPausedFrame = false
        }
        return refreshed
    }

    fun isSlotPlaying(slot: String): Boolean {
        val holder = slots[normalizeSlot(slot)] ?: return false
        return if (Looper.myLooper() == Looper.getMainLooper()) {
            holder.player?.isPlaying == true
        } else {
            holder.lastEmittedStatus == STATUS_PLAYING
        }
    }

    fun setVideoSurface(slot: String, surface: Surface?, textureId: Long? = null) {
        val normalized = normalizeSlot(slot)
        postOrRunOnMain {
            val holder = slots.getOrPut(normalized) { SlotHolder(normalized) }
            if (textureId != null) {
                holder.textureId = textureId
            }
            holder.attachedSurface = surface
            val player = holder.player
            if (player != null && holder.surfaceAttachedToPlayer !== surface) {
                player.setVideoSurface(surface)
                holder.surfaceAttachedToPlayer = surface
            }
        }
    }

    fun setSlotTextureId(slot: String, textureId: Long?) {
        val normalized = normalizeSlot(slot)
        postOrRunOnMain {
            val holder = slots.getOrPut(normalized) { SlotHolder(normalized) }
            holder.textureId = textureId
        }
    }

    fun getSlotTextureId(slot: String): Long? {
        val normalized = normalizeSlot(slot)
        var id: Long? = null
        runOnMainBlocking {
            id = slots[normalized]?.textureId
        }
        return id
    }

    fun clearVideoSurface(slot: String, surface: Surface?) {
        val normalized = normalizeSlot(slot)
        postOrRunOnMain {
            val holder = slots[normalized] ?: return@postOrRunOnMain
            if (surface == null || holder.attachedSurface === surface) {
                holder.attachedSurface = null
                if (surface == null || holder.surfaceAttachedToPlayer === surface) {
                    holder.surfaceAttachedToPlayer = null
                }
                if (surface != null) {
                    holder.player?.clearVideoSurface(surface)
                } else {
                    holder.player?.clearVideoSurface()
                }
            }
        }
    }

    internal fun isMainSlotLoading(): Boolean {
        val holder = slots[SLOT_MAIN] ?: return false
        if (holder.isPreparingNewSource || holder.lastEmittedStatus == STATUS_LOADING) {
            return true
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            if (holder.player?.playbackState == Player.STATE_BUFFERING) {
                return true
            }
        }
        return false
    }

    private fun isPlaybackStarting(): Boolean = slots.values.any { holder ->
        holder.isPreparingNewSource ||
            (holder.preparedVideoId != null && !holder.isFirstFrameRendered &&
                !holder.isAudioOnly && holder.terminalErrorMessage == null &&
                holder.lastEmittedStatus != STATUS_COMPLETED)
    }

    internal fun isStandbyShortsHoldingOrPreparing(videoId: String): Boolean {
        val standby = slots[SLOT_SHORTS_NEXT] ?: return false
        if (standby.currentVideoId != videoId) return false
        if (standby.lastEmittedStatus == STATUS_ERROR) return false
        return standby.isPreparingNewSource || standby.preparedVideoId == videoId
    }

    fun prefetchPointerDown(
        videoId: String,
        role: PlaybackRole = PlaybackRole.WATCH,
        preferVietnameseAudio: Boolean = true,
        preferredQualityHeight: Int = 0,
    ): Boolean {
        val cleaned = videoId.trim()
        if (cleaned.isEmpty()) return false
        telemetry.markPointerDown(cleaned)
        runCatching { httpEngine.prewarmHost("www.youtube.com") }
        if (role == PlaybackRole.LIVE || !prefetchWatch(
                videoIds = listOf(cleaned),
                preferVietnameseAudio = preferVietnameseAudio,
                roles = mapOf(cleaned to role),
                preferredQualityHeight = preferredQualityHeight,
                allowMeteredHeadPrecache = true,
            )
        ) {
            // Live and busy-player pointer-down only need a manifest warmup.
            runCatching { extractor.prefetchManifest(cleaned, role) }
        }
        return true
    }

    fun prefetchWatch(
        videoIds: List<String>,
        precacheFirst: Boolean = true,
        preferVietnameseAudio: Boolean = true,
        roles: Map<String, PlaybackRole> = emptyMap(),
        preferredQualityHeight: Int = 0,
        allowMeteredHeadPrecache: Boolean = false,
    ): Boolean {
        if (isMainSlotLoading()) {
            watchPreloadController.cancelActivePreloads()
            return false
        }
        return watchPreloadController.prefetchWatch(
            videoIds = videoIds,
            precacheFirst = precacheFirst && slots[SLOT_MAIN]?.isAudioOnly != true,
            preferVietnameseAudio = preferVietnameseAudio,
            roles = roles,
            preferredQualityHeight = preferredQualityHeight,
            allowMeteredHeadPrecache = allowMeteredHeadPrecache,
        )
    }

    fun preloadShorts(videoIds: List<String>, preferVietnameseAudio: Boolean = true): Boolean {
        shortsPreloadController.preloadShorts(videoIds, preferVietnameseAudio)
        return true
    }

    /**
     * Prepares and pre-decodes Frame 0 of the next Short on the dedicated standby slot
     * (`"shorts_next"`, paused, `playWhenReady = false`, `volume = 0f`) while the active Short
     * keeps playing uninterrupted on `"shorts"`. Emits `"firstFrame"` on `"shorts_next"` with
     * `"textureId"` once Frame 0 has rendered.
     */
    suspend fun prepareNextShort(request: PrepareNextShortRequest): Map<String, Any?> {
        val videoId = request.videoId.trim()
        require(videoId.isNotEmpty()) { "videoId must not be blank" }

        val fastPathOrStart = withContext(Dispatchers.Main.immediate) {
            val holder = slots.getOrPut(SLOT_SHORTS_NEXT) { SlotHolder(SLOT_SHORTS_NEXT) }
            mainHandler.removeCallbacks(releaseIdleStandby)
            val existingPlayer = holder.player
            if (!holder.isPreparingNewSource &&
                holder.preferVietnameseAudio == request.preferVietnameseAudio &&
                holder.preparedVideoId == videoId &&
                holder.currentVideoId == videoId &&
                existingPlayer != null &&
                existingPlayer.playerError == null &&
                (existingPlayer.playbackState == Player.STATE_READY ||
                    existingPlayer.playbackState == Player.STATE_BUFFERING)
            ) {
                existingPlayer.playWhenReady = false
                existingPlayer.volume = 0f
                holder.mutedForStandby = true
                attachSurfaceIfNeededOnMain(holder, existingPlayer)
                val alreadyReady = holder.isFirstFrameRendered
                return@withContext Pair<Map<String, Any?>?, Pair<SlotHolder, Long>?>(
                    linkedMapOf(
                        "textureId" to (holder.textureId ?: -1L),
                        "videoId" to videoId,
                        "playGeneration" to holder.playGeneration,
                        "alreadyReady" to alreadyReady,
                    ),
                    null,
                )
            }

            val generation = holder.beginGeneration()
            holder.recoveryJob?.cancel()
            holder.recoveryJob = null
            holder.isPreparingNewSource = true
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = false
            holder.isOfflinePlayback = false
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.mutedForStandby = true
            holder.preparedVideoId = null
            holder.currentVideoId = videoId
            holder.currentTitle = request.title?.takeIf { it.isNotBlank() }
            holder.currentAuthor = request.author?.takeIf { it.isNotBlank() }
            holder.currentThumbnailUrl = request.thumbnailUrl?.takeIf { it.isNotBlank() }
            holder.currentRole = PlaybackRole.SHORTS
            holder.currentManifest = null
            holder.tracksDiscovered = false
            holder.lastVideoWidth = 0
            holder.lastVideoHeight = 0
            holder.selectedAudioTrackId = null
            holder.requestedAudioTrackId = null
            holder.requestedAudioLanguage = null
            holder.appliedAudioOverrideKey = null
            holder.precachedStartupVideo = null
            holder.standbyCodec = null
            holder.standbyDecoderInitDurationMs = null
            holder.standbyVideoFormat = null
            holder.standbyRetryCount = 0
            holder.standbySourceProvider = null
            holder.standbyManifestCacheHit = false
            holder.standbyPoTokenPresent = false
            holder.standbyFirstByteReceived = false
            holder.preferredQualityHeight = 0
            holder.preferVietnameseAudio = request.preferVietnameseAudio
            holder.selectedQualityLabel = QUALITY_AUTO
            holder.lastEmittedStatus = STATUS_LOADING
            stopProgressTickerOnMain(holder)
            holder.player?.let { existing ->
                existing.playWhenReady = false
                existing.volume = 0f
                existing.stop()
                existing.clearMediaItems()
            }
            Pair<Map<String, Any?>?, Pair<SlotHolder, Long>?>(null, holder to generation)
        }

        fastPathOrStart.first?.let { return it }
        val (holder, generation) = fastPathOrStart.second!!

        try {
            val wasCached = extractor.getCachedManifest(videoId, PlaybackRole.SHORTS) != null
            val manifest = loadManifestAndProfile(videoId, PlaybackRole.SHORTS, forceRefresh = false)

            if (holder.playGeneration != generation ||
                holder.slot != SLOT_SHORTS_NEXT ||
                holder.pausedWhilePreparing
            ) {
                throw CancellationException("Superseded prepareNextShort for videoId=$videoId")
            }

            val poTokenPresent = poTokenProvider.getCachedToken() != null
            extractMediaHost(manifest)?.let { host ->
                runCatching { httpEngine.prewarmDualSockets(host) }
            }

            val (resolved, precachedShortsVideo) = withContext(Dispatchers.IO) {
                val dataSourceFactory = buildMediaDataSourceFactory(
                    slot = SLOT_SHORTS_NEXT,
                    videoId = videoId,
                    userAgent = manifest.userAgent,
                    useCache = !manifest.isLive,
                    expectedVisitorData = manifest.visitorDataUsed,
                    slotProvider = { holder.slot },
                    onStandbyFirstByte = { holder.standbyFirstByteReceived = true },
                )
                val resolver = buildStreamSourceResolver(
                    preferredHeight = 0,
                    preferVietnameseAudio = request.preferVietnameseAudio,
                )
                val resolvedSource = resolver.resolve(manifest, dataSourceFactory)
                    ?: throw IllegalStateException("No playable Shorts stream found for videoId=$videoId")
                val precached = if (!manifest.isLive) {
                    shortsPreloadController.findPrecachedVideoStream(manifest)
                } else {
                    null
                }
                resolvedSource to precached
            }

            if (holder.playGeneration != generation ||
                holder.slot != SLOT_SHORTS_NEXT ||
                holder.pausedWhilePreparing
            ) {
                throw CancellationException("Superseded prepareNextShort after resolve for videoId=$videoId")
            }

            val syntheticRequest = PlayVideoRequest(
                slot = SLOT_SHORTS,
                videoId = videoId,
                role = PlaybackRole.SHORTS,
                title = request.title,
                author = request.author,
                thumbnailUrl = request.thumbnailUrl,
                preferredQualityHeight = null,
                preferVietnameseAudio = request.preferVietnameseAudio,
                autoPlay = true,
                loop = true,
            )
            val mediaMetadata = buildMediaMetadata(syntheticRequest, manifest)
            val enrichedSource = MetadataUpdatingMediaSource(
                wrapped = resolved.mediaSource,
                mediaId = videoId,
                mediaMetadata = mediaMetadata,
            )

            val initialAudioTrack = resolveInitialAudioTrack(manifest, request.preferVietnameseAudio)
            val initialAudioLang = InMemoryDashBuilder.resolveAudioLanguageCode(
                initialAudioTrack?.languageCode,
                initialAudioTrack?.id,
            ) ?: if (request.preferVietnameseAudio && hasVietnameseAudio(manifest)) "vi" else null

            return withContext(Dispatchers.Main.immediate) {
                if (slots[SLOT_SHORTS_NEXT] !== holder ||
                    holder.playGeneration != generation ||
                    holder.pausedWhilePreparing
                ) {
                    throw CancellationException("Superseded prepareNextShort before prepare for videoId=$videoId")
                }

                val player = getOrCreatePlayerOnMain(SLOT_SHORTS_NEXT)
                holder.currentManifest = manifest
                holder.currentVideoId = videoId
                if (holder.currentTitle.isNullOrBlank()) {
                    holder.currentTitle = manifest.title?.takeIf { it.isNotBlank() }
                }
                holder.lastPlayRequest = syntheticRequest
                holder.preparedVideoId = videoId
                holder.isPreparingNewSource = false
                holder.pausedWhilePreparing = false
                holder.resumedWhilePreparing = false
                holder.precachedStartupVideo = precachedShortsVideo
                holder.standbySourceProvider = resolved.providerName
                holder.standbyManifestCacheHit = wasCached
                holder.standbyPoTokenPresent = poTokenPresent
                holder.selectedAudioTrackId = initialAudioTrack?.id
                holder.requestedAudioTrackId = initialAudioTrack?.id
                holder.requestedAudioLanguage = initialAudioLang
                holder.appliedAudioOverrideKey = null
                holder.mutedForStandby = true

                attachSurfaceIfNeededOnMain(holder, player)

                applyTrackPreferencesOnMain(
                    holder = holder,
                    player = player,
                    maxHeight = 0,
                    preferredAudioLanguage = initialAudioLang,
                    precachedShortsVideo = precachedShortsVideo,
                    forceHighestBitrate = false,
                )

                player.repeatMode = Player.REPEAT_MODE_ONE
                player.volume = 0f
                player.playWhenReady = false
                player.setMediaSource(enrichedSource)
                player.prepare()

                linkedMapOf<String, Any?>(
                    "textureId" to (holder.textureId ?: -1L),
                    "videoId" to videoId,
                    "playGeneration" to holder.playGeneration,
                    "alreadyReady" to holder.isFirstFrameRendered,
                )
            }
        } catch (ce: CancellationException) {
            if (holder.playGeneration == generation && holder.slot == SLOT_SHORTS_NEXT) {
                postOrRunOnMain {
                    if (holder.playGeneration == generation && holder.slot == SLOT_SHORTS_NEXT) {
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        holder.preparedVideoId = null
                        holder.currentVideoId = null
                        holder.lastEmittedStatus = STATUS_IDLE
                    }
                }
            }
            throw ce
        } catch (t: Throwable) {
            if (holder.playGeneration == generation && holder.slot == SLOT_SHORTS_NEXT) {
                withContext(Dispatchers.Main.immediate) {
                    if (holder.playGeneration == generation && holder.slot == SLOT_SHORTS_NEXT) {
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        holder.lastEmittedStatus = STATUS_ERROR
                    }
                }
            }
            throw t
        }
    }

    /**
     * Atomically swaps `"shorts"` <-> `"shorts_next"` if the standby player already holds
     * [ActivatePreparedShortRequest.videoId] (prepared/ready or buffering), restoring volume/loop
     * and starts playback, reporting whether Frame 0 had already rendered.
     * Otherwise falls back seamlessly to [playVideo] on `"shorts"`.
     */
    suspend fun activatePreparedShort(
        request: ActivatePreparedShortRequest,
        onShortsSlotsSwappedOnMain: (() -> Unit)? = null,
    ): Map<String, Any?> {
        val videoId = request.videoId.trim()
        require(videoId.isNotEmpty()) { "videoId must not be blank" }

        val hitPayload = withContext(Dispatchers.Main.immediate) {
            mainHandler.removeCallbacks(releaseIdleStandby)
            val standbyHolder = slots[SLOT_SHORTS_NEXT]
            val standbyPlayer = standbyHolder?.player
            val canActivateStandby = standbyHolder != null &&
                standbyPlayer != null &&
                !standbyHolder.isPreparingNewSource &&
                standbyHolder.preferVietnameseAudio == request.preferVietnameseAudio &&
                standbyHolder.preparedVideoId == videoId &&
                standbyHolder.currentVideoId == videoId &&
                standbyPlayer.playerError == null &&
                (standbyPlayer.playbackState == Player.STATE_READY ||
                    standbyPlayer.playbackState == Player.STATE_BUFFERING)

            if (!canActivateStandby) {
                // Stop & clear any stale/mismatched standby Short (whether still preparing or
                // already buffering another video) so it never steals bandwidth or decoder slots
                // from the fallback playVideo() on the active Shorts slot, while keeping the
                // pooled ExoPlayer instance alive for reuse.
                if (standbyHolder != null) {
                    standbyHolder.beginGeneration()
                    standbyHolder.recoveryJob?.cancel()
                    standbyHolder.recoveryJob = null
                    standbyHolder.isPreparingNewSource = false
                    standbyHolder.pausedWhilePreparing = false
                    standbyHolder.resumedWhilePreparing = false
                    standbyHolder.isFirstFrameRendered = false
                    standbyHolder.preparedVideoId = null
                    standbyHolder.currentVideoId = null
                    standbyHolder.currentManifest = null
                    standbyHolder.precachedStartupVideo = null
                    standbyHolder.standbyCodec = null
                    standbyHolder.standbySourceProvider = null
                    standbyHolder.standbyManifestCacheHit = false
                    standbyHolder.standbyPoTokenPresent = false
                    standbyHolder.standbyFirstByteReceived = false
                    standbyHolder.lastEmittedStatus = STATUS_IDLE
                    stopProgressTickerOnMain(standbyHolder)
                    standbyHolder.player?.let { p ->
                        p.playWhenReady = false
                        p.volume = 0f
                        p.stop()
                        p.clearMediaItems()
                    }
                }
                return@withContext null
            }

            // 1. Atomically swap active <-> standby slot mappings & notify plugin surface table
            // BEFORE pausing oldPlayer so oldPlayer.pause()'s synchronous onIsPlayingChanged(false)
            // sees slot == SLOT_SHORTS_NEXT and NEVER emits bogus "paused" / old-textureId / old-progress
            // events onto the active "shorts" slot!
            val oldActiveHolder = slots.getOrPut(SLOT_SHORTS) { SlotHolder(SLOT_SHORTS) }
            standbyHolder.beginGeneration()
            val demotedHadColdCap = oldActiveHolder.coldFastStartCapActive
            oldActiveHolder.beginGeneration()
            oldActiveHolder.effects.release()
            standbyHolder.effects = oldActiveHolder.effects
            oldActiveHolder.effects = SessionAudioEffects()
            oldActiveHolder.slot = SLOT_SHORTS_NEXT
            standbyHolder.slot = SLOT_SHORTS
            slots[SLOT_SHORTS] = standbyHolder
            slots[SLOT_SHORTS_NEXT] = oldActiveHolder
            onShortsSlotsSwappedOnMain?.invoke()

            // 2. Immediately pause & mute the demoted old active Shorts player.
            oldActiveHolder.recoveryJob?.cancel()
            oldActiveHolder.recoveryJob = null
            oldActiveHolder.isPreparingNewSource = false
            oldActiveHolder.pausedWhilePreparing = false
            oldActiveHolder.resumedWhilePreparing = false
            oldActiveHolder.mutedForStandby = true
            stopProgressTickerOnMain(oldActiveHolder)
            oldActiveHolder.player?.let { oldPlayer ->
                oldPlayer.pause()
                oldPlayer.volume = 0f
                if (demotedHadColdCap) {
                    applyVideoQualityPreferencesOnMain(oldActiveHolder, oldPlayer, maxHeight = 0, precachedShortsVideo = null)
                }
            }

            // Enforce cross-slot audio exclusivity (pause "main" and keep new standby muted).
            pauseOtherSlotsOnMain(activeSlot = SLOT_SHORTS)

            // 3. Apply request metadata & initialize KTUBER_TTFF telemetry
            // BEFORE calling standbyPlayer.play() so any synchronous playback/firstFrame callbacks
            // bind to the new video's telemetry session cleanly.
            request.title?.takeIf { it.isNotBlank() }?.let { standbyHolder.currentTitle = it }
            request.author?.takeIf { it.isNotBlank() }?.let { standbyHolder.currentAuthor = it }
            request.thumbnailUrl?.takeIf { it.isNotBlank() }?.let { standbyHolder.currentThumbnailUrl = it }
            standbyHolder.currentRole = PlaybackRole.SHORTS
            standbyHolder.preferVietnameseAudio = request.preferVietnameseAudio
            standbyHolder.mutedForStandby = false
            standbyHolder.lastPlayRequest = PlayVideoRequest(
                slot = SLOT_SHORTS,
                videoId = videoId,
                role = PlaybackRole.SHORTS,
                title = standbyHolder.currentTitle,
                author = standbyHolder.currentAuthor,
                thumbnailUrl = standbyHolder.currentThumbnailUrl,
                preferredQualityHeight = null,
                preferVietnameseAudio = request.preferVietnameseAudio,
                autoPlay = true,
                loop = request.loop,
            )

            val manifest = standbyHolder.currentManifest
            val preDecodedHit = standbyHolder.isFirstFrameRendered
            val standbyBufferingHit = !preDecodedHit
            telemetry.startSession(
                slot = SLOT_SHORTS,
                videoId = videoId,
                transport = httpEngine.activeTransport,
                preDecodedHit = preDecodedHit,
                standbyBufferingHit = standbyBufferingHit,
                retryCount = standbyHolder.standbyRetryCount,
            )
            standbyHolder.standbyRetryCount = 0
            if (manifest != null) {
                telemetry.markPlayerJson(
                    slot = SLOT_SHORTS,
                    videoId = videoId,
                    clientUsed = manifest.clientUsed,
                    protocol = manifest.protocol,
                    poTokenPresent = standbyHolder.standbyPoTokenPresent,
                    manifestCacheHit = standbyHolder.standbyManifestCacheHit,
                    extractLatencyMs = manifest.extractLatencyMs,
                    visitorDataWaitMs = manifest.visitorDataWaitMs,
                    attemptedClients = manifest.attemptedClients,
                )
            }
            standbyHolder.standbySourceProvider?.let { provider ->
                telemetry.markSourceProvider(SLOT_SHORTS, videoId, provider)
            }
            if (standbyHolder.standbyFirstByteReceived ||
                standbyHolder.isFirstFrameRendered ||
                standbyPlayer.playbackState == Player.STATE_READY
            ) {
                telemetry.markFirstByte(SLOT_SHORTS, videoId)
            }
            standbyHolder.standbyCodec?.let { codec ->
                telemetry.markDecoderInit(SLOT_SHORTS, codec, standbyHolder.standbyDecoderInitDurationMs)
            }
            recordInitialVideoFormat(standbyHolder, standbyPlayer, standbyHolder.standbyVideoFormat)

            // 4. Restore active playback parameters & start playback without swapping surfaces.
            standbyHolder.lastEmittedStatus = STATUS_IDLE
            attachSurfaceIfNeededOnMain(standbyHolder, standbyPlayer)
            standbyPlayer.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            standbyPlayer.volume = shortsVolume
            rebindEffects(standbyHolder, standbyPlayer.audioSessionId)
            standbyPlayer.play()
            startProgressTickerOnMain(standbyHolder)

            val width = standbyHolder.lastVideoWidth.takeIf { it > 0 }
                ?: standbyPlayer.videoSize.width.coerceAtLeast(0)
            val height = standbyHolder.lastVideoHeight.takeIf { it > 0 }
                ?: standbyPlayer.videoSize.height.coerceAtLeast(0)

            // Emit derived state once (no-op if standbyPlayer.play() already emitted STATUS_PLAYING
            // synchronously via onIsPlayingChanged; emits STATUS_LOADING if still buffering).
            emitDerivedState(standbyHolder, standbyPlayer)
            if (width > 0 && height > 0) {
                emitEvent(
                    standbyHolder,
                    linkedMapOf(
                        "type" to "videoSize",
                        "width" to width,
                        "height" to height,
                    ),
                )
            }
            emitTracksChanged(standbyHolder, standbyPlayer.currentTracks, readSelectionFromTracks = true)
            emitProgress(standbyHolder, standbyPlayer)

            // When Frame 0 is already pre-decoded on standby, emit KTUBER_TTFF + "firstFrame" on "shorts"
            // immediately (MediaCodec will not re-fire onRenderedFirstFrame for an already-rendered frame).
            if (standbyHolder.isFirstFrameRendered) {
                val snapshot = telemetry.markFirstFrameRendered(SLOT_SHORTS)
                val firstFrameEvent = linkedMapOf<String, Any?>(
                    "type" to "firstFrame",
                    "width" to width,
                    "height" to height,
                )
                standbyHolder.textureId?.let { firstFrameEvent["textureId"] = it }
                snapshot?.let { firstFrameEvent["telemetry"] = it.toMap() }
                emitEvent(standbyHolder, firstFrameEvent)
            }

            val durationMs = standbyPlayer.duration.takeIf { it != C.TIME_UNSET && it >= 0L }
                ?: manifest?.let(::resolveDurationMs)
                ?: 0L
            val availableQualities = availableQualities(standbyHolder, standbyPlayer.currentTracks)
            val availableAudioTracks = availableAudioTracks(standbyHolder, standbyPlayer.currentTracks)
            val captionTracks = manifest?.captionTracks?.map { caption ->
                linkedMapOf<String, Any?>(
                    "baseUrl" to caption.baseUrl,
                    "languageCode" to caption.languageCode,
                    "name" to caption.name,
                    "isAutoGenerated" to caption.isAutoGenerated,
                )
            }.orEmpty()

            linkedMapOf<String, Any?>(
                "textureId" to (standbyHolder.textureId ?: -1L),
                "preDecodedHit" to preDecodedHit,
                "standbyBufferingHit" to standbyBufferingHit,
                "firstFrameRendered" to standbyHolder.isFirstFrameRendered,
                "playbackState" to standbyPlayer.playbackState,
                "playGeneration" to standbyHolder.playGeneration,
                "videoId" to (manifest?.videoId ?: videoId),
                "durationMs" to durationMs,
                "width" to width,
                "height" to height,
                "selectedQuality" to standbyHolder.selectedQualityLabel,
                "selectedAudioTrackId" to standbyHolder.selectedAudioTrackId,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
                "captionTracks" to captionTracks,
                "clientUsed" to (manifest?.clientUsed ?: ""),
                "protocol" to (manifest?.protocol ?: ""),
            )
        }

        if (hitPayload != null) {
            return hitPayload
        }

        // Seamless fallback: play directly on the active Shorts slot (preDecodedHit = false).
        val base = playVideo(
            PlayVideoRequest(
                slot = SLOT_SHORTS,
                videoId = videoId,
                role = PlaybackRole.SHORTS,
                title = request.title,
                author = request.author,
                thumbnailUrl = request.thumbnailUrl,
                preferredQualityHeight = null,
                preferVietnameseAudio = request.preferVietnameseAudio,
                autoPlay = true,
                loop = request.loop,
            ),
        )
        var firstFrameRendered = false
        var playbackState = Player.STATE_IDLE
        var activeTextureId = -1L
        var activeWidth = 0
        var activeHeight = 0
        withContext(Dispatchers.Main.immediate) {
            val activeHolder = slots[SLOT_SHORTS]
            activeTextureId = activeHolder?.textureId ?: -1L
            firstFrameRendered = activeHolder?.isFirstFrameRendered == true
            playbackState = activeHolder?.player?.playbackState ?: Player.STATE_IDLE
            activeWidth = activeHolder?.lastVideoWidth?.takeIf { it > 0 }
                ?: activeHolder?.player?.videoSize?.width?.coerceAtLeast(0)
                ?: 0
            activeHeight = activeHolder?.lastVideoHeight?.takeIf { it > 0 }
                ?: activeHolder?.player?.videoSize?.height?.coerceAtLeast(0)
                ?: 0
        }
        return base + mapOf(
            "textureId" to activeTextureId,
            "preDecodedHit" to false,
            "standbyBufferingHit" to false,
            "firstFrameRendered" to firstFrameRendered,
            "playbackState" to playbackState,
            "width" to activeWidth,
            "height" to activeHeight,
        )
    }

    private suspend fun loadManifestAndProfile(
        videoId: String,
        role: PlaybackRole,
        forceRefresh: Boolean,
    ): EngineStreamManifest = withContext(Dispatchers.IO) {
        // A cold codec probe can hold the profile lock. Start extraction without waiting for it.
        val profile = async { codecSelector.getProfile() }
        val manifest = extractor.getManifest(videoId, role, forceRefresh)
        profile.await()
        manifest
    }

    suspend fun playVideo(request: PlayVideoRequest): Map<String, Any?> {
        val slot = normalizeSlot(request.slot)
        val videoId = request.videoId.trim()
        require(videoId.isNotEmpty()) { "videoId must not be blank" }

        if (slot == SLOT_MAIN) {
            watchPreloadController.cancelActivePreloads()
        }

        val preferredHeight = (request.preferredQualityHeight ?: 0).coerceAtLeast(0)
        val hasRawLocalUri = !request.localUri.isNullOrBlank()

        // Immediately stop any previous item on this slot (and pause other slots if autoPlay)
        // BEFORE starting the telemetry session so stale audio, progress ticks, decoder init,
        // or firstFrame callbacks from the previous video can NEVER leak into the new video!
        val (holder, generation) = withContext(Dispatchers.Main.immediate) {
            if (slot == SLOT_SHORTS) mainHandler.removeCallbacks(releaseIdleStandby)
            val holder = slots.getOrPut(slot) { SlotHolder(slot) }
            val generation = holder.beginGeneration()
            holder.recoveryJob?.cancel()
            holder.recoveryJob = null
            holder.isPreparingNewSource = true
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = false
            if (hasRawLocalUri || holder.isOfflinePlayback) holder.isAudioOnly = hasRawLocalUri && request.isAudioOnly
            holder.isOfflinePlayback = hasRawLocalUri
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.preparedVideoId = null
            holder.currentVideoId = videoId
            holder.currentTitle = request.title?.takeIf { it.isNotBlank() }
            holder.currentAuthor = request.author?.takeIf { it.isNotBlank() }
            holder.currentThumbnailUrl = request.thumbnailUrl?.takeIf { it.isNotBlank() }
            holder.currentRole = request.role
            holder.lastPlayRequest = request
            holder.currentManifest = null
            holder.tracksDiscovered = false
            holder.lastVideoWidth = 0
            holder.lastVideoHeight = 0
            holder.selectedAudioTrackId = null
            holder.requestedAudioTrackId = null
            holder.requestedAudioLanguage = null
            holder.appliedAudioOverrideKey = null
            holder.precachedStartupVideo = null
            holder.standbyCodec = null
            holder.standbyDecoderInitDurationMs = null
            holder.standbyVideoFormat = null
            holder.standbyRetryCount = 0
            holder.standbySourceProvider = null
            holder.standbyManifestCacheHit = false
            holder.standbyPoTokenPresent = false
            holder.standbyFirstByteReceived = false
            holder.preferredQualityHeight = preferredHeight
            holder.preferVietnameseAudio = request.preferVietnameseAudio
            holder.selectedQualityLabel = when {
                hasRawLocalUri -> QUALITY_OFFLINE
                preferredHeight > 0 -> "${preferredHeight}p"
                else -> QUALITY_AUTO
            }
            stopProgressTickerOnMain(holder)
            if (request.autoPlay) {
                pauseOtherSlotsOnMain(activeSlot = slot)
            }
            holder.player?.let { existingPlayer ->
                existingPlayer.stop()
                existingPlayer.clearMediaItems()
            }
            holder.lastEmittedStatus = STATUS_IDLE
            emitState(holder, STATUS_LOADING, null)
            holder to generation
        }
        telemetry.startSession(
            slot = slot,
            videoId = videoId,
            transport = if (hasRawLocalUri) LOCAL_TRANSPORT else httpEngine.activeTransport,
        )

        try {
            // 0. Direct offline playback path when localUri is provided (zero InnerTube / network calls!).
            val resolvedLocalUri = if (hasRawLocalUri) {
                withContext(Dispatchers.IO) {
                    resolveLocalMediaUri(request.localUri)
                }
            } else {
                null
            }

            if (resolvedLocalUri != null) {
                if (holder.playGeneration != generation) {
                    throw CancellationException("Superseded by newer playVideo request for slot=$slot")
                }

                telemetry.markPlayerJson(
                    slot = slot,
                    videoId = videoId,
                    clientUsed = LOCAL_CLIENT_USED,
                    protocol = LOCAL_PROTOCOL,
                    poTokenPresent = false,
                    manifestCacheHit = false,
                    extractLatencyMs = 0L,
                )
                telemetry.markSourceProvider(slot, videoId, LOCAL_SOURCE_PROVIDER)

                val localDataSourceFactory = buildLocalDataSourceFactory(slot = slot, videoId = videoId)
                val enrichedSource = buildLocalMediaSource(
                    request = request,
                    localUri = resolvedLocalUri,
                    dataSourceFactory = localDataSourceFactory,
                )

                withContext(Dispatchers.Main.immediate) {
                    if (slots[slot] !== holder || holder.playGeneration != generation) {
                        throw CancellationException("Superseded before prepare for slot=$slot")
                    }

                    val effectiveAutoPlay = (request.autoPlay || holder.resumedWhilePreparing) && !holder.pausedWhilePreparing
                    holder.pausedWhilePreparing = false
                    holder.resumedWhilePreparing = false
                    if (effectiveAutoPlay) {
                        pauseOtherSlotsOnMain(activeSlot = slot)
                    }

                    val player = getOrCreatePlayerOnMain(slot)
                    holder.currentManifest = null
                    holder.isOfflinePlayback = true
                    holder.currentVideoId = videoId
                    holder.preparedVideoId = videoId
                    holder.isPreparingNewSource = false
                    holder.precachedStartupVideo = null
                    holder.selectedQualityLabel = QUALITY_OFFLINE
                    holder.selectedAudioTrackId = null
                    holder.requestedAudioTrackId = null
                    holder.requestedAudioLanguage = null
                    holder.appliedAudioOverrideKey = null

                    if (holder.mutedForStandby) {
                        player.volume = if (holder.slot == SLOT_SHORTS) shortsVolume else 1f
                        holder.mutedForStandby = false
                    }
                    attachSurfaceIfNeededOnMain(holder, player)

                    applyTrackPreferencesOnMain(
                        holder = holder,
                        player = player,
                        maxHeight = 0,
                        preferredAudioLanguage = null,
                        precachedShortsVideo = null,
                        forceHighestBitrate = false,
                    )

                    player.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                    player.setMediaSource(enrichedSource, request.startPositionMs.coerceAtLeast(0L))
                    player.playWhenReady = effectiveAutoPlay
                    player.prepare()

                    rebindEffects(holder, player.audioSessionId)
                    startProgressTickerOnMain(holder)
                }

                return linkedMapOf(
                    "videoId" to videoId,
                    "playGeneration" to generation,
                    "durationMs" to 0L,
                    "selectedQuality" to QUALITY_OFFLINE,
                    "selectedAudioTrackId" to null,
                    "availableQualities" to listOf(QUALITY_OFFLINE),
                    "availableAudioTracks" to emptyList<Map<String, Any?>>(),
                    "captionTracks" to emptyList<Map<String, Any?>>(),
                    "clientUsed" to LOCAL_CLIENT_USED,
                    "protocol" to LOCAL_PROTOCOL,
                )
            }

            // 1. Extract manifest and ensure codec profile is ready off the main thread.
            val wasCached = !request.forceRefresh && extractor.getCachedManifest(videoId, request.role) != null
            val manifest = loadManifestAndProfile(videoId, request.role, request.forceRefresh)

            if (holder.playGeneration != generation) {
                throw CancellationException("Superseded by newer playVideo request for slot=$slot")
            }

            val poTokenPresent = poTokenProvider.getCachedToken() != null
            telemetry.markPlayerJson(
                slot = slot,
                videoId = videoId,
                clientUsed = manifest.clientUsed,
                protocol = manifest.protocol,
                poTokenPresent = poTokenPresent,
                manifestCacheHit = wasCached,
                extractLatencyMs = manifest.extractLatencyMs,
                visitorDataWaitMs = manifest.visitorDataWaitMs,
                attemptedClients = manifest.attemptedClients,
            )

            // 2. Dual-socket /generate_204 prewarm on GGC host.
            extractMediaHost(manifest)?.let { host ->
                runCatching { httpEngine.prewarmDualSockets(host) }
                telemetry.markPrewarm204(slot, videoId)
            }

            // 3. Build MediaSource via priority waterfall (SABR -> InMemoryDash -> HLS/Progressive)
            // and check SimpleCache for precached Shorts/Watch Segment-0 off the Main Thread so
            // codec probing and SimpleCache monitor locks never contend with UI rendering.
            // Bypass SimpleCache for Live streams so live HLS/DASH playlists refresh normally.
            val (resolved, precachedStartupVideo) = withContext(Dispatchers.IO) {
                val dataSourceFactory = buildMediaDataSourceFactory(
                    slot = slot,
                    videoId = videoId,
                    userAgent = manifest.userAgent,
                    useCache = !manifest.isLive,
                    expectedVisitorData = manifest.visitorDataUsed,
                    slotProvider = { holder.slot },
                    onStandbyFirstByte = { holder.standbyFirstByteReceived = true },
                )
                val resolver = buildStreamSourceResolver(
                    preferredHeight = preferredHeight,
                    preferVietnameseAudio = request.preferVietnameseAudio,
                )
                val resolvedSource = resolver.resolve(manifest, dataSourceFactory)
                    ?: throw IllegalStateException("No playable stream found for videoId=$videoId")
                val precached = if (request.startPositionMs <= 0L && !manifest.isLive && !request.isAudioOnly) {
                    when (request.role) {
                        PlaybackRole.SHORTS -> if (preferredHeight == 0) {
                            shortsPreloadController.findPrecachedVideoStream(manifest)
                        } else {
                            watchPreloadController.findPrecachedVideoStream(manifest, preferredHeight)
                        }
                        PlaybackRole.WATCH -> watchPreloadController.findPrecachedVideoStream(manifest, preferredHeight)
                        PlaybackRole.LIVE -> null
                    }
                } else {
                    null
                }
                resolvedSource to precached
            }

            if (holder.playGeneration != generation) {
                throw CancellationException("Superseded after resolve for slot=$slot")
            }

            telemetry.markSourceProvider(slot, videoId, resolved.providerName)

            val mediaMetadata = buildMediaMetadata(request, manifest)
            val enrichedSource = MetadataUpdatingMediaSource(
                wrapped = resolved.mediaSource,
                mediaId = videoId,
                mediaMetadata = mediaMetadata,
                snapInitialPosition = !manifest.isLive && request.role != PlaybackRole.LIVE &&
                    !request.isAudioOnly && request.startPositionMs > 0L,
            )

            val availableQualities = computeAvailableQualities(manifest)
            val availableAudioTracks = computeAvailableAudioTracks(manifest)
            val initialAudioTrack = resolveInitialAudioTrack(manifest, request.preferVietnameseAudio)
            val initialAudioLang = InMemoryDashBuilder.resolveAudioLanguageCode(
                initialAudioTrack?.languageCode,
                initialAudioTrack?.id,
            ) ?: if (request.preferVietnameseAudio && hasVietnameseAudio(manifest)) "vi" else null
            val captionTracks = manifest.captionTracks.map { caption ->
                linkedMapOf<String, Any?>(
                    "baseUrl" to caption.baseUrl,
                    "languageCode" to caption.languageCode,
                    "name" to caption.name,
                    "isAutoGenerated" to caption.isAutoGenerated,
                )
            }

            // 4. Attach and prepare ExoPlayer strictly on main looper.
            withContext(Dispatchers.Main.immediate) {
                if (slots[slot] !== holder || holder.playGeneration != generation) {
                    throw CancellationException("Superseded before prepare for slot=$slot")
                }

                val effectiveAutoPlay = (request.autoPlay || holder.resumedWhilePreparing) && !holder.pausedWhilePreparing
                holder.pausedWhilePreparing = false
                holder.resumedWhilePreparing = false
                if (effectiveAutoPlay) {
                    pauseOtherSlotsOnMain(activeSlot = slot)
                }

                val player = getOrCreatePlayerOnMain(slot)
                holder.currentManifest = manifest
                holder.currentVideoId = videoId
                if (holder.currentTitle.isNullOrBlank()) {
                    holder.currentTitle = manifest.title?.takeIf { it.isNotBlank() }
                }
                holder.preparedVideoId = videoId
                holder.isPreparingNewSource = false
                holder.precachedStartupVideo = precachedStartupVideo
                val coldFastStartCap = if (!manifest.isLive && !request.isAudioOnly && !holder.isAudioOnly &&
                    preferredHeight == 0 && precachedStartupVideo == null && !holder.isExplicitQualitySelection
                ) {
                    resolveColdFastStartCapHeight(manifest, unmeteredWifi(), codecSelector.getCachedProfileOrFallback())
                } else {
                    0
                }
                holder.coldFastStartCapActive = coldFastStartCap > 0
                holder.standbySourceProvider = resolved.providerName
                holder.standbyManifestCacheHit = wasCached
                holder.standbyPoTokenPresent = poTokenPresent
                holder.selectedAudioTrackId = initialAudioTrack?.id
                holder.requestedAudioTrackId = initialAudioTrack?.id
                holder.requestedAudioLanguage = initialAudioLang
                holder.appliedAudioOverrideKey = null

                if (holder.mutedForStandby) {
                    player.volume = if (holder.slot == SLOT_SHORTS) shortsVolume else 1f
                    holder.mutedForStandby = false
                }
                // Re-attach surface if it arrived before ExoPlayer was created.
                attachSurfaceIfNeededOnMain(holder, player)

                // Prefer the cached representation, otherwise cap cold Auto until the first frame.
                applyTrackPreferencesOnMain(
                    holder = holder,
                    player = player,
                    maxHeight = preferredHeight,
                    preferredAudioLanguage = initialAudioLang,
                    precachedShortsVideo = precachedStartupVideo,
                    forceHighestBitrate = false,
                    coldFastStartMaxHeight = coldFastStartCap,
                )

                player.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                if (!manifest.isLive && request.role != PlaybackRole.LIVE && request.startPositionMs > 0L) {
                    player.setMediaSource(enrichedSource, request.startPositionMs)
                } else {
                    player.setMediaSource(enrichedSource)
                }
                player.playWhenReady = effectiveAutoPlay
                player.prepare()

                rebindEffects(holder, player.audioSessionId)
                startProgressTickerOnMain(holder)
            }

            val resolvedDurationMs = resolveDurationMs(manifest)
            return linkedMapOf(
                "videoId" to manifest.videoId,
                "playGeneration" to generation,
                "durationMs" to resolvedDurationMs,
                "selectedQuality" to holder.selectedQualityLabel,
                "selectedAudioTrackId" to initialAudioTrack?.id,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
                "captionTracks" to captionTracks,
                "clientUsed" to manifest.clientUsed,
                "protocol" to manifest.protocol,
            )
        } catch (ce: CancellationException) {
            // If cancelled externally (e.g. plugin detach) without being superseded by a newer
            // playVideo generation, clear isPreparingNewSource so isMainSlotLoading() / callbacks
            // never stay permanently wedged in STATUS_LOADING.
            if (holder.playGeneration == generation && holder.slot == slot) {
                postOrRunOnMain {
                    if (holder.playGeneration == generation && slots[slot] === holder) {
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        if (holder.lastEmittedStatus == STATUS_LOADING && holder.preparedVideoId == null) {
                            holder.lastEmittedStatus = STATUS_IDLE
                        }
                    }
                }
            }
            throw ce
        } catch (t: Throwable) {
            if (holder.playGeneration == generation && holder.slot == slot) {
                withContext(Dispatchers.Main.immediate) {
                    if (holder.playGeneration == generation && slots[slot] === holder) {
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        emitState(holder, STATUS_ERROR, t.message ?: "Failed to load video")
                    }
                }
            }
            throw t
        }
    }

    fun pause(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        postOrRunOnMain {
            pauseSingleSlotOnMain(normalized, muteStandby = normalized == SLOT_SHORTS_NEXT)
            if (normalized == SLOT_SHORTS) {
                shortsPreloadController.cancelActivePreloads()
                mainHandler.removeCallbacks(releaseIdleStandby)
                mainHandler.postDelayed(releaseIdleStandby, 15_000L)
                pauseSingleSlotOnMain(SLOT_SHORTS_NEXT, muteStandby = true)
            }
        }
        return true
    }

    private fun pauseSingleSlotOnMain(slotKey: String, muteStandby: Boolean) {
        val holder = slots[slotKey] ?: return
        if (holder.isPreparingNewSource) {
            holder.pausedWhilePreparing = true
            holder.resumedWhilePreparing = false
        }
        holder.player?.let { p ->
            p.pause()
            if (muteStandby) {
                p.volume = 0f
                holder.mutedForStandby = true
            }
        }
        stopProgressTickerOnMain(holder)
    }

    fun resume(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        postOrRunOnMain {
            if (normalized == SLOT_SHORTS) mainHandler.removeCallbacks(releaseIdleStandby)
            val holder = slots[normalized] ?: return@postOrRunOnMain
            holder.pausedWhilePreparing = false
            holder.isRefreshingPausedFrame = false
            pauseOtherSlotsOnMain(activeSlot = normalized)
            if (holder.isPreparingNewSource) {
                holder.resumedWhilePreparing = true
                return@postOrRunOnMain
            }
            val player = holder.player ?: return@postOrRunOnMain
            if (holder.mutedForStandby && normalized != SLOT_SHORTS_NEXT) {
                player.volume = if (holder.slot == SLOT_SHORTS) shortsVolume else 1f
                holder.mutedForStandby = false
            }
            if (player.playbackState == Player.STATE_ENDED) {
                player.seekTo(0L)
            }
            player.play()
            startProgressTickerOnMain(holder)
        }
        return true
    }

    fun stop(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        if (normalized == SLOT_SHORTS) {
            shortsPreloadController.cancelActivePreloads()
        } else if (normalized == SLOT_MAIN) {
            watchPreloadController.cancelActivePreloads()
        }
        postOrRunOnMain {
            if (normalized == SLOT_SHORTS) {
                releaseStandbyShortsPlayerOnMain()
            }
            val holder = slots.getOrPut(normalized) { SlotHolder(normalized) }
            holder.beginGeneration()
            holder.recoveryJob?.cancel()
            holder.recoveryJob = null
            holder.isPreparingNewSource = false
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = false
            holder.isOfflinePlayback = false
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.preparedVideoId = null
            holder.currentTitle = null
            holder.currentAuthor = null
            holder.currentThumbnailUrl = null
            holder.currentManifest = null
            holder.lastPlayRequest = null
            holder.precachedStartupVideo = null
            holder.selectedAudioTrackId = null
            holder.requestedAudioTrackId = null
            holder.requestedAudioLanguage = null
            holder.appliedAudioOverrideKey = null
            holder.standbyCodec = null
            holder.standbySourceProvider = null
            holder.standbyManifestCacheHit = false
            holder.standbyPoTokenPresent = false
            holder.standbyFirstByteReceived = false
            holder.lastVideoWidth = 0
            holder.lastVideoHeight = 0
            if (holder.isAudioOnly) setAudioOnlyMode(normalized, false)
            holder.effects.release()
            holder.player?.stop()
            holder.player?.clearMediaItems()
            stopProgressTickerOnMain(holder)
            emitState(holder, STATUS_IDLE, null)
            holder.currentVideoId = null
        }
        return true
    }

    fun seekTo(slot: String, positionMs: Long): Boolean {
        val normalized = normalizeSlot(slot)
        val clamped = positionMs.coerceAtLeast(0L)
        postOrRunOnMain {
            val holder = slots[normalized] ?: return@postOrRunOnMain
            holder.isRefreshingPausedFrame = false
            val player = holder.player ?: return@postOrRunOnMain
            player.seekTo(clamped)
            emitProgress(holder, player)
        }
        return true
    }

    fun setPlaybackRate(slot: String, rate: Double): Boolean {
        val normalized = normalizeSlot(slot)
        val clamped = rate.toFloat().coerceIn(0.25f, 4.0f)
        postOrRunOnMain {
            slots[normalized]?.player?.setPlaybackSpeed(clamped)
        }
        return true
    }

    fun setLooping(slot: String, looping: Boolean): Boolean {
        val normalized = normalizeSlot(slot)
        postOrRunOnMain {
            slots[normalized]?.player?.repeatMode =
                if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        }
        return true
    }

    // Mute belongs to the Shorts rail, not the physical player swapped in from standby.
    private var shortsVolume = 1f

    fun setVolume(slot: String, volume: Double): Boolean {
        val normalized = normalizeSlot(slot)
        val clamped = volume.toFloat().coerceIn(0.0f, 1.0f)
        postOrRunOnMain {
            val holder = slots[normalized] ?: return@postOrRunOnMain
            if (normalized == SLOT_SHORTS) shortsVolume = clamped
            holder.mutedForStandby = false
            holder.player?.volume = clamped
        }
        return true
    }

    /**
     * Live quality switch without reloading the stream!
     * `maxHeight <= 0` enables Auto ABR; `maxHeight > 0` caps resolution and switches cleanly.
     */
    fun setQuality(slot: String, maxHeight: Int): Boolean {
        val normalized = normalizeSlot(slot)
        val target = maxHeight.coerceAtLeast(0)
        var accepted = false
        runOnMainBlocking {
            val holder = slots[normalized] ?: return@runOnMainBlocking
            val player = holder.player ?: return@runOnMainBlocking
            if (holder.isPreparingNewSource || holder.preparedVideoId == null ||
                holder.terminalErrorMessage != null
            ) return@runOnMainBlocking
            if (holder.isOfflinePlayback) {
                emitTracksChanged(holder, player.currentTracks, readSelectionFromTracks = false)
                return@runOnMainBlocking
            }
            val tracks = player.currentTracks
            if (target > 0 && "${target}p" !in availableQualities(holder, tracks)) return@runOnMainBlocking
            holder.preferredQualityHeight = target
            holder.isExplicitQualitySelection = target > 0
            holder.precachedStartupVideo = null
            holder.coldFastStartCapActive = false
            holder.selectedQualityLabel = if (target > 0) "${target}p" else QUALITY_AUTO

            applyVideoQualityPreferencesOnMain(
                holder = holder,
                player = player,
                maxHeight = target,
                precachedShortsVideo = null,
                forceHighestBitrate = target > 0,
            )
            emitTracksChanged(holder, player.currentTracks, readSelectionFromTracks = false)
            accepted = true
        }
        return accepted
    }

    /**
     * Live multi-dub audio switch (e.g. `vi.3` <-> `en.4`) without reloading the video stream!
     */
    fun setAudioTrack(slot: String, languageCode: String?, trackId: String?): Boolean {
        val normalized = normalizeSlot(slot)
        var accepted = false
        runOnMainBlocking {
            val holder = slots[normalized] ?: return@runOnMainBlocking
            val player = holder.player ?: return@runOnMainBlocking
            if (holder.isPreparingNewSource || holder.terminalErrorMessage != null ||
                !matchesPreparedVideo(holder, player)
            ) return@runOnMainBlocking
            val tracks = player.currentTracks
            val supported = if (!trackId.isNullOrBlank()) {
                findMatchingAudioGroup(tracks, trackId) != null
            } else {
                !languageCode.isNullOrBlank() && extractAudioTracksFromTracks(tracks).any {
                    languageCode.equals(it["languageCode"] as? String, ignoreCase = true)
                }
            }
            if (!supported) return@runOnMainBlocking
            holder.requestedAudioTrackId = trackId
            holder.requestedAudioLanguage = languageCode
            holder.selectedAudioTrackId = trackId
            holder.appliedAudioOverrideKey = null
            applyAudioTrackSelectionOnMain(holder, player, languageCode, trackId)
            // Do NOT read stale player.currentTracks synchronously; ExoPlayer re-evaluates track
            // selection asynchronously on its playback thread and confirms via onTracksChanged.
            emitTracksChanged(holder, player.currentTracks, readSelectionFromTracks = false)
            accepted = true
        }
        return accepted
    }

    fun setEqualizer(
        slot: String,
        gainsDb: List<Double>,
        bassBoostStrength: Int = 0,
        virtualizerStrength: Int = 0,
    ): Map<String, Any?> {
        val key = normalizeSlot(slot)
        lateinit var status: Map<String, Any?>
        runOnMainBlocking {
            val holder = slots.getOrPut(key) { SlotHolder(key) }
            holder.effects.configure(gainsDb, bassBoostStrength, virtualizerStrength)
            status = holder.effects.bind(holder.player?.audioSessionId ?: 0)
        }
        return status
    }

    internal fun hasActiveEqualizer(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        var active = false
        runOnMainBlocking {
            active = slots[normalized]?.effects?.hasEqualizer == true
        }
        return active
    }

    internal fun hasPendingEqualizer(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        var pending = false
        runOnMainBlocking {
            pending = slots[normalized]?.effects?.hasGains == true
        }
        return pending
    }

    fun getTelemetry(slot: String): Map<String, Any?> {
        return telemetry.getTelemetryMap(normalizeSlot(slot))
    }

    fun disposeSlot(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        if (normalized == SLOT_SHORTS) {
            shortsPreloadController.cancelActivePreloads()
        } else if (normalized == SLOT_MAIN) {
            watchPreloadController.cancelActivePreloads()
        }
        postOrRunOnMain {
            if (normalized == SLOT_SHORTS) {
                disposeSingleSlotOnMain(SLOT_SHORTS_NEXT)
            }
            disposeSingleSlotOnMain(normalized)
        }
        return true
    }

    fun releaseStandbyShorts(): Boolean {
        shortsPreloadController.cancelActivePreloads()
        postOrRunOnMain {
            releaseStandbyShortsPlayerOnMain()
        }
        return true
    }

    private fun releaseStandbyShortsPlayerOnMain() {
        val standby = slots[SLOT_SHORTS_NEXT] ?: return
        standby.beginGeneration()
        standby.recoveryJob?.cancel()
        standby.recoveryJob = null
        standby.isPreparingNewSource = false
        standby.pausedWhilePreparing = false
        standby.resumedWhilePreparing = false
        standby.isExplicitQualitySelection = false
        standby.isOfflinePlayback = false
        standby.isRefreshingPausedFrame = false
        standby.isFirstFrameRendered = false
        standby.mutedForStandby = false
        standby.preparedVideoId = null
        standby.currentVideoId = null
        standby.currentTitle = null
        standby.currentAuthor = null
        standby.currentThumbnailUrl = null
        standby.currentManifest = null
        standby.lastPlayRequest = null
        standby.precachedStartupVideo = null
        standby.standbyCodec = null
        standby.standbySourceProvider = null
        standby.standbyManifestCacheHit = false
        standby.standbyPoTokenPresent = false
        standby.standbyFirstByteReceived = false
        standby.lastVideoWidth = 0
        standby.lastVideoHeight = 0
        standby.lastEmittedStatus = STATUS_IDLE
        stopProgressTickerOnMain(standby)
        standby.effects.release()
        if (standby.player != null) {
            listeners.forEach { listener ->
                runCatching { listener.onSlotPlayerDisposed(SLOT_SHORTS_NEXT) }
            }
            standby.player?.clearVideoSurface()
            standby.player?.release()
            standby.player = null
            standby.trackSelector = null
            standby.surfaceAttachedToPlayer = null
        }
        telemetry.clearSlot(SLOT_SHORTS_NEXT)
    }

    private fun disposeSingleSlotOnMain(slotKey: String) {
        val holder = slots.remove(slotKey) ?: return
        holder.beginGeneration()
        holder.recoveryJob?.cancel()
        holder.recoveryJob = null
        holder.isPreparingNewSource = false
        holder.pausedWhilePreparing = false
        holder.resumedWhilePreparing = false
        holder.isOfflinePlayback = false
        holder.isRefreshingPausedFrame = false
        holder.isFirstFrameRendered = false
        holder.mutedForStandby = false
        holder.preparedVideoId = null
        holder.precachedStartupVideo = null
        holder.standbyCodec = null
        holder.standbySourceProvider = null
        holder.standbyManifestCacheHit = false
        holder.standbyPoTokenPresent = false
        holder.standbyFirstByteReceived = false
        stopProgressTickerOnMain(holder)
        holder.effects.release()
        // Notify lifecycle listeners (e.g. KtuberMediaSessionService) BEFORE releasing ExoPlayer
        // so MediaSession never holds a dangling reference to a released player.
        listeners.forEach { listener ->
            runCatching { listener.onSlotPlayerDisposed(slotKey) }
        }
        holder.player?.clearVideoSurface()
        holder.player?.release()
        holder.player = null
        holder.trackSelector = null
        holder.attachedSurface = null
        holder.surfaceAttachedToPlayer = null
        holder.textureId = null
        telemetry.clearSlot(slotKey)
    }

    fun releaseAll() {
        mainHandler.removeCallbacks(releaseIdleStandby)
        engineScope.cancel()
        shortsPreloadController.release()
        watchPreloadController.release()
        val slotKeys = slots.keys.toList()
        runOnMainBlocking {
            for (slotKey in slotKeys) {
                disposeSingleSlotOnMain(slotKey)
            }
        }
        runCatching { simpleCache.release() }
        runCatching { extractor.release() }
        runCatching { poTokenProvider.release() }
        runCatching { httpEngine.close() }
        listeners.clear()
    }

    private fun attachSurfaceIfNeededOnMain(holder: SlotHolder, player: ExoPlayer) {
        val targetSurface = holder.attachedSurface ?: return
        if (holder.surfaceAttachedToPlayer !== targetSurface) {
            player.setVideoSurface(targetSurface)
            holder.surfaceAttachedToPlayer = targetSurface
        }
    }

    private fun getOrCreatePlayerOnMain(slot: String): ExoPlayer {
        val holder = slots.getOrPut(slot) { SlotHolder(slot) }
        holder.player?.let { return it }

        val loadControl = buildLoadControlForSlot(slot)

        val renderersFactory = DefaultRenderersFactory(appContext)
            .setEnableDecoderFallback(true)
            .forceEnableMediaCodecAsynchronousQueueing()

        val trackSelector = DefaultTrackSelector(appContext, AdaptiveTrackSelection.Factory())
        val cachedProfile = codecSelector.getCachedProfileOrFallback()
        trackSelector.parameters = trackSelector.buildUponParameters()
            .clearViewportSizeConstraints()
            .setPreferredVideoMimeTypes(*codecSelector.preferredVideoMimeTypes(0, cachedProfile))
            .build()

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        val player = playerFactoryOverride?.invoke() ?: ExoPlayer.Builder(appContext)
            .setRenderersFactory(renderersFactory)
            .setTrackSelector(trackSelector)
            .setLoadControl(loadControl)
            .setBandwidthMeter(bandwidthMeter)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .setSeekParameters(SeekParameters.CLOSEST_SYNC)
            .setLooper(Looper.getMainLooper())
            .build()

        if (slot == SLOT_MAIN) player.setWakeMode(wakeMode)
        player.addListener(createPlayerListener(holder, player))
        player.addAnalyticsListener(createAnalyticsListener(holder, player))

        holder.trackSelector = trackSelector
        holder.player = player
        attachSurfaceIfNeededOnMain(holder, player)
        listeners.forEach { listener ->
            runCatching { listener.onSlotPlayerCreated(slot, player) }
        }
        return player
    }

    private fun createPlayerListener(holder: SlotHolder, player: ExoPlayer): Player.Listener {
        return object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (holder.isPreparingNewSource || holder.preparedVideoId == null) return
                if (playbackState == Player.STATE_READY) {
                    holder.tracksDiscovered = true
                    if (holder.awaitingRecoveryPlayback) telemetry.markRecovered403(holder.slot)
                }
                if (holder.slot == SLOT_SHORTS_NEXT) {
                    if (playbackState == Player.STATE_READY) {
                        player.playWhenReady = false
                        player.volume = 0f
                    }
                    return
                }
                if (holder.isRefreshingPausedFrame) {
                    if (playbackState == Player.STATE_BUFFERING && !player.playWhenReady) {
                        return
                    }
                    holder.isRefreshingPausedFrame = false
                }
                emitDerivedState(holder, player)
                if (playbackState == Player.STATE_READY) {
                    emitTracksChanged(holder, player.currentTracks)
                    emitProgress(holder, player)
                    rebindEffects(holder, player.audioSessionId)
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (holder.isPreparingNewSource || holder.preparedVideoId == null) return
                if (holder.slot == SLOT_SHORTS_NEXT) {
                    if (isPlaying) {
                        player.pause()
                        player.volume = 0f
                        holder.mutedForStandby = true
                        stopProgressTickerOnMain(holder)
                    }
                    return
                }
                if (isPlaying) {
                    // Only actual playback re-arms recovery. A refreshed URL may fail during prepare.
                    if (holder.awaitingRecoveryPlayback) telemetry.markRecovered403(holder.slot)
                    holder.awaitingRecoveryPlayback = false
                    holder.isRefreshingPausedFrame = false
                }
                emitDerivedState(holder, player)
                listeners.forEach { it.onPlaybackActiveChanged(holder.slot, isPlaying) }
                if (isPlaying) {
                    pauseOtherSlotsOnMain(activeSlot = holder.slot)
                    startProgressTickerOnMain(holder)
                } else if (player.playbackState != Player.STATE_BUFFERING) {
                    stopProgressTickerOnMain(holder)
                    emitProgress(holder, player)
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                if (holder.isPreparingNewSource || holder.terminalErrorMessage != null ||
                    !matchesPreparedVideo(holder, player)
                ) return
                holder.isRefreshingPausedFrame = false
                stopProgressTickerOnMain(holder)
                val expiredUrl = KtuberLoadErrorHandlingPolicy.isExpiredUrl(error)
                if (expiredUrl || error.cause is IOException ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS
                ) {
                    holder.currentManifest?.let { extractor.invalidateManifest(it, holder.currentRole) }
                }
                if (holder.slot == SLOT_SHORTS_NEXT) {
                    holder.terminalErrorMessage = error.message ?: error.errorCodeName
                    holder.lastEmittedStatus = STATUS_ERROR
                    Log.w(TAG, "Standby Short error (videoId=${holder.currentVideoId}): ${error.errorCodeName}: ${error.message}")
                    return
                }
                if (!holder.isOfflinePlayback &&
                    !holder.awaitingRecoveryPlayback &&
                    expiredUrl &&
                    !holder.currentVideoId.isNullOrBlank() &&
                    holder.lastPlayRequest != null
                ) {
                    recoverExpiredUrlOnMain(holder, player, error)
                    return
                }
                val message = "${error.errorCodeName}: ${error.message ?: "Playback error"}"
                Log.e(TAG, "Player error on slot=${holder.slot}: $message", error)
                emitState(holder, STATUS_ERROR, message)
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (holder.isPreparingNewSource) return
                if (!matchesPreparedVideo(holder, player)) return
                if (videoSize.width > 0 && videoSize.height > 0) {
                    holder.lastVideoWidth = videoSize.width
                    holder.lastVideoHeight = videoSize.height
                    listeners.forEach { listener ->
                        listener.onVideoSizeChanged(holder.slot, videoSize.width, videoSize.height)
                    }
                    if (holder.slot != SLOT_SHORTS_NEXT) {
                        emitEvent(
                            holder,
                            linkedMapOf(
                                "type" to "videoSize",
                                "width" to videoSize.width,
                                "height" to videoSize.height,
                            ),
                        )
                    }
                }
            }

            override fun onTracksChanged(tracks: Tracks) {
                if (holder.isPreparingNewSource) return
                if (!matchesPreparedVideo(holder, player)) return

                holder.tracksDiscovered = true
                // Apply pending exact audio trackId override once the new video's tracks arrive
                // (crucial when multiple tracks share the same languageCode, e.g. en.4 vs en.5 or vi.3 vs vi.4).
                val desiredTrackId = holder.requestedAudioTrackId
                val overrideKey = "${holder.preparedVideoId}:$desiredTrackId"
                if (!desiredTrackId.isNullOrBlank() &&
                    tracks.groups.isNotEmpty() &&
                    holder.appliedAudioOverrideKey != overrideKey
                ) {
                    val alreadySelected = isAudioTrackIdSelected(tracks, desiredTrackId)
                    holder.appliedAudioOverrideKey = overrideKey
                    if (!alreadySelected) {
                        applyAudioTrackOverrideIfPresent(holder, player, desiredTrackId, tracks)
                    }
                }

                if (holder.slot == SLOT_SHORTS_NEXT) {
                    syncSelectedAudioTrackIdFromTracks(holder, tracks)
                    return
                }

                emitTracksChanged(holder, tracks, readSelectionFromTracks = true)
            }

            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                if (holder.slot != SLOT_SHORTS_NEXT) rebindEffects(holder, audioSessionId)
            }
        }
    }

    private fun audioTrackId(format: Format): String? =
        InMemoryDashBuilder.extractAudioTrackIdFromFormatId(format.id) ?: format.language

    private fun syncSelectedAudioTrackIdFromTracks(holder: SlotHolder, tracks: Tracks) {
        holder.selectedAudioTrackId = null
        for (group in tracks.groups) {
            if (!group.isSelected || group.type != C.TRACK_TYPE_AUDIO) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSelected(i) || !group.isTrackSupported(i)) continue
                holder.selectedAudioTrackId = audioTrackId(group.getTrackFormat(i))
                return
            }
        }
    }

    private fun createAnalyticsListener(holder: SlotHolder, player: ExoPlayer): AnalyticsListener {
        return object : AnalyticsListener {
            override fun onLoadError(
                eventTime: AnalyticsListener.EventTime,
                loadEventInfo: LoadEventInfo,
                mediaLoadData: MediaLoadData,
                error: IOException,
                wasCanceled: Boolean,
            ) {
                if (wasCanceled || holder.isPreparingNewSource || !matchesPreparedVideo(holder, player)) return
                val timeline = eventTime.timeline
                if (!timeline.isEmpty && eventTime.windowIndex in 0 until timeline.windowCount &&
                    timeline.getWindow(eventTime.windowIndex, Timeline.Window()).mediaItem.mediaId != holder.preparedVideoId
                ) return
                if (holder.slot == SLOT_SHORTS_NEXT) {
                    holder.standbyRetryCount++
                } else {
                    telemetry.markRetry(holder.slot)
                }
            }

            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                elapsedRealtimeMs: Long,
                initializationDurationMs: Long,
            ) {
                if (holder.isPreparingNewSource || !matchesPreparedVideo(holder, player)) return
                if (isShortsFamilySlot(holder.slot) && holder.standbyCodec == null) {
                    holder.standbyCodec = decoderName
                    holder.standbyDecoderInitDurationMs = initializationDurationMs
                }
                if (holder.slot == SLOT_SHORTS_NEXT) {
                    return
                }
                telemetry.markDecoderInit(holder.slot, decoderName, initializationDurationMs)
            }

            override fun onVideoInputFormatChanged(
                eventTime: AnalyticsListener.EventTime,
                format: Format,
                decoderReuseEvaluation: DecoderReuseEvaluation?,
            ) {
                if (holder.isPreparingNewSource || holder.isFirstFrameRendered || !matchesPreparedVideo(holder, player)) return
                if (isShortsFamilySlot(holder.slot) && holder.standbyVideoFormat == null) {
                    holder.standbyVideoFormat = format
                }
                if (holder.slot != SLOT_SHORTS_NEXT) recordInitialVideoFormat(holder, player, format)
            }

            override fun onRenderedFirstFrame(
                eventTime: AnalyticsListener.EventTime,
                output: Any,
                renderTimeMs: Long,
            ) {
                if (holder.isPreparingNewSource || !matchesPreparedVideo(holder, player)) return
                holder.isFirstFrameRendered = true
                runCatching { poTokenProvider.refreshIfNeededAsync() }
                if (holder.awaitingRecoveryPlayback) telemetry.markRecovered403(holder.slot)
                // Release startup-only video constraints as soon as the first frame renders.
                if (!holder.isExplicitQualitySelection &&
                    (holder.precachedStartupVideo != null || holder.coldFastStartCapActive)
                ) {
                    holder.precachedStartupVideo = null
                    holder.coldFastStartCapActive = false
                    applyVideoQualityPreferencesOnMain(
                        holder = holder,
                        player = player,
                        maxHeight = holder.preferredQualityHeight,
                        precachedShortsVideo = null,
                        forceHighestBitrate = false,
                    )
                }
                val width = holder.lastVideoWidth.takeIf { it > 0 }
                    ?: player.videoSize.width.coerceAtLeast(0)
                val height = holder.lastVideoHeight.takeIf { it > 0 }
                    ?: player.videoSize.height.coerceAtLeast(0)

                if (holder.slot == SLOT_SHORTS_NEXT) {
                    val standbyEvent = linkedMapOf<String, Any?>(
                        "type" to "firstFrame",
                        "width" to width,
                        "height" to height,
                    )
                    holder.textureId?.let { standbyEvent["textureId"] = it }
                    emitEvent(holder, standbyEvent)
                    return
                }

                recordInitialVideoFormat(holder, player, player.videoFormat)
                telemetry.markInitialVideoFormat(holder.slot, itag = null, height = height.takeIf { it > 0 })
                val snapshot = telemetry.markFirstFrameRendered(holder.slot) ?: return
                val activeEvent = linkedMapOf<String, Any?>(
                    "type" to "firstFrame",
                    "width" to width,
                    "height" to height,
                    "telemetry" to snapshot.toMap(),
                )
                holder.textureId?.let { activeEvent["textureId"] = it }
                emitEvent(holder, activeEvent)
            }
        }
    }

    private fun recordInitialVideoFormat(holder: SlotHolder, player: ExoPlayer, format: Format?) {
        val manifest = holder.currentManifest
        val localConfiguration = player.currentMediaItem?.localConfiguration
        val formatItag = format?.id?.toIntOrNull()
        val stream = manifest?.let {
            (it.videoStreams.asSequence() + it.progressiveStreams.asSequence()).firstOrNull { stream ->
                if (holder.standbySourceProvider == "InMemoryDash") {
                    stream.itag == formatItag
                } else {
                    localConfiguration?.customCacheKey == InMemoryDashBuilder.buildCacheKey(it.videoId, stream)
                }
            }
        }
        telemetry.markInitialVideoFormat(
            holder.slot,
            itag = stream?.itag,
            height = format?.height?.takeIf { it > 0 } ?: stream?.height,
        )
    }

    private fun matchesPreparedVideo(holder: SlotHolder, player: ExoPlayer): Boolean {
        val preparedId = holder.preparedVideoId ?: return false
        val activeMediaId = player.currentMediaItem?.mediaId
        return activeMediaId == null || activeMediaId == preparedId
    }

    private fun buildStreamSourceResolver(
        preferredHeight: Int,
        preferVietnameseAudio: Boolean,
    ): StreamSourceResolver {
        return StreamSourceResolver(
            providers = listOf(
                sabrProvider,
                InMemoryDashStreamSourceProvider(
                    dashBuilder = dashBuilder,
                    preferredQualityHeightProvider = { preferredHeight },
                    preferVietnameseAudioProvider = { preferVietnameseAudio },
                ),
                HlsAndProgressiveStreamSourceProvider(
                    codecSelector = codecSelector,
                    preferVietnameseAudioProvider = { preferVietnameseAudio },
                    preferredQualityHeightProvider = { preferredHeight },
                ),
            ),
        )
    }

    /**
     * One refresh per HTTP 403/410 episode (e.g. IP-bound URL invalidated on Wi-Fi <-> 4G switch or URL expiry):
     * saves [ExoPlayer.getCurrentPosition], refreshes manifest once with `forceRefresh = true`,
     * rebuilds MediaSource, and seeks back to `resumePos` seamlessly.
     */
    private fun recoverExpiredUrlOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        originalError: PlaybackException,
    ) {
        val videoId = holder.currentVideoId?.takeIf { it.isNotBlank() } ?: return
        val request = holder.lastPlayRequest ?: return
        val slot = holder.slot
        val role = holder.currentRole
        val generation = holder.playGeneration
        val resumePos = player.currentPosition.coerceAtLeast(0L)
        val shouldResumePlay = player.playWhenReady
        val wasLive = player.isCurrentMediaItemLive || holder.currentManifest?.isLive == true || role == PlaybackRole.LIVE
        val preferredQualityHeight = holder.preferredQualityHeight
        val preferVietnameseAudio = holder.preferVietnameseAudio

        holder.awaitingRecoveryPlayback = true
        holder.coldFastStartCapActive = false
        holder.precachedStartupVideo = null
        holder.isPreparingNewSource = true
        holder.isFirstFrameRendered = false
        holder.pausedWhilePreparing = false
        holder.resumedWhilePreparing = false
        emitState(holder, STATUS_LOADING, null)
        telemetry.markRetry(slot)

        holder.recoveryJob?.cancel()
        holder.recoveryJob = engineScope.launch {
            try {
                Log.w(TAG, "HTTP 403/410 on slot=$slot videoId=$videoId at ${resumePos}ms; refreshing manifest once")
                val freshManifest = loadManifestAndProfile(videoId, role, forceRefresh = true)
                if (holder.playGeneration != generation) return@launch

                extractMediaHost(freshManifest)?.let { host ->
                    runCatching { httpEngine.prewarmDualSockets(host) }
                }

                val dataSourceFactory = buildMediaDataSourceFactory(
                    slot = slot,
                    videoId = videoId,
                    userAgent = freshManifest.userAgent,
                    useCache = !freshManifest.isLive,
                    expectedVisitorData = freshManifest.visitorDataUsed,
                    slotProvider = { holder.slot },
                    onStandbyFirstByte = { holder.standbyFirstByteReceived = true },
                )
                val resolved = buildStreamSourceResolver(
                    preferredHeight = preferredQualityHeight,
                    preferVietnameseAudio = preferVietnameseAudio,
                ).resolve(freshManifest, dataSourceFactory)
                    ?: throw IllegalStateException("No playable stream after HTTP 403/410 refresh for videoId=$videoId")

                val mediaMetadata = buildMediaMetadata(request, freshManifest)
                val enrichedSource = MetadataUpdatingMediaSource(
                    wrapped = resolved.mediaSource,
                    mediaId = videoId,
                    mediaMetadata = mediaMetadata,
                )

                withContext(Dispatchers.Main.immediate) {
                    if (holder.playGeneration != generation) return@withContext
                    val activePlayer = holder.player ?: return@withContext
                    val effectivePlayWhenReady = (shouldResumePlay || holder.resumedWhilePreparing) && !holder.pausedWhilePreparing
                    holder.pausedWhilePreparing = false
                    holder.resumedWhilePreparing = false
                    if (effectivePlayWhenReady) {
                        pauseOtherSlotsOnMain(activeSlot = slot)
                    }
                    holder.tracksDiscovered = false
                    holder.currentManifest = freshManifest
                    holder.preparedVideoId = videoId
                    holder.isPreparingNewSource = false
                    holder.appliedAudioOverrideKey = null

                    val effectiveAudioLang = holder.requestedAudioLanguage
                        ?: InMemoryDashBuilder.resolveAudioLanguageCode(null, holder.requestedAudioTrackId)
                    applyTrackPreferencesOnMain(
                        holder = holder,
                        player = activePlayer,
                        maxHeight = holder.preferredQualityHeight,
                        preferredAudioLanguage = effectiveAudioLang,
                        precachedShortsVideo = null,
                        forceHighestBitrate = holder.isExplicitQualitySelection && holder.preferredQualityHeight > 0,
                    )

                    if (!freshManifest.isLive && !wasLive && resumePos > 0L) {
                        activePlayer.setMediaSource(enrichedSource, resumePos)
                    } else {
                        activePlayer.setMediaSource(enrichedSource)
                    }
                    activePlayer.playWhenReady = effectivePlayWhenReady
                    activePlayer.prepare()
                    startProgressTickerOnMain(holder)
                    Log.i(TAG, "Recovered HTTP 403/410 on slot=$slot videoId=$videoId at ${resumePos}ms")
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.e(TAG, "HTTP 403/410 recovery failed on slot=$slot videoId=$videoId: ${t.message}", t)
                withContext(Dispatchers.Main.immediate) {
                    if (holder.playGeneration == generation) {
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        val message = "${originalError.errorCodeName}: ${t.message ?: originalError.message ?: "HTTP 403/410 recovery failed"}"
                        emitState(holder, STATUS_ERROR, message)
                    }
                }
            } finally {
                val job = coroutineContext[Job]
                postOrRunOnMain {
                    if (holder.recoveryJob === job) {
                        holder.recoveryJob = null
                    }
                }
            }
        }
    }

    private fun applyTrackPreferencesOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        maxHeight: Int,
        preferredAudioLanguage: String?,
        precachedShortsVideo: EngineStreamFormat?,
        forceHighestBitrate: Boolean = false,
        coldFastStartMaxHeight: Int = 0,
    ) {
        val builder = buildVideoParametersBuilder(
            currentParams = player.trackSelectionParameters,
            manifest = holder.currentManifest,
            maxHeight = maxHeight,
            precachedShortsVideo = precachedShortsVideo,
            codecSelector = codecSelector,
            forceHighestBitrate = forceHighestBitrate,
            profile = codecSelector.getCachedProfileOrFallback(),
            coldFastStartMaxHeight = coldFastStartMaxHeight,
        ).clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, holder.isAudioOnly)

        if (!preferredAudioLanguage.isNullOrBlank()) {
            builder.setPreferredAudioLanguage(preferredAudioLanguage)
        } else {
            builder.setPreferredAudioLanguages()
        }

        player.trackSelectionParameters = builder.build()
    }

    private fun applyVideoQualityPreferencesOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        maxHeight: Int,
        precachedShortsVideo: EngineStreamFormat?,
        forceHighestBitrate: Boolean = false,
    ) {
        val builder = buildVideoParametersBuilder(
            currentParams = player.trackSelectionParameters,
            manifest = holder.currentManifest,
            maxHeight = maxHeight,
            precachedShortsVideo = precachedShortsVideo,
            codecSelector = codecSelector,
            forceHighestBitrate = forceHighestBitrate,
            profile = codecSelector.getCachedProfileOrFallback(),
        )
        player.trackSelectionParameters = builder.build()
    }

    private fun applyAudioTrackSelectionOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        languageCode: String?,
        trackId: String?,
    ) {
        val resolvedLang = InMemoryDashBuilder.resolveAudioLanguageCode(languageCode, trackId)
        val builder = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)

        if (!resolvedLang.isNullOrBlank()) {
            builder.setPreferredAudioLanguage(resolvedLang)
        } else {
            builder.setPreferredAudioLanguages()
        }

        if (!trackId.isNullOrBlank() && matchesPreparedVideo(holder, player)) {
            val matchingGroup = findMatchingAudioGroup(player.currentTracks, trackId)
            if (matchingGroup != null) {
                val trackIndices = matchingAudioIndices(matchingGroup, trackId)
                builder.setOverrideForType(
                    TrackSelectionOverride(matchingGroup.mediaTrackGroup, trackIndices),
                )
                holder.appliedAudioOverrideKey = "${holder.preparedVideoId}:$trackId"
            }
        }

        player.trackSelectionParameters = builder.build()
    }

    private fun applyAudioTrackOverrideIfPresent(
        holder: SlotHolder,
        player: ExoPlayer,
        trackId: String,
        tracks: Tracks,
    ): Boolean {
        val matchingGroup = findMatchingAudioGroup(tracks, trackId) ?: return false
        val trackIndices = matchingAudioIndices(matchingGroup, trackId)
        val builder = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setOverrideForType(
                TrackSelectionOverride(matchingGroup.mediaTrackGroup, trackIndices),
            )
        val lang = InMemoryDashBuilder.resolveAudioLanguageCode(holder.requestedAudioLanguage, trackId)
        if (!lang.isNullOrBlank()) {
            builder.setPreferredAudioLanguage(lang)
        }
        player.trackSelectionParameters = builder.build()
        return true
    }

    private fun matchingAudioIndices(group: Tracks.Group, trackId: String): List<Int> =
        (0 until group.length).filter { i ->
            group.isTrackSupported(i) && audioTrackId(group.getTrackFormat(i)).equals(trackId, ignoreCase = true)
        }

    private fun findMatchingAudioGroup(tracks: Tracks, trackId: String): Tracks.Group? =
        tracks.groups.firstOrNull { group ->
            group.type == C.TRACK_TYPE_AUDIO && matchingAudioIndices(group, trackId).isNotEmpty()
        }

    private fun isAudioTrackIdSelected(tracks: Tracks, trackId: String): Boolean =
        tracks.groups.any { group ->
            group.type == C.TRACK_TYPE_AUDIO && group.isSelected &&
                matchingAudioIndices(group, trackId).any(group::isTrackSelected)
        }

    private fun rebindEffects(holder: SlotHolder, sessionId: Int) {
        if (!holder.effects.requested) return
        val status = holder.effects.bind(sessionId)
        emitEvent(holder, status + ("type" to "audioEffects"))
    }

    private fun pauseOtherSlotsOnMain(activeSlot: String) {
        for ((key, other) in slots) {
            if (key == activeSlot) continue
            val keepPreparingStandby = activeSlot == SLOT_SHORTS && key == SLOT_SHORTS_NEXT
            if (other.isPreparingNewSource && !keepPreparingStandby) {
                other.pausedWhilePreparing = true
                other.resumedWhilePreparing = false
            }
            if (key == SLOT_SHORTS_NEXT) other.mutedForStandby = true
            val otherPlayer = other.player ?: continue
            if (otherPlayer.isPlaying || otherPlayer.playWhenReady) {
                otherPlayer.pause()
                stopProgressTickerOnMain(other)
            }
            if (key == SLOT_SHORTS_NEXT) otherPlayer.volume = 0f
        }
    }

    internal fun buildMediaDataSourceFactory(
        slot: String,
        videoId: String,
        userAgent: String,
        useCache: Boolean = true,
        expectedVisitorData: String? = null,
        slotProvider: () -> String = { slot },
        onStandbyFirstByte: (() -> Unit)? = null,
    ): DataSource.Factory {
        val firstByteRecorded = AtomicBoolean(false)
        val standbyByteRecorded = AtomicBoolean(false)
        val firstByteListener = object : TransferListener {
            override fun onTransferInitializing(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
            override fun onTransferStart(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
            override fun onBytesTransferred(
                source: DataSource,
                dataSpec: DataSpec,
                isNetwork: Boolean,
                bytesTransferred: Int,
            ) {
                if (bytesTransferred > 0) {
                    if (standbyByteRecorded.compareAndSet(false, true)) {
                        onStandbyFirstByte?.invoke()
                    }
                    val activeSlot = slotProvider()
                    if (activeSlot != SLOT_SHORTS_NEXT && firstByteRecorded.compareAndSet(false, true)) {
                        telemetry.markFirstByte(activeSlot, videoId)
                    }
                }
            }

            override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
        }

        val httpFactory = httpEngine.getMedia3DataSourceFactory(userAgent)
        val rangeFactory = YouTubeRangeDataSourceFactory(
            upstreamFactory = httpFactory,
            poTokenProvider = poTokenProvider,
            expectedVisitorData = expectedVisitorData,
            redirectCache = redirectCache,
        )

        // Live streams bypass SimpleCache AND StableUriDataSource so 302 redirects on HLS/DASH
        // manifests resolve relative segment URIs against the redirected host/path cleanly.
        if (!useCache) {
            return DataSource.Factory {
                rangeFactory.createDataSource().apply {
                    addTransferListener(bandwidthMeter)
                    addTransferListener(firstByteListener)
                }
            }
        }

        val stableRangeFactory = StableUriDataSourceFactory(rangeFactory)
        val meteredUpstreamFactory = DataSource.Factory {
            stableRangeFactory.createDataSource().apply {
                addTransferListener(bandwidthMeter)
                addTransferListener(firstByteListener)
            }
        }

        val cacheFactory = CacheDataSource.Factory()
            .setCache(simpleCache)
            .setUpstreamDataSourceFactory(meteredUpstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

        // Wrap outer CacheDataSource so 100% cache-hit Shorts also record T4_FirstByte immediately.
        return DataSource.Factory {
            cacheFactory.createDataSource().apply {
                addTransferListener(firstByteListener)
            }
        }
    }

    private fun buildLocalDataSourceFactory(
        slot: String,
        videoId: String,
    ): DataSource.Factory {
        val firstByteRecorded = AtomicBoolean(false)
        val firstByteListener = object : TransferListener {
            override fun onTransferInitializing(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
            override fun onTransferStart(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
            override fun onBytesTransferred(
                source: DataSource,
                dataSpec: DataSpec,
                isNetwork: Boolean,
                bytesTransferred: Int,
            ) {
                if (bytesTransferred > 0 && firstByteRecorded.compareAndSet(false, true)) {
                    telemetry.markFirstByte(slot, videoId)
                }
            }

            override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
        }

        val defaultFactory = DefaultDataSource.Factory(appContext)
        return DataSource.Factory {
            defaultFactory.createDataSource().apply {
                addTransferListener(firstByteListener)
            }
        }
    }

    internal fun buildLocalMediaSource(
        request: PlayVideoRequest,
        localUri: Uri,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource {
        val mediaMetadata = buildOfflineMediaMetadata(request)
        val mediaId = request.videoId.trim()
        val mediaItem = MediaItem.Builder()
            .setMediaId(mediaId)
            .setUri(localUri)
            .setMediaMetadata(mediaMetadata)
            .build()
        val progressiveSource = ProgressiveMediaSource.Factory(dataSourceFactory)
            .createMediaSource(mediaItem)
        return MetadataUpdatingMediaSource(
            wrapped = progressiveSource,
            mediaId = mediaId,
            mediaMetadata = mediaMetadata,
        )
    }

    private fun derivePlayerStatus(player: ExoPlayer): String {
        return when {
            player.playbackState == Player.STATE_ENDED -> STATUS_COMPLETED
            player.playbackState == Player.STATE_BUFFERING -> STATUS_LOADING
            player.playbackState == Player.STATE_IDLE -> STATUS_IDLE
            player.isPlaying -> STATUS_PLAYING
            else -> STATUS_PAUSED
        }
    }

    private fun emitDerivedState(holder: SlotHolder, player: ExoPlayer) {
        // Media3 sends STATE_IDLE immediately after onPlayerError, then isPlaying=false.
        if (holder.terminalErrorMessage != null) return
        emitState(holder, derivePlayerStatus(player), null)
    }

    private fun emitState(holder: SlotHolder, status: String, errorMessage: String?) {
        if (status == STATUS_ERROR) {
            holder.effects.release()
            holder.terminalErrorMessage = errorMessage ?: "Playback error"
        }
        if (holder.lastEmittedStatus == status && errorMessage == null) return
        holder.lastEmittedStatus = status
        val event = linkedMapOf<String, Any?>(
            "type" to "state",
            "isAudioOnly" to holder.isAudioOnly,
            "status" to status,
            "errorMessage" to errorMessage,
        )
        if (holder.slot == SLOT_SHORTS) {
            holder.textureId?.let { event["textureId"] = it }
        }
        emitEvent(holder, event)
    }

    private fun emitProgress(holder: SlotHolder, player: ExoPlayer) {
        if (holder.terminalErrorMessage != null || holder.isPreparingNewSource) return
        val durationMs = player.duration.takeIf { it != C.TIME_UNSET && it >= 0L }
            ?: holder.currentManifest?.durationMs?.takeIf { it > 0L }
            ?: 0L
        emitEvent(
            holder,
            linkedMapOf(
                "type" to "progress",
                "positionMs" to player.currentPosition.coerceAtLeast(0L),
                "durationMs" to durationMs,
                "bufferedPositionMs" to player.bufferedPosition.coerceAtLeast(0L),
            ),
        )
    }

    private fun emitTracksChanged(
        holder: SlotHolder,
        tracks: Tracks,
        readSelectionFromTracks: Boolean = true,
    ) {
        val availableQualities = availableQualities(holder, tracks)
        val availableAudioTracks = availableAudioTracks(holder, tracks)
        if (readSelectionFromTracks && hasPreparedTracks(holder, tracks)) {
            syncSelectedAudioTrackIdFromTracks(holder, tracks)
        }
        val requested = "${holder.preferredQualityHeight}p"
        val selectedQuality = when {
            holder.isOfflinePlayback -> QUALITY_OFFLINE
            holder.preferredQualityHeight <= 0 -> QUALITY_AUTO
            !hasPreparedTracks(holder, tracks) || requested in availableQualities -> requested
            else -> QUALITY_AUTO
        }
        holder.selectedQualityLabel = selectedQuality

        emitEvent(
            holder,
            linkedMapOf(
                "type" to "tracksChanged",
                "isAudioOnly" to holder.isAudioOnly,
                "selectedQuality" to selectedQuality,
                "selectedAudioTrackId" to holder.selectedAudioTrackId,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
            ),
        )
    }

    private fun startProgressTickerOnMain(holder: SlotHolder) {
        if (holder.progressTickerRunning) return
        holder.progressTickerRunning = true
        mainHandler.removeCallbacks(holder.progressRunnable)
        mainHandler.post(holder.progressRunnable)
    }

    private fun stopProgressTickerOnMain(holder: SlotHolder) {
        holder.progressTickerRunning = false
        mainHandler.removeCallbacks(holder.progressRunnable)
    }

    fun sendMediaAction(action: String) {
        slots[SLOT_MAIN]?.let { emitEvent(it, mapOf("type" to "mediaAction", "action" to action)) }
    }

    private fun emitEvent(holder: SlotHolder, payload: Map<String, Any?>) {
        val event = payload + mapOf(
            "slot" to holder.slot,
            "videoId" to holder.currentVideoId.orEmpty(),
            "playGeneration" to holder.playGeneration,
        )
        postOrRunOnMain {
            listeners.forEach { listener ->
                runCatching { listener.onEngineEvent(event) }
            }
        }
    }

    // Manifest options are provisional until Media3 exposes the resolved source's groups.
    private fun hasPreparedTracks(holder: SlotHolder, tracks: Tracks): Boolean =
        holder.tracksDiscovered || !tracks.isEmpty

    private fun availableQualities(holder: SlotHolder, tracks: Tracks): List<String> = when {
        holder.isOfflinePlayback -> listOf(QUALITY_OFFLINE)
        hasPreparedTracks(holder, tracks) -> extractQualitiesFromTracks(tracks)
        else -> holder.currentManifest?.let(::computeAvailableQualities) ?: listOf(QUALITY_AUTO)
    }

    private fun availableAudioTracks(holder: SlotHolder, tracks: Tracks): List<Map<String, Any?>> =
        if (hasPreparedTracks(holder, tracks)) extractAudioTracksFromTracks(tracks)
        else holder.currentManifest?.let(::computeAvailableAudioTracks).orEmpty()

    private fun computeAvailableQualities(manifest: EngineStreamManifest): List<String> {
        val tiers = (manifest.videoStreams + manifest.progressiveStreams)
            .map { HardwareCodecSelector.effectiveResolutionTier(it) }
            .filter { it > 0 }
            .distinct()
            .sortedDescending()
            .map { "${it}p" }
        return listOf(QUALITY_AUTO) + tiers
    }

    private fun extractQualitiesFromTracks(tracks: Tracks): List<String> {
        val tiers = mutableSetOf<Int>()
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_VIDEO) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSupported(i)) continue
                val fmt = group.getTrackFormat(i)
                val tier = when {
                    fmt.width > 0 && fmt.height > 0 -> minOf(fmt.width, fmt.height)
                    fmt.height > 0 -> fmt.height
                    fmt.width > 0 -> fmt.width
                    else -> 0
                }
                if (tier > 0) tiers.add(tier)
            }
        }
        return listOf(QUALITY_AUTO) + tiers.sortedDescending().map { "${it}p" }
    }

    private fun computeAvailableAudioTracks(manifest: EngineStreamManifest): List<Map<String, Any?>> {
        val seen = LinkedHashMap<String, EngineAudioTrack>()
        for (stream in manifest.audioStreams) {
            val track = stream.audioTrack ?: continue
            if (track.id.isNotBlank() && !seen.containsKey(track.id)) {
                seen[track.id] = track
            }
        }
        return seen.values.map { track ->
            linkedMapOf<String, Any?>(
                "id" to track.id,
                "displayName" to track.displayName,
                "languageCode" to track.languageCode,
                "isDefault" to track.isDefault,
                "isAutoDubbed" to track.isAutoDubbed,
            )
        }
    }

    internal fun extractAudioTracksFromTracks(tracks: Tracks): List<Map<String, Any?>> {
        val result = mutableListOf<Map<String, Any?>>()
        val seen = mutableSetOf<String>()
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_AUDIO) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSupported(i)) continue
                val format = group.getTrackFormat(i)
                val id = audioTrackId(format) ?: continue
                if (!seen.add(id)) continue
                result.add(
                    linkedMapOf(
                        "id" to id,
                        "displayName" to (format.label ?: format.language ?: id),
                        "languageCode" to format.language,
                        "isDefault" to ((format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0),
                        "isAutoDubbed" to ((format.roleFlags and C.ROLE_FLAG_DUB) != 0),
                    ),
                )
            }
        }
        return result
    }

    private fun resolveInitialAudioTrack(
        manifest: EngineStreamManifest,
        preferVietnameseAudio: Boolean,
    ): EngineAudioTrack? {
        return manifest.audioStreams
            .filter { it.audioTrack != null }
            .sortedWith(
                compareByDescending<EngineStreamFormat> {
                    InMemoryDashBuilder.audioPreferenceScore(it, preferVietnameseAudio)
                }.thenByDescending { it.averageBitrate ?: it.bitrate },
            )
            .firstOrNull()
            ?.audioTrack
    }

    private fun resolveDurationMs(manifest: EngineStreamManifest): Long {
        if (manifest.durationMs > 0L || manifest.isLive) return manifest.durationMs
        return (manifest.videoStreams + manifest.audioStreams + manifest.progressiveStreams)
            .mapNotNull { it.approxDurationMs?.takeIf { d -> d > 0L } }
            .maxOrNull()
            ?: 0L
    }

    private fun hasVietnameseAudio(manifest: EngineStreamManifest): Boolean {
        return manifest.audioStreams.any { InMemoryDashBuilder.isVietnameseAudio(it) }
    }

    private fun extractMediaHost(manifest: EngineStreamManifest): String? {
        val sampleUrl = manifest.videoStreams.firstOrNull()?.url
            ?: manifest.audioStreams.firstOrNull()?.url
            ?: manifest.hlsManifestUrl
            ?: manifest.progressiveStreams.firstOrNull()?.url
            ?: return null
        return runCatching { Uri.parse(sampleUrl).host }.getOrNull()?.takeIf { it.isNotBlank() }
    }

    private fun buildMediaMetadata(
        request: PlayVideoRequest,
        manifest: EngineStreamManifest,
    ): MediaMetadata {
        val builder = MediaMetadata.Builder()
            .setTitle(request.title?.takeIf { it.isNotBlank() } ?: manifest.title ?: manifest.videoId)
        request.author?.takeIf { it.isNotBlank() }?.let { builder.setArtist(it) }
        request.thumbnailUrl?.takeIf { it.isNotBlank() }?.let { url ->
            runCatching { Uri.parse(url) }.getOrNull()?.let { builder.setArtworkUri(it) }
        }
        return builder.build()
    }

    private fun buildOfflineMediaMetadata(request: PlayVideoRequest): MediaMetadata {
        val builder = MediaMetadata.Builder()
            .setTitle(request.title?.takeIf { it.isNotBlank() } ?: request.videoId.trim())
        request.author?.takeIf { it.isNotBlank() }?.let { builder.setArtist(it) }
        request.thumbnailUrl?.takeIf { it.isNotBlank() }?.let { url ->
            runCatching { Uri.parse(url) }.getOrNull()?.let { builder.setArtworkUri(it) }
        }
        return builder.build()
    }

    private fun createSimpleCache(context: Context, customCacheDir: File? = null): SimpleCache {
        val cacheDir = customCacheDir ?: File(context.cacheDir, CACHE_DIR_NAME)
        val evictor = LeastRecentlyUsedCacheEvictor(SIMPLE_CACHE_MAX_BYTES)
        val dbProvider = StandaloneDatabaseProvider(context)
        return SimpleCache(cacheDir, evictor, dbProvider)
    }

    private fun normalizeSlot(slot: String): String {
        return when (slot.lowercase().trim()) {
            SLOT_SHORTS -> SLOT_SHORTS
            SLOT_SHORTS_NEXT -> SLOT_SHORTS_NEXT
            else -> SLOT_MAIN
        }
    }

    private fun postOrRunOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun runOnMainBlocking(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
            return
        }
        val latch = java.util.concurrent.CountDownLatch(1)
        var failure: Throwable? = null
        mainHandler.post {
            try {
                block()
            } catch (t: Throwable) {
                failure = t
            } finally {
                latch.countDown()
            }
        }
        latch.await()
        failure?.let { throw it }
    }

    /**
     * Wraps any [MediaSource] so Media3's [androidx.media3.session.MediaSessionService] receives
     * rich [MediaMetadata] (title, channel author, artwork URI) regardless of source provider.
     */
    private class MetadataUpdatingMediaSource(
        wrapped: MediaSource,
        private val mediaId: String,
        private val mediaMetadata: MediaMetadata,
        private val snapInitialPosition: Boolean = false,
    ) : WrappingMediaSource(wrapped) {

        private val enrichedItem: MediaItem by lazy {
            super.getMediaItem().buildUpon()
                .setMediaId(mediaId)
                .setMediaMetadata(mediaMetadata)
                .build()
        }

        override fun getMediaItem(): MediaItem = enrichedItem

        override fun createPeriod(id: MediaSource.MediaPeriodId, allocator: Allocator, startPositionUs: Long): MediaPeriod {
            val period = super.createPeriod(id, allocator, startPositionUs)
            return if (snapInitialPosition && startPositionUs > 0L) SyncResumeMediaPeriod(period) else period
        }

        override fun releasePeriod(mediaPeriod: MediaPeriod) {
            super.releasePeriod((mediaPeriod as? SyncResumeMediaPeriod)?.child ?: mediaPeriod)
        }

        override fun onChildSourceInfoRefreshed(newTimeline: Timeline) {
            refreshSourceInfo(
                object : ForwardingTimeline(newTimeline) {
                    override fun getWindow(
                        windowIndex: Int,
                        window: Window,
                        defaultPositionProjectionUs: Long,
                    ): Window {
                        super.getWindow(windowIndex, window, defaultPositionProjectionUs)
                        window.mediaItem = enrichedItem
                        return window
                    }
                },
            )
        }
    }

    companion object {
        private const val TAG = "KtuberMedia3Engine"
        const val SLOT_MAIN = "main"
        const val SLOT_SHORTS = "shorts"
        const val SLOT_SHORTS_NEXT = "shorts_next"

        const val STATUS_IDLE = "idle"
        const val STATUS_LOADING = "loading"
        const val STATUS_PLAYING = "playing"
        const val STATUS_PAUSED = "paused"
        const val STATUS_COMPLETED = "completed"
        const val STATUS_ERROR = "error"

        private const val QUALITY_AUTO = "Auto"
        const val QUALITY_OFFLINE = "Offline"
        const val LOCAL_TRANSPORT = "local_file"
        const val LOCAL_CLIENT_USED = "LOCAL_FILE"
        const val LOCAL_PROTOCOL = "file"
        const val LOCAL_SOURCE_PROVIDER = "LocalFileProgressive"
        private const val CACHE_DIR_NAME = "ktuber_media_cache"
        private const val SIMPLE_CACHE_MAX_BYTES = 150L * 1024L * 1024L

        private const val MIN_BUFFER_MS = 15_000
        private const val MAX_BUFFER_MS = 50_000
        private const val BUFFER_FOR_PLAYBACK_MS = 500
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 1_500

        internal const val SHORTS_MIN_BUFFER_MS = 4_000
        internal const val SHORTS_MAX_BUFFER_MS = 12_000
        internal const val SHORTS_BUFFER_FOR_PLAYBACK_MS = 350
        internal const val SHORTS_BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 800

        internal const val COLD_FAST_START_WIFI_MAX_HEIGHT = 720
        internal const val COLD_FAST_START_METERED_MAX_HEIGHT = 480
        internal const val COLD_FAST_START_MAX_FPS = 35

        private const val PROGRESS_INTERVAL_MS = 250L

        internal fun isShortsFamilySlot(slot: String): Boolean {
            val normalized = slot.lowercase().trim()
            return normalized == SLOT_SHORTS || normalized == SLOT_SHORTS_NEXT
        }

        internal fun buildLoadControlForSlot(slot: String): DefaultLoadControl {
            val isShorts = isShortsFamilySlot(slot)
            return DefaultLoadControl.Builder()
                .setBufferDurationsMs(
                    if (isShorts) SHORTS_MIN_BUFFER_MS else MIN_BUFFER_MS,
                    if (isShorts) SHORTS_MAX_BUFFER_MS else MAX_BUFFER_MS,
                    if (isShorts) SHORTS_BUFFER_FOR_PLAYBACK_MS else BUFFER_FOR_PLAYBACK_MS,
                    if (isShorts) SHORTS_BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS else BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS,
                )
                .setPrioritizeTimeOverSizeThresholds(true)
                .build()
        }

        /**
         * Validates and normalizes an optional offline media URI or filesystem path.
         *
         * Supports:
         * - `file://...` (both percent-encoded and raw paths, localhost/empty authority) for existing files
         * - `content://...` Android MediaStore / SAF URIs
         * - Plain filesystem paths (`/data/...`) pointing to existing regular files
         *
         * Rejects missing files / directories with [FileNotFoundException] and rejects non-local
         * schemes (`http://`, `https://`, etc.) with [IllegalArgumentException] so offline playback
         * never silently falls back to network fetching.
         */
        fun resolveLocalMediaUri(rawLocalUri: String?): Uri? {
            val trimmed = rawLocalUri?.trim().orEmpty()
            if (trimmed.isEmpty()) return null

            val parsed = Uri.parse(trimmed)
            val scheme = parsed.scheme?.lowercase()
            return when (scheme) {
                "file" -> {
                    val authority = parsed.authority
                    if (!authority.isNullOrEmpty() && !authority.equals("localhost", ignoreCase = true)) {
                        throw IllegalArgumentException("Unsupported file URI authority '$authority': $trimmed")
                    }
                    val decodedPath = parsed.path?.takeIf { it.isNotBlank() }
                    val rawPath = extractRawFilePath(trimmed)
                    val existingFile = listOfNotNull(
                        decodedPath?.let(::File),
                        rawPath?.let(::File),
                    ).firstOrNull { it.exists() && it.isFile }
                        ?: throw FileNotFoundException("Local media file not found: $trimmed")
                    Uri.fromFile(existingFile)
                }
                "content" -> {
                    if (parsed.authority.isNullOrBlank()) {
                        throw IllegalArgumentException("Invalid content URI (missing authority): $trimmed")
                    }
                    parsed
                }
                null -> {
                    val file = File(trimmed)
                    if (!file.exists() || !file.isFile) {
                        throw FileNotFoundException("Local media file not found: $trimmed")
                    }
                    Uri.fromFile(file)
                }
                else -> throw IllegalArgumentException("Unsupported localUri scheme '$scheme': $trimmed")
            }
        }

        private fun extractRawFilePath(fileUri: String): String? {
            if (!fileUri.regionMatches(0, "file:", 0, 5, ignoreCase = true)) return null
            val afterScheme = fileUri.substring(5)
            val stripped = when {
                afterScheme.regionMatches(0, "//localhost/", 0, 12, ignoreCase = true) ->
                    afterScheme.substring(11)
                afterScheme.startsWith("//") ->
                    afterScheme.substring(2)
                afterScheme.startsWith("/") ->
                    afterScheme
                else -> null
            }
            return stripped?.takeIf { it.isNotBlank() }
        }

        /**
         * Forces MediaCodec to redraw the current frame onto a newly attached Surface when
         * [player] is paused ([Player.STATE_READY] && `!playWhenReady`), eliminating black screens
         * after returning from background or PiP on Android ImageReader surfaces.
         *
         * CRITICAL Media3 detail: `ExoPlayerImplInternal.seekToInternal` short-circuits and returns
         * WITHOUT calling `seekToPeriodPosition()` (so MediaCodec NEVER flushes or repaints!) when
         * `Util.usToMs(adjustedPositionUs) == Util.usToMs(playbackInfo.positionUs)` in `STATE_READY`.
         * Therefore we nudge by 1 ms (`pos - 1` when `pos > 0`, or `1` when `pos == 0 && duration > 1`)
         * under [SeekParameters.EXACT] (guaranteeing both a real MediaCodec repaint AND zero
         * keyframe drift), then restore the prior [SeekParameters].
         */
        fun refreshPausedFrameOnMain(player: ExoPlayer): Boolean {
            if (player.playbackState != Player.STATE_READY || player.playWhenReady) {
                return false
            }
            if (player.isCurrentMediaItemLive || !player.isCurrentMediaItemSeekable) {
                return false
            }
            // Skip pointless audio-only flush when tracks are loaded and contain no video track.
            val tracks = runCatching { player.currentTracks }.getOrNull()
            if (tracks != null && !tracks.isEmpty && !tracks.containsType(C.TRACK_TYPE_VIDEO)) {
                return false
            }
            val pos = player.currentPosition.coerceAtLeast(0L)
            val durationMs = runCatching { player.duration }.getOrDefault(C.TIME_UNSET)
            val targetPos = when {
                pos > 0L -> pos - 1L
                durationMs == C.TIME_UNSET || durationMs > 1L -> 1L
                else -> return false
            }
            val prevSeekParams = player.seekParameters
            return runCatching {
                player.setSeekParameters(SeekParameters.EXACT)
                player.seekTo(targetPos)
                player.setSeekParameters(prevSeekParams)
                true
            }.getOrDefault(false)
        }

        @Suppress("DEPRECATION")
        internal fun probeDisplayHdrSupport(context: Context): Boolean {
            return runCatching {
                val displayManager = context.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
                val display = displayManager?.getDisplay(Display.DEFAULT_DISPLAY) ?: return@runCatching false
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && display.isHdr) {
                    return@runCatching true
                }
                val supportedTypes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    display.mode?.supportedHdrTypes
                } else {
                    display.hdrCapabilities?.supportedHdrTypes
                }
                supportedTypes != null && supportedTypes.isNotEmpty()
            }.getOrDefault(false)
        }

        internal fun resolveColdFastStartCapHeight(
            manifest: EngineStreamManifest,
            isUnmeteredWifi: Boolean,
            profile: HardwareCodecProfile,
        ): Int {
            if (manifest.isLive || manifest.videoStreams.isEmpty()) return 0
            val target = if (isUnmeteredWifi) COLD_FAST_START_WIFI_MAX_HEIGHT else COLD_FAST_START_METERED_MAX_HEIGHT
            return if (eligibleStartupVideos(manifest, profile).any {
                    HardwareCodecSelector.effectiveResolutionTier(it) in 1..target
                }) target else 0
        }

        private fun eligibleStartupVideos(
            manifest: EngineStreamManifest,
            profile: HardwareCodecProfile,
        ): List<EngineStreamFormat> {
            val candidates = if (InMemoryDashBuilder.hasDashCandidates(manifest)) {
                manifest.videoStreams.filter(ShortsPreloadController::hasValidDashRanges)
            } else {
                manifest.videoStreams
            }
            return InMemoryDashBuilder.filterEligibleVideoStreams(candidates, profile)
        }

        /** Builds explicit quality, cached startup, cold Auto, or unconstrained Auto parameters. */
        internal fun buildVideoParametersBuilder(
            currentParams: androidx.media3.common.TrackSelectionParameters,
            manifest: EngineStreamManifest?,
            maxHeight: Int,
            precachedShortsVideo: EngineStreamFormat?,
            codecSelector: HardwareCodecSelector,
            forceHighestBitrate: Boolean = maxHeight > 0,
            profile: HardwareCodecProfile = codecSelector.getProfile(),
            coldFastStartMaxHeight: Int = 0,
        ): androidx.media3.common.TrackSelectionParameters.Builder {
            val builder = currentParams.buildUpon()
                .clearViewportSizeConstraints()
                .clearVideoSizeConstraints()
                .setMinVideoSize(0, 0)
                .setMinVideoFrameRate(0)
                .setMaxVideoFrameRate(Int.MAX_VALUE)
            val eligibleVideos = manifest?.videoStreams
                ?.let { InMemoryDashBuilder.filterEligibleVideoStreams(it, profile) }
                .orEmpty()
            val isPortraitVideo = eligibleVideos.isNotEmpty() && eligibleVideos.any(HardwareCodecSelector::isPortrait)

            if (maxHeight > 0 && precachedShortsVideo == null) {
                val mimes = codecSelector.preferredVideoMimeTypesForStreams(eligibleVideos, maxHeight, profile)
                builder.setPreferredVideoMimeTypes(*mimes)
                if (isPortraitVideo) {
                    builder.setMaxVideoSize(maxHeight, Int.MAX_VALUE)
                } else {
                    builder.setMaxVideoSize(Int.MAX_VALUE, maxHeight)
                }
                builder.setForceHighestSupportedBitrate(forceHighestBitrate)
            } else if (precachedShortsVideo != null) {
                val precachedFamily = HardwareCodecSelector.classifyCodec(
                    precachedShortsVideo.codecs,
                    precachedShortsVideo.mimeType,
                )
                val precachedMime = HardwareCodecSelector.familyToMimeType(precachedFamily)
                val baseMimes = codecSelector.preferredVideoMimeTypes(0, profile).toList()
                val orderedMimes = if (precachedMime != null) {
                    (listOf(precachedMime) + baseMimes).distinct().toTypedArray()
                } else {
                    baseMimes.toTypedArray()
                }
                builder.setPreferredVideoMimeTypes(*orderedMimes)
                val pw = precachedShortsVideo.width?.takeIf { it > 0 }
                val ph = precachedShortsVideo.height?.takeIf { it > 0 }
                if (pw != null && ph != null) {
                    builder.setMinVideoSize(pw, ph)
                    builder.setMaxVideoSize(pw, ph)
                }
                val pf = precachedShortsVideo.fps?.takeIf { it > 0 }
                if (pf != null && pf <= 45) {
                    // Prevent a non-cached 60fps variant at the same resolution from stealing
                    // the 30fps SimpleCache Segment-0 hit before first-frame unpin.
                    builder.setMaxVideoFrameRate(pf + 1)
                } else if (pf != null && pf > 45) {
                    // Prevent a non-cached 30fps variant at the same resolution from stealing
                    // a cached 60fps stream before first-frame unpin (cleared back to 0 on unpin).
                    builder.setMinVideoFrameRate((pf - 2).coerceAtLeast(1))
                }
                builder.setForceHighestSupportedBitrate(false)
            } else {
                val coldEligible = if (maxHeight == 0 && coldFastStartMaxHeight > 0 &&
                    manifest != null && !manifest.isLive
                ) {
                    eligibleStartupVideos(manifest, profile).filter {
                        HardwareCodecSelector.effectiveResolutionTier(it) in 1..coldFastStartMaxHeight
                    }
                } else {
                    emptyList()
                }
                if (coldEligible.isNotEmpty()) {
                    builder.setPreferredVideoMimeTypes(
                        *codecSelector.preferredVideoMimeTypesForStreams(coldEligible, coldFastStartMaxHeight, profile),
                    )
                    if (coldEligible.any(HardwareCodecSelector::isPortrait)) {
                        builder.setMaxVideoSize(coldFastStartMaxHeight, Int.MAX_VALUE)
                    } else {
                        builder.setMaxVideoSize(Int.MAX_VALUE, coldFastStartMaxHeight)
                    }
                    if (coldEligible.any { it.fps == null || it.fps <= COLD_FAST_START_MAX_FPS }) {
                        builder.setMaxVideoFrameRate(COLD_FAST_START_MAX_FPS)
                    }
                } else {
                    builder.setPreferredVideoMimeTypes(*codecSelector.preferredVideoMimeTypes(0, profile))
                }
                builder.setForceHighestSupportedBitrate(false)
            }
            return builder
        }
    }
}
