package com.ktuber.mediaengine.potoken

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.transport.HttpResult
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.Continuation
import kotlinx.coroutines.Job
import kotlinx.coroutines.job
import kotlinx.coroutines.withTimeout
import org.mockito.kotlin.any as anyArg
import org.mockito.kotlin.whenever
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.doThrow
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.times
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import android.os.Looper

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PoTokenRedTeamFixesTest {
    private lateinit var server: MockWebServer
    private lateinit var httpEngine: UnifiedHttpEngine

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
        val base = ApplicationProvider.getApplicationContext<Context>()
        base.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit().clear().commit()
        httpEngine = UnifiedHttpEngine(base)
    }

    @After
    fun tearDown() {
        httpEngine.close()
        server.shutdown()
    }

    @Test
    fun onRenderProcessGoneCompletesDeferredsWithNullDestroysWebViewAndReturnsTrue() {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val provider = PoTokenProvider(base, httpEngine)
        try {
            val snapshotDeferred = CompletableDeferred<String?>()
            val tokenDeferred = CompletableDeferred<String?>()
            val tornDown = AtomicBoolean(false)

            val mockWebView = mock(WebView::class.java)
            doThrow(RuntimeException("dead renderer")).`when`(mockWebView).onPause()

            val mockLmkDetail = mock(RenderProcessGoneDetail::class.java)
            `when`(mockLmkDetail.didCrash()).thenReturn(false)

            val client = provider.createBotGuardWebViewClient(
                onMainFrameError = {
                    snapshotDeferred.complete(null)
                    tokenDeferred.complete(null)
                },
                onRenderProcessTerminated = { deadView ->
                    tornDown.set(true)
                    snapshotDeferred.complete(null)
                    tokenDeferred.complete(null)
                    provider.destroyWebViewSafely(deadView, skipLoadBlank = true)
                },
            )

            val handled = client.onRenderProcessGone(mockWebView, mockLmkDetail)

            assertTrue("onRenderProcessGone MUST return true to prevent app crash", handled)
            assertTrue(tornDown.get())
            assertTrue(snapshotDeferred.isCompleted)
            assertTrue(tokenDeferred.isCompleted)
            assertNull(runBlocking { snapshotDeferred.await() })
            assertNull(runBlocking { tokenDeferred.await() })
            verify(mockWebView, times(1)).destroy()

            val crashDetail = mock(RenderProcessGoneDetail::class.java)
            `when`(crashDetail.didCrash()).thenReturn(true)
            assertTrue(client.onRenderProcessGone(null, crashDetail))
            assertTrue(client.onRenderProcessGone(null, null))
        } finally {
            provider.release()
        }
    }

    @Test
    fun constructorDoesNotReadSharedPreferencesOnCallerThreadAndRestoresAsynchronouslyOnIo() = runBlocking {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val savedVd = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D"
        val savedPot = "MnRestoredPoToken1234567890abcdef"
        val now = System.currentTimeMillis()
        base.getSharedPreferences("ktuber_potoken_store", Context.MODE_PRIVATE).edit()
            .putString("visitor_data", savedVd)
            .putLong("visitor_data_at", now)
            .putString("po_token", savedPot)
            .putString("po_token_vd", savedVd)
            .putLong("po_token_at", now)
            .putLong("po_token_exp", now + 3_600_000L)
            .putString("po_token_source", "webview_botguard")
            .commit()

        val callerThread = Thread.currentThread()
        val prefsCallerThreads = CopyOnWriteArrayList<Thread>()
        val trackingContext = object : ContextWrapper(base) {
            override fun getApplicationContext(): Context = this
            override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences {
                prefsCallerThreads.add(Thread.currentThread())
                return super.getSharedPreferences(name, mode)
            }
        }

        val provider = PoTokenProvider(trackingContext, httpEngine)
        try {
            assertFalse(
                "PoTokenProvider constructor must NOT call getSharedPreferences on caller/Main thread",
                prefsCallerThreads.contains(callerThread),
            )

            provider.awaitPrefsRestoredForTest()

            assertTrue("Expected SharedPreferences to be loaded on Dispatchers.IO", prefsCallerThreads.isNotEmpty())
            assertFalse(
                "SharedPreferences must only be opened off the caller/Main thread",
                prefsCallerThreads.contains(callerThread),
            )
            assertEquals(savedVd, provider.getCachedVisitorDataNonBlocking())
            val restoredBundle = provider.getCachedToken()
            assertNotNull(restoredBundle)
            assertEquals(savedPot, restoredBundle!!.poToken)
            assertEquals(savedVd, restoredBundle.visitorData)
        } finally {
            provider.release()
        }
    }

    @Test
    fun getCachedVisitorDataNonBlockingNeverBlocksOnVisitorDataMutexAndTriggersBackgroundLoad() = runBlocking {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val provider = PoTokenProvider(base, httpEngine)
        val fetchedVd = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setBody(")]}'\n[[\"yt\",null,[[[\"v\",\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\",\"11\",\"12\",\"$fetchedVd\"]]]]]"),
        )
        provider.swJsDataUrl = server.url("/sw.js_data").toString()
        provider.awaitPrefsRestoredForTest()

        val mutexLocked = CompletableDeferred<Unit>()
        val releaseMutex = CompletableDeferred<Unit>()

        val holderJob = launch(Dispatchers.IO) {
            provider.holdVisitorDataMutexForTest {
                mutexLocked.complete(Unit)
                releaseMutex.await()
            }
        }

        try {
            mutexLocked.await()

            val startMs = System.nanoTime() / 1_000_000L
            val initial = provider.getCachedVisitorDataNonBlocking()
            val elapsedMs = (System.nanoTime() / 1_000_000L) - startMs

            assertNull(initial)
            assertTrue("getCachedVisitorDataNonBlocking blocked for ${elapsedMs}ms", elapsedMs < 100L)

            releaseMutex.complete(Unit)
            holderJob.join()

            val populated = withTimeoutOrNull(2_000L) {
                while (true) {
                    val v = provider.getCachedVisitorDataNonBlocking()
                    if (v != null) return@withTimeoutOrNull v
                    kotlinx.coroutines.delay(20L)
                }
            }
            assertEquals(fetchedVd, populated)
            assertEquals(1, server.requestCount)
        } finally {
            releaseMutex.complete(Unit)
            holderJob.cancel()
            provider.release()
        }
    }

    @Test
    fun webViewCreationChecksStartupOnMainAndResumesAfterFrame() = runBlocking {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val starting = AtomicBoolean(true)
        val checkedOnMain = AtomicBoolean(false)
        val webViewCreated = AtomicBoolean(false)
        val provider = PoTokenProvider(base, httpEngine, isPlaybackStarting = {
            checkedOnMain.set(Looper.myLooper() == Looper.getMainLooper())
            starting.get()
        })
        provider.webViewFactory = {
            webViewCreated.set(true)
            throw IllegalStateException("Stop once the WebView factory is reached")
        }
        val interpreter = "window.trayride={a:function(){}};"
        val challenge = BotGuardChallenge(
            interpreterScript = interpreter,
            interpreterUrl = null,
            program = "PROG",
            globalName = "trayride",
            interpreterHash = null,
            challengeToken = null,
            requestKey = BotGuardChallengeParser.DEFAULT_WAA_REQUEST_KEY,
        )

        suspend fun attemptMint(): Result<PoTokenProvider.MintOutcome?> {
            val mint = async(Dispatchers.IO) {
                runCatching {
                    provider.mintTokenInEphemeralWebView("visitor", challenge, interpreter)
                }
            }
            return kotlinx.coroutines.withTimeout(3_000L) {
                while (!mint.isCompleted) {
                    Shadows.shadowOf(Looper.getMainLooper()).idle()
                    delay(10L)
                }
                mint.await()
            }
        }

        try {
            assertTrue(attemptMint().isFailure)
            assertTrue(checkedOnMain.get())
            assertFalse(webViewCreated.get())

            starting.set(false)
            assertNull(attemptMint().getOrThrow())
            assertTrue(webViewCreated.get())
        } finally {
            provider.release()
        }
    }

    @Test
    fun mintTokenInEphemeralWebViewHandlesLmkRenderProcessGoneEndToEndWithoutDoubleDestroy() = runBlocking {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val provider = PoTokenProvider(base, httpEngine)
        val mockWebView = mock(WebView::class.java)
        val mockSettings = mock(WebSettings::class.java)
        val mockParent = mock(ViewGroup::class.java)
        val capturedClient = AtomicReference<WebViewClient?>(null)
        val loadStarted = CountDownLatch(1)

        `when`(mockWebView.settings).thenReturn(mockSettings)
        `when`(mockWebView.parent).thenReturn(mockParent)
        doAnswer { inv ->
            capturedClient.set(inv.getArgument(0))
            null
        }.`when`(mockWebView).webViewClient = any()
        doAnswer {
            loadStarted.countDown()
            null
        }.`when`(mockWebView).loadDataWithBaseURL(any(), any(), any(), any(), any())
        doThrow(RuntimeException("dead renderer")).`when`(mockWebView).onPause()

        provider.webViewFactory = { mockWebView }

        val challenge = BotGuardChallenge(
            interpreterScript = "window.trayride={a:function(){}};",
            interpreterUrl = null,
            program = "PROG",
            globalName = "trayride",
            interpreterHash = null,
            challengeToken = null,
            requestKey = BotGuardChallengeParser.DEFAULT_WAA_REQUEST_KEY,
        )

        try {
            val mintJob = async(Dispatchers.IO) {
                provider.mintTokenInEphemeralWebView(
                    visitorData = "Cgt6d1d5b1V4a0V3WSiI2s2-BjIKCgJWThIEGgAgUw%3D%3D",
                    challenge = challenge,
                    interpreterScript = challenge.interpreterScript!!,
                    snapshotTimeoutMs = 10_000L,
                    mintTimeoutMs = 10_000L,
                )
            }

            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
            while (loadStarted.count > 0 && System.nanoTime() < deadline) {
                Shadows.shadowOf(Looper.getMainLooper()).idle()
                Thread.sleep(10L)
            }
            assertEquals("WebView setup must run on Main Looper", 0L, loadStarted.count)

            val realClient = capturedClient.get()
            assertNotNull("mintTokenInEphemeralWebView must install WebViewClient", realClient)

            val lmkDetail = mock(RenderProcessGoneDetail::class.java)
            `when`(lmkDetail.didCrash()).thenReturn(false)

            val startMs = System.nanoTime() / 1_000_000L
            val handled = realClient!!.onRenderProcessGone(mockWebView, lmkDetail)
            assertTrue("onRenderProcessGone MUST return true", handled)

            val outcome = withTimeoutOrNull(2_000L) { mintJob.await() }
            val elapsedMs = (System.nanoTime() / 1_000_000L) - startMs
            assertNull("LMK eviction must abort minting cleanly with null", outcome)
            assertTrue("mintTokenInEphemeralWebView must unblock immediately (took ${elapsedMs}ms)", elapsedMs < 1_000L)

            provider.destroyWebViewSafely(mockWebView, skipLoadBlank = false)
            provider.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            verify(mockParent, times(1)).removeView(mockWebView)
            verify(mockWebView, times(1)).destroy()
            verify(mockWebView, never()).loadUrl(anyString())

            val throwingClient = provider.createBotGuardWebViewClient(
                onMainFrameError = {},
                onRenderProcessTerminated = { throw IllegalStateException("callback boom") },
            )
            val fallbackWv = mock(WebView::class.java)
            assertTrue(throwingClient.onRenderProcessGone(fallbackWv, lmkDetail))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            verify(fallbackWv, times(1)).destroy()
        } finally {
            provider.release()
        }
    }

    @Test
    fun visitorDataSingleFlightCoalescesFailedRequestsAndSurvivesCallerTimeout() = runBlocking {
        val base = ApplicationProvider.getApplicationContext<Context>()

        val failProvider = PoTokenProvider(base, httpEngine)
        try {
            failProvider.awaitPrefsRestoredForTest()
            server.enqueue(MockResponse().setResponseCode(500).setBodyDelay(150, TimeUnit.MILLISECONDS))
            failProvider.swJsDataUrl = server.url("/sw_fail").toString()

            assertNull(failProvider.getCachedVisitorDataNonBlocking())
            val results = listOf(
                async(Dispatchers.IO) { failProvider.getOrFetchVisitorData() },
                async(Dispatchers.IO) { failProvider.getOrFetchVisitorData() },
            ).awaitAll()

            assertEquals(listOf("", ""), results)
            assertEquals("Concurrent callers must coalesce into 1 single /sw.js_data request", 1, server.requestCount)
        } finally {
            failProvider.release()
        }

        val timeoutProvider = PoTokenProvider(base, httpEngine)
        try {
            timeoutProvider.awaitPrefsRestoredForTest()
            val expectedVd = "CgtBQkNERUZHSElKSyi9u82-BjIKCgJWThIEGgAgUQ%3D%3D"
            server.enqueue(
                MockResponse()
                    .setResponseCode(200)
                    .setBodyDelay(350, TimeUnit.MILLISECONDS)
                    .setBody(")]}'\n[[\"yt\",null,[[[\"v\",\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\",\"11\",\"12\",\"$expectedVd\"]]]]]"),
            )
            timeoutProvider.swJsDataUrl = server.url("/sw_delayed").toString()

            val timedOut = withTimeoutOrNull(120L) {
                timeoutProvider.getOrFetchVisitorData()
            }
            assertNull("Caller should time out at 120ms", timedOut)

            val populated = withTimeoutOrNull(2_000L) {
                while (true) {
                    timeoutProvider.getCachedVisitorDataNonBlocking()?.let { return@withTimeoutOrNull it }
                    delay(20L)
                }
            }
            assertEquals(expectedVd, populated)
            assertEquals(2, server.requestCount)
        } finally {
            timeoutProvider.release()
        }
    }

    private fun PoTokenProvider.deadline(field: String): AtomicLong =
        javaClass.getDeclaredField(field).apply { isAccessible = true }.get(this) as AtomicLong

    @Test
    fun staleChallengeFailureCannotRestoreBackoffAndNewFailuresStillEscalate() = runBlocking {
        val transport = mock(UnifiedHttpEngine::class.java)
        val started = CompletableDeferred<Job>()
        val resume = CountDownLatch(1)
        whenever(transport.postJson(anyArg(), anyArg(), anyArg(), anyArg())).thenAnswer {
            val caller = it.rawArguments.last() as Continuation<*>
            started.complete(caller.context.job)
            resume.await(5, TimeUnit.SECONDS)
            HttpResult(500, byteArrayOf(), "h2", 1)
        }
        val provider = PoTokenProvider(ApplicationProvider.getApplicationContext(), transport)
        try {
            provider.awaitPrefsRestoredForTest()
            provider.seedVisitorDataForTest("old")
            provider.warmUpAsync()
            val old = withTimeout(3_000) { started.await() }
            provider.resetPlaybackIdentityContext()
            resume.countDown()
            withTimeout(3_000) { old.join() }
            val deadline = provider.deadline("nextAllowedRetryAtMs")
            assertEquals(0L, deadline.get())
            assertFalse(provider.credentialState == CredentialState.FAILED)

            provider.seedVisitorDataForTest("new")
            for (wait in listOf(30_000L, 120_000L, 600_000L)) {
                deadline.set(0)
                val before = System.currentTimeMillis()
                provider.warmUpAsync()
                withTimeout(3_000) {
                    while (provider.credentialState != CredentialState.FAILED) delay(5)
                }
                assertTrue(deadline.get() in (before + wait)..(System.currentTimeMillis() + wait))
            }
        } finally {
            resume.countDown()
            provider.release()
        }
    }

    @Test
    fun staleBackgroundVisitorFailureCannotBlockNextIdentity() = runBlocking {
        val transport = mock(UnifiedHttpEngine::class.java)
        val started = CompletableDeferred<Job>()
        val resume = CountDownLatch(1)
        whenever(transport.get(anyArg(), anyArg())).thenAnswer {
            val caller = it.rawArguments.last() as Continuation<*>
            started.complete(caller.context.job)
            resume.await(5, TimeUnit.SECONDS)
            HttpResult(500, byteArrayOf(), "h2", 1)
        }
        val provider = PoTokenProvider(ApplicationProvider.getApplicationContext(), transport)
        try {
            provider.awaitPrefsRestoredForTest()
            assertNull(provider.getCachedVisitorDataNonBlocking())
            val old = withTimeout(3_000) { started.await() }
            provider.resetPlaybackIdentityContext()
            resume.countDown()
            withTimeout(3_000) { old.join() }
            assertEquals(0L, provider.deadline("nextVisitorDataBgRetryAtMs").get())
        } finally {
            resume.countDown()
            provider.release()
        }
    }

    @Test
    fun resetRejectsLateMintEvenWhenVisitorValueIsReused() = runBlocking {
        val provider = PoTokenProvider(ApplicationProvider.getApplicationContext(), httpEngine)
        try {
            provider.awaitPrefsRestoredForTest()
            provider.seedVisitorDataForTest("same")
            val generation = provider.deadline("identityGeneration").get()
            val token = "A".repeat(128)
            provider.resetPlaybackIdentityContext()
            provider.seedVisitorDataForTest("same")
            assertNull(provider.installMintedToken(generation, "same", token, System.currentTimeMillis(), 600_000))
            assertNull(provider.getCachedToken())
        } finally {
            provider.release()
        }
    }

    @Test
    fun routineVisitorDataRotationDoesNotFireOnIdentityChangedOrDropWarmUp() = runBlocking {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val provider = PoTokenProvider(base, httpEngine)
        val identityChangedCalls = java.util.concurrent.atomic.AtomicInteger(0)
        provider.onIdentityChanged = { identityChangedCalls.incrementAndGet() }

        try {
            provider.awaitPrefsRestoredForTest()
            val oldVd = "CgtPTERfVklTSVRPUl9EQVRBMTIzNDU2Nzg5MA%3D%3D"
            val newVd = "CgtORVdfVklTSVRPUl9EQVRBMTIzNDU2Nzg5MA%3D%3D"
            provider.seedVisitorDataForTest(oldVd, fetchedAtMs = System.currentTimeMillis() - 13L * 3600_000L)
            identityChangedCalls.set(0)

            server.enqueue(
                MockResponse()
                    .setResponseCode(200)
                    .setBody(")]}'\n[[\"yt\",null,[[[\"v\",\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\",\"11\",\"12\",\"$newVd\"]]]]]"),
            )
            val swUrl = server.url("/sw_rotate").toString()
            provider.swJsDataUrl = swUrl
            val fetched = provider.getOrFetchVisitorData()
            assertEquals(newVd, fetched)
            assertEquals(
                "Routine 12h visitorData refresh must NOT invoke onIdentityChanged (NET-B13)",
                0,
                identityChangedCalls.get(),
            )

            provider.resetPlaybackIdentityContext()
            assertEquals(1, identityChangedCalls.get())
        } finally {
            provider.release()
        }
    }
}
