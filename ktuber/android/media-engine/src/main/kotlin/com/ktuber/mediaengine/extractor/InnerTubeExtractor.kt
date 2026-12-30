package com.ktuber.mediaengine.extractor

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.SystemClock
import android.util.Log
import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.TransportRequestPolicy
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.util.concurrent.ConcurrentHashMap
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

internal fun EngineStreamManifest.isCurrentFor(extractor: InnerTubeExtractor): Boolean =
    isCurrent(extractor.currentNetworkEpoch(), extractor.currentContextRevision()) &&
        System.currentTimeMillis() < (authorizationExpiresAtMs ?: expiresAtMs)

internal suspend fun InnerTubeExtractor.preloadManifest(videoId: String, role: PlaybackRole): EngineStreamManifest {
    checkPreloadAllowed()
    val first = getManifest(videoId, role)
    if (first.isCurrentFor(this)) return first
    return getManifest(videoId, role, forceRefresh = true).also {
        if (!it.isCurrentFor(this)) throw java.io.IOException("Playback context changed during preload")
    }
}

class InnerTubeExtractor(
    context: Context,
    private val httpEngine: UnifiedHttpEngine,
    private val poTokenProvider: PoTokenProvider,
) {
    private val appContext: Context = context.applicationContext
    private val contextRevision = AtomicLong()
    private val clientConfigStore = ClientConfigStore(appContext, ::invalidateContext)
    private val cache = ManifestCache()
    private val backoff = PlayerRequestBackoff(appContext)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val released = AtomicBoolean(false)
    private val mediaRejectedClientsUntilMs = ConcurrentHashMap<String, Long>()
    internal var clockMs: () -> Long = { SystemClock.elapsedRealtime() }

    private val connectivityManager: ConnectivityManager? = try {
        appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    } catch (_: Throwable) {
        null
    }
    private val activeNetworkHandle = AtomicLong(UNSET_HANDLE)
    private val activeNetworkEpoch = AtomicLong()
    private val networkRecoveryRevision = AtomicLong()
    @Volatile internal var onValidatedNetwork: ((Long) -> Unit)? = null
    @Volatile internal var validatedEpoch: Long? = null
        private set
    @Volatile internal var validatedRecoveryRevision: Long? = null
        private set
    private val interrupted = AtomicBoolean(false)
    internal val networkEpoch: Long get() = activeNetworkEpoch.get()
    private val activeTransportMask = AtomicInteger(UNSET_MASK)
    private val activeIpFingerprint = AtomicReference<Set<String>?>(null)
    private val networkCallbackRegistered = AtomicBoolean(false)

    internal var playerEndpointUrl: String = ClientConfigStore.PLAYER_ENDPOINT_URL

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            val handle = network.networkHandle
            val previous = activeNetworkHandle.getAndSet(handle)
            if (previous != handle) {
                validatedEpoch = null
                validatedRecoveryRevision = null
            }
            if (previous != UNSET_HANDLE && previous != handle) {
                Log.i(TAG, "Network changed ($previous -> $handle); clearing IP-bound manifest cache")
                activeTransportMask.set(UNSET_MASK)
                activeIpFingerprint.set(null)
                clearNetworkCaches()
            } else if (previous == UNSET_HANDLE) {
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
            val validated = networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            if (!validated) {
                if (validatedEpoch != null) interrupted.set(true)
                validatedEpoch = null
                validatedRecoveryRevision = null
            } else {
                val epoch = currentNetworkEpoch()
                if (validatedEpoch != epoch) {
                    val wasInterrupted = interrupted.getAndSet(false)
                    val revision = if (wasInterrupted) {
                        networkRecoveryRevision.incrementAndGet()
                    } else {
                        currentNetworkRecoveryRevision()
                    }
                    validatedEpoch = epoch
                    validatedRecoveryRevision = revision
                    if (epoch > 0 || wasInterrupted) onValidatedNetwork?.invoke(revision)
                }
            }
        }

        override fun onLinkPropertiesChanged(
            network: Network,
            linkProperties: LinkProperties,
        ) {
            if (network.networkHandle != activeNetworkHandle.get()) return
            val fingerprint = extractStableLinkFingerprint(linkProperties)
            if (fingerprint.isEmpty()) return
            val prev = activeIpFingerprint.getAndSet(fingerprint)
            if (prev != null && prev != fingerprint) {
                Log.i(TAG, "Active network link properties changed; clearing IP-bound manifest cache")
                clearNetworkCaches()
            }
        }

        override fun onLost(network: Network) {
            if (activeNetworkHandle.compareAndSet(network.networkHandle, UNSET_HANDLE)) {
                validatedEpoch = null
                validatedRecoveryRevision = null
                activeTransportMask.set(UNSET_MASK)
                activeIpFingerprint.set(null)
                clearNetworkCaches()
            }
        }
    }

    init {
        poTokenProvider.onIdentityChanged = ::invalidateContext
        poTokenProvider.onRejectedVisitorDataInvalidated = ::invalidateContextPreservingClientCooldowns
        registerNetworkChangeCallback()
    }

    fun currentNetworkEpoch(): Long = activeNetworkEpoch.get()
    fun currentNetworkRecoveryRevision(): Long = networkRecoveryRevision.get()
    fun currentContextRevision(): Long = contextRevision.get()
    fun currentProfileRevision(): Long = clientConfigStore.profileRevision
    fun setContentCountry(country: String): Boolean = clientConfigStore.setContentCountry(country)

    fun overrideClientVersion(
        clientName: String,
        newVersion: String,
        newUserAgent: String? = null,
    ) {
        clientConfigStore.overrideClientVersion(clientName, newVersion, newUserAgent)
    }

    internal fun getClientConfigStore(): ClientConfigStore = clientConfigStore

    private fun invalidateContext() {
        contextRevision.incrementAndGet()
        mediaRejectedClientsUntilMs.clear()
        cache.clear()
    }

    private fun invalidateContextPreservingClientCooldowns() {
        contextRevision.incrementAndGet()
        cache.clear()
    }

    fun resetPlaybackIdentityContext() = poTokenProvider.resetPlaybackIdentityContext()

    suspend fun getManifest(
        videoId: String,
        role: PlaybackRole = PlaybackRole.WATCH,
        forceRefresh: Boolean = false,
        intent: PlaybackIntent = PlaybackIntent.VIDEO_AUDIO,
    ): EngineStreamManifest = extractManifest(videoId, role, forceRefresh, emptySet(), intent)

    internal suspend fun getManifestPreferringAlternateClients(
        videoId: String,
        role: PlaybackRole,
        forceRefresh: Boolean,
        excludedClients: Set<String>,
        intent: PlaybackIntent = PlaybackIntent.VIDEO_AUDIO,
    ): EngineStreamManifest? = extractManifest(videoId, role, forceRefresh, excludedClients, intent)

    private suspend fun extractManifest(
        videoId: String,
        role: PlaybackRole,
        forceRefresh: Boolean,
        excludedClients: Set<String>,
        intent: PlaybackIntent,
    ): EngineStreamManifest {
        if (released.get()) {
            throw CancellationException("InnerTubeExtractor has been released")
        }
        val cleanVideoId = videoId.trim()
        require(cleanVideoId.isNotEmpty()) { "videoId must not be blank" }

        if (role == PlaybackRole.WATCH && !forceRefresh && excludedClients.isEmpty()) {
            val cachedLive = cache.get(cleanVideoId, PlaybackRole.LIVE, intent)
            if (cachedLive != null && cachedLive.isActiveLive && cachedLive.isCurrentFor(this)) {
                prewarmManifestHost(cachedLive)
                return cachedLive
            }
        }

        val manifest = cache.getOrFetch(
            videoId = cleanVideoId,
            role = role,
            forceRefresh = forceRefresh,
            flightScope = scope,
            intent = intent,
            excludedClients = excludedClients,
        ) {
            fetchWithRoleFallback(cleanVideoId, role, excludedClients, intent)
        }
        prewarmManifestHost(manifest)
        return manifest
    }

    internal fun checkPreloadAllowed() {
        if (backoff.prefetchPaused()) throw CancellationException("Player prefetch paused")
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
                checkPreloadAllowed()
                getManifest(cleanVideoId, role, forceRefresh = false)
            } catch (t: Throwable) {
                if (t !is CancellationException) {
                    Log.w(TAG, "Prefetch failed for $cleanVideoId ($role): ${t.javaClass.simpleName}")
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

    internal fun recordClientMediaRejection(clientUsed: String, visitorDataUsed: String? = null) {
        val trimmed = clientUsed.trim()
        if (trimmed.isEmpty()) return
        val clientName = ClientConfigStore.resolveClientName(trimmed)
        val untilMs = clockMs() + CLIENT_MEDIA_REJECTION_COOLDOWN_MS
        mediaRejectedClientsUntilMs[trimmed] = untilMs
        mediaRejectedClientsUntilMs[clientName] = untilMs
        cache.invalidateClient(trimmed)
        if (!visitorDataUsed.isNullOrBlank() && clientConfigStore.getProfile(clientName).requiresVisitorData) {
            poTokenProvider.invalidateRejectedVisitorData(visitorDataUsed)
        }
    }

    fun clearCache() {
        cache.clear()
    }

    internal fun clearNetworkCaches() {
        activeNetworkEpoch.incrementAndGet()
        networkRecoveryRevision.incrementAndGet()
        interrupted.set(false)
        mediaRejectedClientsUntilMs.clear()
        httpEngine.resetPrewarmRateLimiter()
        clearCache()
    }

    fun release() {
        if (!released.compareAndSet(false, true)) return
        unregisterNetworkChangeCallback()
        onValidatedNetwork = null
        poTokenProvider.onIdentityChanged = null
        poTokenProvider.onRejectedVisitorDataInvalidated = null
        cache.clear()
        scope.cancel()
    }

    fun applyRemoteClientConfig(rawJson: String, replace: Boolean = false): Boolean {
        return clientConfigStore.applyRemoteConfigJson(rawJson, replace = replace)
    }

    fun resetRemoteClientConfig(): Boolean = clientConfigStore.resetRemoteOverrides()

    private suspend fun fetchWithRoleFallback(
        videoId: String,
        role: PlaybackRole,
        excludedClients: Set<String>,
        intent: PlaybackIntent,
    ): EngineStreamManifest {
        val epoch = currentNetworkEpoch()
        val revision = currentContextRevision()
        backoff.checkRequest(videoId, epoch)
        val startedNanos = System.nanoTime()
        var visitorData = poTokenProvider.getCachedVisitorDataNonBlocking()?.takeIf { it.isNotBlank() }
        var visitorDataWaitMs = 0L
        var visitorDataLookupAttempted = false
        if (visitorData.isNullOrBlank() && backoff.prefetchPaused()) {
            visitorDataLookupAttempted = true
            visitorData = withTimeoutOrNull(VISITOR_DATA_LOOKUP_TIMEOUT_MS) {
                poTokenProvider.getFreshPlaybackVisitorData()
            }
            visitorDataWaitMs = (System.nanoTime() - startedNanos) / 1_000_000L
        }

        val cooledDownClients = activeCooledDownClients()
        val baseProfiles = clientConfigStore.getProfilesForRole(role)
        val orderedByExclusion = if (excludedClients.isEmpty() && cooledDownClients.isEmpty()) {
            baseProfiles
        } else {
            val healthy = ArrayList<InnerTubeClientProfile>(baseProfiles.size)
            val cooled = ArrayList<InnerTubeClientProfile>(baseProfiles.size)
            val excluded = ArrayList<InnerTubeClientProfile>(baseProfiles.size)
            for (profile in baseProfiles) {
                val isExcluded = profile.clientUsedLabel in excludedClients || profile.clientName in excludedClients
                val isCooled = profile.clientUsedLabel in cooledDownClients || profile.clientName in cooledDownClients
                when {
                    isExcluded -> excluded.add(profile)
                    isCooled -> cooled.add(profile)
                    else -> healthy.add(profile)
                }
            }
            healthy + cooled + excluded
        }
        val profiles = if (visitorData.isNullOrBlank() && excludedClients.isEmpty()) {
            val zeroWaitIdx = orderedByExclusion.indexOfFirst {
                !it.requiresVisitorData &&
                    it.clientUsedLabel !in cooledDownClients &&
                    it.clientName !in cooledDownClients
            }
            if (zeroWaitIdx > 0 && orderedByExclusion.first().requiresVisitorData) {
                val zeroWaitFirst = orderedByExclusion[zeroWaitIdx]
                listOf(zeroWaitFirst) + orderedByExclusion.filterIndexed { idx, _ -> idx != zeroWaitIdx }
            } else {
                orderedByExclusion
            }
        } else {
            orderedByExclusion
        }
        val attemptedClients = ArrayList<String>(profiles.size)
        val attempts = ArrayList<ClientAttemptResult>(profiles.size)
        var bestStatus: String? = null
        var bestReason: String? = null
        var bestError: Throwable? = null
        var bestRank = -1

        fun withWaterfallTelemetry(manifest: EngineStreamManifest, profile: InnerTubeClientProfile) = manifest.copy(
            extractLatencyMs = (System.nanoTime() - startedNanos) / 1_000_000L,
            visitorDataWaitMs = visitorDataWaitMs,
            attemptedClients = attemptedClients.toList(),
            clientAttempts = attempts.toList(),
            networkEpoch = epoch,
            contextRevision = revision,
            playbackIntent = intent,
            supportsWebPoToken = profile.supportsWebPoToken,
        )

        fun checkRateLimit() {
            backoff.activeRetryAtMs()?.let { deadline ->
                throw InnerTubeException(videoId, "HTTP_429", null, attemptedClients.toList(),
                    clientAttempts = attempts.toList(), retryAtMs = deadline)
            }
        }

        var verificationReason: String? = null
        for (profile in profiles) {
            checkRateLimit()
            if (visitorData.isNullOrBlank() && profile.requiresVisitorData && !visitorDataLookupAttempted) {
                visitorData = poTokenProvider.getCachedVisitorDataNonBlocking()?.takeIf { it.isNotBlank() }
                if (visitorData.isNullOrBlank()) {
                    visitorDataLookupAttempted = true
                    val lookupStartedNanos = System.nanoTime()
                    visitorData = withTimeoutOrNull(VISITOR_DATA_LOOKUP_TIMEOUT_MS) {
                        poTokenProvider.getFreshPlaybackVisitorData()
                    }?.takeIf { it.isNotBlank() }
                    visitorDataWaitMs = (System.nanoTime() - lookupStartedNanos) / 1_000_000L
                }
            }

            val attemptStart = System.nanoTime()
            var transport: String? = null
            fun record(status: String, stage: String?, category: String? = null,
                       presentations: Set<PresentationCapability> = emptySet(), missing: Set<String> = emptySet(),
                       reason: String? = null, error: Throwable? = null) {
                attempts += ClientAttemptResult(profile.clientUsedLabel, transport, status, category,
                    presentations, missing, stage, (System.nanoTime() - attemptStart) / 1_000_000L)
                if (stage == null) return
                val rank = when (stage) {
                    "PLAYABILITY" -> 4
                    "IDENTITY" -> 3
                    "PRESENTATION" -> 2
                    "PARSE" -> 1
                    else -> 0
                }
                if (rank > bestRank) {
                    bestRank = rank
                    bestStatus = if (status == "OK") category else status
                    bestReason = reason ?: category
                    bestError = error
                }
            }
            try {
                val headers = clientConfigStore.buildPlayerRequestHeaders(
                    profile = profile,
                    visitorData = visitorData,
                )
                val body = clientConfigStore.buildPlayerRequestBody(
                    videoId = videoId,
                    profile = profile,
                    visitorData = visitorData,
                    poToken = if (profile.supportsWebPoToken) {
                        poTokenProvider.getCachedToken()?.takeIf {
                            it.visitorData == visitorData && it.expiresAtMs > System.currentTimeMillis() &&
                                BotGuardChallengeParser.isPlausiblePoToken(it.poToken)
                        }?.poToken
                    } else null,
                )
                checkRateLimit()
                attemptedClients.add(profile.clientUsedLabel)
                val response = httpEngine.postJson(
                    url = playerEndpointUrl,
                    headers = headers,
                    body = body,
                    policy = TransportRequestPolicy.READ_ONLY_RPC,
                )
                transport = response.protocol
                if (response.statusCode == 429) {
                    record("HTTP_429", "TRANSPORT", "RATE_LIMITED")
                    val retryAfter = response.headers.entries.firstOrNull {
                        it.key.equals("Retry-After", ignoreCase = true)
                    }?.value?.firstOrNull()
                    val retryAt = backoff.onRateLimit(retryAfter)
                    throw InnerTubeException(videoId, "HTTP_429", null, attemptedClients.toList(),
                        clientAttempts = attempts.toList(), retryAtMs = retryAt)
                }
                if (response.statusCode !in 200..299 || response.bodyBytes.isEmpty()) {
                    record("HTTP_${response.statusCode}", "TRANSPORT", "HTTP_ERROR")
                    if (verificationReason != null) break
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
                        val stage = when (parsed.status) {
                            "PARSE_ERROR" -> "PARSE"
                            "VIDEO_ID_MISMATCH" -> "IDENTITY"
                            else -> "PLAYABILITY"
                        }
                        record(parsed.status, stage, parsed.lifecycle?.name ?: parsed.status,
                            if (stage == "PLAYABILITY") setOf(PresentationCapability.UNAVAILABLE_CONTENT) else emptySet(),
                            reason = parsed.reason)
                        val verification = parsed.status == "LOGIN_REQUIRED" && isBotCheckReason(parsed.reason)
                        if (verification) {
                            if (verificationReason != null) break
                            verificationReason = parsed.reason
                            continue
                        }
                        val isClientSpecificRestriction = parsed.lifecycle == null &&
                            parsed.status in CLIENT_RESTRICTED_RETRYABLE_STATUSES &&
                            profile.hasContentRestrictions &&
                            profiles.lastOrNull() !== profile
                        if (!isClientSpecificRestriction &&
                            (parsed.lifecycle != null || parsed.status in TERMINAL_PLAYABILITY)
                        ) {
                            throw InnerTubeException(videoId, parsed.status, parsed.reason,
                                attemptedClients.toList(), playabilityLifecycle = parsed.lifecycle, clientAttempts = attempts.toList())
                        }
                    }
                    is ParsePlayerResult.Success -> {
                        val manifest = parsed.manifest
                        val available = manifest.availablePresentations()
                        val eligible = isPreferredPlayableManifest(manifest, role) ||
                            (intent == PlaybackIntent.EXPLICIT_AUDIO_ONLY && PresentationCapability.EXPLICIT_AUDIO_ONLY in available) ||
                            (intent == PlaybackIntent.SILENT_VIDEO_ALLOWED && PresentationCapability.SILENT_VIDEO_ALLOWED in available)
                        val expired = (manifest.authorizationExpiresAtMs ?: Long.MAX_VALUE) <= System.currentTimeMillis()
                        if (eligible && !expired) {
                            record("OK", null, presentations = available)
                            return withWaterfallTelemetry(manifest, profile)
                        }
                        val missing = buildSet {
                            if (expired) add("AUTHORIZATION")
                            if (manifest.videoStreams.isEmpty()) add("VIDEO")
                            if (manifest.audioStreams.isEmpty()) add("AUDIO")
                            if (manifest.isActiveLive) add("LIVE_MANIFEST")
                        }
                        val category = when {
                            expired -> "EXPIRED"
                            PresentationCapability.UNSUPPORTED_TRANSPORT in available -> "UNSUPPORTED_TRANSPORT"
                            else -> "NO_DIRECT_STREAMS"
                        }
                        record("OK", "PRESENTATION", category, available, missing)
                    }
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (unavailable: InnerTubeException) {
                throw unavailable
            } catch (t: Throwable) {
                record("NETWORK_ERROR", "TRANSPORT", "NETWORK_ERROR", error = t)
                Log.w(TAG, "Client ${profile.clientUsedLabel} failed for $videoId: ${t.javaClass.simpleName}")
            }
            if (verificationReason != null) break
        }

        checkRateLimit()
        if (verificationReason != null) {
            val retryAt = if (epoch == currentNetworkEpoch() && revision == currentContextRevision()) {
                backoff.onVerification(videoId, epoch)
            } else null
            throw InnerTubeException(videoId, "LOGIN_REQUIRED", verificationReason, attemptedClients.toList(),
                clientAttempts = attempts.toList(), verificationRequired = true, retryAtMs = retryAt)
        }

        throw InnerTubeException(
            videoId = videoId,
            playabilityStatus = bestStatus,
            reason = bestReason,
            attemptedClients = attemptedClients,
            cause = bestError,
            clientAttempts = attempts.toList(),
        )
    }

    internal fun isPreferredPlayableManifest(
        manifest: EngineStreamManifest,
        role: PlaybackRole,
    ): Boolean {
        if (manifest.isUnavailable) return false
        if (!manifest.hlsManifestUrl.isNullOrBlank()) return true
        if (manifest.isActiveLive) return !manifest.dashManifestUrl.isNullOrBlank()
        if (manifest.broadcastLifecycle == BroadcastLifecycle.UNKNOWN) {
            return !manifest.dashManifestUrl.isNullOrBlank()
        }
        val hasCompleteDirectVod = manifest.hasCompleteDirectVod
        if (role == PlaybackRole.LIVE) {
            return (manifest.broadcastLifecycle == BroadcastLifecycle.LIVE_ARCHIVED ||
                manifest.broadcastLifecycle == BroadcastLifecycle.VOD) && hasCompleteDirectVod
        }
        return hasCompleteDirectVod
    }

    private fun activeCooledDownClients(): Set<String> {
        if (mediaRejectedClientsUntilMs.isEmpty()) return emptySet()
        val nowMs = clockMs()
        val active = HashSet<String>(mediaRejectedClientsUntilMs.size)
        for ((key, deadlineMs) in mediaRejectedClientsUntilMs) {
            if (deadlineMs <= nowMs) {
                mediaRejectedClientsUntilMs.remove(key, deadlineMs)
            } else {
                active.add(key)
            }
        }
        return active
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

    private fun extractStableLinkFingerprint(linkProperties: LinkProperties): Set<String> {
        val result = HashSet<String>(6)
        linkProperties.interfaceName?.takeIf { it.isNotBlank() }?.let { result.add("if:$it") }
        for (linkAddress in linkProperties.linkAddresses) {
            val addr = linkAddress.address ?: continue
            if (addr.isLoopbackAddress || addr.isLinkLocalAddress || addr.isAnyLocalAddress) continue
            if (addr is java.net.Inet6Address && (linkAddress.flags and 0x01) != 0) continue
            addr.hostAddress?.takeIf { it.isNotBlank() }?.let { result.add("ip:$it") }
        }
        for (route in linkProperties.routes) {
            val gw = route.gateway ?: continue
            if (route.isDefaultRoute && !gw.isAnyLocalAddress) {
                gw.hostAddress?.takeIf { it.isNotBlank() }?.let { result.add("gw:$it") }
            }
        }
        return result
    }

    private fun isBotCheckReason(reason: String?): Boolean {
        if (reason.isNullOrBlank()) return false
        val lower = reason.lowercase(java.util.Locale.ROOT).replace(Regex("[\\s\\u00a0]+"), " ")
        return lower.contains("not a bot") ||
            lower.contains("unusual traffic") ||
            lower.contains("xác minh bạn không phải") ||
            lower.contains("xác nhận bạn không phải") ||
            lower.contains("xác nhận rằng bạn không phải")
    }

    companion object {
        private const val TAG = "InnerTubeExtractor"
        private val TERMINAL_PLAYABILITY = setOf(
            "LOGIN_REQUIRED", "AGE_RESTRICTED", "AGE_CHECK_REQUIRED", "AGE_VERIFICATION_REQUIRED", "CONTENT_CHECK_REQUIRED",
            "UNPLAYABLE", "LIVE_STREAM_OFFLINE", "VIDEO_UNAVAILABLE", "MEMBERS_ONLY",
        )
        private val CLIENT_RESTRICTED_RETRYABLE_STATUSES = setOf(
            "UNPLAYABLE",
            "LOGIN_REQUIRED",
        )
        private const val UNSET_HANDLE = -1L
        private const val UNSET_MASK = -1
        internal const val VISITOR_DATA_LOOKUP_TIMEOUT_MS = 1_500L
        internal const val CLIENT_MEDIA_REJECTION_COOLDOWN_MS = 15L * 60_000L
    }
}
