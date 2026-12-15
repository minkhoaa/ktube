package com.ktuber.mediaengine.upstream

import java.util.concurrent.TimeUnit

/** Short-lived redirect targets shared by range sources and optionally across factories. */
class RedirectUrlCache internal constructor(private val clockMs: () -> Long) {
    constructor() : this({ TimeUnit.NANOSECONDS.toMillis(System.nanoTime()) })

    private data class Entry(val url: String, val storedAtMs: Long)

    private val entries = LinkedHashMap<String, Entry>(16, 0.75f, true)

    @Synchronized
    internal fun get(key: String): String? {
        val entry = entries[key] ?: return null
        if (clockMs() - entry.storedAtMs >= TTL_MS) {
            entries.remove(key)
            return null
        }
        return entry.url
    }

    @Synchronized
    internal fun put(key: String, url: String) {
        entries[key] = Entry(url, clockMs())
        if (entries.size > MAX_ENTRIES) entries.remove(entries.keys.first())
    }

    @Synchronized
    internal fun remove(key: String, url: String) {
        // Don't evict a different target learned by a concurrent loader.
        if (entries[key]?.url == url) entries.remove(key)
    }

    private companion object {
        const val MAX_ENTRIES = 64
        const val TTL_MS = 60_000L
    }
}
