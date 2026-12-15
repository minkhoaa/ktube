package com.ktuber.mediaengine.dash

import androidx.media3.common.MimeTypes
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HardwareCodecSelectorTest {

    private fun makeVideoStream(
        itag: Int,
        height: Int,
        mimeType: String,
        codecs: String,
        bitrate: Int = 2_000_000,
        fps: Int = 30,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag",
        mimeType = mimeType,
        codecs = codecs,
        width = height * 16 / 9,
        height = height,
        fps = fps,
        qualityLabel = "${height}p",
        bitrate = bitrate,
        averageBitrate = bitrate,
        contentLength = 10_000_000L,
        approxDurationMs = 120_000L,
        initRange = ByteRange(0, 739),
        indexRange = ByteRange(740, 1499),
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    @Test
    fun `detects flagship hardware AV1 VP9 AVC and ignores encoders and software decoders`() {
        val probe = CodecProbe {
            listOf(
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.qti.av1.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.android.av1.decoder", false, false, false),
                CodecCapabilityInfo(MimeTypes.VIDEO_VP9, "c2.qti.vp9.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_H264, "c2.qti.avc.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.qti.av1.encoder", true, true, true),
            )
        }
        val selector = HardwareCodecSelector(probe = probe, warmMedia3Cache = false)
        val profile = selector.getProfile()

        assertTrue(profile.hwAv1)
        assertTrue(profile.hwAv1LowLatency)
        assertTrue(profile.hwVp9)
        assertTrue(profile.hwVp9LowLatency)
        assertTrue(profile.hwAvc)
        assertTrue(profile.hwAvcLowLatency)
    }

    @Test
    fun `ignores hardware encoders when device lacks hardware decoder`() {
        val probe = CodecProbe {
            listOf(
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.vendor.av1.encoder", isEncoder = true, isHardwareAccelerated = true, isLowLatency = true),
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.android.av1.decoder", isEncoder = false, isHardwareAccelerated = false, isLowLatency = false),
                CodecCapabilityInfo(MimeTypes.VIDEO_H264, "OMX.qcom.video.decoder.avc", isEncoder = false, isHardwareAccelerated = true, isLowLatency = false),
            )
        }
        val selector = HardwareCodecSelector(probe = probe, warmMedia3Cache = false)
        val profile = selector.getProfile()

        assertFalse(profile.hwAv1)
        assertFalse(profile.hwVp9)
        assertTrue(profile.hwAvc)
    }

    @Test
    fun `prefers HW AV1 for 4K and VP9 for 720p-1080p on flagship hardware`() {
        val flagshipProfile = HardwareCodecProfile(
            hwAv1 = true,
            hwAv1LowLatency = true,
            hwVp9 = true,
            hwVp9LowLatency = true,
            hwAvc = true,
            hwAvcLowLatency = true,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)

        assertEquals(
            listOf(MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_H264),
            selector.preferredVideoMimeTypes(2160, flagshipProfile).toList(),
        )
        assertEquals(
            listOf(MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_H264),
            selector.preferredVideoMimeTypes(1080, flagshipProfile).toList(),
        )
        assertEquals(
            listOf(MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_H264),
            selector.preferredVideoMimeTypes(720, flagshipProfile).toList(),
        )

        val streams = listOf(
            makeVideoStream(137, 1080, "video/mp4", "avc1.640028", 4_000_000),
            makeVideoStream(248, 1080, "video/webm", "vp9", 2_500_000),
            makeVideoStream(399, 1080, "video/mp4", "av01.0.08M.08", 2_000_000),
            makeVideoStream(313, 2160, "video/webm", "vp9", 18_000_000),
            makeVideoStream(401, 2160, "video/mp4", "av01.0.12M.08", 12_000_000),
        )

        val best4k = selector.pickBestStreamForHeight(streams, 2160, flagshipProfile)
        assertEquals(401, best4k?.itag)

        val best1080 = selector.pickBestStreamForHeight(streams, 1080, flagshipProfile)
        assertEquals(248, best1080?.itag)

        // Fat H.264 1080p duplicate should be dropped when HW VP9/AV1 cover 1080p.
        val rankedAll = selector.selectAndRankVideoStreams(streams, targetHeight = 0, profile = flagshipProfile)
        assertFalse(rankedAll.any { it.itag == 137 })
    }

    @Test
    fun `drops software AV1 when device lacks HW AV1 and uses VP9`() {
        val midRangeProfile = HardwareCodecProfile(
            hwAv1 = false,
            hwAv1LowLatency = false,
            hwVp9 = true,
            hwVp9LowLatency = false,
            hwAvc = true,
            hwAvcLowLatency = false,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)
        val streams = listOf(
            makeVideoStream(401, 2160, "video/mp4", "av01.0.12M.08"),
            makeVideoStream(313, 2160, "video/webm", "vp9"),
            makeVideoStream(248, 1080, "video/webm", "vp9"),
            makeVideoStream(137, 1080, "video/mp4", "avc1.640028"),
        )

        val ranked = selector.selectAndRankVideoStreams(streams, targetHeight = 2160, profile = midRangeProfile)
        assertFalse("Software AV1 must be excluded when VP9 exists", ranked.any { it.itag == 401 })
        assertEquals(313, ranked.first().itag)
        assertEquals(listOf(MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_H264), selector.preferredVideoMimeTypes(2160, midRangeProfile).toList())
    }

    @Test
    fun `falls back to H264 when device has neither HW AV1 nor HW VP9`() {
        val legacyProfile = HardwareCodecProfile(
            hwAv1 = false,
            hwAv1LowLatency = false,
            hwVp9 = false,
            hwVp9LowLatency = false,
            hwAvc = true,
            hwAvcLowLatency = false,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)
        val streams = listOf(
            makeVideoStream(399, 1080, "video/mp4", "av01.0.08M.08"),
            makeVideoStream(248, 1080, "video/webm", "vp9"),
            makeVideoStream(137, 1080, "video/mp4", "avc1.640028"),
            makeVideoStream(136, 720, "video/mp4", "avc1.4d401f"),
        )

        val ranked = selector.selectAndRankVideoStreams(streams, targetHeight = 1080, profile = legacyProfile)
        assertTrue(ranked.all { HardwareCodecSelector.classifyCodec(it.codecs, it.mimeType) == VideoCodecFamily.AVC })
        assertEquals(137, ranked.first().itag)
        assertEquals(MimeTypes.VIDEO_H264, selector.preferredVideoMimeTypes(1080, legacyProfile).first())
    }

    @Test
    fun `preserves H264 when video only offers H264 streams even on modern devices`() {
        val flagshipProfile = HardwareCodecProfile(
            hwAv1 = true,
            hwAv1LowLatency = true,
            hwVp9 = true,
            hwVp9LowLatency = true,
            hwAvc = true,
            hwAvcLowLatency = true,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)
        val onlyAvc = listOf(makeVideoStream(136, 720, "video/mp4", "avc1.4d401f"))

        val ranked = selector.selectAndRankVideoStreams(onlyAvc, targetHeight = 0, profile = flagshipProfile)
        assertEquals(1, ranked.size)
        assertEquals(136, ranked.first().itag)
    }

    @Test
    fun `handles empty list and probe exceptions safely`() {
        val failingSelector = HardwareCodecSelector(
            probe = { throw RuntimeException("codec list failure") },
            warmMedia3Cache = false,
        )
        val profile = failingSelector.getProfile()
        assertFalse(profile.hwAv1)
        assertFalse(profile.hwVp9)
        assertFalse(profile.hwAvc)
        assertTrue(failingSelector.selectAndRankVideoStreams(emptyList()).isEmpty())
    }

    @Test
    fun `handles portrait Shorts dimensions accurately without misclassifying 1080x1920 as 4K`() {
        val flagshipProfile = HardwareCodecProfile(
            hwAv1 = true,
            hwAv1LowLatency = true,
            hwVp9 = true,
            hwVp9LowLatency = true,
            hwAvc = true,
            hwAvcLowLatency = true,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)

        fun portraitStream(itag: Int, shortSide: Int, longSide: Int, mime: String, codecs: String) =
            makeVideoStream(itag, longSide, mime, codecs).copy(
                width = shortSide,
                height = longSide,
                qualityLabel = "${shortSide}p",
            )

        val portraitStreams = listOf(
            portraitStream(243, 360, 640, "video/webm", "vp9"),
            portraitStream(244, 480, 854, "video/webm", "vp9"),
            portraitStream(247, 720, 1280, "video/webm", "vp9"),
            portraitStream(248, 1080, 1920, "video/webm", "vp9"),
            portraitStream(399, 1080, 1920, "video/mp4", "av01.0.08M.08"),
        )

        assertEquals(720, HardwareCodecSelector.effectiveResolutionTier(portraitStreams[2]))
        assertEquals(1080, HardwareCodecSelector.effectiveResolutionTier(portraitStreams[3]))
        assertTrue(HardwareCodecSelector.isPortrait(portraitStreams[3]))

        // Picking 720p portrait MUST return 720x1280 (itag 247), not 360x640!
        assertEquals(247, selector.pickBestStreamForHeight(portraitStreams, 720, flagshipProfile)?.itag)

        // 1080x1920 portrait is 1080p (not 4K), so Auto ranks VP9 (248) ahead of AV1 (399).
        val rankedAuto = selector.selectAndRankVideoStreams(portraitStreams, targetHeight = 0, profile = flagshipProfile)
        assertEquals(248, rankedAuto.first().itag)
    }

    @Test
    fun `prioritizes VP9 MIME over AV1 for 2160p when AV1 stops at 1080p`() {
        val flagshipProfile = HardwareCodecProfile(
            hwAv1 = true,
            hwAv1LowLatency = true,
            hwVp9 = true,
            hwVp9LowLatency = true,
            hwAvc = true,
            hwAvcLowLatency = true,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)

        val vp9Only4k = listOf(
            makeVideoStream(399, 1080, "video/mp4", "av01.0.08M.08"),
            makeVideoStream(248, 1080, "video/webm", "vp9"),
            makeVideoStream(313, 2160, "video/webm", "vp9"),
        )
        assertEquals(
            listOf(MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_H264),
            selector.preferredVideoMimeTypesForStreams(vp9Only4k, targetHeight = 2160, profile = flagshipProfile).toList(),
        )

        // When AV1 ALSO provides 2160p, HW AV1 remains first for 4K.
        val both4k = vp9Only4k + makeVideoStream(401, 2160, "video/mp4", "av01.0.12M.08")
        assertEquals(
            listOf(MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_H264),
            selector.preferredVideoMimeTypesForStreams(both4k, targetHeight = 2160, profile = flagshipProfile).toList(),
        )
    }

    @Test
    fun `getCachedProfileOrFallback never blocks during warmup and warmup thread uses NORM_PRIORITY`() {
        val probeStarted = java.util.concurrent.CountDownLatch(1)
        val allowProbeFinish = java.util.concurrent.CountDownLatch(1)
        val observedPriority = java.util.concurrent.atomic.AtomicInteger(-1)

        val selector = HardwareCodecSelector(
            probe = {
                observedPriority.set(Thread.currentThread().priority)
                probeStarted.countDown()
                allowProbeFinish.await(5, java.util.concurrent.TimeUnit.SECONDS)
                listOf(
                    CodecCapabilityInfo(
                        mimeType = MimeTypes.VIDEO_AV1,
                        name = "c2.qti.av1.decoder.low_latency",
                        isEncoder = false,
                        isHardwareAccelerated = true,
                        isLowLatency = true,
                        supportsTenBitHdr = true,
                    ),
                    CodecCapabilityInfo(
                        mimeType = MimeTypes.VIDEO_VP9,
                        name = "c2.qti.vp9.decoder",
                        isEncoder = false,
                        isHardwareAccelerated = true,
                        isLowLatency = false,
                        supportsTenBitHdr = true,
                    ),
                    CodecCapabilityInfo(
                        mimeType = MimeTypes.VIDEO_H265,
                        name = "c2.qti.hevc.decoder",
                        isEncoder = false,
                        isHardwareAccelerated = true,
                        isLowLatency = false,
                        supportsTenBitHdr = true,
                    ),
                )
            },
            warmMedia3Cache = false,
        )

        selector.warmUpAsync()
        assertTrue("Warmup thread should start promptly", probeStarted.await(3, java.util.concurrent.TimeUnit.SECONDS))
        assertEquals("Warmup thread must run at NORM_PRIORITY to avoid priority inversion", Thread.NORM_PRIORITY, observedPriority.get())

        // While probe is still holding lock, getCachedProfileOrFallback() returns immediately without blocking!
        val fallback = selector.getCachedProfileOrFallback()
        assertFalse(fallback.hwAv1)
        assertTrue(fallback.hwVp9)
        assertTrue(fallback.hwAvc)

        // Release probe and verify cached profile updates to real capabilities including 10-bit HDR flags.
        allowProbeFinish.countDown()
        val realProfile = selector.getProfile()
        assertTrue(realProfile.hwAv1)
        assertTrue(realProfile.hwAv1Main10)
        assertTrue(realProfile.hwVp9)
        assertTrue(realProfile.hwVp9Profile2)
        assertTrue(realProfile.hwHevcMain10)
        assertEquals(realProfile, selector.getCachedProfileOrFallback())
    }
}
