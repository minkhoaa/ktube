package com.ktuber.mediaengine.player

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackGroup
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.dash.CodecCapabilityInfo
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineCaptionTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenBundle
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetworkCapabilities
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Wave4SmartPrefetchAndShortsPoolTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val flagshipSelector = HardwareCodecSelector(
        probe = {
            listOf(
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.qti.av1.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_VP9, "c2.qti.vp9.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_H264, "c2.qti.avc.decoder.low_latency", false, true, true),
            )
        },
        warmMedia3Cache = false,
    )

    private val flagshipProfile = HardwareCodecProfile(
        hwAv1 = true,
        hwAv1LowLatency = true,
        hwVp9 = true,
        hwVp9LowLatency = true,
        hwAvc = true,
        hwAvcLowLatency = true,
    )

    private class FakeRangeHttpDataSource(
        private val mediaBytesByItag: Map<Int, ByteArray>,
        private val recordedUris: MutableList<String>,
        private val onOpen: (String) -> Unit = {},
        private val resolveUri: (Uri) -> Uri = { it },
        private val beforeRead: (Uri, Int) -> Unit = { _, _ -> },
        private val maxReadBytes: Int = Int.MAX_VALUE,
    ) : BaseDataSource(/* isNetwork = */ true), HttpDataSource {
        private var openedUri: Uri? = null
        private var activeBytes: ByteArray = ByteArray(0)
        private var readPos: Int = 0
        private var endExclusive: Int = 0

        override fun open(dataSpec: DataSpec): Long {
            val uriStr = dataSpec.uri.toString()
            recordedUris.add(uriStr)
            onOpen(uriStr)
            val itag = Regex("[?&]itag=(\\d+)").find(uriStr)?.groupValues?.get(1)?.toIntOrNull()
                ?: throw IOException("Missing itag in $uriStr")
            val payload = mediaBytesByItag[itag]
                ?: throw IOException("No fake bytes registered for itag=$itag")
            val rangeMatch = Regex("[?&]range=(\\d+)-(\\d+)").find(uriStr)
            val start = rangeMatch?.groupValues?.get(1)?.toInt() ?: dataSpec.position.toInt()
            val endInc = rangeMatch?.groupValues?.get(2)?.toInt() ?: (payload.size - 1)
            activeBytes = payload
            readPos = start.coerceAtMost(payload.size)
            endExclusive = minOf(endInc + 1, payload.size)
            openedUri = resolveUri(dataSpec.uri)
            transferStarted(dataSpec)
            return (endExclusive - readPos).toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val rem = endExclusive - readPos
            if (rem <= 0) return C.RESULT_END_OF_INPUT
            beforeRead(checkNotNull(openedUri), readPos)
            val n = minOf(length, rem, maxReadBytes)
            System.arraycopy(activeBytes, readPos, buffer, offset, n)
            readPos += n
            bytesTransferred(n)
            return n
        }

        override fun getUri(): Uri? = openedUri

        override fun close() {
            if (openedUri != null) {
                openedUri = null
                transferEnded()
            }
        }

        override fun setRequestProperty(name: String, value: String) = Unit
        override fun clearRequestProperty(name: String) = Unit
        override fun clearAllRequestProperties() = Unit
        override fun getResponseCode(): Int = 200
        override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
    }

    // =========================================================================
    // 1. Watch Viewport-Idle Smart Prefetch (Wi-Fi vs Metered, Cap 2, Cache Key, Generation Cancel)
    // =========================================================================

    @Test
    fun `WatchPreloadController isUnmeteredWifi strictly requires TRANSPORT_WIFI and NET_CAPABILITY_NOT_METERED`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val shadowCm = Shadows.shadowOf(cm)
        val activeNetwork = cm.activeNetwork!!

        // 1. Unmetered Wi-Fi -> true
        val unmeteredWifiCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(unmeteredWifiCaps).addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        Shadows.shadowOf(unmeteredWifiCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        shadowCm.setNetworkCapabilities(activeNetwork, unmeteredWifiCaps)
        assertTrue(WatchPreloadController.isUnmeteredWifi(context))

        // 2. Metered Wi-Fi hotspot (Wi-Fi without NET_CAPABILITY_NOT_METERED) -> false
        val meteredWifiCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(meteredWifiCaps).addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        shadowCm.setNetworkCapabilities(activeNetwork, meteredWifiCaps)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))

        // 3. Cellular with NOT_METERED (e.g., unmetered 5G flag) -> false (Wi-Fi only!)
        val unmeteredCellCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(unmeteredCellCaps).addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
        Shadows.shadowOf(unmeteredCellCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        shadowCm.setNetworkCapabilities(activeNetwork, unmeteredCellCaps)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))

        // 4. Metered Cellular -> false
        val meteredCellCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(meteredCellCaps).addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
        shadowCm.setNetworkCapabilities(activeNetwork, meteredCellCaps)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))

        // 5. Missing network capabilities -> false
        shadowCm.setNetworkCapabilities(activeNetwork, null)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))
    }

    @Test
    fun `Watch viewport warms two Wi-Fi heads and pointer-down preserves the primary or warms a tiny metered head`(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_watch_prefetch")

        val video247Bytes = ByteArray(1024 * 1024) { i -> ((i * 17 + 3) and 0xFF).toByte() }
        val audio140Bytes = ByteArray(512 * 1024) { i -> ((i * 29 + 5) and 0xFF).toByte() }
        val recordedUris = CopyOnWriteArrayList<String>()

        val primaryOpenStarted = CountDownLatch(1)
        val releasePrimaryOpen = CountDownLatch(1)
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(244 to video247Bytes, 247 to video247Bytes, 248 to video247Bytes, 140 to audio140Bytes),
                recordedUris = recordedUris,
                onOpen = { url ->
                    if (url.contains("itag=247")) {
                        primaryOpenStarted.countDown()
                        check(releasePrimaryOpen.await(5, TimeUnit.SECONDS))
                    }
                },
                resolveUri = { uri ->
                    if (uri.getQueryParameter("itag") == "247" && uri.host == "rr2---sn.googlevideo.com") {
                        uri.buildUpon().authority("rr5-edge.googlevideo.com").build()
                    } else {
                        uri
                    }
                },
            )

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val validToken = "MnS" + "W".repeat(48)
        val mockPoToken = mock<PoTokenProvider> {
            on { getCachedToken() } doReturn PoTokenBundle(
                visitorData = "CgtWatchVisitorData==",
                poToken = validToken,
                fetchedAtMs = System.currentTimeMillis(),
                expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                source = "test",
            )
        }

        val hdr720 = makeVideoFormat(334, 1280, 720, "video/webm", "vp09.02.51.10", 2_500_000, fps = 60, qualityLabel = "720p60 HDR")
        val sdr720p60 = makeVideoFormat(302, 1280, 720, "video/webm", "vp9", 2_200_000, fps = 60, qualityLabel = "720p60")
        val sdr720p30 = makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000, fps = 30, qualityLabel = "720p")
        val sdr1080 = makeVideoFormat(248, 1920, 1080, "video/webm", "vp9", 2_800_000, fps = 30, qualityLabel = "1080p")
        val enAudio = makeAudioFormat(140, "en.4", "en", isDefault = true)
        val viAudio = makeAudioFormat(140, "vi.4", "vi", isDefault = false, isAutoDubbed = false)

        val manifest1 = makeManifest(
            videoId = "watchVid001",
            videos = listOf(hdr720, sdr720p60, sdr720p30, sdr1080),
            audios = listOf(enAudio, viAudio),
            visitorDataUsed = "CgtWatchVisitorData==",
        )
        val manifest2 = makeManifest(
            videoId = "watchVid002",
            videos = listOf(sdr720p30),
            audios = listOf(enAudio),
            visitorDataUsed = "CgtWatchVisitorData==",
        )
        val fetchedManifestIds = CopyOnWriteArrayList<String>()
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getManifest("watchVid001", PlaybackRole.WATCH, false)).thenAnswer {
            fetchedManifestIds.add("watchVid001")
            manifest1
        }
        whenever(mockExtractor.getManifest("watchVid002", PlaybackRole.WATCH, false)).thenAnswer {
            fetchedManifestIds.add("watchVid002")
            manifest2
        }

        whenever(mockExtractor.getManifest("liveVid001", PlaybackRole.LIVE, false)).thenAnswer {
            fetchedManifestIds.add("liveVid001")
            manifest2.copy(videoId = "liveVid001", isLive = true)
        }

        val sdr480 = makeVideoFormat(244, 854, 480, "video/webm", "vp9", 600_000)
        val meteredManifest = manifest1.copy(videoId = "meteredCard", videoStreams = listOf(sdr720p30, sdr480))
        whenever(mockExtractor.getManifest("meteredCard", PlaybackRole.WATCH, false)).thenReturn(meteredManifest)
        val isUnmeteredWifi = AtomicBoolean(false)
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            extractorOverride = mockExtractor,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { isUnmeteredWifi.get() },
        )
        val controller = engine.watchPreloadController
        val simpleCache = engine.simpleCache

        try {
            val videoCacheKey = InMemoryDashBuilder.buildCacheKey("watchVid001", sdr720p30)
            val audioCacheKey = InMemoryDashBuilder.buildCacheKey("watchVid001", viAudio)

            // 1. Metered network with precacheFirst = true -> prefetches manifests for max 2 videos, ZERO media bytes!
            isUnmeteredWifi.set(false)
            assertTrue(
                controller.prefetchWatch(
                    videoIds = listOf("watchVid001", "watchVid002", "watchVid003", "watchVid004"),
                    precacheFirst = true,
                    preferVietnameseAudio = true,
                ),
            )
            awaitCondition(timeoutMs = 3_000L) { fetchedManifestIds.containsAll(listOf("watchVid001", "watchVid002")) }
            Thread.sleep(150L)

            assertEquals(setOf("watchVid001", "watchVid002"), fetchedManifestIds.toSet())
            verify(mockExtractor, never()).getManifest("watchVid003", PlaybackRole.WATCH, false)
            verify(mockExtractor, never()).getManifest("watchVid004", PlaybackRole.WATCH, false)
            assertTrue("Metered network MUST NOT download media bytes, saw=$recordedUris", recordedUris.isEmpty())
            assertEquals(0L, simpleCache.getCachedBytes(videoCacheKey, 0L, WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES))

            // Metered pointer-down warms only the 480p video and preferred audio, with tiny budgets.
            assertTrue(engine.prefetchPointerDown(meteredManifest.videoId))
            val meteredVideoKey = InMemoryDashBuilder.buildCacheKey(meteredManifest.videoId, sdr480)
            val meteredAudioKey = InMemoryDashBuilder.buildCacheKey(meteredManifest.videoId, viAudio)
            val fullWindow = 1024L * 1024L
            awaitCondition(5_000L) {
                simpleCache.getCachedBytes(meteredVideoKey, 0L, fullWindow) == 128L * 1024L &&
                    simpleCache.getCachedBytes(meteredAudioKey, 0L, fullWindow) == 32L * 1024L
            }
            assertEquals(128L * 1024L, simpleCache.getCachedBytes(meteredVideoKey, 0L, fullWindow))
            assertEquals(32L * 1024L, simpleCache.getCachedBytes(meteredAudioKey, 0L, fullWindow))
            assertEquals(2, recordedUris.size)
            assertTrue(recordedUris.any { it.contains("itag=244") && it.contains("range=0-131071") })
            recordedUris.clear()

            // 2. Unmetered Wi-Fi with precacheFirst = false -> manifests only, ZERO media bytes!
            isUnmeteredWifi.set(true)
            fetchedManifestIds.clear()
            assertTrue(controller.prefetchWatch(listOf("watchVid001", "watchVid002"), precacheFirst = false))
            awaitCondition(timeoutMs = 3_000L) { fetchedManifestIds.containsAll(listOf("watchVid001", "watchVid002")) }
            Thread.sleep(150L)
            assertTrue("precacheFirst=false MUST NOT download media bytes, saw=$recordedUris", recordedUris.isEmpty())

            // 3. A tap on the in-flight primary leaves its writer and secondary work intact.
            fetchedManifestIds.clear()
            assertTrue(controller.prefetchWatch(listOf("watchVid001", "watchVid002", "watchVid003"), precacheFirst = true))
            assertTrue(primaryOpenStarted.await(5, TimeUnit.SECONDS))
            val generation = controller.currentGeneration()
            assertTrue(engine.prefetchPointerDown("watchVid001"))
            assertEquals(generation, controller.currentGeneration())
            releasePrimaryOpen.countDown()
            val secondVideoKey = InMemoryDashBuilder.buildCacheKey("watchVid002", sdr720p30)
            val secondAudioKey = InMemoryDashBuilder.buildCacheKey("watchVid002", enAudio)
            awaitCondition(timeoutMs = 5_000L) {
                simpleCache.getCachedBytes(secondVideoKey, 0L, fullWindow) == 384L * 1024L &&
                    simpleCache.getCachedBytes(secondAudioKey, 0L, fullWindow) == 96L * 1024L &&
                simpleCache.getCachedBytes(videoCacheKey, 0L, WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES) ==
                    WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES &&
                    simpleCache.getCachedBytes(audioCacheKey, 0L, WatchPreloadController.DEFAULT_WATCH_AUDIO_PRECACHE_BYTES) ==
                    WatchPreloadController.DEFAULT_WATCH_AUDIO_PRECACHE_BYTES
            }

            val primaryVideoBytes = 1500L + 1_200_000L * 5L / 8L
            assertEquals(primaryVideoBytes, simpleCache.getCachedBytes(videoCacheKey, 0L, fullWindow))
            assertEquals(384L * 1024L, simpleCache.getCachedBytes(secondVideoKey, 0L, fullWindow))
            assertEquals(96L * 1024L, simpleCache.getCachedBytes(secondAudioKey, 0L, fullWindow))
            assertEquals(2, recordedUris.count { it.contains("itag=247") })
            assertEquals(512L * 1024L, WatchPreloadController.computeVideoPrecacheBytes(sdr480))
            assertEquals(896L * 1024L, WatchPreloadController.computeVideoPrecacheBytes(sdr1080))
            assertEquals(2048L, WatchPreloadController.computeVideoPrecacheBytes(sdr1080.copy(contentLength = 2048L)))
            assertEquals(
                WatchPreloadController.DEFAULT_WATCH_AUDIO_PRECACHE_BYTES,
                simpleCache.getCachedBytes(audioCacheKey, 0L, WatchPreloadController.DEFAULT_WATCH_AUDIO_PRECACHE_BYTES),
            )
            assertNull(
                "Watch precache MUST use StableUriDataSource so exo_redir is never poisoned",
                ContentMetadata.getRedirectedUri(simpleCache.getContentMetadata(videoCacheKey)),
            )
            assertTrue(
                "Matching visitorDataUsed must allow &pot= injection on precache requests, saw=$recordedUris",
                recordedUris.any { it.contains("itag=247") && it.contains("pot=") },
            )
            assertEquals(247, controller.findPrecachedVideoStream(manifest1)?.itag)

            // Foreground playback on a new range factory starts at the edge learned by precache.
            val playbackSource = engine.buildMediaDataSourceFactory(
                KtuberMedia3Engine.SLOT_MAIN, manifest1.videoId, manifest1.userAgent,
                expectedVisitorData = manifest1.visitorDataUsed,
            ).createDataSource()
            try {
                playbackSource.open(DataSpec.Builder().setUri(sdr720p30.url).setKey(videoCacheKey)
                    .setPosition(primaryVideoBytes).setLength(1L).build())
                assertEquals(1, playbackSource.read(ByteArray(1), 0, 1))
            } finally {
                playbackSource.close()
            }
            assertEquals("rr5-edge.googlevideo.com", Uri.parse(recordedUris.last()).host)
            assertNull(ContentMetadata.getRedirectedUri(simpleCache.getContentMetadata(videoCacheKey)))
            // Verify watchVid003 was never touched (strict max 2 cap).
            verify(mockExtractor, never()).getManifest("watchVid003", PlaybackRole.WATCH, false)

            // An explicit default warms its representation and original audio, while the
            // second (live) candidate uses the same manifest key as live playback.
            assertTrue(controller.prefetchWatch(
                videoIds = listOf("watchVid001", "liveVid001"),
                roles = mapOf("liveVid001" to PlaybackRole.LIVE),
                preferredQualityHeight = 1080,
                preferVietnameseAudio = false,
            ))
            val explicitKey = InMemoryDashBuilder.buildCacheKey("watchVid001", sdr1080)
            val originalAudioKey = InMemoryDashBuilder.buildCacheKey("watchVid001", enAudio)
            awaitCondition(timeoutMs = 5_000L) {
                "liveVid001" in fetchedManifestIds &&
                    simpleCache.getCachedBytes(explicitKey, 0L, WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES) ==
                    WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES &&
                    simpleCache.getCachedBytes(originalAudioKey, 0L, WatchPreloadController.DEFAULT_WATCH_AUDIO_PRECACHE_BYTES) ==
                    WatchPreloadController.DEFAULT_WATCH_AUDIO_PRECACHE_BYTES
            }
            verify(mockExtractor).getManifest("liveVid001", PlaybackRole.LIVE, false)
            verify(mockExtractor, never()).getManifest("liveVid001", PlaybackRole.WATCH, false)
            val explicitStartup = controller.findPrecachedVideoStream(manifest1, preferredQualityHeight = 1080)
            assertEquals(248, explicitStartup?.itag)
            assertNull(controller.findPrecachedVideoStream(manifest1, preferredQualityHeight = 360))
            val pinned = KtuberMedia3Engine.buildVideoParametersBuilder(
                currentParams = TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT,
                manifest = manifest1,
                maxHeight = 1080,
                startupCandidate = explicitStartup,
                codecSelector = flagshipSelector,
                forceHighestBitrate = false,
            ).build()
            assertEquals(0, pinned.minVideoHeight)
            assertEquals(1080, pinned.maxVideoHeight)
            assertEquals(Int.MAX_VALUE, pinned.maxVideoFrameRate)
            assertEquals(0L, simpleCache.getCachedBytes(InMemoryDashBuilder.buildCacheKey("liveVid001", sdr720p30), 0L, fullWindow))
        } finally {
            releasePrimaryOpen.countDown()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `prefetchWatch skips when main slot is preparing or loading and aborts stale generations without network IO`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_watch_guard")

        val fetchStarted = CountDownLatch(1)
        val manifestGate = CompletableDeferred<EngineStreamManifest>()
        val mockExtractor = mock<InnerTubeExtractor>()
        val mainManifest = makeManifest(
            videoId = "mainLoading01",
            videos = listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000, fps = 30)),
        )
        whenever(mockExtractor.getCachedManifest("mainLoading01", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("mainLoading01", PlaybackRole.WATCH, false)).thenAnswer {
            fetchStarted.countDown()
            runBlocking { manifestGate.await() }
        }

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { true },
        )
        val scope = CoroutineScope(Dispatchers.Main.immediate)

        try {
            // Start playVideo on "main" and pause mid-manifest extraction (isPreparingNewSource == true).
            val playDone = AtomicBoolean(false)
            scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "mainLoading01",
                        role = PlaybackRole.WATCH,
                        autoPlay = false,
                    ),
                )
                playDone.set(true)
            }
            assertTrue(fetchStarted.await(3, TimeUnit.SECONDS))
            assertTrue("main must report loading while preparing", engine.isMainSlotLoading())

            // prefetchWatch MUST skip immediately (return false) and never call extractor for feed videos!
            assertFalse(engine.prefetchWatch(listOf("feedVid001", "feedVid002"), precacheFirst = true))
            verify(mockExtractor, never()).getManifest("feedVid001", PlaybackRole.WATCH, false)
            verify(mockExtractor, never()).getManifest("feedVid002", PlaybackRole.WATCH, false)

            // Also verify generation cancellation on WatchPreloadController.precacheStreamHead aborts cleanly with 0 network IO.
            val openCalls = AtomicInteger(0)
            val countingFactory = CacheDataSource.Factory()
                .setCache(engine.simpleCache)
                .setUpstreamDataSourceFactory(
                    DataSource.Factory {
                        object : BaseDataSource(true) {
                            override fun open(dataSpec: DataSpec): Long {
                                openCalls.incrementAndGet()
                                throw IOException("Must not open upstream on stale generation")
                            }

                            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                            override fun getUri(): Uri? = null
                            override fun close() = Unit
                        }
                    },
                )
            val staleGen = engine.watchPreloadController.currentGeneration()
            engine.watchPreloadController.cancelActivePreloads()
            assertTrue(engine.watchPreloadController.currentGeneration() > staleGen)
            engine.watchPreloadController.precacheStreamHead(
                videoId = "staleWatch01",
                stream = mainManifest.videoStreams.first(),
                cacheDataSourceFactory = countingFactory,
                targetBytes = WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES,
                generation = staleGen,
            )
            assertEquals(0, openCalls.get())

            manifestGate.complete(mainManifest)
            awaitMainCondition(timeoutMs = 3_000L) { playDone.get() }
        } finally {
            scope.cancel()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `opening precached Watch video steers to cached 720p30 without changing parameters on first frame`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_watch_steer")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }

        val v720p30 = makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000, fps = 30, qualityLabel = "720p")
        val v720p60 = makeVideoFormat(302, 1280, 720, "video/webm", "vp9", 2_400_000, fps = 60, qualityLabel = "720p60")
        val v1080p30 = makeVideoFormat(248, 1920, 1080, "video/webm", "vp9", 3_000_000, fps = 30, qualityLabel = "1080p")
        val v2160p30 = makeVideoFormat(313, 3840, 2160, "video/webm", "vp9", 14_000_000, fps = 30, qualityLabel = "2160p")
        val aac = makeAudioFormat(140, "vi.4", "vi", isDefault = true).copy(bitrate = 220_000)
        val opus = makeAudioFormat(251, "vi.4", "vi", isDefault = true).copy(
            mimeType = "audio/webm", codecs = "opus", audioChannels = 1, audioSampleRate = 48_000,
        )
        val opusLow = opus.copy(itag = 250, audioChannels = 2, audioSampleRate = null)
        val manifest = makeManifest(
            videoId = "watchSteer1",
            videos = listOf(v720p30, v720p60, v1080p30, v2160p30),
            audios = listOf(aac, opusLow, opus),
        ).copy(expiresAtMs = System.currentTimeMillis() + 3_600_000)

        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("watchSteer1", PlaybackRole.WATCH)).thenReturn(manifest)
        whenever(mockExtractor.getCachedManifest("recentClip")).thenReturn(manifest.copy(videoId = "recentClip"))
        whenever(mockExtractor.getManifest("watchSteer1", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val poTokenProvider = mock<PoTokenProvider>()

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = poTokenProvider,
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { true },
        )

        try {
            assertEquals(manifest.videoStreams, engine.getCachedManifestFormats("recentClip")?.videoStreams)
            assertNull(engine.getCachedManifestFormats("cacheMiss"))
            verify(mockExtractor, never()).getManifest("recentClip", PlaybackRole.WATCH, false)
            verify(mockExtractor, never()).getManifest("cacheMiss", PlaybackRole.WATCH, false)
            // Populate SimpleCache for itag 247 (720p30) using InMemoryDashBuilder.buildCacheKey.
            val headBytes = ByteArray(386 * 1024) { it.toByte() }
            val cacheKey = InMemoryDashBuilder.buildCacheKey("watchSteer1", v720p30)
            val cacheDs = CacheDataSource.Factory()
                .setCache(engine.simpleCache)
                .setUpstreamDataSourceFactory(DataSource.Factory { ByteArrayDataSource(headBytes) })
                .createDataSourceForDownloading()
            CacheWriter(
                cacheDs,
                DataSpec.Builder()
                    .setUri(v720p30.url)
                    .setPosition(0L)
                    .setLength(headBytes.size.toLong())
                    .setKey(cacheKey)
                    .build(),
                null,
                null,
            ).cache()

            val cachedVideo = engine.watchPreloadController.findPrecachedVideoStream(manifest)
            assertEquals(247, cachedVideo?.itag)
            // Open in Auto mode without locking resolution or frame rate in the selector.
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "watchSteer1",
                    role = PlaybackRole.WATCH,
                    preferredQualityHeight = null,
                    autoPlay = false,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(manifest, engine.getCachedManifestFormats("watchSteer1"))
            verify(mockExtractor, never()).getCachedManifest("watchSteer1")

            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            val beforeFrame = player.trackSelectionParameters
            assertEquals(listOf(MimeTypes.AUDIO_OPUS), beforeFrame.preferredAudioMimeTypes)
            assertEquals(251, engine.watchPreloadController.selectPreferredWatchAudio(manifest, true)?.itag)
            assertEquals(251, engine.shortsPreloadController.selectPreferredShortsAudio(manifest, true)?.itag)
            assertEquals(140, engine.watchPreloadController.selectPreferredWatchAudio(
                manifest.copy(audioStreams = listOf(aac, opusLow)), true,
            )?.itag)
            assertEquals(0, beforeFrame.minVideoWidth)
            assertEquals(0, beforeFrame.minVideoHeight)
            assertEquals(Int.MAX_VALUE, beforeFrame.maxVideoWidth)
            assertEquals(Int.MAX_VALUE, beforeFrame.maxVideoHeight)
            assertEquals(Int.MAX_VALUE, beforeFrame.maxVideoFrameRate)
            verify(poTokenProvider, never()).refreshIfNeededAsync()

            // Verify real Media3 DefaultTrackSelector actually picks itag 247 (30fps), NOT itag 302 (60fps)!
            val bandwidthMeter = DefaultBandwidthMeter.Builder(context).build()
            val startupFactory = StartupAdaptiveTrackSelection.Factory().apply {
                hint = StartupAdaptiveTrackSelection.Hint(
                    preferredStartupFormatId = cachedVideo?.let(InMemoryDashBuilder::buildVideoFormatId),
                    coldFastStartMaxHeight = 720,
                    enabled = true,
                )
            }
            val trackSelector = DefaultTrackSelector(context, startupFactory)
            trackSelector.init({}, bandwidthMeter)
            val dash = InMemoryDashBuilder(flagshipSelector).build(manifest, 0, true, flagshipProfile)!!
            val groups = dash.getPeriod(0).adaptationSets.map { set ->
                TrackGroup(*set.representations.map { it.format }.toTypedArray())
            }
            val audioFormats = groups.filter { it.type == C.TRACK_TYPE_AUDIO }
                .flatMap { group -> (0 until group.length).map(group::getFormat) }.associateBy { it.id }
            assertEquals(2, audioFormats.getValue("vi.4#140").channelCount)
            assertEquals(44_100, audioFormats.getValue("vi.4#140").sampleRate)
            assertEquals(48_000, audioFormats.getValue("vi.4#250").sampleRate)
            fun rendererCaps(type: Int) = object : RendererCapabilities {
                override fun getName(): String = "Test-$type"
                override fun getTrackType(): Int = type
                override fun supportsFormat(format: Format): Int = if (MimeTypes.getTrackType(format.sampleMimeType) == type) {
                    RendererCapabilities.create(
                        C.FORMAT_HANDLED,
                        RendererCapabilities.ADAPTIVE_SEAMLESS,
                        RendererCapabilities.TUNNELING_NOT_SUPPORTED,
                        RendererCapabilities.HARDWARE_ACCELERATION_SUPPORTED,
                        RendererCapabilities.DECODER_SUPPORT_PRIMARY,
                    )
                } else RendererCapabilities.create(C.FORMAT_UNSUPPORTED_TYPE)

                override fun supportsMixedMimeTypeAdaptation(): Int = RendererCapabilities.ADAPTIVE_NOT_SUPPORTED
            }
            trackSelector.setParameters(player.trackSelectionParameters)
            val selections = trackSelector.selectTracks(
                arrayOf(rendererCaps(C.TRACK_TYPE_VIDEO), rendererCaps(C.TRACK_TYPE_AUDIO)),
                TrackGroupArray(*groups.toTypedArray()),
                MediaSource.MediaPeriodId(0),
                Timeline.EMPTY,
            ).selections
            assertEquals("247", selections[0]!!.selectedFormat.id)
            assertEquals(4, selections[0]!!.length())
            val selectedAudio = selections[1]!!.selectedFormat
            assertEquals("vi.4#251", selectedAudio.id)
            assertEquals(1, selectedAudio.channelCount)
            assertEquals(48_000, selectedAudio.sampleRate)
            trackSelector.release()

            // The first frame must not invalidate the selector or recreate the sample stream.
            player.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            verify(poTokenProvider).refreshIfNeededAsync()
            assertSame(beforeFrame, player.trackSelectionParameters)

            engine.playVideo(PlayVideoRequest("main", "watchSteer1", autoPlay = false, startPositionMs = 15_500L))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertSame(player, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN))
            val coldParameters = player.trackSelectionParameters
            assertEquals(Int.MAX_VALUE, coldParameters.maxVideoHeight)
            assertEquals(Int.MAX_VALUE, coldParameters.maxVideoFrameRate)
            player.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertSame(coldParameters, player.trackSelectionParameters)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // 2. Shorts Full Segment-0 Disk Precache (30fps preference + 512–768 KiB video + 192 KiB audio)
    // =========================================================================

    @Test
    fun `ShortsPreloadController prefers 30fps over 60fps, computes 512-768KiB dynamic video and 192KiB audio budgets, and precaches full Seg0`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_seg0")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(16L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )

        val video247 = makeVideoFormat(247, 720, 1280, "video/webm", "vp9", bitrate = 1_000_000, fps = 30, qualityLabel = "720p")
        val video302 = makeVideoFormat(302, 720, 1280, "video/webm", "vp9", bitrate = 2_400_000, fps = 60, qualityLabel = "720p60")
        val video244 = makeVideoFormat(244, 480, 854, "video/webm", "vp9", bitrate = 400_000, fps = 30, qualityLabel = "480p")
        val video303 = makeVideoFormat(303, 1080, 1920, "video/webm", "vp9", bitrate = 4_000_000, fps = 60, qualityLabel = "1080p60")
        val audio140 = makeAudioFormat(140, "vi.4", "vi", isDefault = true)

        // Verify dynamic video precache byte budget formula: initEnd + indexEnd + (bitrate * 5 / 8) clamped to [512 KiB, 768 KiB].
        // Low bitrate (400 kbps): 739 + 1499 + 250_000 = 252_238 -> clamped to 512 KiB.
        assertEquals(ShortsPreloadController.MIN_VIDEO_PRECACHE_BYTES, ShortsPreloadController.computeVideoPrecacheBytes(video244))
        // Mid bitrate (1_000_000 bps): 739 + 1499 + 625_000 = 627_238 (strictly inside [512 KiB, 768 KiB]).
        assertEquals(739L + 1499L + (1_000_000L * 5L / 8L), ShortsPreloadController.computeVideoPrecacheBytes(video247))
        // High bitrate (2_400_000 bps): 739 + 1499 + 1_500_000 = 1_502_238 -> clamped to 768 KiB.
        assertEquals(ShortsPreloadController.MAX_VIDEO_PRECACHE_BYTES, ShortsPreloadController.computeVideoPrecacheBytes(video302))
        // Bounded by smaller contentLength.
        assertEquals(300_000L, ShortsPreloadController.computeVideoPrecacheBytes(video247.copy(contentLength = 300_000L)))
        // Audio budget = 192 KiB.
        assertEquals(ShortsPreloadController.AUDIO_PRECACHE_BYTES, ShortsPreloadController.computeAudioPrecacheBytes(audio140))

        val payloadVideo = ByteArray(1024 * 1024) { it.toByte() }
        val payloadAudio = ByteArray(512 * 1024) { (it * 3).toByte() }
        val recordedUris = CopyOnWriteArrayList<String>()
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(247 to payloadVideo, 140 to payloadAudio),
                recordedUris = recordedUris,
            )

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val mockExtractor = mock<InnerTubeExtractor>()
        val manifestBoth = makeManifest(
            videoId = "shortSeg0_1",
            videos = listOf(video302, video247, video244, video303),
            audios = listOf(audio140),
        )
        whenever(mockExtractor.getManifest("shortSeg0_1", PlaybackRole.SHORTS, false)).thenReturn(manifestBoth)

        val meteredCheck = java.util.concurrent.CountDownLatch(1)
        var wifi = false
        val controller = ShortsPreloadController(
            isUnmeteredWifiProvider = {
                val allowed = wifi
                meteredCheck.countDown()
                allowed
            },
            extractor = mockExtractor,
            httpEngine = mockHttpEngine,
            poTokenProvider = mock(),
            simpleCache = simpleCache,
            codecSelector = flagshipSelector,
        )

        try {
            // 1. Both 720p60 (302) and 720p30 (247) -> MUST pick 720p30 (247)!
            assertEquals(247, controller.selectPreferredShortsVideo(manifestBoth)?.itag)

            // 2. Only 720p60 (302) and 480p30 (244) -> MUST prefer 480p30 (244) over 60fps!
            val manifestNo720p30 = manifestBoth.copy(videoStreams = listOf(video302, video244, video303))
            assertEquals(244, controller.selectPreferredShortsVideo(manifestNo720p30)?.itag)

            // 3. Only 60fps streams (720p60 + 1080p60) -> falls back cleanly to 720p60 (302)!
            val manifest60Only = manifestBoth.copy(videoStreams = listOf(video302, video303))
            assertEquals(302, controller.selectPreferredShortsVideo(manifest60Only)?.itag)

            // 4. End-to-end preloadShorts downloads full computed Seg-0 budget (627_238 B video + 192 KiB audio)!
            val expectedVideoBytes = ShortsPreloadController.computeVideoPrecacheBytes(video247)
            val expectedAudioBytes = ShortsPreloadController.AUDIO_PRECACHE_BYTES
            val videoKey = InMemoryDashBuilder.buildCacheKey("shortSeg0_1", video247)
            val audioKey = InMemoryDashBuilder.buildCacheKey("shortSeg0_1", audio140)

            controller.preloadShorts(listOf("shortSeg0_1"))
            assertTrue(meteredCheck.await(3, TimeUnit.SECONDS))
            assertEquals(0L, simpleCache.cacheSpace)
            wifi = true
            controller.preloadShorts(listOf("shortSeg0_1", "shortSeg0_2"))
            awaitCondition(timeoutMs = 5_000L) {
                simpleCache.getCachedBytes(videoKey, 0L, expectedVideoBytes) == expectedVideoBytes &&
                    simpleCache.getCachedBytes(audioKey, 0L, expectedAudioBytes) == expectedAudioBytes
            }

            assertEquals(expectedVideoBytes, simpleCache.getCachedBytes(videoKey, 0L, expectedVideoBytes))
            assertEquals(expectedAudioBytes, simpleCache.getCachedBytes(audioKey, 0L, expectedAudioBytes))
            assertNull(ContentMetadata.getRedirectedUri(simpleCache.getContentMetadata(videoKey)))
            verify(mockExtractor).prefetchManifest("shortSeg0_2", PlaybackRole.SHORTS)
        } finally {
            controller.release()
            simpleCache.release()
        }
    }

    // =========================================================================
    // 3. Shorts 2-Player Pre-Decoded Pool + Atomic Swap + Telemetry + Cleanup
    // =========================================================================

    @Test
    fun `buildLoadControlForSlot uses 4s-12s-350ms-800ms profile for BOTH shorts and shorts_next`() {
        for (slot in listOf(KtuberMedia3Engine.SLOT_SHORTS, KtuberMedia3Engine.SLOT_SHORTS_NEXT)) {
            val lc = KtuberMedia3Engine.buildLoadControlForSlot(slot)
            val playerId = androidx.media3.exoplayer.analytics.PlayerId.UNSET
            lc.onPrepared(playerId)

            fun params(bufferedMs: Long, rebuffering: Boolean = false) = LoadControl.Parameters(
                playerId,
                Timeline.EMPTY,
                MediaSource.MediaPeriodId(0),
                0L,
                bufferedMs * 1_000L,
                1.0f,
                true,
                rebuffering,
                C.TIME_UNSET,
            )

            assertTrue(lc.shouldContinueLoading(params(1_000L)))
            assertTrue(lc.shouldContinueLoading(params(10_000L)))
            assertFalse("$slot must stop loading above 12s", lc.shouldContinueLoading(params(13_000L)))
            assertFalse("$slot must stay paused at 5s hysteresis", lc.shouldContinueLoading(params(5_000L)))
            assertTrue("$slot must resume loading below 4s", lc.shouldContinueLoading(params(3_000L)))

            assertFalse("$slot must wait below 350ms", lc.shouldStartPlayback(params(300L, rebuffering = false)))
            assertTrue("$slot must start at 350ms", lc.shouldStartPlayback(params(350L, rebuffering = false)))
            assertFalse("$slot must wait below 800ms after rebuffer", lc.shouldStartPlayback(params(700L, rebuffering = true)))
            assertTrue("$slot must resume at 800ms after rebuffer", lc.shouldStartPlayback(params(800L, rebuffering = true)))
            lc.onReleased(playerId)
        }
    }

    @Test
    fun `prepareNextShort and activatePreparedShort perform atomic swap with preDecodedHit telemetry, reuse max 2 players, and fallback on miss`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_pool_swap")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }

        val manifestA = makeManifest(
            videoId = "shortPool_A",
            videos = listOf(makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000)),
            audios = listOf(makeAudioFormat(140, "vi.4", "vi", isDefault = true)),
        )
        val manifestB = manifestA.copy(
            videoId = "shortPool_B",
            title = "Short B",
            durationMs = 28_000L,
            captionTracks = listOf(EngineCaptionTrack("https://example.com/cap", "vi", "Vietnamese", false)),
        )
        val manifestC = manifestA.copy(videoId = "shortPool_C", title = "Short C", durationMs = 22_000L)
        val manifestD = manifestA.copy(videoId = "shortPool_D", title = "Short D", durationMs = 19_000L)
        val manifestMiss = manifestA.copy(videoId = "shortPool_M", title = "Short Miss", durationMs = 15_000L)

        val mockExtractor = mock<InnerTubeExtractor>()
        for (m in listOf(manifestA, manifestB, manifestC, manifestD, manifestMiss)) {
            whenever(mockExtractor.getCachedManifest(m.videoId, PlaybackRole.SHORTS)).thenReturn(m)
            whenever(mockExtractor.getManifest(m.videoId, PlaybackRole.SHORTS, false)).thenReturn(m)
        }

        val loggedTtff = CopyOnWriteArrayList<Pair<String, String>>()
        val customTelemetry = PlaybackTelemetry(
            logger = { tag, msg -> loggedTtff.add(tag to msg) },
        )

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            telemetryOverride = customTelemetry,
        )

        val events = CopyOnWriteArrayList<Map<String, Any?>>()
        val createdShortsPlayers = CopyOnWriteArrayList<ExoPlayer>()
        engine.addListener(
            object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) {
                    events.add(event)
                }

                override fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {
                    if (KtuberMedia3Engine.isShortsFamilySlot(slot)) {
                        createdShortsPlayers.add(player)
                    }
                }
            },
        )

        try {
            // Assign distinct Flutter textureIds for active ("shorts" -> 101L) and standby ("shorts_next" -> 102L).
            engine.setSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS, 101L)
            engine.setSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS_NEXT, 102L)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // 1. Play Short A on active slot.
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_SHORTS,
                    videoId = "shortPool_A",
                    role = PlaybackRole.SHORTS,
                    autoPlay = true,
                    loop = true,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val player1 = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            assertTrue(player1.playWhenReady)

            // 2. Prepare Short B on standby slot ("shorts_next"): must be paused & muted!
            val prepB = engine.prepareNextShort(
                PrepareNextShortRequest(
                    videoId = "shortPool_B",
                    title = "Short B",
                    preferVietnameseAudio = true,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(102L, prepB["textureId"])
            assertEquals("shortPool_B", prepB["videoId"])

            val player2 = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)!!
            assertNotSame("Standby must use a distinct 2nd ExoPlayer", player1, player2)
            assertFalse("Standby player MUST stay paused (playWhenReady == false)", player2.playWhenReady)
            assertEquals("Standby player MUST stay muted (volume == 0f)", 0f, player2.volume, 0.001f)
            assertEquals(2, createdShortsPlayers.size)

            // Simulate Frame 0 pre-decoded on standby player!
            player2.analyticsCollector.onVideoDecoderInitialized(
                "c2.qti.vp9.decoder",
                10L,
                5L,
            )
            player2.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // Standby MUST emit "firstFrame" on "shorts_next" with textureId=102L, and NOT emit premature KTUBER_TTFF!
            val standbyFirstFrame = events.lastOrNull {
                it["type"] == "firstFrame" && it["slot"] == KtuberMedia3Engine.SLOT_SHORTS_NEXT
            }
            assertNotNull("Expected firstFrame on shorts_next", standbyFirstFrame)
            assertEquals("shortPool_B", standbyFirstFrame!!["videoId"])
            assertEquals(102L, standbyFirstFrame["textureId"])
            assertEquals(prepB["playGeneration"], standbyFirstFrame["playGeneration"])
            assertTrue(
                "Standby pre-decode must NOT emit premature KTUBER_TTFF log before user swipes",
                loggedTtff.none { it.second.contains("shortPool_B") },
            )

            // Re-calling prepareNextShort for the already-ready videoId returns alreadyReady=true immediately!
            val prepBAgain = engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortPool_B"))
            assertEquals(true, prepBAgain["alreadyReady"])
            assertEquals(102L, prepBAgain["textureId"])

            // Calling preloadShorts([B, C]) while standby already holds B skips competing CacheWriter on B
            // while still prefetching manifest for N+2 (shortPool_C).
            assertTrue(engine.isStandbyShortsHoldingOrPreparing("shortPool_B"))
            engine.preloadShorts(listOf("shortPool_B", "shortPool_C"))
            verify(mockExtractor).prefetchManifest("shortPool_C", PlaybackRole.SHORTS)

            // 3. Activate Short B -> ATOMIC SWAP!
            val swapHookCalls = AtomicInteger(0)
            awaitMainCondition(3_000) { !player2.currentTracks.isEmpty }
            assertFalse(player2.currentTracks.isEmpty)
            val activateB = engine.activatePreparedShort(
                request = ActivatePreparedShortRequest(
                    videoId = "shortPool_B",
                    title = "Short B",
                    preferVietnameseAudio = true,
                    loop = true,
                ),
                onShortsSlotsSwappedOnMain = { swapHookCalls.incrementAndGet() },
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertEquals(1, swapHookCalls.get())
            assertEquals(true, activateB["preDecodedHit"])
            assertEquals(false, activateB["standbyBufferingHit"])
            assertEquals(true, activateB["firstFrameRendered"])
            assertEquals(102L, activateB["textureId"])
            assertEquals("shortPool_B", activateB["videoId"])
            assertEquals(28_000L, activateB["durationMs"])
            assertEquals("Auto", activateB["selectedQuality"])
            // This JVM has no VP9/AAC decoder. After discovery the unsupported groups
            // must disappear, even if the initial manifest had both representations.
            assertNull(activateB["selectedAudioTrackId"])
            assertEquals(listOf("Auto"), activateB["availableQualities"])
            assertTrue((activateB["availableAudioTracks"] as List<*>).isEmpty())
            val activationTracks = events.last { it["slot"] == "shorts" && it["type"] == "tracksChanged" }
            assertEquals(activateB["availableQualities"], activationTracks["availableQualities"])
            assertEquals(activateB["availableAudioTracks"], activationTracks["availableAudioTracks"])
            assertEquals(activateB["playGeneration"], activationTracks["playGeneration"])
            assertTrue((activateB["playGeneration"] as Long) > (prepB["playGeneration"] as Long))
            assertEquals(1, (activateB["captionTracks"] as List<*>).size)
            assertEquals("ANDROID_20_10_38", activateB["clientUsed"])
            assertEquals("h3", activateB["protocol"])
            assertTrue(activateB.containsKey("width"))
            assertTrue(activateB.containsKey("height"))

            // Verify players & textureIds swapped atomically!
            assertSame("Player 2 must now be active 'shorts'", player2, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS))
            assertSame("Player 1 must now be standby 'shorts_next'", player1, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertEquals(102L, engine.getSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS))
            assertEquals(101L, engine.getSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS_NEXT))

            // Old active player MUST be paused & muted; new active MUST be playing with volume = 1f!
            assertFalse("Old active Short must be paused after swap", player1.playWhenReady)
            assertEquals("Old active Short must be muted after swap", 0f, player1.volume, 0.001f)
            assertTrue("Newly activated Short must play immediately", player2.playWhenReady)
            assertEquals("Newly activated Short must restore volume=1f", 1f, player2.volume, 0.001f)
            assertEquals(Player.REPEAT_MODE_ONE, player2.repeatMode)

            // Verify KTUBER_TTFF logcat JSON has preDecodedHit = true!
            val ttffBEntry = loggedTtff.lastOrNull { it.second.contains("shortPool_B") }
            assertNotNull("Expected KTUBER_TTFF log for pre-decoded Short B activation", ttffBEntry)
            assertEquals(PlaybackTelemetry.LOG_TAG, ttffBEntry!!.first)
            val parsedB = JSONObject(ttffBEntry.second)
            assertEquals("shorts", parsedB.getString("slot"))
            assertEquals("shortPool_B", parsedB.getString("videoId"))
            assertTrue("KTUBER_TTFF MUST record preDecodedHit = true", parsedB.getBoolean("preDecodedHit"))
            assertEquals(5L, parsedB.getLong("decoderInitDurationMs"))

            // Verify "firstFrame" AND "state" events emitted on "shorts" carry textureId = 102L!
            val activeFirstFrameB = events.lastOrNull {
                it["type"] == "firstFrame" && it["slot"] == KtuberMedia3Engine.SLOT_SHORTS && it["videoId"] == "shortPool_B"
            }
            assertNotNull("Expected firstFrame on active shorts after swap", activeFirstFrameB)
            assertEquals(102L, activeFirstFrameB!!["textureId"])
            val activeStateB = events.lastOrNull {
                it["type"] == "state" && it["slot"] == KtuberMedia3Engine.SLOT_SHORTS
            }
            assertNotNull("Expected state event on active shorts after swap", activeStateB)
            assertEquals(102L, activeStateB!!["textureId"])

            // 4. Next swipe (Short C): prepare on standby (reuses Player 1!) -> activate -> strictly <= 2 Shorts players total!
            val prepC = engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortPool_C"))
            assertEquals(101L, prepC["textureId"])
            assertEquals("Pool MUST NEVER exceed 2 Shorts ExoPlayers", 2, createdShortsPlayers.size)

            // Activate Short C while STILL BUFFERING (before standby onRenderedFirstFrame fired)!
            val activateC = engine.activatePreparedShort(
                ActivatePreparedShortRequest(videoId = "shortPool_C", loop = false),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(false, activateC["preDecodedHit"])
            assertEquals(true, activateC["standbyBufferingHit"])
            assertEquals(false, activateC["firstFrameRendered"])
            assertTrue(activateC["playbackState"] in listOf(Player.STATE_BUFFERING, Player.STATE_READY))
            assertTrue((activateC["playGeneration"] as Long) > (activateB["playGeneration"] as Long))
            assertEquals(101L, activateC["textureId"])
            assertSame(player1, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS))
            assertEquals(Player.REPEAT_MODE_OFF, player1.repeatMode)
            assertEquals(1f, player1.volume, 0.001f)

            // Frame 0 arrives on Player 1 and emits TTFF for the buffering hit.
            player1.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val ttffC = loggedTtff.lastOrNull { it.second.contains("shortPool_C") }
            assertNotNull("Buffering hit must emit KTUBER_TTFF when first frame arrives", ttffC)
            val bufferingSnapshot = JSONObject(ttffC!!.second)
            assertFalse(bufferingSnapshot.getBoolean("preDecodedHit"))
            assertTrue(bufferingSnapshot.getBoolean("standbyBufferingHit"))
            val firstFrameC = events.lastOrNull {
                it["type"] == "firstFrame" && it["slot"] == KtuberMedia3Engine.SLOT_SHORTS && it["videoId"] == "shortPool_C"
            }
            assertNotNull(firstFrameC)
            assertEquals(101L, firstFrameC!!["textureId"])

            // 5. Fallback MISS: standby currently holds Short B, user requests Short Miss -> preDecodedHit = false!
            val activateMiss = engine.activatePreparedShort(
                ActivatePreparedShortRequest(videoId = "shortPool_M", loop = true),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(false, activateMiss["preDecodedHit"])
            assertEquals("shortPool_M", activateMiss["videoId"])
            assertEquals(101L, activateMiss["textureId"])
            assertSame(player1, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS))
            assertEquals("Pool MUST STILL have strictly <= 2 Shorts ExoPlayers", 2, createdShortsPlayers.size)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `stop(shorts), disposeSlot(shorts), pause(shorts), and playVideo(main) safely stop or pause BOTH active and standby Shorts players`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_cleanup")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }

        val manifestMain = makeManifest(
            videoId = "watchMain01",
            videos = listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000)),
        )
        val manifestShort1 = makeManifest(
            videoId = "shortClean1",
            videos = listOf(makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000)),
        )
        val manifestShort2 = manifestShort1.copy(videoId = "shortClean2")

        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("watchMain01", PlaybackRole.WATCH)).thenReturn(manifestMain)
        whenever(mockExtractor.getManifest("watchMain01", PlaybackRole.WATCH, false)).thenReturn(manifestMain)
        whenever(mockExtractor.getCachedManifest("shortClean1", PlaybackRole.SHORTS)).thenReturn(manifestShort1)
        whenever(mockExtractor.getManifest("shortClean1", PlaybackRole.SHORTS, false)).thenReturn(manifestShort1)
        whenever(mockExtractor.getCachedManifest("shortClean2", PlaybackRole.SHORTS)).thenReturn(manifestShort2)
        whenever(mockExtractor.getManifest("shortClean2", PlaybackRole.SHORTS, false)).thenReturn(manifestShort2)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
        )
        val disposedSlots = CopyOnWriteArrayList<String>()
        engine.addListener(
            object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) = Unit
                override fun onSlotPlayerDisposed(slot: String) {
                    disposedSlots.add(slot)
                }
            },
        )

        try {
            // Create BOTH active ("shorts") and standby ("shorts_next") players.
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_SHORTS,
                    videoId = "shortClean1",
                    role = PlaybackRole.SHORTS,
                    autoPlay = true,
                ),
            )
            engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortClean2"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val activeShort = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            val standbyShort = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)!!
            assertTrue(activeShort.playWhenReady)
            assertFalse(standbyShort.playWhenReady)

            // 1. Opening Watch video on "main" (pauseOtherSlotsOnMain("main")) pauses BOTH Shorts slots!
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "watchMain01",
                    role = PlaybackRole.WATCH,
                    autoPlay = true,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse("Active short MUST be paused when main plays", activeShort.playWhenReady)
            assertFalse("Standby short MUST stay paused when main plays", standbyShort.playWhenReady)
            assertEquals("Standby short MUST stay muted when main plays", 0f, standbyShort.volume, 0.001f)

            // 2. Resume shorts, then pause("shorts") -> BOTH paused!
            engine.resume(KtuberMedia3Engine.SLOT_SHORTS)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue(activeShort.playWhenReady)

            engine.pause(KtuberMedia3Engine.SLOT_SHORTS)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse(activeShort.playWhenReady)
            assertFalse(standbyShort.playWhenReady)

            val clock = Shadows.shadowOf(Looper.getMainLooper())
            clock.idleFor(java.time.Duration.ofSeconds(14))
            assertSame(standbyShort, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            clock.idleFor(java.time.Duration.ofSeconds(2))
            assertNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortClean2"))

            // 3. stop("shorts") MUST stop active AND release standby player so ZERO idle MediaCodec leaks!
            disposedSlots.clear()
            engine.stop(KtuberMedia3Engine.SLOT_SHORTS)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(Player.STATE_IDLE, activeShort.playbackState)
            assertNull(
                "stop(shorts) MUST release standby shorts_next ExoPlayer",
                engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT),
            )
            assertTrue(
                "stop(shorts) MUST fire onSlotPlayerDisposed(shorts_next), saw=$disposedSlots",
                disposedSlots.contains(KtuberMedia3Engine.SLOT_SHORTS_NEXT),
            )

            // 4. Re-prepare standby, then disposeSlot("shorts") -> BOTH active AND standby released!
            engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortClean2"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNotNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))

            disposedSlots.clear()
            engine.disposeSlot(KtuberMedia3Engine.SLOT_SHORTS)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS))
            assertNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertTrue(disposedSlots.contains(KtuberMedia3Engine.SLOT_SHORTS))
            assertTrue(disposedSlots.contains(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // 4. Red-Team Regression Tests (Wave 4A Review Fixes)
    // =========================================================================

    @Test
    fun `WatchPreloadController isolates audio IO error so video 512KiB precache and video 2 manifest still complete`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_watch_io_isolation")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(16L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )

        val video247Bytes = ByteArray(1024 * 1024) { (it * 7).toByte() }
        val recordedUris = CopyOnWriteArrayList<String>()
        // Register ONLY itag 247 (omit audio itag 140 so audio precache throws IOException!).
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(247 to video247Bytes),
                recordedUris = recordedUris,
            )

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }

        val v720p30 = makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000, fps = 30)
        val audio140 = makeAudioFormat(140, "vi.4", "vi", isDefault = true)
        val manifest1 = makeManifest("watchIso1", videos = listOf(v720p30), audios = listOf(audio140))
        val manifest2 = makeManifest("watchIso2", videos = listOf(v720p30), audios = listOf(audio140))

        val secondManifestFetched = AtomicBoolean(false)
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getManifest("watchIso1", PlaybackRole.WATCH, false)).thenReturn(manifest1)
        whenever(mockExtractor.getManifest("watchIso2", PlaybackRole.WATCH, false)).thenAnswer {
            Thread.sleep(60L)
            secondManifestFetched.set(true)
            manifest2
        }

        val controller = WatchPreloadController(
            context = context,
            extractor = mockExtractor,
            httpEngine = mockHttpEngine,
            poTokenProvider = mock(),
            simpleCache = simpleCache,
            codecSelector = flagshipSelector,
            isUnmeteredWifiProvider = { true },
        )

        try {
            val videoKey = InMemoryDashBuilder.buildCacheKey("watchIso1", v720p30)
            assertTrue(controller.prefetchWatch(listOf("watchIso1", "watchIso2"), precacheFirst = true))
            awaitCondition(timeoutMs = 5_000L) {
                simpleCache.getCachedBytes(videoKey, 0L, WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES) ==
                    WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES &&
                    secondManifestFetched.get()
            }

            assertEquals(
                "Video 512KiB precache must succeed even when audio stream throws IOException",
                WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES,
                simpleCache.getCachedBytes(videoKey, 0L, WatchPreloadController.DEFAULT_WATCH_VIDEO_PRECACHE_BYTES),
            )
            assertTrue(
                "Video #2 manifest prefetch must NOT be aborted by video #1 audio IOException",
                secondManifestFetched.get(),
            )
        } finally {
            controller.release()
            simpleCache.release()
        }
    }

    @Test
    fun `Watch handoff lets the same primary video commit the full head`() = runBlocking {
        checkWatchHandoff(secondary = false, sameVideo = true, timeout = false)
    }

    @Test
    fun `Watch handoff cancels a timed out secondary writer and waits for its partial commit`() = runBlocking {
        checkWatchHandoff(secondary = true, sameVideo = true, timeout = true)
    }

    @Test
    fun `Watch handoff cancels a different video without waiting on its hole`() = runBlocking {
        checkWatchHandoff(secondary = false, sameVideo = false, timeout = false)
    }

    private suspend fun checkWatchHandoff(secondary: Boolean, sameVideo: Boolean, timeout: Boolean) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cache = SimpleCache(tempFolder.newFolder(), LeastRecentlyUsedCacheEvictor(8L shl 20), StandaloneDatabaseProvider(context))
        val first = makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 500_000)
        val second = first.copy(itag = 248, url = first.url.replace("itag=247", "itag=248"))
        val activeVideo = if (secondary) second else first
        val activeId = if (secondary) "second" else "first"
        val cacheKey = InMemoryDashBuilder.buildCacheKey(activeId, activeVideo)
        val partial = 64 * 1024
        val payload = ByteArray(1024 * 1024)
        val writerHasPartial = CountDownLatch(1)
        val releaseRead = CountDownLatch(1)
        val blocked = AtomicBoolean(false)
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(first.itag to payload, second.itag to payload),
                recordedUris = CopyOnWriteArrayList(),
                beforeRead = { uri, position ->
                    if (uri.getQueryParameter("itag") == activeVideo.itag.toString() && position >= partial &&
                        blocked.compareAndSet(false, true)
                    ) {
                        writerHasPartial.countDown()
                        check(releaseRead.await(5, TimeUnit.SECONDS))
                    }
                },
                maxReadBytes = partial,
            )
            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("first", PlaybackRole.WATCH, false)).thenReturn(makeManifest("first", listOf(first)))
        whenever(extractor.getManifest("second", PlaybackRole.WATCH, false)).thenReturn(makeManifest("second", listOf(second)))
        val controller = WatchPreloadController(
            context, extractor, mock { on { getMedia3DataSourceFactory(any()) } doReturn httpFactory },
            mock(), cache, flagshipSelector, isUnmeteredWifiProvider = { true },
        )
        fun cachedBytes() = cache.getCachedBytes(cacheKey, 0, payload.size.toLong())
        try {
            assertTrue(controller.prefetchWatch(if (secondary) listOf("first", "second") else listOf("first")))
            assertTrue(writerHasPartial.await(5, TimeUnit.SECONDS))
            assertEquals(0L, cachedBytes())
            val generation = controller.currentGeneration()
            coroutineScope {
                val handoff = async(start = CoroutineStart.UNDISPATCHED) {
                    controller.handoffOrCancelForPlayback(
                        if (sameVideo) activeId else "different",
                        maxWaitMs = if (timeout) 20 else 2_000,
                    )
                }
                if (!sameVideo) {
                    assertTrue(handoff.isCompleted)
                    assertTrue(controller.currentGeneration() > generation)
                    assertEquals(0L, cachedBytes())
                } else if (timeout) {
                    withTimeout(2_000) {
                        while (controller.currentGeneration() == generation) delay(1)
                    }
                    assertFalse(handoff.isCompleted)
                } else {
                    assertFalse(handoff.isCompleted)
                    assertEquals(generation, controller.currentGeneration())
                }
                releaseRead.countDown()
                handoff.await()
            }
            val fullBudget = if (secondary) 384L * 1024 else WatchPreloadController.computeVideoPrecacheBytes(activeVideo)
            if (sameVideo && !timeout) {
                assertEquals(fullBudget, cachedBytes())
            } else {
                if (!sameVideo) awaitCondition(2_000) { cachedBytes() > 0 }
                assertTrue(cachedBytes() in partial.toLong() until fullBudget)
            }
        } finally {
            releaseRead.countDown()
            controller.release()
            cache.release()
        }
    }

    @Test
    fun `ShortsPreloadController treats missing fps with 720p60 label as high-fps, ignores non-DASH ranges in findPrecachedVideoStream, and isolates audio IO error`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_edge_cases")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(16L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )

        val video720p60NullFps = makeVideoFormat(302, 720, 1280, "video/webm", "vp9", 2_200_000, qualityLabel = "720p60")
            .copy(fps = null)
        val video480p30 = makeVideoFormat(244, 480, 854, "video/webm", "vp9", 600_000, fps = 30, qualityLabel = "480p")
        val nonDashStream = makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000, fps = 30)
            .copy(initRange = null, indexRange = null)
        val audio140 = makeAudioFormat(140, "vi.4", "vi", isDefault = true)

        val video480Bytes = ByteArray(1024 * 1024) { (it * 11).toByte() }
        val recordedUris = CopyOnWriteArrayList<String>()
        // Omit audio 140 from fake HTTP map so audio precache throws IOException!
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(244 to video480Bytes),
                recordedUris = recordedUris,
            )

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val manifest = makeManifest(
            videoId = "shortEdge01",
            videos = listOf(video720p60NullFps, video480p30, nonDashStream),
            audios = listOf(audio140),
        )
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getManifest("shortEdge01", PlaybackRole.SHORTS, false)).thenReturn(manifest)

        val controller = ShortsPreloadController(
            isUnmeteredWifiProvider = { true },
            extractor = mockExtractor,
            httpEngine = mockHttpEngine,
            poTokenProvider = mock(),
            simpleCache = simpleCache,
            codecSelector = flagshipSelector,
        )

        try {
            // 1. 720p60 with null fps must NOT masquerade as <=30fps; 480p30 (244) must win!
            assertFalse(ShortsPreloadController.isLowFpsStream(video720p60NullFps))
            assertTrue(ShortsPreloadController.isLowFpsStream(video480p30))
            assertEquals(244, controller.selectPreferredShortsVideo(manifest)?.itag)

            // 2. Non-DASH stream cached in SimpleCache must NOT be returned by findPrecachedVideoStream!
            val nonDashKey = InMemoryDashBuilder.buildCacheKey("shortEdge01", nonDashStream)
            val cacheDs = CacheDataSource.Factory()
                .setCache(simpleCache)
                .setUpstreamDataSourceFactory(DataSource.Factory { ByteArrayDataSource(ByteArray(4096) { 1 }) })
                .createDataSourceForDownloading()
            CacheWriter(
                cacheDs,
                DataSpec.Builder()
                    .setUri(nonDashStream.url)
                    .setPosition(0L)
                    .setLength(4096L)
                    .setKey(nonDashKey)
                    .build(),
                null,
                null,
            ).cache()
            assertNull(
                "findPrecachedVideoStream must ignore streams without valid DASH initRange/indexRange",
                controller.findPrecachedVideoStream(manifest),
            )

            // 3. Even if audio precache fails with IOException, video 480p30 full Seg-0 still caches!
            val expectedVideoBytes = ShortsPreloadController.computeVideoPrecacheBytes(video480p30)
            val videoKey = InMemoryDashBuilder.buildCacheKey("shortEdge01", video480p30)
            controller.preloadShorts(listOf("shortEdge01"))
            awaitCondition(timeoutMs = 5_000L) {
                simpleCache.getCachedBytes(videoKey, 0L, expectedVideoBytes) == expectedVideoBytes
            }
            assertEquals(expectedVideoBytes, simpleCache.getCachedBytes(videoKey, 0L, expectedVideoBytes))
            assertEquals(244, controller.findPrecachedVideoStream(manifest)?.itag)

        } finally {
            controller.release()
            simpleCache.release()
        }
    }

    @Test
    fun `activatePreparedShort swap emits zero bogus paused or old-textureId events, preserves swipe-back telemetry, and stops stale standby on miss`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_swap_integrity")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }

        val manifestA = makeManifest(
            videoId = "swapInt_A",
            videos = listOf(makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000)),
            audios = listOf(makeAudioFormat(140, "vi.4", "vi", isDefault = true)),
        )
        val manifestB = manifestA.copy(videoId = "swapInt_B", title = "Short B")
        val manifestMiss = manifestA.copy(videoId = "swapInt_M", title = "Short M")

        val mockExtractor = mock<InnerTubeExtractor>()
        for (m in listOf(manifestA, manifestB, manifestMiss)) {
            whenever(mockExtractor.getCachedManifest(m.videoId, PlaybackRole.SHORTS)).thenReturn(m)
            whenever(mockExtractor.getManifest(m.videoId, PlaybackRole.SHORTS, false)).thenReturn(m)
        }
        val mockPoToken = mock<PoTokenProvider> {
            on { getCachedToken() } doReturn PoTokenBundle(
                visitorData = "CgtSwapVisitor==",
                poToken = "MnS" + "A".repeat(48),
                fetchedAtMs = System.currentTimeMillis(),
                expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                source = "test",
            )
        }

        val loggedTtff = CopyOnWriteArrayList<Pair<String, String>>()
        val customTelemetry = PlaybackTelemetry(logger = { tag, msg -> loggedTtff.add(tag to msg) })

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            telemetryOverride = customTelemetry,
        )

        val events = CopyOnWriteArrayList<Map<String, Any?>>()
        engine.addListener(
            object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) {
                    events.add(event)
                }
            },
        )

        try {
            engine.setSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS, 101L)
            engine.setSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS_NEXT, 102L)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // 1. Play Short A on active slot (101L) and render Frame 1 + decoder init.
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_SHORTS,
                    videoId = "swapInt_A",
                    role = PlaybackRole.SHORTS,
                    autoPlay = true,
                    loop = true,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val player1 = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            player1.analyticsCollector.onVideoDecoderInitialized("c2.qti.vp9.activeA", 5L, 2L)
            player1.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // 2. Prepare Short B on standby (102L): before onRenderedFirstFrame, alreadyReady MUST be false!
            val prepB1 = engine.prepareNextShort(PrepareNextShortRequest(videoId = "swapInt_B"))
            assertEquals("alreadyReady must be false before Frame 0 renders", false, prepB1["alreadyReady"])
            val prepB2 = engine.prepareNextShort(PrepareNextShortRequest(videoId = "swapInt_B"))
            assertEquals("Fast-path alreadyReady must STILL be false before Frame 0 renders", false, prepB2["alreadyReady"])

            val player2 = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)!!
            player2.analyticsCollector.onVideoDecoderInitialized("c2.qti.vp9.standbyB", 8L, 3L)
            player2.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val prepB3 = engine.prepareNextShort(PrepareNextShortRequest(videoId = "swapInt_B"))
            assertEquals("alreadyReady must be true ONLY after Frame 0 rendered", true, prepB3["alreadyReady"])

            // 3. Clear events & activate Short B -> verify ZERO bogus paused/old-textureId events on "shorts"!
            events.clear()
            val actB = engine.activatePreparedShort(ActivatePreparedShortRequest(videoId = "swapInt_B", loop = true))
            val immediateStateEventsB = events.filter {
                it["slot"] == KtuberMedia3Engine.SLOT_SHORTS && it["type"] == "state"
            }
            assertEquals(
                "activatePreparedShort must emit exactly 1 immediate state event without duplicates, saw=$immediateStateEventsB",
                1,
                immediateStateEventsB.size,
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(true, actB["preDecodedHit"])
            assertEquals(102L, actB["textureId"])

            val shortsEventsDuringSwapB = events.filter { it["slot"] == KtuberMedia3Engine.SLOT_SHORTS }
            assertTrue(
                "Swap MUST NEVER emit bogus paused state from demoted old active player, saw=$shortsEventsDuringSwapB",
                shortsEventsDuringSwapB.none { it["type"] == "state" && it["status"] == KtuberMedia3Engine.STATUS_PAUSED },
            )
            assertTrue(
                "Swap MUST NEVER emit demoted old textureId (101L) on active shorts, saw=$shortsEventsDuringSwapB",
                shortsEventsDuringSwapB.none { it["textureId"] == 101L },
            )
            val stateStatusesB = shortsEventsDuringSwapB
                .filter { it["type"] == "state" }
                .map { it["status"] }
            for (i in 1 until stateStatusesB.size) {
                assertTrue(
                    "State transitions must never emit consecutive duplicates, saw=$stateStatusesB",
                    stateStatusesB[i] != stateStatusesB[i - 1],
                )
            }

            // 4. Swipe BACK to Short A (currently demoted in standby) -> KTUBER_TTFF MUST retain A's codec & provider!
            loggedTtff.clear()
            events.clear()
            val actBackA = engine.activatePreparedShort(ActivatePreparedShortRequest(videoId = "swapInt_A", loop = true))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(true, actBackA["preDecodedHit"])
            assertEquals(101L, actBackA["textureId"])
            val ttffBackA = loggedTtff.lastOrNull { it.second.contains("swapInt_A") }
            assertNotNull("Expected KTUBER_TTFF on swipe-back hit for swapInt_A", ttffBackA)
            val parsedBackA = JSONObject(ttffBackA!!.second)
            assertTrue(parsedBackA.getBoolean("preDecodedHit"))
            assertEquals("c2.qti.vp9.activeA", parsedBackA.getString("codec"))
            assertEquals("InMemoryDash", parsedBackA.getString("sourceProvider"))
            assertTrue(parsedBackA.getBoolean("manifestCacheHit"))
            assertTrue(parsedBackA.getBoolean("poTokenPresent"))

            // 5. Fallback MISS (request swapInt_M while standby holds swapInt_B) -> stale standby MUST be stopped & cleared!
            assertTrue(engine.isStandbyShortsHoldingOrPreparing("swapInt_B"))
            val actMiss = engine.activatePreparedShort(ActivatePreparedShortRequest(videoId = "swapInt_M", loop = true))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(false, actMiss["preDecodedHit"])
            assertFalse(
                "Standby must no longer hold stale swapInt_B after miss",
                engine.isStandbyShortsHoldingOrPreparing("swapInt_B"),
            )
            val standbyAfterMiss = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)
            assertNotNull("Pooled standby ExoPlayer instance remains reusable", standbyAfterMiss)
            assertEquals("Stale standby player must be stopped to IDLE on miss", Player.STATE_IDLE, standbyAfterMiss!!.playbackState)
            assertNull("Stale standby player must clearMediaItems on miss", standbyAfterMiss.currentMediaItem)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `active Shorts resuming after its first frame does not abort in-flight standby preparation`() = runBlocking {
        val video = makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000)
        val active = makeManifest("activeShort", listOf(video))
        val standby = makeManifest("standbyShort", listOf(video))
        val standbyStarted = CountDownLatch(1)
        val releaseStandby = CompletableDeferred<Unit>()
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest(active.videoId, PlaybackRole.SHORTS, false)).thenReturn(active)
        whenever(extractor.getManifest(standby.videoId, PlaybackRole.SHORTS, false)).thenAnswer {
            standbyStarted.countDown()
            runBlocking { releaseStandby.await() }
            standby
        }
        val httpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(),
            cacheDir = tempFolder.newFolder("shorts_resume_race"),
            httpEngineOverride = httpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = extractor,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { true },
        )
        val scope = CoroutineScope(Dispatchers.Main.immediate)
        try {
            engine.playVideo(PlayVideoRequest("shorts", active.videoId, role = PlaybackRole.SHORTS, autoPlay = false))
            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            player.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val prepared = CompletableDeferred<Result<Map<String, Any?>>>()
            scope.launch {
                prepared.complete(runCatching { engine.prepareNextShort(PrepareNextShortRequest(standby.videoId)) })
            }
            assertTrue(standbyStarted.await(3, TimeUnit.SECONDS))
            engine.resume(KtuberMedia3Engine.SLOT_SHORTS)
            releaseStandby.complete(Unit)
            awaitMainCondition(3_000L) { prepared.isCompleted }
            assertTrue("Standby preparation must finish", prepared.isCompleted)
            assertEquals(standby.videoId, prepared.await().getOrThrow()["videoId"])
            val standbyPlayer = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)!!
            assertEquals(0f, standbyPlayer.volume, 0f)
            assertFalse(standbyPlayer.playWhenReady)
        } finally {
            releaseStandby.complete(Unit)
            scope.cancel()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `playVideo(main) aborts in-flight prepareNextShort, external cancellation unblocks isMainSlotLoading, and releaseStandbyShorts preserves main`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_cancel_and_abort")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }

        val standbyFetchStarted = CountDownLatch(1)
        val standbyManifestGate = CompletableDeferred<EngineStreamManifest>()
        val mainCancelFetchStarted = CountDownLatch(1)
        val mainCancelManifestGate = CompletableDeferred<EngineStreamManifest>()

        val mainManifest1 = makeManifest("mainAbort1", videos = listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000)))
        val standbyManifest = makeManifest("standbyAbort1", videos = listOf(makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000)))
        val feedManifest = makeManifest("feedAfterCancel", videos = listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000)))

        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("mainAbort1", PlaybackRole.WATCH)).thenReturn(mainManifest1)
        whenever(mockExtractor.getManifest("mainAbort1", PlaybackRole.WATCH, false)).thenReturn(mainManifest1)
        whenever(mockExtractor.getCachedManifest("standbyAbort1", PlaybackRole.SHORTS)).thenReturn(null)
        whenever(mockExtractor.getManifest("standbyAbort1", PlaybackRole.SHORTS, false)).thenAnswer {
            standbyFetchStarted.countDown()
            runBlocking { standbyManifestGate.await() }
        }
        whenever(mockExtractor.getCachedManifest("mainCancelMe", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("mainCancelMe", PlaybackRole.WATCH, false)).thenAnswer {
            mainCancelFetchStarted.countDown()
            runBlocking { mainCancelManifestGate.await() }
        }
        whenever(mockExtractor.getManifest("feedAfterCancel", PlaybackRole.WATCH, false)).thenReturn(feedManifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { false },
        )
        val scope = CoroutineScope(Dispatchers.Main.immediate)

        try {
            // 1. Start prepareNextShort suspended on IO, then start Watch video on "main" -> standby MUST abort!
            val standbyCancelled = AtomicBoolean(false)
            scope.launch {
                try {
                    engine.prepareNextShort(PrepareNextShortRequest(videoId = "standbyAbort1"))
                } catch (_: kotlinx.coroutines.CancellationException) {
                    standbyCancelled.set(true)
                }
            }
            assertTrue(standbyFetchStarted.await(3, TimeUnit.SECONDS))
            assertTrue(engine.isStandbyShortsHoldingOrPreparing("standbyAbort1"))

            // Opening Watch video on "main" pauses other slots (setting pausedWhilePreparing on standby).
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "mainAbort1",
                    role = PlaybackRole.WATCH,
                    autoPlay = true,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // Release standby manifest gate -> prepareNextShort MUST abort cleanly without creating standby ExoPlayer!
            standbyManifestGate.complete(standbyManifest)
            awaitMainCondition(timeoutMs = 3_000L) { standbyCancelled.get() }
            assertTrue("In-flight prepareNextShort MUST abort when main Watch starts", standbyCancelled.get())
            assertNull("Aborted standby must NOT allocate a standby ExoPlayer", engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertFalse(
                "Aborted standby must clear isPreparingNewSource so ShortsPreloadController is unblocked",
                engine.isStandbyShortsHoldingOrPreparing("standbyAbort1"),
            )

            // 2. releaseStandbyShorts() releases standby player while keeping "main" intact.
            whenever(mockExtractor.getManifest("standbyAbort1", PlaybackRole.SHORTS, false)).thenReturn(standbyManifest)
            engine.prepareNextShort(PrepareNextShortRequest(videoId = "standbyAbort1"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNotNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertNotNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN))

            engine.releaseStandbyShorts()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertNotNull("releaseStandbyShorts MUST NOT dispose main Watch player", engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN))

            // 3. External cancellation of playVideo("main") (simulating onDetachedFromEngine) MUST clear
            // isPreparingNewSource / isMainSlotLoading so prefetchWatch is NOT permanently wedged!
            engine.stop(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val mainJob = scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "mainCancelMe",
                        role = PlaybackRole.WATCH,
                        autoPlay = true,
                    ),
                )
            }
            assertTrue(mainCancelFetchStarted.await(3, TimeUnit.SECONDS))
            assertTrue(engine.isMainSlotLoading())

            mainJob.cancel()
            mainCancelManifestGate.complete(mainManifest1)
            awaitMainCondition(timeoutMs = 3_000L) { !engine.isMainSlotLoading() }
            assertFalse("External cancellation must reset isMainSlotLoading() to false", engine.isMainSlotLoading())
            assertTrue(
                "prefetchWatch MUST succeed after externally cancelled playVideo(main)",
                engine.prefetchWatch(listOf("feedAfterCancel"), precacheFirst = false),
            )
        } finally {
            scope.cancel()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `buildMediaDataSourceFactory records standbyFirstByte callback without premature active T4_FirstByte`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_standby_first_byte")
        val payload = ByteArray(4096) { (it * 5).toByte() }
        val recordedUris = CopyOnWriteArrayList<String>()
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(247 to payload),
                recordedUris = recordedUris,
            )

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val customTelemetry = PlaybackTelemetry(logger = { _, _ -> })
        customTelemetry.startSession(KtuberMedia3Engine.SLOT_SHORTS, "activeOther")

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mock(),
            codecSelectorOverride = flagshipSelector,
            telemetryOverride = customTelemetry,
        )

        try {
            var currentSlot = KtuberMedia3Engine.SLOT_SHORTS_NEXT
            val standbyByteSeen = AtomicBoolean(false)
            val dsFactory = engine.buildMediaDataSourceFactory(
                slot = KtuberMedia3Engine.SLOT_SHORTS_NEXT,
                videoId = "standbyVid1",
                userAgent = "ua",
                useCache = true,
                slotProvider = { currentSlot },
                onStandbyFirstByte = { standbyByteSeen.set(true) },
            )
            val ds = dsFactory.createDataSource()
            val spec = DataSpec.Builder()
                .setUri("https://rr2---sn.googlevideo.com/videoplayback?itag=247&clen=${payload.size}")
                .setPosition(0L)
                .setLength(1024L)
                .setKey("ktuber:/v/standbyVid1/itag/247")
                .build()
            ds.open(spec)
            val buf = ByteArray(512)
            assertTrue(ds.read(buf, 0, buf.size) > 0)
            ds.close()

            assertTrue("Standby transfer MUST invoke onStandbyFirstByte", standbyByteSeen.get())
            assertNull(
                "Standby transfer MUST NOT pollute active shorts slot T4_FirstByte",
                customTelemetry.getSnapshot(KtuberMedia3Engine.SLOT_SHORTS)?.t4FirstByteMs,
            )

            // After swap to active slot, reading subsequent bytes records T4_FirstByte on "shorts"!
            customTelemetry.startSession(KtuberMedia3Engine.SLOT_SHORTS, "standbyVid1", preDecodedHit = true)
            currentSlot = KtuberMedia3Engine.SLOT_SHORTS
            val ds2 = dsFactory.createDataSource()
            ds2.open(spec)
            assertTrue(ds2.read(buf, 0, buf.size) > 0)
            ds2.close()
            assertNotNull(
                "Post-swap transfer (even from SimpleCache) MUST record T4_FirstByte on shorts",
                customTelemetry.getSnapshot(KtuberMedia3Engine.SLOT_SHORTS)?.t4FirstByteMs,
            )
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    private fun awaitCondition(timeoutMs: Long, condition: () -> Boolean) {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            if (condition()) return
            Thread.sleep(15L)
        }
    }

    private fun awaitMainCondition(timeoutMs: Long, condition: () -> Boolean) {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            Shadows.shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(25))
            if (condition()) return
            Thread.sleep(10L)
        }
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(25))
    }

    private fun makeVideoFormat(
        itag: Int,
        width: Int,
        height: Int,
        mimeType: String,
        codecs: String,
        bitrate: Int,
        fps: Int = 30,
        qualityLabel: String = "${minOf(width, height)}p",
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&clen=10000000",
        mimeType = mimeType,
        codecs = codecs,
        width = width,
        height = height,
        fps = fps,
        qualityLabel = qualityLabel,
        bitrate = bitrate,
        averageBitrate = bitrate,
        contentLength = 10_000_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 739),
        indexRange = ByteRange(740, 1499),
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun makeAudioFormat(
        itag: Int,
        trackId: String,
        lang: String,
        isDefault: Boolean = false,
        isAutoDubbed: Boolean = false,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&xtags=$trackId&clen=1500000",
        mimeType = "audio/mp4",
        codecs = "mp4a.40.2",
        width = null,
        height = null,
        fps = null,
        qualityLabel = null,
        bitrate = 131_000,
        averageBitrate = 128_000,
        contentLength = 1_500_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 631),
        indexRange = ByteRange(632, 1199),
        audioTrack = EngineAudioTrack(
            id = trackId,
            displayName = lang,
            languageCode = lang,
            isDefault = isDefault,
            isAutoDubbed = isAutoDubbed,
        ),
        isVideo = false,
        isAudio = true,
        isProgressive = false,
    )

    private fun makeManifest(
        videoId: String,
        videos: List<EngineStreamFormat>,
        audios: List<EngineStreamFormat> = emptyList(),
        visitorDataUsed: String? = null,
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
        fetchedAtMs = 1_000L,
        expiresAtMs = 21_600_000L,
        extractLatencyMs = 50L,
        protocol = "h3",
        visitorDataUsed = visitorDataUsed,
    )
}
