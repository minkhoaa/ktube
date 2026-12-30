package com.ktuber.mediaengine.player

import android.content.Context
import android.graphics.SurfaceTexture
import android.os.Looper
import android.view.Surface
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadingInfo
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.SampleStream
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineCaptionTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.transport.HttpResult
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.argumentCaptor
import org.mockito.kotlin.atLeastOnce
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.IOException
import java.util.concurrent.TimeUnit

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Wave3NativeContractsTest {
    @get:Rule val temp = TemporaryFolder()

    @Test
    fun `EngineSessionPlayer omits Next and Previous commands when Flutter queue owner is detached`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doAnswer { "h2" }
            on { getMedia3DataSourceFactory(any()) } doAnswer { DefaultHttpDataSource.Factory() }
        }
        val baseCommands = Player.Commands.Builder()
            .add(Player.COMMAND_PLAY_PAUSE)
            .add(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
            .add(Player.COMMAND_STOP)
            .add(Player.COMMAND_SEEK_TO_NEXT)
            .add(Player.COMMAND_SEEK_TO_PREVIOUS)
            .build()
        val player = mock<ExoPlayer> {
            on { availableCommands } doAnswer { baseCommands }
        }
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = temp.newFolder("session_cmds"),
            httpEngineOverride = http,
            poTokenProviderOverride = mock(),
            extractorOverride = mock(),
            playerFactoryOverride = { player },
        )
        val events = mutableListOf<Map<String, Any?>>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) { events += event }
        })
        try {
            val activePlayer = engine.getOrCreatePlayer(KtuberMedia3Engine.SLOT_MAIN)
            val sessionPlayer = EngineSessionPlayer(engine, activePlayer)
            val notified = mutableListOf<Player.Commands>()
            sessionPlayer.addListener(object : Player.Listener {
                override fun onAvailableCommandsChanged(availableCommands: Player.Commands) {
                    notified += availableCommands
                }
            })

            assertFalse(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT))
            assertFalse(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM))
            assertFalse(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_PREVIOUS))
            assertFalse(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM))
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_PLAY_PAUSE))
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM))
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_STOP))

            sessionPlayer.seekToNext()
            sessionPlayer.seekToPrevious()
            assertTrue("Detached queue commands must not emit mediaAction", events.isEmpty())

            engine.setQueueCommandsEnabled(true)
            sessionPlayer.notifyAvailableCommandsChanged()
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT))
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM))
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_PREVIOUS))
            assertTrue(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM))
            assertTrue(notified.last().contains(Player.COMMAND_SEEK_TO_NEXT))

            engine.setQueueCommandsEnabled(false)
            sessionPlayer.notifyAvailableCommandsChanged()
            assertFalse(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT))
            assertFalse(sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_PREVIOUS))
            assertFalse(notified.last().contains(Player.COMMAND_SEEK_TO_NEXT))
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `SyncResumeMediaPeriod records rewind distance within 2000ms cap and cancels pending correction on user seek`() {
        val corrections = mutableListOf<Triple<Long, Long, Long>>()
        var adjustedSyncUs = 9_200_000L
        var bufferedUs = 0L
        val child = mock<MediaPeriod> {
            on { getAdjustedSeekPositionUs(any(), any()) } doAnswer { adjustedSyncUs }
            on { bufferedPositionUs } doAnswer { bufferedUs }
            on { selectTracks(any(), any(), any(), any(), any()) } doAnswer { it.getArgument<Long>(4) }
            on { seekToUs(any()) } doAnswer { it.getArgument<Long>(0) }
            on { readDiscontinuity() } doAnswer { C.TIME_UNSET }
        }

        val period = SyncResumeMediaPeriod(child) { req, corr, dist ->
            corrections += Triple(req, corr, dist)
        }
        val selected = period.selectTracks(
            emptyArray<ExoTrackSelection?>(), BooleanArray(0), emptyArray<SampleStream?>(), BooleanArray(0), 10_000_000L,
        )
        assertEquals(9_200_000L, selected)
        assertEquals(1, period.correctionCount)
        assertEquals(800_000L, period.lastRewindDistanceUs)
        assertEquals(800L, period.lastRewindDistanceMs)
        assertEquals(Triple(10_000_000L, 9_200_000L, 800_000L), corrections.single())

        val farChild = mock<MediaPeriod> {
            on { getAdjustedSeekPositionUs(any(), any()) } doAnswer { 5_000_000L }
            on { bufferedPositionUs } doAnswer { 0L }
            on { selectTracks(any(), any(), any(), any(), any()) } doAnswer { it.getArgument<Long>(4) }
            on { seekToUs(any()) } doAnswer { it.getArgument<Long>(0) }
            on { readDiscontinuity() } doAnswer { C.TIME_UNSET }
        }
        val farPeriod = SyncResumeMediaPeriod(farChild)
        val farSelected = farPeriod.selectTracks(
            emptyArray<ExoTrackSelection?>(), BooleanArray(0), emptyArray<SampleStream?>(), BooleanArray(0), 10_000_000L,
        )
        assertEquals(10_000_000L, farSelected)
        assertEquals(0, farPeriod.correctionCount)
        assertEquals(0L, farPeriod.lastRewindDistanceMs)

        var lateSyncUs = 10_000_000L
        val delayedChild = mock<MediaPeriod> {
            on { getAdjustedSeekPositionUs(any(), any()) } doAnswer { lateSyncUs }
            on { bufferedPositionUs } doAnswer { 0L }
            on { selectTracks(any(), any(), any(), any(), any()) } doAnswer { it.getArgument<Long>(4) }
            on { seekToUs(any()) } doAnswer { it.getArgument<Long>(0) }
            on { readDiscontinuity() } doAnswer { C.TIME_UNSET }
            on { continueLoading(any()) } doAnswer { false }
        }
        val delayedPeriod = SyncResumeMediaPeriod(delayedChild)
        delayedPeriod.selectTracks(
            emptyArray<ExoTrackSelection?>(), BooleanArray(0), emptyArray<SampleStream?>(), BooleanArray(0), 10_000_000L,
        )
        lateSyncUs = 8_500_000L
        assertEquals(25_000_000L, delayedPeriod.seekToUs(25_000_000L))
        assertTrue(delayedPeriod.pendingCorrectionCancelledBySeek)
        delayedPeriod.continueLoading(LoadingInfo.Builder().setPlaybackPositionUs(25_000_000L).build())
        assertEquals(C.TIME_UNSET, delayedPeriod.readDiscontinuity())
        assertEquals(0, delayedPeriod.correctionCount)
        verify(delayedChild, never()).seekToUs(8_500_000L)
    }

    @Test
    fun `HardwareCodecSelector preserves portrait short-side bounds for ceiling and fixed quality modes`() {
        val portrait = EngineStreamFormat(
            itag = 247, url = "https://example.com/v", mimeType = "video/webm", codecs = "vp9",
            width = 720, height = 1280, fps = 30, qualityLabel = "720p", bitrate = 1_200_000,
            averageBitrate = 1_000_000, contentLength = 10_000_000L, approxDurationMs = 60_000L,
            initRange = ByteRange(0, 100), indexRange = ByteRange(101, 200),
            audioTrack = null, isVideo = true, isAudio = false, isProgressive = false,
        )
        val ceiling = HardwareCodecSelector.videoSizeConstraintsForQuality(listOf(portrait), 720, fixedMode = false)
        assertEquals(0, ceiling.minWidth)
        assertEquals(0, ceiling.minHeight)
        assertEquals(720, ceiling.maxWidth)
        assertEquals(Int.MAX_VALUE, ceiling.maxHeight)

        val fixed = HardwareCodecSelector.videoSizeConstraintsForQuality(listOf(portrait), 720, fixedMode = true)
        assertEquals(720, fixed.minWidth)
        assertEquals(0, fixed.minHeight)
        assertEquals(720, fixed.maxWidth)
        assertEquals(Int.MAX_VALUE, fixed.maxHeight)
    }

    @Test
    fun `ClientConfigStore profileRevision increments monotonically and invalidates InnerTubeExtractor cache`() = runBlocking {
        var changedCalls = 0
        val store = ClientConfigStore { changedCalls++ }
        assertEquals(0L, store.profileRevision)
        assertEquals(0L, store.getProfileRevision(ClientConfigStore.CLIENT_ANDROID))

        store.overrideClientVersion(ClientConfigStore.CLIENT_ANDROID, "20.11.39")
        assertEquals(1L, store.profileRevision)
        assertEquals(1L, store.configRevision)
        assertEquals(1L, store.getProfileRevision(ClientConfigStore.CLIENT_ANDROID))
        assertEquals(1, changedCalls)

        store.overrideClientVersion(ClientConfigStore.CLIENT_ANDROID, "20.11.39")
        assertEquals(1L, store.profileRevision)
        assertEquals(1, changedCalls)

        val context = ApplicationProvider.getApplicationContext<Context>()
        val playerJson = """{
            "playabilityStatus":{"status":"OK"},
            "videoDetails":{"videoId":"revTest0001","title":"Rev","lengthSeconds":"60","isLive":false},
            "streamingData":{
                "adaptiveFormats":[
                    {"itag":247,"mimeType":"video/webm; codecs=\"vp9\"","url":"https://example.com/v","width":1280,"height":720,"bitrate":1000000,"initRange":{"start":"0","end":"100"},"indexRange":{"start":"101","end":"200"}},
                    {"itag":140,"mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","url":"https://example.com/a","bitrate":128000,"initRange":{"start":"0","end":"100"},"indexRange":{"start":"101","end":"200"}}
                ]
            }
        }""".toByteArray()
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doAnswer { "h2" }
        }
        whenever(http.postJson(any(), any(), any(), any())).thenReturn(
            HttpResult(statusCode = 200, bodyBytes = playerJson, protocol = "h2", elapsedMs = 10L),
        )
        val extractor = InnerTubeExtractor(context, http, mock())
        try {
            val first = extractor.getManifest("revTest0001", PlaybackRole.WATCH)
            assertNotNull(extractor.getCachedManifest("revTest0001", PlaybackRole.WATCH))
            val revBefore = extractor.currentProfileRevision()

            extractor.overrideClientVersion(ClientConfigStore.CLIENT_ANDROID, "20.12.01")
            assertEquals(revBefore + 1L, extractor.currentProfileRevision())
            assertNull(
                "Profile revision bump must invalidate cached manifests",
                extractor.getCachedManifest("revTest0001", PlaybackRole.WATCH),
            )
            assertFalse("Prior manifest must no longer be current after profile revision change", first.contextRevision == extractor.currentContextRevision())
        } finally {
            extractor.release()
        }
    }

    @Test
    fun `manifest replacement on recovery emits captionsChanged with refreshed URLs and updated sourceAttemptId`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val item = MediaItem.Builder().setMediaId("capVid00001").build()
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doAnswer { item }
            on { currentTimeline } doAnswer { sourceTimeline(item) }
            on { currentTracks } doAnswer { Tracks.EMPTY }
            on { trackSelectionParameters } doAnswer { TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT }
            on { videoSize } doAnswer { VideoSize.UNKNOWN }
            on { currentPosition } doAnswer { 4_000L }
            on { playbackState } doAnswer { Player.STATE_BUFFERING }
            on { playWhenReady } doAnswer { true }
        }
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doAnswer { "h2" }
            on { getMedia3DataSourceFactory(any()) } doAnswer { DefaultHttpDataSource.Factory() }
        }
        val videoStream = EngineStreamFormat(
            itag = 247, url = "https://example.com/v1", mimeType = "video/webm", codecs = "vp9",
            width = 1280, height = 720, fps = 30, qualityLabel = "720p", bitrate = 1_200_000,
            averageBitrate = 1_000_000, contentLength = 10_000_000L, approxDurationMs = 60_000L,
            initRange = ByteRange(0, 100), indexRange = ByteRange(101, 200),
            audioTrack = null, isVideo = true, isAudio = false, isProgressive = false,
        )
        val audioStream = EngineStreamFormat(
            itag = 140, url = "https://example.com/a1", mimeType = "audio/mp4", codecs = "mp4a.40.2",
            width = null, height = null, fps = null, qualityLabel = null, bitrate = 128_000,
            averageBitrate = 128_000, contentLength = 2_000_000L, approxDurationMs = 60_000L,
            initRange = ByteRange(0, 100), indexRange = ByteRange(101, 200),
            audioTrack = EngineAudioTrack("vi.3", "Vietnamese", "vi", isDefault = true),
            isVideo = false, isAudio = true, isProgressive = false,
        )
        val initialManifest = EngineStreamManifest(
            videoId = "capVid00001", title = "Cap", durationMs = 60_000L, isLive = false,
            clientUsed = "ANDROID_20_10_38", userAgent = "ua", hlsManifestUrl = null, dashManifestUrl = null,
            serverAbrStreamingUrl = null, videoStreams = listOf(videoStream), audioStreams = listOf(audioStream),
            progressiveStreams = emptyList(),
            captionTracks = listOf(EngineCaptionTrack("https://example.com/cap-old", "vi", "Vietnamese")),
            fetchedAtMs = System.currentTimeMillis(), expiresAtMs = System.currentTimeMillis() + 3_600_000L,
            extractLatencyMs = 10L, protocol = "h2",
        )
        val refreshedManifest = initialManifest.copy(
            clientUsed = "IOS_20_10_4",
            videoStreams = listOf(videoStream.copy(url = "https://example.com/v2")),
            audioStreams = listOf(audioStream.copy(url = "https://example.com/a2")),
            captionTracks = listOf(EngineCaptionTrack("https://example.com/cap-new", "vi", "Vietnamese")),
            fetchedAtMs = initialManifest.fetchedAtMs + 1_000L,
        )
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("capVid00001", PlaybackRole.WATCH, false)).thenReturn(initialManifest)
        whenever(extractor.getManifestPreferringAlternateClients("capVid00001", PlaybackRole.WATCH, true, setOf("ANDROID_20_10_38"), com.ktuber.mediaengine.extractor.PlaybackIntent.VIDEO_AUDIO))
            .thenReturn(refreshedManifest)

        val engine = KtuberMedia3Engine(
            context = context, cacheDir = temp.newFolder("captions_recovery"),
            httpEngineOverride = http, poTokenProviderOverride = mock(), extractorOverride = extractor,
            playerFactoryOverride = { player },
        )
        val events = mutableListOf<Map<String, Any?>>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) { events += event }
        })
        val surface = Surface(SurfaceTexture(0))
        try {
            engine.setVideoSurface("main", surface)
            val initial = engine.playVideo(PlayVideoRequest("main", "capVid00001"))
            val snapshot = engine.getSlotSnapshot("main")
            assertNotNull(snapshot)
            assertEquals(initial["captionTracks"], snapshot!!["captionTracks"])

            val listeners = argumentCaptor<Player.Listener>()
            verify(player, atLeastOnce()).addListener(listeners.capture())
            val http403 = PlaybackException(
                "403",
                androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException(
                    403, "Forbidden", IOException("403"), emptyMap(),
                    androidx.media3.datasource.DataSpec.Builder().setUri("https://example.com/v1").build(),
                    ByteArray(0),
                ),
                PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
            )
            listeners.lastValue.onPlayerError(http403)

            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
            while (System.nanoTime() < deadline && events.none { it["type"] == "captionsChanged" }) {
                Shadows.shadowOf(Looper.getMainLooper()).idle()
                Thread.sleep(5)
            }
            val captionEvent = events.firstOrNull { it["type"] == "captionsChanged" }
            assertNotNull("Expected captionsChanged event on manifest replacement", captionEvent)
            assertEquals(2, captionEvent!!["sourceAttemptId"])
            @Suppress("UNCHECKED_CAST")
            val tracks = captionEvent["captionTracks"] as List<Map<String, Any?>>
            assertEquals("https://example.com/cap-new", tracks.single()["baseUrl"])
            assertEquals(tracks, engine.getSlotSnapshot("main")?.get("captionTracks"))
            assertEquals("VOD_IN_MEMORY_DASH", engine.getTelemetry("main")["presentationType"])

        } finally {
            engine.releaseAll()
            surface.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }
}
