package com.ktuber.ktuber

import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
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
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.player.ActivatePreparedShortRequest
import com.ktuber.mediaengine.player.EngineEventListener
import com.ktuber.mediaengine.player.KtuberEngineHolder
import com.ktuber.mediaengine.player.KtuberMedia3Engine
import com.ktuber.mediaengine.player.PlayVideoRequest
import com.ktuber.mediaengine.player.PrepareNextShortRequest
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

/**
 * Flutter Platform Channel bridge implementing the exact frozen contract in
 * `option_b_plus_contract.md`:
 * - MethodChannel: `"com.ktuber.ktuber/media_engine"`
 * - EventChannel:  `"com.ktuber.ktuber/media_engine_events"`
 *
 * Manages one Impeller/Android [TextureRegistry.SurfaceProducer] per slot (`"main"`, `"shorts"`)
 * with full background/PiP surface lifecycle re-attachment (`onSurfaceAvailable` / `onSurfaceCleanup`)
 * so returning from background or PiP NEVER produces a black screen or interrupts audio.
 */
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
        var currentSurface: Surface? = null,
        var width: Int = 0,
        var height: Int = 0,
    )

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

        // Defer WebView-backed PoToken warm-up ~1.2s after attach so it never contends with
        // Flutter cold-start Frame 1 rendering.
        mainHandler.removeCallbacks(deferredPoTokenWarmupRunnable)
        mainHandler.postDelayed(deferredPoTokenWarmupRunnable, PO_TOKEN_WARMUP_DELAY_MS)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        isAttached = false
        mainHandler.removeCallbacks(deferredPoTokenWarmupRunnable)
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        downloaderChannel?.setMethodCallHandler(null)
        downloaderChannel = null
        KtuberDownloadService.onDownloadTimeout = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null

        engine?.removeListener(this)

        // Cancel in-flight playVideo coroutines, pause active Shorts, and release idle standby Shorts
        // so zero surplus HW MediaCodec instances survive Activity detach.
        // Never pause "main" so real Background Play continues seamlessly via KtuberMediaSessionService.
        activePlayJobs.values.forEach { it.cancel() }
        activePlayJobs.clear()
        activeStandbyPreparation = null
        engine?.pause(KtuberMedia3Engine.SLOT_SHORTS)
        engine?.releaseStandbyShorts()

        // Detach Flutter surfaces and clear stale textureIds without halting background audio on "main".
        for ((slot, entry) in slotSurfaces) {
            engine?.clearVideoSurface(slot, entry.currentSurface)
            engine?.setSlotTextureId(slot, null)
            entry.currentSurface = null
            runCatching { entry.producer.release() }
        }
        slotSurfaces.clear()

        releaseMediaController()

        pluginScope.cancel()
        textureRegistry = null
        appContext = null
    }

    /**
     * Ensures a Flutter [TextureRegistry.SurfaceProducer] exists and is attached to [slot].
     * Used by `MainActivity`'s `--es bench_video_id` CLI benchmark hook so video decoding and
     * `T6_FirstFrameRendered` / `KTUBER_TTFF` fire even before Dart invokes `initialize`.
     */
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
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onEngineEvent(event: Map<String, Any?>) {
        runOnMainImmediately {
            eventSink?.success(event)
            if (event["slot"] == KtuberMedia3Engine.SLOT_MAIN && event["type"] == "firstFrame") {
                // Permission UI must not compete with player startup or the first frame.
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
                "getCachedManifestFormats" -> result.success(
                    currentEngine.getCachedManifestFormats(call.argument<String>("videoId").orEmpty())?.let {
                        mapOf(
                            "videoId" to it.videoId,
                            "isLive" to it.isLive,
                            "approxDurationMs" to it.durationMs,
                            "videoStreams" to it.videoStreams.map(::downloadFormat),
                            "audioStreams" to it.audioStreams.map(::downloadFormat),
                            "progressiveStreams" to it.progressiveStreams.map(::downloadFormat),
                        )
                    },
                )
                "clearMediaCache", "getCacheSizeBytes" -> pluginScope.launch {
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
                "setAudioOnlyMode" -> result.success(
                    currentEngine.setAudioOnlyMode(requireSlot(call), call.argument<Boolean>("enabled") == true),
                )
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
                "prefetchWatch" -> {
                    val rawList = call.argument<List<*>>("videoIds").orEmpty()
                    val ids = rawList.mapNotNull { it?.toString()?.takeIf(String::isNotBlank) }
                    val roles = call.argument<Map<*, *>>("roles").orEmpty()
                    result.success(currentEngine.prefetchWatch(
                        videoIds = ids,
                        precacheFirst = call.argument<Boolean>("precacheFirst") ?: true,
                        preferVietnameseAudio = call.argument<Boolean>("preferVietnameseAudio") ?: true,
                        roles = ids.associate { it to parseRole(roles[it] as? String) },
                        preferredQualityHeight = call.argument<Number>("preferredQualityHeight")?.toInt() ?: 0,
                    ))
                }
                "preloadShorts" -> {
                    val rawList = call.argument<List<*>>("videoIds").orEmpty()
                    val ids = rawList.mapNotNull { it?.toString()?.takeIf(String::isNotBlank) }
                    result.success(currentEngine.preloadShorts(ids, call.argument<Boolean>("preferVietnameseAudio") ?: true))
                }
                "prepareNextShort" -> handlePrepareNextShort(call, currentEngine, result)
                "activatePreparedShort" -> handleActivatePreparedShort(call, currentEngine, result)
                "playVideo" -> handlePlayVideo(call, currentEngine, result)
                "pause" -> {
                    val slot = requireSlot(call)
                    if (slot == KtuberMedia3Engine.SLOT_SHORTS) {
                        activePlayJobs.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)?.cancel()
                    }
                    result.success(currentEngine.pause(slot))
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
                        slotSurfaces[slot]?.let {
                            it.width = 0
                            it.height = 0
                        }
                        onMainPlaybackChanged?.invoke(false, -1, -1)
                    }
                    result.success(currentEngine.stop(slot))
                }
                "seekTo" -> {
                    val slot = requireSlot(call)
                    val posMs = (call.argument<Number>("positionMs"))?.toLong() ?: 0L
                    result.success(currentEngine.seekTo(slot, posMs))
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
                    result.success(currentEngine.setQuality(slot, maxHeight))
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
                    ))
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
                        releaseMediaController()
                        onMainPlaybackChanged?.invoke(false, -1, -1)
                    }
                    result.success(currentEngine.disposeSlot(slot))
                }
                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            Log.e(TAG, "MethodCall '${call.method}' failed: ${t.message}", t)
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
            response["activeSnapshot"] = activeSnapshot
        }
        result.success(response)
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

        // Ensure surface exists & is valid/attached if slot was already initialized.
        slotSurfaces[slot]?.let { entry ->
            val validSurface = entry.currentSurface?.takeIf { it.isValid }
                ?: runCatching { entry.producer.surface }.getOrNull()?.takeIf { it.isValid }
            if (validSurface != null) {
                entry.currentSurface = validSurface
                currentEngine.setVideoSurface(slot, validSurface, textureId = entry.producer.id())
            } else {
                currentEngine.setSlotTextureId(slot, entry.producer.id())
            }
        }

        val request = PlayVideoRequest(
            slot = slot,
            videoId = videoId,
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
        )

        if (slot == KtuberMedia3Engine.SLOT_MAIN) {
            slotSurfaces[slot]?.let {
                it.width = 0
                it.height = 0
            }
            onMainPlaybackChanged?.invoke(false, -1, -1)
            if (request.autoPlay) {
                ensureMediaSessionBound()
            }
        }

        // Immediately cancel any previous in-flight playVideo job on this slot so stale
        // InnerTube network requests are aborted without starving the newly tapped video.
        activePlayJobs.remove(slot)?.cancel()
        var currentJob: Job? = null
        currentJob = pluginScope.launch {
            try {
                val payload = currentEngine.playVideo(request)
                if (isAttached) result.success(payload)
            } catch (ce: CancellationException) {
                if (isAttached) {
                    result.error("SUPERSEDED", ce.message ?: "Superseded by newer playVideo request", null)
                }
            } catch (t: Throwable) {
                Log.e(TAG, "playVideo($slot, $videoId) failed: ${t.message}", t)
                if (isAttached) {
                    result.error("PLAY_VIDEO_ERROR", t.message ?: "Failed to play video", null)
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
                Log.w(TAG, "prepareNextShort($videoId) failed: ${t.message}", t)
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
            val validSurface = standbyEntry.currentSurface?.takeIf { it.isValid }
                ?: runCatching { standbyEntry.producer.surface }.getOrNull()?.takeIf { it.isValid }
            if (validSurface != null) {
                standbyEntry.currentSurface = validSurface
                currentEngine.setVideoSurface(standbySlot, validSurface, textureId = standbyEntry.producer.id())
            } else {
                currentEngine.setSlotTextureId(standbySlot, standbyEntry.producer.id())
            }
        }

        val request = ActivatePreparedShortRequest(
            videoId = videoId,
            title = call.argument<String>("title"),
            author = call.argument<String>("author"),
            thumbnailUrl = call.argument<String>("thumbnailUrl"),
            preferVietnameseAudio = call.argument<Boolean>("preferVietnameseAudio") ?: true,
            loop = call.argument<Boolean>("loop") ?: true,
        )

        activePlayJobs.remove(activeSlot)?.cancel()
        val matchingStandbyJob = activeStandbyPreparation?.let { (preparingId, job) ->
            job.takeIf { preparingId == videoId && activePlayJobs[standbySlot] === job }
        }
        if (matchingStandbyJob == null) activePlayJobs.remove(standbySlot)?.cancel()
        var currentJob: Job? = null
        currentJob = pluginScope.launch {
            try {
                if (matchingStandbyJob != null) {
                    withTimeoutOrNull(STANDBY_HANDOFF_TIMEOUT_MS) { matchingStandbyJob.join() }
                    // Clear a timed-out match or a superseding preparation before the engine
                    // swaps the slots. A completed match has already removed itself.
                    activePlayJobs.remove(standbySlot)?.cancel()
                }
                val payload = currentEngine.activatePreparedShort(
                    request = request,
                    onShortsSlotsSwappedOnMain = {
                        swapShortsSurfaceEntriesOnMain()
                    },
                )
                if (isAttached) result.success(payload)
            } catch (ce: CancellationException) {
                if (isAttached) {
                    result.error("SUPERSEDED", ce.message ?: "Superseded activatePreparedShort request", null)
                }
            } catch (t: Throwable) {
                Log.e(TAG, "activatePreparedShort($videoId) failed: ${t.message}", t)
                if (isAttached) {
                    result.error("ACTIVATE_SHORT_ERROR", t.message ?: "Failed to activate Short", null)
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

    private fun swapShortsSurfaceEntriesOnMain() {
        val oldActive = slotSurfaces.remove(KtuberMedia3Engine.SLOT_SHORTS)
        val oldStandby = slotSurfaces.remove(KtuberMedia3Engine.SLOT_SHORTS_NEXT)
        if (oldStandby != null) {
            oldStandby.slot = KtuberMedia3Engine.SLOT_SHORTS
            slotSurfaces[KtuberMedia3Engine.SLOT_SHORTS] = oldStandby
        }
        if (oldActive != null) {
            oldActive.slot = KtuberMedia3Engine.SLOT_SHORTS_NEXT
            slotSurfaces[KtuberMedia3Engine.SLOT_SHORTS_NEXT] = oldActive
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
            val surface = existing.currentSurface?.takeIf { it.isValid }
                ?: runCatching { existing.producer.surface }.getOrNull()?.takeIf { it.isValid }
            if (surface != null) {
                existing.currentSurface = surface
                currentEngine.setVideoSurface(slot, surface, textureId = existing.producer.id())
            } else {
                currentEngine.setSlotTextureId(slot, existing.producer.id())
            }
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

        // Flutter 3.41.9 SurfaceProducer.Callback:
        // Execute SYNCHRONOUSLY when already on the main looper!
        // Always read `entry.slot` dynamically so atomic Shorts active <-> standby swaps
        // continue re-attaching / cleaning up the correct ExoPlayer slot across background/PiP.
        producer.setCallback(
            object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    runOnMainImmediately {
                        val currentSlot = entry.slot
                        if (slotSurfaces[currentSlot] !== entry) return@runOnMainImmediately
                        if (entry.width > 0 && entry.height > 0) {
                            runCatching { producer.setSize(entry.width, entry.height) }
                        }
                        val freshSurface = runCatching { producer.surface }.getOrNull()
                        entry.currentSurface = freshSurface
                        currentEngine.setVideoSurface(currentSlot, freshSurface, textureId = producer.id())
                        // When returning from background/PiP while paused, MediaCodec will not
                        // emit a new frame to the fresh ImageReader until nudged. Perform a 1 ms
                        // exact seek (bypassing ExoPlayer's same-ms no-op short-circuit) to repaint
                        // the paused frame while suppressing transient buffering spinner flashes.
                        if (freshSurface != null && freshSurface.isValid) {
                            currentEngine.refreshPausedFrame(currentSlot)
                        }
                    }
                }

                override fun onSurfaceCleanup() {
                    // MUST complete before ImageReaderSurfaceProducer.cleanup() closes its ImageReaders.
                    runOnMainBlocking(timeoutMs = 1_000L) {
                        val currentSlot = entry.slot
                        val staleSurface = entry.currentSurface
                        entry.currentSurface = null
                        if (slotSurfaces[currentSlot] === entry) {
                            currentEngine.clearVideoSurface(currentSlot, staleSurface)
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

    private fun releaseSlotSurface(slot: String, currentEngine: KtuberMedia3Engine) {
        val entry = slotSurfaces.remove(slot) ?: return
        currentEngine.clearVideoSurface(slot, entry.currentSurface)
        entry.currentSurface = null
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

    /**
     * Binds to [KtuberMediaSessionService] via Media3 [MediaController] while the Activity is
     * in the foreground so Android cleanly promotes the service for Background Play.
     */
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
        const val METHOD_CHANNEL = "com.ktuber.ktuber/media_engine"
        const val EVENT_CHANNEL = "com.ktuber.ktuber/media_engine_events"
    }
}
