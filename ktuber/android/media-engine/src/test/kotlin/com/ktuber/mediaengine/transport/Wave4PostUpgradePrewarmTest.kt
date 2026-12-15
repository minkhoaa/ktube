package com.ktuber.mediaengine.transport

import android.content.Context
import android.net.http.HttpEngine
import android.net.http.UrlRequest as PlatformUrlRequest
import androidx.test.core.app.ApplicationProvider
import org.chromium.net.CronetEngine
import org.chromium.net.UrlRequest as CronetUrlRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class Wave4PostUpgradePrewarmTest {

    @Test
    fun upgradesToCronetAndImmediatelyPrewarmsYoutubeQuicSocket() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val prewarmRequestedUrls = CopyOnWriteArrayList<String>()
        val prewarmStartedLatch = CountDownLatch(1)

        val fakeCronet = mock(CronetEngine::class.java)
        val fakeBuilder = mock(CronetUrlRequest.Builder::class.java)
        val fakeRequest = mock(CronetUrlRequest::class.java)

        `when`(fakeCronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            prewarmRequestedUrls.add(inv.getArgument(0))
            fakeBuilder
        }
        `when`(fakeBuilder.setHttpMethod(anyString())).thenReturn(fakeBuilder)
        `when`(fakeBuilder.build()).thenReturn(fakeRequest)
        doAnswer {
            prewarmStartedLatch.countDown()
            null
        }.`when`(fakeRequest).start()

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = { fakeCronet },
        )

        try {
            assertTrue(engine.awaitAsyncInitForTest(3_000L))
            assertEquals(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3, engine.activeTransport)
            assertTrue(
                "Upgrading to Tier-2 GMS Cronet MUST immediately prewarm www.youtube.com over QUIC",
                prewarmStartedLatch.await(2, TimeUnit.SECONDS),
            )
            assertTrue(
                "Expected https://www.youtube.com/generate_204 prewarm, saw=$prewarmRequestedUrls",
                prewarmRequestedUrls.contains("https://www.youtube.com/generate_204"),
            )
        } finally {
            engine.close()
        }
    }

    @Test
    @Config(sdk = [34])
    fun api34UpgradesToPlatformHttpEngineAndImmediatelyPrewarmsYoutubeQuicSocket() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val prewarmRequestedUrls = CopyOnWriteArrayList<String>()
        val prewarmStartedLatch = CountDownLatch(1)

        val fakePlatformEngine = mock(HttpEngine::class.java)
        val fakeBuilder = mock(PlatformUrlRequest.Builder::class.java)
        val fakeRequest = mock(PlatformUrlRequest::class.java)

        `when`(fakePlatformEngine.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            prewarmRequestedUrls.add(inv.getArgument(0))
            fakeBuilder
        }
        `when`(fakeBuilder.setHttpMethod(anyString())).thenReturn(fakeBuilder)
        `when`(fakeBuilder.build()).thenReturn(fakeRequest)
        doAnswer {
            prewarmStartedLatch.countDown()
            null
        }.`when`(fakeRequest).start()

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { fakePlatformEngine },
            cronetEngineFactory = { null },
        )

        try {
            assertTrue(engine.awaitAsyncInitForTest(3_000L))
            assertEquals(UnifiedHttpEngine.TRANSPORT_HTTP_ENGINE_H3, engine.activeTransport)
            assertTrue(
                "Upgrading to Tier-1 Platform HttpEngine MUST immediately prewarm www.youtube.com over QUIC",
                prewarmStartedLatch.await(2, TimeUnit.SECONDS),
            )
            assertTrue(
                "Expected https://www.youtube.com/generate_204 prewarm, saw=$prewarmRequestedUrls",
                prewarmRequestedUrls.contains("https://www.youtube.com/generate_204"),
            )
        } finally {
            engine.close()
        }
    }

    @Test
    fun closeBeforeUpgradeCompletesDoesNotFirePostUpgradePrewarm() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val initStarted = CountDownLatch(1)
        val allowFinish = CountDownLatch(1)
        val fakeCronet = mock(CronetEngine::class.java)

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = {
                initStarted.countDown()
                allowFinish.await(5, TimeUnit.SECONDS)
                fakeCronet
            },
        )

        assertTrue(initStarted.await(2, TimeUnit.SECONDS))
        engine.close()
        allowFinish.countDown()
        assertTrue(engine.awaitAsyncInitForTest(3_000L))

        verify(fakeCronet, never()).newUrlRequestBuilder(anyString(), any(), any())
    }

    @Test
    fun coldStartOkHttpPrewarmDoesNotSuppressPostUpgradeQuicPrewarm() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val initStarted = CountDownLatch(1)
        val allowUpgrade = CountDownLatch(1)
        val prewarmRequestedUrls = CopyOnWriteArrayList<String>()
        val quicPrewarmStarted = CountDownLatch(1)

        val fakeCronet = mock(CronetEngine::class.java)
        val fakeBuilder = mock(CronetUrlRequest.Builder::class.java)
        val fakeRequest = mock(CronetUrlRequest::class.java)

        `when`(fakeCronet.newUrlRequestBuilder(anyString(), any(), any())).thenAnswer { inv ->
            prewarmRequestedUrls.add(inv.getArgument(0))
            fakeBuilder
        }
        `when`(fakeBuilder.setHttpMethod(anyString())).thenReturn(fakeBuilder)
        `when`(fakeBuilder.build()).thenReturn(fakeRequest)
        doAnswer {
            quicPrewarmStarted.countDown()
            null
        }.`when`(fakeRequest).start()

        val engine = UnifiedHttpEngine(
            context = context,
            platformEngineFactory = { null },
            cronetEngineFactory = {
                initStarted.countDown()
                allowUpgrade.await(5, TimeUnit.SECONDS)
                fakeCronet
            },
        )

        try {
            assertTrue(initStarted.await(2, TimeUnit.SECONDS))
            // Simulate KtuberMedia3Engine.init calling prewarmHost("www.youtube.com") during
            // the Tier-3 OkHttp cold-start window BEFORE Cronet finishes initializing.
            assertEquals(UnifiedHttpEngine.TRANSPORT_OKHTTP_H2, engine.activeTransport)
            engine.prewarmHost("www.youtube.com")

            // Complete upgrade to Tier-2 GMS Cronet -> rate limiter MUST reset so QUIC socket warms immediately!
            allowUpgrade.countDown()
            assertTrue(engine.awaitAsyncInitForTest(3_000L))
            assertEquals(UnifiedHttpEngine.TRANSPORT_GMS_CRONET_H3, engine.activeTransport)
            assertTrue(
                "Post-upgrade QUIC prewarm MUST still fire even after cold-start OkHttp prewarm",
                quicPrewarmStarted.await(2, TimeUnit.SECONDS),
            )
            assertTrue(
                "Expected https://www.youtube.com/generate_204 on upgraded Cronet, saw=$prewarmRequestedUrls",
                prewarmRequestedUrls.contains("https://www.youtube.com/generate_204"),
            )
        } finally {
            engine.close()
        }
    }
}
