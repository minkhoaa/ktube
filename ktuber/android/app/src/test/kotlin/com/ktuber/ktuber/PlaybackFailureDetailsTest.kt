package com.ktuber.ktuber

import androidx.media3.common.util.UnstableApi
import com.ktuber.mediaengine.extractor.InnerTubeException
import com.ktuber.mediaengine.player.playbackFailureDetails
import java.net.SocketTimeoutException
import org.junit.Assert.*
import org.junit.Test

@UnstableApi
class PlaybackFailureDetailsTest {
    @Test fun methodChannelDetailsNeverForwardExtractionSecrets() {
        val error = InnerTubeException("private", "NETWORK_ERROR", "secret", listOf("ANDROID"),
            SocketTimeoutException("https://example.org?sig=secret"))
        val details = playbackFailureDetails(error)
        assertEquals("TIMEOUT", details["terminalFailureKind"])
        assertEquals(true, details["recoverableNetwork"])
        assertEquals("extraction", details["stage"])
        assertFalse(details.toString().contains("secret"))
        assertFalse(details.toString().contains("private"))
    }

    @Test fun accessFailuresOverrideNestedTransportEvidence() {
        for (status in listOf("HTTP_429", "UNPLAYABLE", "LOGIN_REQUIRED", "UNAVAILABLE")) {
            val error = InnerTubeException("id", status, null, emptyList(), SocketTimeoutException())
            val details = playbackFailureDetails(error)
            assertEquals(false, details["recoverableNetwork"])
            if (status == "HTTP_429") assertEquals(429, details["httpStatus"])
        }
    }
}
