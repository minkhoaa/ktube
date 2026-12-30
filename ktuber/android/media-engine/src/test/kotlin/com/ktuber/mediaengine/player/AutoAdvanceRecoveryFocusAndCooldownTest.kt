package com.ktuber.mediaengine.player

import android.content.Context
import android.net.Uri
import android.os.Looper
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
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MediaSource
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.InnerTubeParser
import com.ktuber.mediaengine.extractor.ManifestCache
import com.ktuber.mediaengine.extractor.ParsePlayerResult
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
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
import org.mockito.kotlin.inOrder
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
class AutoAdvanceRecoveryFocusAndCooldownTest {
    @get:Rule val temp = TemporaryFolder()

    private val extractor = mock<InnerTubeExtractor>()
    private val player = mock<ExoPlayer>()
    private lateinit var engine: KtuberMedia3Engine
    private var playIntent = false
    private var playbackState = Player.STATE_IDLE
    private var positionMs = 59_000L
    private var currentError: ExoPlaybackException? = null
    private var currentTimeline: Timeline = Timeline.EMPTY
    private var blockRefresh = false
    private val refreshEntered = CountDownLatch(1)
    private val releaseRefresh = CountDownLatch(1)

    @Before
    fun setUp() {
        val item = MediaItem.Builder().setMediaId("vid2").build()
        currentTimeline = sourceTimeline(item, durationUs = 773_000_000L)
        whenever(player.currentMediaItem).thenReturn(item)
        whenever(player.currentMediaItemIndex).thenReturn(0)
        whenever(player.currentTimeline).thenAnswer { currentTimeline }
        whenever(player.currentTracks).thenReturn(Tracks.EMPTY)
        whenever(player.trackSelectionParameters).thenReturn(TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT)
        whenever(player.videoSize).thenReturn(VideoSize.UNKNOWN)
        whenever(player.currentPosition).thenAnswer { positionMs }
        whenever(player.bufferedPosition).thenAnswer { positionMs + 34_000L }
        whenever(player.playbackState).thenAnswer { playbackState }
        whenever(player.playerError).thenAnswer { currentError }
        whenever(player.playWhenReady).thenAnswer { playIntent }
        doAnswer { playIntent = it.getArgument(0); null }.whenever(player).playWhenReady = any()
        doAnswer { playIntent = false; null }.whenever(player).pause()
        doAnswer {
            if (playbackState == Player.STATE_IDLE) {
                playbackState = Player.STATE_BUFFERING
            }
            null
        }.whenever(player).prepare()

        val http = mock<UnifiedHttpEngine>()
        whenever(http.activeTransport).thenReturn("h2")
        whenever(http.getMedia3DataSourceFactory(any())).thenReturn(DefaultHttpDataSource.Factory())
        engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext(),
            cacheDir = temp.newFolder(),
            httpEngineOverride = http,
            poTokenProviderOverride = mock(),
            extractorOverride = extractor,
            playerFactoryOverride = { player },
        )
    }

    @After
    fun tearDown() {
        releaseRefresh.countDown()
        engine.releaseAll()
    }

    private fun vodManifest(
        clientUsed: String,
        visitorData: String? = null,
        fetchedAtMs: Long = 1_000L,
        videoId: String = "vid2",
        expiresAtMs: Long? = null,
    ): EngineStreamManifest {
        val parsed = (InnerTubeParser.parsePlayerResponse(
            videoId,
            """{
                "playabilityStatus":{"status":"OK"},
                "videoDetails":{"isLive":false,"lengthSeconds":"773"},
                "streamingData":{
                    "hlsManifestUrl":"https://example.com/master.m3u8",
                    "adaptiveFormats":[
                        {"itag":134,"mimeType":"video/mp4; codecs=avc1.4d401e","url":"https://example.com/v","height":360,"width":640,
                            "initRange":{"start":0,"end":200},"indexRange":{"start":201,"end":800}},
                        {"itag":140,"mimeType":"audio/mp4; codecs=mp4a.40.2","url":"https://example.com/a",
                            "initRange":{"start":0,"end":200},"indexRange":{"start":201,"end":800}}
                    ]
                }
            }""",
            clientUsed,
            "ua",
            "h2",
            0L,
        ) as ParsePlayerResult.Success).manifest
        return parsed.copy(
            visitorDataUsed = visitorData,
            fetchedAtMs = fetchedAtMs,
            expiresAtMs = expiresAtMs ?: parsed.expiresAtMs,
        )
    }

    private fun http403Error(): ExoPlaybackException {
        val cause = HttpDataSource.InvalidResponseCodeException(
            403,
            "Forbidden",
            null,
            emptyMap(),
            DataSpec(Uri.parse("https://example.com/v")),
            ByteArray(0),
        )
        return ExoPlaybackException.createForSource(cause, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)
    }

    private fun latestListener(): Player.Listener {
        val captor = argumentCaptor<Player.Listener>()
        verify(player, atLeastOnce()).addListener(captor.capture())
        return captor.lastValue
    }

    private fun awaitAttempt(attempt: Int) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
        while (System.nanoTime() < deadline && engine.getTelemetry("main")["sourceAttemptId"] != attempt) {
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        assertEquals(attempt, engine.getTelemetry("main")["sourceAttemptId"])
    }

    @Test
    fun http403RecoveryInIdleStatePreparesWithoutRedundantPlayWhenReadySetter() = runBlocking {
        val visionOs = vodManifest("VISIONOS_1_02", visitorData = "CgtWaXNpdG9yUmVqZWN0ZWQ=", fetchedAtMs = 1_000L)
        val iosProducer = vodManifest("IOS_PRODUCER_0_147_945", fetchedAtMs = 2_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)
        whenever(
            extractor.getManifestPreferringAlternateClients(
                eq("vid2"),
                eq(PlaybackRole.WATCH),
                eq(true),
                eq(setOf("VISIONOS_1_02")),
                any(),
            ),
        ).thenReturn(iosProducer)

        val statesOnPlayWhenReadyWrite = mutableListOf<Pair<Boolean, Int>>()
        doAnswer {
            val next = it.getArgument<Boolean>(0)
            statesOnPlayWhenReadyWrite += next to playbackState
            playIntent = next
            null
        }.whenever(player).playWhenReady = any()

        engine.playVideo(PlayVideoRequest("main", "vid2"))
        assertTrue(playIntent)
        statesOnPlayWhenReadyWrite.clear()

        playbackState = Player.STATE_IDLE
        val error = http403Error()
        currentError = error
        latestListener().onPlayerError(error)
        awaitAttempt(2)

        assertTrue(
            "Recovery must never write playWhenReady while STATE_IDLE (saw $statesOnPlayWhenReadyWrite)",
            statesOnPlayWhenReadyWrite.none { (_, state) -> state == Player.STATE_IDLE },
        )
        assertTrue(playIntent)
        verify(player).setMediaSource(any<MediaSource>(), eq(59_000L))
        verify(extractor).recordClientMediaRejection("VISIONOS_1_02", "CgtWaXNpdG9yUmVqZWN0ZWQ=")
    }

    @Test
    fun http403RecoveryResumedFromPausedPreparesBeforeEnablingPlayWhenReady() = runBlocking {
        blockRefresh = true
        val visionOs = vodManifest("VISIONOS_1_02", fetchedAtMs = 1_000L)
        val iosProducer = vodManifest("IOS_PRODUCER_0_147_945", fetchedAtMs = 2_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)
        whenever(
            extractor.getManifestPreferringAlternateClients(
                eq("vid2"),
                eq(PlaybackRole.WATCH),
                eq(true),
                any(),
                any(),
            ),
        ).thenAnswer {
            if (blockRefresh) {
                refreshEntered.countDown()
                check(releaseRefresh.await(5, TimeUnit.SECONDS))
            }
            iosProducer
        }

        engine.playVideo(PlayVideoRequest("main", "vid2", autoPlay = false))
        assertFalse(playIntent)

        val statesOnPlayWhenReadyTrue = mutableListOf<Int>()
        doAnswer {
            val next = it.getArgument<Boolean>(0)
            if (next) statesOnPlayWhenReadyTrue += playbackState
            playIntent = next
            null
        }.whenever(player).playWhenReady = any()

        playbackState = Player.STATE_IDLE
        latestListener().onPlayerError(http403Error())
        assertTrue(refreshEntered.await(3, TimeUnit.SECONDS))
        assertTrue(engine.resume("main"))
        releaseRefresh.countDown()
        awaitAttempt(2)

        assertEquals(listOf(Player.STATE_BUFFERING), statesOnPlayWhenReadyTrue)
        assertTrue(playIntent)
    }

    @Test
    fun http403RecoveryPausedDuringRefreshClearsPlayWhenReadyBeforePrepare() = runBlocking {
        blockRefresh = true
        val visionOs = vodManifest("VISIONOS_1_02", fetchedAtMs = 1_000L)
        val iosProducer = vodManifest("IOS_PRODUCER_0_147_945", fetchedAtMs = 2_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)
        whenever(
            extractor.getManifestPreferringAlternateClients(
                eq("vid2"),
                eq(PlaybackRole.WATCH),
                eq(true),
                any(),
                any(),
            ),
        ).thenAnswer {
            refreshEntered.countDown()
            check(releaseRefresh.await(5, TimeUnit.SECONDS))
            iosProducer
        }

        engine.playVideo(PlayVideoRequest("main", "vid2", autoPlay = true))
        playbackState = Player.STATE_IDLE
        latestListener().onPlayerError(http403Error())
        assertTrue(refreshEntered.await(3, TimeUnit.SECONDS))
        assertTrue(engine.pause("main"))
        releaseRefresh.countDown()
        awaitAttempt(2)

        val order = inOrder(player)
        order.verify(player).pause()
        order.verify(player).prepare()
        assertFalse(playIntent)
    }

    @Test
    fun playVideoPreparesBeforeEnablingPlayWhenReadyOnColdIdleStart() = runBlocking {
        val visionOs = vodManifest("VISIONOS_1_02", fetchedAtMs = 1_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)

        val events = mutableListOf<String>()
        doAnswer {
            val next = it.getArgument<Boolean>(0)
            events += "setPlayWhenReady($next,state=$playbackState)"
            playIntent = next
            null
        }.whenever(player).playWhenReady = any()
        doAnswer {
            events += "prepare(state=$playbackState)"
            if (playbackState == Player.STATE_IDLE) playbackState = Player.STATE_BUFFERING
            null
        }.whenever(player).prepare()

        engine.playVideo(PlayVideoRequest("main", "vid2", autoPlay = true))

        assertEquals(
            listOf("prepare(state=${Player.STATE_IDLE})", "setPlayWhenReady(true,state=${Player.STATE_BUFFERING})"),
            events,
        )
    }

    @Test
    fun foregroundDetachedSurfaceDoesNotConfirmRecoveryWhileAuthorizedBackgroundDoes() = runBlocking {
        val visionOs = vodManifest("VISIONOS_1_02", fetchedAtMs = 1_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)

        engine.setWatchForeground(true)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        engine.playVideo(PlayVideoRequest("main", "vid2"))
        playbackState = Player.STATE_READY
        whenever(player.isPlaying).thenReturn(true)
        latestListener().onIsPlayingChanged(true)
        assertEquals(false, engine.getSlotSnapshot("main")?.get("startupConfirmed"))

        engine.setWatchForeground(false)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(true, engine.getSlotSnapshot("main")?.get("startupConfirmed"))
    }

    @Test
    fun foregroundRetentionPhaseCoversAutoAdvanceAndRecoverable403ButClearsOnPauseStopOrDisabled() = runBlocking {
        val visionOs = vodManifest("VISIONOS_1_02", fetchedAtMs = 1_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)

        engine.playVideo(PlayVideoRequest("main", "vid2"))
        playbackState = Player.STATE_ENDED
        assertEquals(
            KtuberMedia3Engine.ForegroundRetentionPhase.AUTO_ADVANCE,
            engine.foregroundRetentionPhase("main"),
        )

        playbackState = Player.STATE_IDLE
        currentError = http403Error()
        assertEquals(
            KtuberMedia3Engine.ForegroundRetentionPhase.RECOVERY_OR_PREPARING,
            engine.foregroundRetentionPhase("main"),
        )

        engine.pause("main")
        assertEquals(
            KtuberMedia3Engine.ForegroundRetentionPhase.NONE,
            engine.foregroundRetentionPhase("main"),
        )

        playIntent = true
        playbackState = Player.STATE_ENDED
        engine.setBackgroundPlaybackEnabled(false)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(
            KtuberMedia3Engine.ForegroundRetentionPhase.NONE,
            engine.foregroundRetentionPhase("main"),
        )
    }

    @Test
    fun rejectedSeekDoesNotEraseRecoveryResumePositionHighWaterMark() = runBlocking {
        val visionOs = vodManifest("VISIONOS_1_02", fetchedAtMs = 1_000L)
        val iosProducer = vodManifest("IOS_PRODUCER_0_147_945", fetchedAtMs = 2_000L)
        val android = vodManifest("ANDROID_20_10_38", fetchedAtMs = 3_000L)
        whenever(extractor.getManifest("vid2", PlaybackRole.WATCH, false)).thenReturn(visionOs)
        whenever(
            extractor.getManifestPreferringAlternateClients(
                eq("vid2"),
                eq(PlaybackRole.WATCH),
                eq(true),
                eq(setOf("VISIONOS_1_02")),
                any(),
            ),
        ).thenReturn(iosProducer)
        whenever(
            extractor.getManifestPreferringAlternateClients(
                eq("vid2"),
                eq(PlaybackRole.WATCH),
                eq(true),
                eq(setOf("VISIONOS_1_02", "IOS_PRODUCER_0_147_945")),
                any(),
            ),
        ).thenReturn(android)

        engine.playVideo(PlayVideoRequest("main", "vid2"))
        playbackState = Player.STATE_IDLE
        latestListener().onPlayerError(http403Error())
        awaitAttempt(2)

        currentTimeline = Timeline.EMPTY
        assertFalse(engine.seekTo("main", 10_000L))
        positionMs = 0L
        currentTimeline = sourceTimeline(MediaItem.Builder().setMediaId("vid2").build(), durationUs = 773_000_000L)
        latestListener().onPlayerError(http403Error())
        awaitAttempt(3)

        val positions = argumentCaptor<Long>()
        verify(player, atLeastOnce()).setMediaSource(any<MediaSource>(), positions.capture())
        assertEquals(listOf(59_000L, 59_000L), positions.allValues)
    }

    @Test
    fun manifestCacheInvalidateClientFencesInFlightFetchFromRepublishingOrReturning() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val entered = CompletableDeferred<Unit>()
        val releaseFirst = CompletableDeferred<Unit>()
        val attempts = AtomicInteger(0)
        try {
            val pending = async {
                cache.getOrFetch("race_vid", PlaybackRole.WATCH, false, scope) {
                    if (attempts.incrementAndGet() == 1) {
                        entered.complete(Unit)
                        releaseFirst.await()
                        vodManifest("VISIONOS_1_02", videoId = "race_vid", expiresAtMs = now + 600_000L)
                    } else {
                        vodManifest("IOS_PRODUCER_0_147_945", videoId = "race_vid", expiresAtMs = now + 600_000L)
                    }
                }
            }
            entered.await()
            cache.invalidateClient("VISIONOS_1_02")
            releaseFirst.complete(Unit)

            val manifest = pending.await()
            assertEquals("IOS_PRODUCER_0_147_945", manifest.clientUsed)
            assertEquals(2, attempts.get())
            assertEquals("IOS_PRODUCER_0_147_945", cache.get("race_vid", PlaybackRole.WATCH)?.clientUsed)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun clientRejectionCooldownPreservesCooldownAcrossVisitorDataInvalidationAndSkipsZeroWaitPromotion() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        context.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences("ktuber_innertube_client_config", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences("ktuber_player_backoff", Context.MODE_PRIVATE).edit().clear().commit()
        val server = MockWebServer()
        server.start()
        val http = UnifiedHttpEngine(
            context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        val poToken = PoTokenProvider(context, http)
        val realExtractor = InnerTubeExtractor(context, http, poToken)
        val monotonicNow = AtomicLong(1_000L)
        realExtractor.clockMs = { monotonicNow.get() }
        realExtractor.playerEndpointUrl = server.url("/youtubei/v1/player").toString()
        try {
            val rejectedVd = "CgtWaXNpdG9yUmVqZWN0ZWQxMjM="
            poToken.seedVisitorDataForTest(rejectedVd)
            val revBefore = realExtractor.currentContextRevision()

            realExtractor.recordClientMediaRejection("VISIONOS_1_02", rejectedVd)
            assertTrue(realExtractor.currentContextRevision() > revBefore)
            assertNull(poToken.getCachedVisitorDataNonBlocking())

            poToken.seedVisitorDataForTest("CgtGcmVzaFZpc2l0b3JEYXRhNDU2")
            server.enqueue(MockResponse().setResponseCode(200).setBody(playerResponseBody("vid_after_reject")))
            val first = realExtractor.getManifest("vid_after_reject", PlaybackRole.WATCH)
            assertEquals("IOS_PRODUCER_0_147_945", first.clientUsed)

            realExtractor.recordClientMediaRejection("IOS_PRODUCER_0_147_945", null)
            poToken.invalidateRejectedVisitorData("CgtGcmVzaFZpc2l0b3JEYXRhNDU2")
            server.enqueue(MockResponse().setResponseCode(200).setBody(playerResponseBody("vid_no_vd")))
            val second = realExtractor.getManifest("vid_no_vd", PlaybackRole.WATCH)
            assertEquals("ANDROID_20_10_38", second.clientUsed)

            monotonicNow.addAndGet(InnerTubeExtractor.CLIENT_MEDIA_REJECTION_COOLDOWN_MS + 1L)
            poToken.seedVisitorDataForTest("CgtGcmVzaFZpc2l0b3JEYXRhNzg5")
            server.enqueue(MockResponse().setResponseCode(200).setBody(playerResponseBody("vid_recovered")))
            val third = realExtractor.getManifest("vid_recovered", PlaybackRole.WATCH)
            assertEquals("VISIONOS_1_02", third.clientUsed)
        } finally {
            realExtractor.release()
            poToken.release()
            http.close()
            server.shutdown()
        }
    }

    @Test
    fun poTokenInvalidateRejectedVisitorDataClearsMatchingVisitorOnly() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        context.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit().clear().commit()
        val http = UnifiedHttpEngine(
            context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        val poToken = PoTokenProvider(context, http)
        var callbackCount = 0
        poToken.onRejectedVisitorDataInvalidated = { callbackCount++ }
        try {
            poToken.seedVisitorDataForTest("CgtCb2d1c1Zpc2l0b3IxMjM=")
            poToken.invalidateRejectedVisitorData("CgtPdGhlclZpc2l0b3I0NTY=")
            assertEquals(0, callbackCount)
            assertNotNull(poToken.getCachedVisitorDataNonBlocking())

            poToken.invalidateRejectedVisitorData("CgtCb2d1c1Zpc2l0b3IxMjM=")
            assertEquals(1, callbackCount)
            assertNull(poToken.getCachedVisitorDataNonBlocking())
        } finally {
            poToken.release()
            http.close()
        }
    }

    private fun playerResponseBody(videoId: String) = """{
        "playabilityStatus":{"status":"OK"},
        "videoDetails":{"videoId":"$videoId","title":"T","author":"A","lengthSeconds":"773","isLiveContent":false},
        "streamingData":{
            "expiresInSeconds":"21540",
            "adaptiveFormats":[
                {"itag":134,"mimeType":"video/mp4; codecs=\"avc1.4d401e\"","url":"https://rr1.googlevideo.com/videoplayback?id=$videoId&itag=134","width":640,"height":360,"bitrate":500000,"contentLength":"10000000","initRange":{"start":"0","end":"200"},"indexRange":{"start":"201","end":"800"}},
                {"itag":140,"mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","url":"https://rr1.googlevideo.com/videoplayback?id=$videoId&itag=140","bitrate":128000,"contentLength":"5000000","initRange":{"start":"0","end":"200"},"indexRange":{"start":"201","end":"800"}}
            ]
        }
    }"""
}
