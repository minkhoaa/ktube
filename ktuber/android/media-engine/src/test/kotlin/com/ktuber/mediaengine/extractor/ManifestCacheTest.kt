package com.ktuber.mediaengine.extractor

import java.io.IOException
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

        assertNotNull(cache.get("vid_0", PlaybackRole.WATCH))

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

        assertEquals("WATCH_CLIENT", cache.getAnyRole("vid_ttl")?.clientUsed)

        now = 199_999L
        assertNotNull(cache.get("vid_ttl", PlaybackRole.WATCH))

        now = 200_000L
        assertNull(cache.get("vid_ttl", PlaybackRole.WATCH))
        assertEquals("SHORTS_CLIENT", cache.getAnyRole("vid_ttl")?.clientUsed)

        now = 300_000L
        assertNull(cache.getAnyRole("vid_ttl"))
        assertEquals(0, cache.size())
    }

    @Test
    fun watchRejectionOnlyInvalidatesIdenticalLiveAliasForSameIntent() {
        val cache = ManifestCache(clockMs = { 1_000L })
        val rejected = fakeManifest("live", 90_000L).copy(broadcastLifecycle = BroadcastLifecycle.LIVE_ACTIVE)
        val audio = rejected.copy(playbackIntent = PlaybackIntent.EXPLICIT_AUDIO_ONLY)
        cache.put("live", PlaybackRole.LIVE, rejected)
        cache.put("live", PlaybackRole.LIVE, audio)
        cache.put("live", PlaybackRole.SHORTS, rejected)
        cache.invalidate(rejected, PlaybackRole.WATCH)
        assertNull(cache.get("live", PlaybackRole.LIVE))
        assertSame(audio, cache.get("live", PlaybackRole.LIVE, audio.playbackIntent))
        assertSame(rejected, cache.get("live", PlaybackRole.SHORTS))
        val replacement = rejected.copy()
        cache.put("live", PlaybackRole.LIVE, replacement)
        cache.invalidate(rejected, PlaybackRole.WATCH)
        assertSame(replacement, cache.get("live", PlaybackRole.LIVE))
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

            cache.clear()

            val cellularResult = cache.getOrFetch(
                videoId = "net_switch_vid",
                role = PlaybackRole.WATCH,
                forceRefresh = false,
                flightScope = flightScope,
            ) {
                fakeManifest("net_switch_vid", expiresAtMs = now + 600_000L, clientUsed = "FRESH_4G")
            }
            allowWifiFinish.complete(Unit)
            assertSame(cellularResult, wifiFetch.await())
            assertEquals("FRESH_4G", cellularResult.clientUsed)
            assertEquals("FRESH_4G", cache.get("net_switch_vid", PlaybackRole.WATCH)?.clientUsed)
        } finally {
            flightScope.cancel()
        }
    }

    @Test
    fun disconnectedWifiWaitersRejoinCellularButCurrentNetworkErrorsAreNotRetried() = runBlocking {
        val cache = ManifestCache(clockMs = { 10_000L })
        val wifiStarted = CompletableDeferred<Unit>()
        val wifi = CompletableDeferred<Unit>()
        val requests = AtomicInteger()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val waiters = List(2) {
                async(start = CoroutineStart.UNDISPATCHED) {
                    cache.getOrFetch("switch", PlaybackRole.WATCH, false, scope) {
                        requests.incrementAndGet()
                        wifiStarted.complete(Unit)
                        wifi.await()
                        throw InnerTubeException(
                            "switch", "NETWORK_ERROR", "Wi-Fi disconnected", listOf("ANDROID"),
                            cause = IOException("Connection reset"),
                        )
                    }
                }
            }
            wifiStarted.await()
            cache.clear()
            val fresh = cache.getOrFetch("switch", PlaybackRole.WATCH, false, scope) {
                fakeManifest("switch", 100_000L)
            }
            wifi.complete(Unit)
            waiters.awaitAll().forEach { assertSame(fresh, it) }
            assertEquals(1, requests.get())

            val error = IOException("still offline")
            val failure = runCatching {
                cache.getOrFetch("switch", PlaybackRole.WATCH, true, scope) {
                    requests.incrementAndGet()
                    throw error
                }
            }.exceptionOrNull()
            assertTrue(failure is IOException)
            assertEquals(error.message, failure?.message)
            assertEquals(2, requests.get())
        } finally {
            scope.cancel()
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

            val recovered = cache.getOrFetch("err_vid", PlaybackRole.WATCH, false, flightScope) {
                fakeManifest("err_vid", expiresAtMs = now + 60_000L, clientUsed = "RECOVERED")
            }
            assertEquals("RECOVERED", recovered.clientUsed)

            val refreshed = cache.getOrFetch("err_vid", PlaybackRole.WATCH, true, flightScope) {
                fakeManifest("err_vid", expiresAtMs = now + 60_000L, clientUsed = "REFRESHED")
            }
            assertEquals("REFRESHED", refreshed.clientUsed)
        } finally {
            flightScope.cancel()
        }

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

            val fresh = cache.getOrFetch("race_vid", PlaybackRole.WATCH, forceRefresh = true, flightScope = flightScope) {
                fakeManifest("race_vid", expiresAtMs = now + 600_000L, clientUsed = "NEW_FAST")
            }
            assertEquals("NEW_FAST", fresh.clientUsed)
            assertEquals("NEW_FAST", cache.get("race_vid", PlaybackRole.WATCH)?.clientUsed)

            allowSlowFinish.complete(Unit)
            assertEquals("OLD_SLOW", slowFetch.await().clientUsed)
            assertEquals("NEW_FAST", cache.get("race_vid", PlaybackRole.WATCH)?.clientUsed)
        } finally {
            flightScope.cancel()
        }
    }

    @Test
    fun clearCancelsInFlightJobsImmediatelyAndRejoinsOnStaleHttpError() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val flightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val started = CompletableDeferred<Unit>()
        val cancelled = CompletableDeferred<Boolean>()
        val attempts = AtomicInteger(0)

        try {
            val caller = async {
                cache.getOrFetch("cancel_on_clear", PlaybackRole.WATCH, false, flightScope) {
                    val attempt = attempts.incrementAndGet()
                    if (attempt == 1) {
                        started.complete(Unit)
                        try {
                            kotlinx.coroutines.awaitCancellation()
                        } catch (ce: CancellationException) {
                            cancelled.complete(true)
                            throw ce
                        }
                    }
                    fakeManifest("cancel_on_clear", expiresAtMs = now + 600_000L, clientUsed = "FRESH_AFTER_CLEAR")
                }
            }
            started.await()
            cache.clear()
            assertTrue("clear() must cancel dead-network in-flight job immediately", cancelled.await())
            val res = caller.await()
            assertEquals("FRESH_AFTER_CLEAR", res.clientUsed)
            assertEquals(2, attempts.get())
        } finally {
            flightScope.cancel()
        }

        val staleStarted = CompletableDeferred<Unit>()
        val allowStaleFail = CompletableDeferred<Unit>()
        val staleAttempts = AtomicInteger(0)
        val staleScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val caller = async {
                cache.getOrFetch("stale_parse_err", PlaybackRole.WATCH, false, staleScope) {
                    if (staleAttempts.incrementAndGet() == 1) {
                        staleStarted.complete(Unit)
                        allowStaleFail.await()
                        throw InnerTubeException("stale_parse_err", "PARSE_ERROR", "Captive portal HTML", listOf("VISIONOS"))
                    }
                    fakeManifest("stale_parse_err", expiresAtMs = now + 600_000L, clientUsed = "REJOINED")
                }
            }
            staleStarted.await()
            cache.clear()
            allowStaleFail.complete(Unit)
            assertEquals("REJOINED", caller.await().clientUsed)
            assertEquals(2, staleAttempts.get())
        } finally {
            staleScope.cancel()
        }
    }

    @Test
    fun excludedClientsNeverReturnMatchingCachedManifestOnAttemptOrNetworkSwitch() = runBlocking {
        val now = 10_000L
        val cache = ManifestCache(clockMs = { now })
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val bad = fakeManifest("excl_vid", expiresAtMs = now + 600_000L, clientUsed = "VISIONOS_1_02")
            cache.put("excl_vid", PlaybackRole.WATCH, bad)
            val result = cache.getOrFetch(
                videoId = "excl_vid",
                role = PlaybackRole.WATCH,
                forceRefresh = false,
                flightScope = scope,
                excludedClients = setOf("VISIONOS_1_02"),
            ) {
                fakeManifest("excl_vid", expiresAtMs = now + 600_000L, clientUsed = "IOS_PRODUCER_0_147_945")
            }
            assertEquals("IOS_PRODUCER_0_147_945", result.clientUsed)
        } finally {
            scope.cancel()
        }
    }
}
