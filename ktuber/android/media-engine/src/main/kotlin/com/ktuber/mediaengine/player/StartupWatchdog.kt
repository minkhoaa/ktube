package com.ktuber.mediaengine.player

import android.os.Handler
import android.os.SystemClock

internal data class StartupTimeouts(val vodMs: Long = 20_000L, val liveMs: Long = 30_000L) {
    init { require(vodMs > 0 && liveMs > 0) }
}

internal class StartupWatchdog(private val handler: Handler) {
    enum class Stage {
        EXTRACTION_PENDING, AWAITING_TIMELINE, AWAITING_TRACKS, LOADING_NO_PROGRESS,
        AUDIO_WITHOUT_VIDEO_FRAME, AWAITING_RECOVERY_CONFIRMATION,
    }

    private var pending: Runnable? = null
    private var stage: Stage? = null
    private var sessionStartUptimeMs = 0L
    private var sessionDeadlineUptimeMs = 0L

    val isSessionExpired: Boolean
        get() = sessionDeadlineUptimeMs != 0L && SystemClock.uptimeMillis() >= sessionDeadlineUptimeMs

    fun arm(next: Stage, timeoutMs: Long, onTimeout: () -> Unit) {
        val now = SystemClock.uptimeMillis()
        if (sessionDeadlineUptimeMs == 0L) sessionStartUptimeMs = now
        sessionDeadlineUptimeMs = maxOf(sessionDeadlineUptimeMs, sessionStartUptimeMs + 3 * timeoutMs)
        if (stage?.let { it >= next } == true) return
        resetStagePreservingSession()
        stage = next
        val task = object : Runnable {
            override fun run() {
                if (this !== pending) return
                pending = null
                stage = null
                onTimeout()
            }
        }
        pending = task
        handler.postAtTime(task, minOf(now + timeoutMs, sessionDeadlineUptimeMs))
    }

    fun resetStagePreservingSession() {
        pending?.let(handler::removeCallbacks)
        pending = null
        stage = null
    }

    fun cancel() {
        resetStagePreservingSession()
        sessionStartUptimeMs = 0L
        sessionDeadlineUptimeMs = 0L
    }
}
