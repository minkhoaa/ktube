package com.ktuber.mediaengine.player

import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/**
 * Immutable snapshot of all 7 playback startup milestones and computed TTFF metrics.
 */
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
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "slot" to slot,
        "videoId" to videoId,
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
        "codec" to codec,
        "protocol" to protocol,
        "transport" to transport,
        "clientUsed" to clientUsed,
        "sourceProvider" to sourceProvider,
        "poTokenPresent" to poTokenPresent,
        "manifestCacheHit" to manifestCacheHit,
        "extractLatencyMs" to extractLatencyMs,
        "preDecodedHit" to preDecodedHit,
        "visitorDataWaitMs" to visitorDataWaitMs,
        "attemptedClients" to attemptedClients,
        "decoderInitDurationMs" to decoderInitDurationMs,
        "standbyBufferingHit" to standbyBufferingHit,
        "retryCount" to retryCount,
        "recovered403" to recovered403,
        "initialVideoItag" to initialVideoItag,
        "initialVideoHeight" to initialVideoHeight,
    )

    fun toJsonString(): String {
        val obj = JSONObject()
        for ((key, value) in toMap()) {
            obj.put(key, if (value is List<*>) JSONArray(value) else value ?: JSONObject.NULL)
        }
        return obj.toString()
    }
}

/**
 * Records the 7 TTFF milestones (`T0_PointerDown` -> `T6_FirstFrameRendered`) per slot
 * and emits structured JSON logs under tag `"KTUBER_TTFF"` for automated `adb logcat` profiling.
 */
class PlaybackTelemetry(
    private val clockMs: () -> Long = {
        runCatching { SystemClock.elapsedRealtime() }.getOrElse { System.currentTimeMillis() }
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
        var visitorDataWaitMs: Long? = null,
        var attemptedClients: List<String> = emptyList(),
        var decoderInitDurationMs: Long? = null,
        var standbyBufferingHit: Boolean = false,
        var retryCount: Int = 0,
        var recovered403: Boolean = false,
        var initialVideoItag: Int? = null,
        var initialVideoHeight: Int? = null,
    ) {
        fun snapshot(): TelemetrySnapshot {
            val ttff = delta(t1TapMs, t6FirstFrameRenderedMs)
                ?: delta(t0PointerDownMs, t6FirstFrameRenderedMs)
            return TelemetrySnapshot(
                slot = slot,
                videoId = videoId,
                t0PointerDownMs = t0PointerDownMs,
                t1TapMs = t1TapMs,
                t2PlayerJsonMs = t2PlayerJsonMs,
                t3Prewarm204Ms = t3Prewarm204Ms,
                t4FirstByteMs = t4FirstByteMs,
                t5DecoderInitMs = t5DecoderInitMs,
                t6FirstFrameRenderedMs = t6FirstFrameRenderedMs,
                ttffMs = ttff,
                ttffFromPointerDownMs = delta(t0PointerDownMs, t6FirstFrameRenderedMs),
                pointerToTapMs = delta(t0PointerDownMs, t1TapMs),
                tapToPlayerJsonMs = delta(t1TapMs, t2PlayerJsonMs),
                playerJsonToFirstByteMs = delta(t2PlayerJsonMs, t4FirstByteMs),
                firstByteToDecoderInitMs = delta(t4FirstByteMs, t5DecoderInitMs),
                decoderInitToFirstFrameMs = delta(t5DecoderInitMs, t6FirstFrameRenderedMs),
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
            )
        }

        private fun delta(start: Long?, end: Long?): Long? {
            if (start == null || end == null) return null
            return (end - start).coerceAtLeast(0L)
        }
    }

    private val pointerDownTimestamps = ConcurrentHashMap<String, Long>()
    private val slotSessions = ConcurrentHashMap<String, MutableSlotSession>()

    /**
     * Milestone T0: user's finger touched a video card before tap-up.
     */
    fun markPointerDown(videoId: String) {
        if (videoId.isBlank()) return
        val now = clockMs()
        pointerDownTimestamps[videoId] = now
        // Keep map bounded.
        if (pointerDownTimestamps.size > MAX_POINTER_ENTRIES) {
            val cutoff = now - POINTER_DOWN_TTL_MS
            pointerDownTimestamps.entries.removeIf { it.value < cutoff }
        }
    }

    /**
     * Milestone T1: user tapped / playVideo invoked for [slot] and [videoId].
     */
    fun startSession(
        slot: String,
        videoId: String,
        transport: String? = null,
        preDecodedHit: Boolean = false,
        standbyBufferingHit: Boolean = false,
        retryCount: Int = 0,
    ) {
        val now = clockMs()
        val recentT0 = pointerDownTimestamps.remove(videoId)
            ?.takeIf { now - it in 0L..POINTER_DOWN_TTL_MS }
        slotSessions[slot] = MutableSlotSession(
            slot = slot,
            videoId = videoId,
            t0PointerDownMs = recentT0,
            t1TapMs = now,
            transport = transport,
            preDecodedHit = preDecodedHit,
            standbyBufferingHit = standbyBufferingHit,
            retryCount = retryCount,
        )
    }

    /**
     * Milestone T2: InnerTube `/player` manifest JSON extracted (or fetched from cache).
     */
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

    /**
     * Milestone T3: dual-socket `/generate_204` prewarm fired for media CDN host.
     */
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

    /**
     * Milestone T4: first media byte received from network or SimpleCache.
     */
    fun markFirstByte(slot: String, videoId: String? = null) {
        updateSession(slot, videoId) { session ->
            if (session.t4FirstByteMs == null) {
                session.t4FirstByteMs = clockMs()
            }
        }
    }

    /**
     * Milestone T5: video MediaCodec decoder initialized.
     */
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

    /**
     * Milestone T6: first video frame rendered to Surface.
     * Emits a single JSON line under logcat tag `"KTUBER_TTFF"` per session and returns
     * the snapshot, or `null` if already emitted for this session (e.g., after seek or PiP).
     */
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

    fun getSnapshot(slot: String): TelemetrySnapshot? {
        val session = slotSessions[slot] ?: return null
        return synchronized(session) { session.snapshot() }
    }

    fun getTelemetryMap(slot: String): Map<String, Any?> {
        return getSnapshot(slot)?.toMap() ?: emptyMap()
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
        private const val POINTER_DOWN_TTL_MS = 10_000L
        private const val MAX_POINTER_ENTRIES = 32
    }
}
