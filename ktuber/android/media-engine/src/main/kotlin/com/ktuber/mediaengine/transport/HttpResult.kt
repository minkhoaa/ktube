package com.ktuber.mediaengine.transport

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.ProtocolException
import java.net.SocketTimeoutException
import java.net.URI
import java.net.UnknownHostException
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.GZIPInputStream
import java.util.zip.Inflater
import java.util.zip.InflaterInputStream
import java.util.zip.ZipException
import javax.net.ssl.SSLException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull

internal suspend fun withRequestTimeout(timeoutMs: Long, request: suspend () -> HttpResult): HttpResult =
    withTimeoutOrNull(timeoutMs) { request() }
        ?: throw SocketTimeoutException("HTTP request timed out after ${timeoutMs}ms")

@OptIn(UnstableApi::class)
internal interface DelegatingHttpDataSource {
    val delegateHttpDataSource: HttpDataSource
}

@OptIn(UnstableApi::class)
internal fun unwrapHttpDataSource(dataSource: HttpDataSource): HttpDataSource {
    var current = dataSource
    repeat(4) {
        val next = (current as? DelegatingHttpDataSource)?.delegateHttpDataSource ?: return current
        current = next
    }
    return current
}

enum class TransportFailureKind {
    NONE,
    TIMEOUT,
    CONNECT,
    DNS,
    TLS_HANDSHAKE,
    QUIC_PROTOCOL,
    NETWORK_IO,
    CANCELLED,
    REDIRECT_LIMIT,
    REDIRECT_DISALLOWED,
    RESPONSE_TOO_LARGE,
    DECODED_RESPONSE_TOO_LARGE,
    DECODE_ERROR,
    HTTP_AUTH,
    HTTP_GONE,
    HTTP_CLIENT_ERROR,
    HTTP_SERVER_ERROR,
    UNKNOWN;

    val isAuthOrClientRejection: Boolean
        get() = this == HTTP_AUTH || this == HTTP_GONE || this == HTTP_CLIENT_ERROR

    val isTransientTransportFailure: Boolean
        get() = when (this) {
            TIMEOUT, CONNECT, TLS_HANDSHAKE, QUIC_PROTOCOL, NETWORK_IO -> true
            else -> false
        }

    companion object {
        fun fromStatusCode(statusCode: Int): TransportFailureKind = when {
            statusCode in 200..399 -> NONE
            statusCode == 401 || statusCode == 403 -> HTTP_AUTH
            statusCode == 410 -> HTTP_GONE
            statusCode in 400..499 -> HTTP_CLIENT_ERROR
            statusCode in 500..599 -> HTTP_SERVER_ERROR
            statusCode <= 0 -> UNKNOWN
            else -> NONE
        }
    }
}

class TransportRequestException(
    val failureKind: TransportFailureKind,
    message: String,
    cause: Throwable? = null,
    val transport: String = "unknown",
    val httpStatusCode: Int? = null,
    val fallbackAttempted: Boolean = false,
    val attemptedTransports: List<String> = emptyList(),
) : IOException(message, cause)

