package com.ktuber.mediaengine.player

import android.content.Context
import android.os.Looper
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.dash.CodecCapabilityInfo
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.potoken.PoTokenBundle
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.sabr.SabrCircuitBreaker
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
import com.ktuber.mediaengine.sabr.media3.SabrMediaSource
import com.ktuber.mediaengine.sabr.session.SabrSessionCallbacks
import com.ktuber.mediaengine.sabr.session.SabrSessionCoordinator
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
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
import org.mockito.kotlin.never
import org.mockito.kotlin.times
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.util.concurrent.atomic.AtomicBoolean

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Group4NativeSabrWiringTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val openCaches = mutableListOf<SimpleCache>()
    private val openEngines = mutableListOf<KtuberMedia3Engine>()

    @After
    fun tearDown() {
        openEngines.forEach { runCatching { it.releaseAll() } }
        openEngines.clear()
        openCaches.forEach { runCatching { it.release() } }
        openCaches.clear()
    }

    private fun makeSdrVideo(itag: Int = 247): EngineStreamFormat = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag",
        mimeType = "video/webm",
        codecs = "vp9",
        width = 1280,
        height = 720,
        fps = 30,
        qualityLabel = "720p",
        bitrate = 1_200_000,
        averageBitrate = 1_200_000,
        contentLength = 4_000_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 739),
        indexRange = ByteRange(740, 1499),
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun makeHdrVideo(itag: Int = 334): EngineStreamFormat = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag",
        mimeType = "video/webm",
        codecs = "vp09.02.10.10.01.09.16.09.01",
        width = 1280,
        height = 720,
        fps = 60,
        qualityLabel = "720p60 HDR",
        bitrate = 2_400_000,
        averageBitrate = 2_400_000,
        contentLength = 8_000_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 739),
        indexRange = ByteRange(740, 1499),
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun makeAudio(itag: Int = 140): EngineStreamFormat = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag",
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

    private fun makeSabrManifest(
        videoId: String,
        videos: List<EngineStreamFormat> = listOf(makeSdrVideo(), makeHdrVideo()),
        audios: List<EngineStreamFormat> = listOf(makeAudio()),
        visitorDataUsed: String? = "visitor-1",
    ): EngineStreamManifest = EngineStreamManifest(
        videoId = videoId,
        title = "SABR Test $videoId",
        durationMs = 60_000L,
        isLive = false,
        clientUsed = "MWEB",
        userAgent = "Mozilla/5.0 Test",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = "https://rr2---sn.googlevideo.com/videoplayback?sab=1&expire=9999999999",
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = System.currentTimeMillis(),
        expiresAtMs = System.currentTimeMillis() + 21_600_000L,
        extractLatencyMs = 15L,
        protocol = "h3",
        visitorDataUsed = visitorDataUsed,
        videoPlaybackUstreamerConfig = "AQID",
    )

    private fun createSabrEnabledConfigStore(context: Context): ClientConfigStore {
        return ClientConfigStore(context).apply {
            setSabrEnabled(true)
        }
    }

    private fun createEngine(
        context: Context,
        httpEngine: UnifiedHttpEngine,
        poTokenProvider: PoTokenProvider,
        extractor: InnerTubeExtractor,
        codecSelector: HardwareCodecSelector,
    ): KtuberMedia3Engine {
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = tempFolder.newFolder("engine_cache_${openEngines.size}"),
            httpEngineOverride = httpEngine,
            poTokenProviderOverride = poTokenProvider,
            extractorOverride = extractor,
            codecSelectorOverride = codecSelector,
            isUnmeteredWifiOverride = { true },
            isFastMeteredOverride = { false },
        )
        openEngines.add(engine)
        return engine
    }

    private fun <T> readPrivateField(target: Any, name: String): T {
        val field = target.javaClass.getDeclaredField(name)
        field.isAccessible = true
        @Suppress("UNCHECKED_CAST")
        return field.get(target) as T
    }

    @Test
    fun `watchPreloadController skips SABR prefetch when circuit breaker is open and falls back to DASH`() {
        runBlocking {
            val context = ApplicationProvider.getApplicationContext<Context>()
            val configStore = createSabrEnabledConfigStore(context)
            val cache = SimpleCache(
                tempFolder.newFolder("preload_cache"),
                NoOpCacheEvictor(),
                StandaloneDatabaseProvider(context),
            ).also(openCaches::add)

            val manifest = makeSabrManifest(videoId = "sabr_open_1", videos = listOf(makeSdrVideo()))
            val httpEngine = mock<UnifiedHttpEngine>()
            val httpDataSource = mock<HttpDataSource>()
            val dataSourceFactory = mock<HttpDataSource.Factory>()
            whenever(dataSourceFactory.createDataSource()).thenReturn(httpDataSource)
            whenever(httpEngine.getMedia3DataSourceFactory(any())).thenReturn(dataSourceFactory)
            val poTokenProvider = mock<PoTokenProvider>()
            val extractor = mock<InnerTubeExtractor>()
            whenever(extractor.getClientConfigStore()).thenReturn(configStore)
            whenever(extractor.networkEpoch).thenReturn(0L)
            whenever(extractor.currentNetworkEpoch()).thenReturn(0L)
            whenever(extractor.getManifest(any(), any(), any(), any())).thenReturn(manifest)
            whenever(extractor.getCachedManifest(any(), any())).thenReturn(manifest)

            val codecSelector = HardwareCodecSelector(
                probe = {
                    listOf(
                        CodecCapabilityInfo(MimeTypes.VIDEO_VP9, "c2.qti.vp9.decoder", false, true, true),
                        CodecCapabilityInfo(MimeTypes.VIDEO_H264, "c2.qti.avc.decoder", false, true, true),
                    )
                },
                displayHdrSupported = { false },
                warmMedia3Cache = false,
            )
            val breaker = SabrCircuitBreaker(failureThreshold = 1)
            assertTrue(breaker.recordFallback())
            assertFalse(breaker.isAllowed())

            val controller = WatchPreloadController(
                context = context,
                extractor = extractor,
                httpEngine = httpEngine,
                poTokenProvider = poTokenProvider,
                simpleCache = cache,
                codecSelector = codecSelector,
                isUnmeteredWifiProvider = { true },
                isMainBusyProvider = { false },
                sabrCircuitBreaker = breaker,
            )

            try {
                val accepted = controller.prefetchWatch(
                    videoIds = listOf("sabr_open_1"),
                    precacheFirst = true,
                )
                assertTrue(accepted)
                Thread.sleep(200)
                Shadows.shadowOf(Looper.getMainLooper()).idle()

                verify(httpEngine, never()).postStream<Any>(any(), any(), any(), any(), any(), any())
                verify(httpEngine).getMedia3DataSourceFactory(manifest.userAgent)
            } finally {
                controller.release()
            }
        }
    }

    @Test
    fun `createSabrMediaSourceFactory filters HDR on SDR profile preserves SHORTS role and wires PoToken and abort handle`() {
        runBlocking {
            val context = ApplicationProvider.getApplicationContext<Context>()
            val configStore = createSabrEnabledConfigStore(context)
            val httpEngine = mock<UnifiedHttpEngine>()
            val poTokenProvider = mock<PoTokenProvider>()
            val extractor = mock<InnerTubeExtractor>()
            whenever(extractor.getClientConfigStore()).thenReturn(configStore)

            val manifest = makeSabrManifest(
                videoId = "shorts_sabr_1",
                videos = listOf(makeSdrVideo(247), makeHdrVideo(334)),
                audios = listOf(makeAudio(140)),
                visitorDataUsed = "visitor-match",
            )
            whenever(extractor.getManifest("shorts_sabr_1", PlaybackRole.SHORTS, true))
                .thenReturn(manifest)

            val sdrProfile = HardwareCodecProfile(
                hwAv1 = false,
                hwAv1LowLatency = false,
                hwVp9 = true,
                hwVp9LowLatency = true,
                hwAvc = true,
                hwAvcLowLatency = true,
                hwVp9Profile2 = true,
                hwAv1Main10 = false,
                hwHevcMain10 = false,
                hwHevc = false,
                displaySupportsHdr = false,
            )
            val codecSelector = HardwareCodecSelector(
                probe = {
                    listOf(
                        CodecCapabilityInfo(MimeTypes.VIDEO_VP9, "c2.qti.vp9.decoder", false, true, true),
                        CodecCapabilityInfo(MimeTypes.VIDEO_H264, "c2.qti.avc.decoder", false, true, true),
                    )
                },
                displayHdrSupported = { false },
                warmMedia3Cache = false,
            )

            val engine = createEngine(context, httpEngine, poTokenProvider, extractor, codecSelector)
            val factory = engine.createSabrMediaSourceFactory(
                role = PlaybackRole.SHORTS,
                deviceProfile = sdrProfile,
            )
            val source = factory.create(
                serverAbrStreamingUrl = manifest.serverAbrStreamingUrl!!,
                manifest = manifest,
                dataSourceFactory = DataSource.Factory { mock<DataSource>() },
            ) as? SabrMediaSource
            assertNotNull("Expected SabrMediaSource to be created", source)
            source!!

            val videoFormats = readPrivateField<List<EngineStreamFormat>>(source, "videoFormats")
            assertEquals(listOf(247), videoFormats.map { it.itag })

            val coordinator = readPrivateField<SabrSessionCoordinator>(source, "coordinator")
            val callbacks = readPrivateField<SabrSessionCallbacks>(coordinator, "callbacks")
            val reloaded = callbacks.onReloadPlayerResponse("reload-tok")
            assertEquals(manifest.videoId, reloaded?.videoId)
            verify(extractor).getManifest("shorts_sabr_1", PlaybackRole.SHORTS, true)

            val matchingTokenB64 = "AQIDBAU"
            whenever(poTokenProvider.getCachedToken()).thenReturn(
                PoTokenBundle(
                    visitorData = "visitor-match",
                    poToken = matchingTokenB64,
                    fetchedAtMs = System.currentTimeMillis(),
                    expiresAtMs = System.currentTimeMillis() + 60_000L,
                    source = "test",
                ),
            )
            val minted = callbacks.onMintPoToken("visitor-match")
            assertArrayEquals(BotGuardChallengeParser.decodeBase64Flexible(matchingTokenB64), minted)
            verify(poTokenProvider, never()).refreshIfNeededAsync()

            assertNull(callbacks.onMintPoToken("visitor-other"))
            verify(poTokenProvider, times(1)).refreshIfNeededAsync()

            whenever(poTokenProvider.getCachedToken()).thenReturn(null)
            assertNull(callbacks.onMintPoToken("visitor-match"))
            verify(poTokenProvider, times(2)).refreshIfNeededAsync()

            val transport = readPrivateField<SabrHttpPostTransport>(source, "transport")
            val preHeaderAbortInvoked = AtomicBoolean(false)
            val abortFn: () -> Unit = { preHeaderAbortInvoked.set(true) }
            whenever(
                httpEngine.postStream<ByteArray>(
                    any(),
                    any(),
                    any(),
                    any(),
                    any(),
                    any(),
                ),
            ).thenAnswer { invocation ->
                @Suppress("UNCHECKED_CAST")
                val onCallCreated = invocation.getArgument<((() -> Unit) -> Unit)?>(4)
                assertNotNull("Expected onCallCreated to be wired", onCallCreated)
                onCallCreated?.invoke(abortFn)
                @Suppress("UNCHECKED_CAST")
                val onResponse = invocation.getArgument<(Int, InputStream, () -> Unit) -> ByteArray>(5)
                onResponse(200, ByteArrayInputStream(byteArrayOf(1, 2, 3)), abortFn)
            }
            var capturedAbort: (() -> Unit)? = null
            val bytes = transport.postStream(
                url = manifest.serverAbrStreamingUrl!!,
                body = byteArrayOf(0),
                shouldCancel = { false },
                onAbortHandle = { capturedAbort = it },
                onStream = { it.readBytes() },
            )
            assertArrayEquals(byteArrayOf(1, 2, 3), bytes)
            assertNotNull(capturedAbort)
            capturedAbort?.invoke()
            assertTrue(preHeaderAbortInvoked.get())
        }
    }
}
