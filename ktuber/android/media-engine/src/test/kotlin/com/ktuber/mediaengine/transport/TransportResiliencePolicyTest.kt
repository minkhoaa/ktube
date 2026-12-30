package com.ktuber.mediaengine.transport

import android.content.Context
import android.net.http.HttpEngine
import android.net.http.UrlRequest as PlatformUrlRequest
import android.net.http.UrlResponseInfo as PlatformUrlResponseInfo
import androidx.test.core.app.ApplicationProvider
import java.io.ByteArrayOutputStream
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.DeflaterOutputStream
import java.util.zip.GZIPOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.chromium.net.CronetEngine
import org.chromium.net.NetworkException as CronetNetworkException
import org.chromium.net.UrlRequest as CronetUrlRequest
import org.chromium.net.UrlResponseInfo as CronetUrlResponseInfo
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class TransportResiliencePolicyTest {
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

    private fun gzipBytes(input: ByteArray): ByteArray {
        return ByteArrayOutputStream().use { out ->
            GZIPOutputStream(out).use { gz -> gz.write(input) }
            out.toByteArray()
        }
    }

    private fun deflateBytes(input: ByteArray): ByteArray {
        return ByteArrayOutputStream().use { out ->
            DeflaterOutputStream(out).use { df -> df.write(input) }
            out.toByteArray()
        }
    }

    @Test
    fun policyValidationBoundsAlternateAttemptsAndPositiveLimits() {
        assertEquals(1, TransportRequestPolicy.DEFAULT_EXTRACTION.maxAlternateAttempts)
        assertTrue(TransportRequestPolicy.DEFAULT_EXTRACTION.isMethodSafeForFallback("GET"))
        assertTrue(TransportRequestPolicy.DEFAULT_EXTRACTION.isMethodSafeForFallback("HEAD"))
        assertFalse(TransportRequestPolicy.DEFAULT_EXTRACTION.isMethodSafeForFallback("POST"))
        assertTrue(
            TransportRequestPolicy(retryableNonIdempotent = true).isMethodSafeForFallback("POST"),
        )

        val invalid = listOf(
            { TransportRequestPolicy(maxAlternateAttempts = 2) },
            { TransportRequestPolicy(maxAlternateAttempts = -1) },
            { TransportRequestPolicy(totalDeadlineMs = 0L) },
            { TransportRequestPolicy(connectTimeoutMs = 0L) },
            { TransportRequestPolicy(readTimeoutMs = 0L) },
            { TransportRequestPolicy(maxResponseBytes = 0) },
            { TransportRequestPolicy(maxDecodedResponseBytes = 0) },
            { TransportRequestPolicy(maxRedirects = -1) },
        )
        for (block in invalid) {
            try {
                block()
                fail("Expected IllegalArgumentException for invalid TransportRequestPolicy")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    @Test
    fun failureKindClassificationDistinguishesTransientVsAuthAndLimits() {
        assertEquals(TransportFailureKind.NONE, TransportFailureKind.fromStatusCode(200))
        assertEquals(TransportFailureKind.NONE, TransportFailureKind.fromStatusCode(302))
        assertEquals(TransportFailureKind.HTTP_AUTH, TransportFailureKind.fromStatusCode(401))
        assertEquals(TransportFailureKind.HTTP_AUTH, TransportFailureKind.fromStatusCode(403))
        assertEquals(TransportFailureKind.HTTP_GONE, TransportFailureKind.fromStatusCode(410))
        assertEquals(TransportFailureKind.HTTP_CLIENT_ERROR, TransportFailureKind.fromStatusCode(429))
        assertEquals(TransportFailureKind.HTTP_SERVER_ERROR, TransportFailureKind.fromStatusCode(503))

        assertTrue(TransportFailureKind.TIMEOUT.isTransientTransportFailure)
        assertTrue(TransportFailureKind.CONNECT.isTransientTransportFailure)
        assertTrue(TransportFailureKind.TLS_HANDSHAKE.isTransientTransportFailure)
        assertTrue(TransportFailureKind.QUIC_PROTOCOL.isTransientTransportFailure)
        assertTrue(TransportFailureKind.NETWORK_IO.isTransientTransportFailure)

        assertFalse(TransportFailureKind.HTTP_AUTH.isTransientTransportFailure)
        assertFalse(TransportFailureKind.HTTP_GONE.isTransientTransportFailure)
        assertFalse(TransportFailureKind.HTTP_CLIENT_ERROR.isTransientTransportFailure)
        assertFalse(TransportFailureKind.RESPONSE_TOO_LARGE.isTransientTransportFailure)
        assertFalse(TransportFailureKind.DECODED_RESPONSE_TOO_LARGE.isTransientTransportFailure)
        assertFalse(TransportFailureKind.REDIRECT_LIMIT.isTransientTransportFailure)
        assertFalse(TransportFailureKind.CANCELLED.isTransientTransportFailure)
        assertFalse(TransportFailureKind.DNS.isTransientTransportFailure)
    }

    @Test
    fun decodeBodyWithLimitRejectsGzipAndDeflateCompressionBombs() {
        val expanded = ByteArray(128 * 1024) { 'A'.code.toByte() }
        val gzipped = gzipBytes(expanded)
        assertTrue("Compressed payload should be much smaller than expanded", gzipped.size < 4 * 1024)

        try {
            TransportUtils.decodeBodyWithLimit(
                bytes = gzipped,
                headers = mapOf("Content-Encoding" to listOf("gzip")),
                maxDecodedBytes = 8 * 1024,
                url = "https://example.com/bomb",
                transport = "test",
            )
            fail("Expected DECODED_RESPONSE_TOO_LARGE for gzip bomb")
        } catch (e: TransportRequestException) {
            assertEquals(TransportFailureKind.DECODED_RESPONSE_TOO_LARGE, e.failureKind)
        }

        val deflated = deflateBytes(expanded)
        assertTrue(deflated.size < 4 * 1024)
        try {
            TransportUtils.decodeBodyWithLimit(
                bytes = deflated,
                headers = mapOf("Content-Encoding" to listOf("deflate")),
                maxDecodedBytes = 8 * 1024,
                url = "https://example.com/deflate-bomb",
                transport = "test",
            )
            fail("Expected DECODED_RESPONSE_TOO_LARGE for deflate bomb")
        } catch (e: TransportRequestException) {
            assertEquals(TransportFailureKind.DECODED_RESPONSE_TOO_LARGE, e.failureKind)
        }
    }

    @Test
    @Config(sdk = [34])
    fun equivalentTimeoutsEnforcedAcrossOkHttpCronetAndPlatformHttpEngine() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val shortPolicy = TransportRequestPolicy(
            totalDeadlineMs = 250L,
            connectTimeoutMs = 150L,
            readTimeoutMs = 150L,
            writeTimeoutMs = 150L,
            allowAlternateTransportFallback = false,
        )

        val okEngine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        try {
            assertTrue(okEngine.awaitAsyncInitForTest(2_000L))
            server.enqueue(
                MockResponse()
                    .setResponseCode(200)
                    .setBody("slow response")
                    .setBodyDelay(2, TimeUnit.SECONDS),
            )
            try {
                okEngine.get(server.url("/slow").toString(), policy = shortPolicy)
                fail("Expected OkHttp timeout")
            } catch (e: Exception) {
                assertEquals(TransportFailureKind.TIMEOUT, TransportUtils.classifyFailure(e))
            }
        } finally {
            okEngine.close()
        }

        val directExecutor = Executor { it.run() }
        val scheduler = Executors.newSingleThreadScheduledExecutor()
        try {
            val cronet = mock(CronetEngine::class.java)
            val cronetBuilder = mock(CronetUrlRequest.Builder::class.java)
            val cronetReq = mock(CronetUrlRequest::class.java)
            val cronetCanceled = CountDownLatch(1)
            `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenReturn(cronetBuilder)
            `when`(cronetBuilder.setHttpMethod(anyString())).thenReturn(cronetBuilder)
            `when`(cronetBuilder.build()).thenReturn(cronetReq)
            doAnswer {
                cronetCanceled.countDown()
                null
            }.`when`(cronetReq).cancel()

            try {
                GmsCronetBridge.executeRequest(
                    engine = cronet,
                    executor = directExecutor,
                    method = "GET",
                    url = "https://stalled.example.com/cronet",
                    headers = emptyMap(),
                    bodyBytes = null,
                    policy = shortPolicy,
                    timeoutScheduler = scheduler,
                )
                fail("Expected Cronet timeout")
            } catch (e: SocketTimeoutException) {
                assertEquals(TransportFailureKind.TIMEOUT, TransportUtils.classifyFailure(e))
            }
            assertTrue("Cronet request must be canceled on timeout", cronetCanceled.await(1, TimeUnit.SECONDS))

            val httpEngine = mock(HttpEngine::class.java)
            val platformBuilder = mock(PlatformUrlRequest.Builder::class.java)
            val platformReq = mock(PlatformUrlRequest::class.java)
            val platformInfo = mock(PlatformUrlResponseInfo::class.java)
            val platformHeaderMap = mock(android.net.http.HeaderBlock::class.java)
            val platformCb = AtomicReference<PlatformUrlRequest.Callback?>()
            val platformCanceled = CountDownLatch(1)

            `when`(platformHeaderMap.asMap).thenReturn(emptyMap())
            `when`(platformInfo.headers).thenReturn(platformHeaderMap)
            `when`(httpEngine.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
                platformCb.set(inv.getArgument(2))
                platformBuilder
            }
            `when`(platformBuilder.setHttpMethod(anyString())).thenReturn(platformBuilder)
            `when`(platformBuilder.build()).thenReturn(platformReq)
            doAnswer {
                platformCb.get()?.onResponseStarted(platformReq, platformInfo)
                null
            }.`when`(platformReq).start()
            doAnswer {
                platformCanceled.countDown()
                null
            }.`when`(platformReq).cancel()

            try {
                PlatformHttpEngineBridge.executeRequest(
                    engineObj = httpEngine,
                    executor = directExecutor,
                    method = "GET",
                    url = "https://stalled.example.com/platform",
                    headers = emptyMap(),
                    bodyBytes = null,
                    policy = shortPolicy,
                    timeoutScheduler = scheduler,
                )
                fail("Expected PlatformHttpEngine read timeout")
            } catch (e: SocketTimeoutException) {
                assertEquals(TransportFailureKind.TIMEOUT, TransportUtils.classifyFailure(e))
            }
            assertTrue("Platform request must be canceled on timeout", platformCanceled.await(1, TimeUnit.SECONDS))
        } finally {
            scheduler.shutdownNow()
        }
    }

    @Test
    @Config(sdk = [34])
    fun oversizedRawAndDecodedBodiesRejectedAcrossAllTransports() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val tightPolicy = TransportRequestPolicy(
            maxResponseBytes = 4 * 1024,
            maxDecodedResponseBytes = 8 * 1024,
            allowAlternateTransportFallback = false,
        )
        val rawOversized = ByteArray(12 * 1024) { 'R'.code.toByte() }
        val gzippedBomb = gzipBytes(ByteArray(64 * 1024) { 'Z'.code.toByte() })
        assertTrue("Gzipped payload must fit under maxResponseBytes", gzippedBomb.size < tightPolicy.maxResponseBytes)

        val okEngine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        try {
            assertTrue(okEngine.awaitAsyncInitForTest(2_000L))
            server.enqueue(
                MockResponse()
                    .setResponseCode(200)
                    .setChunkedBody(Buffer().write(rawOversized), 1024),
            )
            try {
                okEngine.get(server.url("/raw-large").toString(), policy = tightPolicy)
                fail("Expected RESPONSE_TOO_LARGE on OkHttp chunked body")
            } catch (e: TransportRequestException) {
                assertEquals(TransportFailureKind.RESPONSE_TOO_LARGE, e.failureKind)
            }

            server.enqueue(
                MockResponse()
                    .setResponseCode(200)
                    .addHeader("Content-Encoding", "gzip")
                    .setBody(Buffer().write(gzippedBomb)),
            )
            try {
                okEngine.get(server.url("/gzip-bomb").toString(), policy = tightPolicy)
                fail("Expected DECODED_RESPONSE_TOO_LARGE on OkHttp gzip bomb")
            } catch (e: TransportRequestException) {
                assertEquals(TransportFailureKind.DECODED_RESPONSE_TOO_LARGE, e.failureKind)
            }
        } finally {
            okEngine.close()
        }

        val directExecutor = Executor { it.run() }
        val scheduler = Executors.newSingleThreadScheduledExecutor()
        try {
            runCronetMockResponse(
                executor = directExecutor,
                scheduler = scheduler,
                headers = emptyMap(),
                payload = rawOversized,
                policy = tightPolicy,
                expectedKind = TransportFailureKind.RESPONSE_TOO_LARGE,
            )
            runCronetMockResponse(
                executor = directExecutor,
                scheduler = scheduler,
                headers = mapOf("Content-Encoding" to listOf("gzip")),
                payload = gzippedBomb,
                policy = tightPolicy,
                expectedKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
            )
            runCronetMockResponse(
                executor = directExecutor,
                scheduler = scheduler,
                headers = mapOf(
                    "Content-Encoding" to listOf("gzip"),
                    "Content-Length" to listOf(gzippedBomb.size.toString()),
                ),
                payload = ByteArray(16 * 1024) { 'D'.code.toByte() },
                policy = tightPolicy,
                expectedKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
            )

            runPlatformMockResponse(
                executor = directExecutor,
                scheduler = scheduler,
                headers = emptyMap(),
                payload = rawOversized,
                policy = tightPolicy,
                expectedKind = TransportFailureKind.RESPONSE_TOO_LARGE,
            )
            runPlatformMockResponse(
                executor = directExecutor,
                scheduler = scheduler,
                headers = mapOf("Content-Encoding" to listOf("gzip")),
                payload = gzippedBomb,
                policy = tightPolicy,
                expectedKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
            )
            runPlatformMockResponse(
                executor = directExecutor,
                scheduler = scheduler,
                headers = mapOf(
                    "Content-Encoding" to listOf("br"),
                    "Content-Length" to listOf("512"),
                ),
                payload = ByteArray(16 * 1024) { 'B'.code.toByte() },
                policy = tightPolicy,
                expectedKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
            )
        } finally {
            scheduler.shutdownNow()
        }
    }

    private suspend fun runCronetMockResponse(
        executor: Executor,
        scheduler: java.util.concurrent.ScheduledExecutorService,
        headers: Map<String, List<String>>,
        payload: ByteArray,
        policy: TransportRequestPolicy,
        expectedKind: TransportFailureKind,
    ) {
        val cronet = mock(CronetEngine::class.java)
        val builder = mock(CronetUrlRequest.Builder::class.java)
        val req = mock(CronetUrlRequest::class.java)
        val info = mock(CronetUrlResponseInfo::class.java)
        val cb = AtomicReference<CronetUrlRequest.Callback?>()
        var offset = 0

        `when`(info.allHeaders).thenReturn(headers)
        `when`(info.httpStatusCode).thenReturn(200)
        `when`(info.negotiatedProtocol).thenReturn("h3")
        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            cb.set(inv.getArgument(1))
            builder
        }
        `when`(builder.setHttpMethod(anyString())).thenReturn(builder)
        `when`(builder.build()).thenReturn(req)
        doAnswer { cb.get()?.onResponseStarted(req, info); null }.`when`(req).start()
        doAnswer { inv ->
            val buf = inv.getArgument<ByteBuffer>(0)
            if (offset >= payload.size) {
                cb.get()?.onSucceeded(req, info)
            } else {
                val n = minOf(buf.remaining(), payload.size - offset)
                buf.put(payload, offset, n)
                offset += n
                cb.get()?.onReadCompleted(req, info, buf)
            }
            null
        }.`when`(req).read(any())

        try {
            GmsCronetBridge.executeRequest(
                engine = cronet,
                executor = executor,
                method = "GET",
                url = "https://example.com/cronet-limit",
                headers = emptyMap(),
                bodyBytes = null,
                policy = policy,
                timeoutScheduler = scheduler,
            )
            fail("Expected $expectedKind from Cronet")
        } catch (e: TransportRequestException) {
            assertEquals(expectedKind, e.failureKind)
        }
    }

    @androidx.annotation.RequiresApi(34)
    private suspend fun runPlatformMockResponse(
        executor: Executor,
        scheduler: java.util.concurrent.ScheduledExecutorService,
        headers: Map<String, List<String>>,
        payload: ByteArray,
        policy: TransportRequestPolicy,
        expectedKind: TransportFailureKind,
    ) {
        val engine = mock(HttpEngine::class.java)
        val builder = mock(PlatformUrlRequest.Builder::class.java)
        val req = mock(PlatformUrlRequest::class.java)
        val info = mock(PlatformUrlResponseInfo::class.java)
        val headerBlock = mock(android.net.http.HeaderBlock::class.java)
        val cb = AtomicReference<PlatformUrlRequest.Callback?>()
        var offset = 0

        `when`(headerBlock.asMap).thenReturn(headers)
        `when`(info.headers).thenReturn(headerBlock)
        `when`(info.httpStatusCode).thenReturn(200)
        `when`(info.negotiatedProtocol).thenReturn("h3")
        `when`(engine.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            cb.set(inv.getArgument(2))
            builder
        }
        `when`(builder.setHttpMethod(anyString())).thenReturn(builder)
        `when`(builder.build()).thenReturn(req)
        doAnswer { cb.get()?.onResponseStarted(req, info); null }.`when`(req).start()
        doAnswer { inv ->
            val buf = inv.getArgument<ByteBuffer>(0)
            if (offset >= payload.size) {
                cb.get()?.onSucceeded(req, info)
            } else {
                val n = minOf(buf.remaining(), payload.size - offset)
                buf.put(payload, offset, n)
                offset += n
                cb.get()?.onReadCompleted(req, info, buf)
            }
            null
        }.`when`(req).read(any())

        try {
            PlatformHttpEngineBridge.executeRequest(
                engineObj = engine,
                executor = executor,
                method = "GET",
                url = "https://example.com/platform-limit",
                headers = emptyMap(),
                bodyBytes = null,
                policy = policy,
                timeoutScheduler = scheduler,
            )
            fail("Expected $expectedKind from PlatformHttpEngine")
        } catch (e: TransportRequestException) {
            assertEquals(expectedKind, e.failureKind)
        }
    }

    @Test
    fun parentCoroutineCancellationCancelsInFlightRequestWithoutFallback() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cronet = mock(CronetEngine::class.java)
        val builder = mock(CronetUrlRequest.Builder::class.java)
        val req = mock(CronetUrlRequest::class.java)
        val started = CountDownLatch(1)
        val canceled = CountDownLatch(1)

        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            val url = inv.getArgument<String>(0)
            if (url.contains("generate_204")) {
                mock(CronetUrlRequest.Builder::class.java).also { pb ->
                    `when`(pb.setHttpMethod(anyString())).thenReturn(pb)
                    `when`(pb.build()).thenReturn(mock(CronetUrlRequest::class.java))
                }
            } else {
                builder
            }
        }
        `when`(builder.setHttpMethod(anyString())).thenReturn(builder)
        `when`(builder.build()).thenReturn(req)
        doAnswer {
            started.countDown()
            null
        }.`when`(req).start()
        doAnswer {
            canceled.countDown()
            null
        }.`when`(req).cancel()

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { cronet },
        )
        try {
            assertTrue(engine.awaitAsyncInitForTest(2_000L))
            server.enqueue(MockResponse().setResponseCode(200).setBody("should never be called"))

            val job = async(start = CoroutineStart.UNDISPATCHED) {
                engine.get(
                    url = server.url("/cancel-me").toString(),
                    policy = TransportRequestPolicy(
                        totalDeadlineMs = 5_000L,
                        connectTimeoutMs = 5_000L,
                        readTimeoutMs = 5_000L,
                        allowAlternateTransportFallback = true,
                        maxAlternateAttempts = 1,
                    ),
                )
            }
            assertTrue("Cronet request should have started", started.await(2, TimeUnit.SECONDS))
            delay(50L)
            job.cancel()
            try {
                job.await()
                fail("Expected CancellationException")
            } catch (_: CancellationException) {
            }
            assertTrue("In-flight Cronet request must be canceled", canceled.await(2, TimeUnit.SECONDS))
            assertEquals("Parent cancellation must NOT trigger fallback to OkHttp", 0, server.requestCount)
        } finally {
            engine.close()
        }
    }

    @Test
    fun transientConnectFailureTriggersOneAlternateForSafeGetButNotPost() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cronet = mock(CronetEngine::class.java)
        val failAttempts = AtomicInteger(0)

        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            val url = inv.getArgument<String>(0)
            val cb = inv.getArgument<CronetUrlRequest.Callback>(1)
            val req = mock(CronetUrlRequest::class.java)
            val b = mock(CronetUrlRequest.Builder::class.java)
            `when`(b.setHttpMethod(anyString())).thenReturn(b)
            `when`(b.addHeader(anyString(), anyString())).thenReturn(b)
            `when`(b.setUploadDataProvider(any(), any())).thenReturn(b)
            `when`(b.build()).thenReturn(req)
            if (!url.contains("generate_204")) {
                doAnswer {
                    failAttempts.incrementAndGet()
                    val netErr = mock(CronetNetworkException::class.java)
                    `when`(netErr.errorCode).thenReturn(CronetNetworkException.ERROR_CONNECTION_REFUSED)
                    `when`(netErr.message).thenReturn("ERR_CONNECTION_REFUSED")
                    cb.onFailed(req, null, netErr)
                    null
                }.`when`(req).start()
            }
            b
        }

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { cronet },
        )
        try {
            assertTrue(engine.awaitAsyncInitForTest(2_000L))

            server.enqueue(MockResponse().setResponseCode(200).setBody("""{"recovered":true}"""))
            val getResult = engine.get(server.url("/safe-get").toString())
            assertEquals(200, getResult.statusCode)
            assertEquals("""{"recovered":true}""", String(getResult.bodyBytes, Charsets.UTF_8))
            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, getResult.actualTransport)
            assertTrue(getResult.fallbackAttempted)
            assertEquals(
                listOf(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3, UnifiedHttpEngine.TRANSPORT_OKHTTP_H2),
                getResult.attemptedTransports,
            )
            assertEquals(1, failAttempts.get())
            assertEquals(1, server.requestCount)

            server.enqueue(MockResponse().setResponseCode(200).setBody("""{"shouldNotRun":true}"""))
            try {
                engine.postJson(
                    url = server.url("/non-idempotent").toString(),
                    headers = emptyMap(),
                    body = """{"action":"mutate"}""",
                )
                fail("Expected POST to fail without replaying on alternate transport")
            } catch (e: TransportRequestException) {
                assertEquals(TransportFailureKind.CONNECT, e.failureKind)
                assertFalse(e.fallbackAttempted)
                assertEquals(listOf(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3), e.attemptedTransports)
            }
            assertEquals("POST must not hit OkHttp fallback server", 1, server.requestCount)

            val retryPost = engine.postJson(
                url = server.url("/retryable-post").toString(),
                headers = emptyMap(),
                body = """{"action":"read"}""",
                policy = TransportRequestPolicy(retryableNonIdempotent = true),
            )
            assertEquals(200, retryPost.statusCode)
            assertTrue(retryPost.fallbackAttempted)
            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, retryPost.actualTransport)
            assertEquals(2, server.requestCount)
        } finally {
            engine.close()
        }
    }

    @Test
    fun http403DoesNotInitiateAlternateTransportCascade() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cronet = mock(CronetEngine::class.java)
        val cronetCalls = AtomicInteger(0)

        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            val url = inv.getArgument<String>(0)
            val cb = inv.getArgument<CronetUrlRequest.Callback>(1)
            val req = mock(CronetUrlRequest::class.java)
            val b = mock(CronetUrlRequest.Builder::class.java)
            val info = mock(CronetUrlResponseInfo::class.java)
            `when`(info.httpStatusCode).thenReturn(403)
            `when`(info.negotiatedProtocol).thenReturn("h3")
            `when`(info.allHeaders).thenReturn(emptyMap())
            `when`(b.setHttpMethod(anyString())).thenReturn(b)
            `when`(b.addHeader(anyString(), anyString())).thenReturn(b)
            `when`(b.build()).thenReturn(req)
            if (!url.contains("generate_204")) {
                doAnswer {
                    cronetCalls.incrementAndGet()
                    cb.onResponseStarted(req, info)
                    null
                }.`when`(req).start()
                doAnswer {
                    cb.onSucceeded(req, info)
                    null
                }.`when`(req).read(any())
            }
            b
        }

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { cronet },
        )
        try {
            assertTrue(engine.awaitAsyncInitForTest(2_000L))
            server.enqueue(MockResponse().setResponseCode(200).setBody("should never fall back"))

            val result = engine.get(server.url("/forbidden").toString())
            assertEquals(403, result.statusCode)
            assertEquals(TransportFailureKind.HTTP_AUTH, result.failureKind)
            assertEquals(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3, result.actualTransport)
            assertEquals("h3", result.negotiatedProtocol)
            assertFalse(result.fallbackAttempted)
            assertEquals(listOf(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3), result.attemptedTransports)
            assertEquals(1, cronetCalls.get())
            assertEquals("HTTP 403 must NOT cascade to OkHttp", 0, server.requestCount)
        } finally {
            engine.close()
        }
    }

    @Test
    fun okHttpEnforcesRedirectPolicyAndKeepsStreamingFactorySeparate() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { null },
        )
        try {
            assertTrue(engine.awaitAsyncInitForTest(2_000L))
            assertNotNull(engine.getMedia3DataSourceFactory("KTuberTest/1.0"))

            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .addHeader("Location", server.url("/target").toString()),
            )
            val noFollow = engine.get(
                url = server.url("/redir").toString(),
                policy = TransportRequestPolicy(followRedirects = false),
            )
            assertEquals(302, noFollow.statusCode)
            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, noFollow.actualTransport)

            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .addHeader("Location", server.url("/hop1").toString()),
            )
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .addHeader("Location", server.url("/hop2").toString()),
            )
            server.enqueue(MockResponse().setResponseCode(200).setBody("too far"))
            try {
                engine.get(
                    url = server.url("/start").toString(),
                    policy = TransportRequestPolicy(followRedirects = true, maxRedirects = 1),
                )
                fail("Expected REDIRECT_LIMIT")
            } catch (e: TransportRequestException) {
                assertEquals(TransportFailureKind.REDIRECT_LIMIT, e.failureKind)
            }
        } finally {
            engine.close()
        }
    }

    @Test
    fun readOnlyRpcPolicyFallsBackToOkHttpOnTransientCronetFailureForPost() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cronet = mock(CronetEngine::class.java)
        val failAttempts = AtomicInteger(0)

        `when`(cronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            val url = inv.getArgument<String>(0)
            val cb = inv.getArgument<CronetUrlRequest.Callback>(1)
            val req = mock(CronetUrlRequest::class.java)
            val b = mock(CronetUrlRequest.Builder::class.java)
            `when`(b.setHttpMethod(anyString())).thenReturn(b)
            `when`(b.addHeader(anyString(), anyString())).thenReturn(b)
            `when`(b.setUploadDataProvider(any(), any())).thenReturn(b)
            `when`(b.build()).thenReturn(req)
            if (!url.contains("generate_204")) {
                doAnswer {
                    failAttempts.incrementAndGet()
                    val netErr = mock(CronetNetworkException::class.java)
                    `when`(netErr.errorCode).thenReturn(CronetNetworkException.ERROR_QUIC_PROTOCOL_FAILED)
                    `when`(netErr.message).thenReturn("ERR_QUIC_PROTOCOL_FAILED")
                    cb.onFailed(req, null, netErr)
                    null
                }.`when`(req).start()
            }
            b
        }

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { cronet },
        )
        try {
            assertTrue(engine.awaitAsyncInitForTest(2_000L))
            server.enqueue(MockResponse().setResponseCode(200).setBody("""{"playabilityStatus":{"status":"OK"}}"""))
            val result = engine.postJson(
                url = server.url("/youtubei/v1/player").toString(),
                headers = emptyMap(),
                body = """{"videoId":"test123"}""",
                policy = TransportRequestPolicy.READ_ONLY_RPC,
            )
            assertEquals(200, result.statusCode)
            assertTrue(result.fallbackAttempted)
            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, result.actualTransport)
            assertEquals(
                listOf(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3, UnifiedHttpEngine.TRANSPORT_OKHTTP_H2),
                result.attemptedTransports,
            )
            assertEquals(1, failAttempts.get())
            assertEquals(1, server.requestCount)
        } finally {
            engine.close()
        }
    }
}
