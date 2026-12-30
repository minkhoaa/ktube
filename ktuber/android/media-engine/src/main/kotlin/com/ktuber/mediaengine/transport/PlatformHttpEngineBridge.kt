package com.ktuber.mediaengine.transport

import android.content.Context
import android.net.http.HttpEngine
import android.net.http.HttpException
import android.net.http.NetworkException
import android.net.http.QuicException
import android.net.http.UploadDataProvider
import android.net.http.UploadDataSink
import android.net.http.UrlRequest
import android.net.http.UrlResponseInfo
import android.os.Build
import android.util.Log
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.HttpEngineDataSource
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine

@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
internal object PlatformHttpEngineBridge {
    private const val TAG = "PlatformHttpEngine"
    private const val CACHE_SIZE_BYTES = 4L * 1024L * 1024L
    private const val READ_BUFFER_BYTES = 32 * 1024
    internal const val PREWARM_MAX_BYTES = 4096
    internal const val PREWARM_TIMEOUT_MS = 3_000L
    private const val PREWARM_READ_BUFFER_BYTES = 1024

    private val defaultTimeoutScheduler: ScheduledExecutorService by lazy {
        Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "ktuber-http-engine-timer").apply {
                isDaemon = true
            }
        }
    }

    fun createEngine(appContext: Context): HttpEngine? {
        return try {
            val cacheDir = File(appContext.cacheDir, "ktuber_http_engine_cache")
            if (!cacheDir.exists()) {
                cacheDir.mkdirs()
            }

            if (cacheDir.exists() && cacheDir.isDirectory && cacheDir.canWrite()) {
                try {
                    return newConfiguredBuilder(appContext)
                        .setStoragePath(cacheDir.absolutePath)
                        .setEnableHttpCache(
                            HttpEngine.Builder.HTTP_CACHE_DISK_NO_HTTP,
                            CACHE_SIZE_BYTES,
                        )
                        .build()
                } catch (e: Throwable) {
                    Log.w(TAG, "Disk QUIC cache disabled, retrying in-memory HttpEngine: ${e.message}")
                }
            }
            newConfiguredBuilder(appContext).build()
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to initialize platform HttpEngine: ${t.message}")
            null
        }
    }

    private fun newConfiguredBuilder(appContext: Context): HttpEngine.Builder {
        return HttpEngine.Builder(appContext)
            .setEnableQuic(true)
            .setEnableHttp2(true)
            .setEnableBrotli(true)
            .addQuicHint("www.youtube.com", 443, 443)
            .addQuicHint("youtubei.googleapis.com", 443, 443)
            .addQuicHint("redirector.googlevideo.com", 443, 443)
            .addQuicHint("manifest.googlevideo.com", 443, 443)
    }

    @OptIn(UnstableApi::class)
    fun createDataSourceFactory(
        engineObj: Any,
        executor: Executor,
        userAgent: String,
    ): HttpDataSource.Factory {
        val engine = engineObj as HttpEngine
        val factory = HttpEngineDataSource.Factory(engine, executor)
            .setConnectionTimeoutMs(10_000)
            .setReadTimeoutMs(15_000)
            .setResetTimeoutOnRedirects(true)
            .setKeepPostFor302Redirects(true)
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
                return AbortableHttpEngineDataSource(factory.createDataSource() as HttpEngineDataSource)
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
    private class AbortableHttpEngineDataSource(
        private val delegate: HttpEngineDataSource,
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
                    throw java.io.InterruptedIOException("HttpEngine DataSource aborted")
                }
                return delegate.open(dataSpec).also {
                    if (aborted) {
                        Thread.interrupted()
                        runCatching { delegate.close() }
                        throw java.io.InterruptedIOException("HttpEngine DataSource aborted")
                    }
                }
            } catch (t: Throwable) {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("HttpEngine DataSource aborted").apply { initCause(t) }
                }
                throw t
            } finally {
                endInflightOperation()
            }
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (aborted) {
                Thread.interrupted()
                throw java.io.InterruptedIOException("HttpEngine DataSource aborted")
            }
            beginInflightOperation()
            try {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("HttpEngine DataSource aborted")
                }
                return delegate.read(buffer, offset, length)
            } catch (t: Throwable) {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("HttpEngine DataSource aborted").apply { initCause(t) }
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
                abortHttpEngineInflight(delegate)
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
                abortHttpEngineInflight(delegate)
            }
        }

        private fun beginInflightOperation() {
            synchronized(abortLock) {
                if (aborted) {
                    Thread.interrupted()
                    throw java.io.InterruptedIOException("HttpEngine DataSource aborted")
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

        private fun abortHttpEngineInflight(source: HttpEngineDataSource) {
            runCatching {
                val wrapperField = HttpEngineDataSource::class.java
                    .getDeclaredField("currentUrlRequestWrapper")
                    .apply { isAccessible = true }
                val wrapper = wrapperField.get(source) ?: return@runCatching
                val closeMethod = wrapper.javaClass.getDeclaredMethod("close").apply { isAccessible = true }
                closeMethod.invoke(wrapper)
            }
            runCatching {
                val opField = HttpEngineDataSource::class.java
                    .getDeclaredField("operation")
                    .apply { isAccessible = true }
                (opField.get(source) as? androidx.media3.common.util.ConditionVariable)?.open()
            }
        }
    }

    private fun classifyHttpEngineError(error: HttpException): TransportFailureKind {
        if (error is QuicException) {
            return TransportFailureKind.QUIC_PROTOCOL
        }
        if (error is NetworkException) {
            return when (error.errorCode) {
                NetworkException.ERROR_HOSTNAME_NOT_RESOLVED -> TransportFailureKind.DNS
                NetworkException.ERROR_INTERNET_DISCONNECTED,
                NetworkException.ERROR_CONNECTION_REFUSED,
                NetworkException.ERROR_ADDRESS_UNREACHABLE,
                -> TransportFailureKind.CONNECT
                NetworkException.ERROR_TIMED_OUT,
                NetworkException.ERROR_CONNECTION_TIMED_OUT,
                -> TransportFailureKind.TIMEOUT
                NetworkException.ERROR_QUIC_PROTOCOL_FAILED -> TransportFailureKind.QUIC_PROTOCOL
                NetworkException.ERROR_NETWORK_CHANGED,
                NetworkException.ERROR_CONNECTION_CLOSED,
                NetworkException.ERROR_CONNECTION_RESET,
                -> TransportFailureKind.NETWORK_IO
                else -> TransportUtils.classifyFailure(error)
            }
        }
        return TransportUtils.classifyFailure(error)
    }

    suspend fun executeRequest(
        engineObj: Any,
        executor: Executor,
        method: String,
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray?,
        timeoutMs: Long? = null,
        policy: TransportRequestPolicy = TransportRequestPolicy.DEFAULT_EXTRACTION,
        timeoutScheduler: ScheduledExecutorService? = null,
    ): HttpResult {
        val effectiveDeadlineMs = (timeoutMs ?: policy.totalDeadlineMs).coerceAtLeast(1L)
        val effectiveConnectTimeoutMs = minOf(policy.connectTimeoutMs, effectiveDeadlineMs).coerceAtLeast(1L)
        val effectiveReadTimeoutMs = minOf(policy.readTimeoutMs, effectiveDeadlineMs).coerceAtLeast(1L)
        val scheduler = timeoutScheduler ?: defaultTimeoutScheduler

        return withRequestTimeout(effectiveDeadlineMs) {
            val engine = engineObj as HttpEngine
            val startedNanos = System.nanoTime()
            val deadlineNanos = startedNanos + TimeUnit.MILLISECONDS.toNanos(effectiveDeadlineMs)

            suspendCancellableCoroutine { continuation ->
                val finished = AtomicBoolean(false)
                val redirectCount = AtomicInteger(0)
                val responseStream = ByteArrayOutputStream(16 * 1024)
                val copyBuffer = ByteArray(READ_BUFFER_BYTES)
                val timerRef = AtomicReference<ScheduledFuture<*>?>(null)
                val requestRef = AtomicReference<UrlRequest?>(null)
                val isCompressedEncoding = AtomicBoolean(false)
                val gzipPrefixDetected = AtomicBoolean(false)

                fun cancelTimer() {
                    timerRef.getAndSet(null)?.cancel(false)
                }

                fun remainingDeadlineMs(): Long {
                    return TimeUnit.NANOSECONDS.toMillis(deadlineNanos - System.nanoTime())
                }

                fun armWatchdog(phase: String, timeoutForPhaseMs: Long): Boolean {
                    cancelTimer()
                    if (finished.get() || !continuation.isActive) return false
                    val remaining = remainingDeadlineMs()
                    if (remaining <= 0L) {
                        if (finished.compareAndSet(false, true)) {
                            try {
                                requestRef.get()?.cancel()
                            } catch (_: Throwable) {
                            }
                            if (continuation.isActive) {
                                continuation.resumeWithException(
                                    SocketTimeoutException("HttpEngine request timed out after ${effectiveDeadlineMs}ms"),
                                )
                            }
                        }
                        return false
                    }
                    val scheduledDelayMs = minOf(timeoutForPhaseMs, remaining).coerceAtLeast(1L)
                    val future = try {
                        scheduler.schedule(
                            {
                                if (finished.compareAndSet(false, true)) {
                                    cancelTimer()
                                    try {
                                        requestRef.get()?.cancel()
                                    } catch (_: Throwable) {
                                    }
                                    if (continuation.isActive) {
                                        continuation.resumeWithException(
                                            SocketTimeoutException(
                                                "HttpEngine $phase timed out after ${scheduledDelayMs}ms for $url",
                                            ),
                                        )
                                    }
                                }
                            },
                            scheduledDelayMs,
                            TimeUnit.MILLISECONDS,
                        )
                    } catch (_: RejectedExecutionException) {
                        if (finished.compareAndSet(false, true) && continuation.isActive) {
                            continuation.resumeWithException(
                                TransportRequestException(
                                    failureKind = TransportFailureKind.CONNECT,
                                    message = "HttpEngine timeout scheduler is shut down",
                                    transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                ),
                            )
                        }
                        return false
                    }
                    timerRef.set(future)
                    if (finished.get()) {
                        cancelTimer()
                        return false
                    }
                    return true
                }

                val callback = object : UrlRequest.Callback {
                    override fun onRedirectReceived(
                        request: UrlRequest,
                        info: UrlResponseInfo,
                        newLocationUrl: String,
                    ) {
                        if (finished.get() || !continuation.isActive) {
                            cancelTimer()
                            request.cancel()
                            return
                        }
                        if (!policy.followRedirects) {
                            if (finished.compareAndSet(false, true)) {
                                cancelTimer()
                                try {
                                    request.cancel()
                                } catch (_: Throwable) {
                                }
                                if (continuation.isActive) {
                                    val elapsedMs = (System.nanoTime() - startedNanos) / 1_000_000L
                                    val proto = TransportUtils.normalizeProtocol(info.negotiatedProtocol)
                                    val status = info.httpStatusCode
                                    continuation.resume(
                                        HttpResult(
                                            statusCode = status,
                                            bodyBytes = ByteArray(0),
                                            protocol = proto,
                                            elapsedMs = elapsedMs.coerceAtLeast(0L),
                                            headers = info.headers.asMap,
                                            actualTransport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                            negotiatedProtocol = proto,
                                            failureKind = TransportFailureKind.fromStatusCode(status),
                                        ),
                                    )
                                }
                            }
                            return
                        }
                        if (redirectCount.incrementAndGet() > policy.maxRedirects) {
                            if (finished.compareAndSet(false, true)) {
                                cancelTimer()
                                request.cancel()
                                if (continuation.isActive) {
                                    continuation.resumeWithException(
                                        TransportRequestException(
                                            failureKind = TransportFailureKind.REDIRECT_LIMIT,
                                            message = "Too many redirects (>${policy.maxRedirects}) for $url",
                                            transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                        ),
                                    )
                                }
                            }
                            return
                        }
                        if (!armWatchdog("connect", effectiveConnectTimeoutMs)) {
                            request.cancel()
                            return
                        }
                        request.followRedirect()
                    }

                    override fun onResponseStarted(request: UrlRequest, info: UrlResponseInfo) {
                        if (finished.get() || !continuation.isActive) {
                            cancelTimer()
                            request.cancel()
                            return
                        }
                        val responseHeaders = info.headers.asMap
                        val rawContentLength = TransportUtils.parseContentLength(responseHeaders)
                        if (rawContentLength != null && rawContentLength > policy.maxResponseBytes.toLong()) {
                            if (finished.compareAndSet(false, true)) {
                                cancelTimer()
                                request.cancel()
                                if (continuation.isActive) {
                                    continuation.resumeWithException(
                                        TransportRequestException(
                                            failureKind = TransportFailureKind.RESPONSE_TOO_LARGE,
                                            message = "HttpEngine response Content-Length $rawContentLength exceeded ${policy.maxResponseBytes} bytes for $url",
                                            transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                        ),
                                    )
                                }
                            }
                            return
                        }
                        isCompressedEncoding.set(TransportUtils.hasCompressedContentEncoding(responseHeaders))
                        if (!armWatchdog("read", effectiveReadTimeoutMs)) {
                            request.cancel()
                            return
                        }
                        request.read(ByteBuffer.allocateDirect(READ_BUFFER_BYTES))
                    }

                    override fun onReadCompleted(
                        request: UrlRequest,
                        info: UrlResponseInfo,
                        byteBuffer: ByteBuffer,
                    ) {
                        if (finished.get() || !continuation.isActive) {
                            cancelTimer()
                            request.cancel()
                            return
                        }
                        byteBuffer.flip()
                        val remaining = byteBuffer.remaining()
                        if (remaining > 0) {
                            val currentSize = responseStream.size()
                            if (currentSize == 0 && remaining >= 2) {
                                val pos = byteBuffer.position()
                                if (TransportUtils.isGzipPrefix(byteBuffer.get(pos), byteBuffer.get(pos + 1))) {
                                    gzipPrefixDetected.set(true)
                                }
                            }
                            val compressed = isCompressedEncoding.get() || gzipPrefixDetected.get()
                            if (!compressed && remaining > policy.maxResponseBytes - currentSize) {
                                if (finished.compareAndSet(false, true)) {
                                    cancelTimer()
                                    request.cancel()
                                    if (continuation.isActive) {
                                        continuation.resumeWithException(
                                            TransportRequestException(
                                                failureKind = TransportFailureKind.RESPONSE_TOO_LARGE,
                                                message = "HttpEngine response exceeded ${policy.maxResponseBytes} bytes for $url",
                                                transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                            ),
                                        )
                                    }
                                }
                                return
                            }
                            if (remaining > policy.maxDecodedResponseBytes - currentSize) {
                                if (finished.compareAndSet(false, true)) {
                                    cancelTimer()
                                    request.cancel()
                                    if (continuation.isActive) {
                                        continuation.resumeWithException(
                                            TransportRequestException(
                                                failureKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
                                                message = "HttpEngine decoded response exceeded ${policy.maxDecodedResponseBytes} bytes for $url",
                                                transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                            ),
                                        )
                                    }
                                }
                                return
                            }
                            var toCopy = remaining
                            while (toCopy > 0) {
                                val step = minOf(toCopy, copyBuffer.size)
                                byteBuffer.get(copyBuffer, 0, step)
                                responseStream.write(copyBuffer, 0, step)
                                toCopy -= step
                            }
                        }
                        if (!armWatchdog("read", effectiveReadTimeoutMs)) {
                            request.cancel()
                            return
                        }
                        byteBuffer.clear()
                        request.read(byteBuffer)
                    }

                    override fun onSucceeded(request: UrlRequest, info: UrlResponseInfo) {
                        cancelTimer()
                        if (finished.compareAndSet(false, true) && continuation.isActive) {
                            val elapsedMs = (System.nanoTime() - startedNanos) / 1_000_000L
                            val responseHeaders = info.headers.asMap
                            val rawBytes = responseStream.toByteArray()
                            try {
                                val decodedBytes = TransportUtils.decodeBodyWithLimit(
                                    bytes = rawBytes,
                                    headers = responseHeaders,
                                    maxDecodedBytes = policy.maxDecodedResponseBytes,
                                    url = url,
                                    transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                )
                                val proto = TransportUtils.normalizeProtocol(info.negotiatedProtocol)
                                val status = info.httpStatusCode
                                continuation.resume(
                                    HttpResult(
                                        statusCode = status,
                                        bodyBytes = decodedBytes,
                                        protocol = proto,
                                        elapsedMs = elapsedMs.coerceAtLeast(0L),
                                        headers = responseHeaders,
                                        actualTransport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                        negotiatedProtocol = proto,
                                        failureKind = TransportFailureKind.fromStatusCode(status),
                                    ),
                                )
                            } catch (t: Throwable) {
                                continuation.resumeWithException(
                                    if (t is IOException) t else IOException("HttpEngine decode failed", t),
                                )
                            }
                        }
                    }

                    override fun onFailed(
                        request: UrlRequest,
                        info: UrlResponseInfo?,
                        error: HttpException,
                    ) {
                        cancelTimer()
                        if (finished.compareAndSet(false, true) && continuation.isActive) {
                            val kind = classifyHttpEngineError(error)
                            continuation.resumeWithException(
                                TransportRequestException(
                                    failureKind = kind,
                                    message = "HttpEngine request failed (${error.message})",
                                    cause = error,
                                    transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                ),
                            )
                        }
                    }

                    override fun onCanceled(request: UrlRequest, info: UrlResponseInfo?) {
                        cancelTimer()
                        if (finished.compareAndSet(false, true) && continuation.isActive) {
                            continuation.resumeWithException(
                                TransportRequestException(
                                    failureKind = TransportFailureKind.NETWORK_IO,
                                    message = "Request cancelled by transport",
                                    transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                ),
                            )
                        }
                    }
                }

                try {
                    val builder = engine.newUrlRequestBuilder(url, executor, callback)
                        .setHttpMethod(method)

                    for ((key, value) in headers) {
                        if (key.equals("Accept-Encoding", ignoreCase = true) &&
                            !TransportUtils.shouldForwardAcceptEncoding(value)
                        ) {
                            continue
                        }
                        builder.addHeader(key, value)
                    }

                    if (bodyBytes != null) {
                        if (!TransportUtils.hasHeader(headers, "Content-Type")) {
                            builder.addHeader("Content-Type", "application/json; charset=UTF-8")
                        }
                        builder.setUploadDataProvider(ByteArrayUploadDataProvider(bodyBytes), executor)
                    }

                    val request = builder.build()
                    requestRef.set(request)
                    continuation.invokeOnCancellation {
                        finished.set(true)
                        cancelTimer()
                        try {
                            request.cancel()
                        } catch (_: Throwable) {
                        }
                    }
                    if (!armWatchdog("connect", effectiveConnectTimeoutMs)) {
                        return@suspendCancellableCoroutine
                    }
                    request.start()
                } catch (t: Throwable) {
                    cancelTimer()
                    if (finished.compareAndSet(false, true) && continuation.isActive) {
                        val kind = TransportUtils.classifyFailure(t)
                        continuation.resumeWithException(
                            if (t is IOException) {
                                t
                            } else {
                                TransportRequestException(
                                    failureKind = kind,
                                    message = "HttpEngine request start failed: ${t.message}",
                                    cause = t,
                                    transport = UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3,
                                )
                            },
                        )
                    }
                }
            }
        }
    }

    fun fireAndForgetGet(
        engineObj: Any,
        executor: Executor,
        url: String,
        timeoutScheduler: ScheduledExecutorService? = null,
        maxBytes: Int = PREWARM_MAX_BYTES,
        timeoutMs: Long = PREWARM_TIMEOUT_MS,
    ) {
        val finished = AtomicBoolean(false)
        val timeoutFutureRef = AtomicReference<ScheduledFuture<*>?>(null)
        fun cancelTimeout() {
            timeoutFutureRef.getAndSet(null)?.cancel(false)
        }

        try {
            val engine = engineObj as HttpEngine
            val effectiveMaxBytes = maxBytes.coerceAtLeast(1)
            val effectiveTimeoutMs = timeoutMs.coerceAtLeast(1L)
            val bytesRead = AtomicInteger(0)

            val callback = object : UrlRequest.Callback {
                override fun onRedirectReceived(
                    request: UrlRequest,
                    info: UrlResponseInfo,
                    newLocationUrl: String,
                ) {
                    finished.set(true)
                    cancelTimeout()
                    request.cancel()
                }

                override fun onResponseStarted(request: UrlRequest, info: UrlResponseInfo) {
                    if (finished.get()) {
                        request.cancel()
                        return
                    }
                    request.read(ByteBuffer.allocateDirect(minOf(PREWARM_READ_BUFFER_BYTES, effectiveMaxBytes)))
                }

                override fun onReadCompleted(
                    request: UrlRequest,
                    info: UrlResponseInfo,
                    byteBuffer: ByteBuffer,
                ) {
                    if (finished.get()) {
                        request.cancel()
                        return
                    }
                    byteBuffer.flip()
                    val readNow = byteBuffer.remaining()
                    if (readNow <= 0) {
                        if (finished.compareAndSet(false, true)) {
                            cancelTimeout()
                        }
                        request.cancel()
                        return
                    }
                    val totalRead = bytesRead.addAndGet(readNow)
                    if (totalRead >= effectiveMaxBytes) {
                        if (finished.compareAndSet(false, true)) {
                            cancelTimeout()
                        }
                        request.cancel()
                        return
                    }
                    byteBuffer.clear()
                    val remainingBudget = effectiveMaxBytes - totalRead
                    if (remainingBudget < byteBuffer.capacity()) {
                        byteBuffer.limit(remainingBudget)
                    }
                    request.read(byteBuffer)
                }

                override fun onSucceeded(request: UrlRequest, info: UrlResponseInfo) {
                    finished.set(true)
                    cancelTimeout()
                }

                override fun onFailed(
                    request: UrlRequest,
                    info: UrlResponseInfo?,
                    error: HttpException,
                ) {
                    finished.set(true)
                    cancelTimeout()
                }

                override fun onCanceled(request: UrlRequest, info: UrlResponseInfo?) {
                    finished.set(true)
                    cancelTimeout()
                }
            }

            val request = engine.newUrlRequestBuilder(url, executor, callback)
                .setHttpMethod("GET")
                .build()

            val scheduler = timeoutScheduler ?: defaultTimeoutScheduler
            val timeoutFuture = try {
                scheduler.schedule(
                    {
                        if (finished.compareAndSet(false, true)) {
                            try {
                                request.cancel()
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    effectiveTimeoutMs,
                    TimeUnit.MILLISECONDS,
                )
            } catch (_: RejectedExecutionException) {
                finished.set(true)
                return
            }
            timeoutFutureRef.set(timeoutFuture)
            try {
                request.start()
            } catch (_: Throwable) {
                finished.set(true)
                cancelTimeout()
                try {
                    request.cancel()
                } catch (_: Throwable) {
                }
                return
            }
            if (finished.get()) {
                cancelTimeout()
            }
        } catch (_: Throwable) {
            finished.set(true)
            cancelTimeout()
        }
    }

    fun shutdown(engineObj: Any): Boolean {
        return try {
            (engineObj as HttpEngine).shutdown()
            true
        } catch (_: Throwable) {
            false
        }
    }

    private class ByteArrayUploadDataProvider(
        private val data: ByteArray,
    ) : UploadDataProvider() {
        private var offset = 0

        override fun getLength(): Long = data.size.toLong()

        override fun read(uploadDataSink: UploadDataSink, byteBuffer: ByteBuffer) {
            val remaining = data.size - offset
            val toWrite = minOf(remaining, byteBuffer.remaining())
            if (toWrite > 0) {
                byteBuffer.put(data, offset, toWrite)
                offset += toWrite
            }
            uploadDataSink.onReadSucceeded(false)
        }

        override fun rewind(uploadDataSink: UploadDataSink) {
            offset = 0
            uploadDataSink.onRewindSucceeded()
        }
    }
}
