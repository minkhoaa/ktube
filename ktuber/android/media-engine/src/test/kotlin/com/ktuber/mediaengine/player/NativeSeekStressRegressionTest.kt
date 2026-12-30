package com.ktuber.mediaengine.player

import android.graphics.SurfaceTexture
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.SinglePeriodTimeline
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.times
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLog
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class NativeSeekStressRegressionTest {
    @get:Rule val temp = TemporaryFolder()

    private data class Fixture(
        val id: String,
        val duration: Long,
        val lifecycle: BroadcastLifecycle = BroadcastLifecycle.VOD,
        val seekable: Boolean = true,
        val role: PlaybackRole = PlaybackRole.WATCH,
    ) {
        val live get() = lifecycle == BroadcastLifecycle.LIVE_ACTIVE
        val defaultMs get() = if (live) duration - 5_000L else 0L
    }

    private data class Install(val videoId: String, val startMs: Long?)

    private val player = mock<ExoPlayer>()
    private val extractor = mock<InnerTubeExtractor>()
    private val dataSource = mock<HttpDataSource>()
    private lateinit var engine: KtuberMedia3Engine
    private lateinit var surface: Surface
    private val fixtures = mutableMapOf<String, Fixture>()
    private val events = mutableListOf<Map<String, Any?>>()
    private val installs = mutableListOf<Install>()
    private val directSeeks = mutableListOf<Long>()
    private lateinit var currentListener: Player.Listener
    private lateinit var currentAnalytics: AnalyticsListener
    private var item: MediaItem? = null
    private var timeline: Timeline = Timeline.EMPTY
    private var position = 0L
    private var state = Player.STATE_IDLE
    private var playIntent = false

    @Before
    fun setUp() {
        whenever(player.currentMediaItem).thenAnswer { item }
        whenever(player.currentTimeline).thenAnswer { timeline }
        whenever(player.currentTracks).thenReturn(Tracks.EMPTY)
        whenever(player.trackSelectionParameters).thenReturn(TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT)
        whenever(player.playbackParameters).thenReturn(PlaybackParameters.DEFAULT)
        whenever(player.videoSize).thenReturn(VideoSize.UNKNOWN)
        whenever(player.currentPosition).thenAnswer { position }
        whenever(player.bufferedPosition).thenAnswer { position }
        whenever(player.duration).thenAnswer { item?.mediaId?.let { fixtures[it]?.duration } ?: 0L }
        whenever(player.playbackState).thenAnswer { state }
        whenever(player.isPlaying).thenAnswer { state == Player.STATE_READY && playIntent }
        whenever(player.playWhenReady).thenAnswer { playIntent }
        doAnswer { playIntent = it.getArgument(0); null }.whenever(player).playWhenReady = any()
        doAnswer { playIntent = false; null }.whenever(player).pause()
        doAnswer { playIntent = true; null }.whenever(player).play()
        doAnswer { state = Player.STATE_READY; null }.whenever(player).prepare()
        doAnswer { state = Player.STATE_IDLE; null }.whenever(player).stop()
        doAnswer { item = null; timeline = Timeline.EMPTY; null }.whenever(player).clearMediaItems()
        doAnswer { currentListener = it.getArgument(0); null }.whenever(player).addListener(any())
        doAnswer { currentAnalytics = it.getArgument(0); null }.whenever(player).addAnalyticsListener(any())
        doAnswer { install(it.getArgument(0), null); null }.whenever(player).setMediaSource(any<MediaSource>())
        doAnswer { install(it.getArgument(0), it.getArgument(1)); null }
            .whenever(player).setMediaSource(any<MediaSource>(), any<Long>())
        doAnswer { position = it.getArgument(0); directSeeks += position; null }.whenever(player).seekTo(any<Long>())
        doAnswer { position = fixtures.getValue(checkNotNull(item).mediaId).defaultMs; null }
            .whenever(player).seekToDefaultPosition()

        val httpFactory = mock<HttpDataSource.Factory>()
        whenever(httpFactory.createDataSource()).thenReturn(dataSource)
        whenever(dataSource.open(any())).thenThrow(AssertionError("Unexpected media open in command-only stress test"))
        val http = mock<UnifiedHttpEngine>()
        whenever(http.activeTransport).thenReturn("mock")
        whenever(http.getMedia3DataSourceFactory(any())).thenReturn(httpFactory)
        engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext(), cacheDir = temp.newFolder(),
            httpEngineOverride = http, poTokenProviderOverride = mock(), extractorOverride = extractor,
            playerFactoryOverride = { player },
        )
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) { events += event }
        })
        surface = Surface(SurfaceTexture(0))
        engine.setVideoSurface("main", surface)
    }

    @After
    fun tearDown() {
        engine.releaseAll()
        surface.release()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        verify(dataSource, never()).open(any())
    }

    private fun install(source: MediaSource, startMs: Long?) {
        item = source.mediaItem
        val spec = fixtures.getValue(source.mediaItem.mediaId)
        timeline = sourceTimeline(source.mediaItem, live = spec.live, seekable = spec.seekable,
            durationUs = spec.duration * 1_000L, defaultUs = spec.defaultMs * 1_000L)
        position = startMs ?: spec.defaultMs
        state = Player.STATE_BUFFERING
        installs += Install(spec.id, startMs)
    }

    private fun manifest(spec: Fixture, revision: Long = 1L): EngineStreamManifest {
        val prefix = "https://fixture.invalid/${spec.id}/$revision"
        val direct = EngineStreamFormat(
            itag = 18, url = "$prefix/video.mp4", mimeType = "video/mp4", codecs = "avc1.42001E, mp4a.40.2",
            width = 640, height = 360, fps = 30, qualityLabel = "360p", bitrate = 500_000,
            averageBitrate = null, contentLength = 1_000_000L, approxDurationMs = spec.duration,
            initRange = null, indexRange = null, audioTrack = null, isVideo = true, isAudio = true,
            isProgressive = true,
        )
        return EngineStreamManifest(
            videoId = spec.id, title = spec.id, durationMs = spec.duration, isLive = spec.live,
            clientUsed = "ANDROID", userAgent = "mock", hlsManifestUrl = if (spec.live) "$prefix/master.m3u8" else null,
            dashManifestUrl = null, serverAbrStreamingUrl = null, videoStreams = emptyList(), audioStreams = emptyList(),
            progressiveStreams = if (spec.live) emptyList() else listOf(direct), captionTracks = emptyList(),
            fetchedAtMs = revision, expiresAtMs = Long.MAX_VALUE, extractLatencyMs = 0L, protocol = "mock",
            broadcastLifecycle = spec.lifecycle, isLiveContent = spec.lifecycle != BroadcastLifecycle.VOD,
            isLiveDvrEnabled = spec.live && spec.seekable,
        )
    }

    private suspend fun select(spec: Fixture): Map<String, Any?> {
        fixtures[spec.id] = spec
        whenever(extractor.getManifest(spec.id, spec.role, false)).thenReturn(manifest(spec))
        return engine.playVideo(PlayVideoRequest("main", spec.id, role = spec.role, startPositionMs = 1_000L))
    }

    private fun readyFrame() {
        currentListener.onPlaybackStateChanged(Player.STATE_READY)
        currentListener.onIsPlayingChanged(player.isPlaying)
        currentAnalytics.onRenderedFirstFrame(player.frameEvent(), surface, 1L)
    }

    private fun snapshot() = checkNotNull(engine.getSlotSnapshot("main"))
    private fun diagnostics(tag: String) = engine.telemetry.getRecentDiagnosticEvents("main").filter { it["event"] == tag }

    private fun alternating(duration: Long) = List(48) { i ->
        if (i % 2 == 0) i * 997L else duration - i * 1_003L
    }

    @Test
    fun previewIsScopedToReadyDashAndOnlyACommittedColdSeekMeasuresTheNewFrame() = runBlocking {
        val spec = Fixture("watch-dash", 120_000L)
        fixtures[spec.id] = spec
        val base = manifest(spec)
        val video = base.progressiveStreams.single().copy(
            itag = 137, codecs = "avc1.42001E", width = 1920, height = 1080, qualityLabel = "1080p",
            initRange = ByteRange(0, 499), indexRange = ByteRange(500, 999), isAudio = false, isProgressive = false,
        )
        val audio = video.copy(
            itag = 140, url = "https://fixture.invalid/audio", mimeType = "audio/mp4", codecs = "mp4a.40.2",
            width = null, height = null, qualityLabel = null, isAudio = true, isVideo = false,
        )
        val streams = base.copy(videoStreams = listOf(video), audioStreams = listOf(audio), progressiveStreams = emptyList())
        whenever(extractor.getManifest(spec.id, spec.role, false)).thenReturn(streams)
        val result = engine.playVideo(PlayVideoRequest("main", spec.id))
        val generation = result["playGeneration"] as Long
        val dash = checkNotNull(engine.dashBuilder.build(streams))
        timeline = SinglePeriodTimeline(120_000_000L, true, false, false, dash, checkNotNull(item))
        val hd = dash.getPeriod(0).adaptationSets.first().representations.single().format
        whenever(player.videoFormat).thenReturn(hd)
        whenever(player.videoSize).thenReturn(VideoSize(1920, 1080))
        whenever(player.bufferedPosition).thenReturn(50_000L)

        assertFalse(engine.previewSeek(spec.id, generation, 80_000L))
        readyFrame()
        assertFalse(engine.previewSeek("old-video", generation, 80_000L))
        assertFalse(engine.previewSeek(spec.id, generation - 1, 80_000L))
        assertFalse(engine.previewSeek(spec.id, generation, 40_000L))
        assertFalse(engine.previewSeek(spec.id, generation, 120_000L))
        assertTrue(engine.previewSeek(spec.id, generation, 80_000L))
        assertTrue(engine.previewSeek(spec.id, generation, null))
        assertTrue(directSeeks.isEmpty())

        assertTrue(engine.seekTo("main", 30_000L))
        readyFrame()
        assertTrue(ShadowLog.getLogsForTag("KTUBER_SEEK").isEmpty())
        val start = SystemClock.elapsedRealtime()
        assertTrue(engine.seekTo("main", 80_000L))
        currentAnalytics.onRenderedFirstFrame(player.frameEvent(), surface, start - 1L)
        assertTrue(ShadowLog.getLogsForTag("KTUBER_SEEK").isEmpty())
        currentListener.onVideoSizeChanged(VideoSize(1280, 720))
        repeat(2) { currentAnalytics.onRenderedFirstFrame(player.frameEvent(), surface, start + 320L) }
        val report = ShadowLog.getLogsForTag("KTUBER_SEEK").single().msg
        assertTrue(report.contains("seekToFrameMs=320 fromHeight=1080 toHeight=720"))
        assertEquals(listOf(30_000L, 80_000L), directSeeks)
        assertEquals(1, installs.size)
    }

    @Test
    fun fortyEightAlternatingSeeksPerVirtualVodArchiveAndDvrRemainInTheirOwnGeneration(): Unit = runBlocking {
        val cases = listOf(
            Fixture("long-vod", 21_600_000L),
            Fixture("archive", 19_800_000L, BroadcastLifecycle.LIVE_ARCHIVED, role = PlaybackRole.LIVE),
            Fixture("dvr", 180_000L, BroadcastLifecycle.LIVE_ACTIVE, role = PlaybackRole.LIVE),
        )
        var previousGeneration = -1L
        for (spec in cases) {
            val result = select(spec)
            val generation = result["playGeneration"] as Long
            assertTrue(generation > previousGeneration)
            previousGeneration = generation
            assertEquals(Install(spec.id, if (spec.live) null else 1_000L), installs.last())
            readyFrame()
            assertEquals(spec.lifecycle.name, snapshot()["resolvedLifecycle"])
            assertEquals(spec.live, snapshot()["isLive"])
            assertEquals(spec.duration, snapshot()["durationMs"])
            val firstSeek = directSeeks.size
            val targets = alternating(spec.duration)
            for ((i, target) in targets.withIndex()) {
                if (i % 8 == 0) assertTrue(engine.pause("main"))
                if (i % 8 == 4) assertTrue(engine.resume("main"))
                assertTrue("${spec.id} seek $i rejected", engine.seekTo("main", target))
                assertEquals(target, snapshot()["positionMs"])
                assertEquals(generation, snapshot()["playGeneration"])
                assertEquals(spec.id, snapshot()["videoId"])
                assertEquals(if (i % 8 < 4) "paused" else "playing", snapshot()["status"])
                assertEquals(target, events.last { it["type"] == "progress" }["positionMs"])
            }
            assertEquals(targets, directSeeks.drop(firstSeek))
            if (spec.live) {
                assertTrue(engine.seekToLiveEdge("main"))
                assertEquals(spec.defaultMs, snapshot()["positionMs"])
            }
            assertTrue(diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).isEmpty())
            assertEquals(1, snapshot()["sourceAttemptId"])
        }
        val unseekable = Fixture("live-no-dvr", 180_000L, BroadcastLifecycle.LIVE_ACTIVE, false, PlaybackRole.LIVE)
        select(unseekable)
        val oldCount = directSeeks.size
        repeat(48) { i -> assertFalse(engine.seekTo("main", i * 1_000L)) }
        assertEquals(oldCount, directSeeks.size)
        assertEquals(unseekable.defaultMs, snapshot()["positionMs"])
        assertEquals(false, snapshot()["isSeekable"])
        assertEquals(4, installs.size)
    }

    private fun forbidden(): PlaybackException {
        val failure = HttpDataSource.InvalidResponseCodeException(
            403, "Forbidden", null, emptyMap(), DataSpec(Uri.parse("https://fixture.invalid/denied")), ByteArray(0),
        )
        return PlaybackException("Forbidden", failure, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)
    }

    private fun awaitAttempt(attempt: Int) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (System.nanoTime() < deadline && engine.getTelemetry("main")["sourceAttemptId"] != attempt) {
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        assertEquals(attempt, engine.getTelemetry("main")["sourceAttemptId"])
        Shadows.shadowOf(Looper.getMainLooper()).idle()
    }

    @Test
    fun blockedMockReplacementKeepsLastOfFortyEightSeeksThenTerminalDenialDoesNotPoisonNextVideo(): Unit = runBlocking {
        val denied = Fixture("denied-archive", 19_800_000L, BroadcastLifecycle.LIVE_ARCHIVED, role = PlaybackRole.LIVE)
        val entered = CountDownLatch(1)
        val unblock = CountDownLatch(1)
        val generation = select(denied)["playGeneration"] as Long
        whenever(extractor.getManifest(denied.id, denied.role, true)).thenAnswer {
            entered.countDown()
            check(unblock.await(10, TimeUnit.SECONDS))
            manifest(denied, revision = 2L)
        }
        try {
            readyFrame()
            assertTrue(engine.seekTo("main", 370_000L))
            val oldListener = currentListener
            val oldAnalytics = currentAnalytics
            val oldFrame = player.frameEvent()
            oldListener.onPlayerError(forbidden())
            assertTrue("mock refresh not entered", entered.await(3, TimeUnit.SECONDS))
            val before = directSeeks.size
            val targets = alternating(denied.duration)
            for ((i, target) in targets.withIndex()) {
                if (i % 8 == 0) assertTrue(engine.pause("main"))
                if (i % 8 == 4) assertTrue(engine.resume("main"))
                assertTrue(engine.seekTo("main", target))
                assertEquals(target, snapshot()["positionMs"])
                assertEquals("loading", snapshot()["status"])
                oldListener.onPlayerError(forbidden())
            }
            assertTrue(engine.pause("main"))
            assertEquals(before, directSeeks.size)
            assertEquals(1, installs.size)
            unblock.countDown()
            awaitAttempt(2)
            assertEquals(Install(denied.id, targets.last()), installs.last())
            assertEquals(generation, snapshot()["playGeneration"])
            assertEquals(targets.last(), snapshot()["positionMs"])
            assertFalse(player.playWhenReady)
            assertTrue(diagnostics(PlaybackTelemetry.TAG_RECOVERY_CONFIRMED).isEmpty())
            val beforeStaleAttempt = events.size
            oldListener.onPlaybackStateChanged(Player.STATE_READY)
            oldListener.onPlayerError(forbidden())
            oldAnalytics.onRenderedFirstFrame(oldFrame, surface, 2L)
            currentAnalytics.onRenderedFirstFrame(oldFrame, surface, 2L)
            assertEquals(beforeStaleAttempt, events.size)
            assertEquals(false, snapshot()["isFirstFrameRendered"])
            val failedListener = currentListener
            val failedAnalytics = currentAnalytics
            val failedFrame = player.frameEvent()
            repeat(10) { failedListener.onPlayerError(forbidden()) }
            assertEquals("error", snapshot()["status"])
            assertEquals(targets.last(), snapshot()["positionMs"])
            assertEquals(PlaybackException.getErrorCodeName(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS), snapshot()["errorCode"])
            assertEquals(false, engine.getTelemetry("main")["recovered403"])
            assertEquals(1, diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).size)
            assertEquals(403, diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).single()["httpStatus"])
            assertEquals(1, events.count { it["videoId"] == denied.id && it["status"] == "error" })
            assertFalse(engine.seekTo("main", 0L))
            assertFalse(engine.resume("main"))
            verify(extractor, times(1)).getManifest(denied.id, denied.role, true)
            assertEquals(2, installs.size)

            val next = Fixture("next-vod", 21_600_000L)
            val nextGeneration = select(next)["playGeneration"] as Long
            assertTrue(nextGeneration > generation)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val beforeLate = events.size
            oldListener.onPlaybackStateChanged(Player.STATE_READY)
            oldListener.onPlayerError(forbidden())
            failedListener.onPlaybackStateChanged(Player.STATE_READY)
            failedListener.onIsPlayingChanged(true)
            failedListener.onPlayerError(forbidden())
            oldAnalytics.onRenderedFirstFrame(oldFrame, surface, 2L)
            failedAnalytics.onRenderedFirstFrame(failedFrame, surface, 2L)
            currentAnalytics.onRenderedFirstFrame(failedFrame, surface, 2L)
            assertEquals(beforeLate, events.size)
            assertEquals(false, snapshot()["isFirstFrameRendered"])
            readyFrame()
            assertEquals(true, snapshot()["isFirstFrameRendered"])
            assertEquals("playing", snapshot()["status"])
            assertTrue(engine.seekTo("main", 12_345_678L))
            assertEquals(12_345_678L, snapshot()["positionMs"])
            assertEquals(next.id, snapshot()["videoId"])
            assertEquals(nextGeneration, snapshot()["playGeneration"])
            assertEquals(3, installs.size)
        } finally {
            unblock.countDown()
        }
    }
}
