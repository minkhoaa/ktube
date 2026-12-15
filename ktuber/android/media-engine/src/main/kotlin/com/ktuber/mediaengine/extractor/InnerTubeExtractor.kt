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
                clearCache()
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
                clearCache()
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
                clearCache()
            }
        }

        override fun onLost(network: Network) {
            if (activeNetworkHandle.compareAndSet(network.networkHandle, UNSET_HANDLE)) {
                activeTransportMask.set(UNSET_MASK)
                activeIpFingerprint.set(null)
                clearCache()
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

    fun clearCache() {
        cache.clear()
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
        // 0 ms critical path for WATCH: read RAM-cached PoToken / visitorData without locking visitorDataMutex.
        // Only await /sw.js_data (capped at 1.5s) when ANDROID_VR (SHORTS/LIVE, or WATCH fallback) needs it
        // and RAM does not have visitorData yet.
        val cachedPoToken = poTokenProvider.getCachedToken()?.takeIf { bundle ->
            bundle.visitorData.isNotBlank() &&
                BotGuardChallengeParser.isPlausiblePoToken(bundle.poToken)
        }
        var visitorData = cachedPoToken?.visitorData?.trim()?.takeIf { it.isNotBlank() }
            ?: poTokenProvider.getCachedVisitorDataNonBlocking()?.takeIf { it.isNotBlank() }
        val poToken = cachedPoToken?.poToken?.trim()?.takeIf { it.isNotBlank() }
        var visitorDataNetworkLookupAttempted = false

        val profiles = clientConfigStore.getProfilesForRole(role)
        val attemptedClients = ArrayList<String>(profiles.size)
        var lastStatus: String? = null
        var lastReason: String? = null
        var lastError: Throwable? = null
        var sabrFallbackManifest: EngineStreamManifest? = null

        for (profile in profiles) {
            if (visitorData.isNullOrBlank() && profile.clientName == ClientConfigStore.CLIENT_ANDROID_VR) {
                visitorData = poTokenProvider.getCachedVisitorDataNonBlocking()?.takeIf { it.isNotBlank() }
                if (visitorData.isNullOrBlank() && !visitorDataNetworkLookupAttempted) {
                    visitorDataNetworkLookupAttempted = true
                    visitorData = withTimeoutOrNull(VISITOR_DATA_LOOKUP_TIMEOUT_MS) {
                        poTokenProvider.getOrFetchVisitorData()
                    }?.takeIf { it.isNotBlank() }
                }
            }

            attemptedClients.add(profile.clientUsedLabel)
            val startedNanos = System.nanoTime()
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
                val latencyMs = ((System.nanoTime() - startedNanos) / 1_000_000L).coerceAtLeast(0L)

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
                        extractLatencyMs = latencyMs,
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
                            return manifest
                        }
                        // Keep SABR-only / manifest-only result as fallback while trying direct clients.
                        if (sabrFallbackManifest == null && hasAnyPlayableFallback(manifest)) {
                            sabrFallbackManifest = manifest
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

        if (sabrFallbackManifest != null) {
            return sabrFallbackManifest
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
        val hasCompleteAdaptive = manifest.videoStreams.isNotEmpty() && manifest.audioStreams.isNotEmpty()
        val hasProgressive = manifest.progressiveStreams.isNotEmpty()
        val hasLiveManifest = !manifest.hlsManifestUrl.isNullOrBlank() ||
            !manifest.dashManifestUrl.isNullOrBlank()

        return if (role == PlaybackRole.LIVE || manifest.isLive) {
            // Live streams require HLS or DASH manifest URLs (static VOD ranges cannot play live).
            // Falling back here lets ANDROID_VR / ANDROID recover when IOS omits HLS/DASH on Live.
            hasLiveManifest
        } else {
            hasCompleteAdaptive || hasProgressive || hasLiveManifest
        }
    }

    private fun hasAnyPlayableFallback(manifest: EngineStreamManifest): Boolean {
        return !manifest.serverAbrStreamingUrl.isNullOrBlank() ||
            !manifest.hlsManifestUrl.isNullOrBlank() ||
            !manifest.dashManifestUrl.isNullOrBlank() ||
            manifest.videoStreams.isNotEmpty() ||
            manifest.audioStreams.isNotEmpty() ||
            manifest.progressiveStreams.isNotEmpty()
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
