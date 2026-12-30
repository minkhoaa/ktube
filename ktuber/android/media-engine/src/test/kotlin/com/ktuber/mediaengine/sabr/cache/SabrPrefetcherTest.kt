package com.ktuber.mediaengine.sabr.cache

import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
import com.ktuber.mediaengine.sabr.wire.SabrProtoCodec
import com.ktuber.mediaengine.sabr.wire.SabrTimeRange
import com.ktuber.mediaengine.sabr.wire.UmpPartId
import com.ktuber.mediaengine.sabr.wire.UmpStreamParser
import java.io.ByteArrayOutputStream
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SabrPrefetcherTest {

    private fun testVideo() = EngineStreamFormat(
        itag = 248, url = "https://rr1.googlevideo.com/v", mimeType = "video/webm", codecs = "vp9",
        width = 1280, height = 720, fps = 30, qualityLabel = "720p", bitrate = 1_500_000,
        averageBitrate = null, contentLength = null, approxDurationMs = null,
        initRange = null, indexRange = null, audioTrack = null,
        isVideo = true, isAudio = false, isProgressive = false,
    )

    private fun testAudio() = EngineStreamFormat(
        itag = 251, url = "https://rr1.googlevideo.com/a", mimeType = "audio/webm", codecs = "opus",
        width = null, height = null, fps = null, qualityLabel = null, bitrate = 128_000,
        averageBitrate = null, contentLength = null, approxDurationMs = null,
        initRange = null, indexRange = null, audioTrack = null,
        isVideo = false, isAudio = true, isProgressive = false, audioChannels = 2,
    )

    private fun testManifest(clientUsed: String = "VISIONOS_1_02", lifecycle: BroadcastLifecycle = BroadcastLifecycle.VOD) =
        EngineStreamManifest(
            videoId = "vid1", title = "t", durationMs = 120_000L, isLive = lifecycle == BroadcastLifecycle.LIVE_ACTIVE,
            clientUsed = clientUsed, userAgent = "UA", hlsManifestUrl = null, dashManifestUrl = null,
            serverAbrStreamingUrl = "https://rr1.googlevideo.com/videoplayback?sabr=1",
            videoStreams = listOf(testVideo()), audioStreams = listOf(testAudio()), progressiveStreams = emptyList(),
            captionTracks = emptyList(), fetchedAtMs = 0L, expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 10L, protocol = "h3", broadcastLifecycle = lifecycle,
        )

    private fun ump(type: Int, payload: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(UmpStreamParser.encodeVarInt(type.toLong()))
        out.write(UmpStreamParser.encodeVarInt(payload.size.toLong()))
        out.write(payload)
        return out.toByteArray()
    }

    private fun mediaSeg(headerId: Int, itag: Int, segNum: Int, payload: ByteArray): ByteArray {
        val hw = SabrProtoCodec.ProtoWriter().apply {
            writeVarintField(1, headerId.toLong())
            writeString(2, "vid1")
            writeVarintField(3, itag.toLong())
            writeVarintField(9, segNum.toLong())
            writeMessage(15, SabrProtoCodec.encodeTimeRange(SabrTimeRange(segNum * 5_000L, 5_000L, 1_000)))
        }.toByteArray()
        val idBytes = UmpStreamParser.encodeVarInt(headerId.toLong())
        return ump(UmpPartId.MEDIA_HEADER, hw) + ump(UmpPartId.MEDIA, idBytes + payload) + ump(UmpPartId.MEDIA_END, idBytes)
    }

    @Test
    fun prefetchCachesVideoAndAudioInSingleRoundTrip() {
        var calls = 0
        val cache = SabrSegmentCache("vid1")
        val frame = mediaSeg(1, 248, 1, ByteArray(120) { 1 }) + mediaSeg(2, 251, 1, ByteArray(40) { 2 })
        val transport = SabrHttpPostTransport { _, _, _ ->
            calls++
            frame
        }
        val res = SabrPrefetcher.prefetchInitialSegments(
            manifest = testManifest(),
            clientConfigStore = ClientConfigStore(),
            segmentCache = cache,
            transport = transport,
            selectedVideo = testVideo(),
            selectedAudio = testAudio(),
            resumePositionMs = 15_000L,
        )
        assertTrue(res.succeeded)
        assertFalse(res.redirectFollowed)
        assertEquals(1, calls)
        assertEquals(2, res.cachedSegments)
        assertEquals(160L, res.mediaBytesCached)
        assertEquals(2, cache.buildBufferedRanges().size)
    }

    @Test
    fun prefetchFollowsSingleRedirectOnZeroMedia() {
        var calls = 0
        val cache = SabrSegmentCache("vid1")
        val redir = ump(
            UmpPartId.SABR_REDIRECT,
            SabrProtoCodec.ProtoWriter().apply { writeString(1, "https://rr2.googlevideo.com/vp?sabr=1") }.toByteArray(),
        )
        val seg = mediaSeg(1, 248, 1, ByteArray(80) { 5 })
        val transport = SabrHttpPostTransport { _, _, _ ->
            calls++
            if (calls == 1) redir else seg
        }
        val res = SabrPrefetcher.prefetchInitialSegments(
            manifest = testManifest(),
            clientConfigStore = ClientConfigStore(),
            segmentCache = cache,
            transport = transport,
            selectedVideo = testVideo(),
            selectedAudio = testAudio(),
        )
        assertTrue(res.succeeded)
        assertTrue(res.redirectFollowed)
        assertEquals(2, calls)
        assertEquals(1, res.cachedSegments)
    }

    @Test
    fun prefetchRejectsLiveAndNonSabrClients() {
        val transport = SabrHttpPostTransport { _, _, _ -> error("should not be called") }
        val store = ClientConfigStore()
        val liveRes = SabrPrefetcher.prefetchInitialSegments(
            manifest = testManifest(lifecycle = BroadcastLifecycle.LIVE_ACTIVE),
            clientConfigStore = store,
            segmentCache = SabrSegmentCache("vid1"),
            transport = transport,
            selectedVideo = testVideo(),
            selectedAudio = testAudio(),
        )
        assertFalse(liveRes.succeeded)

        val iosProducerRes = SabrPrefetcher.prefetchInitialSegments(
            manifest = testManifest(clientUsed = "IOS_PRODUCER_0_147_945"),
            clientConfigStore = store,
            segmentCache = SabrSegmentCache("vid1"),
            transport = transport,
            selectedVideo = testVideo(),
            selectedAudio = testAudio(),
        )
        assertFalse(iosProducerRes.succeeded)
    }
}
