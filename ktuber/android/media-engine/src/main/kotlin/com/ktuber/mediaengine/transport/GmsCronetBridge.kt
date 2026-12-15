package com.ktuber.mediaengine.transport

import android.content.Context
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cronet.CronetDataSource
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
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
import org.chromium.net.CronetEngine
import org.chromium.net.CronetException
import org.chromium.net.CronetProvider
import org.chromium.net.UploadDataProvider
import org.chromium.net.UploadDataSink
import org.chromium.net.UrlRequest
import org.chromium.net.UrlResponseInfo

/**
 * Isolated Tier-2 GMS Cronet bridge for API 24-33.
 * All Play Services / Cronet invocations are guarded with catch(Throwable) so devices
 * without GMS or CronetDynamite never crash and fall back smoothly to OkHttp HTTP/2.
 */
internal object GmsCronetBridge {
    private const val TAG = "GmsCronetBridge"
    private const val CACHE_SIZE_BYTES = 4L * 1024L * 1024L
    private const val READ_BUFFER_BYTES = 32 * 1024
    private const val MAX_RESPONSE_BYTES = 32 * 1024 * 1024
    private const val MAX_REDIRECTS = 10
    private const val REQUEST_TIMEOUT_MS = 15_000L
    internal const val PREWARM_MAX_BYTES = 4096
    internal const val PREWARM_TIMEOUT_MS = 3_000L
    private const val PREWARM_READ_BUFFER_BYTES = 1024

