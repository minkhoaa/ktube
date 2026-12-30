package com.ktuber.mediaengine.player

import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

data class WatchGesture(val downMs: Long, val upMs: Long)

class WatchTouches {
    private val releases = ArrayDeque<WatchGesture>()

    fun record(gesture: WatchGesture) {
        if (releases.size == 8) releases.removeFirst()
        releases.addLast(gesture)
    }

    fun take(upMs: Long, nowMs: Long): WatchGesture? {
        if (nowMs - upMs !in 0L..10_000L) return null
        val touch = releases.firstOrNull { it.upMs == upMs } ?: return null
        releases.remove(touch)
        return touch
    }

    fun clear() = releases.clear()
}

data class TelemetrySnapshot(
    val slot: String,
    val videoId: String,
    val t0PointerDownMs: Long?,
    val t1TapMs: Long?,
    val t2PlayerJsonMs: Long?,
    val t3Prewarm204Ms: Long?,
    val t4FirstByteMs: Long?,
    val t5DecoderInitMs: Long?,
    val t6FirstFrameRenderedMs: Long?,
    val ttffMs: Long?,
    val ttffFromPointerDownMs: Long?,
    val pointerToTapMs: Long?,
    val tapToPlayerJsonMs: Long?,
    val playerJsonToFirstByteMs: Long?,
    val firstByteToDecoderInitMs: Long?,
    val decoderInitToFirstFrameMs: Long?,
    val codec: String?,
    val protocol: String?,
    val transport: String?,
    val clientUsed: String?,
    val sourceProvider: String?,
    val poTokenPresent: Boolean,
    val manifestCacheHit: Boolean,
    val extractLatencyMs: Long?,
    val preDecodedHit: Boolean = false,
    val visitorDataWaitMs: Long? = null,
    val attemptedClients: List<String> = emptyList(),
    val decoderInitDurationMs: Long? = null,
    val standbyBufferingHit: Boolean = false,
    val retryCount: Int = 0,
    val recovered403: Boolean = false,
    val initialVideoItag: Int? = null,
    val initialVideoHeight: Int? = null,
    val hasTouch: Boolean = false,
    val sourceAttemptId: Int = 0,
    val playGeneration: Long = 0L,
    val presentationType: String? = null,
    val resolvedLifecycle: String? = null,
    val loadFailureCount: Int = 0,
    val lastLoadErrorHttpStatus: Int? = null,
    val lastLoadErrorResourceType: String? = null,
    val lastTerminalErrorCode: String? = null,
    val recoveryConfirmed: Boolean = false,
    val recoveryAdvanced: Boolean = false,
    val cacheRoute: String? = null,
    val rangeRewritten: Boolean? = null,
    val initialFailureStage: String? = null,
    val initialFailureHttpStatus: Int? = null,
    val initialFailureResourceType: String? = null,
    val discontinuityCount: Int = 0,
    val sabrRequests: Int = 0,
    val sabrRedirects: Int = 0,
    val sabrReloads: Int = 0,
    val sabrBackoffMs: Long = 0L,
    val sabrSpsStatus: Int? = null,
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "slot" to slot,
        "videoId" to videoId,
        "hasTouch" to hasTouch,
        "T0_PointerDown" to t0PointerDownMs,
        "T1_Tap" to t1TapMs,
        "T2_PlayerJson" to t2PlayerJsonMs,
        "T3_Prewarm204" to t3Prewarm204Ms,
        "T4_FirstByte" to t4FirstByteMs,
        "T5_DecoderInit" to t5DecoderInitMs,
        "T6_FirstFrameRendered" to t6FirstFrameRenderedMs,
        "ttffMs" to ttffMs,
        "ttffFromPointerDownMs" to ttffFromPointerDownMs,
        "pointerToTapMs" to pointerToTapMs,
        "tapToPlayerJsonMs" to tapToPlayerJsonMs,
        "playerJsonToFirstByteMs" to playerJsonToFirstByteMs,
        "firstByteToDecoderInitMs" to firstByteToDecoderInitMs,
        "decoderInitToFirstFrameMs" to decoderInitToFirstFrameMs,
        "codec" to PlaybackTelemetry.sanitizeDiagnosticText(codec),
        "protocol" to PlaybackTelemetry.sanitizeDiagnosticText(protocol),
        "transport" to PlaybackTelemetry.sanitizeDiagnosticText(transport),
        "clientUsed" to PlaybackTelemetry.sanitizeDiagnosticText(clientUsed),
        "sourceProvider" to PlaybackTelemetry.sanitizeDiagnosticText(sourceProvider),
        "poTokenPresent" to poTokenPresent,
        "manifestCacheHit" to manifestCacheHit,
        "extractLatencyMs" to extractLatencyMs,
        "preDecodedHit" to preDecodedHit,
        "visitorDataWaitMs" to visitorDataWaitMs,
        "attemptedClients" to attemptedClients.mapNotNull(PlaybackTelemetry::sanitizeDiagnosticText),
        "decoderInitDurationMs" to decoderInitDurationMs,
        "standbyBufferingHit" to standbyBufferingHit,
        "retryCount" to retryCount,
        "recovered403" to recovered403,
        "initialVideoItag" to initialVideoItag,
        "initialVideoHeight" to initialVideoHeight,
        "sourceAttemptId" to sourceAttemptId,
        "playGeneration" to playGeneration,
        "presentationType" to PlaybackTelemetry.sanitizeDiagnosticText(presentationType),
        "resolvedLifecycle" to PlaybackTelemetry.sanitizeDiagnosticText(resolvedLifecycle),
        "loadFailureCount" to loadFailureCount,
        "lastLoadErrorHttpStatus" to lastLoadErrorHttpStatus,
        "lastLoadErrorResourceType" to PlaybackTelemetry.sanitizeDiagnosticText(lastLoadErrorResourceType),
        "lastTerminalErrorCode" to PlaybackTelemetry.sanitizeDiagnosticText(lastTerminalErrorCode),
        "recoveryConfirmed" to recoveryConfirmed,
        "recoveryAdvanced" to recoveryAdvanced,
        "cacheRoute" to PlaybackTelemetry.sanitizeDiagnosticText(cacheRoute),
        "rangeRewritten" to rangeRewritten,
        "initialFailureStage" to PlaybackTelemetry.sanitizeDiagnosticText(initialFailureStage),
        "initialFailureHttpStatus" to initialFailureHttpStatus,
        "initialFailureResourceType" to PlaybackTelemetry.sanitizeDiagnosticText(initialFailureResourceType),
        "discontinuityCount" to discontinuityCount,
        "sabrRequests" to sabrRequests,
        "sabrRedirects" to sabrRedirects,
        "sabrReloads" to sabrReloads,
        "sabrBackoffMs" to sabrBackoffMs,
        "sabrSpsStatus" to sabrSpsStatus,
    )

    fun toJsonString(): String {
        val obj = JSONObject()
        for ((key, value) in toMap()) {
            obj.put(key, if (value is List<*>) JSONArray(value) else value ?: JSONObject.NULL)
        }
        return obj.toString()
    }
}

