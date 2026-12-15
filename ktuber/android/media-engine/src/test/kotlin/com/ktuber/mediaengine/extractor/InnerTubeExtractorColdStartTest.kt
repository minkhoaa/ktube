package com.ktuber.mediaengine.extractor

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.HttpResult
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import com.ktuber.mediaengine.transport.withRequestTimeout
import java.net.SocketTimeoutException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.mock
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class InnerTubeExtractorColdStartTest {
    private lateinit var server: MockWebServer
    private lateinit var httpEngine: UnifiedHttpEngine
    private lateinit var poTokenProvider: PoTokenProvider
    private lateinit var extractor: InnerTubeExtractor

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
        val context = ApplicationProvider.getApplicationContext<Context>()
        context.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences("ktuber_innertube_client_config", Context.MODE_PRIVATE).edit().clear().commit()
        httpEngine = UnifiedHttpEngine(context)
        poTokenProvider = PoTokenProvider(context, httpEngine)
        extractor = InnerTubeExtractor(context, httpEngine, poTokenProvider)
        extractor.playerEndpointUrl = server.url("/youtubei/v1/player?prettyPrint=false").toString()
    }

    @After
    fun tearDown() {
        extractor.release()
        poTokenProvider.release()
        httpEngine.close()
        server.shutdown()
    }

    private fun validPlayerResponseJson(videoId: String): String = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "videoId": "$videoId", "title": "Cold Start Test", "lengthSeconds": "120" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 248,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=1900000000&itag=248&clen=5000000",
                "mimeType": "video/webm; codecs=\"vp9\"",
                "bitrate": 1200000,
                "width": 1920,
                "height": 1080,
                "initRange": { "start": "0", "end": "200" },
                "indexRange": { "start": "201", "end": "1200" }
              },
              {
                "itag": 251,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=1900000000&itag=251&clen=1000000",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 128000,
                "initRange": { "start": "0", "end": "200" },
                "indexRange": { "start": "201", "end": "1000" }
              }
            ]
          }
        }
    """.trimIndent()

    @Test
    fun onlyTheTransportDeadlineBecomesRetryableAndClientsCanFallBack() = runBlocking {
        val timeout = runCatching {
            withRequestTimeout(10) { awaitCancellation() }
        }.exceptionOrNull()
        assertTrue(timeout is SocketTimeoutException)
        assertFalse(timeout is CancellationException)
        val parent = runCatching {
            withTimeout(10) { withRequestTimeout(5_000) { awaitCancellation() } }
        }.exceptionOrNull()
        assertTrue(parent is TimeoutCancellationException)
        val cancelled = runCatching {
            withRequestTimeout(5_000) { throw CancellationException("superseded") }
        }.exceptionOrNull()
        assertEquals("superseded", cancelled?.message)

        val transport = mock<UnifiedHttpEngine>()
        val success = HttpResult(200, validPlayerResponseJson("fallback").toByteArray(), "h2", 1)
        whenever(transport.postJson(any(), any(), any()))
            .thenAnswer { throw timeout!! }.thenReturn(success).thenAnswer { throw timeout!! }
        poTokenProvider.seedVisitorDataForTest("visitor")
        val client = InnerTubeExtractor(ApplicationProvider.getApplicationContext(), transport, poTokenProvider)
        try {
            assertEquals("IOS_20_10_4", client.getManifest("fallback").clientUsed)
            val failure = runCatching { client.getManifest("allTimedOut") }.exceptionOrNull()
            assertTrue(failure is InnerTubeException)
            assertEquals(3, (failure as InnerTubeException).attemptedClients.size)
            assertTrue(failure.cause is SocketTimeoutException)
            assertNull(client.getCachedManifest("allTimedOut"))
        } finally {
            client.release()
        }
    }

    @Test
    fun sabrOnlyAndNonLiveDashUrlOnlyFallThroughAndNeverEnterCache() = runBlocking {
        poTokenProvider.seedVisitorDataForTest("visitor")
        fun enqueueOnly(key: String) {
            server.enqueue(MockResponse().setBody(
                """{"playabilityStatus":{"status":"OK"},"streamingData":{"$key":"https://example.com/stream"}}""",
            ))
        }
        enqueueOnly("serverAbrStreamingUrl")
        enqueueOnly("dashManifestUrl")
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("resolved")))
        assertEquals("ANDROID_VR_1_65_10", extractor.getManifest("resolved").clientUsed)
        assertEquals("ANDROID_VR_1_65_10", extractor.getCachedManifest("resolved")?.clientUsed)
        for (key in listOf("serverAbrStreamingUrl", "dashManifestUrl")) {
            repeat(3) { enqueueOnly(key) }
            val error = runCatching { extractor.getManifest(key) }.exceptionOrNull()
            assertTrue(error is InnerTubeException)
            assertNull(extractor.getCachedManifest(key))
        }
        assertEquals(9, server.requestCount)
    }

    @Test
    fun watchColdStartUsesNonBlockingVisitorDataZeroMsWaitEvenWhenMutexIsHeld() = runBlocking {
        poTokenProvider.awaitPrefsRestoredForTest()
        poTokenProvider.swJsDataUrl = server.url("/sw.js_data").toString()

        val playerRequests = CopyOnWriteArrayList<RecordedRequest>()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                return when {
                    request.path?.startsWith("/youtubei/v1/player") == true -> {
                        playerRequests.add(request)
                        MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("coldWatch01"))
                    }
                    else -> {
                        // Simulate very slow /sw.js_data (5 seconds).
                        MockResponse().setResponseCode(200).setBodyDelay(5, TimeUnit.SECONDS).setBody(")]}'\n[]")
                    }
                }
            }
        }

        // Hold visitorDataMutex to prove WATCH cold-start NEVER waits on it!
        val mutexHeld = CompletableDeferred<Unit>()
        val releaseMutex = CompletableDeferred<Unit>()
        val holder = launch(Dispatchers.IO) {
            poTokenProvider.holdVisitorDataMutexForTest {
                mutexHeld.complete(Unit)
                releaseMutex.await()
            }
        }

        try {
            mutexHeld.await()
            val startMs = System.nanoTime() / 1_000_000L
            val manifest = extractor.getManifest("coldWatch01", PlaybackRole.WATCH)
            val elapsedMs = (System.nanoTime() / 1_000_000L) - startMs

            assertTrue("WATCH cold-start must NOT block on visitorDataMutex (took ${elapsedMs}ms)", elapsedMs < 800L)
            assertEquals("ANDROID_20_10_38", manifest.clientUsed)
            assertNull("Cold WATCH with empty RAM must record visitorDataUsed = null", manifest.visitorDataUsed)
            assertEquals(1, playerRequests.size)
            assertNull(playerRequests[0].getHeader("X-Goog-Visitor-Id"))
        } finally {
            releaseMutex.complete(Unit)
            holder.cancel()
        }
    }

    @Test
    fun watchWarmRamUsesCachedVisitorDataImmediatelyAndRecordsVisitorDataUsed() = runBlocking {
        val cachedVd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        poTokenProvider.seedVisitorDataForTest(cachedVd)

        server.enqueue(MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("warmWatch02")))
        val manifest = extractor.getManifest("warmWatch02", PlaybackRole.WATCH)

        assertEquals(cachedVd, manifest.visitorDataUsed)
        val req = server.takeRequest()
        assertEquals(cachedVd, req.getHeader("X-Goog-Visitor-Id"))
        assertTrue(req.body.readUtf8().contains(cachedVd))
    }

    @Test
    fun shortsAndroidVrFallbackFetchesVisitorDataAndCapsStalledLookupAt1500ms() = runBlocking {
        assertEquals(1_500L, InnerTubeExtractor.VISITOR_DATA_LOOKUP_TIMEOUT_MS)

        // Case 1: Cold RAM + fast /sw.js_data -> ANDROID_VR receives visitorData and records visitorDataUsed.
        poTokenProvider.awaitPrefsRestoredForTest()
        val fetchedVd = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
        poTokenProvider.swJsDataUrl = server.url("/sw.js_data").toString()

        val playerReqs = CopyOnWriteArrayList<RecordedRequest>()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                return when {
                    request.path?.startsWith("/sw.js_data") == true -> {
                        MockResponse().setResponseCode(200).setBody(
                            ")]}'\n[[\"yt\",null,[[[\"v\",\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\",\"11\",\"12\",\"$fetchedVd\"]]]]]",
                        )
                    }
                    else -> {
                        playerReqs.add(request)
                        if (request.getHeader("X-YouTube-Client-Name") == "28") {
                            MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("shortsVid01"))
                        } else {
                            MockResponse().setResponseCode(500).setBody("retry")
                                .setBodyDelay(60, TimeUnit.MILLISECONDS)
                        }
                    }
                }
            }
        }

        val manifest = extractor.getManifest("shortsVid01", PlaybackRole.SHORTS)
        assertEquals("ANDROID_VR_1_65_10", manifest.clientUsed)
        assertEquals(fetchedVd, manifest.visitorDataUsed)
        assertEquals(listOf("3", "5", "28"), playerReqs.map { it.getHeader("X-YouTube-Client-Name") })
        assertEquals(fetchedVd, playerReqs.last().getHeader("X-Goog-Visitor-Id"))
        assertEquals(listOf("ANDROID_20_10_38", "IOS_20_10_4", "ANDROID_VR_1_65_10"), manifest.attemptedClients)
        assertTrue(manifest.extractLatencyMs >= 120L)

        // Case 2: Cold RAM + stalled /sw.js_data -> SHORTS caps wait at ~1.5s and still returns manifest!
        val context = ApplicationProvider.getApplicationContext<Context>()
        context.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit().clear().commit()
        val freshPoProvider = PoTokenProvider(context, httpEngine)
        val freshExtractor = InnerTubeExtractor(context, httpEngine, freshPoProvider)
        try {
            freshPoProvider.awaitPrefsRestoredForTest()
            freshPoProvider.swJsDataUrl = server.url("/sw_slow").toString()
            freshExtractor.playerEndpointUrl = server.url("/youtubei/v1/player?prettyPrint=false").toString()

            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    return when {
                        request.path?.startsWith("/sw_slow") == true -> {
                            MockResponse().setResponseCode(200).setBodyDelay(6, TimeUnit.SECONDS).setBody(")]}'\n[]")
                        }
                        request.getHeader("X-YouTube-Client-Name") == "28" -> {
                            MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("shortsSlow02"))
                        }
                        else -> MockResponse().setResponseCode(500)
                    }
                }
            }

            val startMs = System.nanoTime() / 1_000_000L
            val slowManifest = freshExtractor.getManifest("shortsSlow02", PlaybackRole.SHORTS)
            val elapsedMs = (System.nanoTime() / 1_000_000L) - startMs

            assertEquals("ANDROID_VR_1_65_10", slowManifest.clientUsed)
            assertNull(slowManifest.visitorDataUsed)
            assertTrue(slowManifest.visitorDataWaitMs in 1_300L..2_000L)
            assertTrue(slowManifest.extractLatencyMs >= slowManifest.visitorDataWaitMs)
            assertTrue("Expected timeout near 1500ms, got ${elapsedMs}ms", elapsedMs in 1_300L..2_800L)
        } finally {
            freshExtractor.release()
            freshPoProvider.release()
        }
    }

    @Test
    fun clientConfigStoreDoesNotTouchSharedPreferencesInConstructor() {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val prefsReads = CopyOnWriteArrayList<String>()
        val trackingContext = object : ContextWrapper(base) {
            override fun getApplicationContext(): Context = this
            override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences {
                prefsReads.add(name.orEmpty())
                return super.getSharedPreferences(name, mode)
            }
        }

        val store = ClientConfigStore(trackingContext)
        assertTrue("ClientConfigStore constructor must not open SharedPreferences", prefsReads.isEmpty())

        // First profile read restores overrides lazily.
        val profile = store.getProfile(ClientConfigStore.CLIENT_ANDROID)
        assertEquals(ClientConfigStore.CLIENT_ANDROID, profile.clientName)
        assertFalse(prefsReads.isEmpty())
    }

    @Test
    fun watchFallbackToAndroidVrFetchesVisitorDataWhenAndroidAndIosFailAndLiveWarmSkipsNetwork() = runBlocking {
        // 1. WATCH where ANDROID and IOS return 500 -> falls back to ANDROID_VR -> fetches /sw.js_data!
        poTokenProvider.awaitPrefsRestoredForTest()
        val fetchedVd = "CgtWQ0pUdDRZdk1rUSik8ePYBjIKCgJWThIEGgAgLEgB%3D%3D"
        poTokenProvider.swJsDataUrl = server.url("/sw_fallback").toString()

        val clientNamesSeen = CopyOnWriteArrayList<String>()
        var swCount = 0
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.path?.startsWith("/sw_fallback") == true) {
                    swCount++
                    return MockResponse().setResponseCode(200).setBody(
                        ")]}'\n[[\"yt\",null,[[[\"v\",\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\",\"11\",\"12\",\"$fetchedVd\"]]]]]",
                    )
                }
                val clientHeader = request.getHeader("X-YouTube-Client-Name").orEmpty()
                clientNamesSeen.add(clientHeader)
                // Reject ANDROID ("3") and IOS ("5"), succeed on ANDROID_VR ("28").
                return if (clientHeader == "28") {
                    MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("watchVrFallback"))
                } else {
                    MockResponse().setResponseCode(500)
                }
            }
        }

        val fallbackManifest = extractor.getManifest("watchVrFallback", PlaybackRole.WATCH)
        assertEquals("ANDROID_VR_1_65_10", fallbackManifest.clientUsed)
        assertEquals(fetchedVd, fallbackManifest.visitorDataUsed)
        assertEquals(listOf("3", "5", "28"), clientNamesSeen)
        assertTrue("Expected /sw.js_data lookup before ANDROID_VR fallback", swCount >= 1)

        // 2. LIVE with warm RAM visitorData -> skips /sw.js_data completely (0 additional calls)!
        val swCountBeforeLive = swCount
        val liveJson = """
            {
              "playabilityStatus": { "status": "OK" },
              "videoDetails": { "videoId": "liveWarm01", "title": "Live", "lengthSeconds": "0", "isLive": true },
              "streamingData": {
                "hlsManifestUrl": "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1900000000/file/index.m3u8"
              }
            }
        """.trimIndent()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.path?.startsWith("/sw_fallback") == true) {
                    swCount++
                    return MockResponse().setResponseCode(500)
                }
                return MockResponse().setResponseCode(200).setBody(liveJson)
            }
        }

        val liveManifest = extractor.getManifest("liveWarm01", PlaybackRole.LIVE)
        assertEquals("ANDROID_20_10_38", liveManifest.clientUsed)
        assertEquals(0L, liveManifest.visitorDataWaitMs)
        assertTrue(liveManifest.isLive)
        assertEquals(fetchedVd, liveManifest.visitorDataUsed)
        assertEquals("Warm LIVE must NOT re-fetch /sw.js_data", swCountBeforeLive, swCount)
    }

    @Test
    fun watchDoesNotPairInvalidOrBlankVisitorDataPoTokenWithFallbackVisitorData() = runBlocking {
        val validVd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        poTokenProvider.seedVisitorDataForTest(validVd)
        // Seed a corrupt bundle with blank visitorData -> must NOT be sent paired with validVd!
        poTokenProvider.seedTokenForTest(visitorData = "", poToken = "MnShouldNeverBeSentWithDifferentVd12345")

        server.enqueue(MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("badBundle01")))
        val manifest = extractor.getManifest("badBundle01", PlaybackRole.WATCH)
        assertEquals(validVd, manifest.visitorDataUsed)

        val req = server.takeRequest()
        val body = req.body.readUtf8()
        assertFalse("PoToken with blank visitorData must NOT be sent", body.contains("serviceIntegrityDimensions"))
        assertFalse(body.contains("MnShouldNeverBeSentWithDifferentVd12345"))
    }
}
