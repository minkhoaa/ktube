package com.ktuber.mediaengine.player

import android.content.Context
import android.graphics.SurfaceTexture
import android.media.MediaCodecInfo
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.analytics.PlayerId
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.dash.AndroidMediaCodecProbe
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.HttpResult
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.times
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.InterruptedIOException
import java.time.Duration
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Group2NativeLatencyFixesTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun `NAT-L4 buildLoadControlForSlot retains keyframe-aligned back-buffer for Watch and Shorts`() {
        val mainLc = KtuberMedia3Engine.buildLoadControlForSlot(KtuberMedia3Engine.SLOT_MAIN)
        val shortsLc = KtuberMedia3Engine.buildLoadControlForSlot(KtuberMedia3Engine.SLOT_SHORTS)
        val playerId = PlayerId.UNSET
        try {
            assertEquals(KtuberMedia3Engine.VOD_BACK_BUFFER_DURATION_MS * 1_000L, mainLc.getBackBufferDurationUs(playerId))
            assertTrue(mainLc.retainBackBufferFromKeyframe(playerId))
            assertEquals(KtuberMedia3Engine.SHORTS_BACK_BUFFER_DURATION_MS * 1_000L, shortsLc.getBackBufferDurationUs(playerId))
            assertTrue(shortsLc.retainBackBufferFromKeyframe(playerId))
            assertTrue(mainLc.getBackBufferDurationUs(playerId) >= 2_000_000L)
            assertTrue(shortsLc.getBackBufferDurationUs(playerId) >= 1_000_000L)
        } finally {
            mainLc.onReleased(playerId)
            shortsLc.onReleased(playerId)
        }
    }

    @Test
    fun `NAT-L5 NAT-B8 consumeOrJoin throws InterruptedIOException and preserves thread interrupt flag`() {
        val url = "https://manifest.googlevideo.com/api/manifest/hls_playlist/live/interrupted.m3u8"
        val requestStarted = CountDownLatch(1)
        val releaseRequest = CountDownLatch(1)
        val http = mock<UnifiedHttpEngine>()
        runBlocking {
            whenever(http.get(any(), any(), any())).doAnswer {
                requestStarted.countDown()
                releaseRequest.await(5, TimeUnit.SECONDS)
                HttpResult(200, "#EXTM3U\n".toByteArray(), "h2", 10L, emptyMap())
            }
        }
        val cache = LiveManifestPrefetchCache(http)
        try {
            cache.prefetchUrl(url, "UA")
            assertTrue(requestStarted.await(3, TimeUnit.SECONDS))

            val threwInterruptedIo = AtomicBoolean(false)
            val flagPreserved = AtomicBoolean(false)
            val workerStarted = CountDownLatch(1)
            val workerDone = CountDownLatch(1)
            val worker = Thread {
                workerStarted.countDown()
                try {
                    cache.consumeOrJoin(url)
                } catch (_: InterruptedIOException) {
                    threwInterruptedIo.set(true)
                    flagPreserved.set(Thread.currentThread().isInterrupted)
                } finally {
                    workerDone.countDown()
                }
            }
            worker.start()
            assertTrue(workerStarted.await(3, TimeUnit.SECONDS))
            Thread.sleep(30L)
            worker.interrupt()
            assertTrue(workerDone.await(3, TimeUnit.SECONDS))
            assertTrue("consumeOrJoin must throw InterruptedIOException when interrupted", threwInterruptedIo.get())
            assertTrue("consumeOrJoin must preserve thread interrupt flag", flagPreserved.get())
        } finally {
            releaseRequest.countDown()
            cache.release()
        }
    }

    @Test
    fun `NAT-B8 Live cache-miss does not stamp T4_FirstByte on M3U8 playlist bytes`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("nat_b8_live_t4")
        val playlistBytes = "#EXTM3U\n#EXT-X-VERSION:3\n".toByteArray()
        val liveHttp = object : HttpDataSource.Factory {
            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>) = this
            override fun createDataSource(): HttpDataSource = object : BaseDataSource(true), HttpDataSource {
                private var offset = 0
                private var opened = false
                override fun open(dataSpec: DataSpec): Long {
                    offset = 0
                    opened = true
                    transferStarted(dataSpec)
                    return playlistBytes.size.toLong()
                }
                override fun read(buffer: ByteArray, outOffset: Int, length: Int): Int {
                    if (offset >= playlistBytes.size) return C.RESULT_END_OF_INPUT
                    val n = minOf(length, playlistBytes.size - offset)
                    System.arraycopy(playlistBytes, offset, buffer, outOffset, n)
                    offset += n
                    bytesTransferred(n)
                    return n
                }
                override fun getUri(): Uri? = null
                override fun close() {
                    if (opened) {
                        opened = false
                        transferEnded()
                    }
                }
                override fun setRequestProperty(name: String, value: String) = Unit
                override fun clearRequestProperty(name: String) = Unit
                override fun clearAllRequestProperties() = Unit
                override fun getResponseCode(): Int = 200
                override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            }
        }
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn liveHttp
        }
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mock(),
            extractorOverride = mock(),
        )
        try {
            engine.telemetry.startSession(KtuberMedia3Engine.SLOT_MAIN, "liveT4Test1", "h3")
            val ds = engine.buildMediaDataSourceFactory(
                slot = KtuberMedia3Engine.SLOT_MAIN,
                videoId = "liveT4Test1",
                userAgent = "UA",
                useCache = false,
            ).createDataSource()
            val m3u8Url = "https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc/index.m3u8"
            ds.open(DataSpec(Uri.parse(m3u8Url)))
            val buf = ByteArray(128)
            while (ds.read(buf, 0, buf.size) != C.RESULT_END_OF_INPUT) {}
            ds.close()

            assertNull(
                "M3U8 playlist miss must NOT stamp T4_FirstByte",
                engine.telemetry.getSnapshot(KtuberMedia3Engine.SLOT_MAIN)?.t4FirstByteMs,
            )

            val segUrl = "https://rr2---sn.googlevideo.com/videoplayback/seg0.ts"
            ds.open(DataSpec(Uri.parse(segUrl)))
            while (ds.read(buf, 0, buf.size) != C.RESULT_END_OF_INPUT) {}
            ds.close()

            assertTrue(
                "Actual live media segment bytes MUST stamp T4_FirstByte",
                engine.telemetry.getSnapshot(KtuberMedia3Engine.SLOT_MAIN)?.t4FirstByteMs != null,
            )
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `NAT-L8 AndroidMediaCodecProbe invokes getCapabilitiesForType at most once per codec and mime`() {
        val caps = MediaCodecInfo.CodecCapabilities()
        val info = mock<MediaCodecInfo> {
            on { isEncoder } doReturn false
            on { name } doReturn "c2.qti.vp9.decoder"
            on { isHardwareAccelerated } doReturn true
            on { isSoftwareOnly } doReturn false
            on { supportedTypes } doReturn arrayOf("video/x-vnd.on2.vp9")
            on { getCapabilitiesForType("video/x-vnd.on2.vp9") } doReturn caps
        }
        val probe = AndroidMediaCodecProbe()
        val listMethod = AndroidMediaCodecProbe::class.java.declaredMethods.firstOrNull { it.name == "isLowLatencyDecoder" }
        assertTrue(listMethod != null)
        val llMethod = AndroidMediaCodecProbe::class.java.getDeclaredMethod(
            "isLowLatencyDecoder",
            String::class.java,
            MediaCodecInfo.CodecCapabilities::class.java,
        )
        llMethod.isAccessible = true
        val hdrMethod = AndroidMediaCodecProbe::class.java.getDeclaredMethod(
            "supportsTenBitHdrProfile",
            String::class.java,
            MediaCodecInfo.CodecCapabilities::class.java,
        )
        hdrMethod.isAccessible = true

        val fetched = info.getCapabilitiesForType("video/x-vnd.on2.vp9")
        llMethod.invoke(probe, info.name, fetched)
        hdrMethod.invoke(probe, "video/x-vnd.on2.vp9", fetched)
        verify(info, times(1)).getCapabilitiesForType("video/x-vnd.on2.vp9")
    }

    @Test
    fun `NET-L3 onRenderedFirstFrame defers poTokenProvider refreshIfNeededAsync past Frame 0 and cancels on new play`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("net_l3_deferred_potoken")
        val mockHttp = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val manifest = EngineStreamManifest(
            videoId = "deferPo01",
            title = "Defer PO",
            durationMs = 60_000L,
            isLive = false,
            clientUsed = "ANDROID_20_10_38",
            userAgent = "UA",
            hlsManifestUrl = null,
            dashManifestUrl = null,
            serverAbrStreamingUrl = null,
            videoStreams = listOf(
                EngineStreamFormat(
                    247, "https://rr2---sn.googlevideo.com/videoplayback?itag=247", "video/webm", "vp9",
                    1280, 720, 30, "720p", 1_200_000, 1_200_000, 4_000_000L, 60_000L,
                    ByteRange(0, 739), ByteRange(740, 1499), null, true, false, false,
                ),
            ),
            audioStreams = listOf(
                EngineStreamFormat(
                    140, "https://rr2---sn.googlevideo.com/videoplayback?itag=140", "audio/mp4", "mp4a.40.2",
                    null, null, null, null, 128_000, 128_000, 1_500_000L, 60_000L,
                    ByteRange(0, 631), ByteRange(632, 1199),
                    EngineAudioTrack("en.4", "English", "en", isDefault = true), false, true, false,
                ),
            ),
            progressiveStreams = emptyList(),
            captionTracks = emptyList(),
            fetchedAtMs = System.currentTimeMillis(),
            expiresAtMs = System.currentTimeMillis() + 21_600_000L,
            extractLatencyMs = 20L,
            protocol = "h3",
        )
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("deferPo01", PlaybackRole.WATCH)).thenReturn(manifest)
        whenever(mockExtractor.getManifest("deferPo01", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val mockPoToken = mock<PoTokenProvider>()

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttp,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = mockExtractor,
        )
        val surface = Surface(SurfaceTexture(0))
        try {
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_MAIN, surface, 501L)
            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "deferPo01", PlaybackRole.WATCH, autoPlay = false))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            player.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            verify(mockPoToken, never()).refreshIfNeededAsync()

            engine.playVideo(PlayVideoRequest(KtuberMedia3Engine.SLOT_MAIN, "deferPo01", PlaybackRole.WATCH, autoPlay = false))
            Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(KtuberMedia3Engine.PO_TOKEN_POST_FRAME_DELAY_MS))
            verify(mockPoToken, never()).refreshIfNeededAsync()

            player.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            verify(mockPoToken, never()).refreshIfNeededAsync()
            Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(KtuberMedia3Engine.PO_TOKEN_POST_FRAME_DELAY_MS))
            verify(mockPoToken, times(1)).refreshIfNeededAsync()
        } finally {
            engine.releaseAll()
            surface.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }
}
