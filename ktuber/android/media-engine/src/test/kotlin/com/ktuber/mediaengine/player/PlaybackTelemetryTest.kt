package com.ktuber.mediaengine.player

import org.json.JSONObject
import org.junit.Assert.assertEquals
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

        // T0: PointerDown at t=1000
        telemetry.markPointerDown("dQw4w9WgXcQ")

        // T1: Tap at t=1110 (+110ms)
        now = 1_110L
        telemetry.startSession(
            slot = "main",
            videoId = "dQw4w9WgXcQ",
            transport = "http_engine_h3",
            standbyBufferingHit = true,
        )

        // T2: Player JSON at t=1230 (+120ms)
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

        // T3: Prewarm 204 at t=1235
        now = 1_235L
        telemetry.markPrewarm204("main", "dQw4w9WgXcQ")
        telemetry.markSourceProvider("main", "dQw4w9WgXcQ", "InMemoryDash")

        // T4: FirstByte at t=1310 (+80ms after T2)
        now = 1_310L
        telemetry.markFirstByte("main", "dQw4w9WgXcQ")

        // T5: DecoderInit at t=1355 (+45ms after T4)
        now = 1_355L
        telemetry.markDecoderInit("main", "c2.qti.av1.decoder.low_latency", 19L)
        telemetry.markRetry("main")
        telemetry.markRetry("main")
        telemetry.markRecovered403("main")
        telemetry.markInitialVideoFormat("main", itag = 399, height = 1080)

        // T6: FirstFrameRendered at t=1390 (+35ms after T5 -> TTFF = 280ms from T1, 390ms from T0)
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

        // Verify KTUBER_TTFF logcat JSON format.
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

        // Second firstFrame callback (e.g., seek or surface re-attach) must be a no-op!
        now = 5_000L
        assertNull(telemetry.markFirstFrameRendered("main"))
        assertEquals(1, logged.size)
        assertEquals(1_390L, telemetry.getSnapshot("main")?.t6FirstFrameRenderedMs)
    }

    @Test
    fun `ignores stale pointerDown timestamps older than TTL and isolates slots`() {
        var now = 1_000L
        val telemetry = PlaybackTelemetry(clockMs = { now }, logger = { _, _ -> })

        telemetry.markPointerDown("oldVid")
        now = 20_000L // > 10s TTL
        telemetry.startSession("main", "oldVid")
        assertNull(telemetry.getSnapshot("main")?.t0PointerDownMs)

        // Start a separate shorts slot concurrently.
        now = 20_100L
        telemetry.startSession("shorts", "short123", transport = "gms_cronet_h3")
        now = 20_160L
        val shortSnap = telemetry.markFirstFrameRendered("shorts")
        assertEquals(60L, shortSnap?.ttffMs)
        assertNull(telemetry.getSnapshot("main")?.t6FirstFrameRenderedMs)

        // Mismatched videoId from superseded request must NOT overwrite current session!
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
}
