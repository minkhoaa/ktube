package com.ktuber.mediaengine.extractor

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.util.Log
import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Role-split InnerTube `/youtubei/v1/player` extractor with:
 * - Client role splitting (`WATCH`: ANDROID 20.10.38 -> IOS 20.10.4 -> ANDROID_VR 1.65.10;
 *   `SHORTS`/`LIVE`: ANDROID_VR 1.65.10 -> ANDROID 20.10.38 -> IOS 20.10.4).
 * - Runtime/remote client version override via `ClientConfigStore`.
 * - LRU (60) + `expire=` (-15m) + single-flight coalescing cache.
 * - Automatic `clearCache()` via `ConnectivityManager.NetworkCallback` on Wi-Fi <-> 4G switches.
 * - Instant dual-socket prewarm (`prewarmDualSockets(rr*.googlevideo.com)`) on manifest ready.
 */
class InnerTubeExtractor(
    context: Context,
    private val httpEngine: UnifiedHttpEngine,
    private val poTokenProvider: PoTokenProvider,
) {
    private val appContext: Context = context.applicationContext
    private val clientConfigStore = ClientConfigStore(appContext)
    private val cache = ManifestCache()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val released = AtomicBoolean(false)

    private val connectivityManager: ConnectivityManager? = try {
        appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    } catch (_: Throwable) {
        null
    }
    private val activeNetworkHandle = AtomicLong(UNSET_HANDLE)
    private val activeTransportMask = AtomicInteger(UNSET_MASK)
    private val activeIpFingerprint = AtomicReference<Set<String>?>(null)
    private val networkCallbackRegistered = AtomicBoolean(false)

    internal var playerEndpointUrl: String = ClientConfigStore.PLAYER_ENDPOINT_URL

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            val handle = network.networkHandle
            val previous = activeNetworkHandle.getAndSet(handle)
            if (previous != UNSET_HANDLE && previous != handle) {
                Log.i(TAG, "Network changed ($previous -> $handle); clearing IP-bound manifest cache")
                activeTransportMask.set(UNSET_MASK)
                activeIpFingerprint.set(null)
                clearNetworkCaches()
            } else if (previous == UNSET_HANDLE) {
                // A probe attempted before connectivity was available should not be deduplicated.
                httpEngine.resetPrewarmRateLimiter()
            }
        }

        override fun onCapabilitiesChanged(
            network: Network,
            networkCapabilities: NetworkCapabilities,
        ) {
            if (network.networkHandle != activeNetworkHandle.get()) return
            val mask = computeTransportMask(networkCapabilities)
            val prevMask = activeTransportMask.getAndSet(mask)
            if (prevMask != UNSET_MASK && prevMask != mask) {
                Log.i(TAG, "Transport capabilities changed ($prevMask -> $mask); clearing manifest cache")
                clearNetworkCaches()
            }
        }

        override fun onLinkPropertiesChanged(
            network: Network,
            linkProperties: LinkProperties,
        ) {
            if (network.networkHandle != activeNetworkHandle.get()) return
            val addresses = extractRoutableAddresses(linkProperties)
            if (addresses.isEmpty()) return
            val prev = activeIpFingerprint.getAndSet(addresses)
            if (prev != null && prev != addresses) {
                Log.i(TAG, "Active network IP addresses changed; clearing IP-bound manifest cache")
                clearNetworkCaches()
            }
        }

        override fun onLost(network: Network) {
            if (activeNetworkHandle.compareAndSet(network.networkHandle, UNSET_HANDLE)) {
                activeTransportMask.set(UNSET_MASK)
                activeIpFingerprint.set(null)
                clearNetworkCaches()
            }
        }
    }

    init {
        registerNetworkChangeCallback()
    }

    suspend fun getManifest(
        videoId: String,
        role: PlaybackRole = PlaybackRole.WATCH,
        forceRefresh: Boolean = false,
    ): EngineStreamManifest {
        if (released.get()) {
            throw CancellationException("InnerTubeExtractor has been released")
        }
        val cleanVideoId = videoId.trim()
        require(cleanVideoId.isNotEmpty()) { "videoId must not be blank" }

        val manifest = cache.getOrFetch(
            videoId = cleanVideoId,
            role = role,
            forceRefresh = forceRefresh,
            flightScope = scope,
        ) {
            fetchWithRoleFallback(cleanVideoId, role)
        }

        // Immediately warm dual QUIC/TCP+TLS sockets to the resolved rr*.googlevideo.com edge host.
        prewarmManifestHost(manifest)
        return manifest
    }

    fun prefetchManifest(videoId: String, role: PlaybackRole = PlaybackRole.WATCH) {
        if (released.get()) return
        val cleanVideoId = videoId.trim()
        if (cleanVideoId.isEmpty()) return
        val cached = cache.get(cleanVideoId, role)
        if (cached != null) {
            prewarmManifestHost(cached)
            return
        }

        scope.launch {
            try {
                getManifest(cleanVideoId, role, forceRefresh = false)
            } catch (t: Throwable) {
                if (t !is CancellationException) {
                    Log.w(TAG, "Prefetch failed for $cleanVideoId ($role): ${t.message}")
                }
            }
        }
    }

    fun getCachedManifest(videoId: String, role: PlaybackRole): EngineStreamManifest? {
        val cleanVideoId = videoId.trim()
        if (cleanVideoId.isEmpty()) return null
        return cache.get(cleanVideoId, role)
    }

    fun getCachedManifest(videoId: String): EngineStreamManifest? {
        val cleanVideoId = videoId.trim()
        if (cleanVideoId.isEmpty()) return null
        return cache.getAnyRole(cleanVideoId)
    }

    internal fun invalidateManifest(manifest: EngineStreamManifest, role: PlaybackRole) {
        cache.invalidate(manifest, role)
    }

    fun clearCache() {
        cache.clear()
    }

    private fun clearNetworkCaches() {
        httpEngine.resetPrewarmRateLimiter()
        clearCache()
    }

    fun release() {
        if (!released.compareAndSet(false, true)) return
        unregisterNetworkChangeCallback()
        cache.clear()
        scope.cancel()
    }

    fun applyRemoteClientConfig(rawJson: String): Boolean {
        return clientConfigStore.applyRemoteConfigJson(rawJson)
    }

    private suspend fun fetchWithRoleFallback(
        videoId: String,
        role: PlaybackRole,
    ): EngineStreamManifest {
        val startedNanos = System.nanoTime()
        // Only await /sw.js_data when the ANDROID_VR fallback needs it and RAM has no visitorData.
        val cachedPoToken = poTokenProvider.getCachedToken()?.takeIf { bundle ->
            bundle.visitorData.isNotBlank() &&
                BotGuardChallengeParser.isPlausiblePoToken(bundle.poToken)
        }
        var visitorData = cachedPoToken?.visitorData?.trim()?.takeIf { it.isNotBlank() }
            ?: poTokenProvider.getCachedVisitorDataNonBlocking()?.takeIf { it.isNotBlank() }
        val poToken = cachedPoToken?.poToken?.trim()?.takeIf { it.isNotBlank() }
        var visitorDataWaitMs = 0L

        val profiles = clientConfigStore.getProfilesForRole(role)
        val attemptedClients = ArrayList<String>(profiles.size)
        var lastStatus: String? = null
        var lastReason: String? = null
        var lastError: Throwable? = null
        var partialFallback: EngineStreamManifest? = null

        fun withWaterfallTelemetry(manifest: EngineStreamManifest) = manifest.copy(
            extractLatencyMs = (System.nanoTime() - startedNanos) / 1_000_000L,
            visitorDataWaitMs = visitorDataWaitMs,
            attemptedClients = attemptedClients.toList(),
        )

        for (profile in profiles) {
            if (visitorData.isNullOrBlank() && profile.clientName == ClientConfigStore.CLIENT_ANDROID_VR) {
                visitorData = poTokenProvider.getCachedVisitorDataNonBlocking()?.takeIf { it.isNotBlank() }
                if (visitorData.isNullOrBlank()) {
                    val lookupStartedNanos = System.nanoTime()
                    visitorData = withTimeoutOrNull(VISITOR_DATA_LOOKUP_TIMEOUT_MS) {
                        poTokenProvider.getOrFetchVisitorData()
                    }?.takeIf { it.isNotBlank() }
                    visitorDataWaitMs = (System.nanoTime() - lookupStartedNanos) / 1_000_000L
                }
            }

            attemptedClients.add(profile.clientUsedLabel)
            try {
                val headers = clientConfigStore.buildPlayerRequestHeaders(
                    profile = profile,
                    visitorData = visitorData,
                )
                val body = clientConfigStore.buildPlayerRequestBody(
                    videoId = videoId,
                    profile = profile,
                    visitorData = visitorData,
                    poToken = poToken,
                )
                val response = httpEngine.postJson(
                    url = playerEndpointUrl,
                    headers = headers,
                    body = body,
                )
                if (response.statusCode !in 200..299 || response.bodyBytes.isEmpty()) {
                    lastStatus = "HTTP_${response.statusCode}"
                    lastReason = "HTTP status ${response.statusCode}"
                    continue
                }

                when (
                    val parsed = InnerTubeParser.parsePlayerResponse(
                        videoId = videoId,
                        rawJsonBytes = response.bodyBytes,
                        clientUsed = profile.clientUsedLabel,
                        userAgent = profile.userAgent,
                        protocol = response.protocol,
                        extractLatencyMs = 0L,
                        visitorDataUsed = visitorData,
                    )
                ) {
                    is ParsePlayerResult.Unplayable -> {
                        lastStatus = parsed.status
                        lastReason = parsed.reason
                    }
                    is ParsePlayerResult.Success -> {
                        val manifest = parsed.manifest
                        if (isPreferredPlayableManifest(manifest, role)) {
                            return withWaterfallTelemetry(manifest)
                        }
                        // Only direct, single-stream VOD is a usable last resort with SABR disabled.
                        if (partialFallback == null && role != PlaybackRole.LIVE && !manifest.isLive &&
                            (manifest.videoStreams.any { it.url.isNotBlank() } ||
                                manifest.audioStreams.any { it.url.isNotBlank() })
                        ) {
                            partialFallback = manifest
                        }
                        lastStatus = "NO_DIRECT_STREAMS"
                        lastReason = "Client ${profile.clientUsedLabel} returned no usable direct streams for $role"
                    }
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                lastError = t
                lastStatus = "NETWORK_ERROR"
                lastReason = t.message
                Log.w(TAG, "Client ${profile.clientUsedLabel} failed for $videoId: ${t.message}")
            }
        }

        if (partialFallback != null) {
            return withWaterfallTelemetry(partialFallback)
        }

        throw InnerTubeException(
            videoId = videoId,
            playabilityStatus = lastStatus,
            reason = lastReason,
            attemptedClients = attemptedClients,
            cause = lastError,
        )
    }

    internal fun isPreferredPlayableManifest(
        manifest: EngineStreamManifest,
        role: PlaybackRole,
    ): Boolean {
        if (!manifest.hlsManifestUrl.isNullOrBlank()) return true
        if (manifest.isLive) return !manifest.dashManifestUrl.isNullOrBlank()
        if (role == PlaybackRole.LIVE) return false
        // Only live DASH URLs are supported. VOD DASH is built from direct streams.
        return manifest.progressiveStreams.any { it.url.isNotBlank() } ||
            (manifest.videoStreams.any { it.url.isNotBlank() } &&
                manifest.audioStreams.any { it.url.isNotBlank() })
    }

    private fun prewarmManifestHost(manifest: EngineStreamManifest) {
        val ggcHost = InnerTubeParser.extractPrimaryGgcHost(manifest) ?: return
        httpEngine.prewarmDualSockets(ggcHost)
    }

    private fun registerNetworkChangeCallback() {
        val cm = connectivityManager ?: return
        try {
            cm.registerDefaultNetworkCallback(networkCallback)
            networkCallbackRegistered.set(true)
        } catch (t: Throwable) {
            Log.w(TAG, "Could not register NetworkCallback: ${t.message}")
        }
    }

    private fun unregisterNetworkChangeCallback() {
        if (!networkCallbackRegistered.compareAndSet(true, false)) return
        try {
            connectivityManager?.unregisterNetworkCallback(networkCallback)
        } catch (_: Throwable) {
        }
    }

    private fun computeTransportMask(caps: NetworkCapabilities): Int {
        var mask = 0
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) mask = mask or 1
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) mask = mask or 2
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) mask = mask or 4
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) mask = mask or 8
        return mask
    }

    private fun extractRoutableAddresses(linkProperties: LinkProperties): Set<String> {
        val result = HashSet<String>(4)
        for (linkAddress in linkProperties.linkAddresses) {
            val addr = linkAddress.address ?: continue
            if (addr.isLoopbackAddress || addr.isLinkLocalAddress || addr.isAnyLocalAddress) continue
            addr.hostAddress?.takeIf { it.isNotBlank() }?.let { result.add(it) }
        }
        return result
    }

    companion object {
        private const val TAG = "InnerTubeExtractor"
        private const val UNSET_HANDLE = -1L
        private const val UNSET_MASK = -1
        internal const val VISITOR_DATA_LOOKUP_TIMEOUT_MS = 1_500L
    }
}
