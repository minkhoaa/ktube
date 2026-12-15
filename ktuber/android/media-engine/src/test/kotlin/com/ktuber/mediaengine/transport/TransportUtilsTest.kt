package com.ktuber.mediaengine.transport

import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TransportUtilsTest {

    @Test
    fun normalizeProtocolMapsQuicH2AndH1Variants() {
        assertEquals("h3", TransportUtils.normalizeProtocol("h3"))
        assertEquals("h3", TransportUtils.normalizeProtocol("h3-29"))
        assertEquals("h3", TransportUtils.normalizeProtocol("quic/1+spdy/3"))
        assertEquals("h3", TransportUtils.normalizeProtocol("H3-Q050"))
        assertEquals("h2", TransportUtils.normalizeProtocol("h2"))
        assertEquals("h2", TransportUtils.normalizeProtocol("HTTP/2.0"))
        assertEquals("http/1.1", TransportUtils.normalizeProtocol("http/1.1"))
        assertEquals("unknown", TransportUtils.normalizeProtocol(null))
        assertEquals("unknown", TransportUtils.normalizeProtocol("   "))
    }

    @Test
    fun maybeDecompressGzipDecodesCompressedAndPassesRawJsonThrough() {
        val plainJson = """{"playabilityStatus":{"status":"OK"},"title":"Tiếng Việt"}"""
        val plainBytes = plainJson.toByteArray(Charsets.UTF_8)

        // Plain JSON must pass through untouched.
        assertFalse(TransportUtils.isGzipPayload(plainBytes))
        assertArrayEquals(plainBytes, TransportUtils.maybeDecompressGzip(plainBytes))

        // Real GZIP payload must decompress cleanly regardless of Content-Encoding header presence.
        val gzipped = ByteArrayOutputStream().use { baos ->
            GZIPOutputStream(baos).use { gz -> gz.write(plainBytes) }
            baos.toByteArray()
        }
        assertTrue(TransportUtils.isGzipPayload(gzipped))
        val decoded = TransportUtils.maybeDecompressGzip(
            gzipped,
            mapOf("Content-Encoding" to listOf("gzip")),
        )
        assertEquals(plainJson, String(decoded, Charsets.UTF_8))

        // Corrupt bytes starting with gzip magic should not throw.
        val corrupt = byteArrayOf(0x1F.toByte(), 0x8B.toByte(), 0x00, 0x01)
        assertArrayEquals(corrupt, TransportUtils.maybeDecompressGzip(corrupt))
    }

    @Test
    fun sanitizeHostExtractsValidHostsAndRejectsMalformedInput() {
        assertEquals(
            "rr2---sn-42u-nbos.googlevideo.com",
            TransportUtils.sanitizeHost("rr2---sn-42u-nbos.googlevideo.com"),
        )
        assertEquals(
            "rr2---sn-42u-nbos.googlevideo.com",
            TransportUtils.sanitizeHost("https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248"),
        )
        assertEquals(
            "www.youtube.com",
            TransportUtils.sanitizeHost("www.youtube.com:443/generate_204"),
        )
        assertNull(TransportUtils.sanitizeHost(""))
        assertNull(TransportUtils.sanitizeHost("   "))
        assertNull(TransportUtils.sanitizeHost("evil host/with spaces"))
    }

    @Test
    fun prewarmRateLimiterDeduplicatesWithinWindowAndAllowsAfterExpiry() {
        var now = 1_000L
        val limiter = PrewarmRateLimiter(windowMs = 10_000L, clockMs = { now })

        assertTrue(limiter.shouldPrewarm("rr1.googlevideo.com"))
        assertFalse(limiter.shouldPrewarm("rr1.googlevideo.com"))
        assertTrue(limiter.shouldPrewarm("rr2.googlevideo.com"))

        now += 9_999L
        assertFalse(limiter.shouldPrewarm("rr1.googlevideo.com"))

        now += 1L
        assertTrue(limiter.shouldPrewarm("rr1.googlevideo.com"))

        limiter.clear()
        assertTrue(limiter.shouldPrewarm("rr1.googlevideo.com"))
    }

    @Test
    fun prewarmRateLimiterUpgradesSingleToDualWithoutSuppressingConn2() {
        var now = 5_000L
        val limiter = PrewarmRateLimiter(windowMs = 10_000L, clockMs = { now })

        // Single prewarm warms primary socket; immediate dual prewarm must STILL fire ?conn2!
        assertEquals(PrewarmAction.SINGLE_PRIMARY, limiter.planSingle("rr2.googlevideo.com"))
        assertEquals(PrewarmAction.SINGLE_SECONDARY, limiter.planDual("rr2.googlevideo.com"))
        // Now both sockets are warm within the 10s window.
        assertEquals(PrewarmAction.NONE, limiter.planDual("rr2.googlevideo.com"))
        assertEquals(PrewarmAction.NONE, limiter.planSingle("rr2.googlevideo.com"))

        // Fresh host triggers full DUAL immediately, and suppresses subsequent single within window.
        assertEquals(PrewarmAction.DUAL, limiter.planDual("rr3.googlevideo.com"))
        assertEquals(PrewarmAction.NONE, limiter.planSingle("rr3.googlevideo.com"))

        now += 10_000L
        assertEquals(PrewarmAction.DUAL, limiter.planDual("rr3.googlevideo.com"))
    }

    @Test
    fun shouldForwardAcceptEncodingFiltersBrotliAndMultiTokenStandardHeaders() {
        assertFalse(TransportUtils.shouldForwardAcceptEncoding("gzip"))
        assertFalse(TransportUtils.shouldForwardAcceptEncoding("gzip, br"))
        assertFalse(TransportUtils.shouldForwardAcceptEncoding("br, gzip"))
        assertFalse(TransportUtils.shouldForwardAcceptEncoding("br"))
        assertFalse(TransportUtils.shouldForwardAcceptEncoding("gzip,deflate"))
        assertFalse(TransportUtils.shouldForwardAcceptEncoding("gzip;q=1.0, br;q=0.8"))
        assertTrue(TransportUtils.shouldForwardAcceptEncoding("identity"))
        assertTrue(TransportUtils.shouldForwardAcceptEncoding("gzip, custom-enc"))
    }

    @Test
    fun httpResultUsesByteContentEquality() {
        val a = HttpResult(200, byteArrayOf(1, 2, 3), "h3", 12L)
        val b = HttpResult(200, byteArrayOf(1, 2, 3), "h3", 12L)
        val c = HttpResult(200, byteArrayOf(1, 2, 4), "h3", 12L)

        assertEquals(a, b)
        assertEquals(a.hashCode(), b.hashCode())
        assertNotEquals(a, c)
    }
}
