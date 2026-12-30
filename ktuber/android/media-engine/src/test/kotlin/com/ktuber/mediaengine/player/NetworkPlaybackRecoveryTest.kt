package com.ktuber.mediaengine.player

import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeException
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.*
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class NetworkPlaybackRecoveryTest {
    @get:Rule val temp = TemporaryFolder()

    private val extractor = mock<InnerTubeExtractor>()
    private lateinit var listener: Player.Listener
    private var validated: ((Long) -> Unit)? = null
    private val request = PlayVideoRequest("main", "vod", privatePlayback = true)
    private val network = InnerTubeException("vod", "NETWORK_ERROR", "secret", listOf("ANDROID"),
        UnknownHostException("https://example.org?sig=secret"))

    private fun awaitMain(done: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (!done() && System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        assertTrue(done())
    }

    private fun KtuberMedia3Engine.start(refresh: Boolean = false, privatePlayback: Boolean = true): Result<Map<String, Any?>> {
        val result = CoroutineScope(Dispatchers.Main.immediate).async {
            runCatching { playVideo(request.copy(forceRefresh = refresh, privatePlayback = privatePlayback)) }
        }
        awaitMain { result.isCompleted }
        return runBlocking { result.await() }
    }

    private fun fixture(failFirst: Boolean, body: KtuberMedia3Engine.() -> Unit) {
        val player = mock<ExoPlayer> {
            on { currentMediaItem } doReturn MediaItem.Builder().setMediaId("vod").build()
            on { currentTimeline } doReturn Timeline.EMPTY
            on { currentTracks } doReturn Tracks.EMPTY
            on { videoSize } doReturn VideoSize.UNKNOWN
            on { trackSelectionParameters } doReturn TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
            on { playbackParameters } doReturn PlaybackParameters.DEFAULT
            on { playbackState } doReturn Player.STATE_READY
            on { isPlaying } doReturn true
            on { playWhenReady } doReturn true
        }
        doAnswer { listener = it.getArgument(0); null }.whenever(player).addListener(any())
        doAnswer { validated = it.getArgument(0); null }.whenever(extractor).onValidatedNetwork = anyOrNull()
        val manifest = makeProgressiveManifest("vod", "https://example.org/v")
        runBlocking {
            whenever(extractor.getManifest("vod", PlaybackRole.WATCH, false)).thenAnswer {
                if (failFirst) throw network
                manifest
            }
            whenever(extractor.getManifest("vod", PlaybackRole.WATCH, true)).thenReturn(manifest)
        }
        val engine = KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext(),
            cacheDir = temp.newFolder(),
            httpEngineOverride = mock<UnifiedHttpEngine> {
                on { activeTransport } doReturn "h2"
                on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
            },
            poTokenProviderOverride = mock(),
            extractorOverride = extractor,
            playerFactoryOverride = { player },
        )
        try {
            engine.onFlutterAttached()
            engine.setBackgroundPlaybackEnabled(true)
            engine.body()
        } finally {
            engine.releaseAll()
        }
    }

    @Test fun extractionFailureHasMatchingSafeDetailsAndFreshPlayClearsLatch() = fixture(true) {
        val failure = start().exceptionOrNull()!!
        val details = playFailureDetails("main", "vod", failure)
        assertEquals("extraction", details["stage"])
        assertEquals("NETWORK_UNAVAILABLE", details["errorCategory"])
        assertEquals(true, details["recoverableNetwork"])
        assertFalse(details.toString().contains("secret"))
        val snapshot = getSlotSnapshot("main")!!
        assertEquals("error", snapshot["status"])
        assertEquals("NETWORK", (snapshot["diagnostic"] as Map<*, *>)["terminalFailureKind"])
        start(true).getOrThrow()
        val next = getSlotSnapshot("main")!!
        assertNotEquals(snapshot["playGeneration"], next["playGeneration"])
        assertNull(next["diagnostic"])
        assertEquals("playing", next["status"])
    }

    @Test fun midPlayPrivacySurvivesDetachedRetryAndReattachment() = fixture(false) {
        start(privatePlayback = false).getOrThrow()
        listener.onIsPlayingChanged(true)
        val snapshot = getSlotSnapshot("main")!!
        val generation = snapshot["playGeneration"] as Long
        assertFalse(markWatchPrivate("vod", generation - 1))
        assertEquals(false, getSlotSnapshot("main")!!["privatePlayback"])
        assertTrue(markWatchPrivate("vod", generation))
        onFlutterDetached { true }
        listener.onPlayerError(PlaybackException("network", network.cause,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED))
        whenever(extractor.validatedRecoveryRevision).thenReturn(0L)
        checkNotNull(validated)(0L)
        awaitMain { getSlotSnapshot("main")?.get("status") == "playing" }
        onFlutterAttached()
        assertEquals(1, getSlotSnapshot("main")!!["networkRetries"])
        assertEquals(true, getSlotSnapshot("main")!!["privatePlayback"])
        start(privatePlayback = false).getOrThrow()
        assertEquals(false, getSlotSnapshot("main")!!["privatePlayback"])
    }

    @Test fun detachedStartupTimeoutCatchesUpToNewValidatedEpochOnce() = fixture(false) {
        start().getOrThrow()
        listener.onIsPlayingChanged(true)
        onFlutterDetached { true }
        val callback = checkNotNull(validated)
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val fresh = makeProgressiveManifest("vod", "https://example.org/v").copy(networkEpoch = 2)
        runBlocking {
            whenever(extractor.getManifest("vod", PlaybackRole.WATCH, true)).thenAnswer {
                started.countDown()
                check(release.await(5, TimeUnit.SECONDS))
                throw SocketTimeoutException()
            }.thenReturn(fresh)
        }
        listener.onPlayerError(PlaybackException("network", network.cause,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED))
        whenever(extractor.currentNetworkEpoch()).thenReturn(1L)
        whenever(extractor.validatedEpoch).thenReturn(1L)
        whenever(extractor.currentNetworkRecoveryRevision()).thenReturn(1L)
        whenever(extractor.validatedRecoveryRevision).thenReturn(1L)
        callback(1L)
        try {
            awaitMain { started.count == 0L }
            whenever(extractor.currentNetworkEpoch()).thenReturn(2L)
            whenever(extractor.validatedEpoch).thenReturn(2L)
            whenever(extractor.currentNetworkRecoveryRevision()).thenReturn(2L)
            whenever(extractor.validatedRecoveryRevision).thenReturn(2L)
            callback(2L)
            shadowOf(Looper.getMainLooper()).idleFor(5, TimeUnit.SECONDS)
            assertEquals(1, getSlotSnapshot("main")!!["networkRetries"])
        } finally {
            release.countDown()
        }
        awaitMain { getSlotSnapshot("main")?.get("status") == "playing" }
        val restored = getSlotSnapshot("main")!!
        assertEquals(2, restored["networkRetries"])
        callback(2L)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(restored["playGeneration"], getSlotSnapshot("main")!!["playGeneration"])
    }

    @Test fun sameNetworkRevalidationDuringRetryCatchesUpOnceWithoutEpochChange() = fixture(false) {
        start().getOrThrow()
        listener.onIsPlayingChanged(true)
        onFlutterDetached { true }
        val callback = checkNotNull(validated)
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val retryTwoStarted = CountDownLatch(1)
        runBlocking {
            whenever(extractor.getManifest("vod", PlaybackRole.WATCH, true)).thenAnswer {
                started.countDown()
                check(release.await(5, TimeUnit.SECONDS))
                throw SocketTimeoutException()
            }.thenAnswer {
                retryTwoStarted.countDown()
                throw SocketTimeoutException()
            }
        }
        listener.onPlayerError(PlaybackException("network", network.cause,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED))
        whenever(extractor.currentNetworkEpoch()).thenReturn(1L)
        whenever(extractor.validatedEpoch).thenReturn(1L)
        whenever(extractor.currentNetworkRecoveryRevision()).thenReturn(1L)
        whenever(extractor.validatedRecoveryRevision).thenReturn(1L)
        callback(1L)
        try {
            awaitMain { started.count == 0L }
            whenever(extractor.currentNetworkEpoch()).thenReturn(1L)
            whenever(extractor.validatedEpoch).thenReturn(1L)
            whenever(extractor.currentNetworkRecoveryRevision()).thenReturn(2L)
            whenever(extractor.validatedRecoveryRevision).thenReturn(2L)
            callback(2L)
            shadowOf(Looper.getMainLooper()).idleFor(5, TimeUnit.SECONDS)
            assertEquals(1, getSlotSnapshot("main")!!["networkRetries"])
        } finally {
            release.countDown()
        }
        awaitMain { retryTwoStarted.count == 0L }
        awaitMain { getSlotSnapshot("main")?.get("status") == "error" }
        val capped = getSlotSnapshot("main")!!
        assertEquals(2, capped["networkRetries"])
        assertEquals(1L, extractor.currentNetworkEpoch())
        whenever(extractor.currentNetworkRecoveryRevision()).thenReturn(3L)
        whenever(extractor.validatedRecoveryRevision).thenReturn(3L)
        callback(3L)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(capped["playGeneration"], getSlotSnapshot("main")!!["playGeneration"])
        assertEquals(2, getSlotSnapshot("main")!!["networkRetries"])
    }

    @Test fun extractorIncrementsRecoveryRevisionOnSameNetworkRevalidationWithoutEpochChange() {
        val context = ApplicationProvider.getApplicationContext<android.app.Application>()
        val cm = context.getSystemService(android.content.Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
        val realExtractor = InnerTubeExtractor(
            context = context,
            httpEngine = mock(),
            poTokenProvider = mock(),
        )
        try {
            val events = mutableListOf<Long>()
            realExtractor.onValidatedNetwork = events::add
            val callback = shadowOf(cm).networkCallbacks.single()
            val network = mock<android.net.Network> { on { networkHandle } doReturn 42L }
            val validatedCaps = mock<android.net.NetworkCapabilities> {
                on { hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) } doReturn true
                on { hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) } doReturn true
                on { hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED) } doReturn true
            }
            val unvalidatedCaps = mock<android.net.NetworkCapabilities> {
                on { hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) } doReturn true
                on { hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) } doReturn true
                on { hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED) } doReturn false
            }
            callback.onAvailable(network)
            callback.onCapabilitiesChanged(network, validatedCaps)
            assertEquals(0L, realExtractor.currentNetworkEpoch())
            assertEquals(0L, realExtractor.currentNetworkRecoveryRevision())
            assertEquals(0L, realExtractor.validatedRecoveryRevision)
            assertTrue(events.isEmpty())

            callback.onCapabilitiesChanged(network, unvalidatedCaps)
            assertNull(realExtractor.validatedRecoveryRevision)
            assertEquals(0L, realExtractor.currentNetworkEpoch())
            assertEquals(0L, realExtractor.currentNetworkRecoveryRevision())

            callback.onCapabilitiesChanged(network, validatedCaps)
            assertEquals(0L, realExtractor.currentNetworkEpoch())
            assertEquals(1L, realExtractor.currentNetworkRecoveryRevision())
            assertEquals(1L, realExtractor.validatedRecoveryRevision)
            assertEquals(listOf(1L), events)

            callback.onCapabilitiesChanged(network, validatedCaps)
            assertEquals(1L, realExtractor.currentNetworkRecoveryRevision())
            assertEquals(listOf(1L), events)

            realExtractor.clearNetworkCaches()
            assertEquals(1L, realExtractor.currentNetworkEpoch())
            assertEquals(2L, realExtractor.currentNetworkRecoveryRevision())
        } finally {
            realExtractor.release()
        }
    }

    @Test fun retainedMainRetriesOnceAndReattachmentRevokesTheLease() = fixture(false) {
        start().getOrThrow()
        listener.onIsPlayingChanged(true)
        assertNull(validated)
        onFlutterDetached { true }
        val callback = checkNotNull(validated)
        listener.onPlayerError(PlaybackException("network", network.cause,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED))
        val failed = getSlotSnapshot("main")!!
        assertEquals("error", failed["status"])
        whenever(extractor.validatedRecoveryRevision).thenReturn(0L)
        callback(0)
        callback(0)
        awaitMain { getSlotSnapshot("main")?.get("status") == "playing" }
        onFlutterAttached()
        val restored = getSlotSnapshot("main")!!
        assertNotEquals(failed["playGeneration"], restored["playGeneration"])
        assertEquals(1, restored["networkRetries"])
        assertEquals(true, restored["privatePlayback"])
        assertNull(validated)
        callback(0)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(restored["playGeneration"], getSlotSnapshot("main")?.get("playGeneration"))
    }


    private fun makeProgressiveManifest(videoId: String, url: String): EngineStreamManifest {
        val progressive = EngineStreamFormat(
            itag = 18,
            url = url,
            mimeType = "video/mp4",
            codecs = "avc1.42001E, mp4a.40.2",
            width = 640,
            height = 360,
            fps = 30,
            qualityLabel = "360p",
            bitrate = 500_000,
            averageBitrate = 500_000,
            contentLength = 1_000_000L,
            approxDurationMs = 30_000L,
            initRange = null,
            indexRange = null,
            audioTrack = null,
            isVideo = true,
            isAudio = true,
            isProgressive = true,
        )
        return EngineStreamManifest(
            videoId = videoId,
            title = "Progressive Test",
            durationMs = 30_000L,
            isLive = false,
            clientUsed = "ANDROID_20_10_38",
            userAgent = "ua",
            hlsManifestUrl = null,
            dashManifestUrl = null,
            serverAbrStreamingUrl = null,
            videoStreams = emptyList(),
            audioStreams = emptyList(),
            progressiveStreams = listOf(progressive),
            captionTracks = emptyList(),
            fetchedAtMs = 1_000L,
            expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 30L,
            protocol = "h3",
        )
    }
}
