package com.ktuber.mediaengine.transport

import android.content.Context
import android.os.Build
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadFactory
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.Dispatcher
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.chromium.net.CronetEngine

/**
 * Unified 3-tier HTTP engine shared across InnerTube API calls, PoToken requests,
 * and Media3 ExoPlayer DataSources:
 *  - Tier 1 (API 34+): Platform `android.net.http.HttpEngine` (HTTP/3 QUIC 0-RTT + Brotli)
 *  - Tier 2 (API 24-33): GMS `PlayServicesCronetProvider` / `CronetEngine` (HTTP/3 QUIC 0-RTT + Brotli)
 *  - Tier 3 (Fallback / Instant Cold-Start): `OkHttpClient` (HTTP/2 + transparent Gzip / optional Brotli)
 *
 * Heavy Tier 1 / Tier 2 initialization runs asynchronously on [ioExecutor] so constructing
 * [UnifiedHttpEngine] on the Main Thread never blocks cold start. Requests arriving during
 * the first milliseconds are served immediately by lightweight OkHttp and seamlessly upgrade
 * to `HttpEngine` / `CronetEngine` once async initialization completes.
 */
class UnifiedHttpEngine internal constructor(
    context: Context,
    private val platformEngineFactory: (Context) -> Any?,
    private val cronetEngineFactory: (Context) -> CronetEngine?,
) {
    constructor(context: Context) : this(
        context = context,
        platformEngineFactory = { ctx ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                PlatformHttpEngineBridge.createEngine(ctx)
            } else {
                null
            }
        },
        cronetEngineFactory = { ctx -> GmsCronetBridge.createEngine(ctx) },
    )

    private val appContext: Context = context.applicationContext
    private val closed = AtomicBoolean(false)
    private val lifecycleLock = Any()
    private val initDoneLatch = CountDownLatch(1)
    private val prewarmRateLimiter = PrewarmRateLimiter(windowMs = PREWARM_DEDUP_WINDOW_MS)

    private val ioExecutor: ExecutorService = Executors.newFixedThreadPool(
        IO_THREAD_POOL_SIZE,
        object : ThreadFactory {
            private val idx = AtomicInteger(1)
            override fun newThread(r: Runnable): Thread {
                return Thread(r, "ktuber-http-${idx.getAndIncrement()}").apply {
                    isDaemon = true
                }
            }
        },
    )

    private val prewarmTimeoutExecutor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "ktuber-prewarm-timer").apply {
            isDaemon = true
        }
    }

    // Held as Any? so API 24-33 ART class verifiers do not eagerly load API 34 HttpEngine symbols.
    @Volatile
    private var platformEngine: Any? = null

    @Volatile
    private var cronetEngine: CronetEngine? = null

    @Volatile
    private var lazyOkHttpClient: OkHttpClient? = null

    @Volatile
    private var currentTransport: String = TRANSPORT_OKHTTP_H2

    val activeTransport: String
        get() = currentTransport

    private val initTask = Runnable {
        initializePreferredEngineOnIo()
    }

    init {
        startAsyncEngineInitialization()
    }

    private fun startAsyncEngineInitialization() {
        try {
            ioExecutor.execute(initTask)
        } catch (_: Throwable) {
            initDoneLatch.countDown()
        }
    }

    private fun initializePreferredEngineOnIo() {
        var resolvedPlatform: Any? = null
        var resolvedCronet: CronetEngine? = null
        try {
            if (closed.get()) return

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                resolvedPlatform = try {
                    platformEngineFactory(appContext)
                } catch (t: Throwable) {
                    Log.w(TAG, "Async HttpEngine init failed: ${t.message}")
                    null
                }
            }

            if (resolvedPlatform == null && !closed.get()) {
                resolvedCronet = try {
                    cronetEngineFactory(appContext)
                } catch (t: Throwable) {
                    Log.w(TAG, "Async Cronet init failed: ${t.message}")
                    null
                }
            }

            var shutdownPlatformAfterLock = false
            var shutdownCronetAfterLock = false
            var upgradedToQuic = false

            synchronized(lifecycleLock) {
                if (closed.get()) {
                    shutdownPlatformAfterLock = resolvedPlatform != null
                    shutdownCronetAfterLock = resolvedCronet != null
                } else if (resolvedPlatform != null) {
                    platformEngine = resolvedPlatform
                    currentTransport = TRANSPORT_HTTP_ENGINE_H3
                    upgradedToQuic = true
                } else if (resolvedCronet != null) {
                    cronetEngine = resolvedCronet
                    currentTransport = TRANSPORT_GMS_CRONET_H3
                    upgradedToQuic = true
                } else {
                    currentTransport = TRANSPORT_OKHTTP_H2
                }
            }

            if (shutdownPlatformAfterLock && resolvedPlatform != null &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
            ) {
                PlatformHttpEngineBridge.shutdown(resolvedPlatform)
            }
            if (shutdownCronetAfterLock && resolvedCronet != null) {
                GmsCronetBridge.shutdown(resolvedCronet)
            }

            if (upgradedToQuic && !closed.get()) {
                // Allow the newly upgraded HTTP/3 engine to prewarm sockets immediately,
                // and proactively warm www.youtube.com so Video #1 hits a warm HTTP/3 QUIC socket.
                prewarmRateLimiter.clear()
                prewarmHost(DEFAULT_PREWARM_HOST)
            }
            if (!closed.get()) {
                Log.i(TAG, "UnifiedHttpEngine activeTransport=$currentTransport")
            }
        } finally {
            initDoneLatch.countDown()
        }
    }

    internal fun awaitAsyncInitForTest(timeoutMs: Long = 5_000L): Boolean {
        return initDoneLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
    }

    @OptIn(UnstableApi::class)
    fun getMedia3DataSourceFactory(userAgent: String): HttpDataSource.Factory {
        return DynamicHttpDataSourceFactory(userAgent)
    }

    @OptIn(UnstableApi::class)
    private fun resolveCurrentMedia3DataSourceFactory(userAgent: String): HttpDataSource.Factory {
        val engine = platformEngine
        if (engine != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                return PlatformHttpEngineBridge.createDataSourceFactory(engine, ioExecutor, userAgent)
            } catch (t: Throwable) {
                Log.w(TAG, "HttpEngineDataSource.Factory fallback: ${t.message}")
            }
        }

        val cronet = cronetEngine
        if (cronet != null) {
            try {
                return GmsCronetBridge.createDataSourceFactory(cronet, ioExecutor, userAgent)
            } catch (t: Throwable) {
                Log.w(TAG, "CronetDataSource.Factory fallback to OkHttp: ${t.message}")
            }
        }

        val factory = OkHttpDataSource.Factory(getOrCreateOkHttpClient())
        if (userAgent.isNotBlank()) {
            factory.setUserAgent(userAgent)
        }
        return factory
    }

    @OptIn(UnstableApi::class)
    private inner class DynamicHttpDataSourceFactory(
        private val userAgent: String,
    ) : HttpDataSource.Factory {
        @Volatile
        private var defaultRequestProperties: Map<String, String> = emptyMap()

        override fun createDataSource(): HttpDataSource {
            val delegateFactory = resolveCurrentMedia3DataSourceFactory(userAgent)
            val props = defaultRequestProperties
            if (props.isNotEmpty()) {
                delegateFactory.setDefaultRequestProperties(HashMap(props))
            }
            return delegateFactory.createDataSource()
        }

        override fun setDefaultRequestProperties(
            defaultRequestProperties: MutableMap<String, String>,
        ): HttpDataSource.Factory {
            this.defaultRequestProperties = if (defaultRequestProperties.isEmpty()) {
                emptyMap()
            } else {
                HashMap(defaultRequestProperties)
            }
            return this
        }
    }

    suspend fun postJson(
        url: String,
        headers: Map<String, String>,
        body: String,
    ): HttpResult {
        ensureOpen()
        val bodyBytes = body.toByteArray(Charsets.UTF_8)
        val effectiveHeaders = if (TransportUtils.hasHeader(headers, "Content-Type")) {
            headers
        } else {
            headers + ("Content-Type" to "application/json; charset=UTF-8")
        }

        val engine = platformEngine
        if (engine != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return PlatformHttpEngineBridge.executeRequest(
                engineObj = engine,
                executor = ioExecutor,
                method = "POST",
                url = url,
                headers = effectiveHeaders,
                bodyBytes = bodyBytes,
            )
        }

        val cronet = cronetEngine
        if (cronet != null) {
            return GmsCronetBridge.executeRequest(
                engine = cronet,
                executor = ioExecutor,
                method = "POST",
                url = url,
                headers = effectiveHeaders,
                bodyBytes = bodyBytes,
            )
        }

        return executeOkHttp(
            client = getOrCreateOkHttpClient(),
            method = "POST",
            url = url,
            headers = effectiveHeaders,
            bodyBytes = bodyBytes,
        )
    }

    suspend fun get(
        url: String,
        headers: Map<String, String> = emptyMap(),
    ): HttpResult {
        ensureOpen()
        val engine = platformEngine
        if (engine != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return PlatformHttpEngineBridge.executeRequest(
                engineObj = engine,
                executor = ioExecutor,
                method = "GET",
                url = url,
                headers = headers,
                bodyBytes = null,
            )
        }

        val cronet = cronetEngine
        if (cronet != null) {
            return GmsCronetBridge.executeRequest(
                engine = cronet,
                executor = ioExecutor,
                method = "GET",
                url = url,
                headers = headers,
                bodyBytes = null,
            )
        }

        return executeOkHttp(
            client = getOrCreateOkHttpClient(),
            method = "GET",
            url = url,
            headers = headers,
            bodyBytes = null,
        )
    }

    internal fun resetPrewarmRateLimiter() = prewarmRateLimiter.clear()

    fun prewarmHost(host: String) {
        if (closed.get()) return
        val cleanHost = TransportUtils.sanitizeHost(host) ?: return
        if (prewarmRateLimiter.planSingle(cleanHost) == PrewarmAction.SINGLE_PRIMARY) {
            firePrewarmUrl("https://$cleanHost/generate_204")
        }
    }

    fun prewarmDualSockets(host: String) {
        if (closed.get()) return
        val cleanHost = TransportUtils.sanitizeHost(host) ?: return
        // Fire 2 lightweight probes concurrently to warm dual QUIC/TCP+TLS sockets (video + audio).
        // If prewarmHost() already warmed socket #1 recently, still fire ?conn2 immediately.
        when (prewarmRateLimiter.planDual(cleanHost)) {
            PrewarmAction.DUAL -> {
                firePrewarmUrl("https://$cleanHost/generate_204")
                firePrewarmUrl("https://$cleanHost/generate_204?conn2")
            }
            PrewarmAction.SINGLE_PRIMARY -> {
                firePrewarmUrl("https://$cleanHost/generate_204")
            }
            PrewarmAction.SINGLE_SECONDARY -> {
                firePrewarmUrl("https://$cleanHost/generate_204?conn2")
            }
            PrewarmAction.NONE -> Unit
        }
    }

    fun close() {
        val platformToClose: Any?
        val cronetToClose: CronetEngine?
        val okHttpToClose: OkHttpClient?
        synchronized(lifecycleLock) {
            if (!closed.compareAndSet(false, true)) return
            platformToClose = platformEngine
            platformEngine = null
            cronetToClose = cronetEngine
            cronetEngine = null
            okHttpToClose = lazyOkHttpClient
            lazyOkHttpClient = null
        }
        prewarmRateLimiter.clear()

        if (platformToClose != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            PlatformHttpEngineBridge.shutdown(platformToClose)
        }
        cronetToClose?.let { GmsCronetBridge.shutdown(it) }
        okHttpToClose?.let { shutdownOkHttp(it) }
        prewarmTimeoutExecutor.shutdownNow()
        val dropped = ioExecutor.shutdownNow()
        if (dropped.any { it === initTask }) {
            initDoneLatch.countDown()
        }
    }

    private fun getOrCreateOkHttpClientOrNull(): OkHttpClient? {
        if (closed.get()) return null
        lazyOkHttpClient?.let { return it }
        return synchronized(lifecycleLock) {
            if (closed.get()) return@synchronized null
            lazyOkHttpClient ?: buildOkHttpClient().also { client ->
                lazyOkHttpClient = client
            }
        }
    }

    private fun getOrCreateOkHttpClient(): OkHttpClient {
        return getOrCreateOkHttpClientOrNull()
            ?: throw IOException("UnifiedHttpEngine has been closed")
    }

    private fun ensureOpen() {
        if (closed.get()) {
            throw IOException("UnifiedHttpEngine has been closed")
        }
    }

    internal fun firePrewarmUrl(url: String) {
        try {
            ioExecutor.execute {
                if (closed.get()) return@execute
                val engine = platformEngine
                if (engine != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    PlatformHttpEngineBridge.fireAndForgetGet(
                        engineObj = engine,
                        executor = ioExecutor,
                        url = url,
                        timeoutScheduler = prewarmTimeoutExecutor,
                    )
                    return@execute
                }
                val cronet = cronetEngine
                if (cronet != null) {
                    GmsCronetBridge.fireAndForgetGet(
                        engine = cronet,
                        executor = ioExecutor,
                        url = url,
                        timeoutScheduler = prewarmTimeoutExecutor,
                    )
                    return@execute
                }
                val baseClient = getOrCreateOkHttpClientOrNull() ?: return@execute
                // Shallow-clone shares ConnectionPool + Dispatcher while blocking captive-portal redirects.
                val prewarmClient = baseClient.newBuilder()
                    .followRedirects(false)
                    .followSslRedirects(false)
                    .build()
                val req = Request.Builder().url(url).get().build()
                val call = prewarmClient.newCall(req)
                call.timeout().timeout(PREWARM_TIMEOUT_MS, TimeUnit.MILLISECONDS)
                call.enqueue(
                    object : Callback {
                        override fun onFailure(call: Call, e: IOException) = Unit
                        override fun onResponse(call: Call, response: Response) {
                            response.use { res ->
                                // Drain small non-204 bodies (<= 4096 B) so OkHttp returns the socket
                                // to ConnectionPool without letting captive portals stream unbounded HTML.
                                val body = res.body ?: return
                                val contentLength = body.contentLength()
                                if (contentLength in 1L..PREWARM_MAX_BYTES.toLong()) {
                                    try {
                                        body.bytes()
                                    } catch (_: Throwable) {
                                    }
                                } else if (contentLength > PREWARM_MAX_BYTES.toLong()) {
                                    call.cancel()
                                } else if (contentLength == -1L) {
                                    try {
                                        val source = body.source()
                                        val buf = ByteArray(1024)
                                        var drained = 0
                                        while (drained < PREWARM_MAX_BYTES) {
                                            val n = source.read(
                                                buf,
                                                0,
                                                minOf(buf.size, PREWARM_MAX_BYTES - drained),
                                            )
                                            if (n <= 0) break
                                            drained += n
                                        }
                                        if (drained >= PREWARM_MAX_BYTES) {
                                            call.cancel()
                                        }
                                    } catch (_: Throwable) {
                                    }
                                }
                            }
                        }
                    },
                )
            }
        } catch (_: Throwable) {
        }
    }

    private suspend fun executeOkHttp(
        client: OkHttpClient,
        method: String,
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray?,
    ): HttpResult {
        val startedNanos = System.nanoTime()
        val requestBuilder = Request.Builder().url(url)

        var contentTypeValue = "application/json; charset=UTF-8"
        for ((key, value) in headers) {
            if (key.equals("Content-Type", ignoreCase = true)) {
                contentTypeValue = value
            }
            if (key.equals("Accept-Encoding", ignoreCase = true) &&
                !TransportUtils.shouldForwardAcceptEncoding(value)
            ) {
                continue
            }
            requestBuilder.header(key, value)
        }

        if (method.equals("POST", ignoreCase = true)) {
            val mediaType = contentTypeValue.toMediaTypeOrNull()
                ?: "application/json; charset=UTF-8".toMediaType()
            val payload = (bodyBytes ?: ByteArray(0)).toRequestBody(mediaType)
            requestBuilder.post(payload)
        } else {
            requestBuilder.get()
        }

        val call = client.newCall(requestBuilder.build())
        return suspendCancellableCoroutine { continuation ->
            continuation.invokeOnCancellation {
                call.cancel()
            }
            call.enqueue(
                object : Callback {
                    override fun onFailure(call: Call, e: IOException) {
                        if (continuation.isActive) {
                            continuation.resumeWithException(e)
                        }
                    }

                    override fun onResponse(call: Call, response: Response) {
                        try {
                            response.use { res ->
                                val elapsedMs = (System.nanoTime() - startedNanos) / 1_000_000L
                                val responseHeaders = res.headers.toMultimap()
                                val rawBytes = res.body?.bytes() ?: ByteArray(0)
                                val decodedBytes = TransportUtils.maybeDecompressGzip(rawBytes, responseHeaders)
                                if (continuation.isActive) {
                                    continuation.resume(
                                        HttpResult(
                                            statusCode = res.code,
                                            bodyBytes = decodedBytes,
                                            protocol = TransportUtils.normalizeProtocol(res.protocol.toString()),
                                            elapsedMs = elapsedMs.coerceAtLeast(0L),
                                            headers = responseHeaders,
                                        ),
                                    )
                                }
                            }
                        } catch (t: Throwable) {
                            if (continuation.isActive) {
                                continuation.resumeWithException(
                                    if (t is IOException) t else IOException("OkHttp response read failed", t),
                                )
                            }
                        }
                    }
                },
            )
        }
    }

    companion object {
        private const val TAG = "UnifiedHttpEngine"
        private const val IO_THREAD_POOL_SIZE = 6
        private const val PREWARM_DEDUP_WINDOW_MS = 10_000L
        private const val PREWARM_MAX_BYTES = 4096
        private const val PREWARM_TIMEOUT_MS = 3_000L
        internal const val DEFAULT_PREWARM_HOST = "www.youtube.com"

        const val TRANSPORT_HTTP_ENGINE_H3 = "http_engine_h3"
        const val TRANSPORT_GMS_CRONET_H3 = "gms_cronet_h3"
        const val TRANSPORT_OKHTTP_H2 = "okhttp_h2"

        private fun buildOkHttpClient(): OkHttpClient {
            val okHttpExecutor = ThreadPoolExecutor(
                0,
                64,
                30L,
                TimeUnit.SECONDS,
                SynchronousQueue(),
                object : ThreadFactory {
                    private val idx = AtomicInteger(1)
                    override fun newThread(r: Runnable): Thread {
                        return Thread(r, "ktuber-okhttp-${idx.getAndIncrement()}").apply {
                            isDaemon = true
                        }
                    }
                },
            )
            val dispatcher = Dispatcher(okHttpExecutor).apply {
                maxRequests = 64
                maxRequestsPerHost = 12
            }
            val builder = OkHttpClient.Builder()
                .dispatcher(dispatcher)
                .connectionPool(ConnectionPool(8, 5, TimeUnit.MINUTES))
                .protocols(listOf(Protocol.HTTP_2, Protocol.HTTP_1_1))
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .writeTimeout(15, TimeUnit.SECONDS)
                .retryOnConnectionFailure(true)

            // Attach optional okhttp-brotli interceptor if present on classpath; otherwise OkHttp handles gzip.
            try {
                val brotliClass = Class.forName("okhttp3.brotli.BrotliInterceptor")
                val instance = brotliClass.getField("INSTANCE").get(null) as? Interceptor
                if (instance != null) {
                    builder.addInterceptor(instance)
                }
            } catch (_: Throwable) {
            }

            return builder.build()
        }

        private fun shutdownOkHttp(client: OkHttpClient) {
            try {
                client.dispatcher.cancelAll()
                client.connectionPool.evictAll()
                client.dispatcher.executorService.shutdownNow()
            } catch (_: Throwable) {
            }
        }
    }
}
