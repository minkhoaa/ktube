package com.ktuber.mediaengine.transport

import androidx.test.core.app.ApplicationProvider
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class UnifiedHttpEngineIntegrationTest {
    private lateinit var server: MockWebServer
    private lateinit var engine: UnifiedHttpEngine

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        engine = UnifiedHttpEngine(context)
    }

    @After
    fun tearDown() {
        engine.close()
        server.shutdown()
    }

    @Test
    fun postJsonAndGzipGetWorkThroughUnifiedEngineAndCreateMedia3Factory() = runBlocking {
        // Under Robolectric SDK 33 without GMS Dynamite, engine falls back cleanly to OkHttp H2.
        assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, engine.activeTransport)
        assertNotNull(engine.getMedia3DataSourceFactory("KTuberTestUA/1.0"))

        val responseJson = """{"playabilityStatus":{"status":"OK"},"title":"Tiếng Việt"}"""
        val gzippedBytes = ByteArrayOutputStream().use { baos ->
            GZIPOutputStream(baos).use { gz -> gz.write(responseJson.toByteArray(Charsets.UTF_8)) }
            baos.toByteArray()
        }

        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .addHeader("Content-Encoding", "gzip")
                .addHeader("Content-Type", "application/json")
                .setBody(Buffer().write(gzippedBytes)),
        )

        val postResult = engine.postJson(
            url = server.url("/youtubei/v1/player?prettyPrint=false").toString(),
            headers = mapOf(
                "Accept-Encoding" to "gzip",
                "X-YouTube-Client-Name" to "3",
            ),
            body = """{"videoId":"0e3GPea1Tyg"}""",
        )

        assertEquals(200, postResult.statusCode)
        assertEquals(responseJson, String(postResult.bodyBytes, Charsets.UTF_8))
        assertTrue(postResult.elapsedMs >= 0L)

        val recordedPost = server.takeRequest()
        assertEquals("POST", recordedPost.method)
        assertEquals("""{"videoId":"0e3GPea1Tyg"}""", recordedPost.body.readUtf8())
        assertEquals("3", recordedPost.getHeader("X-YouTube-Client-Name"))
        // OkHttp transparent gzip sends Accept-Encoding: gzip on the wire while still decoding transparently.
        assertEquals("gzip", recordedPost.getHeader("Accept-Encoding"))

        // Verify GET + sw.js_data XSSI payload works too.
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setBody(")]}'\n[[\"ok\"]]"),
        )
        val getResult = engine.get(server.url("/sw.js_data").toString())
        assertEquals(200, getResult.statusCode)
        assertEquals(")]}'\n[[\"ok\"]]", String(getResult.bodyBytes, Charsets.UTF_8))

        // Verify multi-token "gzip, br" still allows transparent OkHttp gzip decode and malformed Content-Type does not crash.
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .addHeader("Content-Encoding", "gzip")
                .setBody(Buffer().write(gzippedBytes)),
        )
        val brHeaderResult = engine.postJson(
            url = server.url("/api/test").toString(),
            headers = mapOf(
                "Accept-Encoding" to "gzip, br",
                "Content-Type" to "not a valid media type ///",
            ),
            body = """{"ok":true}""",
        )
        assertEquals(200, brHeaderResult.statusCode)
        assertEquals(responseJson, String(brHeaderResult.bodyBytes, Charsets.UTF_8))
    }
}
