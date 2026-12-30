package com.ktuber.mediaengine.sabr

import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class StreamSourceWaterfallTest {

    private val dataSourceFactory: DataSource.Factory = DefaultHttpDataSource.Factory()
    private val codecSelector = HardwareCodecSelector(
        probe = { emptyList() },
        warmMedia3Cache = false,
    )
    private val dashBuilder = InMemoryDashBuilder(codecSelector)

    private fun makeVideo(withRanges: Boolean = true) = EngineStreamFormat(
        itag = 248,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=248",
        mimeType = "video/webm",
        codecs = "vp9",
        width = 1920,
        height = 1080,
        fps = 30,
        qualityLabel = "1080p",
        bitrate = 2_400_000,
        averageBitrate = 2_100_000,
        contentLength = 20_000_000L,
        approxDurationMs = 120_000L,
        initRange = if (withRanges) ByteRange(0, 700) else null,
        indexRange = if (withRanges) ByteRange(701, 1400) else null,
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun makeAudio(withRanges: Boolean = true) = EngineStreamFormat(
        itag = 140,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=140",
        mimeType = "audio/mp4",
        codecs = "mp4a.40.2",
        width = null,
        height = null,
        fps = null,
        qualityLabel = null,
        bitrate = 131_000,
        averageBitrate = 128_000,
        contentLength = 2_000_000L,
        approxDurationMs = 120_000L,
        initRange = if (withRanges) ByteRange(0, 600) else null,
        indexRange = if (withRanges) ByteRange(601, 1200) else null,
        audioTrack = EngineAudioTrack("vi.3", "Vietnamese", "vi", isDefault = false, isAutoDubbed = true),
        isVideo = false,
        isAudio = true,
        isProgressive = false,
    )

    private fun makeProgressive() = EngineStreamFormat(
        itag = 18,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=18",
        mimeType = "video/mp4",
        codecs = "avc1.42001E, mp4a.40.2",
        width = 640,
        height = 360,
        fps = 30,
        qualityLabel = "360p",
        bitrate = 500_000,
        averageBitrate = 480_000,
        contentLength = 8_000_000L,
        approxDurationMs = 120_000L,
        initRange = null,
        indexRange = null,
        audioTrack = null,
        isVideo = true,
        isAudio = true,
        isProgressive = true,
    )

    private fun manifest(
        isLive: Boolean = false,
        hlsUrl: String? = null,
        dashUrl: String? = null,
        sabrUrl: String? = "https://rr2---sn.googlevideo.com/videoplayback?sabr=1",
        videos: List<EngineStreamFormat> = emptyList(),
        audios: List<EngineStreamFormat> = emptyList(),
        progressives: List<EngineStreamFormat> = emptyList(),
    ) = EngineStreamManifest(
        videoId = "dQw4w9WgXcQ",
        title = "Waterfall Test",
        durationMs = if (isLive) 0L else 120_000L,
        isLive = isLive,
        clientUsed = "ANDROID_20_10_38",
        userAgent = "com.google.android.youtube/20.10.38",
        hlsManifestUrl = hlsUrl,
        dashManifestUrl = dashUrl,
        serverAbrStreamingUrl = sabrUrl,
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = progressives,
        captionTracks = emptyList(),
        fetchedAtMs = 100L,
        expiresAtMs = 100_000L,
        extractLatencyMs = 80L,
        protocol = "h3",
    )

    @Test
    fun `falls through disabled SABR to Priority 2 InMemoryDash for VOD with ranges`() {
        val sabr = SabrStreamSourceProvider(enabled = false)
        val dash = InMemoryDashStreamSourceProvider(dashBuilder)
        val hlsProg = HlsAndProgressiveStreamSourceProvider(codecSelector)
        val resolver = StreamSourceResolver(listOf(hlsProg, dash, sabr))

        val m = manifest(
            videos = listOf(makeVideo(withRanges = true)),
            audios = listOf(makeAudio(withRanges = true)),
            progressives = listOf(makeProgressive()),
        )

        assertFalse(sabr.supports(m))
        val resolved = resolver.resolve(m, dataSourceFactory)
        assertNotNull(resolved)
        assertEquals("InMemoryDash", resolved!!.providerName)
        assertEquals(2, resolved.priority)
        assertTrue(resolved.mediaSource is DashMediaSource)
    }

    @Test
    fun `falls through enabled SABR stub with null factory to InMemoryDash`() {
        val sabrStub = SabrStreamSourceProvider(enabled = true, sabrMediaSourceFactory = null)
        val dash = InMemoryDashStreamSourceProvider(dashBuilder)
        val resolver = StreamSourceResolver(listOf(sabrStub, dash))

        val m = manifest(
            videos = listOf(makeVideo(withRanges = true)),
            audios = listOf(makeAudio(withRanges = true)),
        )

        assertTrue(sabrStub.supports(m))
        val resolved = resolver.resolve(m, dataSourceFactory)
        assertNotNull(resolved)
        assertEquals("InMemoryDash", resolved!!.providerName)
    }

    @Test
    fun `selects Priority 1 SABR when enabled with Phase-2 UMP factory`() {
        val fakeSabrSource: MediaSource = mock()
        val sabr = SabrStreamSourceProvider(
            enabled = true,
            sabrMediaSourceFactory = { _, _, _ -> fakeSabrSource },
        )
        val dash = InMemoryDashStreamSourceProvider(dashBuilder)
        val resolver = StreamSourceResolver(listOf(dash, sabr))

        val m = manifest(
            videos = listOf(makeVideo(withRanges = true)),
            audios = listOf(makeAudio(withRanges = true)),
        )

        val resolved = resolver.resolve(m, dataSourceFactory)
        assertNotNull(resolved)
        assertEquals("Sabr", resolved!!.providerName)
        assertEquals(1, resolved.priority)
        assertEquals(fakeSabrSource, resolved.mediaSource)
    }

    @Test
    fun `selects Priority 3 HlsMediaSource for live stream`() {
        val resolver = StreamSourceResolver(
            listOf(
                SabrStreamSourceProvider(enabled = false),
                InMemoryDashStreamSourceProvider(dashBuilder),
                HlsAndProgressiveStreamSourceProvider(codecSelector),
            ),
        )
        val live = manifest(
            isLive = true,
            hlsUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/test.m3u8",
        )

        val resolved = resolver.resolve(live, dataSourceFactory)
        assertNotNull(resolved)
        assertEquals("HlsAndProgressive", resolved!!.providerName)
        assertTrue(resolved.mediaSource is HlsMediaSource)
    }

    @Test
    fun `selects Priority 3 MergingMediaSource when adaptive formats lack initRange and indexRange`() {
        val resolver = StreamSourceResolver(
            listOf(
                SabrStreamSourceProvider(enabled = false),
                InMemoryDashStreamSourceProvider(dashBuilder),
                HlsAndProgressiveStreamSourceProvider(codecSelector),
            ),
        )
        val noRanges = manifest(
            videos = listOf(makeVideo(withRanges = false)),
            audios = listOf(makeAudio(withRanges = false)),
        )

        val resolved = resolver.resolve(noRanges, dataSourceFactory)
        assertNotNull(resolved)
        assertEquals("HlsAndProgressive", resolved!!.providerName)
        assertTrue(resolved.mediaSource is MergingMediaSource)
    }

    @Test
    fun `selects Priority 3 ProgressiveMediaSource when only muxed progressive stream exists`() {
        val resolver = StreamSourceResolver(
            listOf(
                InMemoryDashStreamSourceProvider(dashBuilder),
                HlsAndProgressiveStreamSourceProvider(codecSelector),
            ),
        )
        val progOnly = manifest(progressives = listOf(makeProgressive()))

        val resolved = resolver.resolve(progOnly, dataSourceFactory)
        assertNotNull(resolved)
        assertTrue(resolved!!.mediaSource is ProgressiveMediaSource)
    }

    @Test
    fun `catches exception in higher-priority provider and falls back cleanly`() {
        val crashingProvider = object : StreamSourceProvider {
            override val priority: Int = 1
            override val providerName: String = "BrokenProvider"
            override fun supports(manifest: EngineStreamManifest): Boolean = true
            override fun createMediaSource(
                manifest: EngineStreamManifest,
                dataSourceFactory: DataSource.Factory,
            ): MediaSource? {
                throw IllegalStateException("Simulated parser crash")
            }
        }
        val resolver = StreamSourceResolver(
            listOf(
                crashingProvider,
                HlsAndProgressiveStreamSourceProvider(codecSelector),
            ),
        )
        val progOnly = manifest(progressives = listOf(makeProgressive()))

        val resolved = resolver.resolve(progOnly, dataSourceFactory)
        assertNotNull(resolved)
        assertEquals("HlsAndProgressive", resolved!!.providerName)
    }

    @Test
    fun activeAndAmbiguousDashNeverUseSideloadedOrProgressiveSources() {
        val resolver = StreamSourceResolver(listOf(InMemoryDashStreamSourceProvider(dashBuilder),
            HlsAndProgressiveStreamSourceProvider(codecSelector)))
        val mpd = "https://example.com/dynamic.mpd"
        for (lifecycle in listOf(BroadcastLifecycle.LIVE_ACTIVE, BroadcastLifecycle.UNKNOWN)) {
            val dynamic = manifest(dashUrl = mpd, videos = listOf(makeVideo()), audios = listOf(makeAudio()))
                .copy(broadcastLifecycle = lifecycle)
            assertFalse(dashBuilder.canBuild(dynamic))
            val resolved = resolver.resolve(dynamic, dataSourceFactory)!!
            assertTrue(resolved.mediaSource is DashMediaSource)
            assertEquals(mpd, resolved.mediaSource.mediaItem.localConfiguration?.uri.toString())
            assertEquals(PresentationType.LIVE_REMOTE_DASH, resolved.presentationType)
            val dual = dynamic.copy(hlsManifestUrl = "https://example.com/live.m3u8")
            val plan = resolver.resolveCandidates(dual, dataSourceFactory)
            assertEquals(listOf(PresentationType.LIVE_HLS, PresentationType.LIVE_REMOTE_DASH),
                plan.map { it.presentationType })
            assertTrue(resolver.resolve(dual, dataSourceFactory, setOf(plan.first().id))!!.mediaSource is DashMediaSource)
            assertNull(resolver.resolve(dual, dataSourceFactory, plan.map { it.id }.toSet()))
        }
        assertTrue(HlsAndProgressiveStreamSourceProvider.HLS_TIMESTAMP_ADJUSTER_TIMEOUT_MS > 0L)
    }

    @Test
    fun completeHlsOrMuxedBeatsSilentDashAndArchivedDashRemainsStatic() {
        val resolver = StreamSourceResolver(listOf(InMemoryDashStreamSourceProvider(dashBuilder),
            HlsAndProgressiveStreamSourceProvider(codecSelector)))
        val silent = manifest(videos = listOf(makeVideo()))
        val hls = silent.copy(hlsManifestUrl = "https://example.com/vod.m3u8")
        assertEquals(PresentationType.VOD_HLS, resolver.resolve(hls, dataSourceFactory)?.presentationType)
        val muxed = silent.copy(progressiveStreams = listOf(makeProgressive()))
        assertEquals(PresentationType.VOD_MUXED_PROGRESSIVE, resolver.resolve(muxed, dataSourceFactory)?.presentationType)
        val archive = muxed.copy(audioStreams = listOf(makeAudio()), broadcastLifecycle = BroadcastLifecycle.LIVE_ARCHIVED)
        assertEquals(PresentationType.VOD_IN_MEMORY_DASH, resolver.resolve(archive, dataSourceFactory)?.presentationType)
        assertNull(resolver.resolve(hls.copy(broadcastLifecycle = BroadcastLifecycle.LIVE_UPCOMING), dataSourceFactory))
    }

    @Test
    fun planningIsLazyAndDeduplicatesCandidateIdentities() {
        var builds = 0
        val provider = object : StreamSourceProvider {
            override val priority = 1
            override val providerName = "test"
            override fun supports(manifest: EngineStreamManifest) = true
            override fun createMediaSource(manifest: EngineStreamManifest, dataSourceFactory: DataSource.Factory): MediaSource {
                builds++
                return mock()
            }
        }
        val resolver = StreamSourceResolver(listOf(provider, provider))
        val plan = resolver.resolveCandidates(manifest(), dataSourceFactory)
        assertEquals(1, plan.size)
        assertEquals(0, builds)
        assertNotNull(resolver.materializeCandidate(plan.single(), "id"))
        assertEquals(1, builds)
    }

    @Test
    fun `returns null when manifest has no playable streams`() {
        val resolver = StreamSourceResolver(
            listOf(
                SabrStreamSourceProvider(enabled = false),
                InMemoryDashStreamSourceProvider(dashBuilder),
                HlsAndProgressiveStreamSourceProvider(codecSelector),
            ),
        )
        val empty = manifest(sabrUrl = null)
        assertNull(resolver.resolve(empty, dataSourceFactory))
    }
}
