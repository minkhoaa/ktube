package com.ktuber.mediaengine.upstream

import java.util.concurrent.TimeUnit

class RedirectUrlCache internal constructor(private val clockMs: () -> Long) {
    constructor() : this({ TimeUnit.NANOSECONDS.toMillis(System.nanoTime()) })

    internal var currentNetworkEpoch: () -> Long = { 0L }
    private data class Entry(val url: String, val storedAtMs: Long, val networkEpoch: Long)

    private val entries = LinkedHashMap<String, Entry>(16, 0.75f, true)

    @Synchronized
    internal fun get(key: String, epoch: Long = currentNetworkEpoch()): String? {
        val entry = entries[key] ?: return null
        if (entry.networkEpoch != epoch) return null
        if (clockMs() - entry.storedAtMs >= TTL_MS) {
            entries.remove(key)
            return null
        }
        return entry.url
    }

    @Synchronized
    internal fun put(key: String, url: String, epoch: Long = currentNetworkEpoch()) {
        if (epoch != currentNetworkEpoch()) return
        entries[key] = Entry(url, clockMs(), epoch)
        if (entries.size > MAX_ENTRIES) entries.remove(entries.keys.first())
    }

    @Synchronized
    internal fun remove(key: String, url: String, epoch: Long = currentNetworkEpoch()) {
        val entry = entries[key] ?: return
        if (entry.networkEpoch == epoch && entry.url == url) entries.remove(key)
    }

    private companion object {
        const val MAX_ENTRIES = 64
        const val TTL_MS = 60_000L
    }
}
