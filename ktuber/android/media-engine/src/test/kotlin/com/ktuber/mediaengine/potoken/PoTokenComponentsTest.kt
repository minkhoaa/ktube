package com.ktuber.mediaengine.potoken

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PoTokenComponentsTest {

    @Test
    fun visitorDataParserExtractsCanonicalPathAfterXssiPrefix() {
        val expectedVd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        val swJsData = """)]}'
[
  [
    "x",
    "y",
    [
      [
        ["0","1","2","3","4","5","6","7","8","9","10","11","12","$expectedVd"]
      ]
    ]
  ]
]"""
        assertEquals(expectedVd, VisitorDataParser.parseFromSwJsData(swJsData))
    }

    @Test
    fun visitorDataParserFallsBackToRecursiveScanWhenIndicesShift() {
        val shiftedVd = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
        val payload = """)]}'
{"nested":{"items":[1,2,{"visitorData":"$shiftedVd"}]}}"""
        assertEquals(shiftedVd, VisitorDataParser.parseFromSwJsData(payload))
    }

    @Test
    fun visitorDataParserRejectsMalformedOrInvalidPayloads() {
        assertNull(VisitorDataParser.parseFromSwJsData(""))
        assertNull(VisitorDataParser.parseFromSwJsData(")]}'\nnot valid json"))
        assertNull(VisitorDataParser.parseFromSwJsData(")]}'\n[[\"short\"]]"))
        assertFalse(VisitorDataParser.isPlausibleVisitorData("not_a_visitor_data"))
    }

    @Test
    fun botGuardChallengeParserValidatesTrustedGoogleScriptUrlsOnly() {
        val validJson = """
        {
          "challenge": "CHALLENGE_ABC_123",
          "bgChallenge": {
            "interpreterUrl": {
              "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue": "//www.google.com/js/th/abc123.js"
            },
            "program": "BOTGUARD_BYTECODE_PAYLOAD",
            "globalName": "_yt_bg_vm",
            "interpreterHash": "hash123",
            "requestKey": "O43z0dpjhgX20SCx4KAo"
          }
        }
        """.trimIndent()

        val parsed = BotGuardChallengeParser.parseFromAttGetResponse(validJson)
        assertNotNull(parsed)
        assertEquals("https://www.google.com/js/th/abc123.js", parsed!!.interpreterUrl)
        assertEquals("BOTGUARD_BYTECODE_PAYLOAD", parsed.program)
        assertEquals("_yt_bg_vm", parsed.globalName)
        assertEquals("CHALLENGE_ABC_123", parsed.challengeToken)
        assertEquals("O43z0dpjhgX20SCx4KAo", parsed.requestKey)

        // Untrusted host or plain HTTP must be rejected.
        assertNull(BotGuardChallengeParser.normalizeAndValidateScriptUrl("http://www.google.com/bg.js"))
        assertNull(BotGuardChallengeParser.normalizeAndValidateScriptUrl("https://evil.example.com/bg.js"))
        assertNull(BotGuardChallengeParser.normalizeAndValidateScriptUrl("https://google.com.evil.net/bg.js"))
        assertEquals(
            "https://www.gstatic.com/bg/vm.js",
            BotGuardChallengeParser.normalizeAndValidateScriptUrl("https://www.gstatic.com/bg/vm.js"),
        )
    }

    @Test
    fun poTokenCacheHonorsTtlAndProactiveRefreshWindow() {
        var now = 1_000_000L
        val sixHours = 6L * 60L * 60L * 1000L
        val fortyFiveMin = 45L * 60L * 1000L
        val twelveHours = 12L * 60L * 60L * 1000L

        val cache = PoTokenCache(
            tokenTtlMs = sixHours,
            refreshMarginMs = fortyFiveMin,
            visitorDataTtlMs = twelveHours,
            clockMs = { now },
        )

        assertNull(cache.getValidToken())
        assertTrue(cache.needsTokenRefresh())

        val vd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        cache.putVisitorData(vd, now)
        assertEquals(vd, cache.getFreshVisitorData())

        val bundle = cache.putToken(
            visitorData = vd,
            poToken = "MnhaYzEyMzQ1Njc4OTAxMjM0NTY3ODkw",
            source = "webview_botguard",
        )
        assertEquals(now + sixHours, bundle.expiresAtMs)
        assertNotNull(cache.getValidToken())
        assertFalse(cache.needsTokenRefresh())

        // Advance to 5h16m -> still valid to return immediately (0ms), but triggers background refresh.
        now += (sixHours - fortyFiveMin) + 60_000L
        assertNotNull(cache.getValidToken())
        assertTrue(cache.needsTokenRefresh())

        // Advance past 6h -> expired.
        now = bundle.expiresAtMs
        assertNull(cache.getValidToken())
        assertTrue(cache.needsTokenRefresh())

        // VisitorData still fresh until 12h, then falls back to stale-only.
        assertEquals(vd, cache.getFreshVisitorData())
        now = 1_000_000L + twelveHours
        assertNull(cache.getFreshVisitorData())
        assertEquals(vd, cache.getStaleVisitorDataOrNull())
    }

    @Test
    fun visitorDataParserAcceptsReal450CharLiveSwJsDataPayload() {
        val realLiveLengthVd =
            "CgtWQ0pUdDRZdk1rUSik8ePYBjIKCgJWThIEGgAgLEgBYqsCCqgCQ3RzQkNBVVNqUUVCREI2UERBZ3QxcXQ3WTFBLW1ROVFCNlgxcXBWSjIxN25WSWdwY1B1Um84WFdsRld2eGs0OWE4STlYb1B6Mk16S3dEcncxQmRsbWVsWVZGZUJuMGtZeXhMM0VISEE2OG9oQ09VWmR3T1JtWWxoR3ZoMGlSN09wcFNOLVBSdlMtTmxoT01qTy1LQW1qWnFZRVpuZHpKaDBJMUlpZlQyUkpiVHpOcUlJMTU5RGtlTGllakIzaGZYS01OZ2FnWW9CVEpGQVJ4WTlXbzRLTnR0Z2tZVXZtcWJUSTNKN0VMSlhSb2ZEZTdzbVk1SjdnWGdfUDhJWFhQMHRLa1BWbjNKNVJqSEZ6enJCOEZ0QnQ4TElvSzRQWGQyN2pSVGFLWUw%3D"
        assertTrue(realLiveLengthVd.length > 400)
        val swJsData = """)]}'

[["yt.sw.adr",null,[[["v","1","2","3","4","5","6","7","8","9","10","11","12","$realLiveLengthVd"]]]]]"""

        assertEquals(realLiveLengthVd, VisitorDataParser.parseFromSwJsData(swJsData))
        assertTrue(VisitorDataParser.isPlausibleVisitorData(realLiveLengthVd))
    }

    @Test
    fun waaCreateResponseDescramblesInlineInterpreterAndIntegrityTokenAndLongPoToken() {
        // Scramble a realistic Waa/Create JSON payload with exact inverse of (b + 97) & 0xFF.
        val descrambledJson = """["bfkj",[null,null,null,null,null,"window.trayride={a:function(){}};"],null,"HASH_ABC","PROGRAM_BYTECODE_XYZ","trayride",null,"[null]"]"""
        val rawBytes = descrambledJson.toByteArray(Charsets.UTF_8)
        val scrambledBytes = ByteArray(rawBytes.size) { i -> ((rawBytes[i].toInt() - 97) and 0xFF).toByte() }
        val scrambledB64 = java.util.Base64.getEncoder().encodeToString(scrambledBytes)
        val waaCreateJson = """[null,"$scrambledB64"]"""

        val parsed = BotGuardChallengeParser.parseFromWaaCreateResponse(waaCreateJson)
        assertNotNull(parsed)
        assertEquals("window.trayride={a:function(){}};", parsed!!.interpreterScript)
        assertNull(parsed.interpreterUrl)
        assertEquals("PROGRAM_BYTECODE_XYZ", parsed.program)
        assertEquals("trayride", parsed.globalName)
        assertEquals("HASH_ABC", parsed.interpreterHash)
        assertEquals(BotGuardChallengeParser.DEFAULT_WAA_REQUEST_KEY, parsed.requestKey)

        // /att/get without requestKey must default to DEFAULT_WAA_REQUEST_KEY.
        val realAttGetJson = """
        {
          "challenge": "CHALLENGE_123",
          "bgChallenge": {
            "interpreterUrl": {
              "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue": "//www.google.com/js/th/test.js"
            },
            "program": "PROG_1",
            "globalName": "trayride"
          }
        }
        """.trimIndent()
        val parsedAtt = BotGuardChallengeParser.parseFromAttGetResponse(realAttGetJson)
        assertNotNull(parsedAtt)
        assertEquals(BotGuardChallengeParser.DEFAULT_WAA_REQUEST_KEY, parsedAtt!!.requestKey)

        // Parse GenerateIT response array.
        val itJson = """["IT_BASE64_VALUE...", 21600, 18000, "FALLBACK_TOK"]"""
        val itData = BotGuardChallengeParser.parseIntegrityTokenResponse(itJson)
        assertNotNull(itData)
        assertEquals("IT_BASE64_VALUE...", itData!!.integrityToken)
        assertEquals(21_600L, itData.estimatedTtlSecs)
        assertEquals(18_000L, itData.mintRefreshThresholdSecs)
        assertEquals("FALLBACK_TOK", itData.websafeFallbackToken)

        // GVS poToken bound to a 450-char visitorData easily exceeds 512 chars (~700 chars) and MUST be accepted!
        val longRealLengthPoToken = "Mn" + "A1b2C3d4-_".repeat(75) + "=="
        assertTrue(longRealLengthPoToken.length > 700)
        assertTrue(BotGuardChallengeParser.isPlausiblePoToken(longRealLengthPoToken))
        assertFalse(BotGuardChallengeParser.isPlausiblePoToken("too_short"))
        assertFalse(BotGuardChallengeParser.isPlausiblePoToken("has spaces in token string"))
    }
}
