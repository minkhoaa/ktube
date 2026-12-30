package com.ktuber.mediaengine.player

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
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
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MediaSource
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.player.StartupWatchdog.Stage
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Duration
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Group5BugFixesTest {
    @get:Rule
    val tempFolder = TemporaryFolder()

    private val mainLooper get() = shadowOf(Looper.getMainLooper())
    private fun advance(ms: Long) = mainLooper.idleFor(Duration.ofMillis(ms))

    @Test
    fun delayedExtractionAndRefreshStillTerminateAtSessionCap() =
        withDelayedRecovery { engine, _, _, _, start ->
            advance(199)
            assertEquals(start + 2_999, SystemClock.uptimeMillis())
            assertTrue(engine.diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).isEmpty())
            advance(1)
            assertEquals("STARTUP_STALLED", engine.getSlotSnapshot("main")?.get("errorCode"))
            assertEquals(
                listOf("awaiting_timeline", "awaiting_recovery_confirmation"),
                engine.diagnostics(PlaybackTelemetry.TAG_PLAYBACK_STALLED).map { it["failureStage"] },
            )
        }

    @Test
    fun confirmedPlaybackGivesTheNextRecoveryAFreshBudget() =
        withDelayedRecovery { engine, player, listener, _, _ ->
            whenever(player.playbackState).thenReturn(Player.STATE_READY)
            whenever(player.isPlaying).thenReturn(true)
            listener.onIsPlayingChanged(true)
            assertEquals(1, engine.diagnostics(PlaybackTelemetry.TAG_RECOVERY_CONFIRMED).size)

            whenever(player.isPlaying).thenReturn(false)
            whenever(player.playbackState).thenReturn(Player.STATE_BUFFERING)
            val rejection = HttpDataSource.InvalidResponseCodeException(
                410, "Expired", null, emptyMap(), DataSpec(Uri.parse("https://example.com/v")), ByteArray(0),
            )
            listener.onPlayerError(
                PlaybackException("Expired", rejection, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS),
            )
            awaitMain { engine.getTelemetry("main")["sourceAttemptId"] == 3 }
            advance(999)
            assertTrue(engine.diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).isEmpty())
            advance(1)
            assertEquals("STARTUP_STALLED", engine.getSlotSnapshot("main")?.get("errorCode"))
        }

    @Test
    fun newPlayGenerationGetsItsOwnBudgetWhileRecoveryIsPending() =
        withDelayedRecovery { engine, _, _, scope, _ ->
            val play = scope.launch { engine.playVideo(PlayVideoRequest("main", "stalled")) }
            awaitMain { play.isCompleted }
            advance(999)
            assertEquals(1, engine.getTelemetry("main")["sourceAttemptId"])
            assertTrue(engine.diagnostics(PlaybackTelemetry.TAG_TERMINAL_ERROR).isEmpty())
            advance(1)
            assertEquals(1, engine.diagnostics(PlaybackTelemetry.TAG_RECOVERY_ATTEMPT).size)
        }

    private fun withDelayedRecovery(
        checkRecovery: (KtuberMedia3Engine, ExoPlayer, Player.Listener, CoroutineScope, Long) -> Unit,
    ) {
        val videoId = "stalled"
        var intent = false
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doReturn MediaItem.Builder().setMediaId(videoId).build()
            on { currentTimeline } doReturn Timeline.EMPTY
            on { currentTracks } doReturn Tracks.EMPTY
            on { videoSize } doReturn VideoSize.UNKNOWN
            on { trackSelectionParameters } doReturn TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
            on { playbackParameters } doReturn PlaybackParameters.DEFAULT
            on { playbackState } doReturn Player.STATE_BUFFERING
            on { duration } doReturn 30_000L
        }
        whenever(player.playWhenReady).thenAnswer { intent }
        doAnswer { intent = it.getArgument(0); null }.whenever(player).playWhenReady = any()
        var listener: Player.Listener? = null
        doAnswer { listener = it.getArgument(0); null }.whenever(player).addListener(any())
        doAnswer {
            listener?.onTimelineChanged(Timeline.EMPTY, Player.TIMELINE_CHANGE_REASON_PLAYLIST_CHANGED)
            null
        }.whenever(player).setMediaSource(any<MediaSource>())
        val extractor = mock<InnerTubeExtractor>()
        val initialEntered = CountDownLatch(1)
        val initialRelease = CountDownLatch(1)
        val refreshEntered = CountDownLatch(1)
        val refreshRelease = CountDownLatch(1)
        val manifest = makeProgressiveManifest(videoId, "https://example.com/v")
        val fetchedAt = AtomicLong(manifest.fetchedAtMs)
        runBlocking {
            whenever(extractor.getManifest(videoId, PlaybackRole.WATCH, false)).thenAnswer {
                initialEntered.countDown()
                check(initialRelease.await(5, TimeUnit.SECONDS))
                manifest
            }
            whenever(extractor.getManifest(videoId, PlaybackRole.WATCH, true)).thenAnswer {
                refreshEntered.countDown()
                check(refreshRelease.await(5, TimeUnit.SECONDS))
                manifest.copy(fetchedAtMs = fetchedAt.incrementAndGet())
            }
        }
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext(),
            cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock<UnifiedHttpEngine> {
                on { activeTransport } doReturn "h2"
                on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
            },
            poTokenProviderOverride = mock(),
            extractorOverride = extractor,
            playerFactoryOverride = { player },
            startupTimeouts = StartupTimeouts(vodMs = 1_000L),
        )
        val scope = CoroutineScope(Dispatchers.Main.immediate)
        try {
            val start = SystemClock.uptimeMillis()
            val play = scope.launch { engine.playVideo(PlayVideoRequest("main", videoId)) }
            assertTrue(initialEntered.await(5, TimeUnit.SECONDS))
            advance(900)
            initialRelease.countDown()
            awaitMain { play.isCompleted }
            advance(1_000)
            assertTrue(refreshEntered.await(5, TimeUnit.SECONDS))
            advance(900)
            refreshRelease.countDown()
            awaitMain { engine.getTelemetry("main")["sourceAttemptId"] == 2 }

            checkRecovery(engine, player, checkNotNull(listener), scope, start)
        } finally {
            initialRelease.countDown()
            refreshRelease.countDown()
            scope.cancel()
            engine.releaseAll()
        }
    }

    @Test
    fun cancelClearsTheSessionBudget() {
        val watchdog = StartupWatchdog(Handler(Looper.getMainLooper()))
        var timeouts = 0
        fun arm(stage: Stage) = watchdog.arm(stage, 100) { timeouts++ }

        arm(Stage.EXTRACTION_PENDING)
        advance(90)
        arm(Stage.AWAITING_TIMELINE)
        advance(90)
        arm(Stage.AWAITING_TRACKS)
        advance(90)

        watchdog.cancel()
        arm(Stage.AWAITING_RECOVERY_CONFIRMATION)
        advance(99)
        assertEquals(0, timeouts)
        advance(1)
        assertEquals(1, timeouts)
        assertTrue(!watchdog.isSessionExpired)
    }

    @Test
    fun watchRoleCanExpandToLiveBudgetAcrossStageResets() {
        val watchdog = StartupWatchdog(Handler(Looper.getMainLooper()))
        var timeouts = 0
        watchdog.arm(Stage.EXTRACTION_PENDING, 100) { timeouts++ }
        advance(90)
        watchdog.resetStagePreservingSession()
        watchdog.arm(Stage.AWAITING_TIMELINE, 150) { timeouts++ }
        advance(140)
        watchdog.arm(Stage.AWAITING_TRACKS, 150) { timeouts++ }
        advance(140)
        watchdog.resetStagePreservingSession()
        watchdog.arm(Stage.AWAITING_RECOVERY_CONFIRMATION, 150) { timeouts++ }
        advance(79)
        assertEquals(0, timeouts)
        advance(1)
        assertEquals(1, timeouts)
        assertTrue(watchdog.isSessionExpired)
    }

    private fun awaitMain(condition: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (!condition() && System.nanoTime() < deadline) {
            mainLooper.idle()
            Thread.sleep(5)
        }
        assertTrue(condition())
    }

    private fun KtuberMedia3Engine.diagnostics(tag: String) =
        telemetry.getRecentDiagnosticEvents("main").filter { it["event"] == tag }

    private fun makeProgressiveManifest(videoId: String, url: String): EngineStreamManifest {
        val progressive = EngineStreamFormat(
            itag = 18,
            url = url,
            mimeType = "video/mp4",
            codecs = "avc1.42001E, mp4a.40.2",
            width = 640,
            height = 360,
            fps = 30,
            qualityLabel = "360p",
            bitrate = 500_000,
            averageBitrate = 500_000,
            contentLength = 1_000_000L,
            approxDurationMs = 30_000L,
            initRange = null,
            indexRange = null,
            audioTrack = null,
            isVideo = true,
            isAudio = true,
            isProgressive = true,
        )
        return EngineStreamManifest(
            videoId = videoId,
            title = "Progressive Test",
            durationMs = 30_000L,
            isLive = false,
            clientUsed = "ANDROID_20_10_38",
            userAgent = "ua",
            hlsManifestUrl = null,
            dashManifestUrl = null,
            serverAbrStreamingUrl = null,
            videoStreams = emptyList(),
            audioStreams = emptyList(),
            progressiveStreams = listOf(progressive),
            captionTracks = emptyList(),
            fetchedAtMs = 1_000L,
            expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 30L,
            protocol = "h3",
        )
    }
}
