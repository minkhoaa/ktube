package com.ktuber.mediaengine.dash

import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.dash.manifest.Representation
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class InMemoryDashBuilderTest {

    private val flagshipProfile = HardwareCodecProfile(
        hwAv1 = true,
        hwAv1LowLatency = true,
        hwVp9 = true,
        hwVp9LowLatency = true,
        hwAvc = true,
        hwAvcLowLatency = true,
    )

    private val builder = InMemoryDashBuilder(
        codecSelector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false),
    )

    private fun videoFormat(
        itag: Int,
        height: Int,
        mimeType: String,
        codecs: String,
        initRange: ByteRange? = ByteRange(0, 739),
        indexRange: ByteRange? = ByteRange(740, 1599),
        approxDurationMs: Long? = 212_000L,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&id=abc",
        mimeType = mimeType,
        codecs = codecs,
        width = height * 16 / 9,
        height = height,
        fps = 60,
        qualityLabel = "${height}p60",
        bitrate = height * 2_000,
        averageBitrate = height * 1_800,
        contentLength = 25_000_000L,
        approxDurationMs = approxDurationMs,
        initRange = initRange,
        indexRange = indexRange,
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun audioFormat(
        itag: Int,
        trackId: String,
        lang: String,
        displayName: String,
        isDefault: Boolean = false,
        isAutoDubbed: Boolean = false,
        mimeType: String = "audio/mp4",
        codecs: String = "mp4a.40.2",
        initRange: ByteRange? = ByteRange(0, 631),
        indexRange: ByteRange? = ByteRange(632, 1199),
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&xtags=acont%3D$trackId",
        mimeType = mimeType,
        codecs = codecs,
        width = null,
        height = null,
        fps = null,
        qualityLabel = null,
        bitrate = 131_000,
        averageBitrate = 128_000,
        contentLength = 3_400_000L,
        approxDurationMs = 212_000L,
        initRange = initRange,
        indexRange = indexRange,
        audioTrack = EngineAudioTrack(
            id = trackId,
            displayName = displayName,
            languageCode = lang,
            isDefault = isDefault,
            isAutoDubbed = isAutoDubbed,
        ),
        isVideo = false,
        isAudio = true,
        isProgressive = false,
    )

    private fun baseManifest(
        videoId: String = "0e3GPea1Tyg",
        durationMs: Long = 212_000L,
        isLive: Boolean = false,
        videos: List<EngineStreamFormat>,
        audios: List<EngineStreamFormat>,
    ) = EngineStreamManifest(
        videoId = videoId,
        title = "Test Video",
        durationMs = durationMs,
        isLive = isLive,
        clientUsed = "ANDROID_20_10_38",
        userAgent = "com.google.android.youtube/20.10.38",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = "https://rr2---sn.googlevideo.com/videoplayback?sabr=1",
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = 1_000L,
        expiresAtMs = 21_600_000L,
        extractLatencyMs = 140L,
        protocol = "h3",
    )

    @Test
    fun `builds in-memory DashManifest with separate multi-dub audio AdaptationSets and non-colliding cache keys`() {
        val manifest = baseManifest(
            videos = listOf(
                videoFormat(248, 1080, "video/webm; codecs=\"vp9\"", "vp9"),
                videoFormat(247, 720, "video/webm", "vp9"),
                videoFormat(401, 2160, "video/mp4", "av01.0.12M.08"),
                videoFormat(137, 1080, "video/mp4", "avc1.640028"),
            ),
            audios = listOf(
                audioFormat(140, "en.4", "en", "English original", isDefault = true),
                audioFormat(140, "vi.3", "vi", "Vietnamese", isDefault = false, isAutoDubbed = true),
                audioFormat(140, "es.3", "es", "Spanish", isDefault = false, isAutoDubbed = true),
            ),
        )

        val dash = builder.build(
            manifest = manifest,
            preferredQualityHeight = 0,
            preferVietnameseAudio = true,
            profile = flagshipProfile,
        )

        assertNotNull(dash)
        assertFalse(dash!!.dynamic)
        assertEquals(212_000L, dash.durationMs)
        assertEquals(1, dash.periodCount)

        val period = dash.getPeriod(0)
        val videoSets = period.adaptationSets.filter { it.type == C.TRACK_TYPE_VIDEO }
        val audioSets = period.adaptationSets.filter { it.type == C.TRACK_TYPE_AUDIO }

        assertEquals(3, videoSets.size)
        assertEquals(MimeTypes.VIDEO_H264, videoSets[2].representations.first().format.sampleMimeType)
        assertEquals(MimeTypes.VIDEO_VP9, videoSets[0].representations.first().format.sampleMimeType)
        assertEquals(MimeTypes.VIDEO_AV1, videoSets[1].representations.first().format.sampleMimeType)

        assertEquals(3, audioSets.size)
        val viRep = audioSets[0].representations.first() as Representation.SingleSegmentRepresentation
        val enRep = audioSets[1].representations.first() as Representation.SingleSegmentRepresentation
        val esRep = audioSets[2].representations.first() as Representation.SingleSegmentRepresentation

        assertEquals("vi", viRep.format.language)
        assertEquals("vi.3#140", viRep.format.id)
        assertTrue((viRep.format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0)
        assertTrue((viRep.format.roleFlags and C.ROLE_FLAG_DUB) != 0)

        assertEquals("en", enRep.format.language)
        assertEquals("en.4#140", enRep.format.id)
        assertEquals("es", esRep.format.language)

        assertNotEquals(viRep.cacheKey, enRep.cacheKey)
        assertNotEquals(viRep.cacheKey, esRep.cacheKey)
        assertTrue(viRep.cacheKey!!.contains("/aud/vi.3"))
        assertTrue(enRep.cacheKey!!.contains("/aud/en.4"))

        val initUri = viRep.initializationUri
        val indexUri = viRep.indexUri
        assertNotNull(initUri)
        assertNotNull(indexUri)
        assertEquals(0L, initUri!!.start)
        assertEquals(632L, initUri.length)
        assertEquals(632L, indexUri!!.start)
        assertEquals(568L, indexUri.length)
    }

    @Test
    fun `places HW AV1 video AdaptationSet first when 4K preferredQualityHeight requested`() {
        val manifest = baseManifest(
            videos = listOf(
                videoFormat(313, 2160, "video/webm", "vp9"),
                videoFormat(401, 2160, "video/mp4", "av01.0.12M.08"),
            ),
            audios = listOf(audioFormat(140, "en.4", "en", "English", isDefault = true)),
        )

        val dash = builder.build(
            manifest = manifest,
            preferredQualityHeight = 2160,
            preferVietnameseAudio = false,
            profile = flagshipProfile,
        )

        assertNotNull(dash)
        val videoSets = dash!!.getPeriod(0).adaptationSets.filter { it.type == C.TRACK_TYPE_VIDEO }
        assertEquals(MimeTypes.VIDEO_AV1, videoSets[0].representations.first().format.sampleMimeType)
        assertEquals(MimeTypes.VIDEO_VP9, videoSets[1].representations.first().format.sampleMimeType)
    }

    @Test
    fun `returns null for live streams or missing initRange and indexRange`() {
        val liveManifest = baseManifest(
            isLive = true,
            videos = listOf(videoFormat(248, 1080, "video/webm", "vp9")),
            audios = listOf(audioFormat(140, "en.4", "en", "English")),
        )
        assertFalse(builder.canBuild(liveManifest))
        assertNull(builder.build(liveManifest, profile = flagshipProfile))

        val missingVideoRanges = baseManifest(
            videos = listOf(videoFormat(248, 1080, "video/webm", "vp9", initRange = null, indexRange = null)),
            audios = listOf(audioFormat(140, "en.4", "en", "English")),
        )
        assertFalse(builder.canBuild(missingVideoRanges))
        assertNull(builder.build(missingVideoRanges, profile = flagshipProfile))

        val missingAudioRanges = baseManifest(
            videos = listOf(videoFormat(248, 1080, "video/webm", "vp9")),
            audios = listOf(audioFormat(140, "en.4", "en", "English", initRange = null, indexRange = null)),
        )
        assertFalse(builder.canBuild(missingAudioRanges))
        assertNull(builder.build(missingAudioRanges, profile = flagshipProfile))
    }

    @Test
    fun `deduplicates duplicate itags and falls back to approxDurationMs when durationMs is zero`() {
        val manifest = baseManifest(
            durationMs = 0L,
            videos = listOf(
                videoFormat(248, 1080, "video/webm", "vp9", approxDurationMs = 95_000L),
                videoFormat(248, 1080, "video/webm", "vp9", approxDurationMs = 95_000L),
            ),
            audios = emptyList(),
        ).copy(playbackIntent = com.ktuber.mediaengine.extractor.PlaybackIntent.SILENT_VIDEO_ALLOWED)

        val dash = builder.build(manifest, profile = flagshipProfile)
        assertNotNull(dash)
        assertEquals(95_000L, dash!!.durationMs)
        val videoSet = dash.getPeriod(0).adaptationSets.single()
        assertEquals(1, videoSet.representations.size)
    }

    @Test
    fun `derives audio language code from trackId prefix when languageCode is null`() {
        val viMissingLang = audioFormat(140, "vi.3", "", "Vietnamese", isDefault = false, isAutoDubbed = true)
            .copy(
                audioTrack = EngineAudioTrack(
                    id = "vi.3",
                    displayName = "Vietnamese",
                    languageCode = null,
                    isDefault = false,
                    isAutoDubbed = true,
                ),
            )
        val manifest = baseManifest(
            videos = listOf(videoFormat(248, 1080, "video/webm", "vp9")),
            audios = listOf(
                audioFormat(140, "en.4", "en", "English", isDefault = true),
                viMissingLang,
            ),
        )
        val dash = builder.build(manifest, preferVietnameseAudio = true, profile = flagshipProfile)
        assertNotNull(dash)
        val audioSets = dash!!.getPeriod(0).adaptationSets.filter { it.type == C.TRACK_TYPE_AUDIO }
        assertEquals(2, audioSets.size)
        assertEquals("vi", audioSets[0].representations.first().format.language)
        assertTrue((audioSets[0].representations.first().format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0)
        assertEquals(0, audioSets[1].representations.first().format.selectionFlags and C.SELECTION_FLAG_DEFAULT)
    }

    @Test
    fun `prefers original Vietnamese over auto-dubbed Vietnamese and parses BCP-47 region tags`() {
        val viAuto = audioFormat(140, "vi.3", "vi", "Vietnamese (auto-dubbed)", isDefault = false, isAutoDubbed = true)
        val viHuman = audioFormat(140, "vi.4", "vi", "Vietnamese", isDefault = false, isAutoDubbed = false)
        val ptBr = audioFormat(140, "pt-BR.4", "", "Portuguese (Brazil)").copy(
            audioTrack = EngineAudioTrack(
                id = "pt-BR.4",
                displayName = "Portuguese (Brazil)",
                languageCode = null,
                isDefault = false,
                isAutoDubbed = false,
            ),
        )
        val zeroBitrateVideo = videoFormat(248, 1080, "video/webm", "vp9").copy(bitrate = 0, averageBitrate = 0)

        val manifest = baseManifest(
            videos = listOf(zeroBitrateVideo),
            audios = listOf(viAuto, ptBr, viHuman),
        )

        val dash = builder.build(manifest, preferVietnameseAudio = true, profile = flagshipProfile)
        assertNotNull(dash)
        val period = dash!!.getPeriod(0)
        val videoRep = period.adaptationSets.first { it.type == C.TRACK_TYPE_VIDEO }.representations.first()
        assertEquals(androidx.media3.common.Format.NO_VALUE, videoRep.format.averageBitrate)
        assertEquals(androidx.media3.common.Format.NO_VALUE, videoRep.format.peakBitrate)

        val audioSets = period.adaptationSets.filter { it.type == C.TRACK_TYPE_AUDIO }
        assertEquals(3, audioSets.size)
        assertEquals("vi.4#140", audioSets[0].representations.first().format.id)
        assertTrue((audioSets[0].representations.first().format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0)
        assertEquals("vi.3#140", audioSets[1].representations.first().format.id)
        assertEquals(0, audioSets[1].representations.first().format.selectionFlags and C.SELECTION_FLAG_DEFAULT)
        assertEquals("pt-br", audioSets[2].representations.first().format.language)
    }

    @Test
    fun `detects 10-bit HDR codecs accurately without false positives on 8-bit level 10M AV1`() {
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("vp09.02.51.10.01.09.16.09.00"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("vp09.03.51.10"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("mp4a.40.2, vp09.02.51.10"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("av01.0.09M.10"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("av01.0.12M.10.0.110.09.16.09.0"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("av01.0.13H.12"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("hev1.2.4.L153.B0"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("hvc1.2.4.L150.B0"))
        assertTrue(InMemoryDashBuilder.isHdrOrTenBitCodec("mp4a.40.2, hvc1.2.4.L150.B0"))

        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("vp9"))
        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("vp09.00.41.08"))
        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("av01.0.08M.08"))
        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("av01.0.10M.08"))
        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("av01.0.12M.08"))
        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("hev1.1.6.L93.B0"))
        assertFalse(InMemoryDashBuilder.isHdrOrTenBitCodec("avc1.640028"))
    }

    @Test
    fun `filters unverified 10-bit HDR streams on SDR profile and separates HDR AdaptationSets on HDR-capable profile`() {
        val vp9Sdr1080 = videoFormat(248, 1080, "video/webm", "vp9")
        val vp9Hdr2160 = videoFormat(337, 2160, "video/webm", "vp09.02.51.10.01.09.16.09.00")
            .copy(qualityLabel = "2160p60 HDR")
        val av1Sdr1080 = videoFormat(399, 1080, "video/mp4", "av01.0.08M.08")
        val av1Hdr2160 = videoFormat(701, 2160, "video/mp4", "av01.0.12M.10.0.110.09.16.09.0")
            .copy(qualityLabel = "2160p60 HDR")

        val mixedManifest = baseManifest(
            videos = listOf(vp9Sdr1080, vp9Hdr2160, av1Sdr1080, av1Hdr2160),
            audios = listOf(audioFormat(140, "en.4", "en", "English", isDefault = true)),
        )

        val sdrDash = builder.build(mixedManifest, profile = flagshipProfile)
        assertNotNull(sdrDash)
        val sdrVideoSets = sdrDash!!.getPeriod(0).adaptationSets.filter { it.type == C.TRACK_TYPE_VIDEO }
        assertEquals(2, sdrVideoSets.size)
        val allSdrRepIds = sdrVideoSets.flatMap { it.representations }.map { it.format.id }
        assertEquals(listOf("248", "399"), allSdrRepIds)

        val hdrCapableProfile = flagshipProfile.copy(
            hwVp9Profile2 = true,
            hwAv1Main10 = true,
        )
        val hdrDash = builder.build(mixedManifest, profile = hdrCapableProfile)
        assertNotNull(hdrDash)
        val hdrVideoSets = hdrDash!!.getPeriod(0).adaptationSets.filter { it.type == C.TRACK_TYPE_VIDEO }
        assertEquals("Expected 4 separate AdaptationSets (VP9 SDR, AV1 SDR, VP9 HDR, AV1 HDR)", 4, hdrVideoSets.size)

        val firstSetIds = hdrVideoSets[0].representations.map { it.format.id }
        val secondSetIds = hdrVideoSets[1].representations.map { it.format.id }
        val thirdSetIds = hdrVideoSets[2].representations.map { it.format.id }
        val fourthSetIds = hdrVideoSets[3].representations.map { it.format.id }
        assertEquals(listOf("248"), firstSetIds)
        assertEquals(listOf("399"), secondSetIds)
        assertEquals(listOf("337"), thirdSetIds)
        assertEquals(listOf("701"), fourthSetIds)

        for (set in hdrVideoSets) {
            val hdrFlags = set.representations.map { InMemoryDashBuilder.isHdrOrTenBitCodec(it.format.codecs.orEmpty()) }.distinct()
            assertEquals("AdaptationSet must never mix 8-bit SDR and 10-bit HDR", 1, hdrFlags.size)
        }
        assertTrue((hdrVideoSets[0].representations.first().format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0)
        assertEquals(0, hdrVideoSets[2].representations.first().format.selectionFlags and C.SELECTION_FLAG_DEFAULT)

        val hdrOnlyManifest = baseManifest(
            videos = listOf(vp9Hdr2160),
            audios = listOf(audioFormat(140, "en.4", "en", "English", isDefault = true)),
        )
        val hdrOnlyDash = builder.build(hdrOnlyManifest, profile = flagshipProfile)
        assertNotNull(hdrOnlyDash)
        val fallbackIds = hdrOnlyDash!!.getPeriod(0).adaptationSets
            .filter { it.type == C.TRACK_TYPE_VIDEO }
            .flatMap { it.representations }
            .map { it.format.id }
        assertEquals(listOf("337"), fallbackIds)
    }

    @Test
    fun `filters HDR on SDR-only displays, preserves SDR AVC tiers independently of HDR, and keeps HW HEVC Main10 HDR`() {
        val vp9Sdr720 = videoFormat(247, 720, "video/webm", "vp9")
        val avcSdr1080 = videoFormat(137, 1080, "video/mp4", "avc1.640028")
        val vp9Hdr1080 = videoFormat(335, 1080, "video/webm", "vp09.02.51.10")
            .copy(qualityLabel = "1080p60 HDR")
        val hevcHdr2160 = videoFormat(777, 2160, "video/mp4", "hvc1.2.4.L150.B0")
            .copy(qualityLabel = "2160p60 HDR")

        val manifest = baseManifest(
            videos = listOf(vp9Sdr720, avcSdr1080, vp9Hdr1080, hevcHdr2160),
            audios = listOf(audioFormat(140, "en.4", "en", "English", isDefault = true)),
        )

        val sdrDisplayProfile = flagshipProfile.copy(
            hwVp9Profile2 = true,
            hwAv1Main10 = true,
            hwHevcMain10 = true,
            displaySupportsHdr = false,
        )
        val sdrDisplayDash = builder.build(manifest, profile = sdrDisplayProfile)!!
        val sdrDisplayRepIds = sdrDisplayDash.getPeriod(0).adaptationSets
            .filter { it.type == C.TRACK_TYPE_VIDEO }
            .flatMap { it.representations }
            .map { it.format.id }
        assertEquals(
            "SDR-only display must filter out all 10-bit HDR streams and preserve 1080p SDR AVC",
            listOf("247", "137"),
            sdrDisplayRepIds,
        )

        val hdrDisplayProfile = sdrDisplayProfile.copy(displaySupportsHdr = true)
        val hdrDisplayDash = builder.build(manifest, profile = hdrDisplayProfile)!!
        val videoSets = hdrDisplayDash.getPeriod(0).adaptationSets.filter { it.type == C.TRACK_TYPE_VIDEO }
        val repIdsPerSet = videoSets.map { set -> set.representations.map { it.format.id } }
        assertTrue("1080p SDR AVC must be kept in its own SDR AdaptationSet, saw=$repIdsPerSet", listOf("137") in repIdsPerSet)
        assertTrue("720p SDR VP9 must be kept in its own SDR AdaptationSet, saw=$repIdsPerSet", listOf("247") in repIdsPerSet)
        assertTrue("1080p HDR VP9 must be in its own HDR AdaptationSet, saw=$repIdsPerSet", listOf("335") in repIdsPerSet)
        assertTrue("2160p HDR HEVC Main10 must be preserved in its own HDR AdaptationSet, saw=$repIdsPerSet", listOf("777") in repIdsPerSet)

        val firstHdrIdx = videoSets.indexOfFirst { set ->
            InMemoryDashBuilder.isHdrOrTenBitCodec(set.representations.first().format.codecs.orEmpty())
        }
        val lastSdrIdx = videoSets.indexOfLast { set ->
            !InMemoryDashBuilder.isHdrOrTenBitCodec(set.representations.first().format.codecs.orEmpty())
        }
        assertTrue("All SDR AdaptationSets must appear before HDR sets", lastSdrIdx < firstHdrIdx)
    }

    @Test
    fun `prefers non-DRC audio over higher-bitrate DRC duplicate and isolates DRC cache keys`() {
        val normalOpus = audioFormat(251, "vi.4", "vi", "Vietnamese", isDefault = true, mimeType = "audio/webm", codecs = "opus")
            .copy(bitrate = 122_729, averageBitrate = 122_729, isDrc = false)
        val drcOpus = audioFormat(251, "vi.4", "vi", "Vietnamese", isDefault = true, mimeType = "audio/webm", codecs = "opus")
            .copy(
                url = "https://rr2---sn.googlevideo.com/videoplayback?itag=251&drc=1",
                bitrate = 123_823,
                averageBitrate = 123_823,
                isDrc = true,
            )
        val manifest = baseManifest(
            videos = listOf(videoFormat(248, 1080, "video/webm", "vp9")),
            audios = listOf(drcOpus, normalOpus),
        )
        val picked = InMemoryDashBuilder.selectPreferredAudio(manifest, preferVietnameseAudio = true)
        assertNotNull(picked)
        assertFalse("Normal audio must be chosen over higher-bitrate DRC duplicate", picked!!.isDrc)
        assertNotEquals(
            InMemoryDashBuilder.buildCacheKey(manifest.videoId, normalOpus),
            InMemoryDashBuilder.buildCacheKey(manifest.videoId, drcOpus),
        )
        val dash = builder.build(manifest, preferVietnameseAudio = true, profile = flagshipProfile)!!
        val audioReps = dash.getPeriod(0).adaptationSets
            .filter { it.type == C.TRACK_TYPE_AUDIO }
            .flatMap { it.representations }
        assertTrue(audioReps.first().baseUrls.first().url == normalOpus.url)
    }
}
