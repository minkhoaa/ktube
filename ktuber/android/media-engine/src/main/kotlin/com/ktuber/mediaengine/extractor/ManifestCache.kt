package com.ktuber.mediaengine.extractor

import java.io.IOException
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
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

    private class InFlightEntry(val generation: Long) {
        val deferred = CompletableDeferred<EngineStreamManifest>()
        lateinit var job: Job
        var waiterCount = 0 // guarded by lock
    }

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

    fun invalidate(manifest: EngineStreamManifest, role: PlaybackRole) {
        val key = CacheKey(manifest.videoId, role)
        synchronized(lock) {
            // A delayed player error must not evict a newer refresh of the same video.
            if (lru[key] === manifest) lru.remove(key)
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
        // Rejoin the current network's flight after a switch, including for coalesced
        // callers. Bound retries if the network is flapping.
        repeat(2) { attempt ->
            val manifest = fetchOnce(
                CacheKey(videoId, role), forceRefresh && attempt == 0, flightScope, fetcher,
            )
            if (manifest != null) return manifest
        }
        throw IOException("Network changed repeatedly while fetching manifest")
    }

    private suspend fun fetchOnce(
        key: CacheKey,
        forceRefresh: Boolean,
        flightScope: CoroutineScope,
        fetcher: suspend () -> EngineStreamManifest,
    ): EngineStreamManifest? {
        val entry = synchronized(lock) {
            val fetchGen = generation.get()
            val cached = lru[key]
            if (!forceRefresh && cached != null && clockMs() < cached.expiresAtMs) return cached
            lru.remove(key)
            val existing = inFlight[key]
            val flight = if (!forceRefresh && existing != null && existing.generation == fetchGen) {
                existing
            } else {
                InFlightEntry(fetchGen).also {
                    inFlight[key] = it
                    initializeFlight(key, it, flightScope, fetcher)
                }
            }
            flight.waiterCount++
            flight
        }

        try {
            entry.job.start()
            val result = entry.deferred.await()
            return result.takeIf { generation.get() == entry.generation }
        } finally {
            val orphaned = synchronized(lock) {
                entry.waiterCount--
                (entry.waiterCount == 0 && !entry.deferred.isCompleted).also { orphaned ->
                    // A new caller must never join a flight we are about to cancel.
                    if (orphaned && inFlight[key] === entry) inFlight.remove(key)
                }
            }
            if (orphaned) entry.job.cancel()
        }
    }

    private fun initializeFlight(
        key: CacheKey,
        entry: InFlightEntry,
        scope: CoroutineScope,
        fetcher: suspend () -> EngineStreamManifest,
    ) {
        entry.job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                val manifest = fetcher()
                synchronized(lock) {
                    // A detached flight (network switch, force refresh or no consumers) cannot cache.
                    if (inFlight[key] === entry) {
                        lru[key] = manifest
                        inFlight.remove(key)
                    }
                }
                entry.deferred.complete(manifest)
            } catch (t: Throwable) {
                synchronized(lock) { if (inFlight[key] === entry) inFlight.remove(key) }
                entry.deferred.completeExceptionally(t)
            }
        }
        entry.job.invokeOnCompletion { cause ->
            // Also handles cancellation before the lazy job ever ran.
            if (!entry.deferred.isCompleted) {
                synchronized(lock) { if (inFlight[key] === entry) inFlight.remove(key) }
                entry.deferred.completeExceptionally(
                    cause ?: CancellationException("Manifest fetch scope cancelled"),
                )
            }
        }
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
