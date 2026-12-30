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
import kotlinx.coroutines.async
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
        context.getSharedPreferences("ktuber_player_backoff", Context.MODE_PRIVATE).edit().clear().commit()
        httpEngine = UnifiedHttpEngine(
            context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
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

    private fun validPlayerResponseJson(
        videoId: String,
        origin: String = server.url("").toString().removeSuffix("/"),
    ): String = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "videoId": "$videoId", "title": "Cold Start Test", "lengthSeconds": "120" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 248,
                "url": "$origin/videoplayback?expire=1900000000&itag=248&clen=5000000",
                "mimeType": "video/webm; codecs=\"vp9\"",
                "bitrate": 1200000,
                "width": 1920,
                "height": 1080,
                "initRange": { "start": "0", "end": "200" },
                "indexRange": { "start": "201", "end": "1200" }
              },
              {
                "itag": 251,
                "url": "$origin/videoplayback?expire=1900000000&itag=251&clen=1000000",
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
    fun countryChangesInvalidateCachedManifestAndUpdateAllProfiles() = runBlocking {
        val id = "countryTest"
        poTokenProvider.seedVisitorDataForTest("visitor")
        val body = validPlayerResponseJson(id)
        repeat(2) { server.enqueue(MockResponse().setBody(body)) }
        extractor.getManifest(id)
        assertTrue(server.takeRequest().body.readUtf8().contains("\"gl\":\"VN\""))
        val revision = extractor.currentContextRevision()
        assertTrue(extractor.setContentCountry("JP"))
        assertFalse(extractor.setContentCountry("JP"))
        assertEquals(revision + 1, extractor.currentContextRevision())
        assertNull(extractor.getCachedManifest(id))
        for (role in PlaybackRole.entries) {
            assertTrue(extractor.getClientConfigStore().getProfilesForRole(role).all { it.gl == "JP" })
        }
        extractor.getManifest(id)
        assertTrue(server.takeRequest().body.readUtf8().contains("\"gl\":\"JP\""))
    }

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
        whenever(transport.postJson(any(), any(), any(), any()))
            .thenAnswer { throw timeout!! }.thenReturn(success).thenAnswer { throw timeout!! }
        poTokenProvider.seedVisitorDataForTest("visitor")
        val client = InnerTubeExtractor(ApplicationProvider.getApplicationContext(), transport, poTokenProvider)
        try {
            assertEquals("IOS_PRODUCER_0_147_945", client.getManifest("fallback").clientUsed)
            val failure = runCatching { client.getManifest("allTimedOut") }.exceptionOrNull()
            assertTrue(failure is InnerTubeException)
            assertEquals(5, (failure as InnerTubeException).attemptedClients.size)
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
        repeat(2) { enqueueOnly("serverAbrStreamingUrl") }
        repeat(2) { enqueueOnly("dashManifestUrl") }
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("resolved")))
        assertEquals("ANDROID_VR_1_65_10", extractor.getManifest("resolved").clientUsed)
        assertEquals("ANDROID_VR_1_65_10", extractor.getCachedManifest("resolved")?.clientUsed)
        for (key in listOf("serverAbrStreamingUrl", "dashManifestUrl")) {
            repeat(5) { enqueueOnly(key) }
            val error = runCatching { extractor.getManifest(key) }.exceptionOrNull()
            assertTrue(error is InnerTubeException)
            assertNull(extractor.getCachedManifest(key))
        }
        assertEquals(15, server.requestCount)
    }

    @Test
    fun ambiguousLiveDashIsPlayableButUpcomingAndLoginRequiredStopTheWaterfall() = runBlocking {
        server.enqueue(MockResponse().setBody("""{"playabilityStatus":{"status":"OK"},
            "videoDetails":{"isLiveContent":true},"streamingData":{"dashManifestUrl":"https://example.com/live.mpd"}}"""))
        val ambiguous = extractor.getManifest("ambiguous", PlaybackRole.LIVE)
        assertEquals(BroadcastLifecycle.UNKNOWN, ambiguous.broadcastLifecycle)
        assertTrue(extractor.getCachedManifest("ambiguous", PlaybackRole.LIVE) === ambiguous)
        for (status in listOf("LIVE_STREAM_OFFLINE", "LOGIN_REQUIRED")) {
            server.enqueue(MockResponse().setBody("""{"playabilityStatus":{"status":"$status","reason":"Scheduled"}}"""))
            val error = runCatching { extractor.getManifest(status) }.exceptionOrNull() as InnerTubeException
            assertEquals(status, error.playabilityStatus)
            if (status == "LIVE_STREAM_OFFLINE") assertEquals(BroadcastLifecycle.LIVE_UPCOMING, error.playabilityLifecycle)
            assertEquals(1, error.attemptedClients.size)
            assertNull(extractor.getCachedManifest(status))
        }
        assertEquals(3, server.requestCount)
    }

    @Test
    fun vietnameseVerificationAfterTenVideosIsBoundedAndDoesNotPoisonOtherVideos() = runBlocking {
        poTokenProvider.seedVisitorDataForTest("visitor")
        repeat(10) { index ->
            val id = "previous$index"
            server.enqueue(MockResponse().setBody(validPlayerResponseJson(id)))
            assertEquals(id, extractor.getManifest(id).videoId)
        }
        val check = """{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Đăng nhập để xác nhận bạn không phải là người máy"}}"""
        repeat(2) { server.enqueue(MockResponse().setBody(check)) }
        suspend fun denial() = runCatching { extractor.getManifest("denied", forceRefresh = true) }
            .exceptionOrNull() as InnerTubeException
        val error = denial()
        assertEquals("VERIFICATION_REQUIRED", error.accessErrorCode)
        assertEquals(2, error.attemptedClients.size)
        assertEquals("VERIFICATION_REQUIRED", denial().accessErrorCode)
        assertEquals(12, server.requestCount)
        assertTrue(runCatching { extractor.preloadManifest("other", PlaybackRole.WATCH) }
            .exceptionOrNull() is CancellationException)
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("other")))
        assertEquals("other", extractor.getManifest("other").videoId)

        extractor.clearNetworkCaches()
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("denied")))
        assertEquals("denied", extractor.getManifest("denied", forceRefresh = true).videoId)
        assertEquals(14, server.requestCount)
        extractor.release()
        extractor = InnerTubeExtractor(ApplicationProvider.getApplicationContext(), httpEngine, poTokenProvider)
        assertTrue(runCatching { extractor.checkPreloadAllowed() }.exceptionOrNull() is CancellationException)
    }

    @Test
    fun localizedVerificationUsesExistingFallbackButPrivateVideoDoesNotTriggerCooldown() = runBlocking {
        poTokenProvider.seedVisitorDataForTest("visitor")
        extractor.getClientConfigStore().overrideRoleOrder(PlaybackRole.WATCH, listOf("IOS_PRODUCER", "ANDROID"))
        server.enqueue(MockResponse().setBody("""{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Đăng nhập để xác nhận bạn không phải là rô-bốt"}}"""))
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("public")))
        assertEquals(2, extractor.getManifest("public").attemptedClients.size)
        server.enqueue(MockResponse().setBody("""{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm your age"}}"""))
        val error = runCatching { extractor.getManifest("private") }.exceptionOrNull() as InnerTubeException
        assertEquals("LOGIN_REQUIRED", error.accessErrorCode)
        assertEquals(3, server.requestCount)
        extractor.checkPreloadAllowed()
    }

    @Test
    fun restartAfterDenialRefreshesExpiredVisitorBeforeForegroundPlayback() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        extractor.release()
        poTokenProvider.release()
        val now = System.currentTimeMillis()
        context.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit()
            .putString("visitor_data", "expired")
            .putLong("visitor_data_at", now - 13 * 3600_000L)
            .commit()
        PlayerRequestBackoff(context).onVerification("beforeRestart", 0)
        poTokenProvider = PoTokenProvider(context, httpEngine)
        poTokenProvider.swJsDataUrl = server.url("/sw.js_data").toString()
        poTokenProvider.awaitPrefsRestoredForTest()
        extractor = InnerTubeExtractor(context, httpEngine, poTokenProvider)
        extractor.playerEndpointUrl = server.url("/player").toString()
        val fresh = "CgtORVdfVklTSVRPUl9EQVRBMTIzNDU2Nzg5MA%3D%3D"
        server.enqueue(MockResponse().setBody("""[{"visitorData":"$fresh"}]"""))
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("afterRestart")))
        val manifest = extractor.getManifest("afterRestart")
        assertEquals("/sw.js_data", server.takeRequest().path)
        assertEquals(fresh, server.takeRequest().getHeader("X-Goog-Visitor-Id"))
        assertEquals(fresh, manifest.visitorDataUsed)
    }

    @Test
    fun rejectedWatchAliasDoesNotMaskWatchRefresh() = runBlocking {
        poTokenProvider.seedVisitorDataForTest("visitor")
        server.enqueue(MockResponse().setBody("""{"playabilityStatus":{"status":"OK"},
            "videoDetails":{"isLive":true},"streamingData":{"hlsManifestUrl":"https://example.com/live.m3u8"}}"""))
        val live = extractor.getManifest("alias", PlaybackRole.LIVE)
        assertTrue(live === extractor.getManifest("alias"))
        extractor.invalidateManifest(live, PlaybackRole.WATCH)
        server.enqueue(MockResponse().setBody(validPlayerResponseJson("alias")))
        val fresh = extractor.getManifest("alias", forceRefresh = true)
        assertTrue(fresh === extractor.getManifest("alias"))
        assertEquals(2, server.requestCount)
    }

    @Test
    fun concurrentRateLimitStopsFallbackAfterServerError() = checkOverlappingRateLimit(false)

    @Test
    fun concurrentRateLimitStopsPostAfterVisitorWait() = checkOverlappingRateLimit(true)

    private fun checkOverlappingRateLimit(waitForVisitor: Boolean) = runBlocking {
        val blocked = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        val posts = CopyOnWriteArrayList<String>()
        val visitor = mock<PoTokenProvider>()
        whenever(visitor.getFreshPlaybackVisitorData()).thenAnswer {
            blocked.complete(Unit)
            runBlocking { resume.await() }
            "visitor"
        }
        if (!waitForVisitor) whenever(visitor.getCachedVisitorDataNonBlocking()).thenReturn("visitor")
        extractor.release()
        extractor = InnerTubeExtractor(ApplicationProvider.getApplicationContext(), httpEngine, visitor)
        extractor.playerEndpointUrl = server.url("/player").toString()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val body = request.body.readUtf8()
                posts.add(body)
                if ("limitedA" in body) return MockResponse().setResponseCode(429).setHeader("Retry-After", "60")
                if (!waitForVisitor) {
                    blocked.complete(Unit)
                    runBlocking { resume.await() }
                }
                return MockResponse().setResponseCode(500)
            }
        }
        suspend fun failure(id: String) = runCatching { extractor.getManifest(id) }
            .exceptionOrNull() as InnerTubeException
        val b = async { failure("waitingB") }
        val a = try {
            withTimeout(5_000) { blocked.await() }
            failure("limitedA")
        } finally {
            resume.complete(Unit)
        }
        assertEquals("HTTP_429", a.accessErrorCode)
        val blockedError = b.await()
        assertEquals("HTTP_429", blockedError.accessErrorCode)
        assertEquals(a.retryAtMs, blockedError.retryAtMs)
        assertEquals(2, posts.size)
    }

    @Test
    fun rateLimitStopsRequestsEvenAcrossNetworkSwitchAndRecreation() = runBlocking {
        poTokenProvider.seedVisitorDataForTest("visitor")
        server.enqueue(MockResponse().setResponseCode(429).setHeader("Retry-After", "120"))
        suspend fun limited() {
            val error = runCatching { extractor.getManifest("video", forceRefresh = true) }
                .exceptionOrNull() as InnerTubeException
            assertEquals("HTTP_429", error.accessErrorCode)
            assertTrue(error.retryAtMs!! > System.currentTimeMillis() + 90_000L)
        }
        limited()
        extractor.clearNetworkCaches()
        limited()
        extractor.release()
        extractor = InnerTubeExtractor(ApplicationProvider.getApplicationContext(), httpEngine, poTokenProvider)
        extractor.playerEndpointUrl = server.url("/player").toString()
        limited()
        assertEquals(1, server.requestCount)
    }

    @Test
    fun refreshDeprioritizesTheRejectedClientWithoutChangingOrdinaryClientOrder() = runBlocking {
        poTokenProvider.seedVisitorDataForTest("Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D")
        repeat(2) { server.enqueue(MockResponse().setBody(validPlayerResponseJson("rotate"))) }
        val first = extractor.getManifest("rotate")
        assertEquals("VISIONOS_1_02", first.clientUsed)
        val fresh = extractor.getManifestPreferringAlternateClients("rotate", PlaybackRole.WATCH, true,
            setOf(first.clientUsed))!!
        assertEquals(listOf("IOS_PRODUCER_0_147_945"), fresh.attemptedClients)
        assertTrue(fresh === extractor.getCachedManifest("rotate"))
        assertEquals(2, server.requestCount)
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
                        MockResponse().setResponseCode(200).setBodyDelay(5, TimeUnit.SECONDS).setBody(")]}'\n[]")
                    }
                }
            }
        }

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
            assertEquals("IOS_PRODUCER_0_147_945", manifest.clientUsed)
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
        assertEquals(listOf("92", "101", "3", "5", "28"), playerReqs.map { it.getHeader("X-YouTube-Client-Name") })
        assertEquals(fetchedVd, playerReqs.last().getHeader("X-Goog-Visitor-Id"))
        assertEquals(
            listOf("IOS_PRODUCER_0_147_945", "VISIONOS_1_02", "ANDROID_20_10_38", "IOS_20_10_4", "ANDROID_VR_1_65_10"),
            manifest.attemptedClients,
        )
        assertTrue(manifest.extractLatencyMs >= 120L)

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

        val profile = store.getProfile(ClientConfigStore.CLIENT_ANDROID)
        assertEquals(ClientConfigStore.CLIENT_ANDROID, profile.clientName)
        assertFalse(prefsReads.isEmpty())
    }

    @Test
    fun watchFallbackToAndroidVrFetchesVisitorDataWhenAndroidAndIosFailAndLiveWarmSkipsNetwork() = runBlocking {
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
        assertEquals(listOf("92", "101", "3", "5", "28"), clientNamesSeen)
        assertTrue("Expected /sw.js_data lookup before VISIONOS/ANDROID_VR fallback", swCount >= 1)

        val swCountBeforeLive = swCount
        val liveJson = """
            {
              "playabilityStatus": { "status": "OK" },
              "videoDetails": { "videoId": "liveWarm01", "title": "Live", "lengthSeconds": "0", "isLive": true },
              "streamingData": {
                "hlsManifestUrl": "${server.url("/api/manifest/hls_variant/expire/1900000000/file/index.m3u8")}"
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
        poTokenProvider.seedTokenForTest(visitorData = "", poToken = "MnShouldNeverBeSentWithDifferentVd12345")

        server.enqueue(MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("badBundle01")))
        val manifest = extractor.getManifest("badBundle01", PlaybackRole.WATCH)
        assertEquals(validVd, manifest.visitorDataUsed)

        val req = server.takeRequest()
        val body = req.body.readUtf8()
        assertFalse("PoToken with blank visitorData must NOT be sent", body.contains("serviceIntegrityDimensions"))
        assertFalse(body.contains("MnShouldNeverBeSentWithDifferentVd12345"))
    }

    @Test
    fun visionOsClientSpecificUnplayableAndLoginRequiredFallThroughToIosProducer() = runBlocking {
        val validVd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        poTokenProvider.seedVisitorDataForTest(validVd)

        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"playabilityStatus":{"status":"UNPLAYABLE","reason":"Hiện không có video này"}}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("kidsVid0001")))
        val kidsManifest = extractor.getManifest("kidsVid0001", PlaybackRole.WATCH)
        assertEquals("IOS_PRODUCER_0_147_945", kidsManifest.clientUsed)
        assertEquals(listOf("VISIONOS_1_02", "IOS_PRODUCER_0_147_945"), kidsManifest.attemptedClients)

        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Private"}}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Private"}}"""))
        val err = runCatching { extractor.getManifest("privateVid1", PlaybackRole.WATCH) }.exceptionOrNull() as InnerTubeException
        assertEquals("LOGIN_REQUIRED", err.playabilityStatus)
        assertEquals(listOf("VISIONOS_1_02", "IOS_PRODUCER_0_147_945"), err.attemptedClients)
    }

    @Test
    fun nonWebClientsNeverSendWebPoTokenInPlayerRequestAndMarkSupportsWebPoTokenFalse() = runBlocking {
        val validVd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        poTokenProvider.seedTokenForTest(
            visitorData = validVd,
            poToken = "MnWebBotGuardTokenThatMustNotGoToVisionOs12345",
        )
        server.enqueue(MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("noWebPot001")))
        val manifest = extractor.getManifest("noWebPot001", PlaybackRole.WATCH)
        assertEquals("VISIONOS_1_02", manifest.clientUsed)
        assertFalse(manifest.supportsWebPoToken)
        val req = server.takeRequest()
        val body = req.body.readUtf8()
        assertFalse("VISIONOS must NOT send WebPO serviceIntegrityDimensions", body.contains("serviceIntegrityDimensions"))
        assertFalse(body.contains("MnWebBotGuardTokenThatMustNotGoToVisionOs12345"))
    }

    @Test
    fun shortTtlManifestRemainsCacheableAndBotCheckFallsThroughToNextClient() = runBlocking {
        val fetchedAtMs = 1_000_000L
        val rawHardExpiry = fetchedAtMs + 6L * 60_000L
        val safeExpiry = InnerTubeParser.computeConservativeExpiresAtMs(fetchedAtMs, rawHardExpiry)
        assertTrue("Short-TTL manifest must remain reusable (safe=$safeExpiry fetched=$fetchedAtMs)", safeExpiry > fetchedAtMs)
        assertEquals(fetchedAtMs + 4L * 60_000L, safeExpiry)

        poTokenProvider.seedVisitorDataForTest("Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D")
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm you're not a bot"}}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody(validPlayerResponseJson("botCheck001")))
        val manifest = extractor.getManifestPreferringAlternateClients(
            videoId = "botCheck001",
            role = PlaybackRole.WATCH,
            forceRefresh = true,
            excludedClients = setOf("VISIONOS_1_02"),
        )!!
        assertEquals("ANDROID_20_10_38", manifest.clientUsed)
        assertEquals(listOf("IOS_PRODUCER_0_147_945", "ANDROID_20_10_38"), manifest.attemptedClients)
    }
}
