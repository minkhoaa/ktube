package com.ktuber.ktuber

import org.junit.Assert.assertEquals
import org.junit.Test

class YouTubeCookiesTest {
    @Test fun onlyFixedOriginsAreReadAndPaddingAndConflictsArePreserved() {
        val headers = mapOf(
            "https://www.youtube.com" to "SID=a=b==; SAPISID=abc==",
            "https://m.youtube.com" to "SID=mobile;SAPISID=other",
        )
        val calls = mutableListOf<String>()
        val result = readYouTubeCookies { calls.add(it); headers[it] }
        assertEquals(headers.keys.toList(), calls)
        assertEquals(headers, result)
    }

    @Test fun emptyJarIsNotAReadFailure() {
        assertEquals(listOf(null, null), readYouTubeCookies { null }.values.toList())
    }

    @Test(expected = IllegalStateException::class)
    fun bridgeFailureIsNotAnEmptyJar() {
        readYouTubeCookies { error("unavailable") }
    }
}
