package com.ktuber.mediaengine.upstream

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.potoken.PoTokenBundle
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class RangeChunkEngineRedTeamFixesTest {

    private fun verifyInterval(length: Long, coordinates: String? = null, advertised: Long = length) {
        val upstream = object : ChunkUpstream {
            override val responseHeaders = buildMap {
                if (coordinates != null) put("content-range", listOf(coordinates))
                if (advertised >= 0) put("Content-Length", listOf(advertised.toString()))
            }
            override val currentUrl: String? = null
            override fun open(spec: ChunkRequestSpec) = length
            override fun read(buffer: ByteArray, offset: Int, length: Int) = -1
            override fun close() = Unit
        }
        val engine = RangeChunkEngine(upstream, requestCounter = AtomicLong())
        val spec = ChunkRequestSpec("https://rr1.googlevideo.com/videoplayback?clen=32", 8, 8, 1, null, emptyMap())
        try {
            engine.open(spec)
            if (length == -1L) readAll(engine)
        } finally {
            engine.close()
        }
    }

    @Test fun knownClenShortResponseIsNotDefinitiveEof() {
        org.junit.Assert.assertThrows(java.io.EOFException::class.java) { verifyInterval(4) }
        org.junit.Assert.assertThrows(java.io.EOFException::class.java) { verifyInterval(-1) }
    }

    @Test fun knownClenZeroOriginResponseFails() {
        org.junit.Assert.assertThrows(java.io.EOFException::class.java) { verifyInterval(0) }
    }

    @Test fun wrongContentRangeStartIsRejected() {
        org.junit.Assert.assertThrows(IOException::class.java) { verifyInterval(8, "bytes 0-7/32") }
    }

    @Test fun wrongSameLengthResponseIsRejectedWhenCoordinatesAvailable() {
        verifyInterval(8, "bytes 8-15/32")
        for (header in listOf("bytes 9-16/32", "bytes 8-15/33", "bytes 8-14/32", "bytes 8-16/*", "broken")) {
            org.junit.Assert.assertThrows(IOException::class.java) { verifyInterval(8, header) }
        }
        org.junit.Assert.assertThrows(IOException::class.java) { verifyInterval(8, "bytes 8-15/32", 7) }
    }

    @Test fun redirectNotReusedAcrossNetworkEpochs() {
        var epoch = 1L
        val cache = RedirectUrlCache().apply { currentNetworkEpoch = { epoch } }
        cache.put("origin", "wifi")
        assertEquals("wifi", cache.get("origin"))
        epoch++
        assertEquals(null, cache.get("origin"))
        cache.put("origin", "cellular")
        cache.put("origin", "wifi", 1L)
        cache.remove("origin", "cellular", 1L)
        assertEquals("cellular", cache.get("origin"))
    }

    private fun makePattern(size: Int): ByteArray =
        ByteArray(size) { i -> ((i * 29 + 11) and 0xFF).toByte() }

    private fun readAll(engine: RangeChunkEngine): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        while (true) {
            val n = engine.read(buf, 0, buf.size)
            if (n == RangeChunkEngine.RESULT_END_OF_INPUT) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private class RedirectingFakeUpstream(
        private val backing: ByteArray,
        private val redirectHostForOriginal: String? = null,
        private val failOnHostAtCall: Pair<String, Int>? = null,
        private val secondRedirectHost: String? = null,
    ) : ChunkUpstream {
        val recordedUrls = ArrayList<String>()
        private var slice: ByteArray? = null
        private var cursor = 0
        private var activeUrl: String? = null
        private var redirectedOnce = false

        override fun open(spec: ChunkRequestSpec): Long {
            recordedUrls.add(spec.url)

            val failRule = failOnHostAtCall
            if (failRule != null && spec.url.contains(failRule.first) && recordedUrls.size == failRule.second) {
                throw IOException("Simulated 503 on redirected edge ${failRule.first}")
            }

            activeUrl = if (spec.url.contains("rr1-origin.googlevideo.com") && redirectHostForOriginal != null) {
                val targetHost = if (!redirectedOnce) {
                    redirectedOnce = true
                    redirectHostForOriginal
                } else {
                    secondRedirectHost ?: redirectHostForOriginal
                }
                spec.url.replace("rr1-origin.googlevideo.com", targetHost) + "&cms_redirect=yes"
            } else {
                spec.url
            }

            val rangeMatch = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(spec.url)!!
            val start = rangeMatch.groupValues[1].toLong().toInt()
            val endIncl = rangeMatch.groupValues[2].toLong().toInt()
            val clampedEnd = minOf(endIncl + 1, backing.size)
            slice = backing.copyOfRange(start, clampedEnd)
            cursor = 0
            return slice!!.size.toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val s = slice ?: return RangeChunkEngine.RESULT_END_OF_INPUT
            val rem = s.size - cursor
            if (rem <= 0) return RangeChunkEngine.RESULT_END_OF_INPUT
            val n = minOf(rem, length)
            System.arraycopy(s, cursor, buffer, offset, n)
            cursor += n
            return n
        }

        override val currentUrl: String? get() = activeUrl
        override val responseHeaders: Map<String, List<String>> get() = mapOf("Content-Type" to listOf("video/mp4"))

        override fun close() {
            slice = null
            cursor = 0
            activeUrl = null
        }
    }

    @Test
    fun boundedDashSegmentUpTo4MiBSendsSingleRangeRequestWithout256KiBSplit() {
        val total = 5 * 1024 * 1024
        val media = makePattern(total)
        val upstream = RedirectingFakeUpstream(media)
        val engine = RangeChunkEngine(
            upstream = upstream,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
        )
        val url = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&clen=$total"

        val segOffset = 700L
        val segLen = 1_536_000L
        assertEquals(
            segLen,
            engine.open(ChunkRequestSpec(url, segOffset, segLen, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap())),
        )
        val got1 = readAll(engine)
        engine.close()

        assertArrayEquals(media.copyOfRange(segOffset.toInt(), (segOffset + segLen).toInt()), got1)
        assertEquals("1.5 MiB DASH segment must be fetched in 1 single request", 1, upstream.recordedUrls.size)
        assertTrue(upstream.recordedUrls[0].contains("range=700-${segOffset + segLen - 1}&rn=1"))

        upstream.recordedUrls.clear()
        val exact4MiB = 4L * 1024L * 1024L
        assertEquals(
            exact4MiB,
            engine.open(ChunkRequestSpec(url, 0L, exact4MiB, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap())),
        )
        val got2 = readAll(engine)
        engine.close()

        assertArrayEquals(media.copyOfRange(0, exact4MiB.toInt()), got2)
        assertEquals("Exact 4 MiB DASH segment must be fetched in 1 single request", 1, upstream.recordedUrls.size)
        assertTrue(upstream.recordedUrls[0].contains("range=0-${exact4MiB - 1}&rn=2"))

        upstream.recordedUrls.clear()
        val over4MiB = exact4MiB + 1L
        assertEquals(
            over4MiB,
            engine.open(ChunkRequestSpec(url, 0L, over4MiB, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap())),
        )
        val got3 = readAll(engine)
        engine.close()

        assertArrayEquals(media.copyOfRange(0, over4MiB.toInt()), got3)
        assertEquals("Request > 4 MiB must ramp up 256 KiB -> 2 MiB -> remainder", 3, upstream.recordedUrls.size)
        assertTrue(upstream.recordedUrls[0].contains("range=0-262143"))
        assertTrue(upstream.recordedUrls[1].contains("range=262144-2359295"))
        assertTrue(upstream.recordedUrls[2].contains("range=2359296-4194304"))
    }

    @Test
    fun reuses302RedirectTargetWithinOpenSessionAndFallsBackToOriginalUrlOnError() {
        val media = makePattern(5 * 1024 * 1024)
        val upstream = RedirectingFakeUpstream(
            backing = media,
            redirectHostForOriginal = "rr5-edge.googlevideo.com",
            failOnHostAtCall = "rr5-edge.googlevideo.com" to 3,
            secondRedirectHost = "rr6-edge.googlevideo.com",
        )
        val engine = RangeChunkEngine(
            upstream = upstream,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
        )
        val originUrl = "https://rr1-origin.googlevideo.com/videoplayback?itag=248&clen=${media.size}"

        engine.open(ChunkRequestSpec(originUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        val received = readAll(engine)
        engine.close()

        assertArrayEquals(media, received)
        assertEquals(5, upstream.recordedUrls.size)
        assertTrue("Chunk 0 hits origin", upstream.recordedUrls[0].contains("rr1-origin.googlevideo.com"))
        assertTrue("Chunk 1 reuses 302 rr5-edge directly", upstream.recordedUrls[1].contains("rr5-edge.googlevideo.com"))
        assertTrue("Chunk 2 first attempts cached rr5-edge", upstream.recordedUrls[2].contains("rr5-edge.googlevideo.com"))
        assertTrue("Chunk 2 falls back to rr1-origin on error", upstream.recordedUrls[3].contains("rr1-origin.googlevideo.com"))
        assertTrue("Chunk 3 reuses new 302 rr6-edge directly", upstream.recordedUrls[4].contains("rr6-edge.googlevideo.com"))

        upstream.recordedUrls.clear()
        engine.open(ChunkRequestSpec(originUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertTrue(upstream.recordedUrls.single().contains("rr1-origin.googlevideo.com"))
    }

    @Test
    fun urlRewriterStripsEmptyPotParametersBeforeAppendingNewPot() {
        val baseWithEmptyPot = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&pot=&expire=1900000000"
        val rewrittenWithToken = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = baseWithEmptyPot,
            rangeStart = 0L,
            rangeEnd = 1023L,
            requestNumber = 1L,
            poToken = "MnValidPoToken1234567890",
        )
        assertFalse("Must never contain empty pot=", rewrittenWithToken.contains("pot=&"))
        assertEquals(1, Regex("""(?:[?&])pot=""").findAll(rewrittenWithToken).count())
        assertTrue(rewrittenWithToken.contains("pot=MnValidPoToken1234567890"))

        val rewrittenWithoutToken = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = baseWithEmptyPot,
            rangeStart = 0L,
            rangeEnd = 1023L,
            requestNumber = 2L,
            poToken = null,
        )
        assertFalse("Empty pot= should be stripped even when no token is appended", rewrittenWithoutToken.contains("pot="))

        val barePotUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&pot&expire=1900000000"
        val rewrittenBare = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = barePotUrl,
            rangeStart = 0L,
            rangeEnd = 1023L,
            requestNumber = 3L,
            poToken = "MnValidPoToken1234567890",
        )
        assertFalse(rewrittenBare.contains("&pot&"))
        assertEquals(1, Regex("""(?:[?&])pot=""").findAll(rewrittenBare).count())

        val emptyThenRealPot = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&pot=&pot=EXISTING_VALID_POT"
        val rewrittenExisting = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = emptyThenRealPot,
            rangeStart = 0L,
            rangeEnd = 1023L,
            requestNumber = 4L,
            poToken = "SHOULD_NOT_APPEND",
        )
        assertFalse(rewrittenExisting.contains("pot=&"))
        assertTrue(rewrittenExisting.contains("pot=EXISTING_VALID_POT"))
        assertFalse(rewrittenExisting.contains("SHOULD_NOT_APPEND"))
    }

    @Test
    fun rangeChunkEngineValidatesPoTokenBundleAndVisitorDataMatchingStrictly() {
        val media = makePattern(512 * 1024)
        var nowMs = 1_000_000L
        val vdAEncoded = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        val vdADecoded = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw=="
        val vdB = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
        val validPotA = "MnValidTokenForSessionA1234567890"
        val validPotB = "MnValidTokenForSessionB1234567890"

        var currentBundle: PoTokenBundle? = PoTokenBundle(
            visitorData = vdAEncoded,
            poToken = validPotA,
            fetchedAtMs = nowMs,
            expiresAtMs = nowMs + 60_000L,
            source = "webview_botguard",
        )

        val upstream = RedirectingFakeUpstream(media)
        val engine = RangeChunkEngine(
            upstream = upstream,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 256L * 1024L,
            poTokenBundleSupplier = { currentBundle },
            clockMs = { nowMs },
        )

        val matchingUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&vd=$vdADecoded&clen=${media.size}"
        engine.open(ChunkRequestSpec(matchingUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertTrue(upstream.recordedUrls.last().contains("pot=$validPotA"))

        val mismatchedUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&vd=$vdB&clen=${media.size}"
        engine.open(ChunkRequestSpec(mismatchedUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertFalse("Must NOT inject pot when URL vd= mismatches token visitorData", upstream.recordedUrls.last().contains("pot="))

        nowMs += 60_000L
        engine.open(ChunkRequestSpec(matchingUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertFalse("Must NOT inject expired PoTokenBundle", upstream.recordedUrls.last().contains("pot="))

        nowMs = 1_000_000L
        currentBundle = PoTokenBundle(vdAEncoded, "bad short", nowMs, nowMs + 60_000L, "test")
        engine.open(ChunkRequestSpec(matchingUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertFalse("Must NOT inject implausible poToken", upstream.recordedUrls.last().contains("pot="))

        currentBundle = PoTokenBundle(vdAEncoded, validPotA, nowMs, nowMs + 60_000L, "webview_botguard")
        val plainUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&clen=${media.size}"
        upstream.recordedUrls.clear()
        engine.open(ChunkRequestSpec(plainUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        val firstChunk = ByteArray(256 * 1024)
        var got = 0
        while (got < firstChunk.size) {
            got += engine.read(firstChunk, got, firstChunk.size - got)
        }
        assertTrue(upstream.recordedUrls[0].contains("pot=$validPotA"))

        currentBundle = PoTokenBundle(vdB, validPotB, nowMs, nowMs + 60_000L, "webview_botguard")
        readAll(engine)
        engine.close()
        assertEquals(2, upstream.recordedUrls.size)
        assertFalse("Chunk 1 must NOT inject rotated-session potB", upstream.recordedUrls[1].contains("pot="))
    }

    @Test
    fun media3FactoryAppliesSingleRequestDashOptimizationAndValidatesVisitorData() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val httpEngine = UnifiedHttpEngine(context)
        val poTokenProvider = PoTokenProvider(context, httpEngine)
        val vdA = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        val vdB = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
        val validPot = "MnMedia3ValidPoToken1234567890"
        poTokenProvider.seedTokenForTest(visitorData = vdA, poToken = validPot)

        val payload = makePattern(1_000_000)
        val openedUris = ArrayList<String>()
        val fakeUpstream = object : BaseDataSource(true), HttpDataSource {
            private var slice: ByteArray? = null
            private var cursor = 0
            private var uri: Uri? = null

            override fun open(dataSpec: DataSpec): Long {
                uri = dataSpec.uri
                openedUris.add(dataSpec.uri.toString())
                val m = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(dataSpec.uri.toString())!!
                val s = m.groupValues[1].toInt()
                val e = minOf(m.groupValues[2].toInt() + 1, payload.size)
                slice = payload.copyOfRange(s, e)
                cursor = 0
                return slice!!.size.toLong()
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                val sl = slice ?: return C.RESULT_END_OF_INPUT
                val rem = sl.size - cursor
                if (rem <= 0) return C.RESULT_END_OF_INPUT
                val n = minOf(rem, length)
                System.arraycopy(sl, cursor, buffer, offset, n)
                cursor += n
                return n
            }

            override fun getUri(): Uri? = uri
            override fun getResponseCode(): Int = 200
            override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            override fun setRequestProperty(name: String, value: String) = Unit
            override fun clearRequestProperty(name: String) = Unit
            override fun clearAllRequestProperties() = Unit
            override fun close() {
                slice = null
                cursor = 0
                uri = null
            }
        }
        val upstreamFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = fakeUpstream
            override fun setDefaultRequestProperties(p: MutableMap<String, String>) = this
        }

        try {
            val factory = YouTubeRangeDataSourceFactory(
                upstreamFactory = upstreamFactory,
                poTokenProvider = poTokenProvider,
                expectedVisitorData = vdA,
            )
            val ds = factory.createDataSource()
            ds.open(
                DataSpec.Builder()
                    .setUri(Uri.parse("https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&pot="))
                    .setPosition(0L)
                    .setLength(payload.size.toLong())
                    .build(),
            )
            val out = ByteArrayOutputStream()
            val buf = ByteArray(32 * 1024)
            while (true) {
                val n = ds.read(buf, 0, buf.size)
                if (n == C.RESULT_END_OF_INPUT) break
                out.write(buf, 0, n)
            }
            ds.close()

            assertArrayEquals(payload, out.toByteArray())
            assertEquals(1, openedUris.size)
            assertTrue(openedUris[0].contains("range=0-${payload.size - 1}"))
            assertTrue(openedUris[0].contains("pot=$validPot"))
            assertFalse(openedUris[0].contains("pot=&"))

            openedUris.clear()
            val mismatchedFactory = YouTubeRangeDataSourceFactory(
                upstreamFactory = upstreamFactory,
                poTokenProvider = poTokenProvider,
                expectedVisitorData = vdB,
            )
            val ds2 = mismatchedFactory.createDataSource()
            ds2.open(
                DataSpec.Builder()
                    .setUri(Uri.parse("https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248"))
                    .setPosition(0L)
                    .setLength(1024L)
                    .build(),
            )
            ds2.close()
            assertEquals(1, openedUris.size)
            assertFalse(openedUris[0].contains("pot="))

            openedUris.clear()
            val nonWebFactory = YouTubeRangeDataSourceFactory(
                upstreamFactory = upstreamFactory,
                poTokenProvider = poTokenProvider,
                expectedVisitorData = vdA,
                injectPoToken = false,
            )
            val ds3 = nonWebFactory.createDataSource()
            ds3.open(
                DataSpec.Builder()
                    .setUri(Uri.parse("https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248"))
                    .setPosition(0L)
                    .setLength(1024L)
                    .build(),
            )
            ds3.close()
            assertEquals(1, openedUris.size)
            assertFalse("Non-WEB client must not receive WebPO pot= parameter", openedUris[0].contains("pot="))
        } finally {
            poTokenProvider.release()
            httpEngine.close()
        }
    }

    @Test
    fun visitorDataNormalizationPreservesPlusAndNonGoogleVideoRedirectIsNeverCached() {
        assertTrue(
            YouTubeUrlRewriter.visitorDataMatches(
                "CgtA+B/C123%3D%3D",
                "CgtA+B/C123==",
            ),
        )
        assertTrue(
            YouTubeUrlRewriter.visitorDataMatches(
                "CgtA+B/C123%253D%253D",
                "CgtA+B/C123",
            ),
        )
        assertFalse(
            YouTubeUrlRewriter.visitorDataMatches(
                "CgtA+B/C123==",
                "CgtA B/C123==",
            ),
        )

        val media = makePattern(512 * 1024)
        val recorded = ArrayList<String>()
        val captiveRedirectUpstream = object : ChunkUpstream {
            private var slice: ByteArray? = null
            private var cursor = 0
            private var activeUrl: String? = null
            override fun open(spec: ChunkRequestSpec): Long {
                recorded.add(spec.url)
                activeUrl = "https://captive.example.com/portal?redirect=1"
                val m = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(spec.url)!!
                val s = m.groupValues[1].toInt()
                val e = minOf(m.groupValues[2].toInt() + 1, media.size)
                slice = media.copyOfRange(s, e)
                cursor = 0
                return slice!!.size.toLong()
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                val sl = slice ?: return RangeChunkEngine.RESULT_END_OF_INPUT
                val rem = sl.size - cursor
                if (rem <= 0) return RangeChunkEngine.RESULT_END_OF_INPUT
                val n = minOf(rem, length)
                System.arraycopy(sl, cursor, buffer, offset, n)
                cursor += n
                return n
            }
            override val currentUrl: String? get() = activeUrl
            override val responseHeaders: Map<String, List<String>> = emptyMap()
            override fun close() {
                slice = null
                cursor = 0
                activeUrl = null
            }
        }
        val engine = RangeChunkEngine(
            upstream = captiveRedirectUpstream,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 256L * 1024L,
        )
        val originUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&clen=${media.size}"
        engine.open(ChunkRequestSpec(originUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()

        assertEquals(2, recorded.size)
        assertTrue(recorded[0].contains("rr2---sn-42u-nbos.googlevideo.com"))
        assertTrue("Non-googlevideo redirect must NOT be reused on chunk 1", recorded[1].contains("rr2---sn-42u-nbos.googlevideo.com"))
    }

    @Test
    fun redirectedSessionStripsEchoedPotSoRefreshedOrExpiredTokensUpdateCleanly() {
        val media = makePattern(768 * 1024)
        var nowMs = 1_000_000L
        val vdA = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        val potA1 = "MnFirstTokenForSessionA1234567890"
        val potA2 = "MnRefreshedTokenSessionA1234567890"
        var currentBundle: PoTokenBundle? = PoTokenBundle(vdA, potA1, nowMs, nowMs + 60_000L, "webview_botguard")

        val upstream = RedirectingFakeUpstream(
            backing = media,
            redirectHostForOriginal = "rr5-edge.googlevideo.com",
        )
        val engine = RangeChunkEngine(
            upstream = upstream,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 256L * 1024L,
            poTokenBundleSupplier = { currentBundle },
            clockMs = { nowMs },
        )

        val originUrl = "https://rr1-origin.googlevideo.com/videoplayback?itag=248&clen=${media.size}"
        engine.open(ChunkRequestSpec(originUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))

        fun readExact(count: Int): ByteArray {
            val out = ByteArray(count)
            var got = 0
            while (got < count) {
                val n = engine.read(out, got, count - got)
                assertTrue(n > 0)
                got += n
            }
            return out
        }

        val c0 = readExact(256 * 1024)
        assertTrue(upstream.recordedUrls[0].contains("rr1-origin.googlevideo.com"))
        assertTrue(upstream.recordedUrls[0].contains("pot=$potA1"))

        currentBundle = PoTokenBundle(vdA, potA2, nowMs, nowMs + 60_000L, "webview_botguard")
        val c1 = readExact(256 * 1024)
        assertTrue(upstream.recordedUrls[1].contains("rr5-edge.googlevideo.com"))
        assertTrue("Refreshed token potA2 must replace echoed potA1", upstream.recordedUrls[1].contains("pot=$potA2"))
        assertFalse("Stale echoed potA1 must not remain", upstream.recordedUrls[1].contains(potA1))

        nowMs += 60_000L
        val c2 = readExact(256 * 1024)
        engine.close()

        assertTrue(upstream.recordedUrls[2].contains("rr5-edge.googlevideo.com"))
        assertFalse("Expired pot must NOT leak from cached 302 URL", upstream.recordedUrls[2].contains("pot="))
        assertArrayEquals(media, c0 + c1 + c2)

        upstream.recordedUrls.clear()
        val serverPotUrl = "https://rr1-origin.googlevideo.com/videoplayback?itag=248&pot=SERVER_SIGNED_POT&clen=${media.size}"
        engine.open(ChunkRequestSpec(serverPotUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertEquals(3, upstream.recordedUrls.size)
        assertTrue(upstream.recordedUrls[1].contains("rr5-edge.googlevideo.com"))
        assertTrue(upstream.recordedUrls[1].contains("pot=SERVER_SIGNED_POT"))
    }

    @Test
    fun redirectedEdgeReturning416OrZeroLengthOnKnownClenFallsBackToOrigin() {
        val media = makePattern(512 * 1024)
        val originUrl = "https://rr1-origin.googlevideo.com/videoplayback?itag=248&clen=${media.size}"

        val recorded416 = ArrayList<String>()
        val upstream416 = object : ChunkUpstream {
            private var slice: ByteArray? = null
            private var cursor = 0
            private var activeUrl: String? = null
            override fun open(spec: ChunkRequestSpec): Long {
                recorded416.add(spec.url)
                if (spec.url.contains("rr5-edge.googlevideo.com")) {
                    throw RangeSatisfiabilityException("Stale edge 416")
                }
                activeUrl = if (recorded416.size == 1) {
                    spec.url.replace("rr1-origin.googlevideo.com", "rr5-edge.googlevideo.com")
                } else {
                    spec.url
                }
                val m = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(spec.url)!!
                val s = m.groupValues[1].toInt()
                val e = minOf(m.groupValues[2].toInt() + 1, media.size)
                slice = media.copyOfRange(s, e)
                cursor = 0
                return slice!!.size.toLong()
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                val sl = slice ?: return RangeChunkEngine.RESULT_END_OF_INPUT
                val rem = sl.size - cursor
                if (rem <= 0) return RangeChunkEngine.RESULT_END_OF_INPUT
                val n = minOf(rem, length)
                System.arraycopy(sl, cursor, buffer, offset, n)
                cursor += n
                return n
            }
            override val currentUrl: String? get() = activeUrl
            override val responseHeaders: Map<String, List<String>> = emptyMap()
            override fun close() { slice = null; cursor = 0; activeUrl = null }
        }
        val engine416 = RangeChunkEngine(
            upstream = upstream416,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 256L * 1024L,
        )
        engine416.open(ChunkRequestSpec(originUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        assertArrayEquals(media, readAll(engine416))
        engine416.close()
        assertEquals(3, recorded416.size)
        assertTrue(recorded416[1].contains("rr5-edge.googlevideo.com"))
        assertTrue(recorded416[2].contains("rr1-origin.googlevideo.com"))

        val recordedZero = ArrayList<String>()
        val upstreamZero = object : ChunkUpstream {
            private var slice: ByteArray? = null
            private var cursor = 0
            private var activeUrl: String? = null
            override fun open(spec: ChunkRequestSpec): Long {
                recordedZero.add(spec.url)
                if (spec.url.contains("rr5-edge.googlevideo.com")) {
                    activeUrl = spec.url
                    slice = ByteArray(0)
                    cursor = 0
                    return 0L
                }
                activeUrl = if (recordedZero.size == 1) {
                    spec.url.replace("rr1-origin.googlevideo.com", "rr5-edge.googlevideo.com")
                } else {
                    spec.url
                }
                val m = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(spec.url)!!
                val s = m.groupValues[1].toInt()
                val e = minOf(m.groupValues[2].toInt() + 1, media.size)
                slice = media.copyOfRange(s, e)
                cursor = 0
                return slice!!.size.toLong()
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                val sl = slice ?: return RangeChunkEngine.RESULT_END_OF_INPUT
                val rem = sl.size - cursor
                if (rem <= 0) return RangeChunkEngine.RESULT_END_OF_INPUT
                val n = minOf(rem, length)
                System.arraycopy(sl, cursor, buffer, offset, n)
                cursor += n
                return n
            }
            override val currentUrl: String? get() = activeUrl
            override val responseHeaders: Map<String, List<String>> = emptyMap()
            override fun close() { slice = null; cursor = 0; activeUrl = null }
        }
        val engineZero = RangeChunkEngine(
            upstream = upstreamZero,
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 256L * 1024L,
        )
        engineZero.open(ChunkRequestSpec(originUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        assertArrayEquals(media, readAll(engineZero))
        engineZero.close()
        assertEquals(3, recordedZero.size)
        assertTrue(recordedZero[1].contains("rr5-edge.googlevideo.com"))
        assertTrue(recordedZero[2].contains("rr1-origin.googlevideo.com"))
    }

    @Test
    fun urlRewriterBoundaryCasesDuplicateEmptyVdHeaderConflictAndClosedDataSourceUri() {
        val firstEmptyPot = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = "https://rr2.googlevideo.com/videoplayback?pot=&itag=248&depot=keep&hotspot=&orange=1&urn=2#frag",
            rangeStart = 0L,
            rangeEnd = 511L,
            requestNumber = 1L,
            poToken = "MnBoundaryValidToken12345678",
        )
        assertFalse("Must never produce ?&", firstEmptyPot.contains("?&"))
        assertTrue(firstEmptyPot.contains("?itag=248&depot=keep&hotspot=&orange=1&urn=2&range=0-511&rn=1&pot=MnBoundaryValidToken12345678#frag"))

        val onlyEmptyPot = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = "https://rr2.googlevideo.com/videoplayback?pot=%20",
            rangeStart = 0L,
            rangeEnd = 511L,
            requestNumber = 2L,
            poToken = "MnBoundaryValidToken12345678",
        )
        assertEquals(
            "https://rr2.googlevideo.com/videoplayback?range=0-511&rn=2&pot=MnBoundaryValidToken12345678",
            onlyEmptyPot,
        )

        val vdA = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        val vdB = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
        val dupVdUrl = "https://rr2.googlevideo.com/videoplayback?itag=248&vd=&vd=$vdB&clen=1024"
        assertEquals(vdB, YouTubeUrlRewriter.extractVisitorData(dupVdUrl))

        val media = makePattern(1024)
        val upstream = RedirectingFakeUpstream(media)
        val bundleA = PoTokenBundle(vdA, "MnValidTokenSessionA1234567890", 1_000L, 60_000L, "webview_botguard")
        val engine = RangeChunkEngine(
            upstream = upstream,
            requestCounter = AtomicLong(0L),
            poTokenBundleSupplier = { bundleA },
            expectedVisitorData = vdA,
            clockMs = { 2_000L },
        )
        engine.open(ChunkRequestSpec(dupVdUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()
        assertFalse("Duplicate empty vd= must not bypass mismatched vdB check", upstream.recordedUrls.last().contains("pot="))

        upstream.recordedUrls.clear()
        val plainUrl = "https://rr2.googlevideo.com/videoplayback?itag=248&clen=1024"
        engine.open(
            ChunkRequestSpec(
                url = plainUrl,
                position = 0L,
                length = 1024L,
                httpMethod = RangeChunkEngine.HTTP_METHOD_GET,
                httpBody = null,
                headers = mapOf("X-Goog-Visitor-Id" to vdB),
            ),
        )
        readAll(engine)
        engine.close()
        assertFalse("Conflicting X-Goog-Visitor-Id header must block pot injection", upstream.recordedUrls.last().contains("pot="))

        val context = ApplicationProvider.getApplicationContext<Context>()
        val httpEngine = UnifiedHttpEngine(context)
        val poProvider = PoTokenProvider(context, httpEngine)
        val stickyUriUpstream = object : BaseDataSource(true), HttpDataSource {
            private var lastUri: Uri? = null
            override fun open(dataSpec: DataSpec): Long {
                lastUri = dataSpec.uri
                return 1024L
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
            override fun getUri(): Uri? = lastUri
            override fun getResponseCode(): Int = 200
            override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            override fun setRequestProperty(name: String, value: String) = Unit
            override fun clearRequestProperty(name: String) = Unit
            override fun clearAllRequestProperties() = Unit
            override fun close() = Unit
        }
        try {
            val ds = YouTubeRangeDataSource(
                upstream = stickyUriUpstream,
                poTokenProvider = poProvider,
                requestCounter = AtomicLong(0L),
                initialChunkBytes = 256L * 1024L,
                subsequentChunkBytes = 2L * 1024L * 1024L,
                usePostBody = false,
            )
            ds.open(DataSpec.Builder().setUri(Uri.parse(plainUrl)).setPosition(0L).setLength(1024L).build())
            ds.close()
            assertEquals("Closed YouTubeRangeDataSource.getUri() must be null", null, ds.uri)
        } finally {
            poProvider.release()
            httpEngine.close()
        }
    }

    private class StatefulPassthroughUpstream(
        private val openBehavior: (callIndex: Int, spec: ChunkRequestSpec) -> Long,
        private val closeFailure: IOException? = null,
        private val body: ByteArray = "#EXTM3U\n".toByteArray(),
    ) : ChunkUpstream {
        var openCalls = 0
        var closeCalls = 0
        private var stickyException: Throwable? = null
        private var cursor = 0
        private var activeUrl: String? = null

        override fun open(spec: ChunkRequestSpec): Long {
            stickyException?.let { throw IOException("Sticky failure because upstream.close() was never called", it) }
            openCalls++
            return try {
                val len = openBehavior(openCalls, spec)
                activeUrl = spec.url
                cursor = 0
                len
            } catch (t: Throwable) {
                stickyException = t
                throw t
            }
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val rem = body.size - cursor
            if (rem <= 0) return RangeChunkEngine.RESULT_END_OF_INPUT
            val n = minOf(rem, length)
            System.arraycopy(body, cursor, buffer, offset, n)
            cursor += n
            return n
        }

        override val currentUrl: String? get() = activeUrl
        override val responseHeaders: Map<String, List<String>>
            get() = if (activeUrl != null) mapOf("Content-Type" to listOf("application/vnd.apple.mpegurl")) else emptyMap()

        override fun close() {
            closeCalls++
            stickyException = null
            activeUrl = null
            cursor = 0
            closeFailure?.let { throw it }
        }
    }

    @Test
    fun failedPassthroughOpenClosesUpstreamExactlyOnce() {
        val primaryError = IOException("Transient HLS playlist timeout")
        val upstream = StatefulPassthroughUpstream(
            openBehavior = { _, _ -> throw primaryError },
        )
        val engine = RangeChunkEngine(upstream = upstream, requestCounter = AtomicLong(0L))
        val hlsUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8"

        val thrown = try {
            engine.open(ChunkRequestSpec(hlsUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
            null
        } catch (e: IOException) {
            e
        }

        assertEquals(primaryError, thrown)
        assertEquals("Failed passthrough open must immediately close underlying HTTP source", 1, upstream.closeCalls)
        assertEquals(null, engine.currentUrl)
        assertTrue(engine.responseHeaders.isEmpty())
    }

    @Test
    fun failedPassthroughOpenCanRetrySameStatefulDataSource() {
        val playlist = "#EXTM3U\n#EXT-X-VERSION:3\n".toByteArray()
        val upstream = StatefulPassthroughUpstream(
            openBehavior = { call, _ ->
                if (call == 1) throw IOException("Transient 503 on HLS playlist")
                playlist.size.toLong()
            },
            body = playlist,
        )
        val engine = RangeChunkEngine(upstream = upstream, requestCounter = AtomicLong(0L))
        val hlsUrl = "https://manifest.googlevideo.com/api/manifest/hls_playlist/index.m3u8"

        try {
            engine.open(ChunkRequestSpec(hlsUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
            throw AssertionError("Expected first open to fail")
        } catch (_: IOException) {
        }
        engine.close()

        val len = engine.open(ChunkRequestSpec(hlsUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        assertEquals(playlist.size.toLong(), len)
        assertArrayEquals(playlist, readAll(engine))
        engine.close()

        assertEquals(2, upstream.openCalls)
        assertEquals("One close for failed open + one close for successful retry (no double-close)", 2, upstream.closeCalls)
    }

    @Test
    fun failedOpenPreservesOriginalExceptionWhenCloseFails() {
        val primaryError = IOException("Primary HTTP 502 error")
        val cleanupError = IOException("Secondary close failure")
        val upstream = StatefulPassthroughUpstream(
            openBehavior = { _, _ -> throw primaryError },
            closeFailure = cleanupError,
        )
        val engine = RangeChunkEngine(upstream = upstream, requestCounter = AtomicLong(0L))
        val hlsUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8"

        val thrown = try {
            engine.open(ChunkRequestSpec(hlsUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
            null
        } catch (e: IOException) {
            e
        }

        assertEquals("Primary open exception must be preserved", primaryError, thrown)
        assertTrue(
            "Secondary close exception must be attached as suppressed",
            thrown!!.suppressed.contains(cleanupError),
        )
        assertEquals(1, upstream.closeCalls)
    }

    @Test
    fun failedOpenFollowedByCallerCloseIsIdempotent() {
        val upstream = StatefulPassthroughUpstream(
            openBehavior = { _, _ -> throw IOException("Network reset") },
        )
        val engine = RangeChunkEngine(upstream = upstream, requestCounter = AtomicLong(0L))
        val mpdUrl = "https://manifest.googlevideo.com/api/manifest/dash/live.mpd"

        try {
            engine.open(ChunkRequestSpec(mpdUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
            throw AssertionError("Expected open to fail")
        } catch (_: IOException) {
        }

        engine.close()
        engine.close()
        assertEquals("Caller close() after failed open must not double-close upstream", 1, upstream.closeCalls)
    }

    @Test
    fun cancelledPassthroughOpenReleasesUnderlyingRequest() {
        val cancellation = java.util.concurrent.CancellationException("Load canceled mid-open")
        val upstream = StatefulPassthroughUpstream(
            openBehavior = { _, _ -> throw cancellation },
        )
        val engine = RangeChunkEngine(upstream = upstream, requestCounter = AtomicLong(0L))
        val hlsUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8"

        val thrown = try {
            engine.open(ChunkRequestSpec(hlsUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
            null
        } catch (e: java.util.concurrent.CancellationException) {
            e
        }

        assertEquals(cancellation, thrown)
        assertEquals("Cancelled passthrough open must release underlying request", 1, upstream.closeCalls)
    }
}
