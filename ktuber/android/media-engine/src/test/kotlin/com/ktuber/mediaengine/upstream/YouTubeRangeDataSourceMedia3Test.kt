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
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.io.ByteArrayOutputStream
import java.io.IOException
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class YouTubeRangeDataSourceMedia3Test {
    private lateinit var httpEngine: UnifiedHttpEngine
    private lateinit var poTokenProvider: PoTokenProvider

    @Before
    fun setUp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        httpEngine = UnifiedHttpEngine(context)
        poTokenProvider = PoTokenProvider(context, httpEngine)
    }

    @After
    fun tearDown() {
        poTokenProvider.release()
        httpEngine.close()
    }

    private class FakeMedia3HttpDataSource(
        private val backing: ByteArray,
        private val resolveUri: (DataSpec) -> Uri = { it.uri },
        private val returnEmpty: (DataSpec) -> Boolean = { false },
    ) : BaseDataSource( true), HttpDataSource {
        val openedSpecs = ArrayList<DataSpec>()
        private var currentSlice: ByteArray? = null
        private var cursor = 0
        private var currentUri: Uri? = null

        override fun open(dataSpec: DataSpec): Long {
            openedSpecs.add(dataSpec)
            currentUri = resolveUri(dataSpec)
            if (returnEmpty(dataSpec)) return 0L
            val url = dataSpec.uri.toString()
            val match = Regex("""(?:[?&])range=(\d+)-(\d+)""").find(url)
            if (match == null) {
                currentSlice = backing
                cursor = 0
                return backing.size.toLong()
            }
            val start = match.groupValues[1].toLong()
            val end = match.groupValues[2].toLong()
            if (start >= backing.size.toLong()) {
                throw HttpDataSource.InvalidResponseCodeException(
                    416,
                    "Range Not Satisfiable",
                    null,
                    emptyMap(),
                    dataSpec,
                    ByteArray(0),
                )
            }
            val clampedEndExcl = minOf(end + 1L, backing.size.toLong()).toInt()
            currentSlice = backing.copyOfRange(start.toInt(), clampedEndExcl)
            cursor = 0
            return currentSlice!!.size.toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val slice = currentSlice ?: return C.RESULT_END_OF_INPUT
            val remaining = slice.size - cursor
            if (remaining <= 0) return C.RESULT_END_OF_INPUT
            val count = minOf(remaining, length)
            System.arraycopy(slice, cursor, buffer, offset, count)
            cursor += count
            return count
        }

        override fun getUri(): Uri? = currentUri
        override fun getResponseCode(): Int = 200
        override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
        override fun setRequestProperty(name: String, value: String) = Unit
        override fun clearRequestProperty(name: String) = Unit
        override fun clearAllRequestProperties() = Unit

        override fun close() {
            currentSlice = null
            cursor = 0
            currentUri = null
        }
    }

    @Test
    fun `factory shares redirect between init and media and evicts an edge after fallback`() {
        val origin = "rr1-origin.googlevideo.com"
        val edge = "rr5-edge.googlevideo.com"
        val baseUrl = "https://$origin/videoplayback?id=clip&itag=247&mime=video%2Fwebm&clen=4096"
        val payload = ByteArray(4096) { it.toByte() }
        for (failure in listOf("io", "416", "empty")) {
            val requests = ArrayList<Uri>()
            val distinctUpstreams = ArrayList<HttpDataSource>()
            val upstream = object : HttpDataSource.Factory {
                override fun createDataSource(): HttpDataSource = FakeMedia3HttpDataSource(
                    backing = payload,
                    resolveUri = { spec ->
                        requests.add(spec.uri)
                        if (requests.size == 1) {
                            Uri.parse(spec.uri.toString().replace(origin, edge) + "&pot=echoed&cms_redirect=yes")
                        } else {
                            if (spec.uri.host == edge && spec.uri.getQueryParameter("range") == "2048-3071") {
                                when (failure) {
                                    "io" -> throw IOException("Stale edge")
                                    "416" -> throw HttpDataSource.InvalidResponseCodeException(
                                        416, "Stale edge", null, emptyMap(), spec, ByteArray(0),
                                    )
                                }
                            }
                            spec.uri
                        }
                    },
                    returnEmpty = { spec ->
                        failure == "empty" && spec.uri.host == edge && spec.uri.getQueryParameter("range") == "2048-3071"
                    },
                ).also(distinctUpstreams::add)

                override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
            }
            val factory = YouTubeRangeDataSourceFactory(upstream, poTokenProvider)
            val segmentSource = factory.createDataSource()
            fun load(source: androidx.media3.datasource.DataSource, position: Long, url: String = baseUrl) {
                val length = 1024
                val spec = DataSpec.Builder().setUri(url).setPosition(position).setLength(length.toLong()).build()
                try {
                    assertEquals(length.toLong(), source.open(spec))
                    val out = ByteArray(length)
                    assertEquals(length, source.read(out, 0, out.size))
                    assertArrayEquals(payload.copyOfRange(position.toInt(), position.toInt() + length), out)
                } finally {
                    source.close()
                }
            }

            load(factory.createDataSource(), 0, "$baseUrl&rn=99")
            load(segmentSource, 1024)
            load(segmentSource, 2048)
            load(segmentSource, 3072)

            assertEquals(2, distinctUpstreams.size)
            assertEquals(listOf(origin, edge, edge, origin, origin), requests.map { it.host })
            assertEquals(listOf("1024-2047"), requests[1].getQueryParameters("range"))
            assertEquals(listOf("2"), requests[1].getQueryParameters("rn"))
            assertEquals("yes", requests[1].getQueryParameter("cms_redirect"))
            assertNull(requests[1].getQueryParameter("pot"))
            assertEquals("2048-3071", requests[3].getQueryParameter("range"))
        }
    }

    @Test
    fun `redirect cache is bounded and hits do not extend TTL`() {
        var now = 0L
        val cache = RedirectUrlCache { now }
        repeat(64) { cache.put("$it", "edge$it") }
        assertEquals("edge0", cache.get("0"))
        cache.put("64", "edge64")
        assertNull(cache.get("1"))
        now = 59_999L
        assertEquals("edge0", cache.get("0"))
        now++
        assertNull(cache.get("0"))
    }

    @Test
    fun media3FactoryRewritesGoogleVideoDataSpecsIntoBoundedPostChunksAndHandles416Eof() {
        val payload = ByteArray(256 * 1024) { i -> ((i * 13 + 7) and 0xFF).toByte() }
        val fakeUpstream = FakeMedia3HttpDataSource(payload)
        val upstreamFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = fakeUpstream
            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }

        val factory = YouTubeRangeDataSourceFactory(
            upstreamFactory = upstreamFactory,
            poTokenProvider = poTokenProvider,
            initialChunkBytes = 256L * 1024L,
            subsequentChunkBytes = 2L * 1024L * 1024L,
            usePostBody = true,
        )

        val ds = factory.createDataSource()
        val spec = DataSpec.Builder()
            .setUri(Uri.parse("https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?itag=248&mime=video%2Fwebm"))
            .setPosition(0L)
            .setLength(C.LENGTH_UNSET.toLong())
            .build()

        assertEquals(C.LENGTH_UNSET.toLong(), ds.open(spec))

        val out = ByteArrayOutputStream()
        val buf = ByteArray(32 * 1024)
        while (true) {
            val n = ds.read(buf, 0, buf.size)
            if (n == C.RESULT_END_OF_INPUT) break
            out.write(buf, 0, n)
        }
        ds.close()

        assertArrayEquals(payload, out.toByteArray())
        assertEquals(2, fakeUpstream.openedSpecs.size)
        val firstChunkSpec = fakeUpstream.openedSpecs[0]
        assertEquals(0L, firstChunkSpec.position)
        assertEquals(C.LENGTH_UNSET.toLong(), firstChunkSpec.length)
        assertEquals(DataSpec.HTTP_METHOD_POST, firstChunkSpec.httpMethod)
        assertArrayEquals(byteArrayOf(120, 0), firstChunkSpec.httpBody)
        assertEquals("application/octet-stream", firstChunkSpec.httpRequestHeaders["Content-Type"])
        assertTrue(firstChunkSpec.uri.toString().contains("range=0-262143&rn=1"))
        assertFalse(firstChunkSpec.httpRequestHeaders.containsKey("Range"))
    }

    private class StickyFailureHttpDataSource(
        private val payloads: Map<String, ByteArray>,
        private val failOnceUrls: MutableSet<String>,
    ) : BaseDataSource( true), HttpDataSource {
        var openCount = 0
        var closeCount = 0
        private var stickyFailure: IOException? = null
        private var currentSlice: ByteArray? = null
        private var cursor = 0
        private var currentUri: Uri? = null

        override fun open(dataSpec: DataSpec): Long {
            openCount++
            stickyFailure?.let {
                throw IOException("Sticky transport failure persisted because close() was skipped", it)
            }
            val url = dataSpec.uri.toString()
            if (failOnceUrls.remove(url)) {
                val err = IOException("Transient transport error on $url")
                stickyFailure = err
                throw err
            }
            val body = payloads[url] ?: ByteArray(0)
            currentSlice = body
            cursor = 0
            currentUri = dataSpec.uri
            return body.size.toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val slice = currentSlice ?: return C.RESULT_END_OF_INPUT
            val remaining = slice.size - cursor
            if (remaining <= 0) return C.RESULT_END_OF_INPUT
            val count = minOf(remaining, length)
            System.arraycopy(slice, cursor, buffer, offset, count)
            cursor += count
            return count
        }

        override fun getUri(): Uri? = currentUri
        override fun getResponseCode(): Int = 200
        override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
        override fun setRequestProperty(name: String, value: String) = Unit
        override fun clearRequestProperty(name: String) = Unit
        override fun clearAllRequestProperties() = Unit

        override fun close() {
            closeCount++
            stickyFailure = null
            currentSlice = null
            cursor = 0
            currentUri = null
        }
    }

    @Test
    fun `passthrough HLS master, child playlist, and dynamic DASH MPD recover on same sticky DataSource after failed open`() {
        val hlsMasterUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8"
        val hlsChildUrl = "https://manifest.googlevideo.com/api/manifest/hls_playlist/chunklist.m3u8"
        val dashMpdUrl = "https://manifest.googlevideo.com/api/manifest/dash/live.mpd"
        val payloads = mapOf(
            hlsMasterUrl to "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1280000\nchunklist.m3u8\n".toByteArray(),
            hlsChildUrl to "#EXTM3U\n#EXTINF:2.0,\nseg0.ts\n".toByteArray(),
            dashMpdUrl to "<MPD type=\"dynamic\"></MPD>".toByteArray(),
        )
        val stickyUpstream = StickyFailureHttpDataSource(
            payloads = payloads,
            failOnceUrls = mutableSetOf(hlsMasterUrl, hlsChildUrl, dashMpdUrl),
        )
        val factory = YouTubeRangeDataSourceFactory(
            upstreamFactory = object : HttpDataSource.Factory {
                override fun createDataSource(): HttpDataSource = stickyUpstream
                override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
            },
            poTokenProvider = poTokenProvider,
        )

        val ds = factory.createDataSource()
        for ((url, expectedBytes) in payloads) {
            val spec = DataSpec.Builder().setUri(Uri.parse(url)).build()
            try {
                ds.open(spec)
                throw AssertionError("Expected first open for $url to fail transiently")
            } catch (_: IOException) {
            } finally {
                ds.close()
            }

            try {
                assertEquals(expectedBytes.size.toLong(), ds.open(spec))
                val out = ByteArrayOutputStream()
                val buf = ByteArray(1024)
                while (true) {
                    val n = ds.read(buf, 0, buf.size)
                    if (n == C.RESULT_END_OF_INPUT) break
                    out.write(buf, 0, n)
                }
                assertArrayEquals(expectedBytes, out.toByteArray())
            } finally {
                ds.close()
            }
        }

        assertEquals(6, stickyUpstream.openCount)
        assertEquals("Every open (failed or succeeded) must produce exactly one upstream close()", 6, stickyUpstream.closeCount)
    }

    @Test
    fun `concurrent close immediately aborts stalled open without retrying origin`() {
        val origin = "rr1-origin.googlevideo.com"
        val edge = "rr5-edge.googlevideo.com"
        val baseUrl = "https://$origin/videoplayback?id=abort&itag=247&mime=video%2Fwebm&clen=4096"
        val payload = ByteArray(4096) { it.toByte() }
        val stallEntered = java.util.concurrent.CountDownLatch(1)
        val stallRelease = java.util.concurrent.CountDownLatch(1)
        val abortCalls = java.util.concurrent.atomic.AtomicInteger(0)
        val openUrls = java.util.Collections.synchronizedList(ArrayList<String>())

        val stallingUpstream = object : BaseDataSource( true), HttpDataSource {
            private var opened = false
            private var currentUri: Uri? = null

            override fun open(dataSpec: DataSpec): Long {
                val url = dataSpec.uri.toString()
                openUrls.add(url)
                if (url.contains("range=0-1023")) {
                    currentUri = Uri.parse(url.replace(origin, edge))
                    opened = true
                    return 1024L
                }
                stallEntered.countDown()
                try {
                    if (!stallRelease.await(5, java.util.concurrent.TimeUnit.SECONDS)) {
                        throw IOException("Timed out waiting for concurrent close()")
                    }
                } catch (e: InterruptedException) {
                    throw java.io.InterruptedIOException("Aborted while blocked in open()").apply { initCause(e) }
                }
                throw IOException("Edge failed after release")
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                if (!opened) return C.RESULT_END_OF_INPUT
                val n = minOf(length, payload.size)
                System.arraycopy(payload, 0, buffer, offset, n)
                opened = false
                return n
            }

            override fun getUri(): Uri? = currentUri
            override fun getResponseCode(): Int = 200
            override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            override fun setRequestProperty(name: String, value: String) = Unit
            override fun clearRequestProperty(name: String) = Unit
            override fun clearAllRequestProperties() = Unit

            override fun close() {
                if (stallEntered.count == 0L) {
                    abortCalls.incrementAndGet()
                    stallRelease.countDown()
                }
            }
        }

        val factory = YouTubeRangeDataSourceFactory(
            upstreamFactory = object : HttpDataSource.Factory {
                override fun createDataSource(): HttpDataSource = stallingUpstream
                override fun setDefaultRequestProperties(
                    defaultRequestProperties: MutableMap<String, String>,
                ): HttpDataSource.Factory = this
            },
            poTokenProvider = poTokenProvider,
        )

        val seedDs = factory.createDataSource()
        val seedSpec = DataSpec.Builder().setUri(baseUrl).setPosition(0L).setLength(1024L).build()
        assertEquals(1024L, seedDs.open(seedSpec))
        val seedBuf = ByteArray(1024)
        assertEquals(1024, seedDs.read(seedBuf, 0, seedBuf.size))
        seedDs.close()

        val ds = factory.createDataSource()
        val openFailure = java.util.concurrent.atomic.AtomicReference<Throwable?>()
        val openDone = java.util.concurrent.CountDownLatch(1)
        val loaderThread = Thread {
            try {
                ds.open(DataSpec.Builder().setUri(baseUrl).setPosition(1024L).setLength(1024L).build())
            } catch (t: Throwable) {
                openFailure.set(t)
            } finally {
                runCatching { ds.close() }
                openDone.countDown()
            }
        }
        loaderThread.start()
        assertTrue("Loader must reach stalled open()", stallEntered.await(2, java.util.concurrent.TimeUnit.SECONDS))

        val abortStartedNs = System.nanoTime()
        ds.close()
        assertTrue("Concurrent close() must unblock open() quickly", openDone.await(500, java.util.concurrent.TimeUnit.MILLISECONDS))
        val elapsedMs = java.util.concurrent.TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - abortStartedNs)
        assertTrue("Expected abort << 500ms, got ${elapsedMs}ms", elapsedMs < 500L)
        assertTrue("Expected InterruptedIOException, got ${openFailure.get()}", openFailure.get() is java.io.InterruptedIOException)
        assertTrue("close() must have invoked upstream.close()", abortCalls.get() >= 1)
        assertEquals("Aborted preload must NOT retry origin (only seed + 1 stalled edge open)", 2, openUrls.size)
        assertTrue("Second open should have targeted cached edge", openUrls[1].contains(edge))
    }

    @Test
    fun `concurrent close immediately aborts stalled read without retrying origin`() {
        val baseUrl = "https://rr1-origin.googlevideo.com/videoplayback?id=abortread&itag=247&mime=video%2Fwebm&clen=4096"
        val readEntered = java.util.concurrent.CountDownLatch(1)
        val readRelease = java.util.concurrent.CountDownLatch(1)
        val openCount = java.util.concurrent.atomic.AtomicInteger(0)

        val stallingReadUpstream = object : BaseDataSource( true), HttpDataSource {
            override fun open(dataSpec: DataSpec): Long {
                openCount.incrementAndGet()
                return 1024L
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                readEntered.countDown()
                try {
                    if (!readRelease.await(5, java.util.concurrent.TimeUnit.SECONDS)) {
                        throw IOException("Timed out waiting for concurrent close() in read()")
                    }
                } catch (e: InterruptedException) {
                    throw java.io.InterruptedIOException("Aborted while blocked in read()").apply { initCause(e) }
                }
                throw IOException("Read failed after release")
            }

            override fun getUri(): Uri? = Uri.parse(baseUrl)
            override fun getResponseCode(): Int = 200
            override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            override fun setRequestProperty(name: String, value: String) = Unit
            override fun clearRequestProperty(name: String) = Unit
            override fun clearAllRequestProperties() = Unit

            override fun close() {
                readRelease.countDown()
            }
        }

        val ds = YouTubeRangeDataSourceFactory(
            upstreamFactory = object : HttpDataSource.Factory {
                override fun createDataSource(): HttpDataSource = stallingReadUpstream
                override fun setDefaultRequestProperties(
                    defaultRequestProperties: MutableMap<String, String>,
                ): HttpDataSource.Factory = this
            },
            poTokenProvider = poTokenProvider,
        ).createDataSource()

        val readFailure = java.util.concurrent.atomic.AtomicReference<Throwable?>()
        val readDone = java.util.concurrent.CountDownLatch(1)
        val loaderThread = Thread {
            try {
                assertEquals(1024L, ds.open(DataSpec.Builder().setUri(baseUrl).setPosition(0L).setLength(1024L).build()))
                ds.read(ByteArray(256), 0, 256)
            } catch (t: Throwable) {
                readFailure.set(t)
            } finally {
                runCatching { ds.close() }
                readDone.countDown()
            }
        }
        loaderThread.start()
        assertTrue("Loader must reach stalled read()", readEntered.await(2, java.util.concurrent.TimeUnit.SECONDS))

        val abortStartedNs = System.nanoTime()
        ds.close()
        assertTrue("Concurrent close() must unblock read() quickly", readDone.await(500, java.util.concurrent.TimeUnit.MILLISECONDS))
        val elapsedMs = java.util.concurrent.TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - abortStartedNs)
        assertTrue("Expected abort << 500ms, got ${elapsedMs}ms", elapsedMs < 500L)
        assertTrue("Expected InterruptedIOException, got ${readFailure.get()}", readFailure.get() is java.io.InterruptedIOException)
        assertEquals("Must not open another chunk after abort", 1, openCount.get())
    }

    @Test
    fun `redirectEpoch updates on network switch so new redirects are cached`() {
        var epoch = 1L
        val redirectCache = RedirectUrlCache().apply { currentNetworkEpoch = { epoch } }
        val origin = "rr1-origin.googlevideo.com"
        val edge1 = "rr2-edge1.googlevideo.com"
        val edge2 = "rr3-edge2.googlevideo.com"
        val payload = ByteArray(64 * 1024) { it.toByte() }
        val baseUrl = "https://$origin/videoplayback?id=epoch&itag=247&mime=video%2Fwebm&clen=${payload.size}"
        val requests = ArrayList<Uri>()

        val upstream = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = FakeMedia3HttpDataSource(
                backing = payload,
                resolveUri = { spec ->
                    requests.add(spec.uri)
                    when {
                        spec.uri.host == origin && epoch == 1L ->
                            Uri.parse(spec.uri.toString().replace(origin, edge1))
                        spec.uri.host == origin && epoch == 2L ->
                            Uri.parse(spec.uri.toString().replace(origin, edge2))
                        else -> spec.uri
                    }
                },
            )

            override fun setDefaultRequestProperties(
                defaultRequestProperties: MutableMap<String, String>,
            ): HttpDataSource.Factory = this
        }

        val ds = YouTubeRangeDataSourceFactory(
            upstreamFactory = upstream,
            poTokenProvider = poTokenProvider,
            initialChunkBytes = 16L * 1024L,
            subsequentChunkBytes = 16L * 1024L,
            redirectCache = redirectCache,
        ).createDataSource()
        val buf = ByteArray(16 * 1024)
        try {
            ds.open(DataSpec.Builder().setUri(baseUrl).setPosition(0L).setLength(C.LENGTH_UNSET.toLong()).build())
            var read = 0
            while (read < 16 * 1024) {
                val n = ds.read(buf, read, 16 * 1024 - read)
                assertTrue(n > 0)
                read += n
            }

            epoch = 2L
            repeat(3) {
                var r = 0
                while (r < 16 * 1024) {
                    val n = ds.read(buf, r, 16 * 1024 - r)
                    assertTrue(n > 0)
                    r += n
                }
            }
        } finally {
            ds.close()
        }

        assertEquals(listOf(origin, origin, edge2, edge2), requests.map { it.host })
        assertEquals(
            "Redirect cache must store edge2 under epoch 2 (NET-B17)",
            "https://$edge2/videoplayback?id=epoch&itag=247&mime=video%2Fwebm&clen=${payload.size}",
            redirectCache.get(baseUrl, epoch = 2L),
        )
    }
}