data class TransportRequestPolicy(
    val totalDeadlineMs: Long = DEFAULT_TOTAL_DEADLINE_MS,
    val connectTimeoutMs: Long = DEFAULT_CONNECT_TIMEOUT_MS,
    val readTimeoutMs: Long = DEFAULT_READ_TIMEOUT_MS,
    val writeTimeoutMs: Long = DEFAULT_WRITE_TIMEOUT_MS,
    val maxResponseBytes: Int = DEFAULT_MAX_RESPONSE_BYTES,
    val maxDecodedResponseBytes: Int = DEFAULT_MAX_DECODED_RESPONSE_BYTES,
    val followRedirects: Boolean = true,
    val maxRedirects: Int = DEFAULT_MAX_REDIRECTS,
    val allowAlternateTransportFallback: Boolean = true,
    val maxAlternateAttempts: Int = DEFAULT_MAX_ALTERNATE_ATTEMPTS,
    val retryableNonIdempotent: Boolean = false,
) {
    init {
        require(totalDeadlineMs > 0L) { "totalDeadlineMs must be > 0, got $totalDeadlineMs" }
        require(connectTimeoutMs > 0L) { "connectTimeoutMs must be > 0, got $connectTimeoutMs" }
        require(readTimeoutMs > 0L) { "readTimeoutMs must be > 0, got $readTimeoutMs" }
        require(writeTimeoutMs > 0L) { "writeTimeoutMs must be > 0, got $writeTimeoutMs" }
        require(maxResponseBytes > 0) { "maxResponseBytes must be > 0, got $maxResponseBytes" }
        require(maxDecodedResponseBytes > 0) { "maxDecodedResponseBytes must be > 0, got $maxDecodedResponseBytes" }
        require(maxRedirects >= 0) { "maxRedirects must be >= 0, got $maxRedirects" }
        require(maxAlternateAttempts in 0..1) {
            "maxAlternateAttempts must be in 0..1, got $maxAlternateAttempts"
        }
    }

    fun isMethodSafeForFallback(method: String): Boolean {
        val normalized = method.trim().uppercase(Locale.US)
        return normalized == "GET" || normalized == "HEAD" || retryableNonIdempotent
    }

    fun withRemainingDeadline(remainingDeadlineMs: Long): TransportRequestPolicy {
        val clamped = remainingDeadlineMs.coerceAtLeast(1L)
        return copy(
            totalDeadlineMs = minOf(totalDeadlineMs, clamped),
            connectTimeoutMs = minOf(connectTimeoutMs, clamped),
            readTimeoutMs = minOf(readTimeoutMs, clamped),
            writeTimeoutMs = minOf(writeTimeoutMs, clamped),
        )
    }

    companion object {
        const val DEFAULT_CONNECT_TIMEOUT_MS = 10_000L
        const val DEFAULT_READ_TIMEOUT_MS = 15_000L
        const val DEFAULT_WRITE_TIMEOUT_MS = 15_000L
        const val DEFAULT_TOTAL_DEADLINE_MS = 15_000L
        const val DEFAULT_MAX_RESPONSE_BYTES = 16 * 1024 * 1024
        const val DEFAULT_MAX_DECODED_RESPONSE_BYTES = 32 * 1024 * 1024
        const val DEFAULT_MAX_REDIRECTS = 10
        const val DEFAULT_MAX_ALTERNATE_ATTEMPTS = 1

        val DEFAULT_EXTRACTION = TransportRequestPolicy()

        val READ_ONLY_RPC = TransportRequestPolicy(
            retryableNonIdempotent = true,
        )

        val CONTROL_PROBE = TransportRequestPolicy(
            totalDeadlineMs = 10_000L,
            connectTimeoutMs = 5_000L,
            readTimeoutMs = 8_000L,
            writeTimeoutMs = 8_000L,
            maxResponseBytes = 4 * 1024 * 1024,
            maxDecodedResponseBytes = 8 * 1024 * 1024,
            followRedirects = true,
            maxRedirects = 5,
            allowAlternateTransportFallback = true,
            maxAlternateAttempts = 1,
        )
    }
}

data class HttpResult(
    val statusCode: Int,
    val bodyBytes: ByteArray,
    val protocol: String,
    val elapsedMs: Long,
    val headers: Map<String, List<String>> = emptyMap(),
    val actualTransport: String = "unknown",
    val negotiatedProtocol: String = protocol,
    val fallbackAttempted: Boolean = false,
    val attemptedTransports: List<String> = emptyList(),
    val failureKind: TransportFailureKind = TransportFailureKind.fromStatusCode(statusCode),
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is HttpResult) return false
        return statusCode == other.statusCode &&
            bodyBytes.contentEquals(other.bodyBytes) &&
            protocol == other.protocol &&
            elapsedMs == other.elapsedMs &&
            headers == other.headers &&
            actualTransport == other.actualTransport &&
            negotiatedProtocol == other.negotiatedProtocol &&
            fallbackAttempted == other.fallbackAttempted &&
            attemptedTransports == other.attemptedTransports &&
            failureKind == other.failureKind
    }

    override fun hashCode(): Int {
        var result = statusCode
        result = 31 * result + bodyBytes.contentHashCode()
        result = 31 * result + protocol.hashCode()
        result = 31 * result + elapsedMs.hashCode()
        result = 31 * result + headers.hashCode()
        result = 31 * result + actualTransport.hashCode()
        result = 31 * result + negotiatedProtocol.hashCode()
        result = 31 * result + fallbackAttempted.hashCode()
        result = 31 * result + attemptedTransports.hashCode()
        result = 31 * result + failureKind.hashCode()
        return result
    }
}

