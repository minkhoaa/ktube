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
    ) : BaseDataSource(/* isNetwork = */ true), HttpDataSource {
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

            load(factory.createDataSource(), 0, "$baseUrl&range=8-9&rn=99") // init/index on a different source
            load(segmentSource, 1024) // media reuses the target and builds a fresh range/rn
            load(segmentSource, 2048) // stale target fails, origin serves the same requested bytes
            load(segmentSource, 3072) // evicted: starts at the origin again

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
        // Chunk 0 (0-262143) read all 256 KiB; chunk 1 (262144-...) hit HTTP 416 -> translated to clean EOF.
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
}
