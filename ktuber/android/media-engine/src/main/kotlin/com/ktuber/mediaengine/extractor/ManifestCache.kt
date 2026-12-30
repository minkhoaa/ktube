package com.ktuber.mediaengine.extractor

import java.io.IOException
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

internal class ManifestCache(
    private val maxEntries: Int = MAX_ENTRIES,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    data class CacheKey(val videoId: String, val role: PlaybackRole, val intent: PlaybackIntent = PlaybackIntent.VIDEO_AUDIO)

    private class InFlightEntry(val generation: Long, val clientEpoch: Long) {
        val deferred = CompletableDeferred<EngineStreamManifest>()
        lateinit var job: Job
        var waiterCount = 0
    }

    private val lock = Any()
    private val generation = AtomicLong(0L)
    private var clientInvalidationEpoch = 0L
    private val invalidatedClientEpoch = HashMap<String, Long>()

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

    fun get(videoId: String, role: PlaybackRole, intent: PlaybackIntent = PlaybackIntent.VIDEO_AUDIO): EngineStreamManifest? {
        val now = clockMs()
        val key = CacheKey(videoId, role, intent)
        synchronized(lock) {
            val cached = lru[key] ?: return null
            if (!cached.isReusable(now)) {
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
                if (!cached.isReusable(now)) {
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
            require(videoId == manifest.videoId)
            val key = CacheKey(videoId, role, manifest.playbackIntent)
            if (manifest.isReusable(clockMs())) lru[key] = manifest else lru.remove(key)
        }
    }

    fun invalidate(manifest: EngineStreamManifest, role: PlaybackRole) {
        val key = CacheKey(manifest.videoId, role, manifest.playbackIntent)
        synchronized(lock) {
            if (role == PlaybackRole.WATCH && manifest.isActiveLive) {
                val live = key.copy(role = PlaybackRole.LIVE)
                if (lru[live] === manifest) lru.remove(live)
            }
            if (lru[key] === manifest) lru.remove(key)
        }
    }

    fun invalidateClient(clientUsed: String) {
        val normalized = ClientConfigStore.resolveClientName(clientUsed)
        synchronized(lock) {
            clientInvalidationEpoch++
            invalidatedClientEpoch[normalized] = clientInvalidationEpoch
            val iterator = lru.entries.iterator()
            while (iterator.hasNext()) {
                val cached = iterator.next().value
                if (cached.clientUsed == clientUsed ||
                    ClientConfigStore.resolveClientName(cached.clientUsed) == normalized
                ) {
                    iterator.remove()
                }
            }
        }
    }

    private fun isClientInvalidatedSince(clientUsed: String, sinceEpoch: Long): Boolean {
        val normalized = ClientConfigStore.resolveClientName(clientUsed)
        return (invalidatedClientEpoch[normalized] ?: 0L) > sinceEpoch
    }

    fun size(): Int = synchronized(lock) { lru.size }

    fun clear() {
        val jobsToCancel: List<Job>
        synchronized(lock) {
            generation.incrementAndGet()
            lru.clear()
            jobsToCancel = inFlight.values.map { it.job }
            inFlight.clear()
        }
        jobsToCancel.forEach { it.cancel(CancellationException("ManifestCache cleared")) }
    }

    suspend fun getOrFetch(
        videoId: String,
        role: PlaybackRole,
        forceRefresh: Boolean,
        flightScope: CoroutineScope,
        intent: PlaybackIntent = PlaybackIntent.VIDEO_AUDIO,
        excludedClients: Set<String> = emptySet(),
        fetcher: suspend () -> EngineStreamManifest,
    ): EngineStreamManifest {
        repeat(2) { attempt ->
            val manifest = fetchOnce(
                CacheKey(videoId, role, intent), forceRefresh && attempt == 0, flightScope, excludedClients, fetcher,
            )
            if (manifest != null) return manifest
        }
        throw IOException("Network changed repeatedly while fetching manifest")
    }

    private suspend fun fetchOnce(
        key: CacheKey,
        forceRefresh: Boolean,
        flightScope: CoroutineScope,
        excludedClients: Set<String>,
        fetcher: suspend () -> EngineStreamManifest,
    ): EngineStreamManifest? {
        val entry = synchronized(lock) {
            val fetchGen = generation.get()
            val startClientEpoch = clientInvalidationEpoch
            val cached = lru[key]
            val excludedHit = cached != null && (
                cached.clientUsed in excludedClients ||
                    ClientConfigStore.resolveClientName(cached.clientUsed) in excludedClients
                )
            if (!forceRefresh && !excludedHit && cached != null && cached.isReusable(clockMs())) return cached
            lru.remove(key)
            val existing = inFlight[key]
            val flight = if (!forceRefresh && excludedClients.isEmpty() && existing != null &&
                existing.generation == fetchGen && existing.clientEpoch == startClientEpoch
            ) {
                existing
            } else {
                InFlightEntry(fetchGen, startClientEpoch).also {
                    inFlight[key] = it
                    initializeFlight(key, it, flightScope, fetcher)
                }
            }
            flight.waiterCount++
            flight
        }

        try {
            entry.job.start()
            val result = try {
                entry.deferred.await()
            } catch (failure: Exception) {
                if (generation.get() != entry.generation) return null
                throw failure
            }
            return synchronized(lock) {
                if (generation.get() != entry.generation ||
                    isClientInvalidatedSince(result.clientUsed, entry.clientEpoch)
                ) {
                    null
                } else {
                    result
                }
            }
        } finally {
            val orphaned = synchronized(lock) {
                entry.waiterCount--
                (entry.waiterCount == 0 && !entry.deferred.isCompleted).also { orphaned ->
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
                if (manifest.videoId != key.videoId) throw IOException("Response video identity mismatch")
                synchronized(lock) {
                    val clientInvalidated = isClientInvalidatedSince(manifest.clientUsed, entry.clientEpoch)
                    if (inFlight[key] === entry) {
                        if (!clientInvalidated && manifest.isReusable(clockMs())) lru[key] = manifest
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
