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
import kotlinx.coroutines.CancellationException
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
    private val activeNativeRequests = AtomicInteger(0)
    @Volatile private var pendingPlatformShutdown: Any? = null
    @Volatile private var pendingCronetShutdown: CronetEngine? = null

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

    @Volatile
    private var platformEngine: Any? = null

    @Volatile
    private var cronetEngine: CronetEngine? = null

    @Volatile
    private var lazyOkHttpClient: OkHttpClient? = null

    @Volatile
    private var lazyStreamOkHttpClient: OkHttpClient? = null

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
        return object : HttpDataSource.Factory {
            @Volatile private var defaultProps: Map<String, String> = emptyMap()
            override fun createDataSource(): HttpDataSource {
                val props = defaultProps
                if (props.isNotEmpty()) {
                    factory.setDefaultRequestProperties(HashMap(props))
                }
                return AbortableOkHttpDataSource(factory.createDataSource() as OkHttpDataSource)
            }
            override fun setDefaultRequestProperties(
                defaultRequestProperties: MutableMap<String, String>,
            ): HttpDataSource.Factory {
                defaultProps = if (defaultRequestProperties.isEmpty()) emptyMap() else HashMap(defaultRequestProperties)
                factory.setDefaultRequestProperties(HashMap(defaultProps))
                return this
            }
        }
    }

    @OptIn(UnstableApi::class)
    private class AbortableOkHttpDataSource(
        private val delegate: OkHttpDataSource,
    ) : HttpDataSource by delegate, DelegatingHttpDataSource {
        override val delegateHttpDataSource: HttpDataSource
            get() = delegate
        private val abortLock = Any()
        @Volatile private var aborted = false
        @Volatile private var activeThread: Thread? = null
        private var inflightOps = 0
        private var closedForCurrentOp = false

        override fun open(dataSpec: androidx.media3.datasource.DataSpec): Long {
            beginInflightOperation()
            try {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("OkHttp DataSource aborted")
                }
                return delegate.open(dataSpec).also {
                    if (aborted) {
                        Thread.interrupted()
                        runCatching { delegate.close() }
                        throw java.io.InterruptedIOException("OkHttp DataSource aborted")
                    }
                }
            } catch (t: Throwable) {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("OkHttp DataSource aborted").apply { initCause(t) }
                }
                throw t
            } finally {
                endInflightOperation()
            }
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (aborted) {
                Thread.interrupted()
                throw java.io.InterruptedIOException("OkHttp DataSource aborted")
            }
            beginInflightOperation()
            try {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("OkHttp DataSource aborted")
                }
                return delegate.read(buffer, offset, length)
            } catch (t: Throwable) {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("OkHttp DataSource aborted").apply { initCause(t) }
                }
                throw t
            } finally {
                endInflightOperation()
            }
        }

        override fun close() {
            val threadToInterrupt: Thread?
            val runCloseNow: Boolean
            synchronized(abortLock) {
                aborted = true
                threadToInterrupt = activeThread
                val isLoaderThread = threadToInterrupt == null || threadToInterrupt === Thread.currentThread()
                runCloseNow = isLoaderThread && inflightOps == 0 && !closedForCurrentOp
                if (runCloseNow) {
                    closedForCurrentOp = true
                }
            }
            if (threadToInterrupt != null && threadToInterrupt !== Thread.currentThread()) {
                abortOkHttpResponse(delegate)
                threadToInterrupt.interrupt()
                return
            }
            if (runCloseNow) {
                Thread.interrupted()
                runCatching { delegate.close() }
                synchronized(abortLock) {
                    aborted = false
                    closedForCurrentOp = false
                }
            } else {
                abortOkHttpResponse(delegate)
            }
        }

        private fun beginInflightOperation() {
            synchronized(abortLock) {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("OkHttp DataSource aborted")
                }
                activeThread = Thread.currentThread()
                inflightOps++
                closedForCurrentOp = false
            }
        }

        private fun endInflightOperation() {
            synchronized(abortLock) {
                inflightOps = (inflightOps - 1).coerceAtLeast(0)
                if (inflightOps == 0) {
                    activeThread = null
                }
            }
        }

        private fun abortOkHttpResponse(source: OkHttpDataSource) {
            runCatching {
                val respField = OkHttpDataSource::class.java.getDeclaredField("response").apply { isAccessible = true }
                (respField.get(source) as? Response)?.close()
            }
        }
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

    @Throws(java.io.IOException::class)
    fun <T> postStream(
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray,
        shouldCancel: () -> Boolean = { false },
        onCallCreated: ((() -> Unit) -> Unit)? = null,
        onResponse: (statusCode: Int, inputStream: java.io.InputStream, abortCall: () -> Unit) -> T,
    ): T {
        if (shouldCancel()) throw java.io.InterruptedIOException("Streaming POST cancelled before start")
        val contentType = headers.entries
            .firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }
            ?.value
            ?.toMediaTypeOrNull()
            ?: "application/x-protobuf".toMediaType()
        val reqBuilder = Request.Builder()
            .url(url)
            .post(bodyBytes.toRequestBody(contentType))
        for ((k, v) in headers) {
            reqBuilder.header(k, v)
        }
        val call = getOrCreateStreamOkHttpClient().newCall(reqBuilder.build())
        val abortCall: () -> Unit = { call.cancel() }
        onCallCreated?.invoke(abortCall)
        if (shouldCancel()) {
            call.cancel()
            throw java.io.InterruptedIOException("Streaming POST cancelled")
        }
        return call.execute().use { response ->
            val stream = response.body?.byteStream() ?: java.io.ByteArrayInputStream(ByteArray(0))
            onResponse(response.code, stream, abortCall)
        }
    }

    suspend fun postBinary(
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray,
        policy: TransportRequestPolicy = TransportRequestPolicy.DEFAULT_EXTRACTION,
    ): HttpResult {
        return executeWithPolicy(
            method = "POST",
            url = url,
            headers = headers,
            bodyBytes = bodyBytes,
            policy = policy,
        )
    }

    suspend fun postJson(
        url: String,
        headers: Map<String, String>,
        body: String,
    ): HttpResult = postJson(url, headers, body, TransportRequestPolicy.DEFAULT_EXTRACTION)

    suspend fun postJson(
        url: String,
        headers: Map<String, String>,
        body: String,
        policy: TransportRequestPolicy,
    ): HttpResult {
        val bodyBytes = body.toByteArray(Charsets.UTF_8)
        val effectiveHeaders = if (TransportUtils.hasHeader(headers, "Content-Type")) {
            headers
        } else {
            headers + ("Content-Type" to "application/json; charset=UTF-8")
        }
        return executeWithPolicy(
            method = "POST",
            url = url,
            headers = effectiveHeaders,
            bodyBytes = bodyBytes,
            policy = policy,
        )
    }

    suspend fun get(
        url: String,
        headers: Map<String, String> = emptyMap(),
    ): HttpResult = get(url, headers, TransportRequestPolicy.DEFAULT_EXTRACTION)

    suspend fun get(
        url: String,
        headers: Map<String, String> = emptyMap(),
        policy: TransportRequestPolicy,
    ): HttpResult {
        return executeWithPolicy(
            method = "GET",
            url = url,
            headers = headers,
            bodyBytes = null,
            policy = policy,
        )
    }

    internal suspend fun executeWithPolicy(
        method: String,
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray?,
        policy: TransportRequestPolicy = TransportRequestPolicy.DEFAULT_EXTRACTION,
    ): HttpResult {
        ensureOpen()
        val candidates = resolveTransportCandidates()
        val deadlineNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(policy.totalDeadlineMs)
        val safeForFallback = policy.allowAlternateTransportFallback &&
            policy.maxAlternateAttempts > 0 &&
            policy.isMethodSafeForFallback(method)
        val maxAttempts = if (safeForFallback) {
            minOf(candidates.size, 1 + policy.maxAlternateAttempts)
        } else {
            1
        }

        val attempted = ArrayList<String>(maxAttempts)
        var lastError: Throwable? = null

        for (attemptIdx in 0 until maxAttempts) {
            ensureOpen()
            val candidate = candidates[attemptIdx]
            val remainingMs = TimeUnit.NANOSECONDS.toMillis(deadlineNanos - System.nanoTime())
            if (remainingMs <= 0L) {
                val timeoutError = lastError ?: java.net.SocketTimeoutException(
                    "HTTP request timed out after ${policy.totalDeadlineMs}ms",
                )
                throw enrichTransportError(timeoutError, attempted, candidate.name)
            }
            val attemptPolicy = policy.withRemainingDeadline(remainingMs)
            attempted.add(candidate.name)

            try {
                val rawResult = executeOnCandidate(candidate, method, url, headers, bodyBytes, attemptPolicy)
                val normalizedProtocol = TransportUtils.normalizeProtocol(rawResult.negotiatedProtocol)
                return rawResult.copy(
                    protocol = normalizedProtocol,
                    negotiatedProtocol = normalizedProtocol,
                    actualTransport = candidate.name,
                    fallbackAttempted = attempted.size > 1,
                    attemptedTransports = attempted.toList(),
                    failureKind = TransportFailureKind.fromStatusCode(rawResult.statusCode),
                )
            } catch (e: CancellationException) {
                throw e
            } catch (t: Throwable) {
                lastError = t
                val failureKind = TransportUtils.classifyFailure(t)
                val hasNextAttempt = attemptIdx + 1 < maxAttempts
                val remainingAfterFailureMs = TimeUnit.NANOSECONDS.toMillis(deadlineNanos - System.nanoTime())
                val canFallback = hasNextAttempt &&
                    safeForFallback &&
                    failureKind.isTransientTransportFailure &&
                    !closed.get() &&
                    remainingAfterFailureMs > 0L

                if (!canFallback) {
                    throw enrichTransportError(t, attempted, candidate.name)
                }
                Log.w(
                    TAG,
                    "Transient $failureKind on ${candidate.name} for $method; attempting bounded fallback to ${candidates[attemptIdx + 1].name}",
                )
            }
        }

        throw enrichTransportError(
            lastError ?: IOException("No available HTTP transports"),
            attempted,
            attempted.lastOrNull() ?: "unknown",
        )
    }

    private sealed class TransportCandidate(val name: String) {
        class Platform(val engine: Any) : TransportCandidate(TRANSPORT_HTTP_ENGINE_H3)
        class Cronet(val engine: CronetEngine) : TransportCandidate(TRANSPORT_GMS_CRONET_H3)
        object OkHttp : TransportCandidate(TRANSPORT_OKHTTP_H2)
    }

    private fun resolveTransportCandidates(): List<TransportCandidate> {
        val candidates = ArrayList<TransportCandidate>(3)
        val engine = platformEngine
        if (engine != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            candidates.add(TransportCandidate.Platform(engine))
        }
        val cronet = cronetEngine
        if (cronet != null) {
            candidates.add(TransportCandidate.Cronet(cronet))
        }
        candidates.add(TransportCandidate.OkHttp)
        return candidates
    }

    private suspend fun executeOnCandidate(
        candidate: TransportCandidate,
        method: String,
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray?,
        policy: TransportRequestPolicy,
    ): HttpResult {
        activeNativeRequests.incrementAndGet()
        try {
        return when (candidate) {
            is TransportCandidate.Platform -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    throw TransportRequestException(
                        failureKind = TransportFailureKind.CONNECT,
                        message = "Platform HttpEngine unavailable on SDK ${Build.VERSION.SDK_INT}",
                        transport = candidate.name,
                    )
                }
                PlatformHttpEngineBridge.executeRequest(
                    engineObj = candidate.engine,
                    executor = ioExecutor,
                    method = method,
                    url = url,
                    headers = headers,
                    bodyBytes = bodyBytes,
                    policy = policy,
                    timeoutScheduler = prewarmTimeoutExecutor,
                )
            }
            is TransportCandidate.Cronet -> {
                GmsCronetBridge.executeRequest(
                    engine = candidate.engine,
                    executor = ioExecutor,
                    method = method,
                    url = url,
                    headers = headers,
                    bodyBytes = bodyBytes,
                    policy = policy,
                    timeoutScheduler = prewarmTimeoutExecutor,
                )
            }
            TransportCandidate.OkHttp -> {
                executeOkHttp(
                    client = getOrCreateOkHttpClient(),
                    method = method,
                    url = url,
                    headers = headers,
                    bodyBytes = bodyBytes,
                    policy = policy,
                )
            }
        }
        } finally {
            if (activeNativeRequests.decrementAndGet() == 0 && closed.get()) {
                tryFlushPendingEngineShutdowns()
            }
        }
    }

    private fun enrichTransportError(
        error: Throwable,
        attempted: List<String>,
        lastTransport: String,
    ): Throwable {
        if (error is CancellationException) return error
        val fallbackAttempted = attempted.size > 1
        if (error is TransportRequestException) {
            return TransportRequestException(
                failureKind = error.failureKind,
                message = error.message ?: "HTTP request failed",
                cause = error.cause,
                transport = if (error.transport == "unknown") lastTransport else error.transport,
                httpStatusCode = error.httpStatusCode,
                fallbackAttempted = fallbackAttempted,
                attemptedTransports = attempted.toList(),
            )
        }
        return error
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
            lazyStreamOkHttpClient = null
            pendingPlatformShutdown = platformToClose
            pendingCronetShutdown = cronetToClose
        }
        prewarmRateLimiter.clear()
        okHttpToClose?.let { shutdownOkHttp(it) }
        tryFlushPendingEngineShutdowns()
        prewarmTimeoutExecutor.shutdownNow()
        ioExecutor.shutdown()
        if (initDoneLatch.count > 0L) {
            val terminated = runCatching { ioExecutor.awaitTermination(50L, TimeUnit.MILLISECONDS) }.getOrDefault(false)
            if (terminated) initDoneLatch.countDown()
        }
    }

    private fun tryFlushPendingEngineShutdowns() {
        val platformToClose: Any?
        val cronetToClose: CronetEngine?
        synchronized(lifecycleLock) {
            if (activeNativeRequests.get() > 0) return
            platformToClose = pendingPlatformShutdown
            cronetToClose = pendingCronetShutdown
        }
        if (platformToClose != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val ok = PlatformHttpEngineBridge.shutdown(platformToClose)
            if (ok) {
                synchronized(lifecycleLock) {
                    if (pendingPlatformShutdown === platformToClose) pendingPlatformShutdown = null
                }
            }
        }
        if (cronetToClose != null) {
            val ok = GmsCronetBridge.shutdown(cronetToClose)
            if (ok) {
                synchronized(lifecycleLock) {
                    if (pendingCronetShutdown === cronetToClose) pendingCronetShutdown = null
                }
            }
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

    private fun getOrCreateStreamOkHttpClient(): OkHttpClient {
        if (closed.get()) throw IOException("UnifiedHttpEngine has been closed")
        lazyStreamOkHttpClient?.let { return it }
        return synchronized(lifecycleLock) {
            if (closed.get()) throw IOException("UnifiedHttpEngine has been closed")
            lazyStreamOkHttpClient ?: (
                lazyOkHttpClient ?: buildOkHttpClient().also { lazyOkHttpClient = it }
                ).newBuilder()
                .retryOnConnectionFailure(false)
                .callTimeout(STREAM_CALL_TIMEOUT_SECONDS, TimeUnit.SECONDS)
                .build()
                .also { lazyStreamOkHttpClient = it }
        }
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

    private class RedirectCounter {
        private val count = AtomicInteger(0)
        fun incrementAndGet(): Int = count.incrementAndGet()
    }

    private suspend fun executeOkHttp(
        client: OkHttpClient,
        method: String,
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray?,
        policy: TransportRequestPolicy,
    ): HttpResult = withRequestTimeout(policy.totalDeadlineMs) {
        val startedNanos = System.nanoTime()
        val requestBuilder = Request.Builder()
            .url(url)
            .tag(RedirectCounter::class.java, RedirectCounter())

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

        when {
            method.equals("POST", ignoreCase = true) -> {
                val mediaType = contentTypeValue.toMediaTypeOrNull()
                    ?: "application/json; charset=UTF-8".toMediaType()
                val payload = (bodyBytes ?: ByteArray(0)).toRequestBody(mediaType)
                requestBuilder.post(payload)
            }
            method.equals("HEAD", ignoreCase = true) -> requestBuilder.head()
            else -> requestBuilder.get()
        }

        val clientBuilder = client.newBuilder()
            .connectTimeout(policy.connectTimeoutMs, TimeUnit.MILLISECONDS)
            .readTimeout(policy.readTimeoutMs, TimeUnit.MILLISECONDS)
            .writeTimeout(policy.writeTimeoutMs, TimeUnit.MILLISECONDS)
            .callTimeout(policy.totalDeadlineMs, TimeUnit.MILLISECONDS)
            .followRedirects(policy.followRedirects)
            .followSslRedirects(policy.followRedirects)
            .retryOnConnectionFailure(policy.isMethodSafeForFallback(method))

        if (policy.followRedirects) {
            clientBuilder.addNetworkInterceptor { chain ->
                val response = chain.proceed(chain.request())
                if (response.isRedirect && response.header("Location") != null) {
                    val count = chain.request().tag(RedirectCounter::class.java)?.incrementAndGet() ?: 1
                    if (count > policy.maxRedirects) {
                        response.close()
                        throw TransportRequestException(
                            failureKind = TransportFailureKind.REDIRECT_LIMIT,
                            message = "Too many redirects (>${policy.maxRedirects}) for $url",
                            transport = TRANSPORT_OKHTTP_H2,
                        )
                    }
                }
                response
            }
        }

        val call = clientBuilder.build().newCall(requestBuilder.build())
        call.timeout().timeout(policy.totalDeadlineMs, TimeUnit.MILLISECONDS)

        suspendCancellableCoroutine { continuation ->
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
                                val networkContentEncoding = res.networkResponse?.header("Content-Encoding")
                                val responseContentEncoding = res.header("Content-Encoding")
                                val transparentlyDecoded = responseContentEncoding == null &&
                                    TransportUtils.isCompressedEncodingValue(networkContentEncoding)

                                val rawContentLength = res.networkResponse?.header("Content-Length")?.toLongOrNull()
                                    ?: if (!transparentlyDecoded) res.body?.contentLength() else null
                                if (rawContentLength != null && rawContentLength > policy.maxResponseBytes.toLong()) {
                                    call.cancel()
                                    throw TransportRequestException(
                                        failureKind = TransportFailureKind.RESPONSE_TOO_LARGE,
                                        message = "OkHttp response Content-Length $rawContentLength exceeded ${policy.maxResponseBytes} bytes for $url",
                                        transport = TRANSPORT_OKHTTP_H2,
                                    )
                                }

                                val body = res.body
                                val decodedBytes = if (body == null) {
                                    ByteArray(0)
                                } else if (transparentlyDecoded) {
                                    body.byteStream().use { stream ->
                                        TransportUtils.readStreamWithLimit(
                                            input = stream,
                                            maxBytes = policy.maxDecodedResponseBytes,
                                            failureKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
                                            transport = TRANSPORT_OKHTTP_H2,
                                            url = url,
                                            isCancelled = { !continuation.isActive },
                                        )
                                    }
                                } else {
                                    val compressed = TransportUtils.hasCompressedContentEncoding(responseHeaders)
                                    val readLimit = if (compressed) {
                                        policy.maxResponseBytes
                                    } else {
                                        minOf(policy.maxResponseBytes, policy.maxDecodedResponseBytes)
                                    }
                                    val readFailureKind = if (!compressed && policy.maxDecodedResponseBytes < policy.maxResponseBytes) {
                                        TransportFailureKind.DECODED_RESPONSE_TOO_LARGE
                                    } else {
                                        TransportFailureKind.RESPONSE_TOO_LARGE
                                    }
                                    val rawBytes = body.byteStream().use { stream ->
                                        TransportUtils.readStreamWithLimit(
                                            input = stream,
                                            maxBytes = readLimit,
                                            failureKind = readFailureKind,
                                            transport = TRANSPORT_OKHTTP_H2,
                                            url = url,
                                            isCancelled = { !continuation.isActive },
                                        )
                                    }
                                    TransportUtils.decodeBodyWithLimit(
                                        bytes = rawBytes,
                                        headers = responseHeaders,
                                        maxDecodedBytes = policy.maxDecodedResponseBytes,
                                        url = url,
                                        transport = TRANSPORT_OKHTTP_H2,
                                    )
                                }

                                if (continuation.isActive) {
                                    val proto = TransportUtils.normalizeProtocol(res.protocol.toString())
                                    continuation.resume(
                                        HttpResult(
                                            statusCode = res.code,
                                            bodyBytes = decodedBytes,
                                            protocol = proto,
                                            elapsedMs = elapsedMs.coerceAtLeast(0L),
                                            headers = responseHeaders,
                                            actualTransport = TRANSPORT_OKHTTP_H2,
                                            negotiatedProtocol = proto,
                                            failureKind = TransportFailureKind.fromStatusCode(res.code),
                                        ),
                                    )
                                }
                            }
                        } catch (t: Throwable) {
                            if (t is TransportRequestException &&
                                (t.failureKind == TransportFailureKind.RESPONSE_TOO_LARGE ||
                                    t.failureKind == TransportFailureKind.DECODED_RESPONSE_TOO_LARGE)
                            ) {
                                call.cancel()
                            }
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
        private const val STREAM_CALL_TIMEOUT_SECONDS = 20L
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
