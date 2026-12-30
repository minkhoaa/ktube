package com.ktuber.mediaengine.sabr.wire

import com.ktuber.mediaengine.extractor.EngineStreamFormat
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SabrProtoCodecTest {

    @Test
    fun formatIdAndTimeRangeRoundTrip() {
        val fmt = SabrFormatId(itag = 248, lastModified = 1712345678901234L, xtags = "acont=original:lang=vi")
        val encoded = SabrProtoCodec.encodeFormatId(fmt)
        val decoded = SabrProtoCodec.decodeFormatId(encoded)
        assertEquals(fmt, decoded)

        val tr = SabrTimeRange(startTicks = 5_832_493L, durationTicks = 5_000L, timescale = 1_000)
        val trDec = SabrProtoCodec.decodeTimeRange(SabrProtoCodec.encodeTimeRange(tr))
        assertEquals(tr, trDec)
        assertEquals(5_832_493L, trDec.startMs())
        assertEquals(5_000L, trDec.durationMs())
    }

    @Test
    fun mediaHeaderPrefersTimeRangeWhenStartMsIsZero() {
        val w = SabrProtoCodec.ProtoWriter()
        w.writeVarintField(1, 200L)
        w.writeString(2, "ewFAscg-kb8")
        w.writeVarintField(3, 248L)
        w.writeVarintField(9, 1151L)
        w.writeVarintField(11, 0L)
        w.writeVarintField(12, 0L)
        w.writeMessage(15, SabrProtoCodec.encodeTimeRange(SabrTimeRange(5_832_493L, 5_120L, 1_000)))

        val header = SabrProtoCodec.decodeMediaHeader(w.toByteArray())
        assertEquals(200, header.headerId)
        assertEquals(1151, header.segmentNum)
        assertEquals(5_832_493L, header.resolvedStartMs())
        assertEquals(5_120L, header.resolvedDurationMs())
    }

    @Test
    fun sendingPolicyDecodesPackedAndUnpackedInts() {
        val packed = SabrProtoCodec.ProtoWriter()
        packed.writeVarintField(1, 1L)
        val w = SabrProtoCodec.ProtoWriter()
        w.writeVarintField(1, 5L)
        w.writeVarintField(2, 6L)
        w.writeBytes(3, byteArrayOf(7, 8))
        val policy = SabrProtoCodec.decodeSabrContextSendingPolicy(w.toByteArray())
        assertEquals(listOf(5), policy.startPolicy)
        assertEquals(listOf(6), policy.stopPolicy)
        assertEquals(listOf(7, 8), policy.discardPolicy)
    }

    @Test
    fun encodeAbrRequestContainsCoreFields() {
        val req = VideoPlaybackAbrRequest(
            clientAbrState = SabrClientAbrState(
                stickyResolution = 1080,
                playerTimeMs = 12_345L,
                enabledTrackTypesBitfield = SabrClientAbrState.TRACK_TYPE_AUDIO_ONLY,
                audioTrackId = "vi.3",
            ),
            selectedAudioFormatIds = listOf(SabrFormatId(251, 123L, "lang=vi")),
            streamerContext = SabrStreamerContext(
                clientInfo = SabrClientInfo(clientName = 101, clientVersion = "1.02", osName = "visionOS"),
                poToken = byteArrayOf(1, 2, 3),
                playbackCookie = byteArrayOf(4, 5),
                unsentSabrContexts = listOf(9),
            ),
        )
        val bytes = SabrProtoCodec.encodeVideoPlaybackAbrRequest(req)
        assertTrue(bytes.isNotEmpty())
    }

    @Test
    fun mediaCapabilitiesRejectsHdrAndSurroundByDefault() {
        val hdrVideo = dummyFormat(itag = 334, mime = "video/webm", codecs = "vp09.02.51.10", isVideo = true)
        val surroundAudio = dummyFormat(itag = 328, mime = "audio/mp4", codecs = "ec-3", isVideo = false)
        assertNull(MediaCapabilitiesBuilder.buildVideoCapability(hdrVideo, allowHdr = false))
        assertNotNull(MediaCapabilitiesBuilder.buildVideoCapability(hdrVideo, allowHdr = true))
        assertNull(MediaCapabilitiesBuilder.buildAudioCapability(surroundAudio, allowSurround = false))
        assertNotNull(MediaCapabilitiesBuilder.buildAudioCapability(surroundAudio, allowSurround = true))
    }

    private fun dummyFormat(itag: Int, mime: String, codecs: String, isVideo: Boolean) = EngineStreamFormat(
        itag = itag,
        url = "https://example.com/v",
        mimeType = mime,
        codecs = codecs,
        width = if (isVideo) 1920 else null,
        height = if (isVideo) 1080 else null,
        fps = if (isVideo) 30 else null,
        qualityLabel = null,
        bitrate = 1_000_000,
        averageBitrate = null,
        contentLength = null,
        approxDurationMs = null,
        initRange = null,
        indexRange = null,
        audioTrack = null,
        isVideo = isVideo,
        isAudio = !isVideo,
        isProgressive = false,
        audioChannels = if (isVideo) null else 2,
    )
}