internal object TransportUtils {
    private const val GZIP_MAGIC_0: Byte = 0x1F.toByte()
    private const val GZIP_MAGIC_1: Byte = 0x8B.toByte()
    private const val COPY_BUFFER_BYTES = 8 * 1024
    private val HOST_REGEX = Regex("^[A-Za-z0-9.-]{1,253}$")
    private val ENGINE_MANAGED_ENCODINGS = setOf("gzip", "x-gzip", "deflate", "br")

    fun normalizeProtocol(raw: String?): String {
        val value = raw?.trim()?.lowercase(Locale.US).orEmpty()
        if (value.isEmpty()) return "unknown"
        return when {
            value == "h3" || value.startsWith("h3-") || value.startsWith("quic") || value.contains("quic") -> "h3"
            value == "h2" || value == "http/2" || value == "http/2.0" || value.startsWith("h2") -> "h2"
            value == "http/1.1" || value == "http/1.0" || value == "http/1" -> "http/1.1"
            else -> value
        }
    }

    fun isGzipPayload(bytes: ByteArray): Boolean {
        return bytes.size >= 2 && bytes[0] == GZIP_MAGIC_0 && bytes[1] == GZIP_MAGIC_1
    }

    fun isGzipPrefix(firstByte: Byte, secondByte: Byte): Boolean {
        return firstByte == GZIP_MAGIC_0 && secondByte == GZIP_MAGIC_1
    }

    fun isCompressedEncodingValue(value: String?): Boolean {
        if (value.isNullOrBlank()) return false
        return value.split(',')
            .map { it.substringBefore(';').trim().lowercase(Locale.US) }
            .any { it in ENGINE_MANAGED_ENCODINGS }
    }

    fun hasGzipContentEncoding(headers: Map<String, List<String>>): Boolean {
        for ((key, values) in headers) {
            if (key.equals("Content-Encoding", ignoreCase = true)) {
                if (values.any { it.contains("gzip", ignoreCase = true) }) {
                    return true
                }
            }
        }
        return false
    }

    fun hasDeflateContentEncoding(headers: Map<String, List<String>>): Boolean {
        for ((key, values) in headers) {
            if (key.equals("Content-Encoding", ignoreCase = true)) {
                if (values.any { it.contains("deflate", ignoreCase = true) }) {
                    return true
                }
            }
        }
        return false
    }

    fun hasCompressedContentEncoding(headers: Map<String, List<String>>): Boolean {
        for ((key, values) in headers) {
            if (key.equals("Content-Encoding", ignoreCase = true)) {
                if (values.any { isCompressedEncodingValue(it) }) {
                    return true
                }
            }
        }
        return false
    }

    fun parseContentLength(headers: Map<String, List<String>>): Long? {
        for ((key, values) in headers) {
            if (key.equals("Content-Length", ignoreCase = true)) {
                val raw = values.lastOrNull()?.trim() ?: continue
                return raw.toLongOrNull()?.takeIf { it >= 0L }
            }
        }
        return null
    }

    fun readStreamWithLimit(
        input: InputStream,
        maxBytes: Int,
        failureKind: TransportFailureKind,
        transport: String,
        url: String,
        isCancelled: () -> Boolean = { false },
    ): ByteArray {
        val out = ByteArrayOutputStream(minOf(16 * 1024, maxBytes.coerceAtLeast(1)))
        val buf = ByteArray(COPY_BUFFER_BYTES)
        var total = 0
        while (true) {
            if (isCancelled()) {
                throw TransportRequestException(
                    failureKind = TransportFailureKind.CANCELLED,
                    message = "Request cancelled while reading response for $url",
                    transport = transport,
                )
            }
            val read = input.read(buf)
            if (read <= 0) break
            if (read > maxBytes - total) {
                throw TransportRequestException(
                    failureKind = failureKind,
                    message = "$transport response exceeded $maxBytes bytes for $url",
                    transport = transport,
                )
            }
            out.write(buf, 0, read)
            total += read
        }
        return out.toByteArray()
    }

