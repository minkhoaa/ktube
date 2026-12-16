package com.ktuber.mediaengine.extractor

import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ManifestCacheTest {

    private fun fakeManifest(
        videoId: String,
        expiresAtMs: Long,
        clientUsed: String = "ANDROID_20_10_38",
    ): EngineStreamManifest = EngineStreamManifest(
        videoId = videoId,
        title = "Title $videoId",
        durationMs = 120_000L,
        isLive = false,
        clientUsed = clientUsed,
        userAgent = "ua",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = null,
        videoStreams = emptyList(),
        audioStreams = emptyList(),
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = 1_000L,
        expiresAtMs = expiresAtMs,
        extractLatencyMs = 45L,
        protocol = "h3",
    )

    @Test
    fun lruEvictsLeastRecentlyUsedAtMax60Entries() {
        val now = 10_000L
        val cache = ManifestCache(maxEntries = 60, clockMs = { now })

        for (i in 0 until 60) {
            cache.put("vid_$i", PlaybackRole.WATCH, fakeManifest("vid_$i", expiresAtMs = now + 600_000L))
        }
        assertEquals(60, cache.size())

        // Touch vid_0 so vid_1 becomes the least recently used entry.
        assertNotNull(cache.get("vid_0", PlaybackRole.WATCH))

        // Insert 61st entry -> vid_1 should be evicted while vid_0 remains.
        cache.put("vid_60", PlaybackRole.WATCH, fakeManifest("vid_60", expiresAtMs = now + 600_000L))
        assertEquals(60, cache.size())
        assertNotNull(cache.get("vid_0", PlaybackRole.WATCH))
        assertNull(cache.get("vid_1", PlaybackRole.WATCH))
        assertNotNull(cache.get("vid_60", PlaybackRole.WATCH))
    }

    @Test
    fun ttlExpiresStaleEntriesAndGetAnyRoleFallsThrough() {
        var now = 100_000L
        val cache = ManifestCache(maxEntries = 60, clockMs = { now })

        cache.put("vid_ttl", PlaybackRole.WATCH, fakeManifest("vid_ttl", expiresAtMs = 200_000L, clientUsed = "WATCH_CLIENT"))
        cache.put("vid_ttl", PlaybackRole.SHORTS, fakeManifest("vid_ttl", expiresAtMs = 300_000L, clientUsed = "SHORTS_CLIENT"))

        // Before 200_000: WATCH takes precedence in getAnyRole.
        assertEquals("WATCH_CLIENT", cache.getAnyRole("vid_ttl")?.clientUsed)

        // At 199_999: still valid.
        now = 199_999L
        assertNotNull(cache.get("vid_ttl", PlaybackRole.WATCH))

        // At 200_000: WATCH expires and is evicted; getAnyRole returns SHORTS.
        now = 200_000L
        assertNull(cache.get("vid_ttl", PlaybackRole.WATCH))
        assertEquals("SHORTS_CLIENT", cache.getAnyRole("vid_ttl")?.clientUsed)

        // At 300_000: SHORTS also expires.
        now = 300_000L
        assertNull(cache.getAnyRole("vid_ttl"))
        assertEquals(0, cache.size())
    }

    @Test
    fun failedManifestInvalidationPreservesNewerUrlsAndOtherRoles() {
        val cache = ManifestCache(clockMs = { 0L })
        val failed = fakeManifest("video", 60_000L)
        val fresh = failed.copy(clientUsed = "fresh")
        cache.put("video", PlaybackRole.WATCH, failed)
        cache.put("video", PlaybackRole.SHORTS, failed)
        cache.invalidate(failed, PlaybackRole.WATCH)
        assertNull(cache.get("video", PlaybackRole.WATCH))
        assertSame(failed, cache.get("video", PlaybackRole.SHORTS))
        cache.put("video", PlaybackRole.WATCH, fresh)
        cache.invalidate(failed, PlaybackRole.WATCH)
        assertSame(fresh, cache.get("video", PlaybackRole.WATCH))
    }

    @Test
    fun singleFlightCoalescesConcurrentRequestsAndSeparatesRoles() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val fetchCount = AtomicInteger(0)
        val gate = CompletableDeferred<Unit>()

        try {
            val callers = (1..8).map {
                async {
                    cache.getOrFetch(
                        videoId = "same_video",
                        role = PlaybackRole.WATCH,
                        forceRefresh = false,
                        flightScope = flightScope,
                    ) {
                        val n = fetchCount.incrementAndGet()
                        gate.await()
                        fakeManifest("same_video", expiresAtMs = now + 300_000L, clientUsed = "CALL_$n")
                    }
                }
            }

            // Launch a separate SHORTS fetch for the same videoId; it must NOT coalesce with WATCH.
            val shortsCaller = async {
                cache.getOrFetch(
                    videoId = "same_video",
                    role = PlaybackRole.SHORTS,
                    forceRefresh = false,
                    flightScope = flightScope,
                ) {
                    fakeManifest("same_video", expiresAtMs = now + 300_000L, clientUsed = "ANDROID_VR_1_65_10")
                }
            }

            gate.complete(Unit)
            val watchResults = callers.awaitAll()
            val shortsResult = shortsCaller.await()

            assertEquals(1, fetchCount.get())
            val first = watchResults.first()
            assertEquals("CALL_1", first.clientUsed)
            watchResults.forEach { assertSame(first, it) }
            assertEquals("ANDROID_VR_1_65_10", shortsResult.clientUsed)
        } finally {
            flightScope.cancel()
        }
    }

    @Test
    fun lastCancelledWaiterAbortsFlightAndAllowsNewFetch() = runBlocking {
        val cache = ManifestCache(clockMs = { 0L })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val started = CompletableDeferred<Unit>()
        val cancelled = CompletableDeferred<Unit>()
        try {
            withTimeout(5_000) {
                val first = async {
                    cache.getOrFetch("orphan", PlaybackRole.WATCH, false, flightScope) {
                        try {
                            started.complete(Unit)
                            awaitCancellation()
                        } finally {
                            cancelled.complete(Unit)
                        }
                    }
                }
                started.await()
                val second = async(start = CoroutineStart.UNDISPATCHED) {
                    cache.getOrFetch("orphan", PlaybackRole.WATCH, false, flightScope) { error("Not coalesced") }
                }
                first.cancelAndJoin()
                second.cancelAndJoin()
                cancelled.await()
                assertNull(cache.get("orphan", PlaybackRole.WATCH))
                val fresh = fakeManifest("orphan", 60_000L)
                assertSame(fresh, cache.getOrFetch("orphan", PlaybackRole.WATCH, false, flightScope) { fresh })
            }
        } finally {
            flightScope.cancel()
        }
    }

    @Test
    fun cancellingOneConsumerDoesNotAbortJoinedFlight() = runBlocking {
        val cache = ManifestCache(clockMs = { 0L })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val started = CompletableDeferred<Unit>()
        val result = CompletableDeferred<EngineStreamManifest>()
        try {
            withTimeout(5_000) {
                val first = async {
                    cache.getOrFetch("joined", PlaybackRole.WATCH, false, flightScope) {
                        started.complete(Unit)
                        result.await()
                    }
                }
                started.await()
                val second = async(start = CoroutineStart.UNDISPATCHED) {
                    cache.getOrFetch("joined", PlaybackRole.WATCH, false, flightScope) { error("Not coalesced") }
                }
                first.cancelAndJoin()
                val manifest = fakeManifest("joined", 60_000L)
                result.complete(manifest)
                assertSame(manifest, second.await())
                assertSame(manifest, cache.get("joined", PlaybackRole.WATCH))
            }
        } finally {
            flightScope.cancel()
        }
    }

    @Test
    fun clearCachePreventsPreSwitchInFlightFromPollutingFreshCache() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val wifiStarted = CompletableDeferred<Unit>()
        val allowWifiFinish = CompletableDeferred<Unit>()

        try {
            // 1. Start Wi-Fi fetch (generation 0).
            val wifiFetch = async {
                cache.getOrFetch(
                    videoId = "net_switch_vid",
                    role = PlaybackRole.WATCH,
                    forceRefresh = false,
                    flightScope = flightScope,
                ) {
                    wifiStarted.complete(Unit)
                    allowWifiFinish.await()
                    fakeManifest("net_switch_vid", expiresAtMs = now + 600_000L, clientUsed = "STALE_WIFI")
                }
            }

            wifiStarted.await()

            // 2. Network switches Wi-Fi -> 4G: clearCache() increments generation.
            cache.clear()

            // 3. A new caller fills the cache on the new network.
            val cellularResult = cache.getOrFetch(
                videoId = "net_switch_vid",
                role = PlaybackRole.WATCH,
                forceRefresh = false,
                flightScope = flightScope,
            ) {
                fakeManifest("net_switch_vid", expiresAtMs = now + 600_000L, clientUsed = "FRESH_4G")
            }
            // 4. The waiting caller must also receive the fresh URLs, even if Wi-Fi finishes last.
            allowWifiFinish.complete(Unit)
            assertSame(cellularResult, wifiFetch.await())
            assertEquals("FRESH_4G", cellularResult.clientUsed)
            assertEquals("FRESH_4G", cache.get("net_switch_vid", PlaybackRole.WATCH)?.clientUsed)
        } finally {
            flightScope.cancel()
        }
    }

    @Test
    fun failedSingleFlightPropagatesAndAllowsRetryAndCancelledScopeNeverHangs() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

        try {
            var threw = false
            try {
                cache.getOrFetch("err_vid", PlaybackRole.WATCH, false, flightScope) {
                    throw IllegalStateException("boom")
                }
            } catch (e: IllegalStateException) {
                threw = e.message == "boom"
            }
            assertTrue(threw)

            // Retry succeeds cleanly.
            val recovered = cache.getOrFetch("err_vid", PlaybackRole.WATCH, false, flightScope) {
                fakeManifest("err_vid", expiresAtMs = now + 60_000L, clientUsed = "RECOVERED")
            }
            assertEquals("RECOVERED", recovered.clientUsed)

            // forceRefresh replaces valid cached entry.
            val refreshed = cache.getOrFetch("err_vid", PlaybackRole.WATCH, true, flightScope) {
                fakeManifest("err_vid", expiresAtMs = now + 60_000L, clientUsed = "REFRESHED")
            }
            assertEquals("REFRESHED", refreshed.clientUsed)
        } finally {
            flightScope.cancel()
        }

        // Cancelled flightScope must fail immediately instead of hanging forever.
        var cancelled = false
        try {
            cache.getOrFetch("after_cancel", PlaybackRole.WATCH, false, flightScope) {
                fakeManifest("after_cancel", expiresAtMs = now + 60_000L)
            }
        } catch (_: CancellationException) {
            cancelled = true
        }
        assertTrue(cancelled)
    }

    @Test
    fun forceRefreshPreventsOlderSlowFetchFromOverwritingNewerResult() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val slowStarted = CompletableDeferred<Unit>()
        val allowSlowFinish = CompletableDeferred<Unit>()

        try {
            val slowFetch = async {
                cache.getOrFetch("race_vid", PlaybackRole.WATCH, forceRefresh = false, flightScope = flightScope) {
                    slowStarted.complete(Unit)
                    allowSlowFinish.await()
                    fakeManifest("race_vid", expiresAtMs = now + 600_000L, clientUsed = "OLD_SLOW")
                }
            }
            slowStarted.await()

            // Concurrent forceRefresh completes immediately and caches NEW_FAST.
            val fresh = cache.getOrFetch("race_vid", PlaybackRole.WATCH, forceRefresh = true, flightScope = flightScope) {
                fakeManifest("race_vid", expiresAtMs = now + 600_000L, clientUsed = "NEW_FAST")
            }
            assertEquals("NEW_FAST", fresh.clientUsed)
            assertEquals("NEW_FAST", cache.get("race_vid", PlaybackRole.WATCH)?.clientUsed)

            // Now let the superseded slow fetch finish; it must NOT overwrite NEW_FAST in LRU!
            allowSlowFinish.complete(Unit)
            assertEquals("OLD_SLOW", slowFetch.await().clientUsed)
            assertEquals("NEW_FAST", cache.get("race_vid", PlaybackRole.WATCH)?.clientUsed)
        } finally {
            flightScope.cancel()
        }
    }
}
