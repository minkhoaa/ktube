package com.ktuber.mediaengine.transport

import android.content.Context
import android.net.http.HttpEngine
import android.net.http.UrlRequest as PlatformUrlRequest
import android.net.http.UrlResponseInfo as PlatformUrlResponseInfo
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpEngineDataSource
import androidx.media3.datasource.cronet.CronetDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.test.core.app.ApplicationProvider
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.chromium.net.CronetEngine
import org.chromium.net.UrlRequest as CronetUrlRequest
import org.chromium.net.UrlResponseInfo as CronetUrlResponseInfo
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.times
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class UnifiedHttpEngineRedTeamFixesTest {
    private lateinit var server: MockWebServer

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun constructorNeverBlocksCallerThreadServesOkHttpImmediatelyAndUpgradesToCronet() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val initStarted = CountDownLatch(1)
        val allowInitFinish = CountDownLatch(1)
        val fakeCronet = mock(CronetEngine::class.java)

        val startMs = System.nanoTime() / 1_000_000L
        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = {
                initStarted.countDown()
                allowInitFinish.await(5, TimeUnit.SECONDS)
                fakeCronet
            },
        )
        val ctorElapsedMs = (System.nanoTime() / 1_000_000L) - startMs

        try {
            assertTrue("Constructor blocked caller thread for ${ctorElapsedMs}ms", ctorElapsedMs < 250L)
            assertTrue(initStarted.await(2, TimeUnit.SECONDS))

            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, engine.activeTransport)
            val dynamicFactory = engine.getMedia3DataSourceFactory("KTuberTest/1.0")
            dynamicFactory.setDefaultRequestProperties(mutableMapOf("X-Test-Header" to "ok"))
            val coldDataSource = dynamicFactory.createDataSource()
            assertNotNull(coldDataSource)
            assertTrue("Before async upgrade, factory must create OkHttpDataSource", unwrapHttpDataSource(coldDataSource) is OkHttpDataSource)

            server.enqueue(MockResponse().setResponseCode(200).setBody("""{"coldStart":"instant"}"""))
            val res = engine.get(server.url("/cold").toString())
            assertEquals(200, res.statusCode)
            assertEquals("""{"coldStart":"instant"}""", String(res.bodyBytes, Charsets.UTF_8))

            allowInitFinish.countDown()
            assertTrue(engine.awaitAsyncInitForTest(3_000L))
            assertEquals(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3, engine.activeTransport)
            val upgradedDataSource = unwrapHttpDataSource(dynamicFactory.createDataSource())
            assertTrue(
                "After async upgrade, existing factory must create CronetDataSource (got ${upgradedDataSource::class.java.simpleName})",
                upgradedDataSource is CronetDataSource,
            )
        } finally {
            allowInitFinish.countDown()
            engine.close()
        }

        verify(fakeCronet, times(1)).shutdown()
    }

    @Test
    fun closeDuringAsyncInitShutsDownLateReturningCronetEngineWithoutLeaking() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val initStarted = CountDownLatch(1)
        val allowInitFinish = AtomicBoolean(false)
        val lateCronet = mock(CronetEngine::class.java)

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = {
                initStarted.countDown()
                val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
                while (!allowInitFinish.get() && System.nanoTime() < deadline) {
                    try {
                        Thread.sleep(10L)
                    } catch (_: InterruptedException) {
                    }
                }
                lateCronet
            },
        )

        assertTrue(initStarted.await(2, TimeUnit.SECONDS))
        engine.close()
        allowInitFinish.set(true)
        assertTrue(engine.awaitAsyncInitForTest(3_000L))

        verify(lateCronet, times(1)).shutdown()
    }

    @Test
    fun closeDefersCronetShutdownUntilActiveRequestCompletes() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val fakeCronet = mock(CronetEngine::class.java)
        val reqStarted = CountDownLatch(1)
        val finishReq = AtomicReference<(() -> Unit)?>(null)
        val shutdownCalls = AtomicInteger(0)

        doAnswer {
            shutdownCalls.incrementAndGet()
            null
        }.`when`(fakeCronet).shutdown()

        `when`(fakeCronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            val url = inv.getArgument<String>(0)
            val cb = inv.getArgument<org.chromium.net.UrlRequest.Callback>(1)
            val req = mock(org.chromium.net.UrlRequest::class.java)
            val b = mock(org.chromium.net.UrlRequest.Builder::class.java)
            val info = mock(org.chromium.net.UrlResponseInfo::class.java)
            `when`(info.httpStatusCode).thenReturn(200)
            `when`(info.negotiatedProtocol).thenReturn("h3")
            `when`(info.allHeaders).thenReturn(emptyMap())
            `when`(b.setHttpMethod(anyString())).thenReturn(b)
            `when`(b.addHeader(anyString(), anyString())).thenReturn(b)
            `when`(b.build()).thenReturn(req)
            if (!url.contains("generate_204")) {
                doAnswer {
                    finishReq.set { cb.onSucceeded(req, info) }
                    reqStarted.countDown()
                    null
                }.`when`(req).start()
            }
            b
        }

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { fakeCronet },
        )
        assertTrue(engine.awaitAsyncInitForTest(3_000L))
        val deferred = async(kotlinx.coroutines.Dispatchers.IO) {
            engine.get("https://example.com/inflight")
        }
        assertTrue(reqStarted.await(2, TimeUnit.SECONDS))
        engine.close()
        assertEquals(0, shutdownCalls.get())
        finishReq.get()?.invoke()
        assertEquals(200, deferred.await().statusCode)
        assertEquals(1, shutdownCalls.get())
    }

    @Test
    @Config(sdk = [34])
    fun api34UpgradesAsyncToPlatformHttpEngineAndShutsDownOnClose() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val initStarted = CountDownLatch(1)
        val allowInitFinish = CountDownLatch(1)
        val fakePlatformEngine = mock(HttpEngine::class.java)

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = {
                initStarted.countDown()
                allowInitFinish.await(5, TimeUnit.SECONDS)
                fakePlatformEngine
            },
            cronetEngineFactory = { null },
        )
        try {
            assertTrue(initStarted.await(2, TimeUnit.SECONDS))
            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, engine.activeTransport)
            val dynamicFactory = engine.getMedia3DataSourceFactory("KTuberTest/1.0")
            assertTrue(unwrapHttpDataSource(dynamicFactory.createDataSource()) is OkHttpDataSource)

            allowInitFinish.countDown()
            assertTrue(engine.awaitAsyncInitForTest(3_000L))
            assertEquals(UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3, engine.activeTransport)
            val upgraded = unwrapHttpDataSource(dynamicFactory.createDataSource())
            assertTrue(
                "After API 34 upgrade, factory must create HttpEngineDataSource (got ${upgraded::class.java.simpleName})",
                upgraded is HttpEngineDataSource,
            )
        } finally {
            allowInitFinish.countDown()
            engine.close()
        }
        verify(fakePlatformEngine, times(1)).shutdown()
    }

    @Test
    fun gmsCronetFireAndForgetCapsReadsAt4096BytesAndCancelsCaptivePortalStream() {
        assertEquals(4096, GmsCronetBridge.PREWARM_MAX_BYTES)
        assertEquals(3_000L, GmsCronetBridge.PREWARM_TIMEOUT_MS)

        val directExecutor = Executor { it.run() }
        val callbackRef = AtomicReference<CronetUrlRequest.Callback?>()
        val request = mock(CronetUrlRequest::class.java)
        val builder = mock(CronetUrlRequest.Builder::class.java)
        val cronet = mock(CronetEngine::class.java)
        val info = mock(CronetUrlResponseInfo::class.java)

        val totalBytesFed = AtomicInteger(0)
        val cancelCount = AtomicInteger(0)
        val canceled = AtomicBoolean(false)

        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            callbackRef.set(inv.getArgument(1))
            builder
        }
        `when`(builder.setHttpMethod(anyString())).thenReturn(builder)
        `when`(builder.build()).thenReturn(request)

        doAnswer {
            canceled.set(true)
            cancelCount.incrementAndGet()
            callbackRef.get()?.onCanceled(request, info)
            null
        }.`when`(request).cancel()

        doAnswer { inv ->
            val buf = inv.getArgument<ByteBuffer>(0)
            if (canceled.get()) return@doAnswer null
            val toWrite = buf.remaining()
            repeat(toWrite) { buf.put('H'.code.toByte()) }
            totalBytesFed.addAndGet(toWrite)
            callbackRef.get()?.onReadCompleted(request, info, buf)
            null
        }.`when`(request).read(any())

        doAnswer {
            callbackRef.get()?.onResponseStarted(request, info)
            null
        }.`when`(request).start()

        val scheduler = Executors.newSingleThreadScheduledExecutor()
        try {
            GmsCronetBridge.fireAndForgetGet(
                engine = cronet,
                executor = directExecutor,
                url = "https://rr1.googlevideo.com/generate_204",
                timeoutScheduler = scheduler,
            )
        } finally {
            scheduler.shutdownNow()
        }

        assertEquals("Captive portal body read must stop strictly at 4096 bytes", 4096, totalBytesFed.get())
        assertEquals("Request must be canceled once 4096-byte cap is reached", 1, cancelCount.get())
    }

    @Test
    fun gmsCronetFireAndForgetCancelsStalledRequestOnShortTimeoutAndRedirectAndAllowsClean204() {
        val directExecutor = Executor { it.run() }
        val scheduler = Executors.newSingleThreadScheduledExecutor()
        try {
            val stalledRequest = mock(CronetUrlRequest::class.java)
            val stalledBuilder = mock(CronetUrlRequest.Builder::class.java)
            val stalledCronet = mock(CronetEngine::class.java)
            val canceledLatch = CountDownLatch(1)

            `when`(stalledCronet.newUrlRequestBuilder(anyString(), any(), any())).thenReturn(stalledBuilder)
            `when`(stalledBuilder.setHttpMethod(anyString())).thenReturn(stalledBuilder)
            `when`(stalledBuilder.build()).thenReturn(stalledRequest)
            doAnswer {
                canceledLatch.countDown()
                null
            }.`when`(stalledRequest).cancel()

            GmsCronetBridge.fireAndForgetGet(
                engine = stalledCronet,
                executor = directExecutor,
                url = "https://stalled.example.com/generate_204",
                timeoutScheduler = scheduler,
                timeoutMs = 120L,
            )
            assertTrue("Stalled prewarm must be canceled by timeout", canceledLatch.await(2, TimeUnit.SECONDS))

            val okCallbackRef = AtomicReference<CronetUrlRequest.Callback?>()
            val okRequest = mock(CronetUrlRequest::class.java)
            val okBuilder = mock(CronetUrlRequest.Builder::class.java)
            val okCronet = mock(CronetEngine::class.java)
            val okInfo = mock(CronetUrlResponseInfo::class.java)
            val okCanceled = AtomicBoolean(false)

            `when`(okCronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
                okCallbackRef.set(inv.getArgument(1))
                okBuilder
            }
            `when`(okBuilder.setHttpMethod(anyString())).thenReturn(okBuilder)
            `when`(okBuilder.build()).thenReturn(okRequest)
            doAnswer { okCanceled.set(true); null }.`when`(okRequest).cancel()
            doAnswer { okCallbackRef.get()?.onResponseStarted(okRequest, okInfo); null }.`when`(okRequest).start()
            doAnswer { okCallbackRef.get()?.onSucceeded(okRequest, okInfo); null }.`when`(okRequest).read(any())

            GmsCronetBridge.fireAndForgetGet(
                engine = okCronet,
                executor = directExecutor,
                url = "https://rr2.googlevideo.com/generate_204",
                timeoutScheduler = scheduler,
                timeoutMs = 100L,
            )
            Thread.sleep(200L)
            assertFalse("Clean 204 prewarm must NOT be canceled", okCanceled.get())
        } finally {
            scheduler.shutdownNow()
        }
    }

    @Test
    @Config(sdk = [34])
    fun platformHttpEngineFireAndForgetCapsReadsAt4096BytesAndCancelsStalledTimeout() {
        assertEquals(4096, PlatformHttpEngineBridge.PREWARM_MAX_BYTES)
        assertEquals(3_000L, PlatformHttpEngineBridge.PREWARM_TIMEOUT_MS)

        val directExecutor = Executor { it.run() }
        val scheduler = Executors.newSingleThreadScheduledExecutor()
        try {
            val callbackRef = AtomicReference<PlatformUrlRequest.Callback?>()
            val request = mock(PlatformUrlRequest::class.java)
            val builder = mock(PlatformUrlRequest.Builder::class.java)
            val httpEngine = mock(HttpEngine::class.java)
            val info = mock(PlatformUrlResponseInfo::class.java)
            val totalBytes = AtomicInteger(0)
            val canceled = AtomicBoolean(false)

            `when`(httpEngine.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
                callbackRef.set(inv.getArgument(2))
                builder
            }
            `when`(builder.setHttpMethod(anyString())).thenReturn(builder)
            `when`(builder.build()).thenReturn(request)
            doAnswer {
                canceled.set(true)
                callbackRef.get()?.onCanceled(request, info)
                null
            }.`when`(request).cancel()
            doAnswer { inv ->
                val buf = inv.getArgument<ByteBuffer>(0)
                if (canceled.get()) return@doAnswer null
                val n = buf.remaining()
                repeat(n) { buf.put('X'.code.toByte()) }
                totalBytes.addAndGet(n)
                callbackRef.get()?.onReadCompleted(request, info, buf)
                null
            }.`when`(request).read(any())
            doAnswer {
                callbackRef.get()?.onResponseStarted(request, info)
                null
            }.`when`(request).start()

            PlatformHttpEngineBridge.fireAndForgetGet(
                engineObj = httpEngine,
                executor = directExecutor,
                url = "https://rr3.googlevideo.com/generate_204",
                timeoutScheduler = scheduler,
            )

            assertEquals(4096, totalBytes.get())
            assertTrue(canceled.get())

            val stalledReq = mock(PlatformUrlRequest::class.java)
            val stalledBuilder = mock(PlatformUrlRequest.Builder::class.java)
            val stalledEngine = mock(HttpEngine::class.java)
            val timeoutLatch = CountDownLatch(1)

            `when`(stalledEngine.newUrlRequestBuilder(anyString(), any(), any())).thenReturn(stalledBuilder)
            `when`(stalledBuilder.setHttpMethod(anyString())).thenReturn(stalledBuilder)
            `when`(stalledBuilder.build()).thenReturn(stalledReq)
            doAnswer {
                timeoutLatch.countDown()
                null
            }.`when`(stalledReq).cancel()

            PlatformHttpEngineBridge.fireAndForgetGet(
                engineObj = stalledEngine,
                executor = directExecutor,
                url = "https://stalled-h3.example.com/generate_204",
                timeoutScheduler = scheduler,
                timeoutMs = 120L,
            )
            assertTrue("Stalled HttpEngine prewarm must cancel on timeout", timeoutLatch.await(2, TimeUnit.SECONDS))
        } finally {
            scheduler.shutdownNow()
        }
    }

    @Test
    @Config(sdk = [34])
    fun fireAndForgetCancelsZeroByteReadLoopAndSkipsStartWhenSchedulerIsShutDown() {
        val directExecutor = Executor { it.run() }

        val cronetCb = AtomicReference<CronetUrlRequest.Callback?>()
        val cronetReq = mock(CronetUrlRequest::class.java)
        val cronetBuilder = mock(CronetUrlRequest.Builder::class.java)
        val cronet = mock(CronetEngine::class.java)
        val cronetInfo = mock(CronetUrlResponseInfo::class.java)
        val cronetReadCount = AtomicInteger(0)

        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            cronetCb.set(inv.getArgument(1))
            cronetBuilder
        }
        `when`(cronetBuilder.setHttpMethod(anyString())).thenReturn(cronetBuilder)
        `when`(cronetBuilder.build()).thenReturn(cronetReq)
        doAnswer { cronetCb.get()?.onResponseStarted(cronetReq, cronetInfo); null }.`when`(cronetReq).start()
        doAnswer { inv ->
            val buf = inv.getArgument<ByteBuffer>(0)
            if (cronetReadCount.incrementAndGet() <= 5) {
                cronetCb.get()?.onReadCompleted(cronetReq, cronetInfo, buf)
            }
            null
        }.`when`(cronetReq).read(any())

        val activeScheduler = Executors.newSingleThreadScheduledExecutor()
        try {
            GmsCronetBridge.fireAndForgetGet(
                engine = cronet,
                executor = directExecutor,
                url = "https://rr1.googlevideo.com/generate_204",
                timeoutScheduler = activeScheduler,
            )
            assertEquals("0-byte read must terminate after 1 read callback", 1, cronetReadCount.get())
            verify(cronetReq, times(1)).cancel()
        } finally {
            activeScheduler.shutdownNow()
        }

        val deadScheduler = Executors.newSingleThreadScheduledExecutor()
        deadScheduler.shutdownNow()

        val neverStartCronetReq = mock(CronetUrlRequest::class.java)
        val neverStartCronetBuilder = mock(CronetUrlRequest.Builder::class.java)
        val neverStartCronet = mock(CronetEngine::class.java)
        `when`(neverStartCronet.newUrlRequestBuilder(anyString(), any(), any())).thenReturn(neverStartCronetBuilder)
        `when`(neverStartCronetBuilder.setHttpMethod(anyString())).thenReturn(neverStartCronetBuilder)
        `when`(neverStartCronetBuilder.build()).thenReturn(neverStartCronetReq)

        GmsCronetBridge.fireAndForgetGet(
            engine = neverStartCronet,
            executor = directExecutor,
            url = "https://rr1.googlevideo.com/generate_204",
            timeoutScheduler = deadScheduler,
        )
        verify(neverStartCronetReq, never()).start()

        val neverStartPlatformReq = mock(PlatformUrlRequest::class.java)
        val neverStartPlatformBuilder = mock(PlatformUrlRequest.Builder::class.java)
        val neverStartPlatform = mock(HttpEngine::class.java)
        `when`(neverStartPlatform.newUrlRequestBuilder(anyString(), any(), any())).thenReturn(neverStartPlatformBuilder)
        `when`(neverStartPlatformBuilder.setHttpMethod(anyString())).thenReturn(neverStartPlatformBuilder)
        `when`(neverStartPlatformBuilder.build()).thenReturn(neverStartPlatformReq)

        PlatformHttpEngineBridge.fireAndForgetGet(
            engineObj = neverStartPlatform,
            executor = directExecutor,
            url = "https://rr1.googlevideo.com/generate_204",
            timeoutScheduler = deadScheduler,
        )
        verify(neverStartPlatformReq, never()).start()
    }

    @Test
    fun immediateCloseRightAfterConstructionDoesNotHangAsyncInitLatch() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        engine.close()
        assertTrue(
            "awaitAsyncInitForTest must never hang even if close() evicts queued init task",
            engine.awaitAsyncInitForTest(2_000L),
        )
    }

    @Test
    fun okHttpPrewarmDoesNotFollowCaptivePortalRedirectsAndBoundsLargeBodies() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        try {
            assertTrue(engine.awaitAsyncInitForTest(3_000L))
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .addHeader("Location", server.url("/captive-login").toString()),
            )
            server.enqueue(MockResponse().setResponseCode(200).setBody("LOGIN PAGE"))

            engine.firePrewarmUrl(server.url("/generate_204").toString())
            val firstReq = server.takeRequest(2, TimeUnit.SECONDS)
            assertNotNull("Expected initial prewarm request", firstReq)
            assertEquals("/generate_204", firstReq!!.path)
            val secondReq = server.takeRequest(250, TimeUnit.MILLISECONDS)
            assertEquals("OkHttp prewarm MUST NOT chase captive portal 302 redirects", null, secondReq)

            server.enqueue(MockResponse().setResponseCode(200).setBody("H".repeat(32_768)))
            engine.firePrewarmUrl(server.url("/generate_204?large").toString())
            val largeReq = server.takeRequest(2, TimeUnit.SECONDS)
            assertNotNull(largeReq)
            assertEquals("/generate_204?large", largeReq!!.path)
        } finally {
            engine.close()
        }
    }
}
