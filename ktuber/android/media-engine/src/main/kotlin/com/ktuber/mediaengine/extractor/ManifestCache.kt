package com.ktuber.mediaengine.extractor

import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Thread-safe LRU (max 60 entries) + TTL + single-flight coalescing cache for InnerTube manifests.
 *
 * Keyed by `(videoId, role)` with a monotonic generation counter bumped on `clearCache()`,
 * ensuring an in-flight fetch started on Wi-Fi never contaminates the cache after a switch to 4G.
 */
internal class ManifestCache(
    private val maxEntries: Int = MAX_ENTRIES,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    data class CacheKey(val videoId: String, val role: PlaybackRole)

    private data class InFlightEntry(
        val generation: Long,
        val deferred: CompletableDeferred<EngineStreamManifest>,
    )

    private val lock = Any()
    private val generation = AtomicLong(0L)

    // Access-ordered LinkedHashMap implements O(1) LRU eviction.
    private val lru = object : LinkedHashMap<CacheKey, EngineStreamManifest>(
        maxEntries + 4,
        0.75f,
        true,
    ) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<CacheKey, EngineStreamManifest>?): Boolean {
            return size > maxEntries
        }
    }

    private val inFlight = HashMap<CacheKey, InFlightEntry>()

    fun get(videoId: String, role: PlaybackRole): EngineStreamManifest? {
        val now = clockMs()
        val key = CacheKey(videoId, role)
        synchronized(lock) {
            val cached = lru[key] ?: return null
            if (now >= cached.expiresAtMs) {
                lru.remove(key)
                return null
            }
            return cached
        }
    }

    fun getAnyRole(videoId: String): EngineStreamManifest? {
        val now = clockMs()
        synchronized(lock) {
            for (role in ROLE_LOOKUP_ORDER) {
                val key = CacheKey(videoId, role)
                val cached = lru[key] ?: continue
                if (now >= cached.expiresAtMs) {
                    lru.remove(key)
                } else {
                    return cached
                }
            }
            return null
        }
    }

    fun put(videoId: String, role: PlaybackRole, manifest: EngineStreamManifest) {
        synchronized(lock) {
            lru[CacheKey(videoId, role)] = manifest
        }
    }

    fun size(): Int = synchronized(lock) { lru.size }

    fun clear() {
        synchronized(lock) {
            generation.incrementAndGet()
            lru.clear()
            inFlight.clear()
        }
    }

    /**
     * Coalesces concurrent requests for the same `(videoId, role)` into a single network fetch.
     * The fetch runs on [flightScope] so cancelling one awaiting caller never aborts other joiners.
     */
    suspend fun getOrFetch(
        videoId: String,
        role: PlaybackRole,
        forceRefresh: Boolean,
        flightScope: CoroutineScope,
        fetcher: suspend () -> EngineStreamManifest,
    ): EngineStreamManifest {
        val key = CacheKey(videoId, role)
        val deferredToAwait: CompletableDeferred<EngineStreamManifest>
        var shouldLaunch = false
        var fetchGen = 0L

        synchronized(lock) {
            val now = clockMs()
            if (!forceRefresh) {
                val cached = lru[key]
                if (cached != null) {
                    if (now < cached.expiresAtMs) {
                        return cached
                    } else {
                        lru.remove(key)
                    }
                }
                val existing = inFlight[key]
                if (existing != null && existing.generation == generation.get()) {
                    deferredToAwait = existing.deferred
                } else {
                    fetchGen = generation.get()
                    deferredToAwait = CompletableDeferred()
                    inFlight[key] = InFlightEntry(fetchGen, deferredToAwait)
                    shouldLaunch = true
                }
            } else {
                lru.remove(key)
                fetchGen = generation.get()
                deferredToAwait = CompletableDeferred()
                inFlight[key] = InFlightEntry(fetchGen, deferredToAwait)
                shouldLaunch = true
            }
        }

        if (shouldLaunch) {
            val job = flightScope.launch {
                try {
                    val manifest = fetcher()
                    synchronized(lock) {
                        // Guard against BOTH post-clearCache() stale results AND older fetches superseded
                        // by a concurrent forceRefresh() for the same key.
                        val isStillActiveFlight = inFlight[key]?.deferred === deferredToAwait
                        if (isStillActiveFlight && generation.get() == fetchGen) {
                            lru[key] = manifest
                        }
                        if (isStillActiveFlight) {
                            inFlight.remove(key)
                        }
                    }
                    deferredToAwait.complete(manifest)
                } catch (t: Throwable) {
                    synchronized(lock) {
                        if (inFlight[key]?.deferred === deferredToAwait) {
                            inFlight.remove(key)
                        }
                    }
                    deferredToAwait.completeExceptionally(t)
                }
            }
            job.invokeOnCompletion { cause ->
                if (!deferredToAwait.isCompleted) {
                    synchronized(lock) {
                        if (inFlight[key]?.deferred === deferredToAwait) {
                            inFlight.remove(key)
                        }
                    }
                    deferredToAwait.completeExceptionally(
                        cause ?: CancellationException("Manifest fetch scope cancelled"),
                    )
                }
            }
        }

        return deferredToAwait.await()
    }

    companion object {
        const val MAX_ENTRIES = 60
        private val ROLE_LOOKUP_ORDER = arrayOf(
            PlaybackRole.WATCH,
            PlaybackRole.SHORTS,
            PlaybackRole.LIVE,
        )
    }
}
