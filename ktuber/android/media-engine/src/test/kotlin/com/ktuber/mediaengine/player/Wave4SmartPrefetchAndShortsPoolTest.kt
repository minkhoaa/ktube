package com.ktuber.mediaengine.player

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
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
import androidx.media3.exoplayer.analytics.AnalyticsListener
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
import org.mockito.kotlin.argumentCaptor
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
    ) : BaseDataSource( true), HttpDataSource {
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

    @Test
    fun `WatchPreloadController isUnmeteredWifi strictly requires TRANSPORT_WIFI and NET_CAPABILITY_NOT_METERED`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val shadowCm = Shadows.shadowOf(cm)
        val activeNetwork = cm.activeNetwork!!

        val unmeteredWifiCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(unmeteredWifiCaps).addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        Shadows.shadowOf(unmeteredWifiCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        shadowCm.setNetworkCapabilities(activeNetwork, unmeteredWifiCaps)
        assertTrue(WatchPreloadController.isUnmeteredWifi(context))

        val meteredWifiCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(meteredWifiCaps).addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        shadowCm.setNetworkCapabilities(activeNetwork, meteredWifiCaps)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))

        val unmeteredCellCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(unmeteredCellCaps).addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
        Shadows.shadowOf(unmeteredCellCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        shadowCm.setNetworkCapabilities(activeNetwork, unmeteredCellCaps)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))

        val meteredCellCaps = ShadowNetworkCapabilities.newInstance()
        Shadows.shadowOf(meteredCellCaps).addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
        shadowCm.setNetworkCapabilities(activeNetwork, meteredCellCaps)
        assertFalse(WatchPreloadController.isUnmeteredWifi(context))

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
            supportsWebPoToken = true,
        )
        val manifest2 = makeManifest(
            videoId = "watchVid002",
            videos = listOf(sdr720p30),
            audios = listOf(enAudio),
            visitorDataUsed = "CgtWatchVisitorData==",
            supportsWebPoToken = false,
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

            isUnmeteredWifi.set(true)
            fetchedManifestIds.clear()
            assertTrue(controller.prefetchWatch(listOf("watchVid001", "watchVid002"), precacheFirst = false))
            awaitCondition(timeoutMs = 3_000L) { fetchedManifestIds.containsAll(listOf("watchVid001", "watchVid002")) }
            Thread.sleep(150L)
            assertTrue("precacheFirst=false MUST NOT download media bytes, saw=$recordedUris", recordedUris.isEmpty())

            for (position in listOf(0L, 17_000L)) {
                val direct = CompletableDeferred<EngineStreamManifest>()
                assertTrue(controller.prefetchWatch(listOf("watchVid001"), primaryStartPositionMs = position) {
                    direct.complete(it)
                })
                assertSame(manifest1, withTimeout(3_000L) { direct.await() })
                assertTrue(recordedUris.isEmpty())
            }

            fetchedManifestIds.clear()
            val callbacks = CopyOnWriteArrayList<String>()
            assertTrue(controller.prefetchWatch(listOf("watchVid001", "watchVid002", "watchVid003")))
            assertTrue(primaryOpenStarted.await(5, TimeUnit.SECONDS))
            assertTrue(controller.prefetchWatch(listOf("watchVid001")) { callbacks += "stale" })
            val generation = controller.currentGeneration()
            assertTrue(controller.prefetchWatch(listOf("watchVid001")) { callbacks += it.videoId })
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
                "Matching visitorDataUsed with supportsWebPoToken=true must allow &pot= injection on precache requests, saw=$recordedUris",
                recordedUris.any { it.contains("itag=247") && it.contains("range=0-751499") && it.contains("pot=") },
            )
            assertTrue(
                "Manifest with supportsWebPoToken=false must suppress &pot= even when visitorDataUsed matches, saw=$recordedUris",
                recordedUris.any { it.contains("itag=140") && it.contains("xtags=en.4") && !it.contains("pot=") },
            )
            assertEquals(247, controller.findPrecachedVideoStream(manifest1)?.itag)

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
            assertEquals(listOf("watchVid001"), callbacks.toList())
            val alternate = CompletableDeferred<EngineStreamManifest>()
            val requestsBeforeReplay = recordedUris.size
            assertTrue(controller.prefetchWatch(
                videoIds = listOf("watchVid001", "watchVid002"),
                onSecondaryHeadReady = { alternate.complete(it) },
            ))
            assertSame(manifest2, withTimeout(3_000) { alternate.await() })
            assertEquals(requestsBeforeReplay, recordedUris.size)

            simpleCache.removeResource(secondVideoKey)
            simpleCache.removeResource(secondAudioKey)
            fetchedManifestIds.clear()
            val queueReady = CompletableDeferred<EngineStreamManifest>()
            assertTrue(controller.prefetchWatch(
                videoIds = listOf("watchVid001", "watchVid002", "watchVid003"),
                primaryPrepared = true,
                onSecondaryHeadReady = { queueReady.complete(it) },
            ))
            assertSame(manifest2, withTimeout(3_000) { queueReady.await() })
            assertEquals(listOf("watchVid002"), fetchedManifestIds.toList())
            assertEquals(requestsBeforeReplay + 2, recordedUris.size)
            assertEquals(384L * 1024L, simpleCache.getCachedBytes(secondVideoKey, 0L, fullWindow))
            assertEquals(96L * 1024L, simpleCache.getCachedBytes(secondAudioKey, 0L, fullWindow))
            verify(mockExtractor, never()).getManifest("watchVid003", PlaybackRole.WATCH, false)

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

            assertFalse(engine.prefetchWatch(listOf("feedVid001", "feedVid002"), precacheFirst = true))
            verify(mockExtractor, never()).getManifest("feedVid001", PlaybackRole.WATCH, false)
            verify(mockExtractor, never()).getManifest("feedVid002", PlaybackRole.WATCH, false)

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

        val surface = android.view.Surface(android.graphics.SurfaceTexture(0))
        try {
            engine.setVideoSurface("main", surface)
            assertEquals(manifest.videoStreams, engine.getCachedManifestFormats("recentClip")?.videoStreams)
            assertNull(engine.getCachedManifestFormats("cacheMiss"))
            verify(mockExtractor, never()).getManifest("recentClip", PlaybackRole.WATCH, false)
            verify(mockExtractor, never()).getManifest("cacheMiss", PlaybackRole.WATCH, false)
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

            player.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            verify(poTokenProvider, never()).refreshIfNeededAsync()
            Shadows.shadowOf(Looper.getMainLooper()).idleFor(
                java.time.Duration.ofMillis(KtuberMedia3Engine.PO_TOKEN_POST_FRAME_DELAY_MS),
            )
            verify(poTokenProvider).refreshIfNeededAsync()
            assertSame(beforeFrame, player.trackSelectionParameters)

            engine.playVideo(PlayVideoRequest("main", "watchSteer1", autoPlay = false, startPositionMs = 15_500L))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertSame(player, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN))
            val coldParameters = player.trackSelectionParameters
            assertEquals(Int.MAX_VALUE, coldParameters.maxVideoHeight)
            assertEquals(Int.MAX_VALUE, coldParameters.maxVideoFrameRate)
            player.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertSame(coldParameters, player.trackSelectionParameters)
        } finally {
            engine.releaseAll()
            surface.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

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

        assertEquals(ShortsPreloadController.MIN_VIDEO_PRECACHE_BYTES, ShortsPreloadController.computeVideoPrecacheBytes(video244))
        assertEquals(739L + 1499L + (1_000_000L * 5L / 8L), ShortsPreloadController.computeVideoPrecacheBytes(video247))
        assertEquals(ShortsPreloadController.MAX_VIDEO_PRECACHE_BYTES, ShortsPreloadController.computeVideoPrecacheBytes(video302))
        assertEquals(300_000L, ShortsPreloadController.computeVideoPrecacheBytes(video247.copy(contentLength = 300_000L)))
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
            assertEquals(247, controller.selectPreferredShortsVideo(manifestBoth)?.itag)

            val manifestNo720p30 = manifestBoth.copy(videoStreams = listOf(video302, video244, video303))
            assertEquals(244, controller.selectPreferredShortsVideo(manifestNo720p30)?.itag)

            val manifest60Only = manifestBoth.copy(videoStreams = listOf(video302, video303))
            assertEquals(302, controller.selectPreferredShortsVideo(manifest60Only)?.itag)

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

    @Test
    fun `fast metered standby reads the cached head but opens the exact tail only after promotion`() = runBlocking {
        val video = makeVideoFormat(244, 854, 480, "video/webm", "vp9", 600_000)
        val audio = makeAudioFormat(140, "vi.4", "vi", isDefault = true)
        val manifest = makeManifest("fastMobile1", listOf(video), audios = listOf(audio))
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest(manifest.videoId, PlaybackRole.WATCH, false)).thenReturn(manifest)
        val requests = CopyOnWriteArrayList<String>()
        val head = 256 * 1024
        val bytes = ByteArray(head * 2) { (it % 251).toByte() }
        val http = object : HttpDataSource.Factory {
            override fun createDataSource() = FakeRangeHttpDataSource(mapOf(244 to bytes, 140 to bytes), requests)
            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>) = this
        }
        val fast = AtomicBoolean(true)
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock { on { getMedia3DataSourceFactory(any()) } doReturn http },
            poTokenProviderOverride = mock(), extractorOverride = extractor, codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { false }, isFastMeteredOverride = { fast.get() },
        )
        try {
            val ready = CompletableDeferred<EngineStreamManifest>()
            assertTrue(engine.prefetchWatch(listOf(manifest.videoId), preferredQualityHeight = 480) { ready.complete(it) })
            assertSame(manifest, withTimeout(5_000) { ready.await() })
            assertEquals(2, requests.size)
            assertTrue(requests.any { it.contains("itag=244") && it.contains("range=0-262143") })
            assertTrue(requests.any { it.contains("itag=140") && it.contains("range=0-65535") })
            fast.set(false)
            assertFalse(engine.prepareWatchStandby(PlayVideoRequest("main", manifest.videoId), manifest))
            for (promote in listOf(false, true)) {
                val gate = WatchStandbyUpstream()
                val source = engine.buildMediaDataSourceFactory(
                    KtuberMedia3Engine.SLOT_WATCH_NEXT, manifest.videoId, manifest.userAgent, standbyUpstream = gate,
                ).createDataSource()
                val key = InMemoryDashBuilder.buildCacheKey(manifest.videoId, video)
                val spec = DataSpec.Builder().setUri(video.url).setKey(key).setPosition(head - 1L).setLength(2L).build()
                val atTail = CompletableDeferred<Unit>()
                val read = async(Dispatchers.IO) {
                    try {
                        source.open(spec)
                        val buffer = ByteArray(1)
                        assertEquals(1, source.read(buffer, 0, 1))
                        assertEquals(bytes[head - 1], buffer[0])
                        atTail.complete(Unit)
                        assertEquals(1, source.read(buffer, 0, 1))
                        buffer[0]
                    } catch (_: java.io.InterruptedIOException) {
                        null
                    } finally {
                        source.close()
                    }
                }
                try {
                    withTimeout(3_000) { atTail.await() }
                    delay(30)
                    assertFalse(read.isCompleted)
                    assertEquals(2, requests.size)
                    if (promote) gate.promote() else gate.discard()
                    val tail = withTimeout(3_000) { read.await() }
                    if (promote) {
                        assertEquals(bytes[head], tail)
                        assertEquals(3, requests.size)
                        assertTrue(requests.last().contains("range=262144-262144"))
                    } else {
                        assertNull(tail)
                        assertEquals(2, requests.size)
                    }
                } finally {
                    gate.discard()
                }
            }
        } finally {
            engine.releaseAll()
        }
    }

    @Test
    fun `parking an open upstream suspends further reads until promotion or disposal`(): Unit = runBlocking {
        val gate = WatchStandbyUpstream(cacheOnly = false)
        val source = gate.wrap(FakeRangeHttpDataSource(mapOf(244 to byteArrayOf(1, 2, 3, 4)), mutableListOf()))
        val buffer = ByteArray(1)
        try {
            source.open(DataSpec(Uri.parse("https://example.com/video?itag=244")))
            assertEquals(1, source.read(buffer, 0, 1))
            for (i in 2..4) {
                gate.park()
                gate.park()
                val started = CompletableDeferred<Unit>()
                val read = async(Dispatchers.IO) {
                    started.complete(Unit)
                    try {
                        source.read(buffer, 0, 1)
                        buffer[0].toInt()
                    } catch (_: java.io.InterruptedIOException) {
                        -1
                    }
                }
                started.await()
                delay(30)
                assertFalse(read.isCompleted)
                if (i == 4) gate.discard() else gate.promote()
                assertEquals(if (i == 4) -1 else i, withTimeout(2_000) { read.await() })
            }
        } finally {
            gate.discard()
            source.close()
        }
    }

    @Test
    fun `a parked Watch redirect failure cannot open the origin until promotion`(): Unit = runBlocking {
        for (promote in listOf(true, false)) {
            val gate = WatchStandbyUpstream(cacheOnly = false)
            val edge = CompletableDeferred<Unit>()
            val fail = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            val http = object : HttpDataSource.Factory {
                override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>) = this
                override fun createDataSource() = FakeRangeHttpDataSource(
                    mapOf(244 to ByteArray(1024)), requests,
                    resolveUri = { it.buildUpon().authority("edge.googlevideo.com").build() },
                    onOpen = { url ->
                        if (url.startsWith("https://edge.")) {
                            edge.complete(Unit)
                            check(fail.await(3, TimeUnit.SECONDS))
                            throw IOException("stale edge")
                        }
                    },
                )
            }
            val engine = KtuberMedia3Engine(
                context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
                httpEngineOverride = mock { on { getMedia3DataSourceFactory(any()) } doReturn http },
                poTokenProviderOverride = mock(), extractorOverride = mock(), codecSelectorOverride = flagshipSelector,
            )
            try {
                val factory = engine.buildMediaDataSourceFactory("watch_next", "redirect", "UA", standbyUpstream = gate)
                fun load(position: Long): Long {
                    val source = factory.createDataSource()
                    try {
                        val opened = source.open(DataSpec.Builder()
                            .setUri("https://origin.googlevideo.com/videoplayback?itag=244&clen=1024")
                            .setPosition(position).setLength(1).build())
                        if (opened == 1L) {
                            assertEquals(1, source.read(ByteArray(1), 0, 1))
                        }
                        return opened
                    } catch (_: java.io.InterruptedIOException) {
                        return -1L
                    } finally {
                        source.close()
                    }
                }
                assertEquals(1L, load(0))
                val read = async(Dispatchers.IO) { load(16) }
                withTimeout(2_000) { edge.await() }
                gate.park()
                fail.countDown()
                delay(40)
                assertFalse(read.isCompleted)
                assertEquals(2, requests.size)
                if (promote) gate.promote() else gate.discard()
                assertEquals(if (promote) 1L else -1L, withTimeout(2_000) { read.await() })
                assertEquals(if (promote) 3 else 2, requests.size)
                if (promote) assertTrue(requests.last().startsWith("https://origin."))
            } finally {
                fail.countDown()
                gate.discard()
                engine.releaseAll()
            }
        }
    }

    @Test
    fun `touch during manifest extraction preserves the viewport request until playback joins`(): Unit = runBlocking {
        val manifest = makeManifest("pending0001", listOf(makeVideoFormat(244, 854, 480, "video/webm", "vp9", 600_000)))
        val started = CountDownLatch(1)
        val unblock = CountDownLatch(1)
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest(manifest.videoId, PlaybackRole.WATCH, false)).thenAnswer {
            started.countDown()
            check(unblock.await(5, TimeUnit.SECONDS))
            manifest
        }
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock(), poTokenProviderOverride = mock(), extractorOverride = extractor,
            codecSelectorOverride = flagshipSelector, isUnmeteredWifiOverride = { false }, isFastMeteredOverride = { false },
        )
        try {
            assertTrue(engine.prefetchWatch(listOf(manifest.videoId)))
            assertTrue(started.await(3, TimeUnit.SECONDS))
            val generation = engine.watchPreloadController.currentGeneration()
            assertTrue(engine.prefetchPointerDown(manifest.videoId))
            assertEquals(generation, engine.watchPreloadController.currentGeneration())
            unblock.countDown()
            verify(extractor).getManifest(manifest.videoId, PlaybackRole.WATCH, false)
        } finally {
            unblock.countDown()
            engine.releaseAll()
        }
    }

    @Test
    fun `Watch standby stops loading after a chunk and resumes normal buffering on promotion`() {
        var standby = true
        val control = KtuberMedia3Engine.buildLoadControlForSlot(KtuberMedia3Engine.SLOT_WATCH_NEXT) { standby }
        val id = androidx.media3.exoplayer.analytics.PlayerId.UNSET
        control.onPrepared(id)
        fun buffered(us: Long) = LoadControl.Parameters(
            id, Timeline.EMPTY, MediaSource.MediaPeriodId(0), 0L, us, 1f, !standby, false, C.TIME_UNSET,
        )
        assertTrue(control.shouldContinueLoading(buffered(0L)))
        assertFalse(control.shouldContinueLoading(buffered(5_000_000L)))
        standby = false
        assertTrue(control.shouldContinueLoading(buffered(5_000_000L)))
        control.onReleased(id)
    }

    @Test
    fun `Watch promotes only matching fresh online starts and rebinds the active player without a second prepare`() = runBlocking {
        val manifest = makeManifest(
            "watchWarm01", listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 800_000)),
            audios = listOf(makeAudioFormat(140, "vi.4", "vi", isDefault = true)),
        ).copy(expiresAtMs = System.currentTimeMillis() + 60_000)
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock {
                on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
                on { getMedia3DataSourceFactory(any()) } doReturn nonNetworkHttpFactory()
            },
            poTokenProviderOverride = mock(), extractorOverride = mock(),
            codecSelectorOverride = flagshipSelector, isUnmeteredWifiOverride = { true },
        )
        whenever(engine.extractor.getCachedManifest(manifest.videoId, PlaybackRole.WATCH)).thenReturn(manifest)
        val request = PlayVideoRequest("main", manifest.videoId, title = "Test")
        val next = KtuberMedia3Engine.SLOT_WATCH_NEXT
        val events = mutableListOf<Map<String, Any?>>()
        val active = mutableListOf<ExoPlayer>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) { events += event }
            override fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {
                if (slot == "main") active += player
            }
        })
        val surface = android.view.Surface(android.graphics.SurfaceTexture(0))
        val replacement = android.view.Surface(android.graphics.SurfaceTexture(1))
        try {
            val main = engine.getOrCreatePlayer("main")
            engine.setSlotTextureId("main", 77L)
            engine.setVideoSurface(next, surface, 88L)
            assertFalse(engine.prepareWatchStandby(request, manifest.copy(isLive = true)))
            assertFalse(engine.prepareWatchStandby(request, manifest.copy(expiresAtMs = 0L)))
            assertTrue(engine.prepareWatchStandby(request, manifest))
            val standby = engine.getPlayerOrNull(next)!!
            assertFalse(standby.playWhenReady)
            assertEquals(0f, standby.volume, 0f)
            assertNull(engine.getSlotSnapshot("main"))
            standby.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue(events.none { it["type"] == "firstFrame" })
            val hint = events.single { it["type"] == "standbyTexture" }
            assertEquals(next, hint["slot"])
            assertEquals(88L, hint["textureId"])
            assertNull(engine.telemetry.getSnapshot("main"))
            assertEquals(true, engine.getSlotSnapshot(next)?.get("isFirstFrameRendered"))
            engine.clearVideoSurface(next, surface)
            assertNull(engine.tryActivateWatch(request) { error("detached surface") })
            engine.setVideoSurface(next, replacement, 88L)
            standby.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(false, engine.getSlotSnapshot(next)?.get("isFirstFrameRendered"))
            standby.analyticsCollector.onRenderedFirstFrame(replacement, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(true, engine.getSlotSnapshot(next)?.get("isFirstFrameRendered"))
            for (miss in listOf(
                request.copy(videoId = "other"), request.copy(startPositionMs = 10_000L),
                request.copy(forceRefresh = true), request.copy(role = PlaybackRole.LIVE),
                request.copy(preferVietnameseAudio = false), request.copy(preferredQualityHeight = 480),
                request.copy(localUri = "file:///sdcard/video.mp4"), request.copy(isAudioOnly = true),
            )) {
                assertNull(engine.tryActivateWatch(miss) { error("must not swap") })
                assertSame(main, engine.getPlayerOrNull("main"))
            }
            whenever(engine.extractor.getCachedManifest(manifest.videoId, PlaybackRole.WATCH)).thenReturn(null)
            assertNull(engine.tryActivateWatch(request) { error("network invalidated the manifest") })
            whenever(engine.extractor.getCachedManifest(manifest.videoId, PlaybackRole.WATCH)).thenReturn(manifest)
            var swaps = 0
            val corrected = request.copy(title = "Corrected", author = "Author", thumbnailUrl = "https://example.com/art")
            val hit = engine.tryActivateWatch(corrected) { swaps++ }!!
            assertEquals(1, swaps)
            val item = standby.currentMediaItem!!
            assertEquals(manifest.videoId, item.mediaId)
            assertEquals(corrected.title, item.mediaMetadata.title)
            assertEquals(corrected.author, item.mediaMetadata.artist)
            assertEquals(corrected.thumbnailUrl, item.mediaMetadata.artworkUri.toString())
            assertEquals(true, hit["preDecodedHit"])
            assertEquals(88L, hit["textureId"])
            assertEquals(standby.isPlaying, hit["isPlaying"])
            assertEquals(true, (hit["telemetry"] as Map<*, *>)["preDecodedHit"])
            assertSame(standby, active.last())
            assertSame(standby, engine.getPlayerOrNull("main"))
            assertSame(main, engine.getPlayerOrNull(next))
            assertTrue(standby.playWhenReady)
            assertEquals(1f, standby.volume, 0f)
            val frame = events.single { it["type"] == "firstFrame" }
            assertEquals(hit["playGeneration"], frame["playGeneration"])
            assertEquals("main", frame["slot"])
            assertEquals(88L, frame["textureId"])
            engine.disposeSlot(next)
            assertTrue(standby.playWhenReady)
        } finally {
            engine.releaseAll()
            replacement.release()
            surface.release()
        }
    }

    @Test
    fun `alternate waits for primary frame and promotes its own cached texture only on a matching tap`() =
        checkAlternatePromotion(quickReturn = false)

    @Test
    fun `quick return keeps a paused alternate under the original policy after primary promotion`() =
        checkAlternatePromotion(quickReturn = true)

    private fun checkAlternatePromotion(quickReturn: Boolean): Unit = runBlocking {
        val first = makeManifest(
            "primary0001", listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 800_000)),
        ).copy(expiresAtMs = System.currentTimeMillis() + 60_000)
        val second = first.copy(videoId = "second00001")
        val wifi = AtomicBoolean(true)
        val fast = AtomicBoolean(true)
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock {
                on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
                on { getMedia3DataSourceFactory(any()) } doReturn nonNetworkHttpFactory()
            },
            poTokenProviderOverride = mock(), extractorOverride = mock(), codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { wifi.get() }, isFastMeteredOverride = { fast.get() },
        )
        val next = KtuberMedia3Engine.SLOT_WATCH_NEXT
        val alternate = KtuberMedia3Engine.SLOT_WATCH_ALTERNATE
        val primarySurface = android.view.Surface(android.graphics.SurfaceTexture(0))
        val secondSurface = android.view.Surface(android.graphics.SurfaceTexture(1))
        val request = PlayVideoRequest("main", second.videoId)
        try {
            engine.setVideoSurface(next, primarySurface, 11L)
            engine.setVideoSurface(alternate, secondSurface, 22L)
            assertTrue(engine.prepareWatchStandby(request.copy(videoId = first.videoId), first))
            assertFalse(engine.prepareWatchStandby(request, second, alternate = true))
            val primary = engine.getPlayerOrNull(next)!!
            primary.analyticsCollector.onRenderedFirstFrame(primarySurface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            wifi.set(false)
            assertFalse(engine.prepareWatchStandby(request, second, alternate = true))
            wifi.set(true)
            assertTrue(engine.prepareWatchStandby(request, second, alternate = true))
            val standby = engine.getPlayerOrNull(alternate)!!
            standby.analyticsCollector.onRenderedFirstFrame(secondSurface, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(next, engine.watchStandbySlot(first.videoId))
            assertEquals(alternate, engine.watchStandbySlot(second.videoId))
            assertNull(engine.getSlotSnapshot("main"))
            whenever(engine.extractor.getCachedManifest(second.videoId, PlaybackRole.WATCH)).thenReturn(second)
            assertNull(engine.retainedWatch(true, 0))
            whenever(engine.extractor.getCachedManifest(first.videoId, PlaybackRole.WATCH)).thenReturn(first)
            if (quickReturn) {
                assertNotNull(engine.tryActivateWatch(request.copy(videoId = first.videoId)) {})
                engine.disposeSlot(next)
                assertTrue(primary.playWhenReady)
                assertFalse(standby.playWhenReady)
                assertSame(primary, engine.getPlayerOrNull("main"))
                assertEquals(KtuberMedia3Engine.RetainedWatch(alternate, second.videoId, false), engine.retainedWatch(true, 0))
                assertNull(engine.retainedWatch(false, 0))
                assertNull(engine.retainedWatch(true, 480))
                wifi.set(false)
                assertEquals(KtuberMedia3Engine.RetainedWatch(alternate, second.videoId, false), engine.retainedWatch(true, 0))
                fast.set(false)
                assertNull(engine.retainedWatch(true, 0))
                fast.set(true)
                wifi.set(true)
                whenever(engine.extractor.getCachedManifest(second.videoId, PlaybackRole.WATCH)).thenReturn(null)
                assertNull(engine.retainedWatch(true, 0))
                whenever(engine.extractor.getCachedManifest(second.videoId, PlaybackRole.WATCH)).thenReturn(second)
            }
            assertNull(engine.tryActivateWatch(request.copy(startPositionMs = 10_000)) { error("changed history") })
            val hit = engine.tryActivateWatch(request) {}!!
            assertEquals(true, hit["preDecodedHit"])
            assertEquals(22L, hit["textureId"])
            assertSame(standby, engine.getPlayerOrNull("main"))
            assertFalse(primary.playWhenReady)
            if (!quickReturn) {
                assertEquals(KtuberMedia3Engine.RetainedWatch(next, first.videoId, false), engine.retainedWatch(true, 0))
            }
            assertFalse(engine.canPrepareAlternateWatch())
            engine.disposeSlot(next)
            engine.disposeSlot(alternate)
            assertTrue(standby.playWhenReady)
        } finally {
            engine.releaseAll()
            primarySurface.release()
            secondSurface.release()
        }
    }

    @Test
    fun `rapid returns restart the existing decoder but await a fresh frame for each generation`() =
        checkRapidReturn(rewindBeforeTap = false)

    @Test
    fun `a parked player can predecode a new zero frame only while the other player is playing`() =
        checkRapidReturn(rewindBeforeTap = true)

    @Test
    fun `promotion during a parked rewind needs one seek and waits for the new callback`() =
        checkRapidReturn(rewindBeforeTap = true, stillBuffering = true)

    private fun checkRapidReturn(rewindBeforeTap: Boolean, stillBuffering: Boolean = false): Unit = runBlocking {
        val a = makeManifest(
            "returnA0001", listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 800_000)),
        ).copy(expiresAtMs = System.currentTimeMillis() + 60_000)
        val b = a.copy(videoId = "returnB0001")
        fun playerFor(id: String): ExoPlayer {
            val item = MediaItem.Builder().setMediaId(id).build()
            return mock {
                on { playbackLooper } doReturn Looper.getMainLooper()
                on { currentMediaItem } doReturn item
                on { currentTimeline } doReturn sourceTimeline(item)
                on { currentTracks } doReturn Tracks.EMPTY
                on { videoSize } doReturn VideoSize.UNKNOWN
                on { trackSelectionParameters } doReturn TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
                on { playbackParameters } doReturn PlaybackParameters.DEFAULT
                on { playbackState } doReturn Player.STATE_READY
                on { isCurrentMediaItemSeekable } doReturn true
                on { currentPosition } doReturn 350L
            }
        }
        val primary = playerFor(a.videoId)
        val alternate = playerFor(b.videoId)
        val players = ArrayDeque(listOf(primary, alternate))
        val wifi = AtomicBoolean(true)
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock {
                on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
                on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
            },
            poTokenProviderOverride = mock(), extractorOverride = mock(), codecSelectorOverride = flagshipSelector,
            playerFactoryOverride = { players.removeFirst() }, isUnmeteredWifiOverride = { wifi.get() },
        )
        val surfaceA = android.view.Surface(android.graphics.SurfaceTexture(0))
        val surfaceB = android.view.Surface(android.graphics.SurfaceTexture(1))
        val events = mutableListOf<Map<String, Any?>>()
        val bound = mutableListOf<ExoPlayer>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) { events += event }
            override fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {
                if (slot == "main") bound += player
            }
        })
        val request = PlayVideoRequest("main", a.videoId)
        val next = KtuberMedia3Engine.SLOT_WATCH_NEXT
        val other = KtuberMedia3Engine.SLOT_WATCH_ALTERNATE
        fun analytics(player: ExoPlayer): AnalyticsListener {
            val listener = argumentCaptor<AnalyticsListener>()
            verify(player).addAnalyticsListener(listener.capture())
            return listener.firstValue
        }
        try {
            for (manifest in listOf(a, b)) {
                whenever(engine.extractor.getCachedManifest(manifest.videoId, PlaybackRole.WATCH)).thenReturn(manifest)
            }
            engine.setVideoSurface(next, surfaceA, 11L)
            engine.setVideoSurface(other, surfaceB, 22L)
            assertTrue(engine.prepareWatchStandby(request, a))
            val callback = analytics(primary)
            val event = primary.frameEvent()
            callback.onRenderedFirstFrame(event, surfaceA, SystemClock.elapsedRealtime())
            val requestB = request.copy(videoId = b.videoId)
            assertTrue(engine.prepareWatchStandby(requestB, b, alternate = true))
            analytics(alternate).onRenderedFirstFrame(alternate.frameEvent(), surfaceB, SystemClock.elapsedRealtime())
            val first = engine.tryActivateWatch(request) {}!!
            engine.disposeSlot(next)
            val second = engine.tryActivateWatch(requestB) {}!!
            assertEquals(KtuberMedia3Engine.RetainedWatch(other, a.videoId, true), engine.retainedWatch(true, 0))
            verify(primary, never()).stop()
            verify(primary, never()).seekTo(0L)
            assertNull(engine.tryActivateWatch(request.copy(startPositionMs = 15000)) { error("resume") })
            wifi.set(false)
            assertNull(engine.tryActivateWatch(request) { error("metered") })
            wifi.set(true)
            whenever(alternate.isPlaying).thenReturn(rewindBeforeTap)
            val oldFrame = SystemClock.elapsedRealtime() - 1
            Shadows.shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(110))
            if (rewindBeforeTap) {
                verify(primary).seekTo(0L)
                whenever(primary.currentPosition).thenReturn(0L)
                callback.onRenderedFirstFrame(event, surfaceA, oldFrame)
                assertEquals(false, engine.getSlotSnapshot(other)?.get("isFirstFrameRendered"))
                if (stillBuffering) whenever(primary.playbackState).thenReturn(Player.STATE_BUFFERING)
                else callback.onRenderedFirstFrame(event, surfaceA, SystemClock.elapsedRealtime())
                assertEquals(2, events.count { it["type"] == "firstFrame" })
                whenever(alternate.isPlaying).thenReturn(false)
            } else verify(primary, never()).seekTo(0L)
            val returned = engine.tryActivateWatch(request) {}!!
            verify(primary).seekTo(0L)
            assertEquals(listOf(primary, alternate, primary), bound)
            val prepared = rewindBeforeTap && !stillBuffering
            assertEquals(prepared, returned["preDecodedHit"])
            assertEquals(prepared, returned["firstFrameRendered"])
            if (!prepared) {
                assertNull(returned["telemetry"])
                callback.onRenderedFirstFrame(event, surfaceA, oldFrame)
                callback.onRenderedFirstFrame(event, surfaceB, SystemClock.elapsedRealtime())
                assertEquals(2, events.count { it["type"] == "firstFrame" })
            }
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            callback.onRenderedFirstFrame(event, surfaceA, SystemClock.elapsedRealtime())
            whenever(primary.playbackState).thenReturn(Player.STATE_READY)
            whenever(primary.currentPosition).thenReturn(350L)
            val corrected = request.copy(title = "New A", author = "New artist", thumbnailUrl = "https://example.com/a")
            val replay = engine.tryActivateWatch(corrected) { error("same ID must not swap surfaces") }!!
            assertEquals(false, replay["firstFrameRendered"])
            val sameTick = SystemClock.elapsedRealtime()
            callback.onRenderedFirstFrame(event, surfaceA, sameTick)
            assertEquals(3, events.count { it["type"] == "firstFrame" })
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            callback.onRenderedFirstFrame(event, surfaceA, sameTick)
            val updated = argumentCaptor<MediaItem>()
            verify(primary, org.mockito.kotlin.atLeastOnce()).replaceMediaItem(org.mockito.kotlin.eq(0), updated.capture())
            assertEquals(a.videoId, updated.lastValue.mediaId)
            assertEquals(corrected.title, updated.lastValue.mediaMetadata.title)
            assertEquals(corrected.author, updated.lastValue.mediaMetadata.artist)
            assertEquals(corrected.thumbnailUrl, updated.lastValue.mediaMetadata.artworkUri.toString())
            val generations = listOf(first, second, returned, replay).map { it["playGeneration"] as Long }
            assertTrue(generations.zipWithNext().all { (from, to) -> to > from })
            assertEquals(generations, events.filter { it["type"] == "firstFrame" }.map { it["playGeneration"] })
            verify(primary).prepare()
            verify(alternate).prepare()
            SystemClock.sleep(KtuberMedia3Engine.QUICK_RETURN_MS + 1L)
            assertNull(engine.tryActivateWatch(requestB) { error("expired") })
            engine.seekTo("main", 90_000L)
            assertNull(engine.tryActivateWatch(request) { error("manual seek") })
        } finally {
            engine.releaseAll()
            surfaceA.release()
            surfaceB.release()
        }
    }

    @Test
    fun `resume standby requires an unchanged in-range history position and unmetered wifi`(): Unit = runBlocking {
        val manifest = makeManifest(
            "resumeWarm1", listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 800_000)),
        ).copy(expiresAtMs = System.currentTimeMillis() + 60_000)
        val wifi = AtomicBoolean(false)
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext<Context>(), cacheDir = tempFolder.newFolder(),
            httpEngineOverride = mock {
                on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
                on { getMedia3DataSourceFactory(any()) } doReturn nonNetworkHttpFactory()
            },
            poTokenProviderOverride = mock(), extractorOverride = mock(), codecSelectorOverride = flagshipSelector,
            isUnmeteredWifiOverride = { wifi.get() }, isFastMeteredOverride = { true },
        )
        whenever(engine.extractor.getCachedManifest(manifest.videoId, PlaybackRole.WATCH)).thenReturn(manifest)
        val request = PlayVideoRequest("main", manifest.videoId, startPositionMs = 17_000L)
        val surface = android.view.Surface(android.graphics.SurfaceTexture(0))
        val next = KtuberMedia3Engine.SLOT_WATCH_NEXT
        try {
            engine.setVideoSurface(next, surface, 44L)
            assertFalse(engine.prepareWatchStandby(request, manifest))
            wifi.set(true)
            assertFalse(engine.prepareWatchStandby(request.copy(startPositionMs = manifest.durationMs), manifest))
            assertTrue(engine.prepareWatchStandby(request, manifest))
            val standby = engine.getPlayerOrNull(next)!!
            assertEquals(17_000L, standby.currentPosition)
            assertNull(engine.tryActivateWatch(request.copy(startPositionMs = 0L)) { error("history cleared") })
            assertNull(engine.tryActivateWatch(request.copy(startPositionMs = 21_000L)) { error("history advanced") })
            assertNotNull(engine.tryActivateWatch(request) {})
            assertSame(standby, engine.getPlayerOrNull("main"))
        } finally {
            engine.releaseAll()
            surface.release()
        }
    }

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
            val surfaceA = android.view.Surface(android.graphics.SurfaceTexture(0))
            val surfaceB = android.view.Surface(android.graphics.SurfaceTexture(1))
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_SHORTS, surfaceA, 101L)
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_SHORTS_NEXT, surfaceB, 102L)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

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

            engine.setPlaybackRate("shorts", 1.5)
            val speedsOnStart = mutableListOf<Float>()
            fun observeStarts(player: ExoPlayer) {
                player.addListener(object : Player.Listener {
                    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                        if (playWhenReady) speedsOnStart += player.playbackParameters.speed
                    }
                })
            }
            observeStarts(player1)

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

            observeStarts(player2)
            player2.analyticsCollector.onVideoDecoderInitialized(
                "c2.qti.vp9.decoder",
                10L,
                5L,
            )
            player2.analyticsCollector.onRenderedFirstFrame(surfaceB, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val standbyFirstFrame = events.lastOrNull {
                it["type"] == "firstFrame" && it["slot"] == KtuberMedia3Engine.SLOT_SHORTS_NEXT
            }
            assertNotNull("Expected firstFrame on shorts_next", standbyFirstFrame)
            assertEquals("shortPool_B", standbyFirstFrame!!["videoId"])
            assertEquals(102L, standbyFirstFrame["textureId"])
            assertEquals(prepB["playGeneration"], standbyFirstFrame["playGeneration"])
            assertTrue(
                "Standby pre-decode must NOT emit premature KTUBER_TTFF log before user swipes",
                loggedTtff.none { it.first == PlaybackTelemetry.LOG_TAG && it.second.contains("shortPool_B") },
            )

            val prepBAgain = engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortPool_B"))
            assertEquals(true, prepBAgain["alreadyReady"])
            assertEquals(102L, prepBAgain["textureId"])

            assertTrue(engine.isStandbyShortsHoldingOrPreparing("shortPool_B"))
            engine.preloadShorts(listOf("shortPool_B", "shortPool_C"))
            verify(mockExtractor).prefetchManifest("shortPool_C", PlaybackRole.SHORTS)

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

            assertSame("Player 2 must now be active 'shorts'", player2, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS))
            assertSame("Player 1 must now be standby 'shorts_next'", player1, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertEquals(102L, engine.getSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS))
            assertEquals(101L, engine.getSlotTextureId(KtuberMedia3Engine.SLOT_SHORTS_NEXT))

            assertFalse("Old active Short must be paused after swap", player1.playWhenReady)
            assertEquals("Old active Short must be muted after swap", 0f, player1.volume, 0.001f)
            assertTrue("Newly activated Short must play immediately", player2.playWhenReady)
            assertEquals("Newly activated Short must restore volume=1f", 1f, player2.volume, 0.001f)
            assertEquals(Player.REPEAT_MODE_ONE, player2.repeatMode)

            val ttffBEntry = loggedTtff.lastOrNull { it.second.contains("shortPool_B") }
            assertNotNull("Expected KTUBER_TTFF log for pre-decoded Short B activation", ttffBEntry)
            assertEquals(PlaybackTelemetry.LOG_TAG, ttffBEntry!!.first)
            val parsedB = JSONObject(ttffBEntry.second)
            assertEquals("shorts", parsedB.getString("slot"))
            assertEquals("shortPool_B", parsedB.getString("videoId"))
            assertTrue("KTUBER_TTFF MUST record preDecodedHit = true", parsedB.getBoolean("preDecodedHit"))
            assertEquals(5L, parsedB.getLong("decoderInitDurationMs"))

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

            assertEquals(listOf(1.5f), speedsOnStart)
            assertEquals(1f, player1.playbackParameters.speed, 0f)
            engine.setPlaybackRate("shorts", 1.0)

            val prepC = engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortPool_C"))
            assertEquals(101L, prepC["textureId"])
            assertEquals("Pool MUST NEVER exceed 2 Shorts ExoPlayers", 2, createdShortsPlayers.size)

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

            awaitMainCondition(3_000) {
                player1.currentMediaItem?.mediaId == "shortPool_C" && !player1.currentTracks.isEmpty
            }
            player1.analyticsCollector.onRenderedFirstFrame(surfaceA, SystemClock.elapsedRealtime())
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

            assertEquals(listOf(1.5f, 1f), speedsOnStart)
            engine.setPlaybackRate("shorts", 1.25)
            engine.setPlaybackRate("shorts", 2.0)
            engine.setPlaybackRate("shorts", 1.25)
            for (next in listOf("shortPool_D", "shortPool_B")) {
                engine.prepareNextShort(PrepareNextShortRequest(videoId = next))
                engine.activatePreparedShort(ActivatePreparedShortRequest(videoId = next))
            }
            assertEquals(listOf(1.5f, 1f, 1.25f, 1.25f), speedsOnStart)

            val activateMiss = engine.activatePreparedShort(
                ActivatePreparedShortRequest(videoId = "shortPool_M", loop = true),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertEquals(false, activateMiss["preDecodedHit"])
            assertEquals("shortPool_M", activateMiss["videoId"])
            assertEquals(101L, activateMiss["textureId"])
            assertSame(player1, engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS))
            assertEquals(1.25f, player1.playbackParameters.speed, 0f)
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

    @Test
    fun `Watch handoff returns past both deadlines when blocked writer outlives them and tracks writer cleanup`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cache = SimpleCache(tempFolder.newFolder(), LeastRecentlyUsedCacheEvictor(8L shl 20), StandaloneDatabaseProvider(context))
        val video = makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 500_000)
        val payload = ByteArray(1024 * 1024)
        val writerEntered = CountDownLatch(1)
        val releaseWriter = CountDownLatch(1)
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeRangeHttpDataSource(
                mediaBytesByItag = mapOf(video.itag to payload),
                recordedUris = CopyOnWriteArrayList(),
                beforeRead = { _, position ->
                    if (position >= 64 * 1024) {
                        writerEntered.countDown()
                        try {
                            releaseWriter.await(5, TimeUnit.SECONDS)
                        } catch (_: InterruptedException) {
                            while (releaseWriter.count > 0) {
                                try {
                                    releaseWriter.await(5, TimeUnit.SECONDS)
                                } catch (_: InterruptedException) {
                                }
                            }
                        }
                    }
                },
                maxReadBytes = 64 * 1024,
            )
            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("stuckVid", PlaybackRole.WATCH, false)).thenReturn(makeManifest("stuckVid", listOf(video)))
        val controller = WatchPreloadController(
            context, extractor, mock { on { getMedia3DataSourceFactory(any()) } doReturn httpFactory },
            mock(), cache, flagshipSelector, isUnmeteredWifiProvider = { true },
        )
        try {
            assertTrue(controller.prefetchWatch(listOf("stuckVid")))
            assertTrue(writerEntered.await(5, TimeUnit.SECONDS))
            assertTrue("Writer must be tracked while blocked", controller.outstandingWriterCount() >= 1)
            assertTrue("stuckVid" in controller.getOutstandingWriterVideoIds())

            val startNs = System.nanoTime()
            controller.handoffOrCancelForPlayback("stuckVid", maxWaitMs = 20L)
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs)
            assertTrue("Handoff must NOT block on stuck writer (took ${elapsedMs}ms)", elapsedMs < 1_000L)

            assertTrue("Blocked writer must remain tracked after handoff timeout", controller.outstandingWriterCount() >= 1)
            assertTrue("stuckVid" in controller.getOutstandingWriterVideoIds())

            releaseWriter.countDown()
            awaitCondition(3_000L) { controller.outstandingWriterCount() == 0 }
            assertEquals(0, controller.outstandingWriterCount())
            assertTrue(controller.getOutstandingWriterVideoIds().isEmpty())
        } finally {
            releaseWriter.countDown()
            controller.release()
            cache.release()
        }
    }

    @Test
    fun prefetchHistoryIsBoundedAndPinsActiveIdsUntilRelease() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cache = SimpleCache(tempFolder.newFolder(), LeastRecentlyUsedCacheEvictor(8L shl 20), StandaloneDatabaseProvider(context))
        val extractor = mock<InnerTubeExtractor>()
        val http = mock<UnifiedHttpEngine>()
        val started = CountDownLatch(2)
        val unblock = CountDownLatch(1)
        whenever(extractor.getManifest(any(), any(), any(), any())).thenAnswer {
            started.countDown()
            unblock.await(10, TimeUnit.SECONDS)
            throw kotlinx.coroutines.CancellationException("cancelled")
        }
        val watch = WatchPreloadController(context, extractor, http, mock(), cache, flagshipSelector)
        val shorts = ShortsPreloadController(extractor, http, mock(), cache, flagshipSelector)
        try {
            watch.prefetchWatch(listOf("watch"), precacheFirst = false)
            shorts.preloadShorts(listOf("short"))
            assertTrue(started.await(3, TimeUnit.SECONDS))
            repeat(10_000) {
                watch.markPrepared("id$it")
                shorts.markFrameReady("id$it")
            }
            assertEquals(256, watch.getPrefetchStages().size)
            assertEquals(256, shorts.getPrefetchStages().size)
            assertNull(watch.getPrefetchStage("id0"))
            assertNull(shorts.getPrefetchStage("id0"))
            assertEquals(PrefetchStage.PREPARED, watch.getPrefetchStage("id9999"))
            assertEquals(PrefetchStage.FRAME_READY, shorts.getPrefetchStage("id9999"))
            assertEquals(PrefetchStage.EXTRACTING, watch.getPrefetchStage("watch"))
            assertEquals(PrefetchStage.EXTRACTING, shorts.getPrefetchStage("short"))
            watch.cancelActivePreloads()
            shorts.cancelActivePreloads()
            assertEquals(PrefetchStage.CANCELLED, watch.getPrefetchStage("watch"))
            assertEquals(PrefetchStage.CANCELLED, shorts.getPrefetchStage("short"))
        } finally {
            unblock.countDown()
            watch.release()
            shorts.release()
            cache.release()
        }
        watch.markPrepared("late")
        shorts.markFrameReady("late")
        assertTrue(watch.getPrefetchStages().isEmpty())
        assertTrue(shorts.getPrefetchStages().isEmpty())
    }

    @Test
    fun lateCancellationCannotOverwriteNewExtractionForSameId() {
        val generation = java.util.concurrent.atomic.AtomicLong(1)
        val stages = PrefetchStageHistory(Any(), generation)
        stages.pin(listOf("same"), 1)
        stages.set("same", PrefetchStage.EXTRACTING, 1)
        stages.cancelActive()
        generation.incrementAndGet()
        stages.pin(listOf("same"), 2)
        stages.set("same", PrefetchStage.EXTRACTING, 2)
        stages.set("same", PrefetchStage.CANCELLED, 1)
        assertEquals(PrefetchStage.EXTRACTING, stages.get("same"))
    }

    @Test
    fun `WatchPreloadController exposes ACCEPTED EXTRACTING CACHED and FAILED stages distinctly`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cache = SimpleCache(tempFolder.newFolder(), LeastRecentlyUsedCacheEvictor(8L shl 20), StandaloneDatabaseProvider(context))
        val gate = CompletableDeferred<EngineStreamManifest>()
        val extractingStarted = CountDownLatch(1)
        val extractor = mock<InnerTubeExtractor>()
        whenever(extractor.getManifest("stageOk", PlaybackRole.WATCH, false)).thenAnswer {
            extractingStarted.countDown()
            runBlocking { gate.await() }
        }
        whenever(extractor.getManifest("stageFail", PlaybackRole.WATCH, false)).thenThrow(RuntimeException("boom"))
        val controller = WatchPreloadController(
            context, extractor, mock { on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory() },
            mock(), cache, flagshipSelector, isUnmeteredWifiProvider = { false }, isFastMeteredProvider = { false },
        )
        try {
            assertTrue(controller.prefetchWatch(listOf("stageOk"), precacheFirst = false))
            assertTrue(extractingStarted.await(3, TimeUnit.SECONDS))
            assertEquals(PrefetchStage.EXTRACTING, controller.getPrefetchStage("stageOk"))

            gate.complete(makeManifest("stageOk", listOf(makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 500_000))))
            awaitCondition(3_000L) { controller.getPrefetchStage("stageOk") == PrefetchStage.CACHED }
            assertEquals(PrefetchStage.CACHED, controller.getPrefetchStage("stageOk"))

            assertTrue(controller.prefetchWatch(listOf("stageFail"), precacheFirst = false))
            awaitCondition(3_000L) { controller.getPrefetchStage("stageFail") == PrefetchStage.FAILED }
            assertEquals(PrefetchStage.FAILED, controller.getPrefetchStage("stageFail"))
        } finally {
            gate.cancel()
            controller.release()
            cache.release()
        }
    }

    @Test
    fun `activatePreparedShort with forceRefresh rejects standby reuse and forces fresh extraction`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_force_refresh")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val standbyManifest = makeManifest(
            videoId = "shortForceR",
            videos = listOf(makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_200_000)),
            audios = listOf(makeAudioFormat(140, "vi.4", "vi", isDefault = true)),
        )
        val refreshedManifest = standbyManifest.copy(title = "Refreshed Short")
        val mockExtractor = mock<InnerTubeExtractor>()
        whenever(mockExtractor.getCachedManifest("shortForceR", PlaybackRole.SHORTS)).thenReturn(standbyManifest)
        whenever(mockExtractor.getManifest("shortForceR", PlaybackRole.SHORTS, false)).thenReturn(standbyManifest)
        whenever(mockExtractor.getManifest("shortForceR", PlaybackRole.SHORTS, true)).thenReturn(refreshedManifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
            codecSelectorOverride = flagshipSelector,
        )
        try {
            val surfaceA = android.view.Surface(android.graphics.SurfaceTexture(0))
            val surfaceB = android.view.Surface(android.graphics.SurfaceTexture(1))
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_SHORTS, surfaceA, 201L)
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_SHORTS_NEXT, surfaceB, 202L)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            engine.prepareNextShort(PrepareNextShortRequest(videoId = "shortForceR"))
            val standbyPlayer = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)!!
            standbyPlayer.analyticsCollector.onRenderedFirstFrame(surfaceB, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue(engine.isStandbyShortsHoldingOrPreparing("shortForceR"))

            val result = engine.activatePreparedShort(
                ActivatePreparedShortRequest(videoId = "shortForceR", loop = true, forceRefresh = true),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertEquals("forceRefresh must reject standby reuse", false, result["preDecodedHit"])
            assertEquals("forceRefresh must not report standbyBufferingHit", false, result["standbyBufferingHit"])
            verify(mockExtractor).getManifest("shortForceR", PlaybackRole.SHORTS, true)
            assertFalse(engine.isStandbyShortsHoldingOrPreparing("shortForceR"))
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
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
            assertFalse(ShortsPreloadController.isLowFpsStream(video720p60NullFps))
            assertTrue(ShortsPreloadController.isLowFpsStream(video480p30))
            assertEquals(244, controller.selectPreferredShortsVideo(manifest)?.itag)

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
    fun `selectPreferredWatchVideo falls back to lowest available tier when no 360p stream exists`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_watch_fallback_360")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )
        val controller = WatchPreloadController(
            context = context,
            extractor = mock(),
            httpEngine = mock(),
            poTokenProvider = mock(),
            simpleCache = simpleCache,
            codecSelector = flagshipSelector,
        )
        try {
            val v480 = makeVideoFormat(244, 854, 480, "video/webm", "vp9", 600_000, fps = 30, qualityLabel = "480p")
            val v720 = makeVideoFormat(247, 1280, 720, "video/webm", "vp9", 1_200_000, fps = 30, qualityLabel = "720p")
            val manifest = makeManifest("onlyHighTier", listOf(v720, v480))
            assertNull(controller.selectPreferredWatchVideo(manifest, preferredQualityHeight = 360, fallbackToLowest = false))
            assertEquals(
                244,
                controller.selectPreferredWatchVideo(
                    manifest,
                    preferredQualityHeight = 360,
                    capStartupFps = true,
                    fallbackToLowest = true,
                )?.itag,
            )
            assertEquals(360, KtuberMedia3Engine.COLD_FAST_START_WIFI_MAX_HEIGHT)
            assertEquals(360, KtuberMedia3Engine.COLD_FAST_START_METERED_MAX_HEIGHT)
            assertEquals(360, KtuberMedia3Engine.COLD_FAST_START_LIVE_MAX_HEIGHT)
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
            val surfaceA = android.view.Surface(android.graphics.SurfaceTexture(0))
            val surfaceB = android.view.Surface(android.graphics.SurfaceTexture(1))
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_SHORTS, surfaceA, 101L)
            engine.setVideoSurface(KtuberMedia3Engine.SLOT_SHORTS_NEXT, surfaceB, 102L)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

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
            player1.analyticsCollector.onRenderedFirstFrame(surfaceA, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val prepB1 = engine.prepareNextShort(PrepareNextShortRequest(videoId = "swapInt_B"))
            assertEquals("alreadyReady must be false before Frame 0 renders", false, prepB1["alreadyReady"])
            val prepB2 = engine.prepareNextShort(PrepareNextShortRequest(videoId = "swapInt_B"))
            assertEquals("Fast-path alreadyReady must STILL be false before Frame 0 renders", false, prepB2["alreadyReady"])

            val player2 = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT)!!
            player2.analyticsCollector.onVideoDecoderInitialized("c2.qti.vp9.standbyB", 8L, 3L)
            player2.analyticsCollector.onRenderedFirstFrame(surfaceB, SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val prepB3 = engine.prepareNextShort(PrepareNextShortRequest(videoId = "swapInt_B"))
            assertEquals("alreadyReady must be true ONLY after Frame 0 rendered", true, prepB3["alreadyReady"])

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
            val surface = android.view.Surface(android.graphics.SurfaceTexture(0))
            engine.setVideoSurface("shorts", surface, 101L)
            engine.playVideo(PlayVideoRequest("shorts", active.videoId, role = PlaybackRole.SHORTS, autoPlay = false))
            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            player.analyticsCollector.onRenderedFirstFrame(surface, SystemClock.elapsedRealtime())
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

            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "mainAbort1",
                    role = PlaybackRole.WATCH,
                    autoPlay = true,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            standbyManifestGate.complete(standbyManifest)
            awaitMainCondition(timeoutMs = 3_000L) { standbyCancelled.get() }
            assertTrue("In-flight prepareNextShort MUST abort when main Watch starts", standbyCancelled.get())
            assertNull("Aborted standby must NOT allocate a standby ExoPlayer", engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertFalse(
                "Aborted standby must clear isPreparingNewSource so ShortsPreloadController is unblocked",
                engine.isStandbyShortsHoldingOrPreparing("standbyAbort1"),
            )

            whenever(mockExtractor.getManifest("standbyAbort1", PlaybackRole.SHORTS, false)).thenReturn(standbyManifest)
            engine.prepareNextShort(PrepareNextShortRequest(videoId = "standbyAbort1"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNotNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertNotNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN))

            engine.releaseStandbyShorts()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNull(engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS_NEXT))
            assertNotNull("releaseStandbyShorts MUST NOT dispose main Watch player", engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN))

            val oldMain = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            assertEquals("mainAbort1", oldMain.currentMediaItem?.mediaId)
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
            assertNull(engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_MAIN))
            engine.resume(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNull(oldMain.currentMediaItem)
            assertFalse(oldMain.playWhenReady)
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

    private fun nonNetworkHttpFactory(): HttpDataSource.Factory = object : HttpDataSource.Factory {
        override fun createDataSource(): HttpDataSource = object : HttpDataSource {
            private var currentUri: Uri? = null
            private val closed = CountDownLatch(1)
            override fun addTransferListener(transferListener: androidx.media3.datasource.TransferListener) = Unit
            override fun open(dataSpec: DataSpec): Long {
                currentUri = dataSpec.uri
                try {
                    closed.await()
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
                throw java.io.InterruptedIOException("Test network cancelled")
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = -1
            override fun getUri(): Uri? = currentUri
            override fun close() {
                closed.countDown()
            }
            override fun setRequestProperty(name: String, value: String) = Unit
            override fun clearRequestProperty(name: String) = Unit
            override fun clearAllRequestProperties() = Unit
            override fun getResponseCode(): Int = 200
            override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
        }

        override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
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
        audios: List<EngineStreamFormat> = listOf(makeAudioFormat(140, "en.4", "en", isDefault = true)),
        visitorDataUsed: String? = null,
        supportsWebPoToken: Boolean = false,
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
        extractLatencyMs = 50L,
        protocol = "h3",
        visitorDataUsed = visitorDataUsed,
        supportsWebPoToken = supportsWebPoToken,
    )
}
