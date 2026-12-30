package com.ktuber.mediaengine.player

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaybackTelemetryTest {

    @Test
    fun `records all 7 milestones computes exact TTFF and logs KTUBER_TTFF JSON once`() {
        var now = 1_000L
        val logged = mutableListOf<Pair<String, String>>()
        val telemetry = PlaybackTelemetry(
            clockMs = { now },
            logger = { tag, msg -> logged.add(tag to msg) },
        )

        telemetry.markPointerDown("dQw4w9WgXcQ")

        now = 1_110L
        telemetry.startSession(
            slot = "main",
            videoId = "dQw4w9WgXcQ",
            transport = "http_engine_h3",
            standbyBufferingHit = true,
        )

        now = 1_230L
        telemetry.markPlayerJson(
            slot = "main",
            videoId = "dQw4w9WgXcQ",
            clientUsed = "ANDROID_20_10_38",
            protocol = "h3",
            poTokenPresent = true,
            manifestCacheHit = false,
            extractLatencyMs = 118L,
            visitorDataWaitMs = 40L,
            attemptedClients = listOf("ANDROID_20_10_38", "IOS_20_10_4"),
        )

        now = 1_235L
        telemetry.markPrewarm204("main", "dQw4w9WgXcQ")
        telemetry.markSourceProvider("main", "dQw4w9WgXcQ", "InMemoryDash")

        now = 1_310L
        telemetry.markFirstByte("main", "dQw4w9WgXcQ")

        now = 1_355L
        telemetry.markDecoderInit("main", "c2.qti.av1.decoder.low_latency", 19L)
        telemetry.markRetry("main")
        telemetry.markRetry("main")
        telemetry.markRecovered403("main")
        telemetry.markInitialVideoFormat("main", itag = 399, height = 1080)

        now = 1_390L
        val snapshot = telemetry.markFirstFrameRendered("main")

        assertNotNull(snapshot)
        assertEquals(1_000L, snapshot!!.t0PointerDownMs)
        assertEquals(1_110L, snapshot.t1TapMs)
        assertEquals(1_230L, snapshot.t2PlayerJsonMs)
        assertEquals(1_235L, snapshot.t3Prewarm204Ms)
        assertEquals(1_310L, snapshot.t4FirstByteMs)
        assertEquals(1_355L, snapshot.t5DecoderInitMs)
        assertEquals(1_390L, snapshot.t6FirstFrameRenderedMs)
        assertEquals(280L, snapshot.ttffMs)
        assertEquals(390L, snapshot.ttffFromPointerDownMs)
        assertEquals(110L, snapshot.pointerToTapMs)
        assertEquals(120L, snapshot.tapToPlayerJsonMs)
        assertEquals(80L, snapshot.playerJsonToFirstByteMs)
        assertEquals(45L, snapshot.firstByteToDecoderInitMs)
        assertEquals(35L, snapshot.decoderInitToFirstFrameMs)
        assertEquals("c2.qti.av1.decoder.low_latency", snapshot.codec)
        assertEquals("h3", snapshot.protocol)
        assertEquals("ANDROID_20_10_38", snapshot.clientUsed)
        assertTrue(snapshot.poTokenPresent)

        assertEquals(1, logged.size)
        assertEquals(PlaybackTelemetry.LOG_TAG, logged.first().first)
        val parsed = JSONObject(logged.first().second)
        assertEquals(280L, parsed.getLong("ttffMs"))
        assertEquals(1_000L, parsed.getLong("T0_PointerDown"))
        assertEquals(1_390L, parsed.getLong("T6_FirstFrameRendered"))
        assertEquals("c2.qti.av1.decoder.low_latency", parsed.getString("codec"))
        assertEquals("h3", parsed.getString("protocol"))
        assertEquals("ANDROID_20_10_38", parsed.getString("clientUsed"))
        assertTrue(parsed.getBoolean("poTokenPresent"))
        assertEquals(118L, parsed.getLong("extractLatencyMs"))
        assertEquals(40L, parsed.getLong("visitorDataWaitMs"))
        assertEquals("IOS_20_10_4", parsed.getJSONArray("attemptedClients").getString(1))
        assertEquals(19L, parsed.getLong("decoderInitDurationMs"))
        assertEquals(false, parsed.getBoolean("preDecodedHit"))
        assertTrue(parsed.getBoolean("standbyBufferingHit"))
        assertEquals(2, parsed.getInt("retryCount"))
        assertTrue(parsed.getBoolean("recovered403"))
        assertEquals(399, parsed.getInt("initialVideoItag"))
        assertEquals(1080, parsed.getInt("initialVideoHeight"))

        now = 5_000L
        assertNull(telemetry.markFirstFrameRendered("main"))
        assertEquals(1, logged.size)
        assertEquals(1_390L, telemetry.getSnapshot("main")?.t6FirstFrameRenderedMs)
    }

    @Test
    fun `confirmed tap includes dispatch delay and overrides a canceled prefetch pointer`() {
        var now = 500L
        val logs = mutableListOf<Pair<String, String>>()
        val telemetry = PlaybackTelemetry(clockMs = { now }, logger = { tag, msg -> logs += tag to msg })
        telemetry.markPointerDown("A")
        now = 1_050L
        telemetry.startSession("main", "A", preDecodedHit = true, gesture = WatchGesture(950L, 1_000L))
        now = 1_051L
        val first = telemetry.markFirstFrameRendered("main")!!
        assertEquals(51L, first.ttffMs)
        assertEquals(101L, first.ttffFromPointerDownMs)
        assertTrue(first.hasTouch)
        now = 1_070L
        telemetry.markPlaying("main", "old")
        telemetry.markPlaying("main", "A")
        telemetry.markPlaying("main", "A")
        val playing = logs.single { it.first == "KTUBER_PLAYING" }.second
        assertTrue(playing.contains("tapToPlayingMs=70"))
        assertTrue(playing.contains("downToPlayingMs=120"))
        telemetry.startSession("main", "A")
        assertFalse(telemetry.getSnapshot("main")!!.hasTouch)
    }

    @Test
    fun `queued releases match only their own Flutter tap and cannot be reused`() {
        val touches = WatchTouches()
        val first = WatchGesture(10L, 50L)
        val second = WatchGesture(75L, 95L)
        touches.record(first)
        touches.record(second)
        assertNull(touches.take(51L, 130L))
        assertEquals(first, touches.take(50L, 130L))
        assertNull(touches.take(50L, 130L))
        assertEquals(second, touches.take(95L, 150L))
        touches.record(first)
        assertNull(touches.take(50L, 11_000L))
        touches.clear()
        assertNull(touches.take(50L, 130L))
    }

    @Test
    fun `advancing requires the current playing media item and a new position after the frame`() {
        val logs = mutableListOf<String>()
        val telemetry = PlaybackTelemetry({ 100L }) { tag, msg -> if (tag == "KTUBER_ADVANCING") logs += msg }
        fun start(id: String, tap: Long) {
            telemetry.startSession("main", id, gesture = WatchGesture(tap, tap))
            telemetry.markPlaying("main", id)
            telemetry.markFirstFrameRendered("main")
        }
        start("A", 10L)
        telemetry.markProgress("main", "A", 0L)
        start("B", 20L)
        telemetry.markProgress("main", "A", 700L)
        telemetry.markProgress("main", "B", 30_000L)
        telemetry.markProgress("main", "B", 30_000L)
        assertTrue(logs.isEmpty())
        telemetry.markProgress("main", "B", 30_250L)
        telemetry.markProgress("main", "B", 31_000L)
        assertEquals("videoId=B tapMs=20 fromMs=30000 toMs=30250", logs.single())
    }

    @Test
    fun replacementSourceHasDistinctAttemptIdentityAndCorrectAttribution() {
        var time = 100L
        val logs = mutableListOf<JSONObject>()
        val telemetry = PlaybackTelemetry({ time }) { _, line -> logs += JSONObject(line) }
        telemetry.startSession("main", "abc", "h2")
        telemetry.recordExtractAttempt("main", "abc", 42, 1, "LIVE", false, 9L)
        telemetry.recordSourceAttempt("main", "abc", 42, 1, "LIVE", "LIVE_ACTIVE", "LIVE_HLS",
            "ANDROID", "h2", "HlsAndProgressive", false, true, 5L, listOf("ANDROID"), 9L)
        time = 180L
        telemetry.recordLoadFailure("main", "abc", 42, 1, "LIVE", "LIVE_ACTIVE", "LIVE_HLS", "ANDROID", "h2",
            "manifest", 403, "InvalidResponseCodeException", true, "fatal_or_canceled")
        telemetry.recordSourceAttempt("main", "abc", 42, 2, "LIVE", "LIVE_ARCHIVED", "VOD_IN_MEMORY_DASH",
            "IOS", "h3", "InMemoryDash", true, false, 20L, listOf("IOS"), 10L)
        val before = telemetry.getRecentDiagnosticEvents("main")
        assertEquals(listOf(1, 1, 1, 2), before.map { it["sourceAttemptId"] })
        assertEquals(9L, before[2]["networkEpoch"])
        assertEquals(10L, before.last()["networkEpoch"])
        assertTrue(logs.all { it.getLong("playGeneration") == 42L && it.getString("transport") == "h2" })
        assertEquals(80L, logs.last().getLong("elapsedMs"))
        val snapshot = telemetry.getSnapshot("main")!!
        assertEquals("IOS", snapshot.clientUsed)
        assertEquals("h3", snapshot.protocol)
        assertEquals("InMemoryDash", snapshot.sourceProvider)
        assertEquals("VOD_IN_MEMORY_DASH", snapshot.presentationType)
        assertEquals(1, snapshot.loadFailureCount)
        assertEquals(403, snapshot.lastLoadErrorHttpStatus)
        assertEquals(0, snapshot.retryCount)
        assertEquals(before, telemetry.getTelemetryMap("main")["diagnosticEvents"])
    }

    @Test
    fun discontinuitiesCannotManufactureAdvancingOrSustainedRecovery() {
        val logs = mutableListOf<String>()
        val telemetry = PlaybackTelemetry({ 100L }) { tag, _ -> logs += tag }
        telemetry.startSession("main", "id", gesture = WatchGesture(10L, 15L))
        telemetry.markFirstFrameRendered("main")
        telemetry.markPlaying("main", "id")
        telemetry.recordRecoveryConfirmed("main", "id", 1L, 2, "BEHIND_LIVE_WINDOW", "IOS", "LIVE_HLS")
        telemetry.markProgress("main", "id", 10L)
        telemetry.markDiscontinuity("main")
        telemetry.markProgress("main", "id", 8_000L)
        telemetry.markProgress("main", "id", 8_249L)
        assertFalse(logs.contains("KTUBER_ADVANCING"))
        assertFalse(telemetry.getSnapshot("main")!!.recoveryAdvanced)
        telemetry.markProgress("main", "id", 8_250L)
        assertEquals(1, logs.count { it == "KTUBER_ADVANCING" })
        assertTrue(telemetry.getSnapshot("main")!!.recoveryAdvanced)
    }

    @Test
    fun diagnosticsAreBoundedAndIsolatedAcrossSessions() {
        val telemetry = PlaybackTelemetry({ 0L }) { _, _ -> }
        telemetry.startSession("main", "id")
        repeat(40) { telemetry.recordExtractAttempt("main", "id", 1L, it, "WATCH", false, 0L) }
        assertEquals(32, telemetry.getRecentDiagnosticEvents("main").size)
        assertEquals(8, telemetry.getRecentDiagnosticEvents("main").first()["sourceAttemptId"])
        telemetry.startSession("main", "new")
        telemetry.recordExtractAttempt("main", "id", 1L, 40, "WATCH", false, 0L)
        assertTrue(telemetry.getRecentDiagnosticEvents("main").isEmpty())
    }

    @Test
    fun `ignores stale pointerDown timestamps older than TTL and isolates slots`() {
        var now = 1_000L
        val telemetry = PlaybackTelemetry(clockMs = { now }, logger = { _, _ -> })

        telemetry.markPointerDown("oldVid")
        now = 20_000L
        telemetry.startSession("main", "oldVid")
        assertNull(telemetry.getSnapshot("main")?.t0PointerDownMs)

        now = 20_100L
        telemetry.startSession("shorts", "short123", transport = "gms_cronet_h3")
        now = 20_160L
        val shortSnap = telemetry.markFirstFrameRendered("shorts")
        assertEquals(60L, shortSnap?.ttffMs)
        assertNull(telemetry.getSnapshot("main")?.t6FirstFrameRenderedMs)

        telemetry.markPlayerJson(
            slot = "shorts",
            videoId = "wrongVideoId",
            clientUsed = "STALE",
            protocol = "h2",
            poTokenPresent = false,
            manifestCacheHit = false,
            extractLatencyMs = 999L,
        )
        assertNull(telemetry.getSnapshot("shorts")?.clientUsed)

        telemetry.clearSlot("main")
        assertTrue(telemetry.getTelemetryMap("main").isEmpty())
    }

    @Test
    fun `failure before extraction and before first frame emit structured diagnostics without leaking secrets`() {
        var now = 1_000L
        val logged = mutableListOf<Pair<String, String>>()
        val telemetry = PlaybackTelemetry(clockMs = { now }, logger = { tag, msg -> logged += tag to msg })

        telemetry.startSession("main", "vidExtract", transport = "http_engine_h3", playGeneration = 11L)
        telemetry.recordExtractAttempt("main", "vidExtract", 11L, 1, "LIVE", false, 3L)
        now = 1_120L
        telemetry.recordTerminalError(
            slot = "main",
            videoId = "vidExtract",
            playGeneration = 11L,
            sourceAttemptId = 0,
            requestedRole = "LIVE",
            resolvedLifecycle = "UPCOMING",
            presentationType = null,
            clientUsed = "ANDROID",
            transport = "http_engine_h3",
            failureStage = "extract",
            resourceType = null,
            httpStatus = null,
            media3ErrorCode = null,
            playabilityStatus = "UPCOMING",
            attemptedClients = listOf("ANDROID"),
            terminalCode = "UPCOMING",
            cacheRoute = "BYPASS",
        )
        val extractDiag = telemetry.buildDiagnosticSummary("main")
        assertEquals(11L, extractDiag["playGeneration"])
        assertEquals("extract", extractDiag["stage"])
        assertEquals("UPCOMING", extractDiag["errorCode"])
        assertEquals("BYPASS", extractDiag["cacheRoute"])

        now = 2_000L
        telemetry.startSession("main", "vidPreFrame", transport = "http_engine_h3", playGeneration = 12L)
        telemetry.recordLoadFailure(
            slot = "main",
            videoId = "vidPreFrame",
            playGeneration = 12L,
            sourceAttemptId = 1,
            requestedRole = "WATCH",
            resolvedLifecycle = "VOD",
            presentationType = "VOD_IN_MEMORY_DASH",
            clientUsed = "ANDROID",
            transport = "http_engine_h3",
            resourceType = "video",
            httpStatus = 403,
            errorClass = "HttpDataSourceException https://rr1.googlevideo.com/videoplayback?sig=TOPSECRET&n=NSECRET&pot=POTSECRET",
            wasCanceled = true,
            retryDisposition = "fatal_or_canceled",
            cacheRoute = "CACHE",
            rangeRewritten = true,
        )
        telemetry.recordTerminalError(
            slot = "main",
            videoId = "vidPreFrame",
            playGeneration = 12L,
            sourceAttemptId = 1,
            requestedRole = "WATCH",
            resolvedLifecycle = "VOD",
            presentationType = "VOD_IN_MEMORY_DASH",
            clientUsed = "ANDROID",
            transport = "http_engine_h3",
            failureStage = "load",
            resourceType = "video",
            httpStatus = 403,
            media3ErrorCode = "ERROR_CODE_IO_BAD_HTTP_STATUS",
            playabilityStatus = null,
            terminalCode = "ERROR_CODE_IO_BAD_HTTP_STATUS",
            cacheRoute = "CACHE",
            rangeRewritten = true,
        )

        val serialized = logged.joinToString("\n") { it.second }
        assertFalse(serialized.contains("TOPSECRET"))
        assertFalse(serialized.contains("NSECRET"))
        assertFalse(serialized.contains("POTSECRET"))
        assertFalse(serialized.contains("googlevideo.com/videoplayback"))
        assertTrue(serialized.contains("<redacted-url>"))
        val snap = telemetry.getSnapshot("main")!!
        assertNull(snap.t6FirstFrameRenderedMs)
        assertEquals(1, snap.loadFailureCount)
        assertEquals(0, snap.retryCount)
        assertEquals(403, snap.lastLoadErrorHttpStatus)
        assertEquals("ERROR_CODE_IO_BAD_HTTP_STATUS", snap.lastTerminalErrorCode)
        assertEquals(true, snap.rangeRewritten)
        assertEquals("CACHE", snap.cacheRoute)
    }

    @Test
    fun `recovery confirmed after initial TTFF preserves original failure evidence and cancellation stays separate`() {
        var now = 500L
        val logged = mutableListOf<Pair<String, String>>()
        val telemetry = PlaybackTelemetry(clockMs = { now }, logger = { tag, msg -> logged += tag to msg })

        telemetry.startSession("main", "vidRec", transport = "http_engine_h3", gesture = WatchGesture(480L, 500L), playGeneration = 21L)
        telemetry.recordSourceAttempt("main", "vidRec", 21L, 1, "LIVE", "LIVE_ACTIVE", "LIVE_HLS",
            "ANDROID", "h3", "HlsAndProgressive", false, false, 15L, listOf("ANDROID"), 1L, cacheRoute = "BYPASS", rangeRewritten = false)
        now = 600L
        val firstTtff = telemetry.markFirstFrameRendered("main")
        assertNotNull(firstTtff)
        assertEquals(100L, firstTtff!!.ttffMs)

        now = 900L
        telemetry.recordLoadFailure("main", "vidRec", 21L, 1, "LIVE", "LIVE_ACTIVE", "LIVE_HLS",
            "ANDROID", "h3", "manifest", 403, "InvalidResponseCodeException", true, "fatal_or_canceled",
            cacheRoute = "BYPASS", rangeRewritten = false)
        telemetry.recordRecoveryAttempt("main", "vidRec", 21L, 1, "LIVE", "LIVE_ACTIVE", "LIVE_HLS",
            "ANDROID", "HTTP_403_410", 403, "ERROR_CODE_IO_BAD_HTTP_STATUS")
        telemetry.recordSourceAttempt("main", "vidRec", 21L, 2, "LIVE", "LIVE_ACTIVE", "LIVE_DASH",
            "IOS", "h2", "HlsAndProgressive", true, false, 22L, listOf("ANDROID", "IOS"), 2L,
            cacheRoute = "BYPASS", rangeRewritten = false)
        now = 1_050L
        telemetry.recordRecoveryConfirmed("main", "vidRec", 21L, 2, "HTTP_403_410", "IOS", "LIVE_DASH")

        val snap = telemetry.getSnapshot("main")!!
        assertEquals(100L, snap.ttffMs)
        assertTrue(snap.recoveryConfirmed)
        assertEquals(1, snap.loadFailureCount)
        assertEquals("load", snap.initialFailureStage)
        assertEquals(403, snap.initialFailureHttpStatus)
        assertEquals("manifest", snap.initialFailureResourceType)
        assertEquals("IOS", snap.clientUsed)
        assertEquals("LIVE_DASH", snap.presentationType)
        assertEquals(2, snap.sourceAttemptId)

        telemetry.startSession("main", "vidCancel", transport = "http_engine_h3", playGeneration = 22L)
        telemetry.recordPlaybackCancelled(
            slot = "main",
            videoId = "vidCancel",
            playGeneration = 22L,
            sourceAttemptId = 1,
            requestedRole = "WATCH",
            resolvedLifecycle = "VOD",
            presentationType = "VOD_IN_MEMORY_DASH",
            clientUsed = "ANDROID",
            stage = "startup",
            reason = "superseded",
        )
        val cancelSnap = telemetry.getSnapshot("main")!!
        assertEquals(0, cancelSnap.loadFailureCount)
        assertNull(cancelSnap.lastTerminalErrorCode)
        assertTrue(logged.any { it.first == PlaybackTelemetry.TAG_PLAYBACK_CANCELLED && it.second.contains("superseded") })
    }

    @Test
    fun `unannounced seek jump does not satisfy advancing or recoveryAdvanced`() {
        var now = 1_000L
        val logs = mutableListOf<Pair<String, String>>()
        val telemetry = PlaybackTelemetry(clockMs = { now }, logger = { tag, msg -> logs += tag to msg })

        telemetry.startSession("main", "vidSeek", gesture = WatchGesture(990L, 1_000L), playGeneration = 30L)
        telemetry.markFirstFrameRendered("main")
        telemetry.markPlaying("main", "vidSeek")
        telemetry.recordRecoveryConfirmed("main", "vidSeek", 30L, 2, "BEHIND_LIVE_WINDOW", "IOS", "LIVE_HLS")

        now = 1_100L
        telemetry.markProgress("main", "vidSeek", 1_000L)
        now = 1_200L
        telemetry.markProgress("main", "vidSeek", 15_000L)
        assertFalse(logs.any { it.first == "KTUBER_ADVANCING" })
        assertTrue(logs.any { it.first == PlaybackTelemetry.TAG_DISCONTINUITY })
        assertFalse(telemetry.getSnapshot("main")!!.recoveryAdvanced)

        now = 1_500L
        telemetry.markProgress("main", "vidSeek", 15_300L)
        assertEquals(1, logs.count { it.first == "KTUBER_ADVANCING" })
        assertTrue(telemetry.getSnapshot("main")!!.recoveryAdvanced)
    }
}
