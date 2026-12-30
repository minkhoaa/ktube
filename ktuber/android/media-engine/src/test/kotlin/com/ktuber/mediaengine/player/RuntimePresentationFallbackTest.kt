package com.ktuber.mediaengine.player

import android.graphics.SurfaceTexture
import android.net.Uri
import android.os.Looper
import android.view.Surface
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.MediaSource
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.InnerTubeParser
import com.ktuber.mediaengine.extractor.ParsePlayerResult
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
import org.mockito.kotlin.argumentCaptor
import org.mockito.kotlin.atLeastOnce
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.eq
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.times
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class RuntimePresentationFallbackTest {
    @get:Rule val temp = TemporaryFolder()
    private val extractor = mock<InnerTubeExtractor>()
    private val player = mock<ExoPlayer>()
    private lateinit var engine: KtuberMedia3Engine
    private lateinit var surface: Surface
    private val events = mutableListOf<Map<String, Any?>>()
    private var playIntent = false
    private val factories = AtomicInteger()
    private val building = CountDownLatch(1)
    private val unblock = CountDownLatch(1)
    private var blockSecondBuild = false
    private var secondBuildFailure: IOException? = null
    private val parseError = PlaybackException("master", IOException(), PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED)

    @Before
    fun setUp() {
        val item = MediaItem.Builder().setMediaId("id").build()
        whenever(player.currentMediaItem).thenReturn(item)
        whenever(player.currentTimeline).thenReturn(sourceTimeline(item))
        whenever(player.currentTracks).thenReturn(Tracks.EMPTY)
        whenever(player.trackSelectionParameters).thenReturn(TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT)
        whenever(player.videoSize).thenReturn(VideoSize.UNKNOWN)
        whenever(player.currentPosition).thenReturn(7_500L)
        whenever(player.playbackState).thenReturn(Player.STATE_BUFFERING)
        whenever(player.playWhenReady).thenAnswer { playIntent }
        doAnswer { playIntent = it.getArgument(0); null }.whenever(player).playWhenReady = any()
        doAnswer { playIntent = false; null }.whenever(player).pause()
        val http = mock<UnifiedHttpEngine>()
        whenever(http.activeTransport).thenReturn("h2")
        whenever(http.getMedia3DataSourceFactory(any())).thenAnswer {
            if (factories.incrementAndGet() == 2) {
                if (blockSecondBuild) {
                    building.countDown()
                    check(unblock.await(5, TimeUnit.SECONDS))
                }
                secondBuildFailure?.let { throw it }
            }
            DefaultHttpDataSource.Factory()
        }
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
        unblock.countDown()
        engine.releaseAll()
        surface.release()
    }

    private fun manifest(live: Boolean = true) = (InnerTubeParser.parsePlayerResponse("id", """{
        "playabilityStatus":{"status":"OK"},"videoDetails":{"isLive":$live,"lengthSeconds":"120"},
        "streamingData":{"hlsManifestUrl":"https://example.com/master.m3u8",
        "dashManifestUrl":"https://example.com/live.mpd",
        "adaptiveFormats":[
          {"itag":137,"mimeType":"video/mp4; codecs=avc1.640028","url":"https://example.com/v","height":720,"width":1280,
            "initRange":{"start":0,"end":200},"indexRange":{"start":201,"end":800}},
          {"itag":140,"mimeType":"audio/mp4; codecs=mp4a.40.2","url":"https://example.com/a",
            "initRange":{"start":0,"end":200},"indexRange":{"start":201,"end":800}}],
        "formats":[{"itag":18,"mimeType":"video/mp4","url":"https://example.com/muxed"}]}
    }""", "ANDROID", "ua", "h2", 0L) as ParsePlayerResult.Success).manifest

    private suspend fun play(source: EngineStreamManifest = manifest()) {
        whenever(player.currentTimeline).thenReturn(sourceTimeline(MediaItem.Builder().setMediaId("id").build(), live = source.isActiveLive))
        whenever(extractor.getManifest("id", PlaybackRole.WATCH, false)).thenReturn(source)
        engine.playVideo(PlayVideoRequest("main", "id", startPositionMs = if (source.isActiveLive) 9_000L else 0L))
    }

    private fun listener(): Player.Listener {
        val listeners = argumentCaptor<Player.Listener>()
        verify(player, atLeastOnce()).addListener(listeners.capture())
        return listeners.lastValue
    }

    private fun awaitAttempt(attempt: Int) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
        while (System.nanoTime() < deadline && engine.getTelemetry("main")["sourceAttemptId"] != attempt) {
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        assertEquals(attempt, engine.getTelemetry("main")["sourceAttemptId"])
    }

    private fun diagnostics(tag: String) = engine.telemetry.getRecentDiagnosticEvents("main").filter { it["event"] == tag }
    private fun presentations() = diagnostics(PlaybackTelemetry.TAG_SOURCE_ATTEMPT).map { it["presentationType"] }

    private fun confirm() {
        val analytics = argumentCaptor<AnalyticsListener>()
        verify(player, atLeastOnce()).addAnalyticsListener(analytics.capture())
        analytics.lastValue.onRenderedFirstFrame(player.frameEvent(), surface, 1L)
        assertTrue(diagnostics(PlaybackTelemetry.TAG_RECOVERY_CONFIRMED).isEmpty())
        whenever(player.isPlaying).thenReturn(true)
        listener().onIsPlayingChanged(true)
        assertEquals("PRESENTATION_FAILOVER", diagnostics(PlaybackTelemetry.TAG_RECOVERY_CONFIRMED).single()["reason"])
        assertEquals(false, engine.getTelemetry("main")["recovered403"])
    }

    @Test
    fun hlsMasterParseFailureFallsBackToRemoteDashAtDefaultPosition(): Unit = runBlocking {
        play()
        assertEquals(1, factories.get())
        val stale = listener()
        stale.onPlayerError(parseError)
        awaitAttempt(2)
        stale.onPlayerError(parseError)
        assertEquals(listOf("LIVE_HLS", "LIVE_REMOTE_DASH"), presentations())
        val installed = argumentCaptor<MediaSource>()
        verify(player, times(2)).setMediaSource(installed.capture())
        assertEquals("https://example.com/live.mpd", installed.lastValue.mediaItem.localConfiguration!!.uri.toString())
        verify(player, never()).setMediaSource(any<MediaSource>(), any<Long>())
        verify(extractor, never()).getManifest("id", PlaybackRole.WATCH, true)
        confirm()
    }

    @Test
    fun terminalChildPlaylistFailureAfterPlaybackRevokesReadinessAndRecovers() = runBlocking {
        play()
        val analytics = argumentCaptor<AnalyticsListener>()
        verify(player).addAnalyticsListener(analytics.capture())
        analytics.firstValue.onRenderedFirstFrame(player.frameEvent(), surface, 1L)
        listener().onPlayerError(PlaybackException("stuck playlist", IOException(), PlaybackException.ERROR_CODE_IO_UNSPECIFIED))
        awaitAttempt(2)
        assertEquals(false, events.last { it["status"] == "loading" }["isFirstFrameRendered"])
        assertEquals("LIVE_REMOTE_DASH", presentations().last())
        confirm()
        assertEquals(2, events.count { it["type"] == "firstFrame" })
    }

    @Test
    fun liveDashAlsoFailsExactlyOneTypedTerminalAndNoLoop(): Unit = runBlocking {
        play()
        listener().onPlayerError(parseError)
        awaitAttempt(2)
        repeat(3) { listener().onPlayerError(parseError) }
        assertEquals(parseError.errorCodeName, events.single { it["status"] == "error" }["errorCode"])
        assertEquals(1, diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).size)
        assertEquals(2, factories.get())
        verify(player, times(2)).prepare()
    }

    @Test
    fun staticDashInitFailureResumesCompleteMergedProgressive(): Unit = runBlocking {
        play(manifest(live = false))
        listener().onPlayerError(PlaybackException("init", IOException(), PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED))
        awaitAttempt(2)
        assertEquals(listOf("VOD_IN_MEMORY_DASH", "VOD_MERGED_PROGRESSIVE"), presentations())
        verify(player).setMediaSource(any<MediaSource>(), eq(7_500L))
        confirm()
    }

    @Test
    fun decoderAndSourceFailuresExhaustOnlyCompleteVodAlternatives(): Unit = runBlocking {
        play(manifest(live = false))
        val container = PlaybackException("init", IOException(), PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED)
        val decoder = PlaybackException("decoder", null, PlaybackException.ERROR_CODE_DECODER_INIT_FAILED)
        listener().onPlayerError(container)
        awaitAttempt(2)
        listener().onPlayerError(decoder)
        awaitAttempt(3)
        listener().onPlayerError(parseError)
        awaitAttempt(4)
        assertEquals(listOf("VOD_IN_MEMORY_DASH", "VOD_MERGED_PROGRESSIVE", "VOD_HLS", "VOD_MUXED_PROGRESSIVE"), presentations())
        listener().onPlayerError(parseError)
        assertEquals(1, diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).size)
        verify(player, times(3)).setMediaSource(any<MediaSource>(), eq(7_500L))
    }

    @Test
    fun repeatedIdenticalCandidateIsNeverRebuilt(): Unit = runBlocking {
        play(manifest().copy(dashManifestUrl = null))
        repeat(3) { listener().onPlayerError(parseError) }
        assertEquals(listOf("LIVE_HLS"), presentations())
        verify(player).prepare()
    }

    @Test
    fun pauseDuringAlternateConstructionStaysPaused() = runBlocking {
        blockSecondBuild = true
        play()
        listener().onPlayerError(parseError)
        assertTrue(building.await(3, TimeUnit.SECONDS))
        engine.pause("main")
        unblock.countDown()
        awaitAttempt(2)
        assertFalse(player.playWhenReady)
        assertTrue(diagnostics(PlaybackTelemetry.TAG_RECOVERY_CONFIRMED).isEmpty())
    }

    @Test
    fun seekClampsKnownVodWindowAndRejectsUnpreparedTimeline(): Unit = runBlocking {
        play(manifest(live = false))
        assertTrue(engine.seekTo("main", -10L))
        verify(player).seekTo(0L)
        assertTrue(engine.seekTo("main", Long.MAX_VALUE))
        verify(player).seekTo(30_000L)
        assertEquals(null, events.last { it["type"] == "progress" }["confirmedPositionMs"])
        whenever(player.currentTimeline).thenReturn(Timeline.EMPTY)
        assertFalse(engine.seekTo("main", 1_000L))
        verify(player, never()).seekTo(1_000L)
    }

    @Test
    fun latestQueuedSeekIsClampedAtInstallWithoutResumingPausedPlayer(): Unit = runBlocking {
        blockSecondBuild = true
        play(manifest(live = false))
        listener().onPlayerError(PlaybackException("init", IOException(), PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED))
        assertTrue(building.await(3, TimeUnit.SECONDS))
        assertTrue(engine.pause("main"))
        assertTrue(engine.seekTo("main", 0L))
        assertTrue(engine.seekTo("main", Long.MAX_VALUE))
        unblock.countDown()
        awaitAttempt(2)
        verify(player).setMediaSource(any<MediaSource>(), eq(120_000L))
        verify(player, never()).seekTo(any<Long>())
        assertFalse(player.playWhenReady)
    }

    @Test
    fun queuedSeekSurvivesTerminalRefreshTimeoutAndDiagnosticDoesNotMislabel403(): Unit = runBlocking {
        blockSecondBuild = true
        secondBuildFailure = SocketTimeoutException("mock timeout")
        val source = manifest(live = false)
        play(source)
        whenever(extractor.getManifest("id", PlaybackRole.WATCH, true))
            .thenReturn(source.copy(fetchedAtMs = source.fetchedAtMs + 1))
        val cause = HttpDataSource.InvalidResponseCodeException(
            403, "Forbidden", null, emptyMap(), DataSpec(Uri.parse("https://example.com/v")), ByteArray(0),
        )
        listener().onPlayerError(PlaybackException("denied", cause, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS))
        assertTrue(building.await(3, TimeUnit.SECONDS))
        assertTrue(engine.seekTo("main", 29_000L))
        assertTrue(engine.seekTo("main", 15_000L))
        unblock.countDown()
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
        while (System.nanoTime() < deadline && events.none { it["status"] == "error" }) {
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        val terminal = events.single { it["status"] == "error" }
        val diagnostic = terminal["diagnostic"] as Map<*, *>
        assertEquals(15_000L, terminal["positionMs"])
        assertEquals(15_000L, engine.getSlotSnapshot("main")?.get("positionMs"))
        assertTrue(diagnostic.containsKey("terminalHttpStatus"))
        assertEquals(null, diagnostic["terminalHttpStatus"])
        assertEquals(403, diagnostic["initialFailureHttpStatus"])
        assertEquals("TIMEOUT", diagnostic["terminalFailureKind"])
    }

    @Test
    fun supersededCandidateNeverInstallsEvenForSameVideo(): Unit = runBlocking {
        blockSecondBuild = true
        play()
        listener().onPlayerError(parseError)
        assertTrue(building.await(3, TimeUnit.SECONDS))
        play(manifest(live = false))
        unblock.countDown()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf("VOD_IN_MEMORY_DASH"), presentations())
        verify(player, times(2)).prepare()
    }

    @Test
    fun wrappedNetworkTimeoutIsNotAPresentationIncompatibility(): Unit = runBlocking {
        play()
        val transport = IOException("transport", java.net.SocketTimeoutException())
        listener().onPlayerError(PlaybackException("connection", transport, PlaybackException.ERROR_CODE_IO_UNSPECIFIED))
        assertTrue(diagnostics(PlaybackTelemetry.TAG_RECOVERY_ATTEMPT).isEmpty())
        verify(player).prepare()
    }

    @Test
    fun transientNetworkAndContentRestrictionsDoNotRotate(): Unit = runBlocking {
        for (code in listOf(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
            PlaybackException.ERROR_CODE_NOT_AVAILABLE_IN_REGION, PlaybackException.ERROR_CODE_PERMISSION_DENIED)) {
            play()
            listener().onPlayerError(PlaybackException("unavailable", IOException(), code))
            assertTrue(diagnostics(PlaybackTelemetry.TAG_RECOVERY_ATTEMPT).isEmpty())
            assertEquals(1, diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).size)
        }
        verify(player, times(3)).prepare()
    }

    @Test
    fun archivedLiveWithoutDashRangesPrioritizesVodHlsOverMergedProgressive() {
        val archivedNoDash = (InnerTubeParser.parsePlayerResponse("archived1", """{
            "playabilityStatus":{"status":"OK"},
            "videoDetails":{"isLive":false,"isLiveContent":true,"lengthSeconds":"14400"},
            "streamingData":{
                "hlsManifestUrl":"https://example.com/archived.m3u8",
                "adaptiveFormats":[
                    {"itag":137,"mimeType":"video/mp4; codecs=avc1.640028","url":"https://example.com/v","height":720,"width":1280},
                    {"itag":140,"mimeType":"audio/mp4; codecs=mp4a.40.2","url":"https://example.com/a"}
                ],
                "formats":[{"itag":18,"mimeType":"video/mp4","url":"https://example.com/muxed"}]
            }
        }""", "ANDROID", "ua", "h2", 0L) as ParsePlayerResult.Success).manifest
        assertEquals(com.ktuber.mediaengine.extractor.BroadcastLifecycle.LIVE_ARCHIVED, archivedNoDash.broadcastLifecycle)

        val provider = com.ktuber.mediaengine.sabr.HlsAndProgressiveStreamSourceProvider()
        val archivedOrder = provider.resolveCandidates(archivedNoDash, DefaultHttpDataSource.Factory())
            .map { it.presentationType.name }
        assertEquals(
            listOf("VOD_HLS", "VOD_MERGED_PROGRESSIVE", "VOD_MUXED_PROGRESSIVE"),
            archivedOrder,
        )

        val normalVodNoDash = archivedNoDash.copy(
            broadcastLifecycle = com.ktuber.mediaengine.extractor.BroadcastLifecycle.VOD,
            isLiveContent = false,
        )
        val vodOrder = provider.resolveCandidates(normalVodNoDash, DefaultHttpDataSource.Factory())
            .map { it.presentationType.name }
        assertEquals(
            listOf("VOD_MERGED_PROGRESSIVE", "VOD_HLS", "VOD_MUXED_PROGRESSIVE"),
            vodOrder,
        )
    }
}