    fun decodeBodyWithLimit(
        bytes: ByteArray,
        headers: Map<String, List<String>> = emptyMap(),
        maxDecodedBytes: Int = TransportRequestPolicy.DEFAULT_MAX_DECODED_RESPONSE_BYTES,
        url: String = "",
        transport: String = "unknown",
    ): ByteArray {
        if (isGzipPayload(bytes)) {
            return try {
                GZIPInputStream(ByteArrayInputStream(bytes)).use { gzip ->
                    readStreamWithLimit(
                        input = gzip,
                        maxBytes = maxDecodedBytes,
                        failureKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
                        transport = transport,
                        url = url,
                    )
                }
            } catch (e: TransportRequestException) {
                throw e
            } catch (_: Throwable) {
                if (bytes.size > maxDecodedBytes) {
                    throw TransportRequestException(
                        failureKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
                        message = "$transport decoded response exceeded $maxDecodedBytes bytes for $url",
                        transport = transport,
                    )
                }
                bytes
            }
        }

        if (hasDeflateContentEncoding(headers) && bytes.isNotEmpty() && !looksLikePlainTextOrJson(bytes)) {
            val decoded = tryInflateWithLimit(bytes, nowrap = false, maxDecodedBytes, url, transport)
                ?: tryInflateWithLimit(bytes, nowrap = true, maxDecodedBytes, url, transport)
            if (decoded != null) return decoded
        }

        if (bytes.size > maxDecodedBytes) {
            throw TransportRequestException(
                failureKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
                message = "$transport decoded response exceeded $maxDecodedBytes bytes for $url",
                transport = transport,
            )
        }
        return bytes
    }

    private fun looksLikePlainTextOrJson(bytes: ByteArray): Boolean {
        var idx = 0
        while (idx < bytes.size && idx < 16) {
            val b = bytes[idx].toInt() and 0xFF
            if (b != ' '.code && b != '\t'.code && b != '\r'.code && b != '\n'.code) {
                return b == '{'.code || b == '['.code || b == '<'.code
            }
            idx++
        }
        return false
    }

    private fun tryInflateWithLimit(
        bytes: ByteArray,
        nowrap: Boolean,
        maxDecodedBytes: Int,
        url: String,
        transport: String,
    ): ByteArray? {
        val inflater = Inflater(nowrap)
        return try {
            InflaterInputStream(ByteArrayInputStream(bytes), inflater).use { stream ->
                readStreamWithLimit(
                    input = stream,
                    maxBytes = maxDecodedBytes,
                    failureKind = TransportFailureKind.DECODED_RESPONSE_TOO_LARGE,
                    transport = transport,
                    url = url,
                )
            }
        } catch (e: TransportRequestException) {
            throw e
        } catch (_: ZipException) {
            null
        } catch (_: Throwable) {
            null
        } finally {
            inflater.end()
        }
    }

    fun maybeDecompressGzip(
        bytes: ByteArray,
        headers: Map<String, List<String>> = emptyMap(),
        maxDecodedBytes: Int = TransportRequestPolicy.DEFAULT_MAX_DECODED_RESPONSE_BYTES,
    ): ByteArray {
        return decodeBodyWithLimit(
            bytes = bytes,
            headers = headers,
            maxDecodedBytes = maxDecodedBytes,
        )
    }

    fun classifyFailure(throwable: Throwable): TransportFailureKind {
        var current: Throwable? = throwable
        var depth = 0
        while (current != null && depth < 5) {
            when (current) {
                is CancellationException -> return TransportFailureKind.CANCELLED
                is TransportRequestException -> return current.failureKind
                is SocketTimeoutException -> return TransportFailureKind.TIMEOUT
                is InterruptedIOException -> {
                    val msg = current.message?.lowercase(Locale.US).orEmpty()
                    if (msg.contains("timeout") || msg.contains("timed out")) {
                        return TransportFailureKind.TIMEOUT
                    }
                }
                is UnknownHostException -> return TransportFailureKind.DNS
                is ConnectException, is NoRouteToHostException -> return TransportFailureKind.CONNECT
                is SSLException -> return TransportFailureKind.TLS_HANDSHAKE
                is ProtocolException -> {
                    val msg = current.message?.lowercase(Locale.US).orEmpty()
                    if (msg.contains("follow-up") || msg.contains("redirect")) {
                        return TransportFailureKind.REDIRECT_LIMIT
                    }
                }
            }
            val msg = current.message?.lowercase(Locale.US).orEmpty()
            if (msg.isNotEmpty()) {
                when {
                    msg.contains("err_quic") || msg.contains("quic_protocol") || msg.contains("quic handshake") ->
                        return TransportFailureKind.QUIC_PROTOCOL
                    msg.contains("err_timed_out") || msg.contains("err_connection_timed_out") ||
                        msg.contains("timed out") ->
                        return TransportFailureKind.TIMEOUT
                    msg.contains("err_name_not_resolved") || msg.contains("hostname not resolved") ->
                        return TransportFailureKind.DNS
                    msg.contains("err_ssl") || msg.contains("err_cert") || msg.contains("handshake") ->
                        return TransportFailureKind.TLS_HANDSHAKE
                    msg.contains("err_connection_refused") || msg.contains("err_internet_disconnected") ||
                        msg.contains("err_address_unreachable") || msg.contains("connection refused") ->
                        return TransportFailureKind.CONNECT
                    msg.contains("err_too_many_redirects") || msg.contains("too many redirects") ->
                        return TransportFailureKind.REDIRECT_LIMIT
                    msg.contains("err_connection_reset") || msg.contains("err_connection_closed") ||
                        msg.contains("err_network_changed") || msg.contains("err_socket") ||
                        msg.contains("broken pipe") || msg.contains("connection reset") ->
                        return TransportFailureKind.NETWORK_IO
                }
            }
            current = current.cause
            depth++
        }
        return if (throwable is IOException) TransportFailureKind.NETWORK_IO else TransportFailureKind.UNKNOWN
    }

