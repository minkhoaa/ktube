package com.ktuber.mediaengine.player

import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import com.ktuber.mediaengine.extractor.InnerTubeException
import com.ktuber.mediaengine.sabr.KtuberLoadErrorHandlingPolicy
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.CancellationException
import javax.net.ssl.SSLException

internal class StartupDeadlineExceeded : SocketTimeoutException("Playback startup timed out")

@UnstableApi
fun playbackFailureDetails(
    failure: Throwable,
    stage: String = if (failure is InnerTubeException) "extraction" else "source_prepare",
): Map<String, Any?> {
    val extraction = failure as? InnerTubeException
    val status = extraction?.playabilityStatus
    val http = KtuberLoadErrorHandlingPolicy.extractHttpStatusCode(failure)
        ?: status?.removePrefix("HTTP_")?.toIntOrNull()
    val media = failure as? PlaybackException
    val causes = generateSequence(failure) { it.cause }.take(8).toList()
    val transient = when {
        http != null || extraction?.accessErrorCode != null ||
            status != null && status != "NETWORK_ERROR" ||
            extraction?.clientAttempts?.any { it.playabilityStatus != "NETWORK_ERROR" } == true ||
            causes.any { it is StartupDeadlineExceeded || it is CancellationException || it is SSLException } -> null
        media != null && media.errorCode !in setOf(
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
            PlaybackException.ERROR_CODE_IO_UNSPECIFIED, PlaybackException.ERROR_CODE_UNSPECIFIED,
        ) -> null
        causes.any { it is SocketTimeoutException } ||
            media?.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "TIMEOUT"
        causes.any { it is SocketException || it is UnknownHostException } ||
            media?.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED -> "NETWORK"
        else -> null
    }
    val safeStatus = status?.takeIf { it.matches(Regex("[A-Z0-9_]{1,64}")) }
    return mapOf(
        "stage" to stage,
        "recoverableNetwork" to (transient != null && stage in setOf("extraction", "source_prepare", "playback", "refresh")),
        "terminalFailureKind" to transient,
        "errorCategory" to when (transient) {
            "TIMEOUT" -> "REQUEST_TIMEOUT"
            "NETWORK" -> "NETWORK_UNAVAILABLE"
            else -> extraction?.accessErrorCode ?: safeStatus ?: media?.errorCodeName
        },
        "httpStatus" to http,
        "terminalHttpStatus" to http,
        "playabilityStatus" to safeStatus,
        "retryAtMs" to extraction?.retryAtMs,
        "clientUsed" to extraction?.attemptedClients?.lastOrNull()?.takeIf { it.matches(Regex("[A-Za-z0-9_.-]{1,64}")) },
    )
}
