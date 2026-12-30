package com.ktuber.mediaengine.extractor

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class InnerTubeExtractorRoleTest {
    private lateinit var httpEngine: UnifiedHttpEngine
    private lateinit var poTokenProvider: PoTokenProvider
    private lateinit var extractor: InnerTubeExtractor

    @Before
    fun setUp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        httpEngine = UnifiedHttpEngine(context)
        poTokenProvider = PoTokenProvider(context, httpEngine)
        extractor = InnerTubeExtractor(context, httpEngine, poTokenProvider)
    }

    @After
    fun tearDown() {
        extractor.release()
        poTokenProvider.release()
        httpEngine.close()
    }

    private fun format(isVideo: Boolean, isAudio: Boolean, isProgressive: Boolean = false) = EngineStreamFormat(
        itag = if (isVideo) 248 else 251,
        url = "https://rr1---sn-42u-nbos.googlevideo.com/videoplayback?expire=1800000000",
        mimeType = if (isVideo) "video/webm" else "audio/webm",
        codecs = if (isVideo) "vp9" else "opus",
        width = if (isVideo) 1920 else null,
        height = if (isVideo) 1080 else null,
        fps = if (isVideo) 30 else null,
        qualityLabel = if (isVideo) "1080p" else null,
        bitrate = 1_000_000,
        averageBitrate = 900_000,
        contentLength = 10_000_000L,
        approxDurationMs = 120_000L,
        initRange = ByteRange(0L, 200L),
        indexRange = ByteRange(201L, 1200L),
        audioTrack = null,
        isVideo = isVideo,
        isAudio = isAudio,
        isProgressive = isProgressive,
    )

    private fun manifest(
        isLive: Boolean = false,
        hls: String? = null,
        dash: String? = null,
        videos: List<EngineStreamFormat> = emptyList(),
        audios: List<EngineStreamFormat> = emptyList(),
        progressive: List<EngineStreamFormat> = emptyList(),
    ) = EngineStreamManifest(
        videoId = "testVid1234",
        title = "Test",
        durationMs = if (isLive) 0L else 120_000L,
        isLive = isLive,
        clientUsed = "ANDROID_20_10_38",
        userAgent = "ua",
        hlsManifestUrl = hls,
        dashManifestUrl = dash,
        serverAbrStreamingUrl = null,
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = progressive,
        captionTracks = emptyList(),
        fetchedAtMs = 1_000L,
        expiresAtMs = 100_000L,
        extractLatencyMs = 50L,
        protocol = "h3",
    )

    @Test
    fun liveRoleRequiresHlsOrDashManifestAndRejectsIncompleteLivePayloads() {
        val iosBrokenLive = manifest(
            isLive = true,
            hls = null,
            dash = null,
            videos = listOf(format(isVideo = true, isAudio = false)),
            audios = listOf(format(isVideo = false, isAudio = true)),
        )
        assertFalse(extractor.isPreferredPlayableManifest(iosBrokenLive, PlaybackRole.LIVE))
        assertFalse(extractor.isPreferredPlayableManifest(iosBrokenLive, PlaybackRole.WATCH))

        val validLive = iosBrokenLive.copy(hlsManifestUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/index.m3u8")
        assertTrue(extractor.isPreferredPlayableManifest(validLive, PlaybackRole.LIVE))
    }

    @Test
    fun onlyActiveOrAmbiguousBroadcastsAcceptRemoteDash() {
        val dash = manifest(dash = "https://example.com/index.mpd")
        val ambiguous = dash.copy(broadcastLifecycle = BroadcastLifecycle.UNKNOWN)
        val live = dash.copy(broadcastLifecycle = BroadcastLifecycle.LIVE_ACTIVE)
        for (role in PlaybackRole.entries) {
            assertFalse(extractor.isPreferredPlayableManifest(dash, role))
            assertTrue(extractor.isPreferredPlayableManifest(ambiguous, role))
            assertTrue(extractor.isPreferredPlayableManifest(live, role))
            assertFalse(extractor.isPreferredPlayableManifest(manifest().copy(serverAbrStreamingUrl = "sabr"), role))
        }
    }

    @Test
    fun staleLiveRoleAcceptsArchivedVodAndNeverRevivesOfflineBroadcast() {
        val vod = manifest(videos = listOf(format(true, false)), audios = listOf(format(false, true)))
        val archived = vod.copy(broadcastLifecycle = BroadcastLifecycle.LIVE_ARCHIVED)
        assertTrue(extractor.isPreferredPlayableManifest(archived, PlaybackRole.LIVE))
        assertFalse(extractor.isPreferredPlayableManifest(archived.copy(audioStreams = emptyList()), PlaybackRole.LIVE))
        val hls = manifest(hls = "https://example.com/master.m3u8")
        assertTrue(extractor.isPreferredPlayableManifest(hls, PlaybackRole.WATCH))
        assertTrue(extractor.isPreferredPlayableManifest(hls.copy(isLive = true), PlaybackRole.LIVE))
        for (state in listOf(BroadcastLifecycle.LIVE_UPCOMING, BroadcastLifecycle.LIVE_OFFLINE)) {
            assertFalse(extractor.isPreferredPlayableManifest(hls.copy(broadcastLifecycle = state), PlaybackRole.LIVE))
        }
    }

    @Test
    fun watchRoleRequiresCompleteAdaptiveOrProgressiveStreams() {
        val videoOnly = manifest(videos = listOf(format(isVideo = true, isAudio = false)))
        val audioOnly = manifest(audios = listOf(format(isVideo = false, isAudio = true)))
        val completeAdaptive = manifest(
            videos = listOf(format(isVideo = true, isAudio = false)),
            audios = listOf(format(isVideo = false, isAudio = true)),
        )
        val progressiveOnly = manifest(
            progressive = listOf(format(isVideo = true, isAudio = true, isProgressive = true)),
        )

        assertFalse(extractor.isPreferredPlayableManifest(videoOnly, PlaybackRole.WATCH))
        assertFalse(extractor.isPreferredPlayableManifest(audioOnly, PlaybackRole.WATCH))
        assertTrue(extractor.isPreferredPlayableManifest(completeAdaptive, PlaybackRole.WATCH))
        assertTrue(extractor.isPreferredPlayableManifest(progressiveOnly, PlaybackRole.WATCH))
    }
}