class PlaybackTelemetry(
    private val clockMs: () -> Long = {
        runCatching { SystemClock.uptimeMillis() }.getOrElse { System.currentTimeMillis() }
    },
    private val logger: (tag: String, message: String) -> Unit = { tag, msg ->
        runCatching { Log.i(tag, msg) }
    },
) {
    private class MutableSlotSession(
        val slot: String,
        val videoId: String,
        var t0PointerDownMs: Long? = null,
        var t1TapMs: Long? = null,
        var t2PlayerJsonMs: Long? = null,
        var t3Prewarm204Ms: Long? = null,
        var t4FirstByteMs: Long? = null,
        var t5DecoderInitMs: Long? = null,
        var t6FirstFrameRenderedMs: Long? = null,
        var codec: String? = null,
        var protocol: String? = null,
        var transport: String? = null,
        var clientUsed: String? = null,
        var sourceProvider: String? = null,
        var poTokenPresent: Boolean = false,
        var manifestCacheHit: Boolean = false,
        var extractLatencyMs: Long? = null,
        var preDecodedHit: Boolean = false,
        var firstFrameEmitted: Boolean = false,
        var playingEmitted: Boolean = false,
        var firstPositionMs: Long? = null,
        var progressEmitted: Boolean = false,
        var hasTouch: Boolean = false,
        var visitorDataWaitMs: Long? = null,
        var attemptedClients: List<String> = emptyList(),
        var decoderInitDurationMs: Long? = null,
        var standbyBufferingHit: Boolean = false,
        var retryCount: Int = 0,
        var recovered403: Boolean = false,
        var initialVideoItag: Int? = null,
        var initialVideoHeight: Int? = null,
        var sourceAttemptId: Int = 0,
        var playGeneration: Long = 0L,
        var networkEpoch: Long = 0L,
        var requestedRole: String? = null,
        var recoveryAttempted: Boolean = false,
        var recoveryConfirmed: Boolean = false,
        var recoveryAdvanced: Boolean = false,
        var recoveryPositionMs: Long? = null,
        var lastProgressPositionMs: Long? = null,
        var lastProgressWallMs: Long? = null,
        var discontinuityCount: Int = 0,
        var presentationType: String? = null,
        var resolvedLifecycle: String? = null,
        var cacheRoute: String? = null,
        var rangeRewritten: Boolean? = null,
        var loadFailureCount: Int = 0,
        var lastLoadErrorHttpStatus: Int? = null,
        var lastLoadErrorResourceType: String? = null,
        var lastFailureStage: String? = null,
        var lastMedia3ErrorCode: String? = null,
        var lastPlayabilityStatus: String? = null,
        var lastTerminalErrorCode: String? = null,
        var initialFailureStage: String? = null,
        var initialFailureHttpStatus: Int? = null,
        var initialFailureResourceType: String? = null,
        var sabrRequests: Int = 0,
        var sabrRedirects: Int = 0,
        var sabrReloads: Int = 0,
        var sabrBackoffMs: Long = 0L,
        var sabrSpsStatus: Int? = null,
        val recentEvents: ArrayDeque<Map<String, Any?>> = ArrayDeque(),
    ) {
        fun snapshot(): TelemetrySnapshot {
            val ttff = computeElapsedDurationMs(t1TapMs, t6FirstFrameRenderedMs)
                ?: computeElapsedDurationMs(t0PointerDownMs, t6FirstFrameRenderedMs)
            return TelemetrySnapshot(
                slot = slot,
                videoId = videoId,
                hasTouch = hasTouch,
                t0PointerDownMs = t0PointerDownMs,
                t1TapMs = t1TapMs,
                t2PlayerJsonMs = t2PlayerJsonMs,
                t3Prewarm204Ms = t3Prewarm204Ms,
                t4FirstByteMs = t4FirstByteMs,
                t5DecoderInitMs = t5DecoderInitMs,
                t6FirstFrameRenderedMs = t6FirstFrameRenderedMs,
                ttffMs = ttff,
                ttffFromPointerDownMs = computeElapsedDurationMs(t0PointerDownMs, t6FirstFrameRenderedMs),
                pointerToTapMs = computeElapsedDurationMs(t0PointerDownMs, t1TapMs),
                tapToPlayerJsonMs = computeElapsedDurationMs(t1TapMs, t2PlayerJsonMs),
                playerJsonToFirstByteMs = computeElapsedDurationMs(t2PlayerJsonMs, t4FirstByteMs),
                firstByteToDecoderInitMs = computeElapsedDurationMs(t4FirstByteMs, t5DecoderInitMs),
                decoderInitToFirstFrameMs = computeElapsedDurationMs(t5DecoderInitMs, t6FirstFrameRenderedMs),
                codec = codec,
                protocol = protocol,
                transport = transport,
                clientUsed = clientUsed,
                sourceProvider = sourceProvider,
                poTokenPresent = poTokenPresent,
                manifestCacheHit = manifestCacheHit,
                extractLatencyMs = extractLatencyMs,
                preDecodedHit = preDecodedHit,
                visitorDataWaitMs = visitorDataWaitMs,
                attemptedClients = attemptedClients,
                decoderInitDurationMs = decoderInitDurationMs,
                standbyBufferingHit = standbyBufferingHit,
                retryCount = retryCount,
                recovered403 = recovered403,
                initialVideoItag = initialVideoItag,
                initialVideoHeight = initialVideoHeight,
                sourceAttemptId = sourceAttemptId,
                playGeneration = playGeneration,
                presentationType = presentationType,
                resolvedLifecycle = resolvedLifecycle,
                loadFailureCount = loadFailureCount,
                lastLoadErrorHttpStatus = lastLoadErrorHttpStatus,
                lastLoadErrorResourceType = lastLoadErrorResourceType,
                lastTerminalErrorCode = lastTerminalErrorCode,
                recoveryConfirmed = recoveryConfirmed,
                recoveryAdvanced = recoveryAdvanced,
                cacheRoute = cacheRoute,
                rangeRewritten = rangeRewritten,
                initialFailureStage = initialFailureStage,
                initialFailureHttpStatus = initialFailureHttpStatus,
                initialFailureResourceType = initialFailureResourceType,
                discontinuityCount = discontinuityCount,
                sabrRequests = sabrRequests,
                sabrRedirects = sabrRedirects,
                sabrReloads = sabrReloads,
                sabrBackoffMs = sabrBackoffMs,
                sabrSpsStatus = sabrSpsStatus,
            )
        }

        private fun computeElapsedDurationMs(startMs: Long?, endMs: Long?): Long? {
            if (startMs == null || endMs == null) return null
            return (endMs - startMs).coerceAtLeast(0L)
        }
    }

    private val pointerDownTimestamps = ConcurrentHashMap<String, Long>()
    private val slotSessions = ConcurrentHashMap<String, MutableSlotSession>()

    fun markPointerDown(videoId: String) {
        if (videoId.isBlank()) return
        val now = clockMs()
        pointerDownTimestamps[videoId] = now
        if (pointerDownTimestamps.size > MAX_POINTER_ENTRIES) {
            val cutoff = now - POINTER_DOWN_TTL_MS
            pointerDownTimestamps.entries.removeIf { it.value < cutoff }
        }
    }

    fun startSession(
        slot: String,
        videoId: String,
        transport: String? = null,
        preDecodedHit: Boolean = false,
        standbyBufferingHit: Boolean = false,
        retryCount: Int = 0,
        gesture: WatchGesture? = null,
        playGeneration: Long = 0L,
    ) {
        val now = clockMs()
        val touch = gesture?.takeIf { it.downMs <= it.upMs && now - it.upMs in 0L..POINTER_DOWN_TTL_MS }
        val recentT0 = pointerDownTimestamps.remove(videoId)
            ?.takeIf { now - it in 0L..POINTER_DOWN_TTL_MS }
        slotSessions[slot] = MutableSlotSession(
            slot = slot,
            videoId = videoId,
            t0PointerDownMs = touch?.downMs ?: recentT0,
            t1TapMs = touch?.upMs ?: now,
            hasTouch = touch != null,
            transport = transport,
            preDecodedHit = preDecodedHit,
            standbyBufferingHit = standbyBufferingHit,
            retryCount = retryCount,
            playGeneration = playGeneration,
        )
    }

    fun markSabrMetrics(
        videoId: String,
        requests: Int,
        redirects: Int,
        reloads: Int,
        backoffMs: Long,
        spsStatus: Int?,
        slot: String? = null,
    ) {
        val targets = if (slot != null) {
            listOfNotNull(slotSessions[slot]?.takeIf { it.videoId == videoId })
        } else {
            slotSessions.values.filter { it.videoId == videoId }
        }
        for (session in targets) {
            synchronized(session) {
                session.sabrRequests = requests
                session.sabrRedirects = redirects
                session.sabrReloads = reloads
                session.sabrBackoffMs = backoffMs
                session.sabrSpsStatus = spsStatus
            }
        }
    }

    fun markPlayerJson(
        slot: String,
        videoId: String,
        clientUsed: String,
        protocol: String,
        poTokenPresent: Boolean,
        manifestCacheHit: Boolean,
        extractLatencyMs: Long,
        visitorDataWaitMs: Long? = null,
        attemptedClients: List<String> = emptyList(),
    ) {
        updateSession(slot, videoId) { session ->
            if (session.t2PlayerJsonMs == null) {
                session.t2PlayerJsonMs = clockMs()
            }
            session.clientUsed = clientUsed
            session.protocol = protocol
            session.poTokenPresent = poTokenPresent
            session.manifestCacheHit = manifestCacheHit
            session.extractLatencyMs = extractLatencyMs
            session.visitorDataWaitMs = visitorDataWaitMs
            session.attemptedClients = attemptedClients.toList()
        }
    }

    fun markPrewarm204(slot: String, videoId: String) {
        updateSession(slot, videoId) { session ->
            if (session.t3Prewarm204Ms == null) {
                session.t3Prewarm204Ms = clockMs()
            }
        }
    }

    fun markSourceProvider(slot: String, videoId: String, providerName: String) {
        updateSession(slot, videoId) { session ->
            session.sourceProvider = providerName
        }
    }

    fun markFirstByte(slot: String, videoId: String? = null) {
        updateSession(slot, videoId) { session ->
            if (session.t4FirstByteMs == null) {
                session.t4FirstByteMs = clockMs()
            }
        }
    }

    fun markDecoderInit(slot: String, decoderName: String?, initializationDurationMs: Long? = null) {
        updateSession(slot, null) { session ->
            if (session.t5DecoderInitMs != null) return@updateSession
            session.t5DecoderInitMs = clockMs()
            session.codec = decoderName?.takeIf { it.isNotBlank() }
            session.decoderInitDurationMs = initializationDurationMs
        }
    }

    fun markInitialVideoFormat(slot: String, itag: Int?, height: Int?) {
        updateSession(slot, null) { session ->
            if (session.firstFrameEmitted) return@updateSession
            if (session.initialVideoItag == null) session.initialVideoItag = itag
            if (session.initialVideoHeight == null) session.initialVideoHeight = height
        }
    }

    fun markRetry(slot: String) {
        updateSession(slot, null) { it.retryCount++ }
    }

    fun markRecovered403(slot: String) {
        updateSession(slot, null) { it.recovered403 = true }
    }

    fun markDiscontinuity(slot: String) {
        updateSession(slot, null) { session ->
            session.firstPositionMs = null
            session.recoveryPositionMs = null
            session.lastProgressPositionMs = null
            session.lastProgressWallMs = null
            session.discontinuityCount++
            if (session.hasTouch && session.t1TapMs != null) {
                val genSuffix = if (session.playGeneration > 0L) {
                    " generation=${session.playGeneration} sourceAttemptId=${session.sourceAttemptId}"
                } else {
                    ""
                }
                logger(
                    TAG_DISCONTINUITY,
                    "videoId=${session.videoId} tapMs=${session.t1TapMs}$genSuffix " +
                        "count=${session.discontinuityCount} reason=discontinuity",
                )
            }
        }
    }

    fun recordExtractAttempt(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        forceRefresh: Boolean,
        networkEpoch: Long,
    ) {
        updateSession(slot, videoId) {
            if (playGeneration > 0L) it.playGeneration = playGeneration
            it.networkEpoch = networkEpoch
            it.requestedRole = requestedRole
        }
        emitStructuredEvent(TAG_EXTRACT_ATTEMPT, slot, linkedMapOf(
            "slot" to slot, "videoId" to videoId, "playGeneration" to playGeneration,
            "sourceAttemptId" to sourceAttemptId, "requestedRole" to requestedRole,
            "forceRefresh" to forceRefresh, "elapsedMs" to computeElapsedMs(slot),
        ))
    }

    fun recordSourceAttempt(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        resolvedLifecycle: String?,
        presentationType: String?,
        clientUsed: String?,
        protocol: String?,
        sourceProvider: String?,
        poTokenPresent: Boolean,
        manifestCacheHit: Boolean,
        extractLatencyMs: Long?,
        attemptedClients: List<String> = emptyList(),
        networkEpoch: Long = 0L,
        visitorDataWaitMs: Long? = null,
        cacheRoute: String? = null,
        rangeRewritten: Boolean? = null,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        updateSession(slot, videoId) { session ->
            if (playGeneration > 0L) session.playGeneration = playGeneration
            session.sourceAttemptId = sourceAttemptId
            session.networkEpoch = networkEpoch
            session.requestedRole = requestedRole
            session.clientUsed = clientUsed
            session.protocol = protocol
            session.sourceProvider = sourceProvider
            session.presentationType = presentationType
            session.resolvedLifecycle = resolvedLifecycle
            session.cacheRoute = cacheRoute
            session.rangeRewritten = rangeRewritten
            session.visitorDataWaitMs = visitorDataWaitMs
            session.firstPositionMs = null
            session.lastProgressPositionMs = null
            session.lastProgressWallMs = null
            session.poTokenPresent = poTokenPresent
            session.manifestCacheHit = manifestCacheHit
            session.extractLatencyMs = extractLatencyMs
            session.attemptedClients = attemptedClients.toList()
        }
        emitStructuredEvent(
            tag = TAG_SOURCE_ATTEMPT,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "requestedRole" to requestedRole,
                "resolvedLifecycle" to resolvedLifecycle,
                "presentationType" to presentationType,
                "clientUsed" to clientUsed,
                "protocol" to protocol,
                "sourceProvider" to sourceProvider,
                "poTokenPresent" to poTokenPresent,
                "manifestCacheHit" to manifestCacheHit,
                "extractLatencyMs" to extractLatencyMs,
                "attemptedClients" to attemptedClients,
                "cacheRoute" to cacheRoute,
                "rangeRewritten" to rangeRewritten,
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun recordLoadFailure(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        resolvedLifecycle: String?,
        presentationType: String?,
        clientUsed: String?,
        transport: String?,
        resourceType: String,
        httpStatus: Int?,
        errorClass: String,
        wasCanceled: Boolean,
        retryDisposition: String,
        cacheRoute: String? = null,
        rangeRewritten: Boolean? = null,
        fallbackDisposition: String? = null,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        updateSession(slot, videoId.takeIf { it.isNotBlank() }) { session ->
            if (playGeneration > 0L) session.playGeneration = playGeneration
            session.loadFailureCount++
            session.lastLoadErrorHttpStatus = httpStatus
            session.lastLoadErrorResourceType = resourceType
            session.lastFailureStage = "load"
            if (cacheRoute != null) session.cacheRoute = cacheRoute
            if (rangeRewritten != null) session.rangeRewritten = rangeRewritten
            if (session.initialFailureStage == null) {
                session.initialFailureStage = "load"
                session.initialFailureHttpStatus = httpStatus
                session.initialFailureResourceType = resourceType
            }
        }
        emitStructuredEvent(
            tag = TAG_LOAD_FAILURE,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "requestedRole" to requestedRole,
                "resolvedLifecycle" to resolvedLifecycle,
                "presentationType" to presentationType,
                "clientUsed" to clientUsed,
                "transport" to transport,
                "resourceType" to resourceType,
                "httpStatus" to httpStatus,
                "failureStage" to "load",
                "errorClass" to errorClass,
                "wasCanceled" to wasCanceled,
                "retryDisposition" to retryDisposition,
                "cacheRoute" to cacheRoute,
                "rangeRewritten" to rangeRewritten,
                "fallbackDisposition" to fallbackDisposition,
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun recordRecoveryAttempt(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        resolvedLifecycle: String?,
        presentationType: String?,
        clientUsed: String?,
        reason: String,
        httpStatus: Int?,
        media3ErrorCode: String?,
        fallbackDisposition: String? = null,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        updateSession(slot, videoId) {
            if (playGeneration > 0L) it.playGeneration = playGeneration
            it.recoveryAttempted = true
            it.recoveryConfirmed = false
            it.recoveryAdvanced = false
            it.recoveryPositionMs = null
            if (media3ErrorCode != null) it.lastMedia3ErrorCode = media3ErrorCode
            if (it.initialFailureStage == null) {
                it.initialFailureStage = reason.lowercase()
                it.initialFailureHttpStatus = httpStatus
                it.initialFailureResourceType = it.lastLoadErrorResourceType
            }
        }
        emitStructuredEvent(
            tag = TAG_RECOVERY_ATTEMPT,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "requestedRole" to requestedRole,
                "resolvedLifecycle" to resolvedLifecycle,
                "presentationType" to presentationType,
                "clientUsed" to clientUsed,
                "reason" to reason,
                "retryDisposition" to "recovering",
                "fallbackDisposition" to (fallbackDisposition ?: reason),
                "httpStatus" to httpStatus,
                "media3ErrorCode" to media3ErrorCode,
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun recordRecoveryConfirmed(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        reason: String?,
        clientUsed: String?,
        presentationType: String?,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        updateSession(slot, videoId) {
            if (playGeneration > 0L) it.playGeneration = playGeneration
            it.recoveryAttempted = true
            it.recoveryConfirmed = true
        }
        emitStructuredEvent(
            tag = TAG_RECOVERY_CONFIRMED,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "reason" to reason,
                "clientUsed" to clientUsed,
                "presentationType" to presentationType,
                "recoveryConfirmed" to true,
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun recordPlaybackCancelled(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        resolvedLifecycle: String?,
        presentationType: String?,
        clientUsed: String?,
        stage: String,
        reason: String,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        emitStructuredEvent(
            tag = TAG_PLAYBACK_CANCELLED,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "requestedRole" to requestedRole,
                "resolvedLifecycle" to resolvedLifecycle,
                "presentationType" to presentationType,
                "clientUsed" to clientUsed,
                "stage" to stage,
                "reason" to reason,
                "retryDisposition" to "cancelled",
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun recordPlaybackStalled(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        resolvedLifecycle: String?,
        presentationType: String?,
        clientUsed: String?,
        stallStage: String,
        timeoutMs: Long,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        emitStructuredEvent(
            tag = TAG_PLAYBACK_STALLED,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "requestedRole" to requestedRole,
                "resolvedLifecycle" to resolvedLifecycle,
                "presentationType" to presentationType,
                "clientUsed" to clientUsed,
                "failureStage" to stallStage,
                "timeoutMs" to timeoutMs,
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun recordTerminalError(
        slot: String,
        videoId: String,
        playGeneration: Long,
        sourceAttemptId: Int,
        requestedRole: String,
        resolvedLifecycle: String?,
        presentationType: String?,
        clientUsed: String?,
        transport: String?,
        failureStage: String,
        resourceType: String?,
        httpStatus: Int?,
        media3ErrorCode: String?,
        playabilityStatus: String?,
        attemptedClients: List<String> = emptyList(),
        terminalCode: String = playabilityStatus ?: media3ErrorCode ?: failureStage,
        cacheRoute: String? = null,
        rangeRewritten: Boolean? = null,
        fallbackDisposition: String? = null,
    ) {
        val elapsedMs = computeElapsedMs(slot)
        updateSession(slot, videoId.takeIf { it.isNotBlank() }) { session ->
            if (playGeneration > 0L) session.playGeneration = playGeneration
            session.lastTerminalErrorCode = terminalCode
            session.resolvedLifecycle = resolvedLifecycle
            session.lastFailureStage = failureStage
            session.lastMedia3ErrorCode = media3ErrorCode
            session.lastPlayabilityStatus = playabilityStatus
            if (httpStatus != null) session.lastLoadErrorHttpStatus = httpStatus
            if (resourceType != null) session.lastLoadErrorResourceType = resourceType
            if (cacheRoute != null) session.cacheRoute = cacheRoute
            if (rangeRewritten != null) session.rangeRewritten = rangeRewritten
            if (session.initialFailureStage == null) {
                session.initialFailureStage = failureStage
                session.initialFailureHttpStatus = httpStatus
                session.initialFailureResourceType = resourceType
            }
            if (attemptedClients.isNotEmpty()) session.attemptedClients = attemptedClients.toList()
        }
        emitStructuredEvent(
            tag = TAG_TERMINAL_ERROR,
            slot = slot,
            payload = linkedMapOf(
                "slot" to slot,
                "videoId" to videoId,
                "playGeneration" to playGeneration,
                "sourceAttemptId" to sourceAttemptId,
                "requestedRole" to requestedRole,
                "resolvedLifecycle" to resolvedLifecycle,
                "presentationType" to presentationType,
                "clientUsed" to clientUsed,
                "transport" to transport,
                "failureStage" to failureStage,
                "resourceType" to resourceType,
                "httpStatus" to httpStatus,
                "media3ErrorCode" to media3ErrorCode,
                "playabilityStatus" to playabilityStatus,
                "errorCode" to terminalCode,
                "attemptedClients" to attemptedClients,
                "cacheRoute" to cacheRoute,
                "rangeRewritten" to rangeRewritten,
                "fallbackDisposition" to (fallbackDisposition ?: "TERMINAL"),
                "retryDisposition" to "terminal",
                "elapsedMs" to elapsedMs,
            ),
        )
    }

    fun getRecentDiagnosticEvents(slot: String): List<Map<String, Any?>> {
        val session = slotSessions[slot] ?: return emptyList()
        return synchronized(session) { session.recentEvents.toList() }
    }

    fun buildDiagnosticSummary(slot: String): Map<String, Any?> {
        val session = slotSessions[slot] ?: return emptyMap()
        return synchronized(session) {
            linkedMapOf<String, Any?>(
                "slot" to session.slot,
                "playGeneration" to session.playGeneration,
                "sourceAttemptId" to session.sourceAttemptId,
                "requestedRole" to sanitizeDiagnosticText(session.requestedRole),
                "resolvedLifecycle" to sanitizeDiagnosticText(session.resolvedLifecycle),
                "presentationType" to sanitizeDiagnosticText(session.presentationType),
                "clientUsed" to sanitizeDiagnosticText(session.clientUsed),
                "transport" to sanitizeDiagnosticText(session.transport),
                "networkEpoch" to session.networkEpoch,
                "cacheRoute" to sanitizeDiagnosticText(session.cacheRoute),
                "rangeRewritten" to session.rangeRewritten,
                "stage" to sanitizeDiagnosticText(session.lastFailureStage ?: session.initialFailureStage),
                "resourceType" to sanitizeDiagnosticText(session.lastLoadErrorResourceType ?: session.initialFailureResourceType),
                "httpStatus" to (session.lastLoadErrorHttpStatus ?: session.initialFailureHttpStatus),
                "media3ErrorCode" to sanitizeDiagnosticText(session.lastMedia3ErrorCode),
                "playabilityStatus" to sanitizeDiagnosticText(session.lastPlayabilityStatus),
                "errorCode" to sanitizeDiagnosticText(session.lastTerminalErrorCode),
                "loadFailureCount" to session.loadFailureCount,
                "recoveryAttempted" to session.recoveryAttempted,
                "recoveryConfirmed" to session.recoveryConfirmed,
                "recoveryAdvanced" to session.recoveryAdvanced,
                "initialFailureStage" to sanitizeDiagnosticText(session.initialFailureStage),
                "initialFailureHttpStatus" to session.initialFailureHttpStatus,
                "initialFailureResourceType" to sanitizeDiagnosticText(session.initialFailureResourceType),
                "discontinuityCount" to session.discontinuityCount,
            )
        }
    }

    private fun computeElapsedMs(slot: String): Long? {
        val session = slotSessions[slot] ?: return null
        val start = synchronized(session) { session.t1TapMs ?: session.t0PointerDownMs } ?: return null
        return (clockMs() - start).coerceAtLeast(0L)
    }

    private fun emitStructuredEvent(tag: String, slot: String, payload: MutableMap<String, Any?>) {
        payload["event"] = tag
        val session = slotSessions[slot]
        val sanitized = LinkedHashMap<String, Any?>(payload.size + 8)
        if (session != null) {
            synchronized(session) {
                if (session.videoId != payload["videoId"]) return
                payload.putIfAbsent("transport", session.transport)
                payload.putIfAbsent("networkEpoch", session.networkEpoch)
                payload.putIfAbsent("requestedRole", session.requestedRole)
                payload.putIfAbsent("resolvedLifecycle", session.resolvedLifecycle)
                payload.putIfAbsent("presentationType", session.presentationType)
                payload.putIfAbsent("clientUsed", session.clientUsed)
                payload.putIfAbsent("cacheRoute", session.cacheRoute)
                payload.putIfAbsent("rangeRewritten", session.rangeRewritten)
                payload.putIfAbsent("recoveryConfirmed", session.recoveryConfirmed)
                for ((key, value) in payload) {
                    sanitized[key] = sanitizeDiagnosticValue(value)
                }
                if (session.recentEvents.size >= MAX_DIAGNOSTIC_EVENTS) {
                    session.recentEvents.removeFirst()
                }
                session.recentEvents.addLast(LinkedHashMap(sanitized))
            }
        } else {
            for ((key, value) in payload) {
                sanitized[key] = sanitizeDiagnosticValue(value)
            }
        }
        val obj = JSONObject()
        for ((key, value) in sanitized) {
            obj.put(key, if (value is List<*>) JSONArray(value) else value ?: JSONObject.NULL)
        }
        logger(tag, obj.toString())
    }

    fun markFirstFrameRendered(slot: String): TelemetrySnapshot? {
        val session = slotSessions[slot] ?: return null
        val snapshot = synchronized(session) {
            if (session.firstFrameEmitted) return null
            session.firstFrameEmitted = true
            session.t6FirstFrameRenderedMs = clockMs()
            session.snapshot()
        }
        logger(LOG_TAG, snapshot.toJsonString())
        return snapshot
    }

    fun markPlaying(slot: String, videoId: String?) {
        if (videoId == null) return
        updateSession(slot, videoId) { session ->
            if (!session.hasTouch || session.playingEmitted) return@updateSession
            session.playingEmitted = true
            val now = clockMs()
            val genSuffix = if (session.playGeneration > 0L) {
                " generation=${session.playGeneration} sourceAttemptId=${session.sourceAttemptId}"
            } else {
                ""
            }
            logger("KTUBER_PLAYING", "videoId=$videoId preDecodedHit=${session.preDecodedHit} " +
                "downToPlayingMs=${now - session.t0PointerDownMs!!} tapToPlayingMs=${now - session.t1TapMs!!} " +
                "tapMs=${session.t1TapMs}$genSuffix")
        }
    }

    fun markProgress(slot: String, mediaId: String, positionMs: Long) {
        updateSession(slot, mediaId) { session ->
            val now = clockMs()
            val prevPos = session.lastProgressPositionMs
            val prevWall = session.lastProgressWallMs
            val isJump = if (prevPos != null && prevWall != null) {
                val posDelta = positionMs - prevPos
                val wallDelta = (now - prevWall).coerceAtLeast(1L)
                posDelta < 0L || posDelta > maxOf(MAX_UNANNOUNCED_PROGRESS_JUMP_MS, wallDelta * 4L + 1_500L)
            } else {
                false
            }
            session.lastProgressPositionMs = positionMs
            session.lastProgressWallMs = now
            if (isJump) {
                session.discontinuityCount++
                session.firstPositionMs = positionMs
                session.recoveryPositionMs = if (session.recoveryConfirmed && !session.recoveryAdvanced) {
                    positionMs
                } else {
                    null
                }
                if (session.hasTouch && session.t1TapMs != null) {
                    val genSuffix = if (session.playGeneration > 0L) {
                        " generation=${session.playGeneration} sourceAttemptId=${session.sourceAttemptId}"
                    } else {
                        ""
                    }
                    logger(
                        TAG_DISCONTINUITY,
                        "videoId=$mediaId tapMs=${session.t1TapMs}$genSuffix " +
                            "fromMs=$prevPos toMs=$positionMs count=${session.discontinuityCount} reason=jump",
                    )
                }
                return@updateSession
            }
            if (session.recoveryConfirmed && !session.recoveryAdvanced) {
                val start = session.recoveryPositionMs
                if (start == null || positionMs < start) session.recoveryPositionMs = positionMs
                else if (positionMs - start >= 250L) session.recoveryAdvanced = true
            }
            if (!session.playingEmitted || !session.firstFrameEmitted || session.progressEmitted) return@updateSession
            val first = session.firstPositionMs
            if (first == null || positionMs < first) {
                session.firstPositionMs = positionMs
            } else if (positionMs - first >= 250L) {
                session.progressEmitted = true
                val genSuffix = if (session.playGeneration > 0L) {
                    " generation=${session.playGeneration} sourceAttemptId=${session.sourceAttemptId}"
                } else {
                    ""
                }
                logger(
                    "KTUBER_ADVANCING",
                    "videoId=$mediaId tapMs=${session.t1TapMs} fromMs=$first toMs=$positionMs$genSuffix",
                )
            }
        }
    }

    fun getSnapshot(slot: String): TelemetrySnapshot? {
        val session = slotSessions[slot] ?: return null
        return synchronized(session) { session.snapshot() }
    }

    fun getTelemetryMap(slot: String): Map<String, Any?> {
        val snapshot = getSnapshot(slot) ?: return emptyMap()
        return snapshot.toMap() + ("diagnosticEvents" to getRecentDiagnosticEvents(slot))
    }

    fun clearSlot(slot: String) {
        slotSessions.remove(slot)
    }

    private inline fun updateSession(
        slot: String,
        expectedVideoId: String?,
        block: (MutableSlotSession) -> Unit,
    ) {
        val session = slotSessions[slot] ?: return
        synchronized(session) {
            if (expectedVideoId != null && session.videoId != expectedVideoId) return
            block(session)
        }
    }

    companion object {
        const val LOG_TAG = "KTUBER_TTFF"
        const val TAG_EXTRACT_ATTEMPT = "KTUBER_EXTRACT_ATTEMPT"
        const val TAG_SOURCE_ATTEMPT = "KTUBER_SOURCE_ATTEMPT"
        const val TAG_LOAD_FAILURE = "KTUBER_LOAD_FAILURE"
        const val TAG_RECOVERY_ATTEMPT = "KTUBER_RECOVERY_ATTEMPT"
        const val TAG_RECOVERY_CONFIRMED = "KTUBER_RECOVERY_CONFIRMED"
        const val TAG_PLAYBACK_STALLED = "KTUBER_PLAYBACK_STALLED"
        const val TAG_TERMINAL_ERROR = "KTUBER_TERMINAL_ERROR"
        const val TAG_PLAYBACK_CANCELLED = "KTUBER_PLAYBACK_CANCELLED"
        const val TAG_DISCONTINUITY = "KTUBER_DISCONTINUITY"
        private const val POINTER_DOWN_TTL_MS = 10_000L
        private const val MAX_POINTER_ENTRIES = 32
        private const val MAX_DIAGNOSTIC_EVENTS = 32
        private const val MAX_UNANNOUNCED_PROGRESS_JUMP_MS = 2_500L

        private val FULL_URL_REGEX = Regex("""https?://\S+""", RegexOption.IGNORE_CASE)
        private val AUTH_HEADER_REGEX = Regex(
            """(?i)(^|[\s,;])(authorization)(\s*:\s*)(?:(?:bearer|basic|sapisidhash)\s+)?([^&\s,;]+)""",
        )
        private val SENSITIVE_PARAM_REGEX = Regex(
            """(?i)([?&;\s,]|^)(sig|signature|lsig|pot|sparams|cookie|sapisid|sapisidhash|access_token|id_token|api_key|token|key|ip)(\s*[:=]\s*)([^&\s,;]+)""",
        )
        private val SENSITIVE_QUERY_SHORT_REGEX = Regex(
            """(?i)([?&])(s|n)(=)([^&\s]+)""",
        )

        fun sanitizeDiagnosticText(raw: String?): String? {
            if (raw == null) return null
            var cleaned = FULL_URL_REGEX.replace(raw, "<redacted-url>")
            cleaned = AUTH_HEADER_REGEX.replace(cleaned) { m ->
                "${m.groupValues[1]}${m.groupValues[2]}${m.groupValues[3]}<redacted>"
            }
            cleaned = SENSITIVE_PARAM_REGEX.replace(cleaned) { m ->
                "${m.groupValues[1]}${m.groupValues[2]}${m.groupValues[3]}<redacted>"
            }
            cleaned = SENSITIVE_QUERY_SHORT_REGEX.replace(cleaned) { m ->
                "${m.groupValues[1]}${m.groupValues[2]}${m.groupValues[3]}<redacted>"
            }
            return cleaned
        }

        fun sanitizeDiagnosticValue(value: Any?): Any? = when (value) {
            is String -> sanitizeDiagnosticText(value)
            is List<*> -> value.map { sanitizeDiagnosticValue(it) }
            is Map<*, *> -> value.entries.associate { (k, v) -> k.toString() to sanitizeDiagnosticValue(v) }
            else -> value
        }
    }
}
