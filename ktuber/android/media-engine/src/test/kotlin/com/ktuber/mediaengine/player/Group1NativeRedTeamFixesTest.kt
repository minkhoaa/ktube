package com.ktuber.mediaengine.player

import android.content.Context
import android.graphics.SurfaceTexture
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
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
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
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
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.IOException
import java.io.InterruptedIOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Group1NativeRedTeamFixesTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val flagshipSelector = HardwareCodecSelector(
        probe = {
            listOf(
                CodecCapabilityInfo("video/av01", "c2.qti.av1.decoder", false, true, true),
                CodecCapabilityInfo("video/x-vnd.on2.vp9", "c2.qti.vp9.decoder", false, true, true),
                CodecCapabilityInfo("video/avc", "c2.qti.avc.decoder", false, true, true),
            )
        },
        warmMedia3Cache = false,
    )

    private fun makeVideoFormat(
        itag: Int = 247,
        width: Int = 1280,
        height: Int = 720,
        bitrate: Int = 1_200_000,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&clen=4000000",
        mimeType = "video/webm",
        codecs = "vp9",
        width = width,
        height = height,
        fps = 30,
        qualityLabel = "${minOf(width, height)}p",
        bitrate = bitrate,
        averageBitrate = bitrate,
        contentLength = 4_000_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 739),
        indexRange = ByteRange(740, 1499),
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun makeAudioFormat(itag: Int = 140) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&clen=1500000",
        mimeType = "audio/mp4",
        codecs = "mp4a.40.2",
        width = null,
        height = null,
        fps = null,
        qualityLabel = null,
        bitrate = 128_000,
        averageBitrate = 128_000,
        contentLength = 1_500_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 631),
        indexRange = ByteRange(632, 1199),
        audioTrack = EngineAudioTrack("en.4", "English", "en", isDefault = true),
        isVideo = false,
        isAudio = true,
        isProgressive = false,
    )

    private fun makeManifest(
        videoId: String,
        videos: List<EngineStreamFormat> = listOf(makeVideoFormat()),
        audios: List<EngineStreamFormat> = listOf(makeAudioFormat()),
    ) = EngineStreamManifest(
        videoId = videoId,
        title = "Title $videoId",
        durationMs = 60_000L,
        isLive = false,
        clientUsed = "ANDROID_20_10_38",
        userAgent = "com.google.android.youtube/20.10.38",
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

    @Test
    fun `NAT-B1 cancelPendingShortsLoadAndReset clears prior Short and emits STATUS_IDLE with null videoId`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b1_reset")
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val short0 = makeManifest("shortNatB1_0", videos = listOf(makeVideoFormat(width = 720, height = 1280)))
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("shortNatB1_0", PlaybackRole.SHORTS)).thenReturn(short0)
        whenever(mockExtractor.getManifest("shortNatB1_0", PlaybackRole.SHORTS, false)).thenReturn(short0)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
        )
        val events = CopyOnWriteArrayList<Map<String, Any?>>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) {
                if (event["slot"] == KtuberMedia3Engine.SLOT_SHORTS && event["type"] == "state") {
                    events.add(event)
                }
            }
        })

        try {
            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_SHORTS, "shortNatB1_0", PlaybackRole.SHORTS, autoPlay = true))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            assertNotNull(player.currentMediaItem)

            events.clear()
            assertTrue(engine.cancelPendingShortsLoadAndReset())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertEquals("Previous Short S0 must be cleared from ExoPlayer", Player.STATE_IDLE, player.playbackState)
            assertNull("Previous Short S0 media item must be removed", player.currentMediaItem)
            assertNull("Snapshot must be null after reset", engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_SHORTS))
            assertFalse("resume(shorts) must return false after reset", engine.resume(KtuberMedia3Engine.SLOT_SHORTS))

            val idleEvent = events.lastOrNull { it["status"] == KtuberMedia3Engine.STATUS_IDLE }
            assertNotNull("Must emit authoritative STATUS_IDLE event", idleEvent)
            assertTrue("IDLE event must explicitly contain videoId key", idleEvent!!.containsKey("videoId"))
            assertNull("IDLE event must emit videoId = null", idleEvent["videoId"])
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B1 pause(shorts) while loading resets slot and emits STATUS_IDLE with null videoId`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b1_pause_loading")
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val fetchStarted = CountDownLatch(1)
        val manifestGate = CompletableDeferred<EngineStreamManifest>()
        val short1 = makeManifest("shortNatB1_1", videos = listOf(makeVideoFormat(width = 720, height = 1280)))
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("shortNatB1_1", PlaybackRole.SHORTS)).thenReturn(null)
        whenever(mockExtractor.getManifest("shortNatB1_1", PlaybackRole.SHORTS, false)).thenAnswer {
            fetchStarted.countDown()
            runBlocking { manifestGate.await() }
        }

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
        )
        val events = CopyOnWriteArrayList<Map<String, Any?>>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) {
                if (event["slot"] == KtuberMedia3Engine.SLOT_SHORTS && event["type"] == "state") {
                    events.add(event)
                }
            }
        })
        val scope = CoroutineScope(Dispatchers.Main.immediate)

        try {
            val playDone = AtomicBoolean(false)
            scope.launch {
                try {
                    engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_SHORTS, "shortNatB1_1", PlaybackRole.SHORTS, autoPlay = true))
                } finally {
                    playDone.set(true)
                }
            }
            assertTrue("Manifest fetch did not start", fetchStarted.await(3, TimeUnit.SECONDS))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertTrue(engine.pause(KtuberMedia3Engine.SLOT_SHORTS))
            manifestGate.complete(short1)

            val deadlineMs = System.currentTimeMillis() + 5_000L
            while (!playDone.get() && System.currentTimeMillis() < deadlineMs) {
                Shadows.shadowOf(Looper.getMainLooper()).idle()
                Thread.sleep(5L)
            }
            assertTrue("playVideo coroutine must finish after pause(shorts) and manifest completion", playDone.get())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertNull(engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_SHORTS))
            assertFalse(engine.resume(KtuberMedia3Engine.SLOT_SHORTS))
            val idleEvent = events.lastOrNull { it["status"] == KtuberMedia3Engine.STATUS_IDLE }
            assertNotNull("pause(shorts) during loading must emit STATUS_IDLE", idleEvent)
            assertNull("IDLE event must emit videoId = null", idleEvent!!["videoId"])
        } finally {
            manifestGate.complete(short1)
            scope.cancel()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B2 pauseWatchStandbyImmediate unblocks parked WatchStandbyUpstream and prevents promoting wiped holder`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b2_standby")
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val manifest = makeManifest("watchNatB2_A")
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("watchNatB2_A", PlaybackRole.WATCH)).thenReturn(manifest)
        whenever(mockExtractor.getManifest("watchNatB2_A", PlaybackRole.WATCH, false)).thenReturn(manifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { false },
            isFastMeteredOverride = { true },
        )
        val surface = Surface(SurfaceTexture(0))
        try {
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_WATCH_NEXT, surface, 301L)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertTrue(
                engine.prepareWatchStandby(
                    PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "watchNatB2_A", PlaybackRole.WATCH),
                    manifest,
                    alternate = false,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertEquals(KtuberMedia3Engine.SLOT_WATCH_NEXT, engine.watchStandbySlot("watchNatB2_A"))
            assertEquals(KtuberMedia3Engine.SLOT_WATCH_NEXT, engine.watchActivationSlot("watchNatB2_A"))

            engine.pauseWatchStandbyImmediate()
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertNull("Wiped standby must not remain discoverable via watchStandbySlot", engine.watchStandbySlot("watchNatB2_A"))
            assertNull("Wiped standby must not remain promotable via watchActivationSlot", engine.watchActivationSlot("watchNatB2_A"))

            var swapped = false
            val hit = engine.tryActivateWatch(
                PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "watchNatB2_A", PlaybackRole.WATCH, autoPlay = true),
            ) { swapped = true }
            assertNull("tryActivateWatch must reject holder wiped by pauseWatchStandbyImmediate", hit)
            assertFalse("Surface swap must not occur for wiped holder", swapped)
        } finally {
            engine.releaseAll()
            surface.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B2 pauseWatchStandbyImmediate discards WatchStandbyUpstream instead of parking`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b2_discard_gate")
        val openReached = CountDownLatch(1)
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn object : HttpDataSource.Factory {
                override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>) = this
                override fun createDataSource(): HttpDataSource = object : BaseDataSource(true), HttpDataSource {
                    override fun open(dataSpec: DataSpec): Long {
                        openReached.countDown()
                        return 1024L
                    }
                    override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                    override fun getUri(): Uri? = null
                    override fun close() = Unit
                    override fun setRequestProperty(name: String, value: String) = Unit
                    override fun clearRequestProperty(name: String) = Unit
                    override fun clearAllRequestProperties() = Unit
                    override fun getResponseCode(): Int = 200
                    override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
                }
            }
        }
        val manifest = makeManifest("watchNatB2_gate")
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("watchNatB2_gate", PlaybackRole.WATCH)).thenReturn(manifest)
        whenever(mockExtractor.getManifest("watchNatB2_gate", PlaybackRole.WATCH, false)).thenReturn(manifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { false },
            isFastMeteredOverride = { true },
        )
        val surface = Surface(SurfaceTexture(0))
        try {
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_WATCH_NEXT, surface, 302L)
            engine.prepareWatchStandby(
                PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "watchNatB2_gate", PlaybackRole.WATCH),
                manifest,
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val mainPlayer = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_WATCH_NEXT)
            assertNotNull(mainPlayer)
            engine.pauseWatchStandbyImmediate()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse(mainPlayer!!.playWhenReady)
            assertEquals(0f, mainPlayer.volume, 0.001f)
            assertNull(engine.watchStandbySlot("watchNatB2_gate"))
            assertNull(engine.retainedWatch(preferVietnameseAudio = true, qualityHeight = 0))
        } finally {
            engine.releaseAll()
            surface.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-B7 PreloadAbortHandle aborts blocked upstream immediately and blocks subsequent opens`() = runBlocking {
        val readEntered = CountDownLatch(1)
        val closeCalled = CountDownLatch(1)
        val aborted = AtomicBoolean(false)
        val openAttempts = AtomicInteger(0)

        val blockingFactory = DataSource.Factory {
            object : BaseDataSource(true) {
                override fun open(dataSpec: DataSpec): Long {
                    openAttempts.incrementAndGet()
                    return 1_000_000L
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    readEntered.countDown()
                    if (!closeCalled.await(5, TimeUnit.SECONDS)) {
                        return 1
                    }
                    throw InterruptedIOException("Socket aborted by close()")
                }

                override fun getUri(): Uri? = null

                override fun close() {
                    aborted.set(true)
                    closeCalled.countDown()
                }
            }
        }

        val handle = PreloadAbortHandle()
        val wrapped = handle.wrap(blockingFactory).createDataSource()
        val scope = CoroutineScope(Dispatchers.IO)
        try {
            val readTask = async(Dispatchers.IO) {
                wrapped.open(DataSpec(Uri.parse("https://example.com/video.webm")))
                try {
                    wrapped.read(ByteArray(1024), 0, 1024)
                    false
                } catch (_: InterruptedIOException) {
                    true
                }
            }

            assertTrue(readEntered.await(3, TimeUnit.SECONDS))
            val startNs = System.nanoTime()
            handle.abort(scope, synchronous = true)
            val threwInterrupted = withTimeout(500L) { readTask.await() }
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs)

            assertTrue("Blocked read must abort with InterruptedIOException", threwInterrupted)
            assertTrue("delegate.close() must have been called", aborted.get())
            assertTrue("Abort must unblock in << 500ms (took ${elapsedMs}ms)", elapsedMs < 500L)

            var openRejected = false
            try {
                wrapped.open(DataSpec(Uri.parse("https://example.com/video.webm")))
            } catch (_: InterruptedIOException) {
                openRejected = true
            }
            assertTrue("Aborted handle must reject subsequent open()", openRejected)
            assertEquals(1, openAttempts.get())
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `NAT-B7 prepareNextShort and playVideo(shorts) cancel active ShortsPreloadController generation`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b7_shorts_cancel")
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val shortA = makeManifest("shortNatB7_A", videos = listOf(makeVideoFormat(width = 720, height = 1280)))
        val shortB = makeManifest("shortNatB7_B", videos = listOf(makeVideoFormat(width = 720, height = 1280)))
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("shortNatB7_A", PlaybackRole.SHORTS)).thenReturn(shortA)
        whenever(mockExtractor.getManifest("shortNatB7_A", PlaybackRole.SHORTS, false)).thenReturn(shortA)
        whenever(mockExtractor.getCachedManifest("shortNatB7_B", PlaybackRole.SHORTS)).thenReturn(shortB)
        whenever(mockExtractor.getManifest("shortNatB7_B", PlaybackRole.SHORTS, false)).thenReturn(shortB)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
        )
        try {
            val gen0 = engine.shortsPreloadController.currentGeneration()
            engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortNatB7_A"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val gen1 = engine.shortsPreloadController.currentGeneration()
            assertTrue("prepareNextShort must cancel active ShortsPreloadController preloads", gen1 > gen0)

            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_SHORTS, "shortNatB7_B", PlaybackRole.SHORTS, autoPlay = false))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val gen2 = engine.shortsPreloadController.currentGeneration()
            assertTrue("playVideo(SLOT_SHORTS) must cancel active ShortsPreloadController preloads", gen2 > gen1)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }
}
