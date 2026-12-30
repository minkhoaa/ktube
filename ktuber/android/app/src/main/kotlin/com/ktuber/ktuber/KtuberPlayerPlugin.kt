package com.ktuber.ktuber

import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import com.ktuber.mediaengine.download.AdaptiveMediaMuxer
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeException
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.player.ActivatePreparedShortRequest
import com.ktuber.mediaengine.player.EngineEventListener
import com.ktuber.mediaengine.player.KtuberEngineHolder
import com.ktuber.mediaengine.player.KtuberMedia3Engine
import com.ktuber.mediaengine.player.PlayVideoRequest
import com.ktuber.mediaengine.player.PrepareNextShortRequest
import com.ktuber.mediaengine.player.WatchGesture
import com.ktuber.mediaengine.player.WatchTouches
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@OptIn(UnstableApi::class)
class KtuberPlayerPlugin(
    var onMainPlaybackChanged: ((isPlaying: Boolean, width: Int, height: Int) -> Unit)? = null,
    var onRequestNotificationPermission: (() -> Unit)? = null,
) : FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    EngineEventListener {

    private class SlotSurfaceEntry(
        @Volatile var slot: String,
        val producer: TextureRegistry.SurfaceProducer,
        val surfaceState: SlotSurfaceState<Surface> = SlotSurfaceState(Surface::isValid),
        var width: Int = 0,
        var height: Int = 0,
    ) {
        var currentSurface: Surface?
            get() = surfaceState.currentSurface
            set(value) {
                surfaceState.currentSurface = value
            }

        var surfaceEpoch: Long
            get() = surfaceState.surfaceEpoch
            set(value) {
                surfaceState.surfaceEpoch = value
            }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var pluginScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private var appContext: Context? = null
    private var textureRegistry: TextureRegistry? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var downloaderChannel: MethodChannel? = null

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    @Volatile
    private var isAttached: Boolean = false

    private var engine: KtuberMedia3Engine? = null
    private val slotSurfaces = ConcurrentHashMap<String, SlotSurfaceEntry>()
    private val activePlayJobs = ConcurrentHashMap<String, Job>()
    private var activeStandbyPreparation: Pair<String, Job>? = null
    private var watchForeground = false
    private var watchEpoch = 0L
    private var watchJob: Job? = null
    private var alternateWatchJob: Job? = null
    private var pendingAlternate: (() -> Unit)? = null
    private val expireWatch = Runnable { discardWatchStandby() }
    private val expireQuickReturn = Runnable { discardWatchStandby() }
    private val touches = WatchTouches()
    private var acceptedTap: Pair<String, WatchGesture>? = null

    fun recordTouch(touch: WatchGesture) = touches.record(touch)

    fun setWatchForeground(visible: Boolean) {
        watchForeground = visible
        engine?.setWatchForeground(visible)
        if (!visible) {
            touches.clear()
            acceptedTap = null
            engine?.watchPreloadController?.cancelActivePreloads()
            discardWatchStandby()
        }
    }

    private fun discardWatchStandby() {
        val epoch = ++watchEpoch
        mainHandler.removeCallbacks(expireWatch)
        mainHandler.removeCallbacks(expireQuickReturn)
        pendingAlternate = null
        watchJob?.cancel()
        watchJob = null
        alternateWatchJob?.cancel()
        alternateWatchJob = null
        val currentEngine = engine ?: return
        releaseSlotSurface(KtuberMedia3Engine.SLOT_WATCH_NEXT, currentEngine)
        currentEngine.disposeSlot(KtuberMedia3Engine.SLOT_WATCH_NEXT)
        val hasAlternate = slotSurfaces.containsKey(KtuberMedia3Engine.SLOT_WATCH_ALTERNATE) ||
            currentEngine.getPlayerOrNull(KtuberMedia3Engine.SLOT_WATCH_ALTERNATE) != null
        if (hasAlternate) {
            currentEngine.pauseWatchStandbyImmediate()
            mainHandler.post {
                if (epoch != watchEpoch || engine !== currentEngine) return@post
                releaseSlotSurface(KtuberMedia3Engine.SLOT_WATCH_ALTERNATE, currentEngine)
                currentEngine.disposeSlot(KtuberMedia3Engine.SLOT_WATCH_ALTERNATE)
            }
        }
    }

    private fun discardWatchStandbyDeferred() {
        val epoch = ++watchEpoch
        mainHandler.removeCallbacks(expireWatch)
        mainHandler.removeCallbacks(expireQuickReturn)
        pendingAlternate = null
        watchJob?.cancel()
        watchJob = null
        alternateWatchJob?.cancel()
        alternateWatchJob = null
        val currentEngine = engine ?: return
        val hasStandby = listOf(
            KtuberMedia3Engine.SLOT_WATCH_NEXT,
            KtuberMedia3Engine.SLOT_WATCH_ALTERNATE,
        ).any { slot -> slotSurfaces.containsKey(slot) || currentEngine.getPlayerOrNull(slot) != null }
        if (!hasStandby) return
        currentEngine.pauseWatchStandbyImmediate()
        mainHandler.postDelayed({
            if (epoch != watchEpoch || engine !== currentEngine) return@postDelayed
            releaseSlotSurface(KtuberMedia3Engine.SLOT_WATCH_NEXT, currentEngine)
            currentEngine.disposeSlot(KtuberMedia3Engine.SLOT_WATCH_NEXT)
            mainHandler.post {
                if (epoch != watchEpoch || engine !== currentEngine) return@post
                releaseSlotSurface(KtuberMedia3Engine.SLOT_WATCH_ALTERNATE, currentEngine)
                currentEngine.disposeSlot(KtuberMedia3Engine.SLOT_WATCH_ALTERNATE)
            }
        }, DEFERRED_STANDBY_TEARDOWN_MS)
    }

    private var mediaControllerFuture: ListenableFuture<MediaController>? = null

    private val deferredPoTokenWarmupRunnable = Runnable {
        if (isAttached) {
            runCatching { engine?.poTokenProvider?.warmUpAsync() }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        appContext = context
        textureRegistry = binding.textureRegistry
        isAttached = true
        pluginScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

        val sharedEngine = KtuberEngineHolder.getOrCreate(context)
        engine = sharedEngine
        sharedEngine.onFlutterAttached()
        sharedEngine.setWatchForeground(watchForeground)
        sharedEngine.addListener(this)

        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        downloaderChannel = MethodChannel(binding.binaryMessenger, "com.ktuber/downloader").also { channel ->
            channel.setMethodCallHandler { call, result -> handleDownloader(context, call, result) }
            KtuberDownloadService.onDownloadTimeout = { channel.invokeMethod("pauseForegroundDownloads", null) }
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also {
            it.setStreamHandler(this)
        }

        mainHandler.removeCallbacks(deferredPoTokenWarmupRunnable)
        mainHandler.postDelayed(deferredPoTokenWarmupRunnable, PO_TOKEN_WARMUP_DELAY_MS)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        isAttached = false
        setWatchForeground(false)
        mainHandler.removeCallbacks(deferredPoTokenWarmupRunnable)
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        downloaderChannel?.setMethodCallHandler(null)
        downloaderChannel = null
        KtuberDownloadService.onDownloadTimeout = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null

        engine?.setQueueCommandsEnabled(false)
        engine?.cancelSeekPreview()
        engine?.removeListener(this)
        engine?.onFlutterDetached(KtuberMediaSessionService::hasActiveSession)

        activePlayJobs.values.forEach { it.cancel() }
        activePlayJobs.clear()
        activeStandbyPreparation = null
        engine?.pause(KtuberMedia3Engine.SLOT_SHORTS)
        engine?.releaseStandbyShorts()

        for ((slot, entry) in slotSurfaces) {
            val capturedSurface = entry.surfaceState.release()
            engine?.clearVideoSurface(slot, capturedSurface)
            engine?.setSlotTextureId(slot, null)
            runCatching { entry.producer.release() }
        }
        slotSurfaces.clear()

        releaseMediaController()

        pluginScope.cancel()
        textureRegistry = null
        appContext = null
    }

    fun ensureSlotSurface(slot: String): Long? {
        val registry = textureRegistry ?: return null
        val currentEngine = engine ?: return null
        var textureId: Long? = null
        runOnMainBlocking(timeoutMs = 1_000L) {
            val normalized = if (slot.equals(KtuberMedia3Engine.SLOT_SHORTS, ignoreCase = true)) {
                KtuberMedia3Engine.SLOT_SHORTS
            } else {
                KtuberMedia3Engine.SLOT_MAIN
            }
            currentEngine.initializeSlot(normalized)
            textureId = getOrCreateSurfaceEntry(normalized, registry, currentEngine).producer.id()
        }
        return textureId
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        engine?.setQueueCommandsEnabled(events != null)
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        engine?.setQueueCommandsEnabled(false)
    }

    override fun onEngineEvent(event: Map<String, Any?>) {
        runOnMainImmediately {
            eventSink?.success(event)
            if (event["slot"] == KtuberMedia3Engine.SLOT_WATCH_NEXT && event["type"] == "standbyTexture") {
                pendingAlternate?.let { prepare ->
                    pendingAlternate = null
                    mainHandler.post { prepare() }
                }
            }
            if (event["slot"] == KtuberMedia3Engine.SLOT_MAIN && event["type"] == "firstFrame") {
                mainHandler.post { onRequestNotificationPermission?.invoke() }
            }
        }
    }

    override fun onVideoSizeChanged(slot: String, width: Int, height: Int) {
        runOnMainImmediately {
            val entry = slotSurfaces[slot]
            if (entry != null && width > 0 && height > 0) {
                entry.width = width
                entry.height = height
                runCatching { entry.producer.setSize(width, height) }
            }
            if (slot == KtuberMedia3Engine.SLOT_MAIN) {
                val isPlaying = engine?.isSlotPlaying(KtuberMedia3Engine.SLOT_MAIN) == true
                onMainPlaybackChanged?.invoke(isPlaying, width, height)
            }
        }
    }

    override fun onPlaybackActiveChanged(slot: String, isPlaying: Boolean) {
        if (slot == KtuberMedia3Engine.SLOT_MAIN) {
            mainHandler.post {
                if (!isAttached || engine?.isSlotPlaying(slot) != isPlaying) return@post
                if (isPlaying) {
                    ensureMediaSessionBound()
                }
                val entry = slotSurfaces[slot]
                onMainPlaybackChanged?.invoke(
                    isPlaying,
                    entry?.width ?: 0,
                    entry?.height ?: 0,
                )
            }
        }
    }

    private fun handleDownloader(context: Context, call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getAndroidSdk" -> result.success(Build.VERSION.SDK_INT)
                "muxAdaptiveTracks" -> {
                    val video = File(requireNotNull(call.argument<String>("videoPath")))
                    val audio = File(requireNotNull(call.argument<String>("audioPath")))
                    val output = File(requireNotNull(call.argument<String>("outputPath")))
                    pluginScope.launch {
                        try {
                            withContext(Dispatchers.IO) { AdaptiveMediaMuxer.mux(video, audio, output) }
                            result.success(null)
                        } catch (error: CancellationException) {
                            throw error
                        } catch (error: Exception) {
                            Log.w(TAG, "Adaptive mux failed", error)
                            result.error("MUX_FAILED", error.message, null)
                        }
                    }
                }
                "startDownloadForeground", "updateDownloadNotification" -> {
                    val progress = KtuberDownloadService.Companion.Progress(
                        requireNotNull(call.argument<String>("id")),
                        call.argument<String>("title").orEmpty(),
                        call.argument<Int>("percent")?.coerceIn(0, 100),
                    )
                    if (call.method == "startDownloadForeground") {
                        KtuberDownloadService.start(context, progress)
                        onRequestNotificationPermission?.invoke()
                    } else {
                        KtuberDownloadService.update(progress)
                    }
                    result.success(null)
                }
                "stopDownloadForeground" -> {
                    KtuberDownloadService.stop(
                        context, requireNotNull(call.argument<String>("id")), call.argument<String>("status"),
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: RuntimeException) {
            result.error("DOWNLOAD_ERROR", error.message, null)
        }
    }

    private fun downloadFormat(format: EngineStreamFormat): Map<String, Any?> = mapOf(
        "itag" to format.itag,
        "url" to format.url,
        "mimeType" to format.mimeType,
        "codecs" to format.codecs,
        "width" to format.width,
        "height" to format.height,
        "fps" to format.fps,
        "qualityLabel" to format.qualityLabel,
        "bitrate" to format.bitrate,
        "averageBitrate" to format.averageBitrate,
        "contentLength" to format.contentLength,
        "approxDurationMs" to format.approxDurationMs,
        "audioTrack" to format.audioTrack?.let {
            mapOf(
                "id" to it.id, "displayName" to it.displayName, "languageCode" to it.languageCode,
                "isDefault" to it.isDefault, "isAutoDubbed" to it.isAutoDubbed,
            )
        },
    )

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val currentEngine = engine
        if (currentEngine == null) {
            result.error("ENGINE_DETACHED", "KtuberMedia3Engine is not attached", null)
            return
        }

        try {
            when (call.method) {
                "initialize" -> handleInitialize(call, currentEngine, result)
                "markWatchPrivate" -> result.success(currentEngine.markWatchPrivate(
                    call.argument<String>("videoId").orEmpty(),
                    call.argument<Number>("playGeneration")?.toLong(),
                ))
                "getSlotSnapshot" -> result.success(currentEngine.getSlotSnapshot(requireSlot(call)))
                "getCredentialState" -> result.success(currentEngine.poTokenProvider.credentialState.name)
                "setContentCountry" -> {
                    if (currentEngine.extractor.setContentCountry(call.argument<String>("gl").orEmpty())) {
                        discardWatchStandby()
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                        currentEngine.releaseStandbyShorts()
                    }
                    result.success(true)
                }
                "applyRemoteClientConfig" -> {
                    val applied = currentEngine.extractor.applyRemoteClientConfig(
                        call.argument<String>("json").orEmpty(),
                        replace = call.argument<Boolean>("replace") ?: true,
                    )
                    if (applied) {
                        discardWatchStandby()
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                        currentEngine.releaseStandbyShorts()
                    }
                    result.success(applied)
                }
                "resetRemoteClientConfig" -> {
                    val changed = currentEngine.extractor.resetRemoteClientConfig()
                    if (changed) {
                        discardWatchStandby()
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                        currentEngine.releaseStandbyShorts()
                    }
                    result.success(changed)
                }
                "resetPlaybackIdentityContext" -> pluginScope.launch {
                    discardWatchStandby()
                    activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                    currentEngine.releaseStandbyShorts()
                    try {
                        withContext(Dispatchers.IO) { currentEngine.extractor.resetPlaybackIdentityContext() }
                        result.success(true)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        result.error("IDENTITY_RESET_FAILED", "Could not reset native playback session", null)
                    }
                }
                "getCachedManifestFormats" -> result.success(
                    currentEngine.getCachedManifestFormats(call.argument<String>("videoId").orEmpty())?.let {
                        mapOf(
                            "videoId" to it.videoId,
                            "isLive" to it.isActiveLive,
                            "broadcastLifecycle" to it.broadcastLifecycle.name,
                            "approxDurationMs" to it.durationMs,
                            "videoStreams" to it.videoStreams.map(::downloadFormat),
                            "audioStreams" to it.audioStreams.map(::downloadFormat),
                            "progressiveStreams" to it.progressiveStreams.map(::downloadFormat),
                        )
                    },
                )
                "clearMediaCache", "getCacheSizeBytes" -> pluginScope.launch {
                    if (call.method == "clearMediaCache") discardWatchStandby()
                    try {
                        val value = withContext(Dispatchers.IO) {
                            if (call.method == "clearMediaCache") currentEngine.clearCache()
                            else currentEngine.getCacheSizeBytes()
                        }
                        result.success(value)
                    } catch (e: Exception) {
                        result.error("CACHE_ERROR", e.message, null)
                    }
                }
                "setAudioOnlyMode" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    if (enabled) discardWatchStandby()
                    result.success(currentEngine.setAudioOnlyMode(requireSlot(call), enabled))
                }
                "markWatchTap" -> {
                    val id = call.argument<String>("videoId").orEmpty()
                    val upMs = call.argument<Number>("upMs")?.toLong()
                    val touch = upMs?.let { touches.take(it, SystemClock.uptimeMillis()) }
                    acceptedTap = touch?.let { id to it }
                    if (upMs != null) {
                        Log.i("KTUBER_WATCH_TAP", "videoId=$id tapMs=$upMs matched=${touch != null}")
                    }
                    result.success(acceptedTap != null)
                }
                "prefetchPointerDown" -> {
                    val videoId = call.argument<String>("videoId").orEmpty()
                    val role = parseRole(call.argument<String>("role"))
                    result.success(currentEngine.prefetchPointerDown(
                        videoId = videoId,
                        role = role,
                        preferVietnameseAudio = call.argument<Boolean>("preferVietnameseAudio") ?: true,
                        preferredQualityHeight = call.argument<Number>("preferredQualityHeight")?.toInt() ?: 0,
                    ))
                }
                "prefetchWatch" -> result.success(prefetchWatch(call, currentEngine))
                "preloadShorts" -> {
                    val rawList = call.argument<List<*>>("videoIds").orEmpty()
                    val ids = rawList.mapNotNull { it?.toString()?.takeIf(String::isNotBlank) }
                    result.success(currentEngine.preloadShorts(ids, call.argument<Boolean>("preferVietnameseAudio") ?: true))
                }
                "prepareNextShort" -> {
                    discardWatchStandby()
                    handlePrepareNextShort(call, currentEngine, result)
                }
                "activatePreparedShort" -> {
                    discardWatchStandby()
                    handleActivatePreparedShort(call, currentEngine, result)
                }
                "playVideo" -> handlePlayVideo(call, currentEngine, result)
                "pause" -> {
                    val slot = requireSlot(call)
                    if (slot == KtuberMedia3Engine.SLOT_SHORTS) {
                        val cancelledActiveLoad = activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS)?.also {
                            it.cancel()
                        } != null
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                        activeStandbyPreparation = null
                        if (cancelledActiveLoad) {
                            result.success(currentEngine.cancelPendingShortsLoadAndReset())
                        } else {
                            result.success(currentEngine.pause(slot))
                        }
                    } else {
                        result.success(currentEngine.pause(slot))
                    }
                }
                "resume" -> {
                    val slot = requireSlot(call)
                    if (slot == KtuberMedia3Engine.SLOT_MAIN) {
                        ensureMediaSessionBound()
                    }
                    result.success(currentEngine.resume(slot))
                }
                "stop" -> {
                    val slot = requireSlot(call)
                    activePlayJobs.remove(slot)?.cancel()
                    if (slot == KtuberMedia3Engine.SLOT_SHORTS) {
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                        slotSurfaces[KtuberMedia3Engine.SLOT_SHORTS]?.let {
                            it.width = 0
                            it.height = 0
                        }
                        slotSurfaces[KtuberMedia3Engine.SLOT_SHORTS_NEXT]?.let {
                            it.width = 0
                            it.height = 0
                        }
                    }
                    if (slot == KtuberMedia3Engine.SLOT_MAIN) {
                        discardWatchStandby()
                        slotSurfaces[slot]?.let {
                            it.width = 0
                            it.height = 0
                        }
                        onMainPlaybackChanged?.invoke(false, -1, -1)
                    }
                    result.success(currentEngine.stop(slot))
                }
                "previewSeek" -> {
                    val videoId = call.argument<String>("videoId")
                    val generation = call.argument<Number>("playGeneration")?.toLong()
                    result.success(videoId != null && generation != null &&
                        currentEngine.previewSeek(videoId, generation, call.argument<Number>("positionMs")?.toLong()))
                }
                "seekToLiveEdge" -> result.success(currentEngine.seekToLiveEdge(requireSlot(call)))
                "seekTo" -> {
                    val slot = requireSlot(call)
                    val posMs = call.argument<Number>("positionMs")?.toLong()
                    result.success(posMs != null && currentEngine.seekTo(slot, posMs))
                }
                "setPlaybackRate" -> {
                    val slot = requireSlot(call)
                    val rate = (call.argument<Number>("rate"))?.toDouble() ?: 1.0
                    result.success(currentEngine.setPlaybackRate(slot, rate))
                }
                "setLooping" -> {
                    val slot = requireSlot(call)
                    val looping = call.argument<Boolean>("looping") ?: false
                    result.success(currentEngine.setLooping(slot, looping))
                }
                "setVolume" -> {
                    val slot = requireSlot(call)
                    val volume = (call.argument<Number>("volume"))?.toDouble() ?: 1.0
                    result.success(currentEngine.setVolume(slot, volume))
                }
                "setQuality" -> {
                    val slot = requireSlot(call)
                    val maxHeight = (call.argument<Number>("maxHeight"))?.toInt() ?: 0
                    val fixedMode = call.argument<Boolean>("fixedMode") ?: false
                    result.success(currentEngine.setQuality(slot, maxHeight, fixedMode))
                }
                "setAudioTrack" -> {
                    val slot = requireSlot(call)
                    val languageCode = call.argument<String>("languageCode")
                    val trackId = call.argument<String>("trackId")
                    result.success(currentEngine.setAudioTrack(slot, languageCode, trackId))
                }
                "setEqualizer" -> {
                    val slot = requireSlot(call)
                    val rawGains = call.argument<List<*>>("gainsDb").orEmpty()
                    val gains = rawGains.mapNotNull { (it as? Number)?.toDouble() }
                    result.success(currentEngine.setEqualizer(
                        slot, gains,
                        call.argument<Int>("bassBoostStrength") ?: 0,
                        call.argument<Int>("virtualizerStrength") ?: 0,
                        call.argument<Int>("loudnessGainMb") ?: 0,
                    ))
                }
                "setSkipSilence" -> {
                    val slot = requireSlot(call)
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    result.success(currentEngine.setSkipSilence(slot, enabled))
                }
                "getTelemetry" -> {
                    val slot = requireSlot(call)
                    result.success(currentEngine.getTelemetry(slot))
                }
                "disposeSlot" -> {
                    val slot = requireSlot(call)
                    activePlayJobs.remove(slot)?.cancel()
                    releaseSlotSurface(slot, currentEngine)
                    if (slot == KtuberMedia3Engine.SLOT_SHORTS) {
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                        releaseSlotSurface(KtuberMedia3Engine.SLOT_SHORTS_NEXT, currentEngine)
                    }
                    if (slot == KtuberMedia3Engine.SLOT_MAIN) {
                        discardWatchStandby()
                        releaseMediaController()
                        onMainPlaybackChanged?.invoke(false, -1, -1)
                    }
                    result.success(currentEngine.disposeSlot(slot))
                }
                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            Log.e(TAG, "MethodCall '${call.method}' failed: ${t.javaClass.simpleName}")
            result.error("MEDIA_ENGINE_ERROR", t.message ?: "Unexpected media engine error", null)
        }
    }

    private fun handleInitialize(
        call: MethodCall,
        currentEngine: KtuberMedia3Engine,
        result: MethodChannel.Result,
    ) {
        val registry = textureRegistry
        if (registry == null) {
            result.error("NO_TEXTURE_REGISTRY", "Flutter TextureRegistry unavailable", null)
            return
        }
        val slot = requireSlot(call)
        val info = currentEngine.initializeSlot(slot)
        val activeSnapshot = currentEngine.getSlotSnapshot(slot)
        val snapWidth = (activeSnapshot?.get("width") as? Number)?.toInt() ?: 0
        val snapHeight = (activeSnapshot?.get("height") as? Number)?.toInt() ?: 0
        val entry = getOrCreateSurfaceEntry(
            slot = slot,
            registry = registry,
            currentEngine = currentEngine,
            initialWidth = snapWidth,
            initialHeight = snapHeight,
        )

        if (activeSnapshot != null) {
            val status = activeSnapshot["status"] as? String
            if (snapWidth > 0 && snapHeight > 0 && (entry.width != snapWidth || entry.height != snapHeight)) {
                entry.width = snapWidth
                entry.height = snapHeight
                runCatching { entry.producer.setSize(snapWidth, snapHeight) }
            }
            if (slot == KtuberMedia3Engine.SLOT_MAIN) {
                val isPlaying = status == KtuberMedia3Engine.STATUS_PLAYING
                onMainPlaybackChanged?.invoke(isPlaying, snapWidth, snapHeight)
                if (isPlaying || status == KtuberMedia3Engine.STATUS_LOADING) {
                    ensureMediaSessionBound()
                }
            }
            if (status == KtuberMedia3Engine.STATUS_PAUSED && entry.currentSurface?.isValid == true) {
                currentEngine.refreshPausedFrame(slot)
            }
        }

        val response = linkedMapOf<String, Any?>(
            "textureId" to entry.producer.id(),
            "transport" to info.transport,
            "hwAv1" to info.hwAv1,
            "hwVp9" to info.hwVp9,
        )
        if (activeSnapshot != null) {
            response["activeSnapshot"] = currentEngine.getSlotSnapshot(slot)
        }
        result.success(response)
    }

    private fun prefetchWatch(call: MethodCall, currentEngine: KtuberMedia3Engine): Boolean {
        if (!watchForeground) return false
        val ids = call.argument<List<String>>("videoIds").orEmpty().filter(String::isNotBlank)
        val roles = call.argument<Map<String, String>>("roles").orEmpty()
        val metadata = call.argument<Map<String, String>>("standbyMetadata")
        val height = call.argument<Number>("preferredQualityHeight")?.toInt() ?: 0
        val preferVi = call.argument<Boolean>("preferVietnameseAudio") ?: true
        val primary = ids.firstOrNull()
        val canPrepare = primary != null && metadata?.get("videoId") == primary
        val startMs = if (canPrepare) metadata?.get("startPositionMs")?.toLongOrNull() ?: 0L else 0L
        val secondary = ids.getOrNull(1)?.takeIf { canPrepare && it == metadata?.get("secondaryVideoId") }
        val retained = currentEngine.retainedWatch(preferVi, height)
        val keepPrimary = retained != null && primary == retained.videoId && startMs == 0L &&
            parseRole(roles[primary]) == PlaybackRole.WATCH && (!canPrepare || ids.size == 1 || secondary == null)
        if (keepPrimary) {
            if (!retained.isReturn) mainHandler.removeCallbacks(expireQuickReturn)
            if (ids.size == 1) {
                currentEngine.watchPreloadController.cancelActivePreloads()
                return true
            }
        } else if (retained == null || canPrepare) discardWatchStandby()
        else if (retained.videoId in ids) return false
        val epoch = watchEpoch

        fun prepare(manifest: EngineStreamManifest, alternate: Boolean) {
            val registry = textureRegistry ?: return
            if (epoch != watchEpoch || !isAttached || !watchForeground) return
            if (alternate && !currentEngine.canPrepareAlternateWatch()) return
            val slot = if (alternate) KtuberMedia3Engine.SLOT_WATCH_ALTERNATE else KtuberMedia3Engine.SLOT_WATCH_NEXT
            val request = PlayVideoRequest(
                slot = KtuberMedia3Engine.SLOT_MAIN, videoId = manifest.videoId,
                title = metadata?.get(if (alternate) "secondaryTitle" else "title"),
                author = metadata?.get(if (alternate) "secondaryAuthor" else "author"),
                thumbnailUrl = metadata?.get(if (alternate) "secondaryThumbnailUrl" else "thumbnailUrl"),
                preferredQualityHeight = height, preferVietnameseAudio = preferVi,
                startPositionMs = if (alternate) 0L else startMs,
            )
            if (!alternate) {
                mainHandler.removeCallbacks(expireWatch)
                mainHandler.postDelayed(expireWatch, WATCH_STANDBY_TTL_MS)
                watchJob?.cancel()
            } else {
                alternateWatchJob?.cancel()
            }
            val job = pluginScope.launch {
                var prepared = false
                var cancelled = false
                try {
                    getOrCreateSurfaceEntry(slot, registry, currentEngine)
                    prepared = currentEngine.prepareWatchStandby(request, manifest, alternate)
                } catch (ce: CancellationException) {
                    cancelled = true
                    throw ce
                } catch (e: Exception) {
                    Log.w(TAG, "Watch standby unavailable for ${manifest.videoId}: ${e.javaClass.simpleName}")
                } finally {
                    if (!prepared && epoch == watchEpoch) {
                        if (alternate) {
                            releaseSlotSurface(slot, currentEngine)
                            currentEngine.disposeSlot(slot)
                        } else {
                            discardWatchStandby()
                            if (!cancelled && isAttached && watchForeground && engine === currentEngine) {
                                currentEngine.prefetchWatch(
                                    videoIds = listOf(manifest.videoId),
                                    precacheFirst = true,
                                    preferVietnameseAudio = preferVi,
                                    roles = mapOf(manifest.videoId to PlaybackRole.WATCH),
                                    preferredQualityHeight = height,
                                    primaryStartPositionMs = startMs,
                                    onPrimaryReady = null,
                                )
                            }
                        }
                    }
                }
            }
            if (!alternate) {
                watchJob = job
            } else {
                alternateWatchJob = job
            }
        }

        return currentEngine.prefetchWatch(
            videoIds = ids,
            precacheFirst = call.argument<Boolean>("precacheFirst") ?: true,
            preferVietnameseAudio = preferVi,
            roles = ids.associateWith { parseRole(roles[it]) },
            preferredQualityHeight = height,
            primaryStartPositionMs = startMs,
            primaryPrepared = keepPrimary,
            onPrimaryReady = if (!canPrepare) null else { manifest ->
                if (manifest.videoId == primary) mainHandler.post { prepare(manifest, alternate = false) }
            },
            onSecondaryHeadReady = if (secondary == null) null else { manifest ->
                mainHandler.post {
                    if (epoch != watchEpoch || manifest.videoId != secondary) return@post
                    if (currentEngine.canPrepareAlternateWatch()) prepare(manifest, alternate = true)
                    else pendingAlternate = { prepare(manifest, alternate = true) }
                }
            },
        )
    }

    private fun handlePlayVideo(
        call: MethodCall,
        currentEngine: KtuberMedia3Engine,
        result: MethodChannel.Result,
    ) {
        val slot = requireSlot(call)
        val videoId = call.argument<String>("videoId")?.trim().orEmpty()
        if (videoId.isEmpty()) {
            result.error("INVALID_ARGS", "videoId is required", null)
            return
        }

        slotSurfaces[slot]?.let { entry ->
            syncAttachableSurfaceOnMain(slot, entry, currentEngine)
        }

        val gesture = if (slot == KtuberMedia3Engine.SLOT_MAIN) {
            acceptedTap.also { acceptedTap = null }?.takeIf { it.first == videoId }?.second
        } else null
        val request = PlayVideoRequest(
            slot = slot,
            videoId = videoId,
            gesture = gesture,
            role = parseRole(call.argument<String>("role")),
            title = call.argument<String>("title"),
            author = call.argument<String>("author"),
            thumbnailUrl = call.argument<String>("thumbnailUrl"),
            preferredQualityHeight = (call.argument<Number>("preferredQualityHeight"))?.toInt(),
            preferVietnameseAudio = call.argument<Boolean>("preferVietnameseAudio") ?: true,
            autoPlay = call.argument<Boolean>("autoPlay") ?: true,
            loop = call.argument<Boolean>("loop") ?: false,
            forceRefresh = call.argument<Boolean>("forceRefresh") ?: false,
            startPositionMs = call.argument<Number>("startPositionMs")?.toLong() ?: 0L,
            localUri = call.argument<String>("localUri")?.trim()?.takeIf { it.isNotEmpty() },
            isAudioOnly = call.argument<Boolean>("isAudioOnly") == true,
            privatePlayback = call.argument<Boolean>("privatePlayback") == true,
            networkRetries = call.argument<Int>("networkRetries") ?: 0,
            preferredAudioLanguage = call.argument<String>("preferredAudioLanguage"),
            fixedQuality = call.argument<Boolean>("fixedQuality") == true,
        )

        if (gesture != null) {
            Log.i("KTUBER_WATCH_START", "videoId=$videoId tapMs=${gesture.upMs} startMs=${request.startPositionMs}")
        }
        if (slot == KtuberMedia3Engine.SLOT_MAIN) {
            onMainPlaybackChanged?.invoke(false, -1, -1)
            if (request.autoPlay) {
                ensureMediaSessionBound()
            }
        }

        activePlayJobs.remove(slot)?.cancel()
        var currentJob: Job? = null
        currentJob = pluginScope.launch {
            try {
                val next = if (slot == KtuberMedia3Engine.SLOT_MAIN) currentEngine.watchActivationSlot(videoId) else null
                val hit = if (next != null && slotSurfaces[next]?.currentSurface?.isValid == true) {
                    currentEngine.tryActivateWatch(request) {
                        swapSurfaceEntriesOnMain(KtuberMedia3Engine.SLOT_MAIN, next)
                    }
                } else null
                if (hit == null) {
                    discardWatchStandbyDeferred()
                    if (slot == KtuberMedia3Engine.SLOT_MAIN) {
                        slotSurfaces[slot]?.let {
                            it.width = 0
                            it.height = 0
                        }
                    }
                    val payload = currentEngine.playVideo(request)
                    if (isAttached) result.success(payload + ("textureId" to slotSurfaces[slot]?.producer?.id()))
                } else {
                    val epoch = ++watchEpoch
                    pendingAlternate = null
                    mainHandler.removeCallbacks(expireWatch)
                    mainHandler.removeCallbacks(expireQuickReturn)
                    runCatching {
                        val retained = currentEngine.retainedWatch(
                            request.preferVietnameseAudio, request.preferredQualityHeight ?: 0,
                        )
                        if (retained != null) {
                            mainHandler.postDelayed(expireQuickReturn, KtuberMedia3Engine.QUICK_RETURN_MS)
                        }
                        if (retained == null || (next != slot && next != retained.slot)) {
                            mainHandler.postDelayed({
                                if (epoch != watchEpoch) return@postDelayed
                                if (retained == null) discardWatchStandby()
                                else if (next != null && next != slot) {
                                    releaseSlotSurface(next, currentEngine)
                                    currentEngine.disposeSlot(next)
                                }
                            }, if (next == KtuberMedia3Engine.SLOT_WATCH_ALTERNATE) 120L else 0L)
                        }
                    }.onFailure { err ->
                        Log.w(TAG, "Post-activation standby cleanup failed: ${err.javaClass.simpleName}")
                    }
                    if (isAttached) result.success(hit)
                }
            } catch (ce: CancellationException) {
                if (isAttached) {
                    result.error("SUPERSEDED", ce.message ?: "Superseded by newer playVideo request", null)
                }
            } catch (t: Throwable) {
                Log.e(TAG, "playVideo($slot, $videoId) failed: ${t.javaClass.simpleName}")
                if (isAttached) {
                    val code = (t as? InnerTubeException)?.accessErrorCode
                        ?: if (t is java.net.SocketTimeoutException) "TIMEOUT" else "PLAY_VIDEO_ERROR"
                    result.error(code, code, currentEngine.playFailureDetails(slot, videoId, t))
                }
            } finally {
                val job = currentJob
                if (job != null) {
                    activePlayJobs.remove(slot, job)
                }
            }
        }
        if (currentJob.isActive) {
            activePlayJobs[slot] = currentJob
        }
    }

    private fun handlePrepareNextShort(
        call: MethodCall,
        currentEngine: KtuberMedia3Engine,
        result: MethodChannel.Result,
    ) {
        val registry = textureRegistry
        if (registry == null) {
            result.error("NO_TEXTURE_REGISTRY", "Flutter TextureRegistry unavailable", null)
            return
        }
        val videoId = call.argument<String>("videoId")?.trim().orEmpty()
        if (videoId.isEmpty()) {
            result.error("INVALID_ARGS", "videoId is required", null)
            return
        }

        if (!currentEngine.canPreloadShortsBytes()) {
            result.success(null)
            return
        }
        val standbySlot = KtuberMedia3Engine.SLOT_SHORTS_NEXT
        getOrCreateSurfaceEntry(
            slot = standbySlot,
            registry = registry,
            currentEngine = currentEngine,
        )

        val request = PrepareNextShortRequest(
            videoId = videoId,
            title = call.argument<String>("title"),
            author = call.argument<String>("author"),
            thumbnailUrl = call.argument<String>("thumbnailUrl"),
            preferVietnameseAudio = call.argument<Boolean>("preferVietnameseAudio") ?: true,
        )

        activePlayJobs.remove(standbySlot)?.cancel()
        var currentJob: Job? = null
        currentJob = pluginScope.launch {
            try {
                val payload = currentEngine.prepareNextShort(request)
                if (isAttached) result.success(payload)
            } catch (ce: CancellationException) {
                if (isAttached) {
                    result.error("SUPERSEDED", ce.message ?: "Superseded prepareNextShort request", null)
                }
            } catch (t: Throwable) {
                Log.w(TAG, "prepareNextShort($videoId) failed: ${t.javaClass.simpleName}")
                if (isAttached) {
                    result.error("PREPARE_NEXT_SHORT_ERROR", t.message ?: "Failed to prepare next Short", null)
                }
            } finally {
                val job = currentJob
                if (job != null) {
                    activePlayJobs.remove(standbySlot, job)
                    if (activeStandbyPreparation?.second === job) activeStandbyPreparation = null
                }
            }
        }
        if (currentJob.isActive) {
            activeStandbyPreparation = videoId to currentJob
            activePlayJobs[standbySlot] = currentJob
        }
    }

    private fun handleActivatePreparedShort(
        call: MethodCall,
        currentEngine: KtuberMedia3Engine,
        result: MethodChannel.Result,
    ) {
        val videoId = call.argument<String>("videoId")?.trim().orEmpty()
        if (videoId.isEmpty()) {
            result.error("INVALID_ARGS", "videoId is required", null)
            return
        }

        val activeSlot = KtuberMedia3Engine.SLOT_SHORTS
        val standbySlot = KtuberMedia3Engine.SLOT_SHORTS_NEXT
        val registry = textureRegistry
        if (registry != null) {
            getOrCreateSurfaceEntry(
                slot = activeSlot,
                registry = registry,
                currentEngine = currentEngine,
            )
        }
        slotSurfaces[standbySlot]?.let { standbyEntry ->
            syncAttachableSurfaceOnMain(standbySlot, standbyEntry, currentEngine, clearOnInvalid = true)
        }

        val forceRefresh = call.argument<Boolean>("forceRefresh") ?: false
        val request = ActivatePreparedShortRequest(
            videoId = videoId,
            title = call.argument<String>("title"),
            author = call.argument<String>("author"),
            thumbnailUrl = call.argument<String>("thumbnailUrl"),
            preferVietnameseAudio = call.argument<Boolean>("preferVietnameseAudio") ?: true,
            loop = call.argument<Boolean>("loop") ?: true,
            forceRefresh = forceRefresh,
        )

        activePlayJobs.remove(activeSlot)?.cancel()
        val matchingStandbyJob = if (forceRefresh) {
            activePlayJobs.remove(standbySlot)?.cancel()
            activeStandbyPreparation = null
            null
        } else {
            activeStandbyPreparation?.let { (preparingId, job) ->
                job.takeIf { preparingId == videoId && activePlayJobs[standbySlot] === job }
            }.also { matched ->
                if (matched == null) activePlayJobs.remove(standbySlot)?.cancel()
            }
        }
        var currentJob: Job? = null
        currentJob = pluginScope.launch {
            try {
                var timedOutStandbyJob: Job? = null
                if (matchingStandbyJob != null) {
                    val finished = withTimeoutOrNull(STANDBY_HANDOFF_TIMEOUT_MS) { matchingStandbyJob.join() } != null
                    if (finished) {
                        activePlayJobs.remove(standbySlot)?.cancel()
                    } else {
                        timedOutStandbyJob = matchingStandbyJob
                        activeStandbyPreparation = null
                        if (activePlayJobs[standbySlot] === matchingStandbyJob) {
                            activePlayJobs.remove(standbySlot, matchingStandbyJob)
                        }
                    }
                }
                val payload = try {
                    currentEngine.activatePreparedShort(
                        request = request,
                        onShortsSlotsSwappedOnMain = {
                            swapSurfaceEntriesOnMain(KtuberMedia3Engine.SLOT_SHORTS, KtuberMedia3Engine.SLOT_SHORTS_NEXT)
                        },
                    )
                } finally {
                    timedOutStandbyJob?.cancel()
                }
                if (isAttached) result.success(payload)
            } catch (ce: CancellationException) {
                if (isAttached) {
                    result.error("SUPERSEDED", ce.message ?: "Superseded activatePreparedShort request", null)
                }
            } catch (t: Throwable) {
                Log.e(TAG, "activatePreparedShort($videoId) failed: ${t.javaClass.simpleName}")
                if (isAttached) {
                    result.error("ACTIVATE_SHORT_ERROR", "Failed to activate Short",
                        currentEngine.playFailureDetails(activeSlot, videoId, t))
                }
            } finally {
                val job = currentJob
                if (job != null) {
                    activePlayJobs.remove(activeSlot, job)
                }
            }
        }
        if (currentJob.isActive) {
            activePlayJobs[activeSlot] = currentJob
        }
    }

    private fun swapSurfaceEntriesOnMain(active: String, standby: String) {
        val oldActive = slotSurfaces.remove(active)
        val oldStandby = slotSurfaces.remove(standby)
        if (oldStandby != null) {
            oldStandby.slot = active
            slotSurfaces[active] = oldStandby
        }
        if (oldActive != null) {
            oldActive.slot = standby
            slotSurfaces[standby] = oldActive
        }
    }

    private fun getOrCreateSurfaceEntry(
        slot: String,
        registry: TextureRegistry,
        currentEngine: KtuberMedia3Engine,
        initialWidth: Int = 0,
        initialHeight: Int = 0,
    ): SlotSurfaceEntry {
        slotSurfaces[slot]?.let { existing ->
            if (initialWidth > 0 && initialHeight > 0 &&
                (existing.width != initialWidth || existing.height != initialHeight)
            ) {
                existing.width = initialWidth
                existing.height = initialHeight
                runCatching { existing.producer.setSize(initialWidth, initialHeight) }
            }
            syncAttachableSurfaceOnMain(slot, existing, currentEngine)
            return existing
        }

        val producer = registry.createSurfaceProducer()
        val entry = SlotSurfaceEntry(
            slot = slot,
            producer = producer,
            width = initialWidth.coerceAtLeast(0),
            height = initialHeight.coerceAtLeast(0),
        )
        if (initialWidth > 0 && initialHeight > 0) {
            runCatching { producer.setSize(initialWidth, initialHeight) }
        }

        producer.setCallback(
            object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    runOnMainImmediately {
                        val currentSlot = entry.slot
                        if (slotSurfaces[currentSlot] !== entry) return@runOnMainImmediately
                        if (entry.width > 0 && entry.height > 0) {
                            runCatching { producer.setSize(entry.width, entry.height) }
                        }
                        val previousSurface = entry.currentSurface
                        val freshSurface = runCatching { producer.surface }.getOrNull()
                        val validSurface = entry.surfaceState.onSurfaceAvailable(freshSurface)
                        if (validSurface != null) {
                            currentEngine.setVideoSurface(currentSlot, validSurface, textureId = producer.id())
                            currentEngine.refreshPausedFrame(currentSlot)
                        } else {
                            if (previousSurface != null) {
                                currentEngine.clearVideoSurface(currentSlot, previousSurface)
                            }
                            currentEngine.setSlotTextureId(currentSlot, producer.id())
                        }
                    }
                }

                override fun onSurfaceCleanup() {
                    val capturedSlot = entry.slot
                    val snapshot = entry.surfaceState.snapshot()
                    runOnMainBlocking(timeoutMs = 1_000L) {
                        if (!entry.surfaceState.onSurfaceCleanup(snapshot.epoch)) {
                            return@runOnMainBlocking
                        }
                        val currentSlot = entry.slot
                        if (slotSurfaces[currentSlot] === entry) {
                            if (snapshot.surface != null) {
                                currentEngine.clearVideoSurface(currentSlot, snapshot.surface)
                            }
                        } else if (snapshot.surface != null && slotSurfaces[capturedSlot] !== entry) {
                            currentEngine.clearVideoSurface(capturedSlot, snapshot.surface)
                        }
                    }
                }
            },
        )

        val initialSurface = runCatching { producer.surface }.getOrNull()?.takeIf { it.isValid }
        entry.currentSurface = initialSurface
        slotSurfaces[slot] = entry
        if (initialSurface != null) {
            currentEngine.setVideoSurface(slot, initialSurface, textureId = producer.id())
        } else {
            currentEngine.setSlotTextureId(slot, producer.id())
        }
        return entry
    }

    private fun syncAttachableSurfaceOnMain(
        slot: String,
        entry: SlotSurfaceEntry,
        currentEngine: KtuberMedia3Engine,
        clearOnInvalid: Boolean = true,
    ) {
        val previousSurface = entry.currentSurface
        val validSurface = entry.surfaceState.resolveAttachableSurface {
            runCatching { entry.producer.surface }.getOrNull()
        }
        if (validSurface != null) {
            currentEngine.setVideoSurface(slot, validSurface, textureId = entry.producer.id())
        } else {
            if (clearOnInvalid && previousSurface != null) {
                currentEngine.clearVideoSurface(slot, previousSurface)
            }
            currentEngine.setSlotTextureId(slot, entry.producer.id())
        }
    }

    private fun releaseSlotSurface(slot: String, currentEngine: KtuberMedia3Engine) {
        val entry = slotSurfaces.remove(slot) ?: return
        val capturedSurface = entry.surfaceState.release()
        currentEngine.clearVideoSurface(slot, capturedSurface)
        runCatching { entry.producer.release() }
    }

    private var bindFailures = 0
    private val retryBinding = Runnable { ensureMediaSessionBound() }

    private fun bindingFailed(error: Throwable) {
        Log.w(TAG, "MediaSession connection failed", error)
        mediaControllerFuture = null
        if (++bindFailures <= 3) {
            mainHandler.postDelayed(retryBinding, 500L * bindFailures)
        } else {
            Log.e(TAG, "Background media controls unavailable after retries")
            bindFailures = 0
        }
    }

    private fun releaseMediaController() {
        mainHandler.removeCallbacks(retryBinding)
        bindFailures = 0
        mediaControllerFuture?.let { future ->
            runCatching { MediaController.releaseFuture(future) }
        }
        mediaControllerFuture = null
    }

    private fun ensureMediaSessionBound() {
        val context = appContext ?: return
        mainHandler.removeCallbacks(retryBinding)
        val existing = mediaControllerFuture
        if (existing != null && !existing.isCancelled) {
            val stillValid = if (existing.isDone) {
                runCatching { existing.get().isConnected }.getOrDefault(false)
            } else {
                true
            }
            if (stillValid) return
            runCatching { MediaController.releaseFuture(existing) }
            mediaControllerFuture = null
        }
        runCatching {
            val token = SessionToken(context, ComponentName(context, KtuberMediaSessionService::class.java))
            val future = MediaController.Builder(context, token).buildAsync()
            mediaControllerFuture = future
            future.addListener(
                {
                    if (mediaControllerFuture === future) {
                        runCatching {
                            check(future.get().isConnected) { "MediaController disconnected" }
                            bindFailures = 0
                        }.onFailure(::bindingFailed)
                    }
                },
                ContextCompat.getMainExecutor(context),
            )
        }.onFailure(::bindingFailed)
    }

    private fun requireSlot(call: MethodCall): String {
        val raw = call.argument<String>("slot")?.lowercase()?.trim()
        return when (raw) {
            KtuberMedia3Engine.SLOT_SHORTS -> KtuberMedia3Engine.SLOT_SHORTS
            else -> KtuberMedia3Engine.SLOT_MAIN
        }
    }

    private fun runOnMainImmediately(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun runOnMainBlocking(timeoutMs: Long, block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
            return
        }
        val latch = CountDownLatch(1)
        mainHandler.post {
            try {
                block()
            } finally {
                latch.countDown()
            }
        }
        runCatching { latch.await(timeoutMs, TimeUnit.MILLISECONDS) }
    }

    private fun parseRole(raw: String?): PlaybackRole {
        return when (raw?.lowercase()?.trim()) {
            "shorts" -> PlaybackRole.SHORTS
            "live" -> PlaybackRole.LIVE
            else -> PlaybackRole.WATCH
        }
    }

    companion object {
        private const val TAG = "KtuberPlayerPlugin"
        private const val PO_TOKEN_WARMUP_DELAY_MS = 1_200L
        private const val STANDBY_HANDOFF_TIMEOUT_MS = 450L
        private const val WATCH_STANDBY_TTL_MS = 120_000L
        private const val DEFERRED_STANDBY_TEARDOWN_MS = 250L
        const val METHOD_CHANNEL = "com.ktuber.ktuber/media_engine"
        const val EVENT_CHANNEL = "com.ktuber.ktuber/media_engine_events"
    }
}

