package com.ktuber.mediaengine.player

import android.app.ActivityManager
import android.content.Context
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Display
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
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
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.dash.manifest.DashManifest
import androidx.media3.exoplayer.source.ForwardingTimeline
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.source.WrappingMediaSource
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.Allocator
import androidx.media3.exoplayer.upstream.DefaultAllocator
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.dash.QualitySizeBounds
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineCaptionTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeException
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.extractor.PlaybackIntent
import com.ktuber.mediaengine.extractor.isCurrentFor
import com.ktuber.mediaengine.extractor.preloadManifest
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.sabr.HlsAndProgressiveStreamSourceProvider
import com.ktuber.mediaengine.sabr.InMemoryDashStreamSourceProvider
import com.ktuber.mediaengine.sabr.KtuberLoadErrorHandlingPolicy
import com.ktuber.mediaengine.sabr.MediaUpstreams
import com.ktuber.mediaengine.sabr.PresentationType
import com.ktuber.mediaengine.sabr.ResolvedStreamSource
import com.ktuber.mediaengine.sabr.SabrCircuitBreaker
import com.ktuber.mediaengine.sabr.SabrMediaSourceFactory
import com.ktuber.mediaengine.sabr.SabrStreamSourceProvider
import com.ktuber.mediaengine.sabr.cache.SabrSegmentCache
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
import com.ktuber.mediaengine.sabr.media3.SabrMediaSource
import com.ktuber.mediaengine.sabr.session.SabrSessionCallbacks
import com.ktuber.mediaengine.sabr.session.SabrSessionCoordinator
import com.ktuber.mediaengine.sabr.StreamSourceResolver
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
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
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
    val gesture: WatchGesture? = null,
    val privatePlayback: Boolean = false,
    val networkRetries: Int = 0,
    val fixedQuality: Boolean = false,
    val preferredAudioLanguage: String? = null,
    val preferredAudioTrackId: String? = null,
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
    val forceRefresh: Boolean = false,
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
    fun onQueueCommandsEnabledChanged(enabled: Boolean) {}
}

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
    isFastMeteredOverride: (() -> Boolean)? = null,
    private val startupTimeouts: StartupTimeouts = StartupTimeouts(),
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
    private val redirectCache = RedirectUrlCache().apply { currentNetworkEpoch = extractor::currentNetworkEpoch }
    internal val liveManifestPrefetchCache: LiveManifestPrefetchCache = LiveManifestPrefetchCache(
        httpEngine = httpEngine,
        networkEpochProvider = extractor::currentNetworkEpoch,
    )
    val dashBuilder: InMemoryDashBuilder = InMemoryDashBuilder(codecSelector)
    val sabrCircuitBreaker: SabrCircuitBreaker = SabrCircuitBreaker()
    val sabrProvider: SabrStreamSourceProvider = SabrStreamSourceProvider(
        enabled = false,
        enabledProvider = { runCatching { extractor.getClientConfigStore() }.getOrNull()?.sabrEnabled == true },
        sabrMediaSourceFactory = createSabrMediaSourceFactory(),
    )

    private val unmeteredWifi = isUnmeteredWifiOverride ?: { WatchPreloadController.isUnmeteredWifi(appContext) }
    private val seekPrefetcher = WatchSeekPrefetcher(
        engineScope, simpleCache,
        allowed = { manifest ->
            extractor.checkPreloadAllowed()
            unmeteredWifi() && manifest.isCurrentFor(extractor) && !isMainSlotLoading()
        },
        upstream = { manifest ->
            stableRangeUpstream(
                httpEngine.getMedia3DataSourceFactory(manifest.userAgent),
                manifest.visitorDataUsed, manifest.supportsWebPoToken,
            )
        },
    )
    private val fastMetered = isFastMeteredOverride ?: { WatchPreloadController.isFastNonDataSaverMetered(appContext) }
    fun canPreloadShortsBytes() = unmeteredWifi() || fastMetered()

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
        isFastMeteredProvider = fastMetered,
        redirectCache = redirectCache,
        liveManifestPrefetchCache = liveManifestPrefetchCache,
        sabrCircuitBreaker = sabrCircuitBreaker,
    )

    private val listeners = CopyOnWriteArraySet<EngineEventListener>()
    private val slots = ConcurrentHashMap<String, SlotHolder>()

    @Volatile
    private var queueCommandsEnabled: Boolean = false

    fun setQueueCommandsEnabled(enabled: Boolean) {
        if (queueCommandsEnabled == enabled) return
        queueCommandsEnabled = enabled
        postOrRunOnMain {
            listeners.forEach { listener ->
                runCatching { listener.onQueueCommandsEnabledChanged(enabled) }
            }
        }
    }

    fun isQueueCommandsEnabled(): Boolean = queueCommandsEnabled

    private var nextGeneration = 0L

    private enum class RecoveryReason { HTTP_403_410, BEHIND_LIVE_WINDOW, PRESENTATION_FAILOVER, STARTUP_STALL }

    private data class SeekProbe(val startedMs: Long, val height: Int)

    private inner class SlotHolder(
        @Volatile var slot: String,
    ) {
        var player: ExoPlayer? = null
        var playerListener: Player.Listener? = null
        var analyticsListener: AnalyticsListener? = null
        val startupTrackSelectionFactory = StartupAdaptiveTrackSelection.Factory()
        val isStandby get() = slot == SLOT_SHORTS_NEXT || isWatchStandby(slot)
        var effects = SessionAudioEffects()
        var skipSilenceEnabled: Boolean = false
        @Volatile var isAudioOnly = false
        var surfaceEpoch = 0L
        var windowRevision = 0L
        val failedVideoMimes = mutableSetOf<String>()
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
        var isFixedQualitySelection: Boolean = false
        @Volatile var terminalErrorMessage: String? = null
        var awaitingRecoveryPlayback = false
        var recoveryPlaying = false
        var pendingSeekMs: Long? = null
        var seekProbe: SeekProbe? = null
        var lastExplicitSeekTargetMs: Long? = null
        var lastPlayingProgressSampleMs: Long? = null
        var terminalPositionMs: Long? = null
        var failureDetails = emptyMap<String, Any?>()
        var confirmedMs: Long? = null
        var recoveryBaselineMs: Long? = null
        var networkRetries = 0
        var initialFailureHttpStatus: Int? = null
        var tracksDiscovered = false
        var mutedForStandby: Boolean = false
        var recoveryJob: Job? = null
        var initialPreparation: Job? = null
        val watchdog = StartupWatchdog(mainHandler)
        var isInstallingSource = false
        var startupConfirmed = false
        var stallRecoveryAttempted = false
        var sourceAttemptId = 0
        var dispatchRecoveryRevision = 0L
        var sourceNetworkEpoch = 0L
        var activePresentationType: PresentationType? = null
        var activeCandidateId: String? = null
        var remainingCandidateIds = emptySet<String>()
        val attemptedCandidateIds = mutableSetOf<String>()
        val attemptedClientsForFailure = mutableSetOf<String>()
        var activeRecoveryReason: RecoveryReason? = null
        var behindLiveRecoveryAttempts = 0
        var presentationFailoverAttempts = 0
        var refreshAttempted = false
        var refreshAttempts = 0
        var refreshExhausted = false
        var recoveryResumePositionMs: Long? = null
        var lastLoadResource: String? = null
        var terminalErrorCode: String? = null
        var selectedQualityLabel: String = QUALITY_AUTO
        var selectedAudioTrackId: String? = null
        var requestedAudioTrackId: String? = null
        var requestedAudioLanguage: String? = null
        var appliedAudioOverrideKey: String? = null
        var standbyCodec: String? = null
        var standbyDecoderInitDurationMs: Long? = null
        var standbyVideoFormat: Format? = null
        var standbyRetryCount = 0
        var standbySourceProvider: String? = null
        var standbyUpstream: WatchStandbyUpstream? = null
        var returnDeadlineMs = 0L
        var rewoundFromMs: Long? = null
        var frameNotBeforeMs = 0L
        var rewindBarrier: Any? = null
        var standbyManifestCacheHit: Boolean = false
        var standbyPoTokenPresent: Boolean = false
        @Volatile var standbyFirstByteReceived: Boolean = false
        var preferredQualityHeight: Int = 0
        var preferVietnameseAudio: Boolean = true
        var lastVideoWidth: Int = 0
        var lastVideoHeight: Int = 0
        @Volatile var lastEmittedStatus: String = STATUS_IDLE
        var lastEmittedPlayWhenReady: Boolean? = null
        @Volatile var playGeneration = 0L
            private set

        fun beginGeneration(keepSource: Boolean = false): Long {
            playGeneration = ++nextGeneration
            seekProbe = null
            if (slot == SLOT_MAIN) cancelSeekPreview()
            watchdog.cancel()
            initialPreparation?.cancel()
            initialPreparation = null
            recoveryJob?.cancel()
            recoveryJob = null
            terminalErrorMessage = null
            terminalErrorCode = null
            awaitingRecoveryPlayback = false
            recoveryPlaying = false
            startupConfirmed = false
            stallRecoveryAttempted = false
            sourceAttemptId = if (keepSource) 1 else 0
            if (!keepSource) {
                activePresentationType = null
                activeCandidateId = null
                remainingCandidateIds = emptySet()
            }
            failedVideoMimes.clear()
            attemptedCandidateIds.clear()
            activeCandidateId?.let(attemptedCandidateIds::add)
            attemptedClientsForFailure.clear()
            activeRecoveryReason = null
            behindLiveRecoveryAttempts = 0
            presentationFailoverAttempts = 0
            refreshAttempted = false
            refreshAttempts = 0
            refreshExhausted = false
            recoveryResumePositionMs = null
            lastLoadResource = null
            pendingSeekMs = null
            lastExplicitSeekTargetMs = null
            lastPlayingProgressSampleMs = null
            terminalPositionMs = null
            failureDetails = emptyMap()
            networkRetries = 0
            confirmedMs = null
            recoveryBaselineMs = null
            initialFailureHttpStatus = null
            return playGeneration
        }

        var progressTickerRunning: Boolean = false

        val progressRunnable: Runnable = object : Runnable {
            override fun run() {
                val p = player
                if (!progressTickerRunning || p == null || isPreparingNewSource || isStandby) {
                    progressTickerRunning = false
                    return
                }
                emitProgress(this@SlotHolder, p, periodic = true)
                if (p.isPlaying || p.playbackState == Player.STATE_BUFFERING) {
                    mainHandler.postDelayed(this, PROGRESS_INTERVAL_MS)
                } else {
                    progressTickerRunning = false
                }
            }
        }
    }

    init {
        codecSelector.warmUpAsync()
        runCatching { httpEngine.prewarmHost("www.youtube.com") }
        runCatching { httpEngine.prewarmHost("manifest.googlevideo.com") }
    }

    fun addListener(listener: EngineEventListener) {
        listeners.add(listener)
    }

    fun removeListener(listener: EngineEventListener) {
        listeners.remove(listener)
    }

    private inner class RetainedMain(val holder: SlotHolder, val authorized: () -> Boolean) {
        var generation = holder.playGeneration
        val contextRevision = extractor.currentContextRevision()
        var consumedRecoveryRevision: Long? = null
        var inFlight = false
        var stallUsed = false
        var grace: Runnable? = null
    }
    private var retained: RetainedMain? = null
    private var flutterAttachments = 0
    private var backgroundAuthorized = false
    @Volatile private var watchForeground = false

    private fun revokeRetention() {
        if (retained != null) extractor.onValidatedNetwork = null
        retained?.grace?.let(mainHandler::removeCallbacks)
        retained = null
    }

    fun markWatchPrivate(videoId: String, playGeneration: Long?): Boolean {
        var marked = false
        runOnMainBlocking {
            val holder = slots[SLOT_MAIN] ?: return@runOnMainBlocking
            val request = holder.lastPlayRequest ?: return@runOnMainBlocking
            if (holder.currentVideoId != videoId || request.videoId != videoId ||
                playGeneration != null && holder.playGeneration != playGeneration) return@runOnMainBlocking
            holder.lastPlayRequest = request.copy(privatePlayback = true)
            marked = true
        }
        return marked
    }

    fun onFlutterAttached() {
        flutterAttachments++
        retained?.let { lease ->
            val holder = lease.holder
            if (lease.authorized() && holder.playGeneration == lease.generation &&
                holder.terminalErrorMessage != null && holder.failureDetails["intendedPlayback"] == true) {
                holder.failureDetails = holder.failureDetails + ("retainedIntent" to true)
            }
        }
        revokeRetention()
    }

    fun onFlutterDetached(authorized: () -> Boolean) {
        if (flutterAttachments == 0) return
        flutterAttachments--
        if (flutterAttachments != 0) return
        watchForeground = false
        val holder = slots[SLOT_MAIN] ?: return
        if (backgroundAuthorized && authorized() && holder.startupConfirmed &&
            !holder.isOfflinePlayback && holder.terminalErrorMessage == null &&
            !holder.isPreparingNewSource && playbackIntent(holder) &&
            holder.player?.playbackState in listOf(Player.STATE_READY, Player.STATE_BUFFERING)) {
            val lease = RetainedMain(holder, authorized)
            retained = lease
            extractor.onValidatedNetwork = { revision ->
                mainHandler.post { if (retained === lease) onValidatedNetwork(revision) }
            }
        }
    }

    private fun onValidatedNetwork(revision: Long) {
        val lease = retained ?: return
        val holder = lease.holder
        val request = holder.lastPlayRequest ?: return
        val player = holder.player ?: return
        fun current() = retained === lease && flutterAttachments == 0 && backgroundAuthorized &&
            lease.authorized() && slots[SLOT_MAIN] === holder && holder.playGeneration == lease.generation &&
            holder.lastPlayRequest === request && holder.currentVideoId == request.videoId &&
            extractor.currentContextRevision() == lease.contextRevision &&
            extractor.currentNetworkRecoveryRevision() == revision &&
            extractor.validatedRecoveryRevision == revision &&
            !holder.isPreparingNewSource && !holder.awaitingRecoveryPlayback && !holder.isInstallingSource &&
            !holder.isOfflinePlayback && holder.networkRetries < 2 &&
            !lease.inFlight && lease.consumedRecoveryRevision != revision
        if (!current()) return
        lease.grace?.let(mainHandler::removeCallbacks)
        fun retry(stall: Boolean) {
            if (!current()) return
            lease.consumedRecoveryRevision = revision
            lease.inFlight = true
            if (stall) lease.stallUsed = true
            val live = isLiveSource(holder, player) || request.role == PlaybackRole.LIVE && holder.currentManifest == null
            val next = request.copy(
                gesture = null, forceRefresh = true, autoPlay = true, isAudioOnly = holder.isAudioOnly,
                startPositionMs = if (live) 0 else holder.lastExplicitSeekTargetMs ?: holder.confirmedMs
                    ?: holder.terminalPositionMs ?: request.startPositionMs,
                preferredQualityHeight = holder.preferredQualityHeight,
                fixedQuality = holder.isFixedQualitySelection,
                preferredAudioLanguage = holder.requestedAudioLanguage ?: request.preferredAudioLanguage,
                preferredAudioTrackId = holder.requestedAudioTrackId ?: request.preferredAudioTrackId,
                loop = player.repeatMode == Player.REPEAT_MODE_ONE,
                networkRetries = holder.networkRetries + 1,
            )
            engineScope.launch(Dispatchers.Main.immediate) {
                try {
                    playVideo(next)
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (_: Exception) {
                } finally {
                    if (holder.lastPlayRequest === next) lease.generation = holder.playGeneration
                    lease.inFlight = false
                }
            }
        }
        if (holder.terminalErrorMessage != null) {
            if (holder.failureDetails["recoverableNetwork"] == true &&
                holder.failureDetails["intendedPlayback"] == true) retry(false)
            return
        }
        val surface = holder.surfaceEpoch
        val attempt = holder.sourceAttemptId
        val position = player.currentPosition
        val buffered = player.bufferedPosition
        fun stalled() = current() && !lease.stallUsed && holder.startupConfirmed &&
            holder.terminalErrorMessage == null && player.playWhenReady &&
            player.playbackState == Player.STATE_BUFFERING && holder.lastExplicitSeekTargetMs == null &&
            holder.pendingSeekMs == null && holder.surfaceEpoch == surface && holder.sourceAttemptId == attempt &&
            !isLiveSource(holder, player) && player.currentPosition == position && player.bufferedPosition == buffered
        if (stalled()) {
            lease.grace = Runnable { if (stalled()) retry(true) }.also { mainHandler.postDelayed(it, 8_000) }
        }
    }

    fun playFailureDetails(slot: String, videoId: String, failure: Throwable): Map<String, Any?> {
        val holder = slots[slot]
        val details = if (holder?.currentVideoId == videoId && holder.terminalErrorMessage != null) {
            holder.failureDetails
        } else playbackFailureDetails(failure)
        return if (holder?.isOfflinePlayback == true) details
            else details + ("networkEpoch" to extractor.currentNetworkEpoch())
    }

    private var wakeMode = C.WAKE_MODE_NETWORK
    private val releaseIdleStandby = Runnable { releaseStandbyShorts() }
    internal var poTokenPostFrameDelayMs: Long = PO_TOKEN_POST_FRAME_DELAY_MS
    private val deferredPoTokenRefresh = Runnable {
        runCatching { poTokenProvider.refreshIfNeededAsync() }
    }

    private fun scheduleDeferredPoTokenRefresh() {
        mainHandler.removeCallbacks(deferredPoTokenRefresh)
        val delayMs = poTokenPostFrameDelayMs
        if (delayMs <= 0L) {
            deferredPoTokenRefresh.run()
        } else {
            mainHandler.postDelayed(deferredPoTokenRefresh, delayMs)
        }
    }

    private fun cancelDeferredPoTokenRefresh() {
        mainHandler.removeCallbacks(deferredPoTokenRefresh)
    }

    fun setBackgroundPlaybackEnabled(enabled: Boolean, detachedRecovery: Boolean = enabled) {
        postOrRunOnMain {
            backgroundAuthorized = enabled && detachedRecovery
            if (!backgroundAuthorized) revokeRetention()
            wakeMode = if (enabled) C.WAKE_MODE_NETWORK else C.WAKE_MODE_NONE
            slots[SLOT_MAIN]?.player?.setWakeMode(wakeMode)
        }
    }

    fun setWatchForeground(visible: Boolean) {
        watchForeground = visible
        postOrRunOnMain {
            val holder = slots[SLOT_MAIN] ?: return@postOrRunOnMain
            if (!visible) {
                holder.player?.let { player ->
                    if (canConfirmBackgroundWithoutSurface(holder, player)) {
                        confirmRecoveryIfPlaying(holder, player)
                    }
                }
            }
            updateStartupWatchdog(holder)
        }
    }

    fun isBackgroundPlaybackEnabled(): Boolean = wakeMode != C.WAKE_MODE_NONE

    fun foregroundRetentionPhase(slot: String = SLOT_MAIN): ForegroundRetentionPhase {
        if (!isBackgroundPlaybackEnabled()) return ForegroundRetentionPhase.NONE
        val holder = slots[normalizeSlot(slot)] ?: return ForegroundRetentionPhase.NONE
        if (holder.isStandby || holder.terminalErrorMessage != null || holder.currentVideoId == null) {
            return ForegroundRetentionPhase.NONE
        }
        if ((holder.isPreparingNewSource || holder.awaitingRecoveryPlayback) && playbackIntent(holder)) {
            return ForegroundRetentionPhase.RECOVERY_OR_PREPARING
        }
        val player = holder.player ?: return ForegroundRetentionPhase.NONE
        if (player.playbackState == Player.STATE_IDLE &&
            player.playWhenReady &&
            !holder.pausedWhilePreparing
        ) {
            val error = player.playerError
            if (error != null && canRecoverFromError(holder, player, error)) {
                return ForegroundRetentionPhase.RECOVERY_OR_PREPARING
            }
        }
        if (player.playbackState == Player.STATE_ENDED &&
            player.playWhenReady &&
            !holder.pausedWhilePreparing
        ) {
            return ForegroundRetentionPhase.AUTO_ADVANCE
        }
        return ForegroundRetentionPhase.NONE
    }

    private fun canRecoverFromError(
        holder: SlotHolder,
        player: ExoPlayer,
        error: PlaybackException,
    ): Boolean {
        if (holder.isOfflinePlayback || holder.currentManifest == null || holder.lastPlayRequest == null) {
            return false
        }
        if (error.causeChain().any { it is InnerTubeException || it is CancellationException }) {
            return false
        }
        val behind = error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW
        if (behind && isLiveSource(holder, player)) {
            return holder.behindLiveRecoveryAttempts == 0 ||
                (holder.behindLiveRecoveryAttempts == 1 && !holder.refreshAttempted)
        }
        val rejected = KtuberLoadErrorHandlingPolicy.isExpiredUrl(error)
        if (rejected && isSourceRejection(error)) {
            return canRetryClientRefresh(holder) || canFailOverToHlsOnRejection(holder)
        }
        return !rejected && isPresentationFailure(holder, error) && canFailOver(holder)
    }

    enum class ForegroundRetentionPhase(val graceMs: Long) {
        NONE(0L),
        AUTO_ADVANCE(AUTO_ADVANCE_FOREGROUND_GRACE_MS),
        RECOVERY_OR_PREPARING(RECOVERY_FOREGROUND_GRACE_MS),
    }

    fun getCacheSizeBytes(): Long = simpleCache.cacheSpace

    fun getCachedManifestFormats(videoId: String): EngineStreamManifest? {
        val id = videoId.trim()
        val active = slots.values.firstNotNullOfOrNull { holder ->
            holder.currentManifest?.takeIf {
                it.videoId == id && it.isCurrentFor(extractor) && it.isReusable(System.currentTimeMillis())
            }
        }
        return active ?: extractor.getCachedManifest(id)
    }

    fun clearCache(): Boolean {
        cancelSeekPreview()
        shortsPreloadController.cancelActivePreloads()
        watchPreloadController.cancelActivePreloads()
        liveManifestPrefetchCache.clear()
        extractor.clearCache()
        simpleCache.keys.toList().forEach(simpleCache::removeResource)
        return true
    }

    fun setAudioOnlyMode(slot: String, enabled: Boolean): Boolean {
        val key = normalizeSlot(slot)
        runOnMainBlocking {
            val player = getOrCreatePlayerOnMain(key)
            val holder = slots.getValue(key)
            holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, enabled).build()
            holder.isAudioOnly = enabled
            if (enabled) confirmRecoveryIfPlaying(holder, player)
            updateStartupWatchdog(holder)
            if (key == SLOT_MAIN && enabled) {
                cancelSeekPreview()
                holder.standbyUpstream = null
                watchPreloadController.cancelActivePreloads()
            }
            emitTracksChanged(holder, player.currentTracks)
        }
        return true
    }

    fun getCodecProfile(): HardwareCodecProfile = codecSelector.getProfile()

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

    fun getSlotSnapshot(slot: String): Map<String, Any?>? {
        val normalized = normalizeSlot(slot)
        var snapshot: Map<String, Any?>? = null
        runOnMainBlocking {
            val holder = slots[normalized] ?: return@runOnMainBlocking
            val videoId = holder.currentVideoId?.takeIf { it.isNotBlank() } ?: return@runOnMainBlocking
            val player = holder.player?.takeIf { holder.preparedVideoId == videoId && matchesPreparedVideo(holder, it) }
            val status = when {
                holder.terminalErrorMessage != null -> STATUS_ERROR
                holder.isPreparingNewSource -> STATUS_LOADING
                player != null -> derivePlayerStatus(player)
                else -> holder.lastEmittedStatus
            }
            if (status == STATUS_IDLE) return@runOnMainBlocking

            val manifest = holder.currentManifest
            val positionMs = holder.terminalPositionMs ?: holder.pendingSeekMs
                ?: player?.currentPosition?.coerceAtLeast(0L) ?: 0L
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
                "textureId" to holder.textureId,
                "playbackRate" to (player?.playbackParameters?.speed?.toDouble() ?: 1.0),
                "isLooping" to (player?.repeatMode == Player.REPEAT_MODE_ONE),
                "isOffline" to holder.isOfflinePlayback,
                "localUri" to holder.lastPlayRequest?.localUri,
                "privatePlayback" to (holder.lastPlayRequest?.privatePlayback == true),
                "networkRetries" to holder.networkRetries,
                "broadcastLifecycle" to manifest?.broadcastLifecycle?.name,
                "presentationType" to holder.activePresentationType?.name,
                "errorCode" to holder.terminalErrorCode,
                "errorMessage" to holder.terminalErrorMessage,
                "diagnostic" to if (status == STATUS_ERROR) terminalDiagnostic(holder) else null,
                "title" to (holder.currentTitle ?: manifest?.title),
                "author" to holder.currentAuthor,
                "thumbnailUrl" to holder.currentThumbnailUrl,
                "status" to status,
                "playWhenReady" to playbackIntent(holder),
                "positionMs" to positionMs,
                "width" to width,
                "height" to height,
                "selectedQuality" to holder.selectedQualityLabel,
                "isFixedQuality" to holder.isFixedQualitySelection,
                "selectedAudioTrackId" to holder.selectedAudioTrackId,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
                "isAudioOnly" to holder.isAudioOnly,
                "captionTracks" to (manifest?.captionTracks?.let(::serializeCaptionTracks).orEmpty()),
                "storyboardSpec" to manifest?.storyboardSpec,
            ) + capabilities(holder)
        }
        return snapshot
    }

    fun getOrCreatePlayer(slot: String): ExoPlayer {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "getOrCreatePlayer($slot) must be called on the main thread"
        }
        return getOrCreatePlayerOnMain(normalizeSlot(slot))
    }

    fun getPlayerOrNull(slot: String): ExoPlayer? {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "getPlayerOrNull($slot) must be called on the main thread"
        }
        return slots[normalizeSlot(slot)]?.player
    }

    fun refreshPausedFrame(slot: String): Boolean {
        check(Looper.myLooper() == Looper.getMainLooper()) {
            "refreshPausedFrame($slot) must be called on the main thread"
        }
        val holder = slots[normalizeSlot(slot)] ?: return false
        val player = holder.player ?: return false
        if (holder.isPreparingNewSource || holder.awaitingRecoveryPlayback || isLiveSource(holder, player) ||
            currentWindow(holder)?.isSeekable == false) return false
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
            val changed = holder.attachedSurface !== surface
            if (changed) changeSurfaceOwner(holder, surface)
            val player = holder.player
            if (player != null && holder.surfaceAttachedToPlayer !== surface) {
                player.setVideoSurface(surface)
                holder.surfaceAttachedToPlayer = surface
            }
            if (changed) publishSurfaceReadiness(holder)
            updateStartupWatchdog(holder)
        }
    }

    private fun changeSurfaceOwner(holder: SlotHolder, surface: Surface?) {
        holder.surfaceEpoch++
        holder.seekProbe = null
        holder.isFirstFrameRendered = false
        holder.attachedSurface = surface
        val player = holder.player ?: return
        holder.analyticsListener?.let { old ->
            player.removeAnalyticsListener(old)
            holder.analyticsListener = createAnalyticsListener(holder, player).also(player::addAnalyticsListener)
            if (!holder.isPreparingNewSource && holder.preparedVideoId != null) fenceQueuedFrames(holder, player)
        }
    }

    private fun publishSurfaceReadiness(holder: SlotHolder) {
        if (!holder.isStandby && holder.currentVideoId != null) {
            emitEvent(holder, mapOf("type" to "surfaceReadiness", "textureId" to holder.textureId))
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
                if (holder.attachedSurface != null) changeSurfaceOwner(holder, null)
                if (surface == null || holder.surfaceAttachedToPlayer === surface) {
                    holder.surfaceAttachedToPlayer = null
                }
                if (surface != null) {
                    holder.player?.clearVideoSurface(surface)
                } else {
                    holder.player?.clearVideoSurface()
                }
                publishSurfaceReadiness(holder)
                updateStartupWatchdog(holder)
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
        !holder.isStandby && (holder.isPreparingNewSource ||
            (holder.preparedVideoId != null && !holder.startupConfirmed && !holder.isFirstFrameRendered &&
                !holder.isAudioOnly && holder.terminalErrorMessage == null &&
                holder.lastEmittedStatus != STATUS_COMPLETED))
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
        val standby = watchStandbySlot(cleaned)?.let(slots::get)
        if (role == PlaybackRole.WATCH && standby != null &&
            (standby.isPreparingNewSource || standby.preparedVideoId == cleaned) &&
            standby.preferredQualityHeight == preferredQualityHeight &&
            standby.preferVietnameseAudio == preferVietnameseAudio && standby.terminalErrorMessage == null
        ) return true
        runCatching { httpEngine.prewarmHost("www.youtube.com") }
        val cachedLive = if (role == PlaybackRole.LIVE) {
            extractor.getCachedManifest(cleaned, PlaybackRole.LIVE)
        } else {
            extractor.getCachedManifest(cleaned)?.takeIf { it.isActiveLive || it.isUncertainLiveManifest }
        }
        if (role == PlaybackRole.LIVE || cachedLive != null) {
            runCatching { httpEngine.prewarmHost("manifest.googlevideo.com") }
            if (cachedLive != null) {
                liveManifestPrefetchCache.prefetchForManifest(cachedLive)
            } else {
                engineScope.launch {
                    runCatching {
                        val liveManifest = extractor.preloadManifest(cleaned, PlaybackRole.LIVE)
                        liveManifestPrefetchCache.prefetchForManifest(liveManifest)
                    }
                }
            }
            return true
        }
        if (!prefetchWatch(
                videoIds = listOf(cleaned),
                preferVietnameseAudio = preferVietnameseAudio,
                roles = mapOf(cleaned to role),
                preferredQualityHeight = preferredQualityHeight,
                allowMeteredHeadPrecache = true,
            )
        ) {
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
        primaryStartPositionMs: Long = 0L,
        primaryPrepared: Boolean = false,
        onSecondaryHeadReady: ((EngineStreamManifest) -> Unit)? = null,
        onPrimaryReady: ((EngineStreamManifest) -> Unit)? = null,
    ): Boolean {
        if (isMainSlotLoading()) return false
        return watchPreloadController.prefetchWatch(
            videoIds = videoIds,
            precacheFirst = precacheFirst && slots[SLOT_MAIN]?.isAudioOnly != true,
            preferVietnameseAudio = preferVietnameseAudio,
            roles = roles,
            preferredQualityHeight = preferredQualityHeight,
            allowMeteredHeadPrecache = allowMeteredHeadPrecache,
            primaryStartPositionMs = primaryStartPositionMs,
            primaryPrepared = primaryPrepared,
            onSecondaryHeadReady = onSecondaryHeadReady,
            onPrimaryReady = onPrimaryReady,
        )
    }

    fun preloadShorts(videoIds: List<String>, preferVietnameseAudio: Boolean = true): Boolean {
        shortsPreloadController.preloadShorts(videoIds, preferVietnameseAudio)
        return true
    }

    suspend fun prepareNextShort(request: PrepareNextShortRequest): Map<String, Any?> = prepareStandby(
        PlayVideoRequest(
            slot = SLOT_SHORTS, role = PlaybackRole.SHORTS, videoId = request.videoId.trim(),
            title = request.title, author = request.author, thumbnailUrl = request.thumbnailUrl,
            preferVietnameseAudio = request.preferVietnameseAudio, loop = true,
        ),
    )

    fun watchStandbySlot(videoId: String): String? = when (videoId) {
        slots[SLOT_WATCH_NEXT]?.currentVideoId -> SLOT_WATCH_NEXT
        slots[SLOT_WATCH_ALTERNATE]?.currentVideoId -> SLOT_WATCH_ALTERNATE
        else -> null
    }

    fun watchActivationSlot(videoId: String): String? = watchStandbySlot(videoId)
        ?: SLOT_MAIN.takeIf { slots[it]?.preparedVideoId == videoId }

    data class RetainedWatch(val slot: String, val videoId: String, val isReturn: Boolean)

    fun retainedWatch(preferVietnameseAudio: Boolean, qualityHeight: Int): RetainedWatch? {
        if (slots[SLOT_MAIN]?.currentVideoId == null) return null
        for (slot in listOf(SLOT_WATCH_ALTERNATE, SLOT_WATCH_NEXT)) {
            val holder = slots[slot] ?: continue
            val id = holder.preparedVideoId ?: continue
            if (holder.standbyUpstream?.isBlocked == true &&
                (holder.isFirstFrameRendered || holder.rewoundFromMs != null) &&
                (holder.returnDeadlineMs == 0L || SystemClock.uptimeMillis() < holder.returnDeadlineMs) &&
                holder.terminalErrorMessage == null && holder.attachedSurface?.isValid == true &&
                holder.player?.playWhenReady == false && holder.preferredQualityHeight == qualityHeight &&
                holder.preferVietnameseAudio == preferVietnameseAudio && (unmeteredWifi() || fastMetered()) &&
                extractor.getCachedManifest(id, PlaybackRole.WATCH) === holder.currentManifest
            ) return RetainedWatch(slot, id, holder.returnDeadlineMs != 0L)
        }
        return null
    }

    private fun canRestartWatch(holder: SlotHolder): Boolean {
        val player = holder.player ?: return false
        val manifest = holder.currentManifest ?: return false
        return holder.standbyUpstream != null && holder.lastPlayRequest?.startPositionMs == 0L &&
            holder.isFirstFrameRendered && !holder.isPreparingNewSource && !holder.awaitingRecoveryPlayback &&
            holder.terminalErrorMessage == null && !holder.isAudioOnly && !manifest.shouldBypassByteCache(holder.currentRole) &&
            holder.preparedVideoId == manifest.videoId && player.currentMediaItem?.mediaId == manifest.videoId &&
            player.playerError == null && player.playbackState == Player.STATE_READY &&
            player.isCurrentMediaItemSeekable && player.currentPosition in 1L..QUICK_RETURN_MS &&
            holder.attachedSurface?.isValid == true && holder.surfaceAttachedToPlayer === holder.attachedSurface &&
            (holder.returnDeadlineMs == 0L || SystemClock.uptimeMillis() < holder.returnDeadlineMs) &&
            unmeteredWifi() && extractor.getCachedManifest(manifest.videoId, PlaybackRole.WATCH) === manifest
    }

    fun canPrepareAlternateWatch(): Boolean =
        slots[SLOT_WATCH_NEXT]?.isFirstFrameRendered == true &&
            slots[SLOT_MAIN]?.currentVideoId == null && slots[SLOT_SHORTS]?.currentVideoId == null &&
            slots[SLOT_SHORTS_NEXT]?.currentVideoId == null && unmeteredWifi() &&
            (appContext.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.isLowRamDevice == false

    suspend fun prepareWatchStandby(
        request: PlayVideoRequest,
        manifest: EngineStreamManifest,
        alternate: Boolean = false,
    ): Boolean {
        if (request.slot != SLOT_MAIN || request.role != PlaybackRole.WATCH ||
            request.videoId != manifest.videoId || request.startPositionMs < 0L ||
            (request.startPositionMs > 0 && request.startPositionMs >= resolveDurationMs(manifest)) ||
            request.forceRefresh || request.isAudioOnly || !request.localUri.isNullOrBlank() ||
            manifest.shouldBypassByteCache(request.role) || manifest.expiresAtMs <= System.currentTimeMillis() ||
            isMainSlotLoading() || slots[SLOT_MAIN]?.isAudioOnly == true || isSlotPlaying(SLOT_SHORTS)
        ) return false
        if (alternate && (!canPrepareAlternateWatch() || request.startPositionMs != 0L ||
                request.videoId == slots[SLOT_WATCH_NEXT]?.currentVideoId)) return false
        val metered = !unmeteredWifi()
        if (metered && (alternate || request.startPositionMs != 0L || !fastMetered())) return false
        prepareStandby(request, manifest, cacheOnly = metered || alternate, alternate = alternate)
        return true
    }

    private suspend fun prepareStandby(
        request: PlayVideoRequest,
        cachedManifest: EngineStreamManifest? = null,
        cacheOnly: Boolean = false,
        alternate: Boolean = false,
    ): Map<String, Any?> {
        val videoId = request.videoId.trim()
        require(videoId.isNotEmpty()) { "videoId must not be blank" }
        val watch = request.slot == SLOT_MAIN
        val standbySlot = when {
            !watch -> SLOT_SHORTS_NEXT
            alternate -> SLOT_WATCH_ALTERNATE
            else -> SLOT_WATCH_NEXT
        }
        val height = request.preferredQualityHeight ?: 0

        val fastPathOrStart = withContext(Dispatchers.Main.immediate) {
            val holder = slots.getOrPut(standbySlot) { SlotHolder(standbySlot) }
            if (!watch) mainHandler.removeCallbacks(releaseIdleStandby)
            val existingPlayer = holder.player
            if (!holder.isPreparingNewSource && holder.preferredQualityHeight == height &&
                (!watch || holder.lastPlayRequest?.startPositionMs == request.startPositionMs) &&
                holder.preferVietnameseAudio == request.preferVietnameseAudio &&
                holder.preparedVideoId == videoId &&
                holder.currentVideoId == videoId && holder.currentRole == request.role &&
                holder.currentManifest?.let { it.isReusable(System.currentTimeMillis()) && it.isCurrentFor(extractor) } == true &&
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
                    ) + capabilities(holder),
                    null,
                )
            }

            val generation = holder.beginGeneration()
            telemetry.startSession(standbySlot, videoId, httpEngine.activeTransport, playGeneration = generation)
            holder.isPreparingNewSource = true
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = false
            holder.isFixedQualitySelection = false
            holder.isOfflinePlayback = false
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.mutedForStandby = true
            holder.preparedVideoId = null
            holder.currentVideoId = videoId
            holder.currentTitle = request.title?.takeIf { it.isNotBlank() }
            holder.currentAuthor = request.author?.takeIf { it.isNotBlank() }
            holder.currentThumbnailUrl = request.thumbnailUrl?.takeIf { it.isNotBlank() }
            holder.currentRole = request.role
            holder.currentManifest = null
            if (cachedManifest == null) recordExtraction(holder, forceRefresh = false)
            holder.tracksDiscovered = false
            holder.lastVideoWidth = 0
            holder.lastVideoHeight = 0
            holder.selectedAudioTrackId = null
            holder.requestedAudioTrackId = null
            holder.requestedAudioLanguage = null
            holder.appliedAudioOverrideKey = null
            holder.standbyCodec = null
            holder.standbyDecoderInitDurationMs = null
            holder.standbyVideoFormat = null
            holder.standbyRetryCount = 0
            holder.standbySourceProvider = null
            holder.standbyManifestCacheHit = false
            holder.standbyPoTokenPresent = false
            holder.standbyFirstByteReceived = false
            holder.preferredQualityHeight = height
            holder.preferVietnameseAudio = request.preferVietnameseAudio
            holder.selectedQualityLabel = if (height > 0) "${height}p" else QUALITY_AUTO
            holder.lastEmittedStatus = STATUS_LOADING
            stopProgressTickerOnMain(holder)
            holder.player?.let { existing ->
                existing.playWhenReady = false
                existing.volume = 0f
            }
            Pair<Map<String, Any?>?, Pair<SlotHolder, Long>?>(null, holder to generation)
        }

        fastPathOrStart.first?.let { return it }
        val (holder, generation) = fastPathOrStart.second!!

        suspend fun attempt(retry: Boolean): Map<String, Any?> {
            val wasCached = !retry && (cachedManifest != null || extractor.getCachedManifest(videoId, request.role) != null)
            val manifest = cachedManifest?.takeUnless { retry } ?: loadManifestAndProfile(
                videoId, request.role, forceRefresh = retry, handoffShorts = !watch && !retry,
                standby = true,
            )
            validateForInstall(manifest, videoId, standby = true)

            if (holder.playGeneration != generation ||
                holder.slot != standbySlot ||
                holder.pausedWhilePreparing
            ) {
                throw CancellationException("Superseded $standbySlot for videoId=$videoId")
            }

            val poTokenPresent = poTokenProvider.getCachedToken() != null
            extractMediaHost(manifest)?.let { host ->
                runCatching { httpEngine.prewarmDualSockets(host) }
            }

            val upstream = if (watch) WatchStandbyUpstream(cacheOnly) else null
            val (resolved, precachedVideo) = withContext(Dispatchers.IO) {
                val dataSourceFactory = buildMediaDataSourceFactory(
                    slot = standbySlot,
                    standbyUpstream = upstream,
                    videoId = videoId,
                    userAgent = manifest.userAgent,
                    useCache = !manifest.shouldBypassByteCache(request.role),
                    expectedVisitorData = manifest.visitorDataUsed,
                    injectPoToken = manifest.supportsWebPoToken,
                    slotProvider = { holder.slot },
                    onStandbyFirstByte = { holder.standbyFirstByteReceived = true },
                )
                val resolver = buildStreamSourceResolver(
                    preferredHeight = height,
                    preferVietnameseAudio = request.preferVietnameseAudio,
                    role = request.role,
                )
                val standbyExcluded = setOf("${sabrProvider.providerName}:${PresentationType.SABR.name}")
                val resolvedSource = resolver.resolve(
                    manifest = manifest,
                    dataSourceFactory = dataSourceFactory,
                    excludedCandidateIds = standbyExcluded,
                ) ?: throw IllegalStateException("No playable stream for videoId=$videoId")
                if (watch && resolvedSource.providerName != "InMemoryDash") {
                    throw CancellationException("Watch standby is limited to DASH")
                }
                val cached = if (request.startPositionMs == 0L) {
                    findPrecachedStartupVideo(manifest, request.role, height)
                } else null
                resolvedSource to cached
            }

            if (holder.playGeneration != generation ||
                holder.slot != standbySlot ||
                holder.pausedWhilePreparing
            ) {
                throw CancellationException("Superseded $standbySlot after resolve for videoId=$videoId")
            }

            val mediaMetadata = buildMediaMetadata(request, manifest)
            val enrichedSource = MetadataUpdatingMediaSource(
                wrapped = resolved.mediaSource,
                mediaId = videoId,
                mediaMetadata = mediaMetadata,
                snapInitialPosition = !manifest.useLivePosition(request.role) && request.startPositionMs > 0L,
            )

            val preferredAudio = InMemoryDashBuilder.selectPreferredAudio(manifest, request.preferVietnameseAudio)
            val initialAudioTrack = preferredAudio?.audioTrack
            val initialAudioLang = initialAudioLanguage(manifest, preferredAudio, request.preferVietnameseAudio)

            return withContext(Dispatchers.Main.immediate) {
                if (slots[standbySlot] !== holder ||
                    holder.playGeneration != generation || holder.pausedWhilePreparing ||
                    (alternate && !canPrepareAlternateWatch()) ||
                    (watch && (isMainSlotLoading() || isSlotPlaying(SLOT_SHORTS) ||
                        (!unmeteredWifi() && (!cacheOnly || !fastMetered()))))
                ) {
                    throw CancellationException("Superseded $standbySlot before prepare for videoId=$videoId")
                }

                validateForInstall(manifest, videoId, standby = true)
                val player = getOrCreatePlayerOnMain(standbySlot)
                holder.standbyUpstream?.discard()
                holder.standbyUpstream = upstream
                holder.returnDeadlineMs = 0L
                holder.rewoundFromMs = null
                holder.frameNotBeforeMs = 0L
                holder.rewindBarrier = null
                holder.currentManifest = manifest
                holder.currentVideoId = videoId
                if (holder.currentTitle.isNullOrBlank()) {
                    holder.currentTitle = manifest.title?.takeIf { it.isNotBlank() }
                }
                holder.lastPlayRequest = request
                holder.preparedVideoId = videoId
                holder.pausedWhilePreparing = false
                holder.resumedWhilePreparing = false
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
                    maxHeight = height,
                    preferredAudioLanguage = initialAudioLang,
                    preferredAudio = preferredAudio,
                    precachedVideo = precachedVideo,
                )

                player.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                player.volume = 0f
                player.playWhenReady = false
                installSource(holder, player, enrichedSource, request.startPositionMs.takeIf { it > 0L }, resolved)
                player.prepare()
                if (watch) watchPreloadController.markPrepared(videoId) else shortsPreloadController.markPrepared(videoId)

                linkedMapOf<String, Any?>(
                    "textureId" to (holder.textureId ?: -1L),
                    "videoId" to videoId,
                    "playGeneration" to holder.playGeneration,
                    "alreadyReady" to holder.isFirstFrameRendered,
                ) + capabilities(holder)
            }
        }
        try {
            return retryStaleContext(::attempt)
        } catch (ce: CancellationException) {
            if (holder.playGeneration == generation && holder.slot == standbySlot) {
                postOrRunOnMain {
                    if (holder.playGeneration == generation && holder.slot == standbySlot) {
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
            if (holder.playGeneration == generation && holder.slot == standbySlot) {
                withContext(Dispatchers.Main.immediate) {
                    if (holder.playGeneration == generation && holder.slot == standbySlot) {
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        terminalError(holder, "standby_prepare", t)
                    }
                }
            }
            throw t
        }
    }

    suspend fun activatePreparedShort(
        request: ActivatePreparedShortRequest,
        onShortsSlotsSwappedOnMain: (() -> Unit)? = null,
    ): Map<String, Any?> {
        val videoId = request.videoId.trim()
        require(videoId.isNotEmpty()) { "videoId must not be blank" }

        if (request.forceRefresh) {
            val preserved = withContext(Dispatchers.Main.immediate) {
                mainHandler.removeCallbacks(releaseIdleStandby)
                clearStandbyShortHolderOnMain(slots[SLOT_SHORTS_NEXT])
                val active = slots[SLOT_SHORTS]?.takeIf { it.currentVideoId == videoId }
                val quality = if (active != null && active.isExplicitQualitySelection && active.preferredQualityHeight > 0) {
                    active.preferredQualityHeight
                } else null
                Triple(
                    quality,
                    active?.isFixedQualitySelection == true,
                    active?.requestedAudioTrackId to active?.requestedAudioLanguage,
                )
            }
            return playShortFallback(
                request = request,
                videoId = videoId,
                preferredQualityHeight = preserved.first,
                fixedQuality = preserved.second,
                preferredAudioTrackId = preserved.third.first,
                preferredAudioLanguage = preserved.third.second,
            )
        }

        val play = PlayVideoRequest(
            slot = SLOT_SHORTS, videoId = videoId, role = PlaybackRole.SHORTS,
            title = request.title, author = request.author, thumbnailUrl = request.thumbnailUrl,
            preferVietnameseAudio = request.preferVietnameseAudio, loop = request.loop,
        )
        return tryActivateStandby(play, onShortsSlotsSwappedOnMain) ?: playShortFallback(request, videoId)
    }

    private fun clearStandbyShortHolderOnMain(standbyHolder: SlotHolder?) {
        if (standbyHolder == null) return
        standbyHolder.beginGeneration()
        standbyHolder.isPreparingNewSource = false
        standbyHolder.pausedWhilePreparing = false
        standbyHolder.resumedWhilePreparing = false
        standbyHolder.isFirstFrameRendered = false
        standbyHolder.preparedVideoId = null
        standbyHolder.currentVideoId = null
        standbyHolder.currentManifest = null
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

    private fun rewindWatch(holder: SlotHolder, player: ExoPlayer) {
        fenceQueuedFrames(holder, player)
        player.seekTo(0L)
    }

    private fun fenceQueuedFrames(holder: SlotHolder, player: ExoPlayer) {
        val looper = player.playbackLooper ?: return
        val marker = Any()
        holder.rewindBarrier = marker
        Handler(looper).post {
            mainHandler.post {
                if (holder.rewindBarrier === marker) holder.rewindBarrier = null
            }
        }
        holder.frameNotBeforeMs = SystemClock.elapsedRealtime()
    }

    private fun prepareQuickReturn(holder: SlotHolder) {
        val generation = holder.playGeneration
        mainHandler.postDelayed({
            if (holder.playGeneration != generation || !isWatchStandby(holder.slot) ||
                slots[holder.slot] !== holder || holder.standbyUpstream?.isBlocked != true ||
                !isSlotPlaying(SLOT_MAIN) || slots[SLOT_MAIN]?.isFirstFrameRendered != true ||
                !canRestartWatch(holder)
            ) return@postDelayed
            val player = holder.player ?: return@postDelayed
            if (player.playWhenReady) return@postDelayed
            holder.rewoundFromMs = player.currentPosition
            holder.isFirstFrameRendered = false
            rewindWatch(holder, player)
        }, 100L)
    }

    private fun swapAndPauseOnMain(old: SlotHolder, incoming: SlotHolder, onSwapped: (() -> Unit)?) {
        val active = old.slot
        val standby = incoming.slot
        val watch = active == SLOT_MAIN
        val keep = watch && canRestartWatch(old)
        old.beginGeneration(keepSource = keep || !watch)
        old.effects.release()
        incoming.effects = old.effects
        old.effects = SessionAudioEffects()
        incoming.skipSilenceEnabled = old.skipSilenceEnabled
        old.skipSilenceEnabled = false
        old.player?.skipSilenceEnabled = false
        incoming.player?.skipSilenceEnabled = incoming.skipSilenceEnabled
        if (!watch) incoming.player?.setPlaybackSpeed(old.player?.playbackParameters?.speed ?: 1f)
        old.slot = standby
        incoming.slot = active
        slots[active] = incoming
        slots[standby] = old
        onSwapped?.invoke()

        old.isPreparingNewSource = false
        old.pausedWhilePreparing = false
        old.resumedWhilePreparing = false
        old.mutedForStandby = true
        if (keep) {
            old.standbyUpstream?.park()
            old.returnDeadlineMs = SystemClock.uptimeMillis() + QUICK_RETURN_MS
            prepareQuickReturn(old)
        } else if (watch) {
            old.preparedVideoId = null
            old.isFirstFrameRendered = false
        }
        stopProgressTickerOnMain(old)
        old.player?.let { player ->
            player.pause()
            player.volume = 0f
            if (!watch) player.setPlaybackSpeed(1f)
            if (watch && !keep && player.currentMediaItem != null) player.stop()
        }
        if (standby == SLOT_WATCH_ALTERNATE) slots[SLOT_WATCH_NEXT]?.standbyUpstream?.park()
    }

    suspend fun tryActivateWatch(
        request: PlayVideoRequest,
        onSwapped: () -> Unit,
    ): Map<String, Any?>? {
        if (request.slot != SLOT_MAIN || request.role != PlaybackRole.WATCH || !request.autoPlay ||
            request.startPositionMs < 0L || request.forceRefresh || request.isAudioOnly ||
            !request.localUri.isNullOrBlank() || slots[SLOT_MAIN]?.isAudioOnly == true
        ) return null
        return tryActivateStandby(request, onSwapped)
    }

    private suspend fun tryActivateStandby(
        request: PlayVideoRequest,
        onSwapped: (() -> Unit)?,
    ): Map<String, Any?>? {
        return withContext(Dispatchers.Main.immediate) {
            val videoId = request.videoId
            val activeSlot = request.slot
            val watch = activeSlot == SLOT_MAIN
            val standbySlot = if (watch) watchActivationSlot(videoId) ?: return@withContext null else SLOT_SHORTS_NEXT
            if (!watch) mainHandler.removeCallbacks(releaseIdleStandby)
            val standbyHolder = slots[standbySlot]
            val standbyPlayer = standbyHolder?.player
            val canActivateStandby = standbyHolder != null &&
                standbyPlayer != null &&
                !standbyHolder.isPreparingNewSource &&
                standbyHolder.terminalErrorMessage == null &&
                standbyHolder.preferredQualityHeight == (request.preferredQualityHeight ?: 0) &&
                standbyHolder.currentRole == request.role && !standbyHolder.awaitingRecoveryPlayback &&
                !standbyHolder.isAudioOnly && !standbyHolder.isOfflinePlayback &&
                standbyHolder.attachedSurface?.isValid == true &&
                standbyHolder.surfaceAttachedToPlayer === standbyHolder.attachedSurface &&
                standbyHolder.lastPlayRequest?.startPositionMs == request.startPositionMs &&
                standbyHolder.currentManifest?.let { manifest ->
                    manifest.videoId == videoId && manifest.isReusable(System.currentTimeMillis()) &&
                        manifest.isCurrentFor(extractor) && !manifest.shouldBypassByteCache(request.role) &&
                        manifest.playbackIntent == PlaybackIntent.VIDEO_AUDIO &&
                        extractor.getCachedManifest(videoId, request.role) === manifest
                } == true && matchesPreparedVideo(standbyHolder, standbyPlayer) &&
                standbyHolder.preferVietnameseAudio == request.preferVietnameseAudio &&
                standbyHolder.preparedVideoId == videoId &&
                standbyHolder.currentVideoId == videoId &&
                standbyPlayer.playerError == null &&
                (standbyPlayer.playbackState == Player.STATE_READY ||
                    standbyPlayer.playbackState == Player.STATE_BUFFERING)

            if (!canActivateStandby) {
                if (watch) return@withContext null
                clearStandbyShortHolderOnMain(standbyHolder)
                return@withContext null
            }

            val inPlace = activeSlot == standbySlot
            val rewoundFrom = standbyHolder.rewoundFromMs
            val restart = watch && (inPlace || standbyHolder.returnDeadlineMs != 0L)
            if (rewoundFrom != null) {
                if (SystemClock.uptimeMillis() >= standbyHolder.returnDeadlineMs || !unmeteredWifi() ||
                    standbyHolder.standbyUpstream?.isBlocked != true || standbyPlayer.currentPosition != 0L ||
                    standbyPlayer.currentMediaItem?.mediaId != videoId ||
                    standbyHolder.surfaceAttachedToPlayer !== standbyHolder.attachedSurface
                ) return@withContext null
            } else if (restart && !canRestartWatch(standbyHolder)) return@withContext null
            if (watch) watchPreloadController.cancelActivePreloads()
            else shortsPreloadController.cancelActivePreloads()
            val oldActiveHolder = slots.getOrPut(activeSlot) { SlotHolder(activeSlot) }
            val activeVolume = if (watch) oldActiveHolder.player?.volume ?: 1f else shortsVolume
            if (inPlace) {
                standbyPlayer.pause()
            } else {
                swapAndPauseOnMain(oldActiveHolder, standbyHolder, onSwapped)
            }
            standbyHolder.beginGeneration(keepSource = true)
            standbyHolder.returnDeadlineMs = 0L
            standbyHolder.rewoundFromMs = null
            if (restart && rewoundFrom == null) {
                standbyHolder.isFirstFrameRendered = false
            }

            pauseOtherSlotsOnMain(activeSlot)

            request.title?.takeIf { it.isNotBlank() }?.let { standbyHolder.currentTitle = it }
            request.author?.takeIf { it.isNotBlank() }?.let { standbyHolder.currentAuthor = it }
            request.thumbnailUrl?.takeIf { it.isNotBlank() }?.let { standbyHolder.currentThumbnailUrl = it }
            standbyHolder.currentRole = request.role
            standbyHolder.preferVietnameseAudio = request.preferVietnameseAudio
            standbyHolder.mutedForStandby = false
            val activeRequest = request.copy(
                title = standbyHolder.currentTitle, author = standbyHolder.currentAuthor,
                thumbnailUrl = standbyHolder.currentThumbnailUrl,
            )
            standbyHolder.dispatchRecoveryRevision = extractor.currentNetworkRecoveryRevision()
            standbyHolder.lastPlayRequest = activeRequest

            val manifest = standbyHolder.currentManifest
            val preDecodedHit = standbyHolder.isFirstFrameRendered
            val standbyBufferingHit = !preDecodedHit && !restart
            telemetry.startSession(
                slot = activeSlot,
                videoId = videoId,
                transport = httpEngine.activeTransport,
                preDecodedHit = preDecodedHit,
                standbyBufferingHit = standbyBufferingHit,
                retryCount = standbyHolder.standbyRetryCount,
                gesture = request.gesture,
                playGeneration = standbyHolder.playGeneration,
            )
            standbyHolder.standbyUpstream?.promote()
            standbyHolder.standbyRetryCount = 0
            if (manifest != null) {
                telemetry.markPlayerJson(
                    slot = activeSlot,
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
            recordSourceAttempt(standbyHolder)
            if (standbyHolder.standbyFirstByteReceived ||
                standbyHolder.isFirstFrameRendered ||
                standbyPlayer.playbackState == Player.STATE_READY
            ) {
                telemetry.markFirstByte(activeSlot, videoId)
            }
            if (!restart) {
                standbyHolder.standbyCodec?.let { codec ->
                    telemetry.markDecoderInit(activeSlot, codec, standbyHolder.standbyDecoderInitDurationMs)
                }
                recordInitialVideoFormat(standbyHolder, standbyPlayer, standbyHolder.standbyVideoFormat)
            }

            standbyHolder.lastEmittedStatus = STATUS_IDLE
            attachSurfaceIfNeededOnMain(standbyHolder, standbyPlayer)
            standbyPlayer.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            standbyPlayer.volume = activeVolume
            if (watch && manifest != null) {
                val item = standbyPlayer.currentMediaItem
                val metadata = buildMediaMetadata(activeRequest, manifest)
                if (item?.mediaId == videoId && item.mediaMetadata != metadata) {
                    standbyPlayer.replaceMediaItem(
                        standbyPlayer.currentMediaItemIndex, item.buildUpon().setMediaMetadata(metadata).build(),
                    )
                }
            }
            if (restart) {
                request.gesture?.let {
                    Log.i("KTUBER_WATCH_REPLAY", "videoId=$videoId tapMs=${it.upMs} generation=${standbyHolder.playGeneration} " +
                        "inPlace=$inPlace fromMs=${rewoundFrom ?: standbyPlayer.currentPosition} rewound=${rewoundFrom != null}")
                }
                if (rewoundFrom == null) rewindWatch(standbyHolder, standbyPlayer)
            }
            if (watch && !inPlace) {
                standbyPlayer.setWakeMode(wakeMode)
                oldActiveHolder.player?.playbackParameters?.let { standbyPlayer.playbackParameters = it }
                listeners.forEach { listener -> runCatching { listener.onSlotPlayerCreated(SLOT_MAIN, standbyPlayer) } }
            }
            rebindEffects(standbyHolder, standbyPlayer.audioSessionId)
            standbyPlayer.play()
            updateStartupWatchdog(standbyHolder)
            startProgressTickerOnMain(standbyHolder)

            val width = standbyHolder.lastVideoWidth.takeIf { it > 0 }
                ?: standbyPlayer.videoSize.width.coerceAtLeast(0)
            val height = standbyHolder.lastVideoHeight.takeIf { it > 0 }
                ?: standbyPlayer.videoSize.height.coerceAtLeast(0)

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

            val snapshot = if (preDecodedHit) telemetry.markFirstFrameRendered(activeSlot)?.toMap() else null
            if (preDecodedHit) {
                val firstFrameEvent = linkedMapOf<String, Any?>(
                    "type" to "firstFrame",
                    "width" to width,
                    "height" to height,
                )
                standbyHolder.textureId?.let { firstFrameEvent["textureId"] = it }
                snapshot?.let { firstFrameEvent["telemetry"] = it }
                emitEvent(standbyHolder, firstFrameEvent)
            }

            val availableQualities = availableQualities(standbyHolder, standbyPlayer.currentTracks)
            val availableAudioTracks = availableAudioTracks(standbyHolder, standbyPlayer.currentTracks)
            val captionTracks = manifest?.captionTracks?.let(::serializeCaptionTracks).orEmpty()

            linkedMapOf<String, Any?>(
                "textureId" to (standbyHolder.textureId ?: -1L),
                "preDecodedHit" to preDecodedHit,
                "standbyBufferingHit" to standbyBufferingHit,
                "firstFrameRendered" to standbyHolder.isFirstFrameRendered,
                "isPlaying" to standbyPlayer.isPlaying,
                "telemetry" to if (watch) snapshot else null,
                "playbackState" to standbyPlayer.playbackState,
                "playGeneration" to standbyHolder.playGeneration,
                "videoId" to (manifest?.videoId ?: videoId),
                "width" to width,
                "height" to height,
                "selectedQuality" to standbyHolder.selectedQualityLabel,
                "selectedAudioTrackId" to standbyHolder.selectedAudioTrackId,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
                "captionTracks" to captionTracks,
                "storyboardSpec" to manifest?.storyboardSpec,
                "clientUsed" to (manifest?.clientUsed ?: ""),
                "protocol" to (manifest?.protocol ?: ""),
            ) + capabilities(standbyHolder)
        }
    }

    private suspend fun playShortFallback(
        request: ActivatePreparedShortRequest,
        videoId: String,
        preferredQualityHeight: Int? = null,
        fixedQuality: Boolean = false,
        preferredAudioTrackId: String? = null,
        preferredAudioLanguage: String? = null,
    ): Map<String, Any?> {
        val base = playVideo(
            PlayVideoRequest(
                slot = SLOT_SHORTS,
                videoId = videoId,
                role = PlaybackRole.SHORTS,
                title = request.title,
                author = request.author,
                thumbnailUrl = request.thumbnailUrl,
                preferredQualityHeight = preferredQualityHeight,
                preferVietnameseAudio = request.preferVietnameseAudio,
                autoPlay = true,
                loop = request.loop,
                forceRefresh = request.forceRefresh,
                fixedQuality = fixedQuality,
                preferredAudioTrackId = preferredAudioTrackId,
                preferredAudioLanguage = preferredAudioLanguage,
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

    private class StalePlaybackContext : IOException("Playback authorization or context changed before install")

    private fun validateForInstall(manifest: EngineStreamManifest, videoId: String, standby: Boolean = false) {
        check(manifest.videoId == videoId && !manifest.isUnavailable)
        if (!manifest.isCurrentFor(extractor) || (standby && !manifest.isReusable(System.currentTimeMillis()))) {
            throw StalePlaybackContext()
        }
    }

    private suspend fun <T> retryStaleContext(attempt: suspend (Boolean) -> T): T = try {
        attempt(false)
    } catch (_: StalePlaybackContext) {
        attempt(true)
    }

    private suspend fun loadManifestAndProfile(
        videoId: String,
        role: PlaybackRole,
        forceRefresh: Boolean,
        handoffWatch: Boolean = false,
        handoffShorts: Boolean = false,
        excludedClients: Set<String> = emptySet(),
        audioOnly: Boolean = false,
        standby: Boolean = false,
    ): EngineStreamManifest = withContext(Dispatchers.IO) {
        if (standby) extractor.checkPreloadAllowed()
        val profile = async { codecSelector.getProfile() }
        val manifest = async(start = CoroutineStart.UNDISPATCHED) {
            val intent = if (audioOnly) PlaybackIntent.EXPLICIT_AUDIO_ONLY else PlaybackIntent.VIDEO_AUDIO
            val alternate = if (excludedClients.isNotEmpty()) {
                extractor.getManifestPreferringAlternateClients(videoId, role, forceRefresh, excludedClients, intent)
            } else null
            alternate ?: extractor.getManifest(videoId, role, forceRefresh, intent)
        }
        if (handoffWatch) watchPreloadController.handoffOrCancelForPlayback(videoId)
        if (handoffShorts) shortsPreloadController.cancelActivePreloads()
        profile.await()
        manifest.await()
    }

    private data class PrepareIoResult(
        val manifest: EngineStreamManifest,
        val poTokenPresent: Boolean,
        val resolved: ResolvedStreamSource,
        val precachedStartupVideo: EngineStreamFormat?,
    )

    private class StartupTimeout : CancellationException("Playback startup timed out")

    suspend fun playVideo(request: PlayVideoRequest): Map<String, Any?> = try {
        coroutineScope { prepareVideo(request, coroutineContext.job) }
    } catch (_: StartupTimeout) {
        throw StartupDeadlineExceeded()
    }

    private suspend fun prepareVideo(request: PlayVideoRequest, preparation: Job): Map<String, Any?> {
        val slot = normalizeSlot(request.slot)
        val videoId = request.videoId.trim()
        require(videoId.isNotEmpty()) { "videoId must not be blank" }

        val preferredHeight = (request.preferredQualityHeight ?: 0).coerceAtLeast(0)
        val hasRawLocalUri = !request.localUri.isNullOrBlank()

        val (holder, generation) = withContext(Dispatchers.Main.immediate) {
            if (slot == SLOT_SHORTS) mainHandler.removeCallbacks(releaseIdleStandby)
            val holder = slots.getOrPut(slot) { SlotHolder(slot) }
            if (!holder.isStandby && holder.currentVideoId != null && !holder.startupConfirmed &&
                holder.terminalErrorMessage == null &&
                (holder.isPreparingNewSource || holder.awaitingRecoveryPlayback || holder.lastEmittedStatus == STATUS_LOADING)
            ) {
                telemetry.recordPlaybackCancelled(
                    slot = holder.slot,
                    videoId = holder.currentVideoId.orEmpty(),
                    playGeneration = holder.playGeneration,
                    sourceAttemptId = holder.sourceAttemptId,
                    requestedRole = holder.currentRole.name,
                    resolvedLifecycle = holder.currentManifest?.broadcastLifecycle?.name,
                    presentationType = holder.activePresentationType?.name,
                    clientUsed = holder.currentManifest?.clientUsed,
                    stage = if (holder.awaitingRecoveryPlayback) "recovery" else "startup",
                    reason = "superseded",
                )
            }
            val generation = holder.beginGeneration()
            if (!holder.isStandby) cancelDeferredPoTokenRefresh()
            holder.initialPreparation = preparation
            holder.networkRetries = request.networkRetries
            holder.isPreparingNewSource = true
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = preferredHeight > 0 && request.fixedQuality
            holder.isFixedQualitySelection = preferredHeight > 0 && request.fixedQuality
            holder.standbyUpstream = null
            holder.returnDeadlineMs = 0L
            holder.rewoundFromMs = null
            holder.frameNotBeforeMs = 0L
            holder.rewindBarrier = null
            if (hasRawLocalUri || holder.isOfflinePlayback || request.isAudioOnly) holder.isAudioOnly = request.isAudioOnly
            holder.isOfflinePlayback = hasRawLocalUri
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.preparedVideoId = null
            holder.currentVideoId = videoId
            holder.currentTitle = request.title?.takeIf { it.isNotBlank() }
            holder.currentAuthor = request.author?.takeIf { it.isNotBlank() }
            holder.currentThumbnailUrl = request.thumbnailUrl?.takeIf { it.isNotBlank() }
            holder.currentRole = request.role
            holder.dispatchRecoveryRevision = if (hasRawLocalUri) 0L else extractor.currentNetworkRecoveryRevision()
            holder.lastPlayRequest = request
            holder.currentManifest = null
            holder.tracksDiscovered = false
            holder.lastVideoWidth = 0
            holder.lastVideoHeight = 0
            holder.selectedAudioTrackId = null
            holder.requestedAudioTrackId = request.preferredAudioTrackId
            holder.requestedAudioLanguage = request.preferredAudioLanguage
            holder.appliedAudioOverrideKey = null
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
            holder.player?.pause()
            holder.lastEmittedStatus = STATUS_IDLE
            telemetry.startSession(slot, videoId,
                transport = if (hasRawLocalUri) LOCAL_TRANSPORT else httpEngine.activeTransport,
                gesture = request.gesture,
                playGeneration = generation)
            if (!hasRawLocalUri) recordExtraction(holder, request.forceRefresh)
            updateStartupWatchdog(holder)
            emitState(holder, STATUS_LOADING, null)
            holder to generation
        }
        var extracted: EngineStreamManifest? = null

        suspend fun attempt(retry: Boolean): Map<String, Any?> {
            if (slot == SLOT_MAIN && hasRawLocalUri) watchPreloadController.cancelActivePreloads()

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

                val localDataSourceFactory = buildLocalDataSourceFactory(slot = slot, videoId = videoId)
                val enrichedSource = buildLocalMediaSource(
                    request = request,
                    localUri = resolvedLocalUri,
                    dataSourceFactory = localDataSourceFactory,
                )

                val contract = withContext(Dispatchers.Main.immediate) {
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
                        preferredAudio = null,
                    )

                    player.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                    installSource(holder, player, enrichedSource, request.startPositionMs.coerceAtLeast(0L))
                    preparePlayerWithPlayWhenReady(player, effectiveAutoPlay)

                    rebindEffects(holder, player.audioSessionId)
                    startProgressTickerOnMain(holder)
                    capabilities(holder)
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
                ) + contract
            }

            val wasCached = !retry && !request.forceRefresh && extractor.getCachedManifest(videoId, request.role) != null
            val ioResult = withContext(Dispatchers.IO) {
                val loadedManifest = loadManifestAndProfile(
                    videoId, request.role, request.forceRefresh || retry,
                    handoffWatch = slot == SLOT_MAIN && !retry,
                    handoffShorts = slot == SLOT_SHORTS && !retry,
                    audioOnly = request.isAudioOnly,
                )
                extracted = loadedManifest
                validateForInstall(loadedManifest, videoId)

                if (holder.playGeneration != generation) {
                    throw CancellationException("Superseded by newer playVideo request for slot=$slot")
                }

                val hasPoToken = poTokenProvider.getCachedToken() != null
                telemetry.markPlayerJson(
                    slot = slot,
                    videoId = videoId,
                    clientUsed = loadedManifest.clientUsed,
                    protocol = loadedManifest.protocol,
                    poTokenPresent = hasPoToken,
                    manifestCacheHit = wasCached,
                    extractLatencyMs = loadedManifest.extractLatencyMs,
                    visitorDataWaitMs = loadedManifest.visitorDataWaitMs,
                    attemptedClients = loadedManifest.attemptedClients,
                )

                if (loadedManifest.isActiveLive || loadedManifest.isUncertainLiveManifest) {
                    liveManifestPrefetchCache.prefetchForManifest(loadedManifest)
                }
                extractMediaHost(loadedManifest)?.let { host ->
                    runCatching { httpEngine.prewarmDualSockets(host) }
                    telemetry.markPrewarm204(slot, videoId)
                }

                val dataSourceFactory = buildMediaDataSourceFactory(
                    slot = slot,
                    videoId = videoId,
                    userAgent = loadedManifest.userAgent,
                    useCache = !loadedManifest.shouldBypassByteCache(request.role),
                    expectedVisitorData = loadedManifest.visitorDataUsed,
                    injectPoToken = loadedManifest.supportsWebPoToken,
                    slotProvider = { holder.slot },
                    onStandbyFirstByte = { holder.standbyFirstByteReceived = true },
                )
                val resolver = buildStreamSourceResolver(
                    preferredHeight = preferredHeight,
                    preferVietnameseAudio = request.preferVietnameseAudio,
                    role = request.role,
                )
                val resolvedSource = resolver.resolve(loadedManifest, dataSourceFactory)
                    ?: throw IllegalStateException("No playable stream found for videoId=$videoId")
                val precached = if (request.startPositionMs <= 0L && !request.isAudioOnly) {
                    findPrecachedStartupVideo(loadedManifest, request.role, preferredHeight)
                } else null
                PrepareIoResult(loadedManifest, hasPoToken, resolvedSource, precached)
            }
            val manifest = ioResult.manifest
            val poTokenPresent = ioResult.poTokenPresent
            val resolved = ioResult.resolved
            val precachedStartupVideo = ioResult.precachedStartupVideo

            if (holder.playGeneration != generation) {
                throw CancellationException("Superseded after resolve for slot=$slot")
            }

            val mediaMetadata = buildMediaMetadata(request, manifest)
            val enrichedSource = MetadataUpdatingMediaSource(
                wrapped = resolved.mediaSource,
                mediaId = videoId,
                mediaMetadata = mediaMetadata,
                snapInitialPosition = !manifest.useLivePosition(request.role) &&
                    !request.isAudioOnly && request.startPositionMs > 0L,
            )

            val availableQualities = computeAvailableQualities(manifest)
            val availableAudioTracks = computeAvailableAudioTracks(manifest)
            val compatibleRequestedAudio = request.preferredAudioTrackId?.let { id ->
                manifest.audioStreams.firstOrNull { it.audioTrack?.id.equals(id, ignoreCase = true) }
            }
            val compatibleRequestedLang = if (compatibleRequestedAudio == null && !request.preferredAudioLanguage.isNullOrBlank()) {
                manifest.audioStreams.firstOrNull {
                    it.audioTrack?.languageCode.equals(request.preferredAudioLanguage, ignoreCase = true)
                }
            } else null
            val preferredAudio = compatibleRequestedAudio
                ?: compatibleRequestedLang
                ?: InMemoryDashBuilder.selectPreferredAudio(manifest, request.preferVietnameseAudio)
            val initialAudioTrack = preferredAudio?.audioTrack
            val initialAudioLang = if (compatibleRequestedAudio != null || compatibleRequestedLang != null) {
                initialAudioTrack?.languageCode ?: request.preferredAudioLanguage
            } else {
                initialAudioLanguage(manifest, preferredAudio, request.preferVietnameseAudio)
            }
            val captionTracks = serializeCaptionTracks(manifest.captionTracks)

            val qualitySupported = preferredHeight <= 0 || "${preferredHeight}p" in availableQualities
            val effectiveQualityHeight = if (request.fixedQuality && !qualitySupported) 0 else preferredHeight
            val effectiveFixedQuality = request.fixedQuality && preferredHeight > 0 && qualitySupported

            val contract = withContext(Dispatchers.Main.immediate) {
                if (slots[slot] !== holder || holder.playGeneration != generation) {
                    throw CancellationException("Superseded before prepare for slot=$slot")
                }

                validateForInstall(manifest, videoId)
                val effectiveAutoPlay = (request.autoPlay || holder.resumedWhilePreparing) && !holder.pausedWhilePreparing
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
                holder.standbySourceProvider = resolved.providerName
                holder.standbyManifestCacheHit = wasCached
                holder.standbyPoTokenPresent = poTokenPresent
                holder.selectedAudioTrackId = initialAudioTrack?.id
                holder.requestedAudioTrackId = if (compatibleRequestedAudio != null) initialAudioTrack?.id else null
                holder.requestedAudioLanguage = if (compatibleRequestedAudio != null || compatibleRequestedLang != null) {
                    initialAudioLang
                } else null
                holder.preferredQualityHeight = effectiveQualityHeight
                holder.isExplicitQualitySelection = effectiveFixedQuality || (request.preferredQualityHeight ?: 0) > 0
                holder.isFixedQualitySelection = effectiveFixedQuality
                holder.selectedQualityLabel = if (effectiveQualityHeight > 0) "${effectiveQualityHeight}p" else QUALITY_AUTO
                holder.appliedAudioOverrideKey = null

                if (holder.mutedForStandby) {
                    player.volume = if (holder.slot == SLOT_SHORTS) shortsVolume else 1f
                    holder.mutedForStandby = false
                }
                attachSurfaceIfNeededOnMain(holder, player)

                applyTrackPreferencesOnMain(
                    holder = holder,
                    player = player,
                    maxHeight = effectiveQualityHeight,
                    preferredAudioLanguage = initialAudioLang,
                    preferredAudio = preferredAudio,
                    precachedVideo = precachedStartupVideo,
                    forceHighestBitrate = effectiveFixedQuality,
                )

                player.repeatMode = if (request.loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                installSource(holder, player, enrichedSource, request.startPositionMs.takeIf { it > 0L }, resolved)
                holder.pausedWhilePreparing = false
                holder.resumedWhilePreparing = false
                preparePlayerWithPlayWhenReady(player, effectiveAutoPlay)
                updateStartupWatchdog(holder)

                rebindEffects(holder, player.audioSessionId)
                startProgressTickerOnMain(holder)
                capabilities(holder)
            }

            return linkedMapOf(
                "videoId" to manifest.videoId,
                "playGeneration" to generation,
                "selectedQuality" to holder.selectedQualityLabel,
                "selectedAudioTrackId" to initialAudioTrack?.id,
                "availableQualities" to availableQualities,
                "availableAudioTracks" to availableAudioTracks,
                "captionTracks" to captionTracks,
                "storyboardSpec" to manifest.storyboardSpec,
                "clientUsed" to manifest.clientUsed,
                "protocol" to manifest.protocol,
            ) + contract
        }
        try {
            return retryStaleContext(::attempt)
        } catch (ce: CancellationException) {
            if (holder.playGeneration == generation && holder.slot == slot) {
                postOrRunOnMain {
                    if (holder.playGeneration == generation && slots[slot] === holder && holder.terminalErrorMessage == null) {
                        holder.initialPreparation = null
                        if (holder.preparedVideoId == null) holder.watchdog.cancel()
                        holder.isPreparingNewSource = false
                        holder.pausedWhilePreparing = false
                        holder.resumedWhilePreparing = false
                        if (holder.preparedVideoId == null) {
                            holder.currentVideoId = null
                            holder.lastPlayRequest = null
                            holder.player?.stop()
                            holder.player?.clearMediaItems()
                            if (slot == SLOT_SHORTS) {
                                emitIdleResetEvent(holder)
                            } else {
                                holder.lastEmittedStatus = STATUS_IDLE
                            }
                        }
                    }
                }
            }
            throw ce
        } catch (t: Throwable) {
            if (holder.playGeneration == generation && holder.slot == slot) {
                withContext(Dispatchers.Main.immediate) {
                    if (holder.playGeneration == generation && slots[slot] === holder) {
                        val stage = when {
                            hasRawLocalUri -> "offline_prepare"
                            extracted == null -> "extraction"
                            else -> "source_prepare"
                        }
                        terminalError(holder, stage, t, manifest = extracted)
                    }
                }
            }
            throw t
        }
    }

    private fun runActiveSlotCommandOnMain(slot: String, action: (SlotHolder) -> Boolean): Boolean {
        var accepted = false
        runOnMainBlocking {
            val holder = slots[slot] ?: return@runOnMainBlocking
            if (holder.currentVideoId != null && holder.terminalErrorMessage == null) accepted = action(holder)
        }
        return accepted
    }

    fun cancelPendingShortsLoadAndReset(): Boolean {
        shortsPreloadController.cancelActivePreloads()
        runOnMainBlocking {
            mainHandler.removeCallbacks(releaseIdleStandby)
            mainHandler.postDelayed(releaseIdleStandby, 15_000L)
            pauseSingleSlotOnMain(SLOT_SHORTS_NEXT, muteStandby = true)
            val holder = slots.getOrPut(SLOT_SHORTS) { SlotHolder(SLOT_SHORTS) }
            if (!holder.isStandby && holder.currentVideoId != null && !holder.startupConfirmed &&
                holder.terminalErrorMessage == null &&
                (holder.isPreparingNewSource || holder.awaitingRecoveryPlayback || holder.lastEmittedStatus == STATUS_LOADING)
            ) {
                telemetry.recordPlaybackCancelled(
                    slot = holder.slot,
                    videoId = holder.currentVideoId.orEmpty(),
                    playGeneration = holder.playGeneration,
                    sourceAttemptId = holder.sourceAttemptId,
                    requestedRole = holder.currentRole.name,
                    resolvedLifecycle = holder.currentManifest?.broadcastLifecycle?.name,
                    presentationType = holder.activePresentationType?.name,
                    clientUsed = holder.currentManifest?.clientUsed,
                    stage = if (holder.awaitingRecoveryPlayback) "recovery" else "startup",
                    reason = "paused_while_loading",
                )
            }
            holder.beginGeneration()
            holder.isPreparingNewSource = false
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = false
            holder.isFixedQualitySelection = false
            holder.isOfflinePlayback = false
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.preparedVideoId = null
            holder.currentTitle = null
            holder.currentAuthor = null
            holder.currentThumbnailUrl = null
            holder.currentManifest = null
            holder.lastPlayRequest = null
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
            holder.effects.release()
            holder.player?.stop()
            holder.player?.clearMediaItems()
            stopProgressTickerOnMain(holder)
            holder.currentVideoId = null
            emitIdleResetEvent(holder)
            poTokenProvider.resumeDeferredWarmup()
        }
        return true
    }

    fun pause(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        if (normalized == SLOT_MAIN) runOnMainBlocking {
            revokeRetention()
            slots[normalized]?.takeIf { it.terminalErrorMessage != null }?.let {
                it.failureDetails = it.failureDetails + ("intendedPlayback" to false)
                emitEvent(it, mapOf("type" to "recoveryCancelled"))
            }
        }
        if (normalized == SLOT_SHORTS) {
            var wasPreparing = false
            runOnMainBlocking {
                wasPreparing = slots[SLOT_SHORTS]?.isPreparingNewSource == true
            }
            if (wasPreparing) {
                return cancelPendingShortsLoadAndReset()
            }
        }
        return runActiveSlotCommandOnMain(normalized) {
            pauseSingleSlotOnMain(normalized, muteStandby = normalized == SLOT_SHORTS_NEXT)
            if (normalized == SLOT_SHORTS) {
                shortsPreloadController.cancelActivePreloads()
                mainHandler.removeCallbacks(releaseIdleStandby)
                mainHandler.postDelayed(releaseIdleStandby, 15_000L)
                pauseSingleSlotOnMain(SLOT_SHORTS_NEXT, muteStandby = true)
            }
            true
        }
    }

    private fun pauseSingleSlotOnMain(slotKey: String, muteStandby: Boolean) {
        val holder = slots[slotKey] ?: return
        holder.watchdog.cancel()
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
        if (holder.slot == SLOT_MAIN && holder.isPreparingNewSource &&
            holder.lastEmittedStatus == STATUS_LOADING) {
            emitState(holder, STATUS_LOADING, null)
        }
        stopProgressTickerOnMain(holder)
    }

    fun resume(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        return runActiveSlotCommandOnMain(normalized) { holder ->
            if (!holder.isPreparingNewSource && holder.player?.let { matchesPreparedVideo(holder, it) } != true) return@runActiveSlotCommandOnMain false
            if (normalized == SLOT_SHORTS) mainHandler.removeCallbacks(releaseIdleStandby)
            holder.pausedWhilePreparing = false
            holder.isRefreshingPausedFrame = false
            pauseOtherSlotsOnMain(activeSlot = normalized)
            if (holder.isPreparingNewSource) {
                holder.resumedWhilePreparing = true
                updateStartupWatchdog(holder)
                if (holder.slot == SLOT_MAIN) emitState(holder, STATUS_LOADING, null)
                return@runActiveSlotCommandOnMain true
            }
            val player = holder.player ?: return@runActiveSlotCommandOnMain false
            if (holder.mutedForStandby && normalized != SLOT_SHORTS_NEXT) {
                player.volume = if (holder.slot == SLOT_SHORTS) shortsVolume else 1f
                holder.mutedForStandby = false
            }
            if (player.playbackState == Player.STATE_ENDED) {
                if (isLiveSource(holder, player)) player.seekToDefaultPosition() else player.seekTo(0L)
            }
            player.play()
            updateStartupWatchdog(holder)
            startProgressTickerOnMain(holder)
            true
        }
    }

    fun stop(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        if (normalized == SLOT_SHORTS) {
            shortsPreloadController.cancelActivePreloads()
        } else if (normalized == SLOT_MAIN) {
            watchPreloadController.cancelActivePreloads()
        }
        var accepted = false
        runOnMainBlocking {
            if (normalized == SLOT_SHORTS) {
                releaseStandbyShortsPlayerOnMain()
            }
            val holder = slots[normalized] ?: return@runOnMainBlocking
            accepted = true
            if (normalized == SLOT_MAIN) {
                revokeRetention()
                emitEvent(holder, mapOf("type" to "recoveryCancelled"))
            }
            if (!holder.isStandby && holder.currentVideoId != null && !holder.startupConfirmed &&
                holder.terminalErrorMessage == null &&
                (holder.isPreparingNewSource || holder.awaitingRecoveryPlayback || holder.lastEmittedStatus == STATUS_LOADING)
            ) {
                telemetry.recordPlaybackCancelled(
                    slot = holder.slot,
                    videoId = holder.currentVideoId.orEmpty(),
                    playGeneration = holder.playGeneration,
                    sourceAttemptId = holder.sourceAttemptId,
                    requestedRole = holder.currentRole.name,
                    resolvedLifecycle = holder.currentManifest?.broadcastLifecycle?.name,
                    presentationType = holder.activePresentationType?.name,
                    clientUsed = holder.currentManifest?.clientUsed,
                    stage = if (holder.awaitingRecoveryPlayback) "recovery" else "startup",
                    reason = "stopped",
                )
            }
            holder.beginGeneration()
            holder.isPreparingNewSource = false
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            holder.isExplicitQualitySelection = false
            holder.isFixedQualitySelection = false
            holder.isOfflinePlayback = false
            holder.isRefreshingPausedFrame = false
            holder.isFirstFrameRendered = false
            holder.preparedVideoId = null
            holder.currentTitle = null
            holder.currentAuthor = null
            holder.currentThumbnailUrl = null
            holder.currentManifest = null
            holder.lastPlayRequest = null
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
            holder.player?.setPlaybackSpeed(1.0f)
            holder.player?.stop()
            holder.player?.clearMediaItems()
            stopProgressTickerOnMain(holder)
            emitState(holder, STATUS_IDLE, null)
            holder.currentVideoId = null
            poTokenProvider.resumeDeferredWarmup()
        }
        return accepted
    }

    fun cancelSeekPreview() = seekPrefetcher.cancel()

    fun previewSeek(videoId: String, generation: Long, positionMs: Long?): Boolean = runActiveSlotCommandOnMain(SLOT_MAIN) { holder ->
        if (holder.currentVideoId != videoId || holder.playGeneration != generation) return@runActiveSlotCommandOnMain false
        cancelSeekPreview()
        if (positionMs == null) return@runActiveSlotCommandOnMain true
        if (holder.currentRole != PlaybackRole.WATCH || holder.activePresentationType != PresentationType.VOD_IN_MEMORY_DASH ||
            holder.isAudioOnly || holder.isOfflinePlayback || !holder.isFirstFrameRendered || holder.awaitingRecoveryPlayback
        ) return@runActiveSlotCommandOnMain false
        val player = holder.player ?: return@runActiveSlotCommandOnMain false
        val manifest = holder.currentManifest ?: return@runActiveSlotCommandOnMain false
        val window = currentWindow(holder) ?: return@runActiveSlotCommandOnMain false
        val dash = window.manifest as? DashManifest ?: return@runActiveSlotCommandOnMain false
        if (player.playbackState != Player.STATE_READY || !window.isSeekable || window.isLive ||
            positionMs < 0L || positionMs >= window.durationMs
        ) return@runActiveSlotCommandOnMain false
        val current = player.currentPosition
        val buffered = player.bufferedPosition
        if (positionMs in sampleWindow(current, buffered) ||
            (player.isPlaying && player.isLoading && buffered - current < MIN_SEEK_PREFETCH_RESERVE_MS)
        ) return@runActiveSlotCommandOnMain false
        val videoTrack = player.videoFormat?.id ?: return@runActiveSlotCommandOnMain false
        seekPrefetcher.start(manifest, dash, videoTrack, player.audioFormat?.id, positionMs * 1_000L)
        true
    }

    private fun sampleWindow(positionMs: Long, bufferedMs: Long) =
        (positionMs - VOD_BACK_BUFFER_DURATION_MS)..bufferedMs

    fun seekTo(slot: String, positionMs: Long): Boolean = runActiveSlotCommandOnMain(normalizeSlot(slot)) { holder ->
        if (holder.slot == SLOT_MAIN) cancelSeekPreview()
        val requested = positionMs.coerceAtLeast(0L)
        if (holder.isPreparingNewSource) {
            holder.recoveryBaselineMs = null
            holder.recoveryResumePositionMs = null
            holder.pendingSeekMs = requested
            holder.lastExplicitSeekTargetMs = requested
            holder.lastPlayingProgressSampleMs = null
            holder.isRefreshingPausedFrame = false
            return@runActiveSlotCommandOnMain true
        }
        val player = holder.player ?: return@runActiveSlotCommandOnMain false
        val window = currentWindow(holder)
        if (window == null) {
            val timeline = player.currentTimeline
            val index = player.currentMediaItemIndex
            val isPlaceholder = index in 0 until timeline.windowCount &&
                timeline.getWindow(index, Timeline.Window()).isPlaceholder
            if (isPlaceholder) {
                holder.recoveryBaselineMs = null
                holder.recoveryResumePositionMs = null
                holder.pendingSeekMs = requested
                holder.lastExplicitSeekTargetMs = requested
                holder.lastPlayingProgressSampleMs = null
                holder.isRefreshingPausedFrame = false
                return@runActiveSlotCommandOnMain true
            }
            return@runActiveSlotCommandOnMain false
        }
        if (!window.isSeekable) return@runActiveSlotCommandOnMain false
        val clamped = clampVodPosition(requested, window.durationMs)
        holder.recoveryBaselineMs = null
        holder.recoveryResumePositionMs = null
        holder.lastExplicitSeekTargetMs = clamped
        holder.lastPlayingProgressSampleMs = null
        holder.isRefreshingPausedFrame = false
        holder.standbyUpstream = null
        holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
        holder.seekProbe = if (holder.slot == SLOT_MAIN && holder.startupTrackSelectionFactory.watchDash &&
            holder.isFirstFrameRendered && !holder.isAudioOnly &&
            clamped !in sampleWindow(player.currentPosition, player.bufferedPosition)
        ) SeekProbe(SystemClock.elapsedRealtime(), player.videoSize.height) else null
        player.seekTo(clamped)
        emitProgress(holder, player)
        true
    }

    fun seekToLiveEdge(slot: String): Boolean = runActiveSlotCommandOnMain(normalizeSlot(slot)) { holder ->
        val player = holder.player ?: return@runActiveSlotCommandOnMain false
        if (holder.isStandby || holder.isPreparingNewSource || player.playerError != null ||
            player.playbackState == Player.STATE_IDLE || currentWindow(holder)?.isLive != true) return@runActiveSlotCommandOnMain false
        holder.standbyUpstream = null
        holder.isRefreshingPausedFrame = false
        holder.lastExplicitSeekTargetMs = null
        holder.lastPlayingProgressSampleMs = null
        player.seekToDefaultPosition()
        emitProgress(holder, player)
        true
    }

    internal fun isTransitionPending(slot: String): Boolean = slots[slot]?.let {
        it.isPreparingNewSource || it.awaitingRecoveryPlayback || it.terminalErrorMessage != null
    } == true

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

    @JvmOverloads
    fun setQuality(slot: String, maxHeight: Int, fixedMode: Boolean = false): Boolean {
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
            if (normalized == SLOT_MAIN) {
                cancelSeekPreview()
                holder.standbyUpstream = null
            }
            holder.preferredQualityHeight = target
            holder.isExplicitQualitySelection = target > 0
            holder.isFixedQualitySelection = target > 0 && fixedMode
            holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
            holder.selectedQualityLabel = if (target > 0) "${target}p" else QUALITY_AUTO

            applyVideoQualityPreferencesOnMain(
                holder = holder,
                player = player,
                maxHeight = target,
                fixedMode = holder.isFixedQualitySelection,
                forceHighestBitrate = holder.isFixedQualitySelection,
            )
            emitTracksChanged(holder, player.currentTracks, readSelectionFromTracks = false)
            accepted = true
        }
        return accepted
    }

    fun setAudioTrack(slot: String, languageCode: String?, trackId: String?): Boolean {
        val normalized = normalizeSlot(slot)
        var accepted = false
        runOnMainBlocking {
            val holder = slots[normalized] ?: return@runOnMainBlocking
            val player = holder.player ?: return@runOnMainBlocking
            if (holder.terminalErrorMessage != null) return@runOnMainBlocking
            val tracks = player.currentTracks
            val hasAudioGroups = tracks.groups.any { it.type == C.TRACK_TYPE_AUDIO }
            if (holder.isPreparingNewSource || !hasAudioGroups) {
                val manifestStreams = holder.currentManifest?.audioStreams.orEmpty()
                val supportedInManifest = if (!trackId.isNullOrBlank()) {
                    manifestStreams.any { it.audioTrack?.id.equals(trackId, ignoreCase = true) }
                } else {
                    !languageCode.isNullOrBlank() && manifestStreams.any {
                        languageCode.equals(it.audioTrack?.languageCode, ignoreCase = true)
                    }
                }
                if (!supportedInManifest) return@runOnMainBlocking
                if (normalized == SLOT_MAIN) holder.standbyUpstream = null
                holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
                holder.requestedAudioTrackId = trackId
                holder.requestedAudioLanguage = languageCode
                holder.selectedAudioTrackId = trackId
                holder.appliedAudioOverrideKey = null
                if (!holder.isPreparingNewSource && matchesPreparedVideo(holder, player)) {
                    applyAudioTrackSelectionOnMain(holder, player, languageCode, trackId)
                }
                emitTracksChanged(holder, tracks, readSelectionFromTracks = false)
                accepted = true
                return@runOnMainBlocking
            }
            if (!matchesPreparedVideo(holder, player)) return@runOnMainBlocking
            val supported = if (!trackId.isNullOrBlank()) {
                findMatchingAudioGroup(tracks, trackId) != null
            } else {
                !languageCode.isNullOrBlank() && extractAudioTracksFromTracks(tracks).any {
                    languageCode.equals(it["languageCode"] as? String, ignoreCase = true)
                }
            }
            if (!supported) return@runOnMainBlocking
            if (normalized == SLOT_MAIN) holder.standbyUpstream = null
            holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
            holder.requestedAudioTrackId = trackId
            holder.requestedAudioLanguage = languageCode
            holder.selectedAudioTrackId = trackId
            holder.appliedAudioOverrideKey = null
            applyAudioTrackSelectionOnMain(holder, player, languageCode, trackId)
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
        loudnessGainMb: Int = 0,
    ): Map<String, Any?> {
        val key = normalizeSlot(slot)
        lateinit var status: Map<String, Any?>
        runOnMainBlocking {
            val holder = slots.getOrPut(key) { SlotHolder(key) }
            holder.effects.configure(gainsDb, bassBoostStrength, virtualizerStrength, loudnessGainMb)
            status = holder.effects.bind(holder.player?.audioSessionId ?: 0)
        }
        return status
    }

    fun setSkipSilence(slot: String, enabled: Boolean): Boolean {
        val key = normalizeSlot(slot)
        var applied = false
        runOnMainBlocking {
            val holder = slots.getOrPut(key) { SlotHolder(key) }
            holder.skipSilenceEnabled = enabled
            holder.player?.skipSilenceEnabled = enabled
            applied = true
        }
        return applied
    }

    internal fun isSkipSilenceEnabled(slot: String): Boolean {
        val key = normalizeSlot(slot)
        var enabled = false
        runOnMainBlocking {
            enabled = slots[key]?.skipSilenceEnabled == true
        }
        return enabled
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

    internal fun hasPendingLoudness(slot: String): Boolean {
        val normalized = normalizeSlot(slot)
        var pending = false
        runOnMainBlocking {
            pending = slots[normalized]?.effects?.hasPendingLoudness == true
        }
        return pending
    }

    fun getTelemetry(slot: String): Map<String, Any?> {
        return telemetry.getTelemetryMap(normalizeSlot(slot))
    }

    fun pauseWatchStandbyImmediate() {
        postOrRunOnMain {
            for (slotKey in listOf(SLOT_WATCH_NEXT, SLOT_WATCH_ALTERNATE)) {
                val holder = slots[slotKey] ?: continue
                holder.standbyUpstream?.discard()
                holder.standbyUpstream = null
                holder.beginGeneration()
                holder.isPreparingNewSource = false
                holder.isFirstFrameRendered = false
                holder.preparedVideoId = null
                holder.currentVideoId = null
                holder.currentManifest = null
                holder.returnDeadlineMs = 0L
                holder.rewoundFromMs = null
                holder.mutedForStandby = true
                holder.lastEmittedStatus = STATUS_IDLE
                stopProgressTickerOnMain(holder)
                holder.player?.let { p ->
                    p.playWhenReady = false
                    p.volume = 0f
                    p.pause()
                }
            }
        }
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
        standby.isPreparingNewSource = false
        standby.pausedWhilePreparing = false
        standby.resumedWhilePreparing = false
        standby.isExplicitQualitySelection = false
        standby.isFixedQualitySelection = false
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
            standby.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
            standby.surfaceAttachedToPlayer = null
        }
        telemetry.clearSlot(SLOT_SHORTS_NEXT)
    }

    private fun disposeSingleSlotOnMain(slotKey: String) {
        val holder = slots.remove(slotKey) ?: return
        holder.standbyUpstream?.discard()
        holder.standbyUpstream = null
        holder.beginGeneration()
        holder.isPreparingNewSource = false
        holder.pausedWhilePreparing = false
        holder.resumedWhilePreparing = false
        holder.isOfflinePlayback = false
        holder.isRefreshingPausedFrame = false
        holder.isFirstFrameRendered = false
        holder.mutedForStandby = false
        holder.preparedVideoId = null
        holder.standbyCodec = null
        holder.standbySourceProvider = null
        holder.standbyManifestCacheHit = false
        holder.standbyPoTokenPresent = false
        holder.standbyFirstByteReceived = false
        stopProgressTickerOnMain(holder)
        holder.effects.release()
        listeners.forEach { listener ->
            runCatching { listener.onSlotPlayerDisposed(slotKey) }
        }
        holder.player?.clearVideoSurface()
        holder.player?.release()
        holder.player = null
        holder.attachedSurface = null
        holder.surfaceAttachedToPlayer = null
        holder.textureId = null
        telemetry.clearSlot(slotKey)
    }

    fun releaseAll() {
        revokeRetention()
        mainHandler.removeCallbacks(releaseIdleStandby)
        cancelDeferredPoTokenRefresh()
        seekPrefetcher.cancel(synchronous = true)
        engineScope.cancel()
        shortsPreloadController.release()
        watchPreloadController.release()
        liveManifestPrefetchCache.release()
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

    internal class WatchLoadControl(private val standby: () -> Boolean) : DefaultLoadControl(
        DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE), MIN_BUFFER_MS, MAX_BUFFER_MS,
        BUFFER_FOR_PLAYBACK_MS, BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS, DEFAULT_TARGET_BUFFER_BYTES,
        true, VOD_BACK_BUFFER_DURATION_MS, !standby(),
    ) {
        private var videoSelection: StartupAdaptiveTrackSelection? = null

        override fun onTracksSelected(
            parameters: LoadControl.Parameters,
            trackGroups: TrackGroupArray,
            trackSelections: Array<out ExoTrackSelection?>,
        ) {
            super.onTracksSelected(parameters, trackGroups, trackSelections)
            videoSelection = trackSelections.firstOrNull { it is StartupAdaptiveTrackSelection }
                as? StartupAdaptiveTrackSelection
        }

        override fun shouldStartPlayback(parameters: LoadControl.Parameters): Boolean {
            if (!standby() && !parameters.rebuffering && videoSelection?.canResumeSeekEarly == true &&
                parameters.bufferedDurationUs >= SEEK_PLAYBACK_BUFFER_US * parameters.playbackSpeed
            ) return true
            return super.shouldStartPlayback(parameters)
        }

        override fun shouldContinueLoading(parameters: LoadControl.Parameters): Boolean =
            (!standby() || parameters.bufferedDurationUs < 1_000_000L) && super.shouldContinueLoading(parameters)
    }

    private fun getOrCreatePlayerOnMain(slot: String): ExoPlayer {
        val holder = slots.getOrPut(slot) { SlotHolder(slot) }
        holder.player?.let { return it }

        val loadControl = buildLoadControlForSlot(slot) { isWatchStandby(holder.slot) }

        val renderersFactory = DefaultRenderersFactory(appContext)
            .setEnableDecoderFallback(true)
            .forceEnableMediaCodecAsynchronousQueueing()

        val trackSelector = DefaultTrackSelector(appContext, holder.startupTrackSelectionFactory)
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
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setSeekParameters(SeekParameters.CLOSEST_SYNC)
            .setLooper(Looper.getMainLooper())
            .build()

        if (slot == SLOT_MAIN) player.setWakeMode(wakeMode)
        player.skipSilenceEnabled = holder.skipSilenceEnabled
        holder.player = player
        attachSurfaceIfNeededOnMain(holder, player)
        listeners.forEach { listener ->
            runCatching { listener.onSlotPlayerCreated(slot, player) }
        }
        return player
    }

    private fun installSource(
        holder: SlotHolder,
        player: ExoPlayer,
        source: MediaSource,
        startMs: Long?,
        resolved: ResolvedStreamSource? = null,
    ) {
        holder.currentManifest?.let { validateForInstall(it, checkNotNull(holder.currentVideoId), holder.isStandby) }
        holder.watchdog.resetStagePreservingSession()
        holder.initialPreparation = null
        holder.playerListener?.let(player::removeListener)
        holder.analyticsListener?.let(player::removeAnalyticsListener)
        holder.playerListener = createPlayerListener(holder, player).also(player::addListener)
        holder.analyticsListener = createAnalyticsListener(holder, player).also(player::addAnalyticsListener)
        val live = holder.currentManifest?.useLivePosition(holder.currentRole) == true ||
            (holder.activeRecoveryReason == RecoveryReason.BEHIND_LIVE_WINDOW &&
                holder.currentManifest?.broadcastLifecycle == BroadcastLifecycle.UNKNOWN)
        val explicitSeek = holder.pendingSeekMs
        val duration = holder.currentManifest?.let(::resolveDurationMs)
        val start = if (live) null else (explicitSeek ?: startMs)?.let {
            clampVodPosition(it, duration?.takeIf { d -> d > 0L })
        }
        if (explicitSeek != null) {
            (source as? MetadataUpdatingMediaSource)?.disableInitialPositionSnap()
            holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
        }
        if (live) holder.lastExplicitSeekTargetMs = null
        holder.lastPlayingProgressSampleMs = null
        holder.pendingSeekMs = null
        holder.sourceAttemptId++
        holder.seekProbe = null
        holder.windowRevision++
        holder.sourceNetworkEpoch = holder.currentManifest?.networkEpoch ?: 0L
        holder.activePresentationType = resolved?.presentationType
        holder.startupTrackSelectionFactory.watchDash = holder.currentRole == PlaybackRole.WATCH &&
            resolved?.presentationType == PresentationType.VOD_IN_MEMORY_DASH
        holder.activeCandidateId = resolved?.candidateId
        resolved?.candidateId?.let(holder.attemptedCandidateIds::add)
        holder.remainingCandidateIds = resolved?.remainingCandidateIds.orEmpty()
        holder.lastLoadResource = null
        holder.startupConfirmed = false
        holder.frameNotBeforeMs = 0L
        holder.rewindBarrier = null
        recordSourceAttempt(holder)
        holder.isPreparingNewSource = false
        holder.isInstallingSource = true
        try {
            if (start == null) player.setMediaSource(source) else player.setMediaSource(source, start)
        } finally {
            holder.isInstallingSource = false
        }
        if (!holder.isStandby && holder.awaitingRecoveryPlayback) emitEvent(holder, mapOf("type" to "timeline"))
    }

    private fun recordExtraction(holder: SlotHolder, forceRefresh: Boolean) {
        telemetry.recordExtractAttempt(holder.slot, holder.currentVideoId ?: return, holder.playGeneration,
            holder.sourceAttemptId + 1, holder.currentRole.name, forceRefresh, extractor.networkEpoch)
    }

    private fun cacheRouteFor(holder: SlotHolder): String = when {
        holder.isOfflinePlayback -> "LOCAL"
        holder.currentManifest?.shouldBypassByteCache(holder.currentRole) == true -> "BYPASS"
        holder.currentManifest != null -> "CACHE"
        else -> "UNKNOWN"
    }

    private fun recordSourceAttempt(holder: SlotHolder) {
        val manifest = holder.currentManifest
        val cacheRoute = cacheRouteFor(holder)
        val rangeRewritten = !holder.isOfflinePlayback && cacheRoute == "CACHE" &&
            holder.activePresentationType != PresentationType.LIVE_HLS &&
            holder.activePresentationType != PresentationType.LIVE_REMOTE_DASH
        telemetry.recordSourceAttempt(
            slot = holder.slot, videoId = holder.currentVideoId ?: return,
            playGeneration = holder.playGeneration, sourceAttemptId = holder.sourceAttemptId,
            requestedRole = holder.currentRole.name, resolvedLifecycle = manifest?.broadcastLifecycle?.name,
            presentationType = holder.activePresentationType?.name ?: LOCAL_SOURCE_PROVIDER,
            clientUsed = manifest?.clientUsed ?: LOCAL_CLIENT_USED, protocol = manifest?.protocol ?: LOCAL_PROTOCOL,
            sourceProvider = holder.standbySourceProvider ?: LOCAL_SOURCE_PROVIDER,
            poTokenPresent = holder.standbyPoTokenPresent, manifestCacheHit = holder.standbyManifestCacheHit,
            extractLatencyMs = manifest?.extractLatencyMs ?: 0L, attemptedClients = manifest?.attemptedClients.orEmpty(),
            networkEpoch = holder.sourceNetworkEpoch, visitorDataWaitMs = manifest?.visitorDataWaitMs,
            cacheRoute = cacheRoute, rangeRewritten = rangeRewritten,
        )
    }

    private fun clampVodPosition(positionMs: Long, durationMs: Long?): Long =
        positionMs.coerceAtLeast(0L).let { position ->
            durationMs?.takeIf { it != C.TIME_UNSET && it >= 0L }?.let { position.coerceAtMost(it) } ?: position
        }

    private fun currentWindow(holder: SlotHolder): Timeline.Window? {
        val player = holder.player ?: return null
        if (holder.isPreparingNewSource || !matchesPreparedVideo(holder, player)) return null
        val timeline: Timeline = player.currentTimeline ?: return null
        val index = player.currentMediaItemIndex
        if (index !in 0 until timeline.windowCount) return null
        return timeline.getWindow(index, Timeline.Window()).takeIf {
            !it.isPlaceholder && it.mediaItem.mediaId == holder.preparedVideoId
        }
    }

    private fun capabilities(holder: SlotHolder): Map<String, Any?> {
        val window = currentWindow(holder)
        val manifest = holder.currentManifest
        val live = window?.isLive ?: manifest?.useLivePosition(holder.currentRole)
            ?: (!holder.isOfflinePlayback && holder.currentRole == PlaybackRole.LIVE)
        val lifecycle = when {
            holder.isOfflinePlayback -> BroadcastLifecycle.VOD
            window == null -> manifest?.broadcastLifecycle ?: BroadcastLifecycle.UNKNOWN
            live -> BroadcastLifecycle.LIVE_ACTIVE
            manifest?.isLiveContent == true || manifest?.broadcastLifecycle == BroadcastLifecycle.LIVE_ARCHIVED -> BroadcastLifecycle.LIVE_ARCHIVED
            else -> BroadcastLifecycle.VOD
        }
        val duration = if (window != null) window.durationMs.takeIf { it != C.TIME_UNSET && it >= 0L }
            else manifest?.let(::resolveDurationMs)?.takeIf { it > 0L }
        return mapOf(
            "slot" to holder.slot, "requestedRole" to holder.currentRole.name, "resolvedLifecycle" to lifecycle.name,
            "isLive" to live, "isDynamic" to (window?.isDynamic ?: live), "isSeekable" to (window?.isSeekable ?: false),
            "isLiveDvrEnabled" to (manifest?.isLiveDvrEnabled ?: false),
            "durationKnown" to (duration != null), "durationMs" to (duration ?: 0L),
            "liveOffsetMs" to (if (window?.isLive == true) holder.player?.currentLiveOffset?.takeUnless { it == C.TIME_UNSET } else null),
            "defaultPositionMs" to window?.defaultPositionMs?.takeUnless { it == C.TIME_UNSET },
            "startupConfirmed" to holder.startupConfirmed,
            "replacingSource" to (holder.isPreparingNewSource || holder.awaitingRecoveryPlayback || holder.isInstallingSource),
            "windowRevision" to holder.windowRevision, "sourceAttemptId" to holder.sourceAttemptId,
            "surfaceEpoch" to holder.surfaceEpoch, "isFirstFrameRendered" to holder.isFirstFrameRendered,
        )
    }

    private fun isLiveSource(holder: SlotHolder, player: ExoPlayer?): Boolean {
        currentWindow(holder)?.let { return it.isLive }
        val manifest = holder.currentManifest ?: return false
        return manifest.useLivePosition(holder.currentRole) ||
            (manifest.broadcastLifecycle != BroadcastLifecycle.LIVE_ARCHIVED && !manifest.isUnavailable &&
                player?.isCurrentMediaItemLive == true)
    }

    private fun canConfirmBackgroundWithoutSurface(holder: SlotHolder, player: ExoPlayer): Boolean =
        holder.slot == SLOT_MAIN &&
            !watchForeground &&
            isBackgroundPlaybackEnabled() &&
            holder.attachedSurface?.isValid != true &&
            !holder.isAudioOnly &&
            player.playbackState == Player.STATE_READY &&
            player.playWhenReady

    private fun preparePlayerWithPlayWhenReady(player: ExoPlayer, desiredPlayWhenReady: Boolean) {
        if (!desiredPlayWhenReady) {
            if (player.playWhenReady) {
                player.playWhenReady = false
            }
            player.prepare()
            return
        }
        val wasPlayWhenReady = player.playWhenReady
        player.prepare()
        if (!wasPlayWhenReady && !player.playWhenReady) {
            player.playWhenReady = true
        }
    }

    private fun confirmRecoveryIfPlaying(holder: SlotHolder, player: ExoPlayer) {
        val backgroundReadyNoSurface = canConfirmBackgroundWithoutSurface(holder, player)
        if (!player.isPlaying || holder.isPreparingNewSource || holder.terminalErrorMessage != null ||
            holder.isStandby || (!holder.isAudioOnly && !holder.isFirstFrameRendered && !backgroundReadyNoSurface) ||
            !matchesPreparedVideo(holder, player) || (holder.awaitingRecoveryPlayback && !holder.recoveryPlaying)
        ) return
        holder.startupConfirmed = true
        holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
        holder.watchdog.cancel()
        if (!holder.awaitingRecoveryPlayback) return
        val reason = holder.activeRecoveryReason ?: return
        holder.awaitingRecoveryPlayback = false
        holder.recoveryPlaying = false
        if (holder.attemptedClientsForFailure.isNotEmpty()) telemetry.markRecovered403(holder.slot)
        telemetry.recordRecoveryConfirmed(holder.slot, holder.currentVideoId.orEmpty(), holder.playGeneration,
            holder.sourceAttemptId, reason.name, holder.currentManifest?.clientUsed, holder.activePresentationType?.name)
        holder.activeRecoveryReason = null
        holder.attemptedClientsForFailure.clear()
        holder.refreshAttempted = false
        holder.refreshAttempts = 0
        holder.refreshExhausted = false
        holder.recoveryResumePositionMs = null
        holder.behindLiveRecoveryAttempts = 0
    }

    private fun terminalError(
        holder: SlotHolder,
        stage: String,
        failure: Throwable,
        original: PlaybackException? = failure as? PlaybackException,
        manifest: EngineStreamManifest? = holder.currentManifest,
    ) {
        if (holder.terminalErrorMessage != null) return
        if (holder.slot == SLOT_MAIN) cancelSeekPreview()
        holder.failureDetails = playbackFailureDetails(failure, stage) + mapOf(
            "playGeneration" to holder.playGeneration,
            "sourceAttemptId" to holder.sourceAttemptId,
            "intendedPlayback" to playbackIntent(holder),
        )
        holder.watchdog.cancel()
        holder.initialPreparation = null
        holder.isPreparingNewSource = false
        holder.pausedWhilePreparing = false
        holder.resumedWhilePreparing = false
        holder.awaitingRecoveryPlayback = false
        val extraction = failure as? InnerTubeException
        val code = extraction?.accessErrorCode ?: extraction?.playabilityLifecycle?.name ?: extraction?.playabilityStatus
            ?: original?.errorCodeName ?: if (failure is StartupTimeout) "STARTUP_STALLED" else stage
        holder.terminalErrorCode = code
        val httpStatus = holder.failureDetails["terminalHttpStatus"] as? Int
        holder.initialFailureHttpStatus = if (original !== failure) {
            KtuberLoadErrorHandlingPolicy.extractHttpStatusCode(original)
        } else null

        telemetry.recordTerminalError(
            holder.slot, holder.currentVideoId.orEmpty(), holder.playGeneration, holder.sourceAttemptId,
            holder.currentRole.name, extraction?.playabilityLifecycle?.name ?: manifest?.broadcastLifecycle?.name,
            holder.activePresentationType?.name, extraction?.attemptedClients?.lastOrNull() ?: manifest?.clientUsed,
            if (holder.isOfflinePlayback) LOCAL_TRANSPORT else httpEngine.activeTransport,
            stage, holder.lastLoadResource, httpStatus, original?.errorCodeName,
            extraction?.playabilityStatus, extraction?.attemptedClients.orEmpty(), terminalCode = code,
            cacheRoute = cacheRouteFor(holder),
        )
        Log.e(TAG, "Playback failed on ${holder.slot}: $stage ($code)")
        val message = when {
            failure is SocketTimeoutException && original != null -> "$code: refresh timed out"
            httpStatus != null -> "$code: HTTP $httpStatus"
            else -> code
        }
        if (holder.isStandby) {
            holder.terminalErrorMessage = message
            holder.lastEmittedStatus = STATUS_ERROR
        } else {
            emitState(holder, STATUS_ERROR, message)
            retained?.takeIf { it.holder === holder }?.let { lease ->
                val revision = extractor.validatedRecoveryRevision ?: return@let
                if (revision <= holder.dispatchRecoveryRevision) return@let
                val generation = holder.playGeneration
                mainHandler.post {
                    if (retained === lease && generation == holder.playGeneration) onValidatedNetwork(revision)
                }
            }
        }
        poTokenProvider.resumeDeferredWarmup()
    }

    private fun createPlayerListener(holder: SlotHolder, player: ExoPlayer): Player.Listener {
        return object : Player.Listener {
            private fun isActivePlaybackSession() = holder.playerListener === this && !holder.isPreparingNewSource &&
                holder.terminalErrorMessage == null && matchesPreparedVideo(holder, player)

            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int,
            ) {
                if (isActivePlaybackSession()) {
                    if (holder.slot == SLOT_MAIN) cancelSeekPreview()
                    holder.lastPlayingProgressSampleMs = null
                    telemetry.markDiscontinuity(holder.slot)
                }
            }

            override fun onTimelineChanged(timeline: Timeline, reason: Int) {
                if (!isActivePlaybackSession()) return
                holder.windowRevision++
                holder.lastPlayingProgressSampleMs = null
                val pendingSeek = holder.pendingSeekMs
                if (pendingSeek != null) {
                    val window = currentWindow(holder)
                    if (window != null) {
                        holder.pendingSeekMs = null
                        if (window.isSeekable) {
                            val clamped = clampVodPosition(pendingSeek, window.durationMs)
                            holder.lastExplicitSeekTargetMs = clamped
                            holder.standbyUpstream = null
                            holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
                            player.seekTo(clamped)
                            emitProgress(holder, player)
                        }
                    }
                }
                if (!holder.isStandby) {
                    emitEvent(
                        holder,
                        mapOf(
                            "type" to "timeline",
                            "positionMs" to player.currentPosition.coerceAtLeast(0L),
                            "bufferedPositionMs" to player.bufferedPosition.coerceAtLeast(0L),
                        ),
                    )
                }
                updateStartupWatchdog(holder)
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (holder.playerListener !== this || player.playWhenReady != playWhenReady ||
                    !matchesPreparedVideo(holder, player) || holder.terminalErrorMessage != null) return
                if (!playWhenReady && reason != Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) {
                    Log.w(
                        TAG,
                        "Playback playWhenReady cleared on ${holder.slot}: videoId=${holder.currentVideoId} " +
                            "gen=${holder.playGeneration} attempt=${holder.sourceAttemptId} " +
                            "reason=$reason state=${player.playbackState} posMs=${player.currentPosition} " +
                            "bufMs=${player.bufferedPosition} recovering=${holder.awaitingRecoveryPlayback}",
                    )
                }
                if (holder.isPreparingNewSource && holder.awaitingRecoveryPlayback) {
                    holder.pausedWhilePreparing = !playWhenReady
                    holder.resumedWhilePreparing = playWhenReady
                }
                updateStartupWatchdog(holder)
                if (holder.slot == SLOT_MAIN &&
                    (holder.isPreparingNewSource && holder.awaitingRecoveryPlayback ||
                        isActivePlaybackSession() && player.playbackState == Player.STATE_BUFFERING &&
                        !holder.isRefreshingPausedFrame)) {
                    emitState(holder, STATUS_LOADING, null)
                } else if (isActivePlaybackSession() && !holder.isStandby &&
                    !holder.isRefreshingPausedFrame && player.playbackState == Player.STATE_READY) {
                    emitDerivedState(holder, player)
                }
            }

            override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
                if (!isActivePlaybackSession() || holder.isStandby) return
                if (playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE) {
                    Log.w(
                        TAG,
                        "Playback suppressed on ${holder.slot}: videoId=${holder.currentVideoId} " +
                            "gen=${holder.playGeneration} attempt=${holder.sourceAttemptId} " +
                            "suppression=$playbackSuppressionReason state=${player.playbackState} " +
                            "posMs=${player.currentPosition} bufMs=${player.bufferedPosition}",
                    )
                }
                updateStartupWatchdog(holder)
                if (!holder.isRefreshingPausedFrame && player.playbackState == Player.STATE_READY) {
                    emitDerivedState(holder, player)
                }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (!isActivePlaybackSession() || playbackState != player.playbackState) return
                if (holder.slot == SLOT_MAIN && playbackState != Player.STATE_BUFFERING) {
                    retained?.grace?.let(mainHandler::removeCallbacks)
                }
                updateStartupWatchdog(holder)
                if (playbackState != Player.STATE_READY) {
                    if (holder.slot == SLOT_MAIN) cancelSeekPreview()
                    holder.lastPlayingProgressSampleMs = null
                }
                if (playbackState == Player.STATE_READY) holder.tracksDiscovered = true
                if (holder.isStandby) {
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
                if (!isActivePlaybackSession() || isPlaying != player.isPlaying) return
                if (holder.isStandby) {
                    if (isPlaying) {
                        player.pause()
                        player.volume = 0f
                        holder.mutedForStandby = true
                        stopProgressTickerOnMain(holder)
                    }
                    return
                }
                if (!isPlaying) holder.lastPlayingProgressSampleMs = null
                if (holder.awaitingRecoveryPlayback) holder.recoveryPlaying = isPlaying
                if (isPlaying) {
                    if (holder.slot == SLOT_MAIN) telemetry.markPlaying(holder.slot, holder.currentVideoId)
                    confirmRecoveryIfPlaying(holder, player)
                    holder.isRefreshingPausedFrame = false
                }
                updateStartupWatchdog(holder)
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
                if (!isActivePlaybackSession()) return
                holder.isRefreshingPausedFrame = false
                stopProgressTickerOnMain(holder)
                holder.watchdog.resetStagePreservingSession()
                val behind = error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW
                val rejected = KtuberLoadErrorHandlingPolicy.isExpiredUrl(error)
                if (!behind && (rejected || error.cause is IOException ||
                        error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)) {
                    holder.currentManifest?.let { extractor.invalidateManifest(it, holder.currentRole) }
                }
                if (!holder.isStandby) {
                    listeners.forEach { it.onPlaybackActiveChanged(holder.slot, false) }
                    if (!isActivePlaybackSession()) return
                    if (!holder.isOfflinePlayback && holder.currentManifest != null && holder.lastPlayRequest != null &&
                        error.causeChain().none { it is InnerTubeException || it is CancellationException }) {
                        when {
                            behind && isLiveSource(holder, player) -> {
                                recoverLiveWindowOnMain(holder, player, error)
                                return
                            }
                            rejected && isSourceRejection(error) && canRetryClientRefresh(holder) -> {
                                recoverExpiredUrlOnMain(holder, player, error)
                                return
                            }
                            rejected && isSourceRejection(error) && canFailOverToHlsOnRejection(holder) -> {
                                replaceSourceOnMain(
                                    holder, player, RecoveryReason.HTTP_403_410, error,
                                    refresh = false, hlsOnlyFallback = true,
                                )
                                return
                            }
                            !rejected && isPresentationFailure(holder, error) &&
                                (excludeFailedDecoder(holder, player, error) || canFailOver(holder)) -> {
                                replaceSourceOnMain(holder, player, RecoveryReason.PRESENTATION_FAILOVER, error, refresh = false)
                                return
                            }
                        }
                    }
                }
                terminalError(holder, if (behind) "behind_live_window" else "playback", error)
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (!isActivePlaybackSession()) return
                if (videoSize.width > 0 && videoSize.height > 0) {
                    holder.lastVideoWidth = videoSize.width
                    holder.lastVideoHeight = videoSize.height
                    listeners.forEach { listener ->
                        listener.onVideoSizeChanged(holder.slot, videoSize.width, videoSize.height)
                    }
                    if (!holder.isStandby) {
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
                if (!isActivePlaybackSession()) return
                if (holder.slot == SLOT_MAIN) cancelSeekPreview()

                holder.tracksDiscovered = true
                updateStartupWatchdog(holder)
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

                if (holder.isStandby) {
                    syncSelectedAudioTrackIdFromTracks(holder, tracks)
                    return
                }

                emitTracksChanged(holder, tracks, readSelectionFromTracks = true)
            }

            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                if (isActivePlaybackSession() && !holder.isStandby) rebindEffects(holder, audioSessionId)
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
        val epoch = holder.surfaceEpoch
        return object : AnalyticsListener {
            private fun isActiveAnalyticsEvent(event: AnalyticsListener.EventTime): Boolean {
                if (holder.analyticsListener !== this || holder.isPreparingNewSource ||
                    holder.terminalErrorMessage != null || !matchesPreparedVideo(holder, player)
                ) return false
                val timeline = event.timeline
                val actual = player.currentTimeline
                val index = player.currentMediaItemIndex
                if (event.windowIndex !in 0 until timeline.windowCount || index !in 0 until actual.windowCount) return false
                val window = timeline.getWindow(event.windowIndex, Timeline.Window())
                return window.mediaItem.mediaId == holder.preparedVideoId &&
                    window.uid == actual.getWindow(index, Timeline.Window()).uid
            }

            override fun onLoadError(
                eventTime: AnalyticsListener.EventTime,
                loadEventInfo: LoadEventInfo,
                mediaLoadData: MediaLoadData,
                error: IOException,
                wasCanceled: Boolean,
            ) {
                if (!isActiveAnalyticsEvent(eventTime)) return
                val resource = when (mediaLoadData.dataType) {
                    C.DATA_TYPE_MANIFEST -> "manifest"
                    C.DATA_TYPE_MEDIA_INITIALIZATION -> "media_init"
                    C.DATA_TYPE_DRM -> "drm_key"
                    C.DATA_TYPE_MEDIA, C.DATA_TYPE_MEDIA_PROGRESSIVE_LIVE -> when (mediaLoadData.trackType) {
                        C.TRACK_TYPE_VIDEO -> "video"
                        C.TRACK_TYPE_AUDIO -> "audio"
                        else -> "media"
                    }
                    else -> "other"
                }
                holder.lastLoadResource = resource
                val manifest = holder.currentManifest
                val isMediaSegment = mediaLoadData.dataType == C.DATA_TYPE_MEDIA ||
                    mediaLoadData.dataType == C.DATA_TYPE_MEDIA_INITIALIZATION
                val isVideoplaybackPath = loadEventInfo.uri.path?.contains("/videoplayback") == true
                val loadCacheRoute = when {
                    holder.isOfflinePlayback -> "LOCAL"
                    mediaLoadData.dataType == C.DATA_TYPE_MANIFEST || mediaLoadData.dataType == C.DATA_TYPE_DRM -> "BYPASS"
                    manifest?.shouldBypassByteCache(holder.currentRole) == true -> "BYPASS"
                    else -> "CACHE"
                }
                val rangeRewritten = !holder.isOfflinePlayback && isMediaSegment && isVideoplaybackPath &&
                    loadCacheRoute != "LOCAL" && manifest?.shouldBypassByteCache(holder.currentRole) != true
                telemetry.recordLoadFailure(
                    holder.slot, holder.currentVideoId.orEmpty(), holder.playGeneration, holder.sourceAttemptId,
                    holder.currentRole.name, manifest?.broadcastLifecycle?.name, holder.activePresentationType?.name,
                    manifest?.clientUsed, if (holder.isOfflinePlayback) LOCAL_TRANSPORT else httpEngine.activeTransport,
                    resource, KtuberLoadErrorHandlingPolicy.extractHttpStatusCode(error), error.javaClass.simpleName,
                    wasCanceled, if (wasCanceled) "fatal_or_canceled" else "retrying",
                    cacheRoute = loadCacheRoute, rangeRewritten = rangeRewritten,
                )
                if (!wasCanceled) {
                    if (holder.isStandby) holder.standbyRetryCount++ else telemetry.markRetry(holder.slot)
                }
            }

            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                elapsedRealtimeMs: Long,
                initializationDurationMs: Long,
            ) {
                if (!isActiveAnalyticsEvent(eventTime)) return
                if ((holder.isStandby || holder.slot == SLOT_SHORTS) && holder.standbyCodec == null) {
                    holder.standbyCodec = decoderName
                    holder.standbyDecoderInitDurationMs = initializationDurationMs
                }
                if (holder.isStandby) return
                telemetry.markDecoderInit(holder.slot, decoderName, initializationDurationMs)
            }

            override fun onVideoInputFormatChanged(
                eventTime: AnalyticsListener.EventTime,
                format: Format,
                decoderReuseEvaluation: DecoderReuseEvaluation?,
            ) {
                if (holder.isFirstFrameRendered || !isActiveAnalyticsEvent(eventTime)) return
                if ((holder.isStandby || holder.slot == SLOT_SHORTS) && holder.standbyVideoFormat == null) {
                    holder.standbyVideoFormat = format
                }
                if (!holder.isStandby) recordInitialVideoFormat(holder, player, format)
            }

            override fun onRenderedFirstFrame(
                eventTime: AnalyticsListener.EventTime,
                output: Any,
                renderTimeMs: Long,
            ) {
                if (!isActiveAnalyticsEvent(eventTime)) return
                if (epoch != holder.surfaceEpoch || output !== holder.attachedSurface ||
                    output !== holder.surfaceAttachedToPlayer || holder.attachedSurface?.isValid != true) return
                if (holder.rewindBarrier != null ||
                    (holder.frameNotBeforeMs != 0L && renderTimeMs < holder.frameNotBeforeMs)
                ) return
                val newlyReady = !holder.isFirstFrameRendered
                holder.isFirstFrameRendered = true
                holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint()
                scheduleDeferredPoTokenRefresh()
                confirmRecoveryIfPlaying(holder, player)
                val width = holder.lastVideoWidth.takeIf { it > 0 }
                    ?: player.videoSize.width.coerceAtLeast(0)
                val height = holder.lastVideoHeight.takeIf { it > 0 }
                    ?: player.videoSize.height.coerceAtLeast(0)

                if (isWatchStandby(holder.slot)) {
                    holder.currentVideoId?.let(watchPreloadController::markFrameReady)
                    holder.textureId?.let {
                        emitEvent(holder, mapOf("type" to "standbyTexture", "textureId" to it))
                    }
                    return
                }
                if (holder.slot == SLOT_SHORTS_NEXT) {
                    holder.currentVideoId?.let(shortsPreloadController::markFrameReady)
                    val standbyEvent = linkedMapOf<String, Any?>(
                        "type" to "firstFrame",
                        "width" to width,
                        "height" to height,
                    )
                    holder.textureId?.let { standbyEvent["textureId"] = it }
                    emitEvent(holder, standbyEvent)
                    return
                }

                holder.seekProbe?.let { probe ->
                    if (renderTimeMs >= probe.startedMs) {
                        holder.seekProbe = null
                        Log.i("KTUBER_SEEK", "generation=${holder.playGeneration} " +
                            "seekToFrameMs=${renderTimeMs - probe.startedMs} " +
                            "fromHeight=${probe.height} toHeight=$height")
                    }
                }
                recordInitialVideoFormat(holder, player, player.videoFormat)
                telemetry.markInitialVideoFormat(holder.slot, itag = null, height = height.takeIf { it > 0 })
                val snapshot = telemetry.markFirstFrameRendered(holder.slot)
                if (!newlyReady && snapshot == null) return
                val activeEvent = linkedMapOf<String, Any?>(
                    "type" to "firstFrame",
                    "width" to width,
                    "height" to height,
                )
                snapshot?.let { activeEvent["telemetry"] = it.toMap() }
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
        return slots[holder.slot] === holder && holder.player === player &&
            holder.currentVideoId == preparedId && player.currentMediaItem?.mediaId == preparedId
    }

    internal fun createSabrMediaSourceFactory(
        role: PlaybackRole = PlaybackRole.WATCH,
        deviceProfile: HardwareCodecProfile? = null,
    ): SabrMediaSourceFactory {
        return SabrMediaSourceFactory { _, manifest, _ ->
            if (!sabrCircuitBreaker.isAllowed()) return@SabrMediaSourceFactory null
            val profileKey = com.ktuber.mediaengine.extractor.ClientConfigStore.resolveClientName(manifest.clientUsed)
            val profile = extractor.getClientConfigStore().getProfile(profileKey)
            if (!profile.supportsSabr) return@SabrMediaSourceFactory null

            val codecProfile = deviceProfile ?: codecSelector.getProfile()
            val eligibleVideos = InMemoryDashBuilder.filterEligibleVideoStreams(manifest.videoStreams, codecProfile)
                .ifEmpty { manifest.videoStreams }
            val videoFormats = codecSelector.selectAndRankVideoStreams(eligibleVideos, profile = codecProfile)
            val audioFormats = manifest.audioStreams.filter { !it.isDrc }.ifEmpty { manifest.audioStreams }
            if (videoFormats.isEmpty() || audioFormats.isEmpty()) return@SabrMediaSourceFactory null

            val cache = SabrSegmentCache(videoId = manifest.videoId, diskCache = simpleCache)
            cache.restoreFromDisk((videoFormats + audioFormats).map(SabrSessionCoordinator::toFormatId))
            val coordinator = SabrSessionCoordinator(
                initialManifest = manifest,
                clientProfile = profile,
                segmentCache = cache,
                callbacks = object : SabrSessionCallbacks {
                    override fun onReloadPlayerResponse(reloadToken: String?): EngineStreamManifest? {
                        return runCatching {
                            kotlinx.coroutines.runBlocking {
                                extractor.getManifest(manifest.videoId, role, forceRefresh = true)
                            }
                        }.getOrNull()
                    }

                    override fun onMintPoToken(visitorData: String?): ByteArray? {
                        val cached = poTokenProvider.getCachedToken()
                        if (cached != null && (visitorData == null || cached.visitorData == visitorData)) {
                            val decoded = com.ktuber.mediaengine.potoken.BotGuardChallengeParser.decodeBase64Flexible(cached.poToken)
                            if (decoded != null && decoded.isNotEmpty()) {
                                return decoded
                            }
                        }
                        poTokenProvider.refreshIfNeededAsync()
                        return null
                    }

                    override fun onStatsUpdated(stats: com.ktuber.mediaengine.sabr.session.SabrSessionStats) {
                        telemetry.markSabrMetrics(
                            videoId = manifest.videoId,
                            requests = stats.requests,
                            redirects = stats.redirects,
                            reloads = stats.reloads,
                            backoffMs = stats.totalBackoffMs,
                            spsStatus = stats.lastSpsStatus.takeIf { it != 0 },
                        )
                    }
                },
            )
            val transport = object : SabrHttpPostTransport {
                override fun post(
                    url: String,
                    body: ByteArray,
                    shouldCancel: () -> Boolean,
                ): ByteArray {
                    return postStream(url, body, shouldCancel) { it.readBytes() }
                }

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
                    ) { statusCode, inputStream, abortCall ->
                        onAbortHandle(abortCall)
                        if (statusCode !in 200..299) {
                            throw java.io.IOException("SABR HTTP $statusCode for ${manifest.videoId}")
                        }
                        onStream(inputStream)
                    }
                }
            }
            SabrMediaSource(
                manifest = manifest,
                coordinator = coordinator,
                transport = transport,
                videoFormats = videoFormats,
                audioFormats = audioFormats,
                onFatalError = { sabrCircuitBreaker.recordFallback() },
            )
        }
    }

    private fun buildStreamSourceResolver(
        preferredHeight: Int,
        preferVietnameseAudio: Boolean,
        role: PlaybackRole = PlaybackRole.WATCH,
        deviceProfile: HardwareCodecProfile? = null,
    ): StreamSourceResolver {
        val resolvedSabrProvider = if (role == PlaybackRole.WATCH && deviceProfile == null) {
            sabrProvider
        } else {
            SabrStreamSourceProvider(
                enabled = false,
                enabledProvider = {
                    sabrProvider.enabled ||
                        runCatching { extractor.getClientConfigStore() }.getOrNull()?.sabrEnabled == true
                },
                sabrMediaSourceFactory = createSabrMediaSourceFactory(role = role, deviceProfile = deviceProfile),
            )
        }
        return StreamSourceResolver(
            providers = listOf(
                resolvedSabrProvider,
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

    private fun Throwable.causeChain() = generateSequence(this) { it.cause }.take(8)

    private fun isSourceRejection(error: PlaybackException): Boolean = when (error.errorCode) {
        PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS, PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
        PlaybackException.ERROR_CODE_UNSPECIFIED -> true
        else -> false
    }

    private fun canRetryClientRefresh(holder: SlotHolder): Boolean =
        !holder.refreshExhausted && holder.refreshAttempts < MAX_403_REFRESH_ATTEMPTS

    private fun canFailOverToHlsOnRejection(holder: SlotHolder): Boolean =
        holder.presentationFailoverAttempts < MAX_PRESENTATION_FAILOVERS &&
            VOD_HLS_CANDIDATE_ID in holder.remainingCandidateIds &&
            VOD_HLS_CANDIDATE_ID !in holder.attemptedCandidateIds &&
            !holder.currentManifest?.hlsManifestUrl.isNullOrBlank()

    private fun canFailOver(holder: SlotHolder): Boolean =
        holder.presentationFailoverAttempts < MAX_PRESENTATION_FAILOVERS &&
            holder.remainingCandidateIds.any { it !in holder.attemptedCandidateIds }

    private fun excludeFailedDecoder(holder: SlotHolder, player: ExoPlayer, error: PlaybackException): Boolean {
        if (holder.presentationFailoverAttempts >= MAX_PRESENTATION_FAILOVERS ||
            (error.errorCode != PlaybackException.ERROR_CODE_DECODER_INIT_FAILED &&
                error.errorCode != PlaybackException.ERROR_CODE_DECODING_FAILED)) return false
        val manifest = holder.currentManifest ?: return false
        val failed = (error as? androidx.media3.exoplayer.ExoPlaybackException)?.rendererFormat?.sampleMimeType
            ?: player.videoFormat?.sampleMimeType ?: holder.standbyVideoFormat?.sampleMimeType
            ?: codecSelector.preferredVideoMimeTypesForStreams(manifest.videoStreams, holder.preferredQualityHeight,
                codecSelector.getCachedProfileOrFallback()).firstOrNull { mime ->
                manifest.videoStreams.any { MimeTypes.getVideoMediaMimeType(it.codecs) == mime }
            } ?: return false
        if (!MimeTypes.isVideo(failed)) return false
        holder.failedVideoMimes.add(failed)
        return (manifest.videoStreams + manifest.progressiveStreams).any { stream ->
            MimeTypes.getVideoMediaMimeType(stream.codecs)?.let { it !in holder.failedVideoMimes } == true
        }
    }

    private fun isPresentationFailure(holder: SlotHolder, error: PlaybackException): Boolean {
        val http = KtuberLoadErrorHandlingPolicy.extractHttpStatusCode(error)
        val hls = holder.activePresentationType == PresentationType.LIVE_HLS ||
            holder.activePresentationType == PresentationType.VOD_HLS
        if (http != null) return hls && http == 404 && isSourceRejection(error)
        if (error.causeChain().any { it is InterruptedIOException || it is SocketException || it is UnknownHostException }) {
            return false
        }
        return when (error.errorCode) {
            PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED,
            PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED,
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
            PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE,
            PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE,
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
            PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES -> true
            PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND -> hls
            PlaybackException.ERROR_CODE_IO_UNSPECIFIED -> hls || holder.lastLoadResource == "media_init" ||
                holder.activePresentationType == PresentationType.VOD_IN_MEMORY_DASH
            else -> false
        }
    }

    private fun beginRecovery(holder: SlotHolder, player: ExoPlayer, reason: RecoveryReason, error: PlaybackException?) {
        if (holder.slot == SLOT_MAIN) cancelSeekPreview()
        if (holder.startupConfirmed) holder.watchdog.cancel() else holder.watchdog.resetStagePreservingSession()
        stopProgressTickerOnMain(holder)
        holder.awaitingRecoveryPlayback = true
        holder.activeRecoveryReason = reason
        holder.recoveryPlaying = false
        holder.startupConfirmed = false
        holder.isPreparingNewSource = true
        holder.isFirstFrameRendered = false
        holder.lastPlayingProgressSampleMs = null
        holder.pausedWhilePreparing = !player.playWhenReady
        holder.resumedWhilePreparing = false
        val manifest = holder.currentManifest
        telemetry.markDiscontinuity(holder.slot)
        telemetry.markRetry(holder.slot)
        telemetry.recordRecoveryAttempt(
            holder.slot, holder.currentVideoId.orEmpty(), holder.playGeneration, holder.sourceAttemptId,
            holder.currentRole.name, manifest?.broadcastLifecycle?.name, holder.activePresentationType?.name,
            manifest?.clientUsed, reason.name, KtuberLoadErrorHandlingPolicy.extractHttpStatusCode(error),
            error?.errorCodeName,
        )
        emitState(holder, STATUS_LOADING, null)
    }

    private fun recoverLiveWindowOnMain(holder: SlotHolder, player: ExoPlayer, error: PlaybackException) {
        if (holder.behindLiveRecoveryAttempts == 0) {
            holder.behindLiveRecoveryAttempts++
            val generation = holder.playGeneration
            val attempt = holder.sourceAttemptId
            beginRecovery(holder, player, RecoveryReason.BEHIND_LIVE_WINDOW, error)
            if (holder.playGeneration != generation || holder.sourceAttemptId != attempt ||
                !matchesPreparedVideo(holder, player)) return
            holder.pendingSeekMs = null
            holder.lastExplicitSeekTargetMs = null
            holder.lastPlayingProgressSampleMs = null
            fenceQueuedFrames(holder, player)
            holder.isPreparingNewSource = false
            val resume = !holder.pausedWhilePreparing
            holder.pausedWhilePreparing = false
            holder.resumedWhilePreparing = false
            try {
                if (!resume && player.playWhenReady) {
                    player.playWhenReady = false
                }
                val wasPlayWhenReady = player.playWhenReady
                player.seekToDefaultPosition()
                player.prepare()
                if (resume && !wasPlayWhenReady && !player.playWhenReady) {
                    player.playWhenReady = true
                }
                updateStartupWatchdog(holder)
                return
            } catch (_: IllegalStateException) {
                if (holder.playGeneration != generation || !matchesPreparedVideo(holder, player)) return
            }
        }
        if (holder.behindLiveRecoveryAttempts == 1 && !holder.refreshAttempted) {
            holder.behindLiveRecoveryAttempts++
            replaceSourceOnMain(holder, player, RecoveryReason.BEHIND_LIVE_WINDOW, error, refresh = true)
        } else terminalError(holder, "behind_live_window", error)
    }

    private fun recoverExpiredUrlOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        originalError: PlaybackException,
    ) {
        val manifest = holder.currentManifest
        if (manifest != null) {
            holder.attemptedClientsForFailure += manifest.clientUsed
            if (KtuberLoadErrorHandlingPolicy.extractHttpStatusCode(originalError) == 403) {
                extractor.recordClientMediaRejection(manifest.clientUsed, manifest.visitorDataUsed)
            }
        }
        replaceSourceOnMain(holder, player, RecoveryReason.HTTP_403_410, originalError, refresh = true)
    }

    private fun replaceSourceOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        reason: RecoveryReason,
        originalError: PlaybackException?,
        refresh: Boolean,
        hlsOnlyFallback: Boolean = false,
    ) {
        val videoId = holder.currentVideoId ?: return
        val request = holder.lastPlayRequest ?: return
        val previous = holder.currentManifest ?: return
        val slot = holder.slot
        val role = holder.currentRole
        val generation = holder.playGeneration
        val failedAttempt = holder.sourceAttemptId
        val previousEpoch = holder.sourceNetworkEpoch
        val previousCandidate = holder.activeCandidateId
        val previousPresentation = holder.activePresentationType
        val excluded = holder.attemptedCandidateIds.toSet()
        val alternatives = holder.remainingCandidateIds
        val rejectedClients = holder.attemptedClientsForFailure.toSet()
        val failedMimes = holder.failedVideoMimes.toSet()
        val preferredQualityHeight = holder.preferredQualityHeight
        val preferVietnameseAudio = holder.preferVietnameseAudio
        val liveSource = isLiveSource(holder, player)
        val observedPos = if (liveSource) 0L else player.currentPosition.coerceAtLeast(0L)
        val resumePos = if (liveSource) {
            0L
        } else {
            val candidate = if (holder.awaitingRecoveryPlayback) {
                maxOf(observedPos, holder.recoveryResumePositionMs ?: 0L)
            } else {
                observedPos
            }
            holder.recoveryResumePositionMs = candidate.takeIf { it > 0L }
            candidate
        }
        if (refresh) {
            holder.refreshAttempted = true
            if (reason == RecoveryReason.HTTP_403_410) holder.refreshAttempts++
        } else {
            holder.presentationFailoverAttempts++
        }
        holder.standbyUpstream = null
        beginRecovery(holder, player, reason, originalError)
        if (holder.playGeneration != generation || !matchesPreparedVideo(holder, player)) return
        if (reason == RecoveryReason.STARTUP_STALL) {
            player.stop()
            listeners.forEach { it.onPlaybackActiveChanged(slot, false) }
            if (holder.playGeneration != generation || !matchesPreparedVideo(holder, player)) return
        }
        if (refresh) recordExtraction(holder, forceRefresh = true)
        holder.recoveryJob?.cancel()
        holder.recoveryJob = engineScope.launch(start = CoroutineStart.LAZY) {
            val job = coroutineContext.job
            fun current() = slots[slot] === holder && holder.playGeneration == generation &&
                holder.player === player && holder.recoveryJob === job && holder.awaitingRecoveryPlayback &&
                holder.terminalErrorMessage == null && !holder.isStandby
            suspend fun attempt(retry: Boolean) {
                val freshManifest = if (refresh || retry) {
                    loadManifestAndProfile(videoId, role, forceRefresh = true, excludedClients = rejectedClients,
                        audioOnly = request.isAudioOnly)
                } else previous
                ensureActive()
                validateForInstall(freshManifest, videoId)
                if (refresh) extractMediaHost(freshManifest)?.let { host ->
                    runCatching { httpEngine.prewarmDualSockets(host) }
                }

                val dataSourceFactory = buildMediaDataSourceFactory(
                    slot = slot,
                    videoId = videoId,
                    userAgent = freshManifest.userAgent,
                    useCache = !freshManifest.shouldBypassByteCache(role),
                    expectedVisitorData = freshManifest.visitorDataUsed,
                    injectPoToken = freshManifest.supportsWebPoToken,
                    slotProvider = { holder.slot },
                    onStandbyFirstByte = { holder.standbyFirstByteReceived = true },
                )
                val rotate = reason == RecoveryReason.HTTP_403_410
                val clientChanged = freshManifest.clientUsed != previous.clientUsed
                val returnedAlreadyRejectedClient = rotate && refresh && freshManifest.clientUsed in rejectedClients
                val skipMergedDirectOnSameClient403 = returnedAlreadyRejectedClient &&
                    previousPresentation == PresentationType.VOD_IN_MEMORY_DASH &&
                    !freshManifest.hlsManifestUrl.isNullOrBlank()
                val renewed = rotate && (clientChanged ||
                    freshManifest.fetchedAtMs != previous.fetchedAtMs || extractor.networkEpoch != previousEpoch ||
                    freshManifest.hlsManifestUrl != previous.hlsManifestUrl ||
                    freshManifest.dashManifestUrl != previous.dashManifestUrl ||
                    freshManifest.videoStreams != previous.videoStreams || freshManifest.audioStreams != previous.audioStreams ||
                    freshManifest.progressiveStreams != previous.progressiveStreams)
                val excludedForResolve = when {
                    refresh && (!rotate || clientChanged) -> excluded - setOfNotNull(previousCandidate)
                    skipMergedDirectOnSameClient403 -> excluded + VOD_MERGED_PROGRESSIVE_CANDIDATE_ID
                    else -> excluded
                }
                val eligibleForResolve = when {
                    hlsOnlyFallback -> setOf(VOD_HLS_CANDIDATE_ID)
                    refresh || retry || failedMimes.isNotEmpty() -> null
                    else -> alternatives
                }
                val resolved = buildStreamSourceResolver(preferredQualityHeight, preferVietnameseAudio, role = role).resolve(
                    freshManifest, dataSourceFactory,
                    excludedCandidateIds = excludedForResolve,
                    eligibleCandidateIds = eligibleForResolve,
                    freshEquivalentId = if (hlsOnlyFallback) null else previousCandidate.takeIf { renewed },
                    excludedVideoMimes = failedMimes,
                ) ?: throw IllegalStateException("No untried playable presentation")
                ensureActive()
                val duration = resolveDurationMs(freshManifest)
                val shouldResumePosition = !freshManifest.useLivePosition(role) && resumePos > 0L &&
                    (duration <= 0L || resumePos < duration)
                val precachedVideo = if (resumePos == 0L && !request.isAudioOnly) {
                    findPrecachedStartupVideo(freshManifest, role, preferredQualityHeight)
                } else null
                val mediaMetadata = buildMediaMetadata(request, freshManifest)
                val enrichedSource = MetadataUpdatingMediaSource(
                    wrapped = resolved.mediaSource,
                    mediaId = videoId,
                    mediaMetadata = mediaMetadata,
                    snapInitialPosition = shouldResumePosition && !request.isAudioOnly && !holder.isAudioOnly,
                )

                withContext(Dispatchers.Main.immediate) {
                    if (!current() || holder.sourceAttemptId != failedAttempt || !matchesPreparedVideo(holder, player)) {
                        return@withContext
                    }
                    validateForInstall(freshManifest, videoId)
                    if (returnedAlreadyRejectedClient) {
                        holder.refreshExhausted = true
                    }
                    val effectivePlayWhenReady = (player.playWhenReady || holder.resumedWhilePreparing) && !holder.pausedWhilePreparing
                    if (effectivePlayWhenReady) {
                        pauseOtherSlotsOnMain(activeSlot = slot)
                    }
                    holder.tracksDiscovered = false
                    holder.currentManifest = freshManifest
                    holder.standbySourceProvider = resolved.providerName
                    if (refresh) holder.standbyManifestCacheHit = false
                    holder.standbyPoTokenPresent = poTokenProvider.getCachedToken() != null
                    holder.preparedVideoId = videoId
                    holder.appliedAudioOverrideKey = null

                    val compatibleAudio = holder.requestedAudioTrackId?.let { id ->
                        freshManifest.audioStreams.firstOrNull { it.audioTrack?.id.equals(id, ignoreCase = true) }
                    }
                    val compatibleLang = if (compatibleAudio == null && !holder.requestedAudioLanguage.isNullOrBlank()) {
                        freshManifest.audioStreams.firstOrNull {
                            it.audioTrack?.languageCode.equals(holder.requestedAudioLanguage, ignoreCase = true)
                        }
                    } else null
                    if (compatibleAudio == null) {
                        holder.requestedAudioTrackId = null
                        if (compatibleLang == null) {
                            holder.requestedAudioLanguage = null
                        }
                    }
                    val preferredAudio = compatibleAudio
                        ?: compatibleLang
                        ?: InMemoryDashBuilder.selectPreferredAudio(freshManifest, preferVietnameseAudio)
                    val effectiveAudioLang = holder.requestedAudioLanguage
                        ?: initialAudioLanguage(freshManifest, preferredAudio, preferVietnameseAudio)
                    holder.selectedAudioTrackId = preferredAudio?.audioTrack?.id

                    val freshQualities = computeAvailableQualities(freshManifest)
                    val requestedTierSupported = holder.preferredQualityHeight <= 0 ||
                        "${holder.preferredQualityHeight}p" in freshQualities
                    val effectiveMaxHeight = if (holder.isFixedQualitySelection && !requestedTierSupported) 0
                        else holder.preferredQualityHeight
                    val effectiveFixedMode = holder.isFixedQualitySelection && requestedTierSupported
                    if (holder.preferredQualityHeight > 0 && !requestedTierSupported) {
                        holder.isFixedQualitySelection = false
                        holder.selectedQualityLabel = QUALITY_AUTO
                    }

                    applyTrackPreferencesOnMain(
                        holder = holder,
                        player = player,
                        maxHeight = effectiveMaxHeight,
                        preferredAudioLanguage = effectiveAudioLang,
                        preferredAudio = preferredAudio,
                        precachedVideo = precachedVideo,
                        fixedMode = effectiveFixedMode,
                        forceHighestBitrate = effectiveFixedMode && effectiveMaxHeight > 0,
                    )

                    installSource(holder, player, enrichedSource, resumePos.takeIf { shouldResumePosition }, resolved)
                    if (refresh || freshManifest.captionTracks != previous.captionTracks) {
                        emitEvent(
                            holder,
                            linkedMapOf(
                                "type" to "captionsChanged",
                                "captionTracks" to serializeCaptionTracks(freshManifest.captionTracks),
                                "sourceAttemptId" to holder.sourceAttemptId,
                            ),
                        )
                    }
                    holder.pausedWhilePreparing = false
                    holder.resumedWhilePreparing = false
                    preparePlayerWithPlayWhenReady(player, effectivePlayWhenReady)
                    updateStartupWatchdog(holder)
                    if (holder.terminalErrorMessage == null) startProgressTickerOnMain(holder)
                }
            }
            try {
                retryStaleContext(::attempt)
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                withContext(Dispatchers.Main.immediate) {
                    if (current()) terminalError(holder, if (refresh) "refresh" else "presentation_failover", t, originalError)
                }
            } finally {
                postOrRunOnMain {
                    if (holder.recoveryJob === job) holder.recoveryJob = null
                }
            }
        }
        updateStartupWatchdog(holder)
        holder.recoveryJob?.start()
    }

    private fun startupStage(holder: SlotHolder): StartupWatchdog.Stage? {
        if (holder.isStandby || holder.isOfflinePlayback || holder.terminalErrorMessage != null ||
            holder.startupConfirmed || holder.currentVideoId == null) return null
        if (holder.isPreparingNewSource) {
            if (holder.pausedWhilePreparing) return null
            if (holder.awaitingRecoveryPlayback) {
                if (!holder.resumedWhilePreparing && holder.player?.playWhenReady != true) return null
                return StartupWatchdog.Stage.AWAITING_RECOVERY_CONFIRMATION
            }
            if (holder.initialPreparation?.isActive != true ||
                (holder.lastPlayRequest?.autoPlay != true && !holder.resumedWhilePreparing)) return null
            return StartupWatchdog.Stage.EXTRACTION_PENDING
        }
        val player = holder.player ?: return null
        if (!player.playWhenReady || player.playbackState == Player.STATE_ENDED || !matchesPreparedVideo(holder, player)) return null
        if (player.isPlaying && (holder.isAudioOnly || holder.isFirstFrameRendered)) {
            confirmRecoveryIfPlaying(holder, player)
            if (holder.startupConfirmed) return null
        }
        if (player.isPlaying && !holder.isAudioOnly && !holder.isFirstFrameRendered &&
            holder.attachedSurface?.isValid != true) return null
        if (holder.awaitingRecoveryPlayback) return StartupWatchdog.Stage.AWAITING_RECOVERY_CONFIRMATION
        if (player.isPlaying && !holder.isAudioOnly && !holder.isFirstFrameRendered) {
            return StartupWatchdog.Stage.AUDIO_WITHOUT_VIDEO_FRAME
        }
        val timeline = player.currentTimeline
        val index = player.currentMediaItemIndex
        if (index !in 0 until timeline.windowCount || timeline.getWindow(index, Timeline.Window()).isPlaceholder) {
            return StartupWatchdog.Stage.AWAITING_TIMELINE
        }
        val playable = player.currentTracks.groups.any {
            it.isSupported && (it.type == C.TRACK_TYPE_AUDIO || (!holder.isAudioOnly && it.type == C.TRACK_TYPE_VIDEO))
        }
        return if (playable) StartupWatchdog.Stage.LOADING_NO_PROGRESS else StartupWatchdog.Stage.AWAITING_TRACKS
    }

    private fun updateStartupWatchdog(holder: SlotHolder) {
        if (holder.isInstallingSource) return
        val stage = startupStage(holder) ?: return holder.watchdog.cancel()
        val generation = holder.playGeneration
        val attempt = holder.sourceAttemptId
        val live = if (holder.currentManifest == null) holder.currentRole == PlaybackRole.LIVE
            else isLiveSource(holder, holder.player) || holder.currentManifest?.isUncertainLiveManifest == true
        val timeout = if (live) startupTimeouts.liveMs else startupTimeouts.vodMs
        holder.watchdog.arm(stage, timeout) {
            if (slots[holder.slot] !== holder || holder.playGeneration != generation || holder.sourceAttemptId != attempt) return@arm
            val current = startupStage(holder) ?: run {
                holder.watchdog.cancel()
                return@arm
            }
            val sessionExpired = holder.watchdog.isSessionExpired
            if (current > stage && !sessionExpired) {
                updateStartupWatchdog(holder)
                return@arm
            }
            val manifest = holder.currentManifest
            telemetry.recordPlaybackStalled(holder.slot, holder.currentVideoId.orEmpty(), generation, attempt,
                holder.currentRole.name, manifest?.broadcastLifecycle?.name, holder.activePresentationType?.name,
                manifest?.clientUsed, current.name.lowercase(), timeout)
            val player = holder.player
            if (!sessionExpired && !holder.stallRecoveryAttempted && !holder.isPreparingNewSource && player != null &&
                manifest != null && (canFailOver(holder) || !holder.refreshAttempted)) {
                holder.stallRecoveryAttempted = true
                replaceSourceOnMain(holder, player, RecoveryReason.STARTUP_STALL, null, refresh = !canFailOver(holder))
            } else {
                val timeoutError = StartupTimeout()
                holder.initialPreparation?.cancel(timeoutError)
                holder.recoveryJob?.cancel()
                terminalError(holder, current.name.lowercase(), timeoutError)
                if (holder.playGeneration == generation && slots[holder.slot] === holder) {
                    player?.stop()
                    listeners.forEach { it.onPlaybackActiveChanged(holder.slot, false) }
                }
            }
        }
    }

    private fun applyTrackPreferencesOnMain(
        holder: SlotHolder,
        player: ExoPlayer,
        maxHeight: Int,
        preferredAudioLanguage: String?,
        preferredAudio: EngineStreamFormat?,
        precachedVideo: EngineStreamFormat? = null,
        forceHighestBitrate: Boolean = false,
        fixedMode: Boolean = holder.isFixedQualitySelection,
    ) {
        val manifest = holder.currentManifest
        val profile = codecSelector.getCachedProfileOrFallback()
        val wifi = unmeteredWifi()
        val isLive = manifest?.shouldBypassByteCache(holder.currentRole) == true
        val metered480 = !wifi && maxHeight == COLD_FAST_START_METERED_MAX_HEIGHT
        val startupEnabled = manifest != null &&
            !holder.isAudioOnly && holder.lastPlayRequest?.isAudioOnly != true &&
            (!holder.isExplicitQualitySelection || metered480)
        val networkCap = when {
            isLive -> COLD_FAST_START_LIVE_MAX_HEIGHT
            holder.isStandby && wifi -> STANDBY_WIFI_START_MAX_HEIGHT
            wifi -> COLD_FAST_START_WIFI_MAX_HEIGHT
            else -> COLD_FAST_START_METERED_MAX_HEIGHT
        }
        val startupCap = if (maxHeight > 0) minOf(networkCap, maxHeight) else networkCap
        val ranked = if (startupEnabled && !isLive) {
            dashBuilder.rankVideoStreams(manifest.videoStreams.filter(InMemoryDashBuilder::hasValidDashRanges), maxHeight, profile)
        } else emptyList()
        val cached = precachedVideo?.takeIf { video -> ranked.any { it.itag == video.itag } &&
            (!metered480 || (video.fps ?: 0) <= COLD_FAST_START_MAX_FPS) }
        val coldCandidates = ranked.filter {
            HardwareCodecSelector.effectiveResolutionTier(it) in 1..startupCap &&
                (it.fps ?: 0) <= COLD_FAST_START_MAX_FPS
        }
        val startupCandidate = cached ?: coldCandidates.filterNot(InMemoryDashBuilder::isHdrOrTenBitStream)
            .ifEmpty { coldCandidates }.maxByOrNull(HardwareCodecSelector::effectiveResolutionTier)
        holder.startupTrackSelectionFactory.hint = StartupAdaptiveTrackSelection.Hint(
            preferredStartupFormatId = cached?.let(InMemoryDashBuilder::buildVideoFormatId),
            coldFastStartMaxHeight = startupCap,
            coldFastStartMaxFps = COLD_FAST_START_MAX_FPS,
            enabled = startupEnabled,
        )

        val builder = buildVideoParametersBuilder(
            currentParams = player.trackSelectionParameters,
            manifest = manifest,
            maxHeight = maxHeight,
            codecSelector = codecSelector,
            forceHighestBitrate = forceHighestBitrate && !metered480,
            profile = profile,
            startupCandidate = startupCandidate,
            fixedMode = fixedMode && !metered480,
        ).clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, holder.isAudioOnly)

        if (preferredAudio != null) {
            builder.setPreferredAudioMimeTypes(InMemoryDashBuilder.audioSampleMimeType(preferredAudio))
        } else {
            builder.setPreferredAudioMimeTypes()
        }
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
        forceHighestBitrate: Boolean = false,
        fixedMode: Boolean = false,
    ) {
        val builder = buildVideoParametersBuilder(
            currentParams = player.trackSelectionParameters,
            manifest = holder.currentManifest,
            maxHeight = maxHeight,
            codecSelector = codecSelector,
            forceHighestBitrate = forceHighestBitrate,
            profile = codecSelector.getCachedProfileOrFallback(),
            fixedMode = fixedMode,
            currentTracks = player.currentTracks,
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
        if (activeSlot == SLOT_SHORTS) revokeRetention()
        for ((key, other) in slots) {
            if (key == activeSlot) continue
            other.watchdog.cancel()
            val keepPreparingStandby = activeSlot == SLOT_SHORTS && key == SLOT_SHORTS_NEXT
            if (other.isPreparingNewSource && !keepPreparingStandby) {
                other.pausedWhilePreparing = true
                other.resumedWhilePreparing = false
                if (key == SLOT_MAIN && other.lastEmittedStatus == STATUS_LOADING) {
                    emitState(other, STATUS_LOADING, null)
                }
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
        injectPoToken: Boolean = true,
        slotProvider: () -> String = { slot },
        standbyUpstream: WatchStandbyUpstream? = null,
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
                    if (activeSlot != SLOT_SHORTS_NEXT && !isWatchStandby(activeSlot) &&
                        firstByteRecorded.compareAndSet(false, true)
                    ) {
                        telemetry.markFirstByte(activeSlot, videoId)
                    }
                }
            }

            override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
        }

        val httpFactory = httpEngine.getMedia3DataSourceFactory(userAgent)
        val upstream = standbyUpstream?.wrap(httpFactory) ?: httpFactory
        val plainHttp = DataSource.Factory {
            upstream.createDataSource().apply {
                addTransferListener(bandwidthMeter)
                if (useCache) {
                    addTransferListener(firstByteListener)
                }
            }
        }
        if (!useCache) {
            val wrappedLive = liveManifestPrefetchCache.wrap(plainHttp)
            val livePrefetchHttp = DataSource.Factory {
                wrappedLive.createDataSource().apply {
                    addTransferListener(object : TransferListener {
                        override fun onTransferInitializing(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
                        override fun onTransferStart(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
                        override fun onBytesTransferred(
                            source: DataSource,
                            dataSpec: DataSpec,
                            isNetwork: Boolean,
                            bytesTransferred: Int,
                        ) {
                            if (bytesTransferred > 0 &&
                                !LiveManifestPrefetchCache.isLivePlaylistUrl(dataSpec.uri.toString())
                            ) {
                                firstByteListener.onBytesTransferred(source, dataSpec, isNetwork, bytesTransferred)
                            }
                        }
                        override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
                    })
                }
            }
            return MediaUpstreams(livePrefetchHttp, livePrefetchHttp)
        }
        val stableRangeFactory = stableRangeUpstream(upstream, expectedVisitorData, injectPoToken)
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

        val files = DataSource.Factory {
            cacheFactory.createDataSource().apply {
                addTransferListener(firstByteListener)
            }
        }
        return MediaUpstreams(files, plainHttp)
    }

    private fun stableRangeUpstream(
        upstream: HttpDataSource.Factory,
        expectedVisitorData: String?,
        injectPoToken: Boolean,
    ): DataSource.Factory = StableUriDataSourceFactory(
        YouTubeRangeDataSourceFactory(
            upstreamFactory = upstream,
            poTokenProvider = poTokenProvider,
            expectedVisitorData = expectedVisitorData,
            redirectCache = redirectCache,
            injectPoToken = injectPoToken,
        ),
    )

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
        if (holder.terminalErrorMessage != null) return
        emitState(holder, derivePlayerStatus(player), null)
    }

    private fun terminalDiagnostic(holder: SlotHolder): Map<String, Any?> {
        val diagnostic = telemetry.buildDiagnosticSummary(holder.slot)
        return diagnostic + holder.failureDetails + mapOf(
            "initialFailureHttpStatus" to (diagnostic["initialFailureHttpStatus"] ?: holder.initialFailureHttpStatus),
        )
    }

    private fun playbackIntent(holder: SlotHolder): Boolean = when {
        !holder.isPreparingNewSource -> holder.player?.playWhenReady == true
        holder.pausedWhilePreparing -> false
        holder.resumedWhilePreparing -> true
        holder.awaitingRecoveryPlayback -> holder.player?.playWhenReady == true
        else -> holder.lastPlayRequest?.autoPlay == true
    }

    private fun emitState(holder: SlotHolder, status: String, errorMessage: String?) {
        if (status == STATUS_ERROR) {
            holder.effects.release()
            holder.terminalErrorMessage = errorMessage ?: "Playback error"
            val player = holder.player?.takeIf { matchesPreparedVideo(holder, it) }
            val duration = currentWindow(holder)?.durationMs?.takeIf { it != C.TIME_UNSET && it >= 0L }
                ?: holder.currentManifest?.let(::resolveDurationMs)?.takeIf { it > 0L }
            holder.terminalPositionMs = if (isLiveSource(holder, player) ||
                (holder.currentManifest == null && holder.currentRole == PlaybackRole.LIVE)) {
                player?.currentPosition?.coerceAtLeast(0L)
            } else {
                (holder.pendingSeekMs ?: player?.currentPosition)?.let { clampVodPosition(it, duration) }
            }
            holder.pendingSeekMs = null
            holder.lastPlayingProgressSampleMs = null
            stopProgressTickerOnMain(holder)
        }
        val invalidateFrame = status == STATUS_LOADING && holder.awaitingRecoveryPlayback && holder.isPreparingNewSource
        val intent = if (!holder.isStandby && status == STATUS_LOADING) playbackIntent(holder) else null
        if (holder.lastEmittedStatus == status && holder.lastEmittedPlayWhenReady == intent &&
            errorMessage == null && !invalidateFrame) return
        holder.lastEmittedStatus = status
        holder.lastEmittedPlayWhenReady = intent
        val event = linkedMapOf<String, Any?>(
            "type" to "state",
            "isAudioOnly" to holder.isAudioOnly,
            "status" to status,
            "errorMessage" to errorMessage,
        )
        if (intent != null) event["playWhenReady"] = intent
        if (invalidateFrame) event["isFirstFrameRendered"] = false
        if (status == STATUS_ERROR) {
            event["errorCode"] = holder.terminalErrorCode
            event["diagnostic"] = terminalDiagnostic(holder)
            holder.terminalPositionMs?.let { event["positionMs"] = it }
        }
        if (holder.slot == SLOT_SHORTS) {
            holder.textureId?.let { event["textureId"] = it }
        }
        emitEvent(holder, event)
    }

    private fun emitProgress(holder: SlotHolder, player: ExoPlayer, periodic: Boolean = false) {
        if (holder.terminalErrorMessage != null || holder.isPreparingNewSource ||
            !matchesPreparedVideo(holder, player)) return
        val position = player.currentPosition.coerceAtLeast(0L)
        val playing = (holder.isFirstFrameRendered || holder.isAudioOnly) && player.isPlaying
        if (playing) {
            player.currentMediaItem?.mediaId?.let { telemetry.markProgress(holder.slot, it, position) }
        }
        val confirmedPosition = if (playing && player.playbackState == Player.STATE_READY) {
            if (periodic) {
                val previous = holder.lastPlayingProgressSampleMs
                holder.lastPlayingProgressSampleMs = position
                position.takeIf { previous != null && position > previous }
            } else null
        } else {
            holder.lastPlayingProgressSampleMs = null
            null
        }
        val confirmedTarget = holder.lastExplicitSeekTargetMs.takeIf { confirmedPosition != null }
        if (confirmedPosition != null) {
            holder.confirmedMs = confirmedPosition
            holder.lastExplicitSeekTargetMs = null
            if (holder.networkRetries > 0) {
                val baseline = holder.recoveryBaselineMs ?: confirmedPosition.also { holder.recoveryBaselineMs = it }
                if (confirmedPosition - baseline >= 5_000) {
                    holder.networkRetries = 0
                    retained?.stallUsed = false
                }
            }
        }
        emitEvent(
            holder,
            linkedMapOf(
                "type" to "progress",
                "positionMs" to position,
                "bufferedPositionMs" to player.bufferedPosition.coerceAtLeast(0L),
                "confirmedPositionMs" to confirmedPosition,
                "confirmedSeekTargetMs" to confirmedTarget,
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
            else -> {
                holder.isFixedQualitySelection = false
                QUALITY_AUTO
            }
        }
        holder.selectedQualityLabel = selectedQuality

        emitEvent(
            holder,
            linkedMapOf(
                "type" to "tracksChanged",
                "isAudioOnly" to holder.isAudioOnly,
                "selectedQuality" to selectedQuality,
                "isFixedQuality" to holder.isFixedQualitySelection,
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
        holder.lastPlayingProgressSampleMs = null
        mainHandler.removeCallbacks(holder.progressRunnable)
    }

    fun sendMediaAction(action: String) {
        slots[SLOT_MAIN]?.let { emitEvent(it, mapOf("type" to "mediaAction", "action" to action)) }
    }

    private fun emitIdleResetEvent(holder: SlotHolder) {
        holder.lastEmittedStatus = STATUS_IDLE
        val event = linkedMapOf<String, Any?>(
            "type" to "state",
            "isAudioOnly" to holder.isAudioOnly,
            "status" to STATUS_IDLE,
            "errorMessage" to null,
        )
        holder.textureId?.let { event["textureId"] = it }
        val fullEvent = event + capabilities(holder) + mapOf(
            "videoId" to null,
            "playGeneration" to holder.playGeneration,
        )
        postOrRunOnMain {
            listeners.forEach { listener ->
                runCatching { listener.onEngineEvent(fullEvent) }
            }
        }
    }

    private fun emitEvent(holder: SlotHolder, payload: Map<String, Any?>) {
        val event = payload + capabilities(holder) + mapOf(
            "videoId" to holder.currentVideoId.orEmpty(),
            "playGeneration" to holder.playGeneration,
        )
        postOrRunOnMain {
            listeners.forEach { listener ->
                runCatching { listener.onEngineEvent(event) }
            }
        }
    }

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

    private fun serializeCaptionTracks(tracks: List<EngineCaptionTrack>): List<Map<String, Any?>> =
        tracks.map { caption ->
            linkedMapOf<String, Any?>(
                "baseUrl" to caption.baseUrl,
                "languageCode" to caption.languageCode,
                "name" to caption.name,
                "isAutoGenerated" to caption.isAutoGenerated,
                "isTranslatable" to caption.isTranslatable,
            )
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

    private fun initialAudioLanguage(
        manifest: EngineStreamManifest,
        stream: EngineStreamFormat?,
        preferVietnameseAudio: Boolean,
    ): String? = InMemoryDashBuilder.resolveAudioLanguageCode(stream?.audioTrack?.languageCode, stream?.audioTrack?.id)
        ?: if (preferVietnameseAudio && hasVietnameseAudio(manifest)) "vi" else null

    private fun findPrecachedStartupVideo(
        manifest: EngineStreamManifest,
        role: PlaybackRole,
        preferredHeight: Int,
    ): EngineStreamFormat? = when {
        manifest.shouldBypassByteCache(role) -> null
        role == PlaybackRole.SHORTS && preferredHeight == 0 -> shortsPreloadController.findPrecachedVideoStream(manifest)
        else -> watchPreloadController.findPrecachedVideoStream(manifest, preferredHeight)
    }

    private fun resolveDurationMs(manifest: EngineStreamManifest): Long {
        if (manifest.durationMs > 0L || manifest.isActiveLive) return manifest.durationMs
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
            ?: manifest.dashManifestUrl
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
            SLOT_WATCH_NEXT -> SLOT_WATCH_NEXT
            SLOT_WATCH_ALTERNATE -> SLOT_WATCH_ALTERNATE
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

    private class MetadataUpdatingMediaSource(
        wrapped: MediaSource,
        mediaId: String,
        mediaMetadata: MediaMetadata,
        @Volatile private var snapInitialPosition: Boolean = false,
    ) : WrappingMediaSource(wrapped) {

        fun disableInitialPositionSnap() { snapInitialPosition = false }

        @Volatile private var enrichedItem = wrapped.mediaItem.buildUpon()
            .setMediaId(mediaId)
            .setMediaMetadata(mediaMetadata)
            .build()

        override fun getMediaItem(): MediaItem = enrichedItem

        override fun canUpdateMediaItem(mediaItem: MediaItem): Boolean =
            enrichedItem.buildUpon().setMediaMetadata(mediaItem.mediaMetadata).build() == mediaItem

        override fun updateMediaItem(mediaItem: MediaItem) {
            enrichedItem = mediaItem
        }

        override fun createPeriod(id: MediaSource.MediaPeriodId, allocator: Allocator, startPositionUs: Long): MediaPeriod {
            val period = super.createPeriod(id, allocator, startPositionUs)
            return if (snapInitialPosition && startPositionUs > 0L) SyncResumeMediaPeriod(period) else period
        }

        override fun releasePeriod(mediaPeriod: MediaPeriod) {
            super.releasePeriod((mediaPeriod as? SyncResumeMediaPeriod)?.child ?: mediaPeriod)
        }

        override fun onChildSourceInfoRefreshed(newTimeline: Timeline) {
            val item = enrichedItem
            refreshSourceInfo(
                object : ForwardingTimeline(newTimeline) {
                    override fun getWindow(
                        windowIndex: Int,
                        window: Window,
                        defaultPositionProjectionUs: Long,
                    ): Window {
                        super.getWindow(windowIndex, window, defaultPositionProjectionUs)
                        window.mediaItem = item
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
        const val SLOT_WATCH_NEXT = "watch_next"
        const val SLOT_WATCH_ALTERNATE = "watch_alternate"
        const val QUICK_RETURN_MS = 1_500L

        private fun isWatchStandby(slot: String) = slot == SLOT_WATCH_NEXT || slot == SLOT_WATCH_ALTERNATE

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
        private const val SEEK_PLAYBACK_BUFFER_US = 250_000L
        private const val MIN_SEEK_PREFETCH_RESERVE_MS = 3_000L
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 1_500
        internal const val VOD_BACK_BUFFER_DURATION_MS = 2_000
        internal const val SHORTS_BACK_BUFFER_DURATION_MS = 1_000
        internal const val PO_TOKEN_POST_FRAME_DELAY_MS = 1_500L

        internal const val SHORTS_MIN_BUFFER_MS = 4_000
        internal const val SHORTS_MAX_BUFFER_MS = 12_000
        internal const val SHORTS_BUFFER_FOR_PLAYBACK_MS = 350
        internal const val SHORTS_BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 800

        internal const val COLD_FAST_START_WIFI_MAX_HEIGHT = 360
        internal const val COLD_FAST_START_METERED_MAX_HEIGHT = 360
        internal const val COLD_FAST_START_LIVE_MAX_HEIGHT = 360
        internal const val STANDBY_WIFI_START_MAX_HEIGHT = 720
        internal const val COLD_FAST_START_MAX_FPS = 35

        private const val MAX_PRESENTATION_FAILOVERS = 3
        private const val MAX_403_REFRESH_ATTEMPTS = 3
        private const val RECOVERY_FOREGROUND_GRACE_MS = 15_000L
        private const val AUTO_ADVANCE_FOREGROUND_GRACE_MS = 10_000L
        private const val VOD_HLS_CANDIDATE_ID = "HlsAndProgressive:VOD_HLS"
        private const val VOD_MERGED_PROGRESSIVE_CANDIDATE_ID = "HlsAndProgressive:VOD_MERGED_PROGRESSIVE"
        private const val PROGRESS_INTERVAL_MS = 250L

        internal fun isShortsFamilySlot(slot: String): Boolean {
            val normalized = slot.lowercase().trim()
            return normalized == SLOT_SHORTS || normalized == SLOT_SHORTS_NEXT
        }

        internal fun buildLoadControlForSlot(
            slot: String,
            standby: () -> Boolean = { isWatchStandby(slot) },
        ): DefaultLoadControl {
            if (!isShortsFamilySlot(slot)) return WatchLoadControl(standby)
            return DefaultLoadControl.Builder()
                .setBufferDurationsMs(
                    SHORTS_MIN_BUFFER_MS, SHORTS_MAX_BUFFER_MS,
                    SHORTS_BUFFER_FOR_PLAYBACK_MS, SHORTS_BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS,
                )
                .setBackBuffer(SHORTS_BACK_BUFFER_DURATION_MS, true)
                .setPrioritizeTimeOverSizeThresholds(true)
                .build()
        }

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

        fun refreshPausedFrameOnMain(player: ExoPlayer): Boolean {
            if (player.playbackState != Player.STATE_READY || player.playWhenReady) {
                return false
            }
            if (player.isCurrentMediaItemLive || !player.isCurrentMediaItemSeekable) {
                return false
            }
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

        internal fun buildVideoParametersBuilder(
            currentParams: androidx.media3.common.TrackSelectionParameters,
            manifest: EngineStreamManifest?,
            maxHeight: Int,
            codecSelector: HardwareCodecSelector,
            forceHighestBitrate: Boolean = maxHeight > 0,
            profile: HardwareCodecProfile = codecSelector.getProfile(),
            startupCandidate: EngineStreamFormat? = null,
            fixedMode: Boolean = false,
            currentTracks: Tracks? = null,
        ): androidx.media3.common.TrackSelectionParameters.Builder {
            val builder = currentParams.buildUpon()
                .clearViewportSizeConstraints()
                .clearVideoSizeConstraints()
                .setMinVideoSize(0, 0)
                .setMinVideoFrameRate(0)
                .setMaxVideoFrameRate(Int.MAX_VALUE)
            val eligibleVideos = manifest?.videoStreams?.let { streams ->
                val candidates = if (InMemoryDashBuilder.hasDashCandidates(manifest)) {
                    streams.filter(InMemoryDashBuilder::hasValidDashRanges)
                } else streams
                InMemoryDashBuilder(codecSelector).rankVideoStreams(candidates, maxHeight, profile)
            }.orEmpty()
            if (maxHeight > 0) {
                val trackPortrait = eligibleVideos.isEmpty() && currentTracks != null &&
                    currentTracks.groups.any { group ->
                        group.type == C.TRACK_TYPE_VIDEO && (0 until group.length).any { idx ->
                            val fmt = group.getTrackFormat(idx)
                            fmt.width > 0 && fmt.height > fmt.width
                        }
                    }
                val bounds = if (trackPortrait) {
                    QualitySizeBounds(
                        minWidth = if (fixedMode) maxHeight else 0,
                        minHeight = 0,
                        maxWidth = maxHeight,
                        maxHeight = Int.MAX_VALUE,
                    )
                } else {
                    HardwareCodecSelector.videoSizeConstraintsForQuality(
                        streams = eligibleVideos,
                        targetHeight = maxHeight,
                        fixedMode = fixedMode,
                    )
                }
                builder.setMaxVideoSize(bounds.maxWidth, bounds.maxHeight)
                if (fixedMode) {
                    builder.setMinVideoSize(bounds.minWidth, bounds.minHeight)
                }
            }
            val baseMimes = codecSelector.preferredVideoMimeTypesForStreams(eligibleVideos, maxHeight, profile)
            val startupMime = startupCandidate?.let {
                HardwareCodecSelector.familyToMimeType(HardwareCodecSelector.classifyCodec(it.codecs, it.mimeType))
            }
            val mimes = (listOfNotNull(startupMime) + baseMimes).distinct().toTypedArray()
            val effectiveForceHighest = forceHighestBitrate || (fixedMode && maxHeight > 0)
            return builder.setPreferredVideoMimeTypes(*mimes).setForceHighestSupportedBitrate(effectiveForceHighest)
        }
    }
}
