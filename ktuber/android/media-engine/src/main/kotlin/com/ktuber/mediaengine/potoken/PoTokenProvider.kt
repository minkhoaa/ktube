package com.ktuber.mediaengine.potoken

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import com.ktuber.mediaengine.extractor.MiniJson
import com.ktuber.mediaengine.transport.TransportRequestPolicy
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import java.util.WeakHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

class PoTokenProvider(
    context: Context,
    private val httpEngine: UnifiedHttpEngine,
    private val isPlaybackStarting: () -> Boolean = { false },
) {
    private val appContext: Context = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val cache = PoTokenCache()

    private val released = AtomicBoolean(false)
    private val warmingUp = AtomicBoolean(false)
    private val deferredWarmup = AtomicBoolean(false)
    private val identityLock = Any()
    private val identityGeneration = AtomicLong()
    private var lastResetGeneration = 0L
    @Volatile internal var onIdentityChanged: (() -> Unit)? = null
    @Volatile internal var onRejectedVisitorDataInvalidated: (() -> Unit)? = null

    val credentialState: CredentialState get() = when {
        released.get() -> CredentialState.UNAVAILABLE
        warmingUp.get() -> CredentialState.REFRESHING
        consecutiveFailures.get() > 0 && cache.getValidToken() == null -> CredentialState.FAILED
        else -> cache.state()
    }
    private val consecutiveFailures = AtomicInteger(0)
    private val nextAllowedRetryAtMs = AtomicLong(0L)
    private val nextVisitorDataBgRetryAtMs = AtomicLong(0L)
    private val activeWebView = AtomicReference<WebView?>(null)
    private val destroyedWebViews = WeakHashMap<WebView, Boolean>()
    private val visitorDataMutex = Mutex()
    private val visitorDataFlightLock = Any()
    private var inFlightVisitorData: CompletableDeferred<String?>? = null

    private val prefsLock = Any()
    @Volatile
    private var prefsRef: SharedPreferences? = null
    private val prefsRestoreStarted = AtomicBoolean(false)
    private val prefsRestoreDone = CompletableDeferred<Unit>()

    internal var swJsDataUrl: String = SW_JS_DATA_URL
    internal var webViewFactory: (Context) -> WebView = { ctx -> WebView(ctx) }

    private class PlaybackStarting : CancellationException()

    init {
        triggerSharedPreferencesRestoreAsync()
    }

    fun warmUpAsync() {
        if (released.get()) return
        if (isPlaybackStarting()) {
            deferredWarmup.set(true)
            if (isPlaybackStarting()) return
        }
        deferredWarmup.set(false)
        val startGeneration = identityGeneration.get()
        val now = System.currentTimeMillis()
        if (now < nextAllowedRetryAtMs.get()) return
        if (!warmingUp.compareAndSet(false, true)) return

        scope.launch {
            var deferredForPlayback = false
            var generation = startGeneration
            try {
                awaitSharedPreferencesRestored()
                if (released.get() || generation != identityGeneration.get()) return@launch
                if (!cache.needsTokenRefresh()) return@launch

                val visitorData = resolveVisitorData(startGeneration)
                if (visitorData.isBlank() || released.get()) {
                    recordFailureBackoff(generation, "empty visitorData")
                    return@launch
                }
                generation = synchronized(identityLock) {
                    if (released.get() || startGeneration < lastResetGeneration ||
                        cache.getStaleVisitorDataOrNull() != visitorData) return@launch
                    identityGeneration.get()
                }

                val challenge = fetchChallengeWithFallback(visitorData)
                if (challenge == null || released.get()) {
                    recordFailureBackoff(generation, "challenge unavailable")
                    return@launch
                }

                if (generation != identityGeneration.get()) return@launch
                val interpreterScript = challenge.interpreterScript
                    ?: challenge.interpreterUrl?.let { fetchInterpreterScript(it) }
                if (interpreterScript.isNullOrBlank() || released.get()) {
                    recordFailureBackoff(generation, "interpreter script unavailable")
                    return@launch
                }

                if (generation != identityGeneration.get()) return@launch
                val mintOutcome = mintTokenInEphemeralWebView(
                    visitorData = visitorData,
                    challenge = challenge,
                    interpreterScript = interpreterScript,
                )

                val mintedToken = mintOutcome?.poToken
                if (BotGuardChallengeParser.isPlausiblePoToken(mintedToken) && mintedToken != null) {
                    val nowMs = System.currentTimeMillis()
                    val effectiveTtlMs = PoTokenCache.usableLifetimeMs(mintOutcome.estimatedTtlSecs)
                    val bundle = installMintedToken(generation, visitorData, mintedToken, nowMs, effectiveTtlMs)
                        ?: return@launch
                    persistBundle(bundle, generation)
                    Log.i(TAG, "Minted GVS poToken successfully (len=${bundle.poToken.length}, ttlSec=${effectiveTtlMs / 1000})")
                } else {
                    recordFailureBackoff(generation, "WebView BotGuard returned no valid poToken")
                }
            } catch (_: PlaybackStarting) {
                deferredForPlayback = true
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                recordFailureBackoff(generation, "warmUpAsync error: ${t.javaClass.simpleName}")
            } finally {
                warmingUp.set(false)
                if (deferredForPlayback && generation == identityGeneration.get()) refreshIfNeededAsync()
            }
        }
    }

    fun getCachedToken(): PoTokenBundle? = cache.getValidToken()

    fun getCachedVisitorDataNonBlocking(): String? {
        cache.getFreshVisitorData()?.let { return it }
        if (!released.get()) {
            triggerVisitorDataBackgroundLoad()
        }
        return null
    }

    suspend fun getOrFetchVisitorData(): String = resolveVisitorData(identityGeneration.get())

    private suspend fun resolveVisitorData(generation: Long): String {
        cache.getFreshVisitorData()?.let { return it }
        if (released.get()) return cache.getStaleVisitorDataOrNull().orEmpty()

        awaitSharedPreferencesRestored()
        cache.getFreshVisitorData()?.let { return it }
        if (released.get()) return cache.getStaleVisitorDataOrNull().orEmpty()

        val deferred = startOrJoinVisitorDataFlight(generation, respectBackoff = false)
        val fetched = deferred?.await()
        return fetched?.takeIf { it.isNotBlank() }
            ?: cache.getFreshVisitorData()
            ?: cache.getStaleVisitorDataOrNull().orEmpty()
    }

    internal suspend fun getFreshPlaybackVisitorData(): String? {
        getOrFetchVisitorData()
        return cache.getFreshVisitorData()
    }

    fun refreshIfNeededAsync() {
        if (released.get()) return
        if (cache.needsTokenRefresh()) {
            warmUpAsync()
        }
    }

    fun resumeDeferredWarmup() {
        if (deferredWarmup.compareAndSet(true, false)) refreshIfNeededAsync()
    }

    fun resetPlaybackIdentityContext() {
        synchronized(identityLock) {
            lastResetGeneration = identityGeneration.incrementAndGet()
            deferredWarmup.set(false)
            cache.clear()
            consecutiveFailures.set(0)
            nextAllowedRetryAtMs.set(0L)
            nextVisitorDataBgRetryAtMs.set(0L)
            synchronized(visitorDataFlightLock) {
                inFlightVisitorData?.complete(null)
                inFlightVisitorData = null
            }
            onIdentityChanged?.invoke()
            getOrOpenSharedPreferencesOnIo()?.edit()?.clear()?.apply()
        }
    }

    internal fun invalidateRejectedVisitorData(rejectedVisitorData: String?) {
        val rejected = rejectedVisitorData?.trim()?.takeIf { it.isNotBlank() } ?: return
        val invalidatedGeneration: Long
        synchronized(identityLock) {
            val current = cache.getStaleVisitorDataOrNull() ?: cache.getValidToken()?.visitorData
            if (current == null || !YouTubeUrlRewriter.visitorDataMatches(current, rejected)) return
            lastResetGeneration = identityGeneration.incrementAndGet()
            invalidatedGeneration = lastResetGeneration
            cache.clear()
            consecutiveFailures.set(0)
            nextAllowedRetryAtMs.set(0L)
            nextVisitorDataBgRetryAtMs.set(0L)
            synchronized(visitorDataFlightLock) {
                inFlightVisitorData?.complete(null)
                inFlightVisitorData = null
            }
            onRejectedVisitorDataInvalidated?.invoke()
        }
        if (!released.get()) {
            scope.launch {
                synchronized(identityLock) {
                    if (identityGeneration.get() != invalidatedGeneration) return@synchronized
                    runCatching {
                        getOrOpenSharedPreferencesOnIo()?.edit()
                            ?.remove(KEY_VISITOR_DATA)
                            ?.remove(KEY_VISITOR_DATA_AT)
                            ?.remove(KEY_PO_TOKEN)
                            ?.remove(KEY_PO_TOKEN_VD)
                            ?.remove(KEY_PO_TOKEN_AT)
                            ?.remove(KEY_PO_TOKEN_EXP)
                            ?.remove(KEY_PO_TOKEN_SOURCE)
                            ?.apply()
                    }
                }
            }
        }
    }

    private fun updateVisitor(value: String, at: Long, isRoutineRefresh: Boolean = false) = synchronized(identityLock) {
        val old = cache.getStaleVisitorDataOrNull() ?: cache.getValidToken()?.visitorData
        cache.putVisitorData(value, at)
        if (old != null && old != value) {
            identityGeneration.incrementAndGet()
            if (!isRoutineRefresh) {
                onIdentityChanged?.invoke()
            }
        }
    }

    fun release() {
        if (!released.compareAndSet(false, true)) return
        prefsRestoreDone.complete(Unit)
        synchronized(visitorDataFlightLock) {
            inFlightVisitorData?.complete(null)
            inFlightVisitorData = null
        }
        scope.cancel()
        destroyWebViewSafely(activeWebView.getAndSet(null))
    }

    internal fun seedTokenForTest(
        visitorData: String,
        poToken: String,
        fetchedAtMs: Long = System.currentTimeMillis(),
        expiresAtMs: Long = fetchedAtMs + PoTokenCache.DEFAULT_PO_TOKEN_TTL_MS,
    ) {
        updateVisitor(visitorData, fetchedAtMs)
        cache.putToken(
            visitorData = visitorData,
            poToken = poToken,
            source = SOURCE_WEBVIEW_BOTGUARD,
            fetchedAtMs = fetchedAtMs,
            expiresAtMs = expiresAtMs,
        )
    }

    internal fun seedVisitorDataForTest(
        visitorData: String,
        fetchedAtMs: Long = System.currentTimeMillis(),
    ) {
        updateVisitor(visitorData, fetchedAtMs)
    }

    internal suspend fun awaitPrefsRestoredForTest() {
        awaitSharedPreferencesRestored()
    }

    internal suspend fun holdVisitorDataMutexForTest(block: suspend () -> Unit) {
        visitorDataMutex.withLock {
            block()
        }
    }

    internal suspend fun fetchVisitorDataFromUrl(
        swJsDataUrl: String,
        generation: Long = identityGeneration.get(),
    ): String? {
        try {
            val res = httpEngine.get(
                url = swJsDataUrl,
                headers = mapOf(
                    "User-Agent" to WEB_USER_AGENT,
                    "Accept" to "*/*",
                    "Accept-Language" to "vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7",
                ),
            )
            if (res.statusCode in 200..299 && res.bodyBytes.isNotEmpty()) {
                val parsed = VisitorDataParser.parseFromSwJsData(
                    String(res.bodyBytes, Charsets.UTF_8),
                )
                if (!parsed.isNullOrBlank()) {
                    val now = System.currentTimeMillis()
                    val updated = synchronized(identityLock) {
                        if (generation != identityGeneration.get()) return null
                        updateVisitor(parsed, now, isRoutineRefresh = true)
                        nextVisitorDataBgRetryAtMs.set(0L)
                        identityGeneration.get()
                    }
                    persistVisitorData(parsed, now, updated)
                    return parsed
                }
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to fetch sw.js_data visitorData: ${t.message}")
        }
        return null
    }

    internal suspend fun fetchWaaChallengeFromUrls(
        urls: List<String> = listOf(YT_WAA_CREATE_URL, GOOG_WAA_CREATE_URL),
        requestKey: String = BotGuardChallengeParser.DEFAULT_WAA_REQUEST_KEY,
    ): BotGuardChallenge? {
        val body = MiniJson.stringify(listOf(requestKey))
        for (url in urls) {
            try {
                val res = httpEngine.postJson(
                    url = url,
                    headers = waaRpcHeaders(),
                    body = body,
                    policy = TransportRequestPolicy.READ_ONLY_RPC,
                )
                if (res.statusCode !in 200..299 || res.bodyBytes.isEmpty()) {
                    continue
                }
                val parsed = BotGuardChallengeParser.parseFromWaaCreateResponse(
                    rawJson = String(res.bodyBytes, Charsets.UTF_8),
                    requestKey = requestKey,
                )
                if (parsed != null) {
                    return parsed
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.w(TAG, "WAA Create failed ($url): ${t.message}")
            }
        }
        return null
    }

    internal suspend fun exchangeIntegrityToken(
        requestKey: String,
        bgResponse: String,
        urls: List<String> = listOf(YT_WAA_GENERATE_IT_URL, GOOG_WAA_GENERATE_IT_URL),
    ): IntegrityTokenData? {
        val body = MiniJson.stringify(listOf(requestKey, bgResponse))
        for (url in urls) {
            try {
                val res = httpEngine.postJson(
                    url = url,
                    headers = waaRpcHeaders(),
                    body = body,
                    policy = TransportRequestPolicy.READ_ONLY_RPC,
                )
                if (res.statusCode !in 200..299 || res.bodyBytes.isEmpty()) {
                    continue
                }
                val parsed = BotGuardChallengeParser.parseIntegrityTokenResponse(
                    String(res.bodyBytes, Charsets.UTF_8),
                )
                if (parsed != null) {
                    return parsed
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                Log.w(TAG, "WAA GenerateIT failed ($url): ${t.message}")
            }
        }
        return null
    }

    private suspend fun fetchChallengeWithFallback(visitorData: String): BotGuardChallenge? {
        fetchWaaChallengeFromUrls()?.let { return it }
        return fetchAttGetChallenge(visitorData)
    }

    private suspend fun fetchAttGetChallenge(visitorData: String): BotGuardChallenge? {
        return try {
            val payload = MiniJson.stringify(
                mapOf(
                    "context" to mapOf(
                        "client" to mapOf(
                            "clientName" to "WEB",
                            "clientVersion" to WEB_CLIENT_VERSION,
                            "hl" to "vi",
                            "gl" to "VN",
                            "utcOffsetMinutes" to 420,
                            "visitorData" to visitorData,
                        ),
                    ),
                    "engagementType" to "ENGAGEMENT_TYPE_UNBOUND",
                ),
            )
            val res = httpEngine.postJson(
                url = ATT_GET_URL,
                headers = mapOf(
                    "User-Agent" to WEB_USER_AGENT,
                    "Origin" to "https://www.youtube.com",
                    "Referer" to "https://www.youtube.com/",
                    "X-YouTube-Client-Name" to "1",
                    "X-YouTube-Client-Version" to WEB_CLIENT_VERSION,
                    "X-Goog-Visitor-Id" to visitorData,
                    "Accept-Encoding" to "gzip",
                ),
                body = payload,
                policy = TransportRequestPolicy.READ_ONLY_RPC,
            )
            if (res.statusCode !in 200..299 || res.bodyBytes.isEmpty()) {
                return null
            }
            BotGuardChallengeParser.parseFromAttGetResponse(String(res.bodyBytes, Charsets.UTF_8))
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to fetch /att/get BotGuard challenge: ${t.message}")
            null
        }
    }

    private suspend fun fetchInterpreterScript(url: String): String? {
        return try {
            val res = httpEngine.get(
                url = url,
                headers = mapOf(
                    "User-Agent" to WEB_USER_AGENT,
                    "Referer" to "https://www.youtube.com/",
                ),
            )
            if (res.statusCode in 200..299 && res.bodyBytes.isNotEmpty()) {
                String(res.bodyBytes, Charsets.UTF_8)
            } else {
                null
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to download BotGuard interpreter: ${t.message}")
            null
        }
    }

    internal data class MintOutcome(
        val poToken: String,
        val estimatedTtlSecs: Long?,
    )

    @SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
    internal suspend fun mintTokenInEphemeralWebView(
        visitorData: String,
        challenge: BotGuardChallenge,
        interpreterScript: String,
        snapshotTimeoutMs: Long = WEBVIEW_SNAPSHOT_TIMEOUT_MS,
        mintTimeoutMs: Long = WEBVIEW_MINT_TIMEOUT_MS,
    ): MintOutcome? {
        if (released.get()) return null

        val snapshotDeferred = CompletableDeferred<String?>()
        val tokenDeferred = CompletableDeferred<String?>()
        val tornDown = AtomicBoolean(false)

        fun completeSnapshot(bgResponse: String?) {
            if (!snapshotDeferred.isCompleted) {
                snapshotDeferred.complete(bgResponse)
            }
        }

        fun completeToken(token: String?) {
            if (!tokenDeferred.isCompleted) {
                tokenDeferred.complete(token)
            }
        }

        val html = buildBotGuardHarnessHtml(
            challenge = challenge,
            interpreterScript = interpreterScript,
        )

        val localWebView = AtomicReference<WebView?>(null)
        try {
            mainHandler.post {
                if (released.get() || tornDown.get()) {
                    completeSnapshot(null)
                    completeToken(null)
                    return@post
                }
                if (isPlaybackStarting()) {
                    snapshotDeferred.completeExceptionally(PlaybackStarting())
                    return@post
                }
                try {
                    val webView = webViewFactory(appContext)
                    localWebView.set(webView)
                    activeWebView.set(webView)
                    if (released.get() || tornDown.get()) {
                        activeWebView.compareAndSet(webView, null)
                        localWebView.compareAndSet(webView, null)
                        destroyWebViewSafely(webView)
                        completeSnapshot(null)
                        completeToken(null)
                        return@post
                    }

                    webView.webViewClient = createBotGuardWebViewClient(
                        onMainFrameError = {
                            completeSnapshot(null)
                            completeToken(null)
                        },
                        onRenderProcessTerminated = { deadView ->
                            tornDown.set(true)
                            completeSnapshot(null)
                            completeToken(null)
                            if (deadView != null) {
                                activeWebView.compareAndSet(deadView, null)
                                localWebView.compareAndSet(deadView, null)
                                destroyWebViewSafely(deadView, skipLoadBlank = true)
                            } else {
                                val fromActive = activeWebView.getAndSet(null)
                                val fromLocal = localWebView.getAndSet(null)
                                destroyWebViewSafely(fromActive, skipLoadBlank = true)
                                if (fromLocal != null && fromLocal !== fromActive) {
                                    destroyWebViewSafely(fromLocal, skipLoadBlank = true)
                                }
                            }
                        },
                    )

                    webView.settings.apply {
                        javaScriptEnabled = true
                        domStorageEnabled = true
                        cacheMode = WebSettings.LOAD_NO_CACHE
                        loadsImagesAutomatically = false
                        blockNetworkImage = true
                        mediaPlaybackRequiresUserGesture = true
                        userAgentString = WEB_USER_AGENT
                    }

                    val bridge = object {
                        @JavascriptInterface
                        fun onSnapshot(bgResponse: String?) {
                            completeSnapshot(bgResponse?.takeIf { it.isNotBlank() })
                        }

                        @JavascriptInterface
                        fun onToken(token: String?) {
                            completeToken(token?.takeIf { it.isNotBlank() })
                        }

                        @JavascriptInterface
                        fun onError(message: String?) {
                            Log.w(TAG, "WebView BotGuard JS reported error: $message")
                            completeSnapshot(null)
                            completeToken(null)
                        }
                    }

                    webView.addJavascriptInterface(bridge, JS_BRIDGE_NAME)
                    webView.loadDataWithBaseURL(
                        "https://www.youtube.com/",
                        html,
                        "text/html",
                        "UTF-8",
                        null,
                    )
                } catch (t: Throwable) {
                    Log.w(TAG, "Headless WebView init failed: ${t.message}")
                    completeSnapshot(null)
                    completeToken(null)
                }
            }

            val bgResponse = withTimeoutOrNull(snapshotTimeoutMs) {
                snapshotDeferred.await()
            }
            if (bgResponse.isNullOrBlank() || released.get() || tornDown.get()) {
                return null
            }

            val integrityData = exchangeIntegrityToken(
                requestKey = challenge.requestKey,
                bgResponse = bgResponse,
            ) ?: return null

            if (released.get() || tornDown.get()) return null

            val mintJs = buildMintInvocationJs(
                integrityToken = integrityData.integrityToken,
                visitorData = visitorData,
            )
            mainHandler.post {
                val wv = localWebView.get()
                if (wv == null || released.get() || tornDown.get()) {
                    completeToken(null)
                    return@post
                }
                if (isPlaybackStarting()) {
                    tokenDeferred.completeExceptionally(PlaybackStarting())
                    return@post
                }
                try {
                    wv.evaluateJavascript(mintJs, null)
                } catch (t: Throwable) {
                    Log.w(TAG, "WebView evaluateJavascript(mint) failed: ${t.message}")
                    completeToken(null)
                }
            }

            val minted = withTimeoutOrNull(mintTimeoutMs) {
                tokenDeferred.await()
            } ?: return null

            return MintOutcome(
                poToken = minted,
                estimatedTtlSecs = integrityData.estimatedTtlSecs,
            )
        } finally {
            tornDown.set(true)
            completeSnapshot(null)
            completeToken(null)
            val fromActive = activeWebView.getAndSet(null)
            val fromLocal = localWebView.getAndSet(null)
            destroyWebViewSafely(fromActive)
            if (fromLocal != null && fromLocal !== fromActive) {
                destroyWebViewSafely(fromLocal)
            }
        }
    }

    internal fun createBotGuardWebViewClient(
        onMainFrameError: () -> Unit,
        onRenderProcessTerminated: (WebView?) -> Unit,
    ): WebViewClient {
        return object : WebViewClient() {
            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?,
            ) {
                if (request?.isForMainFrame == true) {
                    onMainFrameError()
                }
            }

            override fun onRenderProcessGone(
                view: WebView?,
                detail: RenderProcessGoneDetail?,
            ): Boolean {
                val didCrash = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    try {
                        detail?.didCrash() == true
                    } catch (_: Throwable) {
                        false
                    }
                } else {
                    false
                }
                Log.w(TAG, "Hidden WebView render process gone (didCrash=$didCrash); recovering safely")
                try {
                    onRenderProcessTerminated(view)
                } catch (t: Throwable) {
                    Log.w(TAG, "Error during WebView render-process recovery: ${t.message}")
                    destroyWebViewSafely(view, skipLoadBlank = true)
                }
                return true
            }
        }
    }

    internal fun destroyWebViewSafely(webView: WebView?, skipLoadBlank: Boolean = false) {
        if (webView == null) return
        val teardown = Runnable {
            val shouldDestroy = synchronized(destroyedWebViews) {
                if (destroyedWebViews.containsKey(webView)) {
                    false
                } else {
                    destroyedWebViews[webView] = true
                    true
                }
            }
            if (!shouldDestroy) return@Runnable
            try {
                runCatching { (webView.parent as? ViewGroup)?.removeView(webView) }
                runCatching { webView.removeJavascriptInterface(JS_BRIDGE_NAME) }
                runCatching { webView.webViewClient = safeTeardownWebViewClient }
                if (!skipLoadBlank) {
                    runCatching { webView.stopLoading() }
                    runCatching { webView.loadUrl("about:blank") }
                    runCatching { webView.clearHistory() }
                }
                runCatching { webView.onPause() }
                runCatching { webView.removeAllViews() }
            } finally {
                runCatching { webView.destroy() }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            teardown.run()
        } else {
            mainHandler.post(teardown)
        }
    }

    private val safeTeardownWebViewClient: WebViewClient = object : WebViewClient() {
        override fun onRenderProcessGone(
            view: WebView?,
            detail: RenderProcessGoneDetail?,
        ): Boolean {
            destroyWebViewSafely(view, skipLoadBlank = true)
            return true
        }
    }

    internal fun buildBotGuardHarnessHtml(
        challenge: BotGuardChallenge,
        interpreterScript: String,
    ): String {
        val safeScript = interpreterScript.replace("</script", "<\\/script", ignoreCase = true)
        val programJson = MiniJson.quoteString(challenge.program)
        val globalNameJson = MiniJson.quoteString(challenge.globalName)

        return """
            <!doctype html>
            <html>
            <head><meta charset="utf-8"></head>
            <body>
            <script>$safeScript</script>
            <script>
            (function() {
              var snapDone = false;
              var mintDone = false;
              var webPoSignalOutput = [];
              var shutdownFn = null;

              function reportSnapshot(bgResponse) {
                if (!snapDone) {
                  snapDone = true;
                  window.$JS_BRIDGE_NAME.onSnapshot(String(bgResponse || ''));
                }
              }
              function reportToken(tok) {
                if (!mintDone) {
                  mintDone = true;
                  try { if (typeof shutdownFn === 'function') shutdownFn(); } catch (_) {}
                  window.$JS_BRIDGE_NAME.onToken(String(tok || ''));
                }
              }
              function fail(msg) {
                snapDone = true;
                if (!mintDone) {
                  mintDone = true;
                  try { if (typeof shutdownFn === 'function') shutdownFn(); } catch (_) {}
                  window.$JS_BRIDGE_NAME.onError(String(msg || 'unknown'));
                }
              }
              function toB64Url(bytes) {
                var bin = '';
                for (var i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
                return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_');
              }
              function fromB64(str) {
                var norm = String(str || '').replace(/-/g, '+').replace(/_/g, '/').replace(/\./g, '=');
                while (norm.length % 4) norm += '=';
                var bin = atob(norm);
                var arr = new Uint8Array(bin.length);
                for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
                return arr;
              }
              function utf8Bytes(str) {
                if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(str);
                var enc = unescape(encodeURIComponent(str));
                var arr = new Uint8Array(enc.length);
                for (var i = 0; i < enc.length; i++) arr[i] = enc.charCodeAt(i);
                return arr;
              }

              window.__ktuberMint = function(integrityToken, contentBinding) {
                try {
                  var minterFactory = webPoSignalOutput[0];
                  if (typeof minterFactory !== 'function') {
                    fail('Missing webPoSignalOutput minter factory');
                    return;
                  }
                  Promise.resolve(minterFactory(fromB64(integrityToken))).then(function(mintFn) {
                    if (typeof mintFn !== 'function') {
                      fail('WebPoMinter did not return mint callback');
                      return;
                    }
                    return Promise.resolve(mintFn(utf8Bytes(contentBinding))).then(function(potBytes) {
                      if (potBytes && potBytes.length) {
                        reportToken(toB64Url(new Uint8Array(potBytes)));
                      } else {
                        fail('Empty minted poToken bytes');
                      }
                    });
                  }).catch(function(err) {
                    fail('WebPoMinter promise error: ' + err);
                  });
                } catch (err) {
                  fail('WebPoMinter exception: ' + err);
                }
              };

              try {
                var program = $programJson;
                var globalName = $globalNameJson;
                var vmHost = window[globalName];
                if (!vmHost || typeof vmHost.a !== 'function') {
                  fail('BotGuard VM global not found: ' + globalName);
                  return;
                }
                var noop = function() {};
                var loggerFunctions = [noop, noop, noop, noop, noop];
                var vmSetupCallback = function(asyncSnapshotFn, vmShutdownFn) {
                  shutdownFn = vmShutdownFn;
                  if (typeof asyncSnapshotFn !== 'function') {
                    fail('Missing asyncSnapshotFunction');
                    return;
                  }
                  asyncSnapshotFn(function(bgResponse) {
                    if (!bgResponse) {
                      fail('Empty BotGuard snapshot');
                      return;
                    }
                    reportSnapshot(bgResponse);
                  }, [undefined, undefined, webPoSignalOutput, undefined]);
                };
                // Exact BgUtils 9-argument BotGuard VM initialization:
                // arg 6 MUST be [[], []] (internal event queues); webPoSignalOutput is passed only to snapshot.
                vmHost.a(
                  program,
                  vmSetupCallback,
                  true,
                  undefined,
                  noop,
                  [[], []],
                  undefined,
                  false,
                  loggerFunctions
                );
              } catch (e) {
                fail('BotGuard harness exception: ' + e);
              }
            })();
            </script>
            </body>
            </html>
        """.trimIndent()
    }

    internal fun buildMintInvocationJs(integrityToken: String, visitorData: String): String {
        val itJson = MiniJson.quoteString(integrityToken)
        val vdJson = MiniJson.quoteString(visitorData)
        return "window.__ktuberMint && window.__ktuberMint($itJson, $vdJson);"
    }

    private fun waaRpcHeaders(): Map<String, String> = mapOf(
        "Content-Type" to "application/json+protobuf",
        "X-Goog-Api-Key" to WAA_PUBLIC_API_KEY,
        "X-User-Agent" to "grpc-web-javascript/0.1",
        "User-Agent" to WEB_USER_AGENT,
        "Origin" to "https://www.youtube.com",
        "Referer" to "https://www.youtube.com/",
    )

    internal fun installMintedToken(
        generation: Long, visitorData: String, token: String, nowMs: Long, ttlMs: Long,
    ): PoTokenBundle? = synchronized(identityLock) {
        if (released.get() || generation != identityGeneration.get() ||
            cache.getStaleVisitorDataOrNull() != visitorData) return null
        val bundle = cache.putToken(visitorData, token.trim(), SOURCE_WEBVIEW_BOTGUARD, nowMs, nowMs + ttlMs)
        consecutiveFailures.set(0)
        nextAllowedRetryAtMs.set(0L)
        bundle
    }

    private fun recordFailureBackoff(generation: Long, reason: String) = synchronized(identityLock) {
        if (released.get() || generation != identityGeneration.get()) return@synchronized
        val count = consecutiveFailures.incrementAndGet()
        val delayMs = when {
            count <= 1 -> 30_000L
            count == 2 -> 120_000L
            else -> 600_000L
        }
        nextAllowedRetryAtMs.set(System.currentTimeMillis() + delayMs)
        Log.w(TAG, "PoToken warm-up deferred ${delayMs / 1000}s (#$count): $reason")
    }

    private fun triggerSharedPreferencesRestoreAsync() {
        if (released.get()) {
            prefsRestoreDone.complete(Unit)
            return
        }
        if (!prefsRestoreStarted.compareAndSet(false, true)) return
        scope.launch {
            synchronized(identityLock) {
                if (identityGeneration.get() == 0L) restoreFromSharedPreferencesOnIo() else prefsRestoreDone.complete(Unit)
            }
        }
    }

    private fun recordVisitorFailure(generation: Long) = synchronized(identityLock) {
        if (!released.get() && generation == identityGeneration.get()) {
            nextVisitorDataBgRetryAtMs.set(System.currentTimeMillis() + VISITOR_DATA_BG_RETRY_BACKOFF_MS)
        }
    }

    private fun triggerVisitorDataBackgroundLoad() {
        val generation = identityGeneration.get()
        triggerSharedPreferencesRestoreAsync()
        startOrJoinVisitorDataFlight(generation, respectBackoff = true)
    }

    private fun startOrJoinVisitorDataFlight(
        generation: Long,
        respectBackoff: Boolean,
    ): CompletableDeferred<String?>? {
        val deferred: CompletableDeferred<String?>
        synchronized(visitorDataFlightLock) {
            if (released.get() || generation != identityGeneration.get()) return null
            inFlightVisitorData?.let { return it }
            if (respectBackoff && System.currentTimeMillis() < nextVisitorDataBgRetryAtMs.get()) {
                return null
            }
            deferred = CompletableDeferred()
            inFlightVisitorData = deferred
        }

        val job = scope.launch {
            try {
                awaitSharedPreferencesRestored()
                if (released.get()) {
                    deferred.complete(null)
                    return@launch
                }
                cache.getFreshVisitorData()?.let { fresh ->
                    deferred.complete(fresh)
                    return@launch
                }
                val fetched = visitorDataMutex.withLock {
                    if (generation != identityGeneration.get()) return@withLock null
                    cache.getFreshVisitorData()?.let { return@withLock it }
                    fetchVisitorDataFromUrl(swJsDataUrl, generation)
                }
                if (fetched.isNullOrBlank()) recordVisitorFailure(generation)
                deferred.complete(fetched)
            } catch (ce: CancellationException) {
                deferred.complete(null)
                throw ce
            } catch (_: Throwable) {
                recordVisitorFailure(generation)
                deferred.complete(null)
            } finally {
                synchronized(visitorDataFlightLock) {
                    if (inFlightVisitorData === deferred) {
                        inFlightVisitorData = null
                    }
                }
                if (!deferred.isCompleted) {
                    deferred.complete(null)
                }
            }
        }
        job.invokeOnCompletion {
            synchronized(visitorDataFlightLock) {
                if (inFlightVisitorData === deferred) {
                    inFlightVisitorData = null
                }
            }
            if (!deferred.isCompleted) {
                deferred.complete(null)
            }
        }
        return deferred
    }

    private suspend fun awaitSharedPreferencesRestored() {
        if (prefsRestoreDone.isCompleted || released.get()) return
        triggerSharedPreferencesRestoreAsync()
        withTimeoutOrNull(PREFS_RESTORE_TIMEOUT_MS) {
            prefsRestoreDone.await()
        }
    }

    private fun getOrOpenSharedPreferencesOnIo(): SharedPreferences? {
        prefsRef?.let { return it }
        return synchronized(prefsLock) {
            prefsRef ?: try {
                appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).also { prefsRef = it }
            } catch (_: Throwable) {
                null
            }
        }
    }

    private fun restoreFromSharedPreferencesOnIo() {
        try {
            if (released.get()) return
            val p = getOrOpenSharedPreferencesOnIo() ?: return
            val savedVd = p.getString(KEY_VISITOR_DATA, null)
            val savedVdAt = p.getLong(KEY_VISITOR_DATA_AT, 0L)
            if (!savedVd.isNullOrBlank() && savedVdAt > 0L && cache.getStaleVisitorDataOrNull() == null) {
                cache.putVisitorData(savedVd, savedVdAt)
            }

            val savedToken = p.getString(KEY_PO_TOKEN, null)
            val savedTokenVd = p.getString(KEY_PO_TOKEN_VD, null)
            val savedTokenAt = p.getLong(KEY_PO_TOKEN_AT, 0L)
            val savedTokenExp = p.getLong(KEY_PO_TOKEN_EXP, 0L)
            val savedSource = p.getString(KEY_PO_TOKEN_SOURCE, SOURCE_WEBVIEW_BOTGUARD)
                ?: SOURCE_WEBVIEW_BOTGUARD

            if (cache.getValidToken() == null &&
                !savedToken.isNullOrBlank() &&
                !savedTokenVd.isNullOrBlank() &&
                (cache.getStaleVisitorDataOrNull() ?: savedTokenVd) == savedTokenVd &&
                savedTokenExp > 0L
            ) {
                cache.restoreToken(
                    PoTokenBundle(
                        visitorData = savedTokenVd,
                        poToken = savedToken,
                        fetchedAtMs = savedTokenAt,
                        expiresAtMs = savedTokenExp,
                        source = savedSource,
                    ),
                )
            }
        } catch (_: Throwable) {
        } finally {
            prefsRestoreDone.complete(Unit)
        }
    }

    private suspend fun persistVisitorData(visitorData: String, fetchedAtMs: Long, generation: Long) {
        withContext(Dispatchers.IO) {
            synchronized(identityLock) {
                if (identityGeneration.get() != generation) return@synchronized
                runCatching {
                getOrOpenSharedPreferencesOnIo()?.edit()
                    ?.putString(KEY_VISITOR_DATA, visitorData)
                    ?.putLong(KEY_VISITOR_DATA_AT, fetchedAtMs)
                    ?.apply()
                }
            }
        }
    }

    private suspend fun persistBundle(bundle: PoTokenBundle, generation: Long) {
        withContext(Dispatchers.IO) {
            synchronized(identityLock) {
                if (identityGeneration.get() != generation) return@synchronized
                runCatching {
                getOrOpenSharedPreferencesOnIo()?.edit()
                    ?.putString(KEY_PO_TOKEN, bundle.poToken)
                    ?.putString(KEY_PO_TOKEN_VD, bundle.visitorData)
                    ?.putLong(KEY_PO_TOKEN_AT, bundle.fetchedAtMs)
                    ?.putLong(KEY_PO_TOKEN_EXP, bundle.expiresAtMs)
                    ?.putString(KEY_PO_TOKEN_SOURCE, bundle.source)
                    ?.apply()
                }
            }
        }
    }

    companion object {
        private const val TAG = "PoTokenProvider"
        private const val PREFS_NAME = "ktuber_potoken_store"
        private const val JS_BRIDGE_NAME = "KtuberBg"
        private const val WEBVIEW_SNAPSHOT_TIMEOUT_MS = 12_000L
        private const val WEBVIEW_MINT_TIMEOUT_MS = 8_000L
        private const val PREFS_RESTORE_TIMEOUT_MS = 1_000L
        private const val VISITOR_DATA_BG_RETRY_BACKOFF_MS = 15_000L

        private const val SW_JS_DATA_URL = "https://www.youtube.com/sw.js_data"
        private const val YT_WAA_CREATE_URL = "https://www.youtube.com/api/jnn/v1/Create"
        private const val GOOG_WAA_CREATE_URL = "https://jnn-pa.googleapis.com/\$rpc/google.internal.waa.v1.Waa/Create"
        private const val YT_WAA_GENERATE_IT_URL = "https://www.youtube.com/api/jnn/v1/GenerateIT"
        private const val GOOG_WAA_GENERATE_IT_URL = "https://jnn-pa.googleapis.com/\$rpc/google.internal.waa.v1.Waa/GenerateIT"
        private const val ATT_GET_URL = "https://www.youtube.com/youtubei/v1/att/get?prettyPrint=false"

        internal const val WAA_PUBLIC_API_KEY = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"

        private const val WEB_CLIENT_VERSION = "2.20250312.04.00"
        private const val WEB_USER_AGENT =
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Mobile Safari/537.36"

        private const val SOURCE_WEBVIEW_BOTGUARD = "webview_botguard"

        private const val KEY_VISITOR_DATA = "visitor_data"
        private const val KEY_VISITOR_DATA_AT = "visitor_data_at"
        private const val KEY_PO_TOKEN = "po_token"
        private const val KEY_PO_TOKEN_VD = "po_token_vd"
        private const val KEY_PO_TOKEN_AT = "po_token_at"
        private const val KEY_PO_TOKEN_EXP = "po_token_exp"
        private const val KEY_PO_TOKEN_SOURCE = "po_token_source"
    }
}