internal class SlotSurfaceState<S : Any>(
    private val isValidSurface: (S) -> Boolean,
) {
    data class SurfaceSnapshot<S : Any>(val surface: S?, val epoch: Long)

    @Volatile var currentSurface: S? = null
    @Volatile var surfaceEpoch: Long = 0L
    @Volatile var isCleanedUp: Boolean = false
        private set

    @Synchronized
    fun snapshot(): SurfaceSnapshot<S> = SurfaceSnapshot(currentSurface, surfaceEpoch)

    @Synchronized
    fun resolveAttachableSurface(fetchProducerSurface: () -> S?): S? {
        if (isCleanedUp) return null
        val existing = currentSurface?.takeIf(isValidSurface)
        if (existing != null) return existing
        val fetched = fetchProducerSurface()?.takeIf(isValidSurface)
        if (fetched != null) {
            if (currentSurface !== fetched) surfaceEpoch++
            currentSurface = fetched
            return fetched
        }
        currentSurface = null
        return null
    }

    @Synchronized
    fun onSurfaceAvailable(freshSurface: S?): S? {
        isCleanedUp = false
        surfaceEpoch++
        val valid = freshSurface?.takeIf(isValidSurface)
        currentSurface = valid
        return valid
    }

    @Synchronized
    fun onSurfaceCleanup(capturedEpoch: Long): Boolean {
        if (surfaceEpoch != capturedEpoch) return false
        isCleanedUp = true
        currentSurface = null
        return true
    }

    @Synchronized
    fun release(): S? {
        val captured = currentSurface
        surfaceEpoch++
        isCleanedUp = false
        currentSurface = null
        return captured
    }
}
