package com.ktuber.mediaengine.upstream

import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class YouTubeRangeDataSourceTest {

    private class FakeChunkUpstream(
        private val backingData: ByteArray,
        private val return416PastEnd: Boolean = true,
    ) : ChunkUpstream {
        val recordedRequests = ArrayList<ChunkRequestSpec>()
        var openCount = 0
        var closeCount = 0

        private var activeSlice: ByteArray? = null
        private var cursor = 0
        private var lastUrl: String? = null

        override fun open(spec: ChunkRequestSpec): Long {
            recordedRequests.add(spec)
            openCount++
            lastUrl = spec.url

            val rangeParam = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(spec.url)
            if (rangeParam == null) {
                // Passthrough request (e.g. HLS manifest or SABR).
                val start = spec.position.toInt().coerceAtMost(backingData.size)
                val end = if (spec.length == RangeChunkEngine.LENGTH_UNSET) {
                    backingData.size
                } else {
                    (start + spec.length.toInt()).coerceAtMost(backingData.size)
                }
                activeSlice = backingData.copyOfRange(start, end)
                cursor = 0
                return activeSlice!!.size.toLong()
            }

            val start = rangeParam.groupValues[1].toLong()
            val endInclusive = rangeParam.groupValues[2].toLong()
            if (start >= backingData.size.toLong()) {
                if (return416PastEnd) {
                    throw RangeSatisfiabilityException("HTTP 416 for $start-$endInclusive")
                }
                activeSlice = ByteArray(0)
                cursor = 0
                return 0L
            }

            val clampedEndExclusive = minOf(endInclusive + 1L, backingData.size.toLong()).toInt()
            activeSlice = backingData.copyOfRange(start.toInt(), clampedEndExclusive)
            cursor = 0
            return activeSlice!!.size.toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val slice = activeSlice ?: return RangeChunkEngine.RESULT_END_OF_INPUT
            val remaining = slice.size - cursor
            if (remaining <= 0) return RangeChunkEngine.RESULT_END_OF_INPUT
            val toCopy = minOf(remaining, length)
            System.arraycopy(slice, cursor, buffer, offset, toCopy)
            cursor += toCopy
            return toCopy
        }

        override val currentUrl: String? get() = lastUrl
        override val responseHeaders: Map<String, List<String>> get() = mapOf("Content-Type" to listOf("video/mp4"))

        override fun close() {
            closeCount++
            activeSlice = null
            cursor = 0
        }
    }

    private fun makePatternBytes(size: Int): ByteArray {
        return ByteArray(size) { idx -> ((idx * 31 + 17) and 0xFF).toByte() }
    }

    private fun readAll(engine: RangeChunkEngine, readBufferSize: Int = 64 * 1024): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(readBufferSize)
        while (true) {
            val n = engine.read(buf, 0, buf.size)
            if (n == RangeChunkEngine.RESULT_END_OF_INPUT) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    @Test
    fun urlRewriterPreservesSignedParamsReplacesRangeRnAndInjectsPotOnce() {
        val signedUrl =
            "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=1750020000&sparams=expire%2Cei%2Cip&range=0-99999999&rn=99&sig=AbC%2F123%3D"

        assertTrue(YouTubeUrlRewriter.isGoogleVideoPlaybackUrl(signedUrl))
        assertFalse(YouTubeUrlRewriter.isGoogleVideoPlaybackUrl("https://manifest.googlevideo.com/api/manifest/hls_variant/index.m3u8"))
        assertFalse(YouTubeUrlRewriter.isGoogleVideoPlaybackUrl("https://www.youtube.com/videoplayback?itag=18"))

        val rewritten = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = signedUrl,
            rangeStart = 0L,
            rangeEnd = 262_143L,
            requestNumber = 1L,
            poToken = "MnToken+Value/Test==",
        )

        // Signed parameters must stay byte-for-byte identical.
        assertTrue(rewritten.contains("sparams=expire%2Cei%2Cip"))
        assertTrue(rewritten.contains("sig=AbC%2F123%3D"))
        // Old range/rn must be replaced cleanly.
        assertFalse(rewritten.contains("range=0-99999999"))
        assertFalse(rewritten.contains("rn=99"))
        assertTrue(rewritten.contains("range=0-262143"))
        assertTrue(rewritten.contains("rn=1"))
        assertTrue(rewritten.contains("pot=MnToken%2BValue%2FTest%3D%3D"))

        // If URL already contains pot=, it must NOT be duplicated.
        val withExistingPot = "$signedUrl&pot=EXISTING_POT"
        val rewrittenExisting = YouTubeUrlRewriter.rewritePlaybackUrl(
            url = withExistingPot,
            rangeStart = 262_144L,
            rangeEnd = 524_287L,
            requestNumber = 2L,
            poToken = "NEW_POT_SHOULD_NOT_APPEND",
        )
        assertTrue(rewrittenExisting.contains("pot=EXISTING_POT"))
        assertFalse(rewrittenExisting.contains("NEW_POT_SHOULD_NOT_APPEND"))
    }

    @Test
    fun openEndedStreamSplitsInto256KbThen2MbChunksWithZeroRangeHeadersAndExactBytes() {
        val totalSize = 5 * 1024 * 1024 + 512 * 1024 // 5.5 MiB
        val media = makePatternBytes(totalSize)
        val upstream = FakeChunkUpstream(media)
        val rnCounter = AtomicLong(0L)
        val engine = RangeChunkEngine(
            upstream = upstream,
            poTokenSupplier = { "GVS_POT_TOKEN_ABC" },
            requestCounter = rnCounter,
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
            usePostBody = false,
        )

        val url = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&clen=$totalSize"
        val returnedLen = engine.open(
            ChunkRequestSpec(
                url = url,
                position = 0L,
                length = RangeChunkEngine.LENGTH_UNSET,
                httpMethod = RangeChunkEngine.HTTP_METHOD_GET,
                httpBody = null,
                headers = mapOf("Range" to "bytes=0-", "X-Test" to "1"),
            ),
        )
        assertEquals(totalSize.toLong(), returnedLen)

        // Read zero-length edge case returns 0 immediately.
        assertEquals(0, engine.read(ByteArray(16), 0, 0))

        val received = readAll(engine, readBufferSize = 37_000)
        engine.close()

        assertArrayEquals(media, received)

        // Expected chunks:
        // #1: 0 .. 262143 (256 KiB)
        // #2: 262144 .. 2359295 (2 MiB)
        // #3: 2359296 .. 4456447 (2 MiB)
        // #4: 4456448 .. 5767167 (1.25 MiB remainder; clen prevents extra 416 request!)
        assertEquals(4, upstream.recordedRequests.size)
        val expectedRanges = listOf(
            "range=0-262143&rn=1&pot=GVS_POT_TOKEN_ABC",
            "range=262144-2359295&rn=2&pot=GVS_POT_TOKEN_ABC",
            "range=2359296-4456447&rn=3&pot=GVS_POT_TOKEN_ABC",
            "range=4456448-5767167&rn=4&pot=GVS_POT_TOKEN_ABC",
        )
        upstream.recordedRequests.forEachIndexed { idx, req ->
            assertTrue("Chunk #$idx URL=${req.url}", req.url.endsWith(expectedRanges[idx]))
            assertEquals(0L, req.position)
            assertEquals(RangeChunkEngine.LENGTH_UNSET, req.length)
            assertFalse("Must never forward HTTP Range header", req.headers.keys.any { it.equals("Range", true) })
            assertEquals("1", req.headers["X-Test"])
            assertEquals(RangeChunkEngine.HTTP_METHOD_GET, req.httpMethod)
            assertNull(req.httpBody)
        }
    }

    @Test
    fun seekAtArbitraryOffsetAndReopenResetsInitialChunkAndPreservesExactSlice() {
        val media = makePatternBytes(3 * 1024 * 1024)
        val upstream = FakeChunkUpstream(media)
        val rnCounter = AtomicLong(0L)
        val engine = RangeChunkEngine(
            upstream = upstream,
            poTokenSupplier = { null },
            requestCounter = rnCounter,
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 1024L * 1024L,
            usePostBody = false,
        )

        val url = "https://rr5---sn-42u-nbos.googlevideo.com/videoplayback?itag=399&clen=${media.size}"

        // 1. Seek to 1_500_000 open-ended.
        val seekOffset = 1_500_000L
        val len1 = engine.open(
            ChunkRequestSpec(
                url = url,
                position = seekOffset,
                length = RangeChunkEngine.LENGTH_UNSET,
                httpMethod = RangeChunkEngine.HTTP_METHOD_GET,
                httpBody = null,
                headers = emptyMap(),
            ),
        )
        assertEquals(media.size - seekOffset, len1)
        val tail = readAll(engine)
        engine.close()

        assertArrayEquals(media.copyOfRange(seekOffset.toInt(), media.size), tail)
        assertTrue(upstream.recordedRequests[0].url.contains("range=1500000-1762143&rn=1"))
        assertFalse(upstream.recordedRequests[0].url.contains("pot="))

        // 2. Bounded DASH initRange read after close: resets chunkIndex=0 while rn continues incrementing.
        val prevCount = upstream.recordedRequests.size
        val initLen = engine.open(
            ChunkRequestSpec(
                url = url,
                position = 0L,
                length = 741L,
                httpMethod = RangeChunkEngine.HTTP_METHOD_GET,
                httpBody = null,
                headers = emptyMap(),
            ),
        )
        assertEquals(741L, initLen)
        val initBytes = readAll(engine)
        engine.close()

        assertArrayEquals(media.copyOfRange(0, 741), initBytes)
        assertEquals(prevCount + 1, upstream.recordedRequests.size)
        val initReq = upstream.recordedRequests.last()
        assertTrue(initReq.url.contains("range=0-740&rn=${prevCount + 1}"))
    }

    @Test
    fun unknownClenHandlesBothMidChunkShortReadAndExactBoundary416Eof() {
        // Case A: 300 KiB without clen -> chunk 0 = 256 KiB (full), chunk 1 = 44 KiB (short read EOF).
        val mediaShort = makePatternBytes(300 * 1024)
        val upstreamShort = FakeChunkUpstream(mediaShort, return416PastEnd = true)
        val engineShort = RangeChunkEngine(
            upstream = upstreamShort,
            poTokenSupplier = { null },
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
        )
        val urlNoClen = "https://rr1---sn-42u-nbos.googlevideo.com/videoplayback?itag=251"
        assertEquals(
            RangeChunkEngine.LENGTH_UNSET,
            engineShort.open(ChunkRequestSpec(urlNoClen, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap())),
        )
        assertArrayEquals(mediaShort, readAll(engineShort))
        engineShort.close()
        assertEquals(2, upstreamShort.recordedRequests.size)

        // Case B: Exact 256 KiB without clen -> chunk 0 = 256 KiB (full), chunk 1 triggers HTTP 416 -> clean EOF!
        val mediaExact = makePatternBytes(256 * 1024)
        val upstreamExact = FakeChunkUpstream(mediaExact, return416PastEnd = true)
        val engineExact = RangeChunkEngine(
            upstream = upstreamExact,
            poTokenSupplier = { null },
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
        )
        engineExact.open(ChunkRequestSpec(urlNoClen, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        assertArrayEquals(mediaExact, readAll(engineExact))
        engineExact.close()
        assertEquals(2, upstreamExact.recordedRequests.size)
    }

    @Test
    fun postBodyModeAndOversizedChunkClampingAndNonPlaybackPassthrough() {
        val media = makePatternBytes(512 * 1024)
        val upstream = FakeChunkUpstream(media)

        // Requesting 16 MiB chunks must be clamped strictly below GGC's 10 MiB cliff (8 MiB max).
        val engine = RangeChunkEngine(
            upstream = upstream,
            poTokenSupplier = { "POT_123" },
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 16L * 1024L * 1024L,
            usePostBody = true,
        )
        assertEquals(RangeChunkEngine.MAX_SAFE_CHUNK_BYTES, engine.effectiveSubsequentChunkBytes)

        val playbackUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&clen=${media.size}"
        engine.open(ChunkRequestSpec(playbackUrl, 0L, 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()

        val postReq = upstream.recordedRequests.single()
        assertEquals(RangeChunkEngine.HTTP_METHOD_POST, postReq.httpMethod)
        assertArrayEquals(byteArrayOf(120, 0), postReq.httpBody)
        assertEquals("application/octet-stream", postReq.headers["Content-Type"])

        // HLS manifest and SABR URLs must pass through untouched.
        val hlsUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc/index.m3u8"
        engine.open(ChunkRequestSpec(hlsUrl, 0L, 128L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()))
        readAll(engine)
        engine.close()

        val hlsReq = upstream.recordedRequests.last()
        assertEquals(hlsUrl, hlsReq.url)
        assertEquals(RangeChunkEngine.HTTP_METHOD_GET, hlsReq.httpMethod)
        assertNull(hlsReq.httpBody)

        val sabrUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?sabr=1&expire=1750020000"
        val sabrBody = byteArrayOf(1, 2, 3, 4)
        engine.open(ChunkRequestSpec(sabrUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_POST, sabrBody, emptyMap()))
        readAll(engine)
        engine.close()

        val sabrReq = upstream.recordedRequests.last()
        assertEquals(sabrUrl, sabrReq.url)
        assertEquals(RangeChunkEngine.HTTP_METHOD_POST, sabrReq.httpMethod)
        assertArrayEquals(sabrBody, sabrReq.httpBody)
    }

    @Test
    fun clampsOversizedSpecLengthToClenAndHandlesPositionPastClenAndOverflow() {
        val totalSize = 100 * 1024 // 100 KiB
        val media = makePatternBytes(totalSize)
        val upstream = FakeChunkUpstream(media)
        val engine = RangeChunkEngine(
            upstream = upstream,
            poTokenSupplier = { null },
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
        )
        val url = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=140&clen=$totalSize"

        // Request 256 KiB from a 100 KiB file -> must clamp to 100 KiB and send range=0-102399.
        val returned = engine.open(
            ChunkRequestSpec(url, 0L, 256L * 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()),
        )
        assertEquals(totalSize.toLong(), returned)
        assertArrayEquals(media, readAll(engine))
        engine.close()
        assertEquals(1, upstream.recordedRequests.size)
        assertTrue(upstream.recordedRequests[0].url.contains("range=0-${totalSize - 1}&rn=1"))

        // Position at clen -> 0 bytes, zero upstream requests.
        val atEnd = engine.open(
            ChunkRequestSpec(url, totalSize.toLong(), 1024L, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()),
        )
        assertEquals(0L, atEnd)
        assertEquals(RangeChunkEngine.RESULT_END_OF_INPUT, engine.read(ByteArray(16), 0, 16))
        engine.close()
        assertEquals(1, upstream.recordedRequests.size)

        // Position + length signed Long overflow -> clamps safely to clen instead of wrapping negative.
        val overflow = engine.open(
            ChunkRequestSpec(url, 1000L, Long.MAX_VALUE, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()),
        )
        assertEquals(totalSize - 1000L, overflow)
        assertArrayEquals(media.copyOfRange(1000, totalSize), readAll(engine))
        engine.close()
    }

    @Test
    fun shortFirstChunkWithoutClenReturnsExactLengthAndSkips416Probe() {
        val totalSize = 80 * 1024 // 80 KiB (< 256 KiB initial chunk)
        val media = makePatternBytes(totalSize)
        val upstream = FakeChunkUpstream(media, return416PastEnd = true)
        val engine = RangeChunkEngine(
            upstream = upstream,
            poTokenSupplier = { null },
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
        )
        val urlNoClen = "https://rr1---sn-42u-nbos.googlevideo.com/videoplayback?itag=251"
        val openedLen = engine.open(
            ChunkRequestSpec(urlNoClen, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()),
        )
        // Server returned Content-Length=81920 < 262144 -> open() returns exact 81920 and avoids chunk #2 416!
        assertEquals(totalSize.toLong(), openedLen)
        assertArrayEquals(media, readAll(engine))
        engine.close()
        assertEquals(1, upstream.recordedRequests.size)
    }

    @Test
    fun prematureMidChunkTruncationThrowsEofExceptionAndHeadersSurviveChunkBoundary() {
        // Part 1: Premature connection drop mid-chunk (promises 256 KiB, cuts off after 10 KiB).
        val truncatingUpstream = object : ChunkUpstream {
            private var served = 0
            override fun open(spec: ChunkRequestSpec): Long {
                served = 0
                return 256L * 1024L
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                if (served >= 10_240) return RangeChunkEngine.RESULT_END_OF_INPUT
                val n = minOf(length, 10_240 - served)
                served += n
                return n
            }
            override val currentUrl: String? = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248"
            override val responseHeaders: Map<String, List<String>> = mapOf("Content-Type" to listOf("video/webm"))
            override fun close() = Unit
        }
        val truncEngine = RangeChunkEngine(
            upstream = truncatingUpstream,
            poTokenSupplier = { null },
            requestCounter = AtomicLong(0L),
        )
        truncEngine.open(
            ChunkRequestSpec(
                "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248",
                0L,
                RangeChunkEngine.LENGTH_UNSET,
                RangeChunkEngine.HTTP_METHOD_GET,
                null,
                emptyMap(),
            ),
        )
        var gotEof = false
        try {
            readAll(truncEngine, readBufferSize = 8192)
        } catch (_: EOFException) {
            gotEof = true
        } finally {
            truncEngine.close()
        }
        assertTrue("Expected EOFException on premature mid-chunk truncation", gotEof)

        // Part 2: Response headers remain available at exact chunk boundary after chunk 0 closes lazily,
        // and URLs with unescaped query characters (e.g. brackets/pipes) still classify as playback URLs.
        val exoticUrl = "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&clen=524288&extra=a|b[1]"
        assertTrue(YouTubeUrlRewriter.isGoogleVideoPlaybackUrl(exoticUrl))
        assertEquals("rr2---sn-42u-nbos.googlevideo.com", YouTubeUrlRewriter.extractGoogleVideoHost(exoticUrl))

        val media = makePatternBytes(512 * 1024)
        var upstreamOpen = false
        val headerClearingUpstream = object : ChunkUpstream {
            private val delegate = FakeChunkUpstream(media)
            override fun open(spec: ChunkRequestSpec): Long {
                upstreamOpen = true
                return delegate.open(spec)
            }
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int = delegate.read(buffer, offset, length)
            override val currentUrl: String? get() = if (upstreamOpen) delegate.currentUrl else null
            override val responseHeaders: Map<String, List<String>>
                get() = if (upstreamOpen) delegate.responseHeaders else emptyMap()
            override fun close() {
                upstreamOpen = false
                delegate.close()
            }
        }
        val boundaryEngine = RangeChunkEngine(
            upstream = headerClearingUpstream,
            poTokenSupplier = { null },
            requestCounter = AtomicLong(0L),
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 256L * 1024L,
        )
        boundaryEngine.open(
            ChunkRequestSpec(exoticUrl, 0L, RangeChunkEngine.LENGTH_UNSET, RangeChunkEngine.HTTP_METHOD_GET, null, emptyMap()),
        )
        // Read exact 256 KiB -> chunk 0 closes lazily.
        val buf = ByteArray(256 * 1024)
        var readSoFar = 0
        while (readSoFar < buf.size) {
            val n = boundaryEngine.read(buf, readSoFar, buf.size - readSoFar)
            assertTrue(n > 0)
            readSoFar += n
        }
        assertFalse(upstreamOpen)
        assertEquals(listOf("video/mp4"), boundaryEngine.responseHeaders["Content-Type"])
        boundaryEngine.close()
    }
}