    private val defaultPrewarmTimeoutScheduler: ScheduledExecutorService by lazy {
        Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "ktuber-cronet-prewarm-timer").apply {
                isDaemon = true
            }
        }
    }

    fun createEngine(appContext: Context): CronetEngine? {
        return try {
            // Trigger non-blocking GMS provider install in background if available; never block cold start.
            triggerAsyncGmsInstall(appContext)

            val providers = collectEnabledProviders(appContext)
            if (providers.isEmpty()) {
                return null
            }

            val cacheDir = File(appContext.cacheDir, "ktuber_cronet_cache")
            if (!cacheDir.exists()) {
                cacheDir.mkdirs()
            }

            for (provider in providers) {
                try {
                    if (cacheDir.exists() && cacheDir.isDirectory && cacheDir.canWrite()) {
                        try {
                            val engine = newConfiguredBuilder(provider)
                                .setStoragePath(cacheDir.absolutePath)
                                .enableHttpCache(
                                    CronetEngine.Builder.HTTP_CACHE_DISK_NO_HTTP,
                                    CACHE_SIZE_BYTES,
                                )
                                .build()
                            Log.i(TAG, "Initialized CronetEngine using ${provider.name} (${provider.version})")
                            return engine
                        } catch (e: Throwable) {
                            // Storage path exclusivity is enforced inside build(); retry in-memory before
                            // abandoning Cronet QUIC for this provider.
                            Log.w(TAG, "Cronet disk cache disabled, retrying in-memory: ${e.message}")
                        }
                    }

                    val engine = newConfiguredBuilder(provider).build()
                    Log.i(TAG, "Initialized CronetEngine (in-memory) using ${provider.name} (${provider.version})")
                    return engine
                } catch (t: Throwable) {
                    Log.w(TAG, "Provider ${provider.name} failed to build CronetEngine: ${t.message}")
                }
            }
            null
        } catch (t: Throwable) {
            Log.w(TAG, "Cronet unavailable on this device: ${t.message}")
            null
        }
    }

    private fun newConfiguredBuilder(provider: CronetProvider): CronetEngine.Builder {
        return provider.createBuilder()
            .enableQuic(true)
            .enableHttp2(true)
            .enableBrotli(true)
            .addQuicHint("www.youtube.com", 443, 443)
            .addQuicHint("youtubei.googleapis.com", 443, 443)
            .addQuicHint("redirector.googlevideo.com", 443, 443)
    }

    private fun triggerAsyncGmsInstall(appContext: Context) {
        try {
            val installerClass = Class.forName("com.google.android.gms.net.CronetProviderInstaller")
            val installMethod = installerClass.getMethod("installProvider", Context::class.java)
            installMethod.invoke(null, appContext)
        } catch (_: Throwable) {
            // GMS not present or installer unavailable; safe to ignore.
        }
    }

    private fun collectEnabledProviders(appContext: Context): List<CronetProvider> {
        val candidates = ArrayList<CronetProvider>()
        try {
            candidates.addAll(CronetProvider.getAllProviders(appContext))
        } catch (_: Throwable) {
        }

        // Explicitly probe PlayServicesCronetProvider via reflection in case META-INF discovery misses it.
        if (candidates.none { it.name == "Google-Play-Services-Cronet-Provider" }) {
            try {
                val gmsClass = Class.forName("com.google.android.gms.net.PlayServicesCronetProvider")
                val ctor = gmsClass.getConstructor(Context::class.java)
                val provider = ctor.newInstance(appContext) as? CronetProvider
                if (provider != null) {
                    candidates.add(provider)
                }
            } catch (_: Throwable) {
            }
        }

        return candidates
            .filter { provider ->
                try {
                    provider.isEnabled && provider.name != CronetProvider.PROVIDER_NAME_FALLBACK
                } catch (_: Throwable) {
                    false
                }
            }
            .sortedBy { provider ->
                when (provider.name) {
                    "Google-Play-Services-Cronet-Provider" -> 0
                    CronetProvider.PROVIDER_NAME_APP_PACKAGED -> 1
                    else -> 2
                }
            }
    }

    @OptIn(UnstableApi::class)
    fun createDataSourceFactory(
        engine: CronetEngine,
        executor: Executor,
        userAgent: String,
    ): HttpDataSource.Factory {
        val factory = CronetDataSource.Factory(engine, executor)
            .setConnectionTimeoutMs(10_000)
            .setReadTimeoutMs(15_000)
            .setResetTimeoutOnRedirects(true)
            .setKeepPostFor302Redirects(true)
        if (userAgent.isNotBlank()) {
            factory.setUserAgent(userAgent)
        }
        return factory
    }

    suspend fun executeRequest(
        engine: CronetEngine,
        executor: Executor,
        method: String,
        url: String,
        headers: Map<String, String>,
        bodyBytes: ByteArray?,
        timeoutMs: Long = REQUEST_TIMEOUT_MS,
    ): HttpResult = withRequestTimeout(timeoutMs) {
        val startedNanos = System.nanoTime()
        suspendCancellableCoroutine { continuation ->
            val finished = AtomicBoolean(false)
            val redirectCount = AtomicInteger(0)
            val responseStream = ByteArrayOutputStream(16 * 1024)
            val copyBuffer = ByteArray(READ_BUFFER_BYTES)

            val callback = object : UrlRequest.Callback() {
                override fun onRedirectReceived(
                    request: UrlRequest,
                    info: UrlResponseInfo,
                    newLocationUrl: String,
                ) {
                    if (redirectCount.incrementAndGet() > MAX_REDIRECTS) {
                        request.cancel()
                        if (finished.compareAndSet(false, true) && continuation.isActive) {
                            continuation.resumeWithException(IOException("Too many redirects for $url"))
                        }
                        return
                    }
                    request.followRedirect()
                }

                override fun onResponseStarted(request: UrlRequest, info: UrlResponseInfo) {
                    request.read(ByteBuffer.allocateDirect(READ_BUFFER_BYTES))
                }

                override fun onReadCompleted(
                    request: UrlRequest,
                    info: UrlResponseInfo,
                    byteBuffer: ByteBuffer,
                ) {
                    byteBuffer.flip()
                    val remaining = byteBuffer.remaining()
                    if (remaining > 0) {
                        if (responseStream.size() + remaining > MAX_RESPONSE_BYTES) {
                            request.cancel()
                            if (finished.compareAndSet(false, true) && continuation.isActive) {
                                continuation.resumeWithException(
                                    IOException("Cronet response exceeded $MAX_RESPONSE_BYTES bytes for $url"),
                                )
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
                    byteBuffer.clear()
                    request.read(byteBuffer)
                }

                override fun onSucceeded(request: UrlRequest, info: UrlResponseInfo) {
                    if (finished.compareAndSet(false, true) && continuation.isActive) {
                        val elapsedMs = (System.nanoTime() - startedNanos) / 1_000_000L
                        val responseHeaders = info.allHeaders
                        val rawBytes = responseStream.toByteArray()
                        val decodedBytes = TransportUtils.maybeDecompressGzip(rawBytes, responseHeaders)
                        continuation.resume(
                            HttpResult(
                                statusCode = info.httpStatusCode,
                                bodyBytes = decodedBytes,
                                protocol = TransportUtils.normalizeProtocol(info.negotiatedProtocol),
                                elapsedMs = elapsedMs.coerceAtLeast(0L),
                                headers = responseHeaders,
                            ),
                        )
                    }
                }

                override fun onFailed(
                    request: UrlRequest,
                    info: UrlResponseInfo?,
                    error: CronetException,
                ) {
                    if (finished.compareAndSet(false, true) && continuation.isActive) {
                        continuation.resumeWithException(
                            IOException("Cronet request failed (${error.message})", error),
                        )
                    }
                }

                override fun onCanceled(request: UrlRequest, info: UrlResponseInfo?) {
                    if (finished.compareAndSet(false, true) && continuation.isActive) {
                        continuation.resumeWithException(IOException("Request cancelled by transport"))
                    }
                }
            }

            try {
                val builder = engine.newUrlRequestBuilder(url, callback, executor)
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
                    builder.setUploadDataProvider(CronetByteArrayUploadDataProvider(bodyBytes), executor)
                }

                val request = builder.build()
                continuation.invokeOnCancellation {
                    finished.set(true)
                    try {
                        request.cancel()
                    } catch (_: Throwable) {
                    }
                }
                request.start()
            } catch (t: Throwable) {
                if (finished.compareAndSet(false, true) && continuation.isActive) {
                    continuation.resumeWithException(
                        if (t is IOException) t else IOException("Cronet request start failed: ${t.message}", t),
                    )
                }
            }
        }
    }

    fun fireAndForgetGet(
        engine: CronetEngine,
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
            val effectiveMaxBytes = maxBytes.coerceAtLeast(1)
            val effectiveTimeoutMs = timeoutMs.coerceAtLeast(1L)
            val bytesRead = AtomicInteger(0)

            val callback = object : UrlRequest.Callback() {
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
                    error: CronetException,
                ) {
                    finished.set(true)
                    cancelTimeout()
                }

                override fun onCanceled(request: UrlRequest, info: UrlResponseInfo?) {
                    finished.set(true)
                    cancelTimeout()
                }
            }

            val request = engine.newUrlRequestBuilder(url, callback, executor)
                .setHttpMethod("GET")
                .build()

            val scheduler = timeoutScheduler ?: defaultPrewarmTimeoutScheduler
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

    fun shutdown(engine: CronetEngine) {
        try {
            engine.shutdown()
        } catch (_: Throwable) {
        }
    }

    private class CronetByteArrayUploadDataProvider(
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
