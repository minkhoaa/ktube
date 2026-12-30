package com.ktuber.mediaengine.extractor

import android.content.Context
import java.text.SimpleDateFormat
import java.util.Locale

internal class PlayerRequestBackoff(context: Context) {
    private val prefs by lazy { context.getSharedPreferences("ktuber_player_backoff", Context.MODE_PRIVATE) }
    private var rejectedVideo: String? = null
    private var rejectedEpoch = -1L
    private var retryAt = 0L

    fun prefetchPaused(): Boolean = prefs.getLong("prefetchUntil", 0L) > System.currentTimeMillis()

    @Synchronized
    fun activeRetryAtMs(): Long? =
        prefs.getLong("limitedUntil", 0L).takeIf { it > System.currentTimeMillis() }

    @Synchronized
    fun checkRequest(videoId: String, epoch: Long) {
        val now = System.currentTimeMillis()
        activeRetryAtMs()?.let { limitedUntil ->
            throw InnerTubeException(videoId, "HTTP_429", null, emptyList(), retryAtMs = limitedUntil)
        }
        if (videoId == rejectedVideo && epoch == rejectedEpoch && now < retryAt) {
            throw InnerTubeException(videoId, "LOGIN_REQUIRED", null, emptyList(),
                verificationRequired = true, retryAtMs = retryAt)
        }
    }

    @Synchronized
    fun onVerification(videoId: String, epoch: Long): Long {
        rejectedVideo = videoId
        rejectedEpoch = epoch
        val now = System.currentTimeMillis()
        retryAt = now + 5_000L
        pausePrefetch(now + 120_000L)
        return retryAt
    }

    @Synchronized
    fun onRateLimit(retryAfter: String?): Long {
        val now = System.currentTimeMillis()
        val header = retryAfter?.trim()
        val requested = header?.toLongOrNull()?.let { now + it.coerceIn(1L, 86_400L) * 1000L }
            ?: header?.let {
                runCatching { SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss zzz", Locale.US).parse(it)?.time }
                    .getOrNull()?.coerceIn(now + 1000L, now + 86_400_000L)
            } ?: (now + 60_000L)
        val until = maxOf(requested, prefs.getLong("limitedUntil", 0L))
        prefs.edit().putLong("limitedUntil", until).apply()
        pausePrefetch(until)
        return until
    }

    private fun pausePrefetch(until: Long) {
        prefs.edit().putLong("prefetchUntil", maxOf(until, prefs.getLong("prefetchUntil", 0L))).apply()
    }
}
