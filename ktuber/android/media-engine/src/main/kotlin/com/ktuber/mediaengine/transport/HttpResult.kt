package com.ktuber.mediaengine.transport

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.net.SocketTimeoutException
import java.net.URI
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.GZIPInputStream
import kotlinx.coroutines.withTimeoutOrNull

// withTimeoutOrNull catches only its own TimeoutCancellationException.
// Parent deadlines and superseded playback jobs must still cancel the request.
internal suspend fun withRequestTimeout(timeoutMs: Long, request: suspend () -> HttpResult): HttpResult =
    withTimeoutOrNull(timeoutMs) { request() }
        ?: throw SocketTimeoutException("HTTP request timed out after ${timeoutMs}ms")


data class HttpResult(
    val statusCode: Int,
    val bodyBytes: ByteArray,
    val protocol: String,
    val elapsedMs: Long,
    val headers: Map<String, List<String>> = emptyMap(),
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is HttpResult) return false
        return statusCode == other.statusCode &&
            bodyBytes.contentEquals(other.bodyBytes) &&
            protocol == other.protocol &&
            elapsedMs == other.elapsedMs &&
            headers == other.headers
    }

    override fun hashCode(): Int {
        var result = statusCode
        result = 31 * result + bodyBytes.contentHashCode()
        result = 31 * result + protocol.hashCode()
        result = 31 * result + elapsedMs.hashCode()
        result = 31 * result + headers.hashCode()
        return result
    }
}

internal object TransportUtils {
    private const val GZIP_MAGIC_0: Byte = 0x1F.toByte()
    private const val GZIP_MAGIC_1: Byte = 0x8B.toByte()
    private val HOST_REGEX = Regex("^[A-Za-z0-9.-]{1,253}$")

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

    /**
     * Safely decompresses GZIP bytes if the payload carries GZIP magic bytes.
     * Already-decompressed bodies (e.g. transparent Cronet/OkHttp decode) pass through untouched.
     */
    fun maybeDecompressGzip(
        bytes: ByteArray,
        headers: Map<String, List<String>> = emptyMap(),
    ): ByteArray {
        if (!isGzipPayload(bytes)) return bytes
        // Even if Content-Encoding header was stripped by a proxy, magic bytes 0x1F 0x8B identify gzip.
        return try {
            GZIPInputStream(ByteArrayInputStream(bytes)).use { gzip ->
                val out = ByteArrayOutputStream(bytes.size * 2)
                val buf = ByteArray(8192)
                while (true) {
                    val read = gzip.read(buf)
                    if (read <= 0) break
                    out.write(buf, 0, read)
                }
                out.toByteArray()
            }
        } catch (_: Throwable) {
            bytes
        }
    }

    /**
     * Extracts and validates a bare hostname (or host:port) from either a hostname or full URL.
     */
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
            // IPv6 literal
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

    private val ENGINE_MANAGED_ENCODINGS = setOf("gzip", "x-gzip", "deflate", "br")

    fun shouldForwardAcceptEncoding(value: String): Boolean {
        // Letting HttpEngine/Cronet/OkHttp manage gzip/deflate/br avoids disabling transparent decompression.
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