    fun sanitizeHost(hostOrUrl: String): String? {
        val trimmed = hostOrUrl.trim()
        if (trimmed.isEmpty()) return null
        val extracted = if (trimmed.contains("://")) {
            try {
                URI(trimmed).host
            } catch (_: Throwable) {
                null
            }
        } else {
            trimmed.substringBefore('/').substringBefore('?').substringBefore('#')
        } ?: return null

        val hostOnly = if (extracted.startsWith("[")) {
            extracted
        } else {
            extracted.substringBefore(':')
        }
        if (hostOnly.isEmpty()) return null
        if (hostOnly.startsWith("[") && hostOnly.endsWith("]")) return hostOnly
        return if (HOST_REGEX.matches(hostOnly)) hostOnly else null
    }

    fun hasHeader(headers: Map<String, String>, name: String): Boolean {
        return headers.keys.any { it.equals(name, ignoreCase = true) }
    }

    fun shouldForwardAcceptEncoding(value: String): Boolean {
        val tokens = value.split(',')
            .map { it.substringBefore(';').trim().lowercase(Locale.US) }
            .filter { it.isNotEmpty() }
        if (tokens.isEmpty()) return false
        return tokens.any { it !in ENGINE_MANAGED_ENCODINGS }
    }
}

internal enum class PrewarmAction {
    NONE,
    SINGLE_PRIMARY,
    SINGLE_SECONDARY,
    DUAL,
}

internal class PrewarmRateLimiter(
    private val windowMs: Long = 10_000L,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    private data class HostEntry(
        val primaryAtMs: Long,
        val secondaryAtMs: Long,
    )

    private val entriesByHost = ConcurrentHashMap<String, HostEntry>()

    fun shouldPrewarm(host: String): Boolean = planSingle(host) != PrewarmAction.NONE

    fun planSingle(host: String): PrewarmAction {
        val now = clockMs()
        var action = PrewarmAction.NONE
        entriesByHost.compute(host) { _, prev ->
            if (prev == null || now - prev.primaryAtMs >= windowMs) {
                action = PrewarmAction.SINGLE_PRIMARY
                HostEntry(primaryAtMs = now, secondaryAtMs = prev?.secondaryAtMs ?: Long.MIN_VALUE)
            } else {
                action = PrewarmAction.NONE
                prev
            }
        }
        return action
    }

    fun planDual(host: String): PrewarmAction {
        val now = clockMs()
        var action = PrewarmAction.NONE
        entriesByHost.compute(host) { _, prev ->
            val needPrimary = prev == null || now - prev.primaryAtMs >= windowMs
            val needSecondary = prev == null || prev.secondaryAtMs == Long.MIN_VALUE || now - prev.secondaryAtMs >= windowMs
            action = when {
                needPrimary && needSecondary -> PrewarmAction.DUAL
                needPrimary -> PrewarmAction.SINGLE_PRIMARY
                needSecondary -> PrewarmAction.SINGLE_SECONDARY
                else -> PrewarmAction.NONE
            }
            if (action == PrewarmAction.NONE) {
                prev
            } else {
                HostEntry(
                    primaryAtMs = if (needPrimary) now else prev!!.primaryAtMs,
                    secondaryAtMs = if (needSecondary) now else prev!!.secondaryAtMs,
                )
            }
        }
        return action
    }

    fun clear() {
        entriesByHost.clear()
    }
}
