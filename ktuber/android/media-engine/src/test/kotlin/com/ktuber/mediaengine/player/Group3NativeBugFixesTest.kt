package com.ktuber.mediaengine.player

import android.content.Context
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackGroup
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.dash.CodecCapabilityInfo
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.argumentCaptor
import org.mockito.kotlin.atLeastOnce
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Group3NativeBugFixesTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val flagshipSelector = HardwareCodecSelector(
        probe = {
            listOf(
                CodecCapabilityInfo(MimeTypes.VIDEO_VP9, "c2.qti.vp9.decoder", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_H264, "c2.qti.avc.decoder", false, true, true),
            )
        },
        warmMedia3Cache = false,
    )

    private fun makeManifest(
        videoId: String,
        videos: List<EngineStreamFormat> = listOf(
            EngineStreamFormat(
                247, "https://rr2---sn.googlevideo.com/videoplayback?itag=247", "video/webm", "vp9",
                1280, 720, 30, "720p", 1_200_000, 1_200_000, 4_000_000L, 60_000L,
                ByteRange(0, 739), ByteRange(740, 1499), null, true, false, false,
            ),
        ),
        audios: List<EngineStreamFormat> = listOf(
            EngineStreamFormat(
                140, "https://rr2---sn.googlevideo.com/videoplayback?itag=140&xtags=en.4", "audio/mp4", "mp4a.40.2",
                null, null, null, null, 128_000, 128_000, 1_500_000L, 60_000L,
                ByteRange(0, 631), ByteRange(632, 1199),
                EngineAudioTrack("en.4", "English", "en", isDefault = true), false, true, false,
            ),
            EngineStreamFormat(
                140, "https://rr2---sn.googlevideo.com/videoplayback?itag=140&xtags=vi.3", "audio/mp4", "mp4a.40.2",
                null, null, null, null, 128_000, 128_000, 1_500_000L, 60_000L,
                ByteRange(0, 631), ByteRange(632, 1199),
                EngineAudioTrack("vi.3", "Vietnamese", "vi", isDefault = false), false, true, false,
            ),
        ),
    ) = EngineStreamManifest(
        videoId = videoId,
        title = "Title $videoId",
        durationMs = 60_000L,
        isLive = false,
        clientUsed = "ANDROID_20_10_38",
        userAgent = "UA",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = null,
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = System.currentTimeMillis(),
        expiresAtMs = System.currentTimeMillis() + 21_600_000L,
        extractLatencyMs = 20L,
        protocol = "h3",
    )

    private fun placeholderTimeline(mediaItem: MediaItem): Timeline = object : Timeline() {
        override fun getWindowCount(): Int = 1
        override fun getWindow(windowIndex: Int, window: Window, defaultPositionProjectionUs: Long): Window =
            window.set(
                "placeholder", mediaItem, null, C.TIME_UNSET, C.TIME_UNSET, C.TIME_UNSET,
                false, true, null, 0L, C.TIME_UNSET, 0, 0, 0L,
            ).apply { isPlaceholder = true }
        override fun getPeriodCount(): Int = 1
        override fun getPeriod(periodIndex: Int, period: Period, setIds: Boolean): Period =
            period.set("p", "p", 0, C.TIME_UNSET, 0L)
        override fun getIndexOfPeriod(uid: Any): Int = 0
        override fun getUidOfPeriod(periodIndex: Int): Any = "p"
    }

    private fun seekableVodTimeline(mediaItem: MediaItem, durationMs: Long = 60_000L): Timeline = object : Timeline() {
        override fun getWindowCount(): Int = 1
        override fun getWindow(windowIndex: Int, window: Window, defaultPositionProjectionUs: Long): Window =
            window.set(
                "vod", mediaItem, null, C.TIME_UNSET, C.TIME_UNSET, C.TIME_UNSET,
                true, false, null, 0L, durationMs * 1_000L, 0, 0, 0L,
            )
        override fun getPeriodCount(): Int = 1
        override fun getPeriod(periodIndex: Int, period: Period, setIds: Boolean): Period =
            period.set("p", "p", 0, durationMs * 1_000L, 0L)
        override fun getIndexOfPeriod(uid: Any): Int = 0
        override fun getUidOfPeriod(periodIndex: Int): Any = "p"
    }

    @Test
    fun `NAT-B3 setAudioTrack validates against manifest before onTracksChanged and rejects unknown trackId`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b3_audio")
        val item = MediaItem.Builder().setMediaId("audPre01").build()
        var currentParams = TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doAnswer { item }
            on { currentTimeline } doAnswer { seekableVodTimeline(item) }
            on { currentTracks } doAnswer { Tracks.EMPTY }
            on { trackSelectionParameters } doAnswer { currentParams }
            on { videoSize } doAnswer { VideoSize.UNKNOWN }
            on { playbackState } doAnswer { Player.STATE_BUFFERING }
            on { playWhenReady } doAnswer { true }
        }
        doAnswer {
            currentParams = it.getArgument(0)
            Unit
        }.whenever(player).trackSelectionParameters = any()
        val manifest = makeManifest("audPre01")
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("audPre01", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val engine = KtuberMedia3Engine(
            context, cacheDir, http, mock(), extractor, flagshipSelector,
            playerFactoryOverride = { player },
        )
        try {
            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "audPre01"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertFalse("Unknown trackId must still be rejected", engine.setAudioTrack(KtuberMedia3Engine.SLOT_MAIN, "zz", "zz.9"))
            assertTrue("Known manifest trackId must be accepted pre-onTracksChanged", engine.setAudioTrack(KtuberMedia3Engine.SLOT_MAIN, "vi", "vi.3"))
            assertEquals("vi.3", engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_MAIN)?.get("selectedAudioTrackId"))
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B4 buildVideoParametersBuilder detects portrait orientation from currentTracks when manifest videoStreams is empty`() {
        val portraitFormat = Format.Builder()
            .setId("v720")
            .setSampleMimeType(MimeTypes.VIDEO_H264)
            .setWidth(720)
            .setHeight(1280)
            .build()
        val group = TrackGroup("live-v", portraitFormat)
        val tracks = Tracks(
            listOf(
                Tracks.Group(
                    group,
 false,
                    intArrayOf(C.FORMAT_HANDLED),
                    booleanArrayOf(true),
                ),
            ),
        )
        val liveManifest = makeManifest("livePort01", videos = emptyList(), audios = emptyList()).copy(isLive = true)
        val params = KtuberMedia3Engine.buildVideoParametersBuilder(
            currentParams = TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT,
            manifest = liveManifest,
            maxHeight = 720,
            codecSelector = flagshipSelector,
            fixedMode = true,
            currentTracks = tracks,
        ).build()

        assertEquals("Portrait Live 720p must constrain maxWidth=720", 720, params.maxVideoWidth)
        assertEquals("Portrait Live 720p must keep maxHeight=MAX_VALUE", Int.MAX_VALUE, params.maxVideoHeight)
        assertEquals("Fixed portrait Live 720p must lock minWidth=720", 720, params.minVideoWidth)
        assertEquals(0, params.minVideoHeight)
    }

    @Test
    fun `NAT-B11 seekTo during PlaceholderTimeline queues seek and drains on real timeline`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b11_placeholder")
        val item = MediaItem.Builder().setMediaId("seekPh01").build()
        var activeTimeline: Timeline = placeholderTimeline(item)
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doAnswer { item }
            on { currentMediaItemIndex } doAnswer { 0 }
            on { currentTimeline } doAnswer { activeTimeline }
            on { currentTracks } doAnswer { Tracks.EMPTY }
            on { trackSelectionParameters } doAnswer { TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT }
            on { videoSize } doAnswer { VideoSize.UNKNOWN }
            on { playbackState } doAnswer { Player.STATE_BUFFERING }
            on { playWhenReady } doAnswer { true }
        }
        val manifest = makeManifest("seekPh01")
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("seekPh01", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val engine = KtuberMedia3Engine(
            context, cacheDir, http, mock(), extractor, flagshipSelector,
            playerFactoryOverride = { player },
        )
        try {
            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "seekPh01"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertTrue("seekTo during PlaceholderTimeline must queue and return true", engine.seekTo(KtuberMedia3Engine.SLOT_MAIN, 22_000L))
            verify(player, never()).seekTo(22_000L)

            val listeners = argumentCaptor<Player.Listener>()
            verify(player, atLeastOnce()).addListener(listeners.capture())
            activeTimeline = seekableVodTimeline(item, durationMs = 60_000L)
            listeners.lastValue.onTimelineChanged(activeTimeline, Player.TIMELINE_CHANGE_REASON_SOURCE_UPDATE)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            verify(player).seekTo(22_000L)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B10 isBackgroundPlaybackEnabled tracks toggle and stop resets playback speed to 1x`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b10_speed")
        val item = MediaItem.Builder().setMediaId("bgSpeed01").build()
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doAnswer { item }
            on { currentMediaItemIndex } doAnswer { 0 }
            on { currentTimeline } doAnswer { seekableVodTimeline(item) }
            on { currentTracks } doAnswer { Tracks.EMPTY }
            on { trackSelectionParameters } doAnswer { TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT }
            on { playbackParameters } doAnswer { PlaybackParameters(2.0f) }
            on { videoSize } doAnswer { VideoSize.UNKNOWN }
            on { playbackState } doAnswer { Player.STATE_READY }
            on { playWhenReady } doAnswer { true }
            on { isPlaying } doAnswer { true }
        }
        val manifest = makeManifest("bgSpeed01")
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("bgSpeed01", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val engine = KtuberMedia3Engine(
            context, cacheDir, http, mock(), extractor, flagshipSelector,
            playerFactoryOverride = { player },
        )
        try {
            assertTrue(engine.isBackgroundPlaybackEnabled())
            engine.setBackgroundPlaybackEnabled(false)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse(engine.isBackgroundPlaybackEnabled())

            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "bgSpeed01"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            engine.stop(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            verify(player).setPlaybackSpeed(1.0f)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B9 confirmRecoveryIfPlaying confirms background playback without Surface when READY and playing`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b9_bg_nosurface")
        val item = MediaItem.Builder().setMediaId("bgNoSurf01").build()
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doAnswer { item }
            on { currentMediaItemIndex } doAnswer { 0 }
            on { currentTimeline } doAnswer { seekableVodTimeline(item) }
            on { currentTracks } doAnswer { Tracks.EMPTY }
            on { trackSelectionParameters } doAnswer { TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT }
            on { videoSize } doAnswer { VideoSize.UNKNOWN }
            on { playbackState } doAnswer { Player.STATE_READY }
            on { playWhenReady } doAnswer { true }
            on { isPlaying } doAnswer { true }
        }
        val manifest = makeManifest("bgNoSurf01")
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("bgNoSurf01", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val poToken = mock<PoTokenProvider>()
        val engine = KtuberMedia3Engine(
            context, cacheDir, http, poToken, extractor, flagshipSelector,
            playerFactoryOverride = { player },
        )
        try {
            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "bgNoSurf01", autoPlay = true))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val listeners = argumentCaptor<Player.Listener>()
            verify(player, atLeastOnce()).addListener(listeners.capture())
            listeners.lastValue.onIsPlayingChanged(true)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val field = KtuberMedia3Engine::class.java.getDeclaredMethod("isPlaybackStarting")
            field.isAccessible = true
            assertFalse("Background playback without Surface must confirm startup and unblock PoToken", field.invoke(engine) as Boolean)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B5 setAudioOnlyMode clears stale startup hint before updating track parameters`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b5_audio_only_hint")
        val item = MediaItem.Builder().setMediaId("hintClear01").build()
        var currentParams = TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doAnswer { item }
            on { currentMediaItemIndex } doAnswer { 0 }
            on { currentTimeline } doAnswer { seekableVodTimeline(item) }
            on { currentTracks } doAnswer { Tracks.EMPTY }
            on { trackSelectionParameters } doAnswer { currentParams }
            on { videoSize } doAnswer { VideoSize.UNKNOWN }
            on { playbackState } doAnswer { Player.STATE_READY }
            on { playWhenReady } doAnswer { true }
            on { isPlaying } doAnswer { true }
        }
        doAnswer {
            currentParams = it.getArgument(0)
            Unit
        }.whenever(player).trackSelectionParameters = any()
        val manifest = makeManifest("hintClear01")
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("hintClear01", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val engine = KtuberMedia3Engine(
            context, cacheDir, http, mock(), extractor, flagshipSelector,
            playerFactoryOverride = { player },
        )
        try {
            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "hintClear01", autoPlay = true))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val slotsField = KtuberMedia3Engine::class.java.getDeclaredField("slots")
            slotsField.isAccessible = true
            @Suppress("UNCHECKED_CAST")
            val holder = (slotsField.get(engine) as Map<String, Any>).getValue(KtuberMedia3Engine.SLOT_MAIN)
            val factoryField = holder.javaClass.getDeclaredField("startupTrackSelectionFactory")
            factoryField.isAccessible = true
            val factory = factoryField.get(holder) as StartupAdaptiveTrackSelection.Factory
            assertTrue(factory.hint.enabled)

            assertTrue(engine.setAudioOnlyMode(KtuberMedia3Engine.SLOT_MAIN, true))
            assertFalse("setAudioOnlyMode must clear startup hint", factory.hint.enabled)
            assertTrue(engine.setAudioOnlyMode(KtuberMedia3Engine.SLOT_MAIN, false))
            assertFalse(factory.hint.enabled)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }
}
