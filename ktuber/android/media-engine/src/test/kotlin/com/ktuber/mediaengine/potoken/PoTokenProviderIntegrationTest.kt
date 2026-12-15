package com.ktuber.mediaengine.potoken

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.util.Base64
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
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
class PoTokenProviderIntegrationTest {
    private lateinit var server: MockWebServer
    private lateinit var httpEngine: UnifiedHttpEngine
    private lateinit var provider: PoTokenProvider

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
        val context = ApplicationProvider.getApplicationContext<Context>()
        context.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit().clear().commit()
        httpEngine = UnifiedHttpEngine(context)
        provider = PoTokenProvider(context, httpEngine)
    }

    @After
    fun tearDown() {
        provider.release()
        httpEngine.close()
        server.shutdown()
    }

    @Test
    fun waaCreateAndGenerateItUseCorrectGoogleApiKeyHeadersAndFallbackCleanly() = runBlocking {
        // 1. VisitorData fetch with 450-char live-format token.
        val longVd = "CgtWQ0pUdDRZdk1rUSik8ePYBjIKCgJWThIEGgAgLEgB" + "AbCdEfGhIj0123456789".repeat(20) + "%3D"
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setBody(")]}'\n\n[[\"yt.sw.adr\",null,[[[\"v\",\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\",\"11\",\"12\",\"$longVd\"]]]]]"),
        )
        val fetchedVd = provider.fetchVisitorDataFromUrl(server.url("/sw.js_data").toString())
        assertEquals(longVd, fetchedVd)
        server.takeRequest()

        // 2. WAA Create: primary endpoint returns 500 -> automatically falls back to secondary URL!
        val descrambled = """["bfkj",[null,null,null,null,null,"window.trayride={a:function(){}};"],null,"H1","PROG_DATA","trayride",null,"[null]"]"""
        val raw = descrambled.toByteArray(Charsets.UTF_8)
        val scrambled = ByteArray(raw.size) { i -> ((raw[i].toInt() - 97) and 0xFF).toByte() }
        val scrambledB64 = Base64.getEncoder().encodeToString(scrambled)

        server.enqueue(MockResponse().setResponseCode(500))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""[null,"$scrambledB64"]"""))

        val challenge = provider.fetchWaaChallengeFromUrls(
            urls = listOf(
                server.url("/api/jnn/v1/Create").toString(),
                server.url("/\$rpc/google.internal.waa.v1.Waa/Create").toString(),
            ),
        )
        assertNotNull(challenge)
        assertEquals("trayride", challenge!!.globalName)
        assertEquals("PROG_DATA", challenge.program)
        assertEquals("window.trayride={a:function(){}};", challenge.interpreterScript)

        val firstCreateReq = server.takeRequest()
        assertEquals(PoTokenProvider.WAA_PUBLIC_API_KEY, firstCreateReq.getHeader("X-Goog-Api-Key"))
        assertEquals("grpc-web-javascript/0.1", firstCreateReq.getHeader("X-User-Agent"))
        assertEquals("application/json+protobuf", firstCreateReq.getHeader("Content-Type"))
        assertEquals("""["O43z0dpjhgX20SCx4KAo"]""", firstCreateReq.body.readUtf8())
        server.takeRequest() // consume second Create request

        // 3. WAA GenerateIT sends [requestKey, bgResponse] with Google's public WAA API key (NOT requestKey!).
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setBody("""["INTEGRITY_TOKEN_BASE64..", 21600, 18000, "FALLBACK"]"""),
        )
        val itData = provider.exchangeIntegrityToken(
            requestKey = challenge.requestKey,
            bgResponse = "BG_SNAPSHOT_PAYLOAD",
            urls = listOf(server.url("/api/jnn/v1/GenerateIT").toString()),
        )
        assertNotNull(itData)
        assertEquals("INTEGRITY_TOKEN_BASE64..", itData!!.integrityToken)
        assertEquals(21_600L, itData.estimatedTtlSecs)

        val genItReq = server.takeRequest()
        assertEquals(PoTokenProvider.WAA_PUBLIC_API_KEY, genItReq.getHeader("X-Goog-Api-Key"))
        assertEquals("""["O43z0dpjhgX20SCx4KAo","BG_SNAPSHOT_PAYLOAD"]""", genItReq.body.readUtf8())

        // 4. Verify BotGuard harness uses exact BgUtils 9-arg vm.a(..., [[], []], undefined, false, loggerFunctions)
        // and base64url '.' padding support.
        val html = provider.buildBotGuardHarnessHtml(challenge, challenge.interpreterScript!!)
        assertTrue(html.contains("[[], []]"))
        assertTrue(html.contains("loggerFunctions"))
        assertTrue(html.contains("""replace(/\./g, '=')"""))
        assertTrue(html.contains("window.__ktuberMint"))
    }
}
