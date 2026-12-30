package com.ktuber.mediaengine.sabr

class SabrCircuitBreaker(
    private val failureThreshold: Int = DEFAULT_FAILURE_THRESHOLD,
    private val failureWindowMs: Long = DEFAULT_FAILURE_WINDOW_MS,
    private val cooldownMs: Long = DEFAULT_COOLDOWN_MS,
    private val clockMs: () -> Long = System::currentTimeMillis,
) {
    private val lock = Any()
    private val recentFailureTimestampsMs = ArrayDeque<Long>()
    private var openUntilMs: Long = 0L

    fun isAllowed(nowMs: Long = clockMs()): Boolean {
        synchronized(lock) {
            if (nowMs < openUntilMs) return false
            if (openUntilMs != 0L && nowMs >= openUntilMs) {
                openUntilMs = 0L
                recentFailureTimestampsMs.clear()
            }
            return true
        }
    }

    fun recordSuccess() {
        synchronized(lock) {
            recentFailureTimestampsMs.clear()
            openUntilMs = 0L
        }
    }

    fun recordFallback(nowMs: Long = clockMs()): Boolean {
        synchronized(lock) {
            while (recentFailureTimestampsMs.isNotEmpty() &&
                nowMs - recentFailureTimestampsMs.first() > failureWindowMs
            ) {
                recentFailureTimestampsMs.removeFirst()
            }
            recentFailureTimestampsMs.addLast(nowMs)
            if (recentFailureTimestampsMs.size >= failureThreshold) {
                openUntilMs = nowMs + cooldownMs
                recentFailureTimestampsMs.clear()
                return true
            }
            return false
        }
    }

    fun remainingCooldownMs(nowMs: Long = clockMs()): Long {
        synchronized(lock) {
            return (openUntilMs - nowMs).coerceAtLeast(0L)
        }
    }

    fun reset() {
        synchronized(lock) {
            recentFailureTimestampsMs.clear()
            openUntilMs = 0L
        }
    }

    companion object {
        const val DEFAULT_FAILURE_THRESHOLD = 3
        const val DEFAULT_FAILURE_WINDOW_MS = 10L * 60L * 1_000L
        const val DEFAULT_COOLDOWN_MS = 60L * 60L * 1_000L
    }
}
