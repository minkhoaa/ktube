package com.ktuber.mediaengine.sabr.session

import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.sabr.cache.SabrSegmentCache
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import com.ktuber.mediaengine.sabr.wire.SabrMediaHeader
import com.ktuber.mediaengine.sabr.wire.SabrProtoCodec
import com.ktuber.mediaengine.sabr.wire.SabrTimeRange
import com.ktuber.mediaengine.sabr.wire.StreamProtectionStatus
import com.ktuber.mediaengine.sabr.wire.UmpPartId
import com.ktuber.mediaengine.sabr.wire.UmpStreamParser
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SabrSessionCoordinatorTest {

    private fun testManifest(videoId: String = "ewFAscg-kb8") = EngineStreamManifest(
        videoId = videoId,
        title = "Test",
        durationMs = 600_000L,
        isLive = false,
        clientUsed = "VISIONOS_1_02",
        userAgent = "UA",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = "https://rr1.googlevideo.com/videoplayback?sabr=1",
        videoStreams = emptyList(),
        audioStreams = emptyList(),
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = 0L,
        expiresAtMs = 9_999_999_999_999L,
        extractLatencyMs = 10L,
        protocol = "h3",
        visitorDataUsed = "vis1",
        broadcastLifecycle = BroadcastLifecycle.VOD,
    )

    private fun ump(type: Int, payload: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(UmpStreamParser.encodeVarInt(type.toLong()))
        out.write(UmpStreamParser.encodeVarInt(payload.size.toLong()))
        out.write(payload)
        return out.toByteArray()
    }

    private fun mediaSegmentUmp(
        headerId: Int,
        videoId: String,
        itag: Int,
        segmentNum: Int,
        payload: ByteArray,
        isInit: Boolean = false,
        compression: Int = 0,
    ): ByteArray {
        val hw = SabrProtoCodec.ProtoWriter()
        hw.writeVarintField(1, headerId.toLong())
        hw.writeString(2, videoId)
        hw.writeVarintField(3, itag.toLong())
        hw.writeVarintField(7, compression.toLong())
        hw.writeBool(8, isInit)
        hw.writeVarintField(9, segmentNum.toLong())
        hw.writeMessage(15, SabrProtoCodec.encodeTimeRange(SabrTimeRange(segmentNum * 5_000L, 5_000L, 1_000)))

        val idBytes = UmpStreamParser.encodeVarInt(headerId.toLong())
        return ump(UmpPartId.MEDIA_HEADER, hw.toByteArray()) +
            ump(UmpPartId.MEDIA, idBytes + payload) +
            ump(UmpPartId.MEDIA_END, idBytes)
    }

    private val noopSink = object : SabrSegmentSink {
        override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
        override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
    }

    @Test
    fun detectsSilent60sGateAfterTwoZeroMediaResponses() {
        val coord = SabrSessionCoordinator(
            initialManifest = testManifest(),
            clientProfile = ClientConfigStore.DEFAULT_ANDROID_VR,
            segmentCache = SabrSegmentCache("ewFAscg-kb8"),
        )
        val policy = SabrProtoCodec.ProtoWriter().apply { writeVarintField(4, 2_000L) }.toByteArray()
        val emptyResp = ump(UmpPartId.NEXT_REQUEST_POLICY, policy)

        coord.processUmpResponse(emptyResp, noopSink)
        assertFailsWith<SabrSoftBlockedException> {
            coord.processUmpResponse(emptyResp, noopSink)
        }
    }

    @Test
    fun followsSabrRedirectAndGuardsAgainstLoops() {
        val coord = SabrSessionCoordinator(
            initialManifest = testManifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("ewFAscg-kb8"),
        )
        val redir = SabrProtoCodec.ProtoWriter().apply { writeString(1, "https://rr2.googlevideo.com/vp?sabr=1") }.toByteArray()
        val frame = ump(UmpPartId.SABR_REDIRECT, redir)

        repeat(SabrSessionCoordinator.MAX_CONSECUTIVE_REDIRECTS) {
            val r = coord.processUmpResponse(frame, noopSink)
            assertEquals("https://rr2.googlevideo.com/vp?sabr=1", r.redirectUrl)
            assertEquals("https://rr2.googlevideo.com/vp?sabr=1", coord.currentStreamingUrl)
        }
        assertFailsWith<SabrRedirectLoopException> {
            coord.processUmpResponse(frame, noopSink)
        }
    }

    @Test
    fun dropsSsapSegmentsWhoseVideoIdDiffers() {
        val cache = SabrSegmentCache("ewFAscg-kb8")
        val coord = SabrSessionCoordinator(
            initialManifest = testManifest("ewFAscg-kb8"),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = cache,
        )
        val received = ArrayList<ByteArray>()
        val sink = object : SabrSegmentSink {
            override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
            override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                received.add(bytes)
            }
        }
        val adSeg = mediaSegmentUmp(1, "ad_video_999", 137, 1, byteArrayOf(1, 2, 3))
        val realSeg = mediaSegmentUmp(200, "ewFAscg-kb8", 137, 1, byteArrayOf(9, 8, 7))
        coord.processUmpResponse(adSeg + realSeg, sink)

        assertEquals(1, received.size)
        assertContentEquals(byteArrayOf(9, 8, 7), received[0])
        assertEquals(1, coord.stats().droppedSsapParts)
    }

    @Test
    fun decompressesGzipPayloadAndStripsDuplicateInit() {
        val coord = SabrSessionCoordinator(
            initialManifest = testManifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("ewFAscg-kb8"),
        )
        val raw = "hello-sabr-segment".toByteArray()
        val gz = ByteArrayOutputStream().use { bos ->
            GZIPOutputStream(bos).use { it.write(raw) }
            bos.toByteArray()
        }
        val inits = ArrayList<ByteArray>()
        val media = ArrayList<ByteArray>()
        val sink = object : SabrSegmentSink {
            override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                inits.add(bytes)
            }

            override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                media.add(bytes)
            }
        }
        val initBytes = byteArrayOf(0, 0, 0, 24, 'f'.code.toByte(), 't'.code.toByte(), 'y'.code.toByte(), 'p'.code.toByte())
        val frame = mediaSegmentUmp(1, "ewFAscg-kb8", 137, 0, initBytes, isInit = true) +
            mediaSegmentUmp(2, "ewFAscg-kb8", 137, 0, initBytes, isInit = true) +
            mediaSegmentUmp(3, "ewFAscg-kb8", 137, 1, gz, isInit = false, compression = SabrMediaHeader.COMPRESSION_GZIP)
        coord.processUmpResponse(frame, sink)

        assertEquals(1, inits.size)
        assertEquals(1, media.size)
        assertContentEquals(raw, media[0])
    }

    @Test
    fun reloadPlayerResponseClearsCookieButKeepsCache() {
        val cache = SabrSegmentCache("ewFAscg-kb8")
        val reloadedManifest = testManifest().copy(
            serverAbrStreamingUrl = "https://rr9.googlevideo.com/vp?sabr=1",
        )
        var seenToken: String? = null
        val coord = SabrSessionCoordinator(
            initialManifest = testManifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = cache,
            callbacks = object : SabrSessionCallbacks {
                override fun onReloadPlayerResponse(reloadToken: String?): EngineStreamManifest {
                    seenToken = reloadToken
                    return reloadedManifest
                }
            },
        )
        val segFrame = mediaSegmentUmp(1, "ewFAscg-kb8", 248, 1, byteArrayOf(5, 6, 7))
        val reloadParams = SabrProtoCodec.ProtoWriter().apply { writeString(1, "tok-xyz") }.toByteArray()
        val reloadCtx = SabrProtoCodec.ProtoWriter().apply { writeMessage(1, reloadParams) }.toByteArray()
        val res = coord.processUmpResponse(segFrame + ump(UmpPartId.RELOAD_PLAYER_RESPONSE, reloadCtx), noopSink)

        assertTrue(res.reloadRequested)
        assertEquals("tok-xyz", seenToken)
        assertEquals("https://rr9.googlevideo.com/vp?sabr=1", coord.currentStreamingUrl)
        assertEquals(1, cache.buildBufferedRanges().size)
    }

    @Test
    fun streamProtectionStatusRejectExhaustsAndThrows() {
        val coord = SabrSessionCoordinator(
            initialManifest = testManifest(),
            clientProfile = ClientConfigStore.DEFAULT_MWEB,
            segmentCache = SabrSegmentCache("ewFAscg-kb8"),
        )
        val sps = SabrProtoCodec.ProtoWriter().apply {
            writeVarintField(1, StreamProtectionStatus.STATUS_ATTESTATION_REJECTED.toLong())
            writeVarintField(2, 2L)
        }.toByteArray()
        val frame = ump(UmpPartId.STREAM_PROTECTION_STATUS, sps)

        coord.processUmpResponse(frame, noopSink)
        assertFailsWith<SabrFatalErrorException> {
            coord.processUmpResponse(frame, noopSink)
        }
    }

    @Test
    fun perTrackEndOfTrackDoesNotCutOtherTrackAndSeekClearsEof() {
        val manifest = testManifest().copy(
            videoStreams = listOf(
                com.ktuber.mediaengine.extractor.EngineStreamFormat(
                    itag = 248, url = "https://rr1/v", mimeType = "video/webm", codecs = "vp9",
                    width = 1920, height = 1080, fps = 30, qualityLabel = "1080p", bitrate = 2_000_000,
                    averageBitrate = null, contentLength = null, approxDurationMs = null,
                    initRange = null, indexRange = null, audioTrack = null,
                    isVideo = true, isAudio = false, isProgressive = false,
                ),
            ),
            audioStreams = listOf(
                com.ktuber.mediaengine.extractor.EngineStreamFormat(
                    itag = 251, url = "https://rr1/a", mimeType = "audio/webm", codecs = "opus",
                    width = null, height = null, fps = null, qualityLabel = null, bitrate = 128_000,
                    averageBitrate = null, contentLength = null, approxDurationMs = null,
                    initRange = null, indexRange = null, audioTrack = null,
                    isVideo = false, isAudio = true, isProgressive = false,
                ),
            ),
        )
        val coord = SabrSessionCoordinator(
            initialManifest = manifest,
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("ewFAscg-kb8"),
        )
        val fmt248 = SabrProtoCodec.encodeFormatId(com.ktuber.mediaengine.sabr.wire.SabrFormatId(itag = 248))
        val eotVideo = SabrProtoCodec.ProtoWriter().apply { writeMessage(1, fmt248) }.toByteArray()
        coord.processUmpResponse(ump(UmpPartId.END_OF_TRACK, eotVideo), noopSink)

        assertTrue(coord.videoEndOfTrackReached)
        assertFalse(coord.audioEndOfTrackReached)

        coord.clearBackoffForSeekOrSwitch()
        assertFalse(coord.videoEndOfTrackReached)
        assertFalse(coord.audioEndOfTrackReached)
    }

    @Test
    fun proactiveReloadTriggersWhenUrlIsExpiringSoonAndEmitsStats() {
        val nowMs = 1_700_000_000_000L
        val expiringManifest = testManifest().copy(
            serverAbrStreamingUrl = "https://rr1.googlevideo.com/vp?expire=1700000030&sabr=1",
        )
        val freshManifest = testManifest().copy(
            serverAbrStreamingUrl = "https://rr2.googlevideo.com/vp?expire=1700010000&sabr=1",
        )
        var lastStats: SabrSessionStats? = null
        val coord = SabrSessionCoordinator(
            initialManifest = expiringManifest,
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("ewFAscg-kb8"),
            callbacks = object : SabrSessionCallbacks {
                override fun onReloadPlayerResponse(reloadToken: String?): EngineStreamManifest = freshManifest
                override fun onStatsUpdated(stats: SabrSessionStats) {
                    lastStats = stats
                }
            },
            clockMs = { nowMs },
        )

        assertTrue(coord.reloadIfExpiringSoon(nowMs))
        assertEquals("https://rr2.googlevideo.com/vp?expire=1700010000&sabr=1", coord.currentStreamingUrl)
        assertEquals(1, coord.stats().reloads)
        assertEquals(1, lastStats?.reloads)
    }
}
