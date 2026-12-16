package com.ktuber.mediaengine.player

import android.content.Context
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.VideoSize
import androidx.media3.common.TrackGroup
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.dash.CodecCapabilityInfo
import com.ktuber.mediaengine.dash.HardwareCodecProfile
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenBundle
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.sabr.KtuberLoadErrorHandlingPolicy
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.argumentCaptor
import org.mockito.kotlin.any
import org.mockito.kotlin.doAnswer
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.eq
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.times
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class MediaEngineRedTeamFixesTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    // =========================================================================
    // [P0-5] StableUriDataSource 302 redirect handling & live stream bypass
    // =========================================================================

    private class RedirectingFakeDataSource(
        private val redirectedUri: Uri,
        private val payload: ByteArray = "EXTM3U".toByteArray(),
    ) : BaseDataSource(/* isNetwork = */ true), HttpDataSource {
        private var readOffset = 0
        private var open = false

        override fun open(dataSpec: DataSpec): Long {
            readOffset = 0
            open = true
            transferStarted(dataSpec)
            return payload.size.toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val remaining = payload.size - readOffset
            if (remaining <= 0) return C.RESULT_END_OF_INPUT
            val n = minOf(length, remaining)
            System.arraycopy(payload, readOffset, buffer, offset, n)
            readOffset += n
            bytesTransferred(n)
            return n
        }

        override fun getUri(): Uri? = if (open) redirectedUri else null
        override fun close() {
            if (open) {
                open = false
                transferEnded()
            }
        }

        override fun setRequestProperty(name: String, value: String) = Unit
        override fun clearRequestProperty(name: String) = Unit
        override fun clearAllRequestProperties() = Unit
        override fun getResponseCode(): Int = 200
        override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
    }

    @Test
    fun `StableUriDataSource preserves 302 redirect URI for HLS or DASH manifests while stabilizing GoogleVideo videoplayback URLs`() {
        val hlsRequestUri = Uri.parse("https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc/index.m3u8")
        val hlsRedirectedUri = Uri.parse("https://rr5---sn.googlevideo.com/live/sub/playlist.m3u8")

        val hlsStable = StableUriDataSource(RedirectingFakeDataSource(hlsRedirectedUri))
        hlsStable.open(DataSpec(hlsRequestUri))
        assertEquals(
            "Non-/videoplayback HLS manifest MUST return post-302 redirected upstream URI",
            hlsRedirectedUri,
            hlsStable.uri,
        )
        hlsStable.close()

        val gvcRequestUri = Uri.parse("https://rr2---sn.googlevideo.com/videoplayback?itag=247&expire=OLD&clen=4096")
        val gvcRewrittenUri = Uri.parse("https://rr9---sn.googlevideo.com/videoplayback?itag=247&expire=OLD&clen=4096&range=0-1023&rn=1")

        val gvcStable = StableUriDataSource(RedirectingFakeDataSource(gvcRewrittenUri))
        gvcStable.open(DataSpec(gvcRequestUri))
        assertEquals(
            "GoogleVideo /videoplayback MUST return openedUri to prevent SimpleCache exo_redir poisoning",
            gvcRequestUri,
            gvcStable.uri,
        )
        gvcStable.close()
    }

    @Test
    fun `buildMediaDataSourceFactory bypasses StableUriDataSource and SimpleCache when useCache is false for Live streams`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_live_bypass")
        val redirectedLiveUri = Uri.parse("https://rr7---sn.googlevideo.com/api/manifest/hls_playlist/live/chunk.m3u8")
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = RedirectingFakeDataSource(redirectedLiveUri)
            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mock(),
        )
        try {
            val liveFactory = engine.buildMediaDataSourceFactory(
                slot = KtuberMedia3Engine.SLOT_MAIN,
                videoId = "liveVid0001",
                userAgent = "ua",
                useCache = false,
            )
            val ds = liveFactory.createDataSource()
            assertFalse("Live stream DataSource must NOT be wrapped in StableUriDataSource", ds is StableUriDataSource)
            assertFalse("Live stream DataSource must NOT be wrapped in CacheDataSource", ds is CacheDataSource)

            val liveReqUri = Uri.parse("https://manifest.googlevideo.com/api/manifest/hls_variant/live.m3u8")
            ds.open(DataSpec(liveReqUri))
            assertEquals(redirectedLiveUri, ds.uri)
            ds.close()
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // [P1-1] Deferred PoToken warm-up & non-blocking cold start
    // =========================================================================

    @Test
    fun `engine init does NOT eagerly trigger poTokenProvider warmUpAsync on cold start`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_deferred_potoken")
        val mockPoToken = mock<PoTokenProvider>()
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
        }
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = mock(),
        )
        try {
            verify(mockPoToken, never()).warmUpAsync()
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // [P1-2] True ABR by default on Watch vs user-explicit setQuality
    // [P1-7] isDefault in availableAudioTracks
    // [P0-4] getSlotSnapshot for Background Play restore
    // [P2] Flat Equalizer does not retain/allocate DSP
    // =========================================================================

    @Test
    fun `playVideo enables True ABR cap while setQuality pins explicit height, returns isDefault audio tracks, and exposes getSlotSnapshot`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_abr_snapshot")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val mockExtractor = mock<InnerTubeExtractor>()
        val manifest = makeDashManifest(videoId = "abrVid00001")
        whenever(mockExtractor.getCachedManifest("abrVid00001", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("abrVid00001", PlaybackRole.WATCH, false)).thenReturn(manifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
        )
        try {
            // Before playback, snapshot is null.
            assertNull(engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_MAIN))

            val result = engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "abrVid00001",
                    role = PlaybackRole.WATCH,
                    title = "Background Play Title",
                    author = "KTuber Author",
                    thumbnailUrl = "https://i.ytimg.com/vi/abrVid00001/hqdefault.jpg",
                    preferredQualityHeight = 1080,
                    preferVietnameseAudio = true,
                    autoPlay = false,
                ),
            )
            // Exercise provisional options before pumping Media3's asynchronous track callbacks.

            // [P1-2] playVideo with preferredQualityHeight=1080 caps maxVideoHeight WITHOUT disabling ABR!
            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            assertEquals(1080, player.trackSelectionParameters.maxVideoHeight)
            assertFalse(
                "playVideo preferredQualityHeight must preserve True ABR (forceHighestSupportedBitrate == false)",
                player.trackSelectionParameters.forceHighestSupportedBitrate,
            )

            // [P1-7] availableAudioTracks in playVideo return map MUST contain isDefault!
            @Suppress("UNCHECKED_CAST")
            val audioTracks = result["availableAudioTracks"] as List<Map<String, Any?>>
            assertEquals(2, audioTracks.size)
            val enTrack = audioTracks.first { it["id"] == "en.4" }
            val viTrack = audioTracks.first { it["id"] == "vi.3" }
            assertEquals(true, enTrack["isDefault"])
            assertEquals(false, viTrack["isDefault"])

            // [P1-2] User explicitly calling setQuality(slot, 720) locks forceHighestSupportedBitrate = true.
            val tracksEvents = mutableListOf<Map<String, Any?>>()
            val listener = object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) {
                    if (event["type"] == "tracksChanged") tracksEvents.add(event)
                }
            }
            engine.addListener(listener)
            engine.setQuality(KtuberMedia3Engine.SLOT_MAIN, 720)
            engine.removeListener(listener)

            assertEquals(720, player.trackSelectionParameters.maxVideoHeight)
            assertTrue(
                "Explicit setQuality(720) must prioritize selecting close to 720p (forceHighestSupportedBitrate == true)",
                player.trackSelectionParameters.forceHighestSupportedBitrate,
            )

            // [P1-7] tracksChanged event also includes isDefault!
            assertTrue(tracksEvents.isNotEmpty())
            @Suppress("UNCHECKED_CAST")
            val eventAudioTracks = tracksEvents.last()["availableAudioTracks"] as List<Map<String, Any?>>
            assertEquals(true, eventAudioTracks.first { it["id"] == "en.4" }["isDefault"])
            assertEquals(false, eventAudioTracks.first { it["id"] == "vi.3" }["isDefault"])

            // Switching back to Auto via setQuality(0) restores unconstrained True ABR.
            engine.setQuality(KtuberMedia3Engine.SLOT_MAIN, 0)
            assertEquals(Int.MAX_VALUE, player.trackSelectionParameters.maxVideoHeight)
            assertFalse(player.trackSelectionParameters.forceHighestSupportedBitrate)

            // [P0-4] getSlotSnapshot returns all 14 contract keys while active.
            val snapshot = engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_MAIN)
            assertNotNull("Active slot must expose non-null activeSnapshot", snapshot)
            assertEquals("abrVid00001", snapshot!!["videoId"])
            assertEquals("Background Play Title", snapshot["title"])
            assertEquals("KTuber Author", snapshot["author"])
            assertEquals("https://i.ytimg.com/vi/abrVid00001/hqdefault.jpg", snapshot["thumbnailUrl"])
            assertTrue(snapshot["status"] in listOf("loading", "playing", "paused"))
            assertEquals(120_000L, snapshot["durationMs"])
            assertEquals("Auto", snapshot["selectedQuality"])
            assertEquals("vi.3", snapshot["selectedAudioTrackId"])
            assertEquals(false, snapshot["isFirstFrameRendered"])
            assertTrue(snapshot.containsKey("positionMs"))
            assertTrue(snapshot.containsKey("width"))
            assertTrue(snapshot.containsKey("height"))
            assertTrue((snapshot["availableQualities"] as List<*>).contains("1080p"))
            @Suppress("UNCHECKED_CAST")
            val snapAudios = snapshot["availableAudioTracks"] as List<Map<String, Any?>>
            assertEquals(true, snapAudios.first { it["id"] == "en.4" }["isDefault"])

            val pendingEffects = engine.setEqualizer("shorts", emptyList(), 420, 750)
            assertEquals(false, pendingEffects["applied"])
            assertNull(pendingEffects["error"])
            assertTrue(pendingEffects.containsKey("bassBoostSupported"))
            assertTrue(pendingEffects.containsKey("virtualizerSupported"))
            assertEquals(true, engine.setEqualizer("shorts", emptyList())["applied"])

            engine.setAudioOnlyMode("main", true)
            assertTrue(C.TRACK_TYPE_VIDEO in player.trackSelectionParameters.disabledTrackTypes)
            assertEquals(true, engine.getSlotSnapshot("main")!!["isAudioOnly"])
            engine.setAudioOnlyMode("main", false)
            assertFalse(C.TRACK_TYPE_VIDEO in player.trackSelectionParameters.disabledTrackTypes)

            // [P2] Flat Equalizer gains must cleanly release/avoid allocating DSP and clear pending state.
            assertTrue(engine.setEqualizer(KtuberMedia3Engine.SLOT_MAIN, listOf(3.0, 1.5, 0.0, -1.0, 2.0)).containsKey("applied"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue("Non-zero EQ gains should be tracked as pending", engine.hasPendingEqualizer(KtuberMedia3Engine.SLOT_MAIN))

            assertTrue(engine.setEqualizer(KtuberMedia3Engine.SLOT_MAIN, listOf(0.0, 0.0, 0.0, 0.0, 0.0)).containsKey("applied"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse("Flat 0.0 EQ must clear pending gains", engine.hasPendingEqualizer(KtuberMedia3Engine.SLOT_MAIN))
            assertFalse("Flat 0.0 EQ must not retain active Equalizer DSP", engine.hasActiveEqualizer(KtuberMedia3Engine.SLOT_MAIN))

            assertTrue(engine.setEqualizer(KtuberMedia3Engine.SLOT_MAIN, listOf(Double.NaN, 0.0, Double.POSITIVE_INFINITY)).containsKey("applied"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse("Non-finite flat EQ must clear pending gains", engine.hasPendingEqualizer(KtuberMedia3Engine.SLOT_MAIN))
            assertFalse("Non-finite flat EQ must not allocate Equalizer DSP", engine.hasActiveEqualizer(KtuberMedia3Engine.SLOT_MAIN))

            assertTrue(engine.setEqualizer(KtuberMedia3Engine.SLOT_MAIN, emptyList()).containsKey("applied"))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse(engine.hasPendingEqualizer(KtuberMedia3Engine.SLOT_MAIN))
            assertFalse(engine.hasActiveEqualizer(KtuberMedia3Engine.SLOT_MAIN))

            val cache = engine.simpleCache
            val hole = cache.startReadWrite("step3b", 0, 4)
            val file = cache.startFile("step3b", 0, 4)
            file.writeBytes(byteArrayOf(1, 2, 3, 4))
            cache.commitFile(file, 4)
            cache.releaseHoleSpan(hole)
            assertTrue(engine.getCacheSizeBytes() > 0)
            engine.clearCache()
            verify(mockExtractor).clearCache()
            assertEquals(0L, engine.getCacheSizeBytes())

            // After stop(), getSlotSnapshot returns null.
            engine.stop(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNull("Stopped slot must return null activeSnapshot", engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_MAIN))
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // [P1-5] Lightweight LoadControl for Shorts vs Watch
    // =========================================================================

    @Test
    fun `buildLoadControlForSlot uses lightweight 4s-12s buffer profile for shorts and 15s-50s for main`() {
        val shortsLc = KtuberMedia3Engine.buildLoadControlForSlot(KtuberMedia3Engine.SLOT_SHORTS)
        val mainLc = KtuberMedia3Engine.buildLoadControlForSlot(KtuberMedia3Engine.SLOT_MAIN)

        val playerId = androidx.media3.exoplayer.analytics.PlayerId.UNSET
        shortsLc.onPrepared(playerId)
        mainLc.onPrepared(playerId)

        fun params(bufferedMs: Long, rebuffering: Boolean = false) = LoadControl.Parameters(
            playerId,
            androidx.media3.common.Timeline.EMPTY,
            MediaSource.MediaPeriodId(0),
            0L,
            bufferedMs * 1_000L,
            1.0f,
            true,
            rebuffering,
            C.TIME_UNSET,
        )

        // Prime both LoadControls into active loading state at 1s buffered (< minBufferMs for both).
        assertTrue(shortsLc.shouldContinueLoading(params(1_000L)))
        assertTrue(mainLc.shouldContinueLoading(params(1_000L)))

        // At 10s buffered: both Shorts (max=12s) and Main (max=50s) continue loading.
        assertTrue(shortsLc.shouldContinueLoading(params(10_000L)))
        assertTrue(mainLc.shouldContinueLoading(params(10_000L)))

        // At 13s buffered: Shorts (maxBuffer=12s) MUST stop loading, while Main (maxBuffer=50s) continues!
        assertFalse(
            "Shorts LoadControl (maxBuffer=12s) must stop loading at 13s buffered",
            shortsLc.shouldContinueLoading(params(13_000L)),
        )
        assertTrue(
            "Main LoadControl (maxBuffer=50s) should continue loading at 13s buffered",
            mainLc.shouldContinueLoading(params(13_000L)),
        )

        // At 51s buffered: Main (maxBuffer=50s) stops loading too.
        assertFalse(mainLc.shouldContinueLoading(params(51_000L)))

        // Hysteresis drop to 5s buffered: Shorts (min=4s) stays stopped, while Main (min=15s) resumes loading!
        assertFalse(shortsLc.shouldContinueLoading(params(5_000L)))
        assertTrue(mainLc.shouldContinueLoading(params(5_000L)))

        // Drop to 3s buffered: Shorts (< minBuffer=4s) resumes loading.
        assertTrue(shortsLc.shouldContinueLoading(params(3_000L)))

        // At 450ms buffered (not rebuffering): Shorts (bufferForPlayback=400ms) starts playback, Main (500ms) waits!
        assertTrue(
            "Shorts LoadControl (bufferForPlayback=400ms) must start playback at 450ms",
            shortsLc.shouldStartPlayback(params(450L, rebuffering = false)),
        )
        assertFalse(
            "Main LoadControl (bufferForPlayback=500ms) must wait until 500ms",
            mainLc.shouldStartPlayback(params(450L, rebuffering = false)),
        )

        // After rebuffer at 1_100ms buffered: Shorts (1_000ms) resumes, Main (1_500ms) waits!
        assertTrue(
            "Shorts LoadControl (bufferForPlaybackAfterRebuffer=1000ms) must resume at 1100ms",
            shortsLc.shouldStartPlayback(params(1_100L, rebuffering = true)),
        )
        assertFalse(
            "Main LoadControl (bufferForPlaybackAfterRebuffer=1500ms) must wait until 1500ms after rebuffer",
            mainLc.shouldStartPlayback(params(1_100L, rebuffering = true)),
        )

        shortsLc.onReleased(playerId)
        mainLc.onReleased(playerId)
    }

    // =========================================================================
    // [P1-4] Auto-recover HTTP 403 once without infinite retry loop
    // =========================================================================

    @Test
    fun `isExpiredUrl detects direct and nested 403 and 410 InvalidResponseCodeException and ignores other codes`() {
        val spec = DataSpec(Uri.parse("https://rr1---sn.googlevideo.com/videoplayback"))
        val ex403 = HttpDataSource.InvalidResponseCodeException(403, "Forbidden", null, emptyMap(), spec, ByteArray(0))
        val ex404 = HttpDataSource.InvalidResponseCodeException(404, "Not Found", null, emptyMap(), spec, ByteArray(0))

        val playback403 = PlaybackException("403", ex403, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)
        val nested403 = PlaybackException("wrapped", IOException("outer", ex403), PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)
        val playback404 = PlaybackException("404", ex404, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)

        val ex410 = HttpDataSource.InvalidResponseCodeException(410, "Gone", null, emptyMap(), spec, ByteArray(0))
        assertTrue(KtuberLoadErrorHandlingPolicy.isExpiredUrl(IOException("wrapped", ex410)))
        assertTrue(KtuberLoadErrorHandlingPolicy.isExpiredUrl(playback403))
        assertTrue(KtuberLoadErrorHandlingPolicy.isExpiredUrl(nested403))
        assertFalse(KtuberLoadErrorHandlingPolicy.isExpiredUrl(playback404))
        assertFalse(KtuberLoadErrorHandlingPolicy.isExpiredUrl(null))

        // Verify KtuberLoadErrorHandlingPolicy fails fast on 403 while preserving retries for 503.
        val loadEvent = androidx.media3.exoplayer.source.LoadEventInfo(0L, spec, 0L)
        val mediaLoad = androidx.media3.exoplayer.source.MediaLoadData(C.DATA_TYPE_MEDIA)
        val info403 = androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo(loadEvent, mediaLoad, ex403, 1)
        val ex503 = HttpDataSource.InvalidResponseCodeException(503, "Service Unavailable", null, emptyMap(), spec, ByteArray(0))
        val info503 = androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo(loadEvent, mediaLoad, ex503, 1)
        val info410 = androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo(loadEvent, mediaLoad, ex410, 1)
        val fallbacks = androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.FallbackOptions(2, 0, 5, 0)
        assertNull(KtuberLoadErrorHandlingPolicy.getFallbackSelectionFor(fallbacks, info403))
        assertNull(KtuberLoadErrorHandlingPolicy.getFallbackSelectionFor(fallbacks, info410))
        assertNotNull(KtuberLoadErrorHandlingPolicy.getFallbackSelectionFor(fallbacks, info503))
        assertEquals(
            "HTTP 403 must fail fast (TIME_UNSET) into single-shot manifest refresh",
            C.TIME_UNSET,
            com.ktuber.mediaengine.sabr.KtuberLoadErrorHandlingPolicy.getRetryDelayMsFor(info403),
        )
        assertTrue(
            "Transient HTTP 503 must keep standard Media3 retry backoff",
            com.ktuber.mediaengine.sabr.KtuberLoadErrorHandlingPolicy.getRetryDelayMsFor(info503) >= 0L,
        )
    }

    @Test
    fun `onPlayerError recovers HTTP 403 exactly once via forceRefresh manifest and emits error if refreshed URL also 403s`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_403_recovery")
        val requestedUrls = CopyOnWriteArrayList<String>()
        val failFreshUrlToo = AtomicBoolean(true)

        val failing403Factory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = object : BaseDataSource(true), HttpDataSource {
                override fun open(dataSpec: DataSpec): Long {
                    val uriStr = dataSpec.uri.toString()
                    requestedUrls.add(uriStr)
                    if (uriStr.contains("expire=OLD") || (failFreshUrlToo.get() && uriStr.contains("expire=FRESH"))) {
                        throw HttpDataSource.InvalidResponseCodeException(
                            403,
                            "Forbidden",
                            null,
                            emptyMap(),
                            dataSpec,
                            ByteArray(0),
                        )
                    }
                    throw IOException("Unexpected test URL: $uriStr")
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                override fun getUri(): Uri? = null
                override fun close() = Unit
                override fun setRequestProperty(name: String, value: String) = Unit
                override fun clearRequestProperty(name: String) = Unit
                override fun clearAllRequestProperties() = Unit
                override fun getResponseCode(): Int = 403
                override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            }

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn failing403Factory
        }
        val mockExtractor = mock<InnerTubeExtractor>()
        val oldManifest = makeProgressiveManifest("vid403Test1", "https://rr1---sn.googlevideo.com/videoplayback?itag=18&expire=OLD")
        val freshManifest = makeProgressiveManifest("vid403Test1", "https://rr2---sn.googlevideo.com/videoplayback?itag=18&expire=FRESH")

        whenever(mockExtractor.getCachedManifest("vid403Test1", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("vid403Test1", PlaybackRole.WATCH, false)).thenReturn(oldManifest)
        whenever(mockExtractor.getManifest("vid403Test1", PlaybackRole.WATCH, true)).thenReturn(freshManifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
        )

        val statuses = CopyOnWriteArrayList<String>()
        engine.addListener(
            object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) {
                    if (event["type"] == "state") {
                        (event["status"] as? String)?.let(statuses::add)
                    }
                }
            },
        )

        try {
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "vid403Test1",
                    role = PlaybackRole.WATCH,
                    autoPlay = true,
                ),
            )

            // Wait until both the old URL failed (triggering 1 forceRefresh) AND the fresh URL also failed (emitting STATUS_ERROR).
            awaitMainCondition(timeoutMs = 5_000L) {
                statuses.contains(KtuberMedia3Engine.STATUS_ERROR) &&
                    requestedUrls.any { it.contains("expire=FRESH") }
            }

            assertTrue(
                "Initial request should hit expire=OLD, saw=$requestedUrls",
                requestedUrls.any { it.contains("expire=OLD") },
            )
            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)
            assertTrue(
                "403 recovery must reload MediaSource with refreshed expire=FRESH URL, saw=$requestedUrls statuses=$statuses playbackState=${player?.playbackState} playerError=${player?.playerError}",
                requestedUrls.any { it.contains("expire=FRESH") },
            )
            // CRITICAL: forceRefresh = true MUST be called AT MOST ONCE (no infinite 403 retry loop!).
            verify(mockExtractor, times(1)).getManifest("vid403Test1", PlaybackRole.WATCH, true)
            assertTrue(
                "After the single retry also hits 403, STATUS_ERROR must be emitted, saw=$statuses",
                statuses.contains(KtuberMedia3Engine.STATUS_ERROR),
            )
            assertEquals("error", statuses.last())
            assertEquals("error", engine.getSlotSnapshot("main")?.get("status"))
            verify(mockExtractor).invalidateManifest(freshManifest, PlaybackRole.WATCH)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `onPlayerError preserves resumePos across HTTP 403 recovery and never force-refreshes on HTTP 404`(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_403_resume_and_404")
        val requestedUrls = CopyOnWriteArrayList<String>()

        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = object : BaseDataSource(true), HttpDataSource {
                override fun open(dataSpec: DataSpec): Long {
                    val uriStr = dataSpec.uri.toString()
                    requestedUrls.add(uriStr)
                    val code = when {
                        uriStr.contains("err=404") -> 404
                        uriStr.contains("expire=OLD") -> 403
                        else -> 403
                    }
                    throw HttpDataSource.InvalidResponseCodeException(
                        code,
                        "HTTP $code",
                        null,
                        emptyMap(),
                        dataSpec,
                        ByteArray(0),
                    )
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                override fun getUri(): Uri? = null
                override fun close() = Unit
                override fun setRequestProperty(name: String, value: String) = Unit
                override fun clearRequestProperty(name: String) = Unit
                override fun clearAllRequestProperties() = Unit
                override fun getResponseCode(): Int = 403
                override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            }

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val mockExtractor = mock<InnerTubeExtractor>()
        val oldManifest = makeProgressiveManifest("vidResume403", "https://rr1---sn.googlevideo.com/videoplayback?itag=18&expire=OLD")
        val freshManifest = makeProgressiveManifest("vidResume403", "https://rr2---sn.googlevideo.com/videoplayback?itag=18&expire=FRESH")
        val manifest404 = makeProgressiveManifest("vidErr40400", "https://rr1---sn.googlevideo.com/videoplayback?itag=18&err=404")

        whenever(mockExtractor.getCachedManifest("vidResume403", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("vidResume403", PlaybackRole.WATCH, false)).thenReturn(oldManifest)
        whenever(mockExtractor.getManifest("vidResume403", PlaybackRole.WATCH, true)).thenReturn(freshManifest)
        whenever(mockExtractor.getCachedManifest("vidErr40400", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("vidErr40400", PlaybackRole.WATCH, false)).thenReturn(manifest404)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
        )
        val statuses = CopyOnWriteArrayList<String>()
        engine.addListener(
            object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) {
                    if (event["type"] == "state") {
                        (event["status"] as? String)?.let(statuses::add)
                    }
                }
            },
        )

        try {
            // 1. Seek to 18_000ms before 403 recovery completes -> verify resumePos is preserved!
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "vidResume403",
                    role = PlaybackRole.WATCH,
                    autoPlay = true,
                ),
            )
            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            player.seekTo(18_000L)

            awaitMainCondition(timeoutMs = 5_000L) {
                requestedUrls.any { it.contains("expire=FRESH") } &&
                    statuses.contains(KtuberMedia3Engine.STATUS_ERROR)
            }
            assertTrue(requestedUrls.any { it.contains("expire=FRESH") })
            assertEquals("Recovered player must seek back to saved resumePos", 18_000L, player.currentPosition)
            verify(mockExtractor, times(1)).getManifest("vidResume403", PlaybackRole.WATCH, true)

            // 2. Non-403 HTTP 404 must NEVER call forceRefresh = true!
            statuses.clear()
            requestedUrls.clear()
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "vidErr40400",
                    role = PlaybackRole.WATCH,
                    autoPlay = true,
                ),
            )
            awaitMainCondition(timeoutMs = 8_000L) {
                statuses.contains(KtuberMedia3Engine.STATUS_ERROR)
            }
            assertTrue("HTTP 404 must emit STATUS_ERROR, saw=$statuses", statuses.contains(KtuberMedia3Engine.STATUS_ERROR))
            verify(mockExtractor, never()).getManifest("vidErr40400", PlaybackRole.WATCH, true)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // [P1-11] Race: pause(slot) vs in-flight playVideo(slot)
    // =========================================================================

    @Test
    fun `pause called while playVideo is awaiting manifest prevents autoPlay from starting when prepare completes`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_pause_race")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val mockExtractor = mock<InnerTubeExtractor>()
        val manifest = makeProgressiveManifest("pauseRace01", "https://rr1---sn.googlevideo.com/videoplayback?itag=18")

        val fetchStarted = CountDownLatch(1)
        val manifestGate = CompletableDeferred<EngineStreamManifest>()

        runBlocking {
            whenever(mockExtractor.getCachedManifest("pauseRace01", PlaybackRole.WATCH)).thenReturn(null)
            whenever(mockExtractor.getManifest("pauseRace01", PlaybackRole.WATCH, false)).thenAnswer {
                fetchStarted.countDown()
                runBlocking { manifestGate.await() }
            }
        }

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
        )
        val scope = CoroutineScope(Dispatchers.Main.immediate)

        try {
            val done = AtomicBoolean(false)
            val job = scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "pauseRace01",
                        role = PlaybackRole.WATCH,
                        autoPlay = true,
                    ),
                )
                done.set(true)
            }

            assertTrue("Extractor fetch should start", fetchStarted.await(3, TimeUnit.SECONDS))

            // User taps pause WHILE playVideo is still preparing!
            engine.pause(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // Now let manifest fetch complete.
            manifestGate.complete(manifest)
            awaitMainCondition(timeoutMs = 3_000L) { done.get() }
            assertTrue("playVideo should finish cleanly", done.get())
            job.cancel()

            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            assertFalse(
                "Player MUST stay paused (playWhenReady == false) when pause() arrived while preparing!",
                player.playWhenReady,
            )

            // Now verify calling resume() while preparing clears pausedWhilePreparing so autoPlay proceeds.
            val fetchStarted2 = CountDownLatch(1)
            val manifestGate2 = CompletableDeferred<EngineStreamManifest>()
            runBlocking {
                whenever(mockExtractor.getManifest("pauseRace01", PlaybackRole.WATCH, false)).thenAnswer {
                    fetchStarted2.countDown()
                    runBlocking { manifestGate2.await() }
                }
            }
            val done2 = AtomicBoolean(false)
            scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "pauseRace01",
                        role = PlaybackRole.WATCH,
                        autoPlay = true,
                    ),
                )
                done2.set(true)
            }
            assertTrue(fetchStarted2.await(3, TimeUnit.SECONDS))
            engine.pause(KtuberMedia3Engine.SLOT_MAIN)
            engine.resume(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            manifestGate2.complete(manifest)
            awaitMainCondition(timeoutMs = 3_000L) { done2.get() }
            assertTrue("Calling resume() after pause() while preparing must restore autoPlay", player.playWhenReady)

            // 3. Cross-slot race: main is awaiting manifest (autoPlay=true), shorts starts playing -> main must stay paused!
            val fetchStarted3 = CountDownLatch(1)
            val manifestGate3 = CompletableDeferred<EngineStreamManifest>()
            val shortsManifest = makeProgressiveManifest("shortCross01", "https://rr1---sn.googlevideo.com/videoplayback?itag=18")
            runBlocking {
                whenever(mockExtractor.getManifest("pauseRace01", PlaybackRole.WATCH, false)).thenAnswer {
                    fetchStarted3.countDown()
                    runBlocking { manifestGate3.await() }
                }
                whenever(mockExtractor.getCachedManifest("shortCross01", PlaybackRole.SHORTS)).thenReturn(null)
                whenever(mockExtractor.getManifest("shortCross01", PlaybackRole.SHORTS, false)).thenReturn(shortsManifest)
            }
            val mainDone3 = AtomicBoolean(false)
            scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "pauseRace01",
                        role = PlaybackRole.WATCH,
                        autoPlay = true,
                    ),
                )
                mainDone3.set(true)
            }
            assertTrue(fetchStarted3.await(3, TimeUnit.SECONDS))

            val shortsDone = AtomicBoolean(false)
            scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_SHORTS,
                        videoId = "shortCross01",
                        role = PlaybackRole.SHORTS,
                        autoPlay = true,
                    ),
                )
                shortsDone.set(true)
            }
            awaitMainCondition(timeoutMs = 3_000L) { shortsDone.get() }
            assertTrue(shortsDone.get())

            manifestGate3.complete(manifest)
            awaitMainCondition(timeoutMs = 3_000L) { mainDone3.get() }
            assertTrue(mainDone3.get())
            assertFalse(
                "Cross-slot shorts playback during in-flight main playVideo must suppress main autoPlay",
                player.playWhenReady,
            )
            assertTrue(
                "Active shorts slot must keep playWhenReady == true",
                engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!.playWhenReady,
            )
        } finally {
            scope.cancel()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // [P1-12] Race: ShortsPreloadController cancelActivePreloads vs precacheStreamHead
    // =========================================================================

    @Test
    fun `ShortsPreloadController precacheStreamHead aborts without network IO when generation is stale or coroutine cancelled`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_race")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(10L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )
        val openCalls = AtomicInteger(0)
        var onCreateDataSourceHook: (() -> Unit)? = null
        val countingUpstreamFactory = DataSource.Factory {
            onCreateDataSourceHook?.invoke()
            object : BaseDataSource(true) {
                override fun open(dataSpec: DataSpec): Long {
                    openCalls.incrementAndGet()
                    throw IOException("Should never open upstream for stale or cancelled preload")
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                override fun getUri(): Uri? = null
                override fun close() = Unit
            }
        }
        val cacheFactory = CacheDataSource.Factory()
            .setCache(simpleCache)
            .setUpstreamDataSourceFactory(countingUpstreamFactory)

        val stream = makeDashManifest("shortRace01").videoStreams.first()
        val controller = ShortsPreloadController(
            extractor = mock(),
            httpEngine = mock(),
            poTokenProvider = mock(),
            simpleCache = simpleCache,
            codecSelector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false),
        )

        try {
            // 1. Stale generation before entry: capture gen, then cancelActivePreloads() bumps generation.
            val staleGen = controller.currentGeneration()
            controller.cancelActivePreloads()
            assertTrue(controller.currentGeneration() > staleGen)

            controller.precacheStreamHead("shortRace01", stream, cacheFactory, generation = staleGen)
            assertEquals("Stale generation must NOT open upstream CacheWriter", 0, openCalls.get())

            // 2. Exact TOCTOU mid-flight race: cancelActivePreloads() fires RIGHT BEFORE synchronized(activeWriters)!
            val midFlightGen = controller.currentGeneration()
            onCreateDataSourceHook = { controller.cancelActivePreloads() }
            controller.precacheStreamHead("shortRace01", stream, cacheFactory, generation = midFlightGen)
            onCreateDataSourceHook = null
            assertEquals("Mid-flight cancelActivePreloads() must prevent CacheWriter.cache()", 0, openCalls.get())

            // 3. Coroutine cancelled right before synchronized(activeWriters) with unchanged generation!
            val currentGen = controller.currentGeneration()
            var launchedJob: Job? = null
            onCreateDataSourceHook = { launchedJob?.cancel() }
            launchedJob = launch {
                controller.precacheStreamHead("shortRace01", stream, cacheFactory, generation = currentGen)
            }
            launchedJob.join()
            onCreateDataSourceHook = null
            assertEquals("Mid-flight coroutine cancellation must prevent CacheWriter.cache()", 0, openCalls.get())
        } finally {
            controller.release()
            simpleCache.release()
        }
    }

    // =========================================================================
    // [P1-13] Unpin precached Shorts minVideoSize/maxVideoSize after first frame
    // =========================================================================

    @Test
    fun `precached Shorts releases minVideoSize and maxVideoSize lock after onRenderedFirstFrame unless user chose explicit quality`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_shorts_unpin")
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val mockExtractor = mock<InnerTubeExtractor>()

        val short720 = EngineStreamFormat(
            itag = 247,
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=247",
            mimeType = "video/webm",
            codecs = "vp9",
            width = 720,
            height = 1280,
            fps = 30,
            qualityLabel = "720p",
            bitrate = 1_500_000,
            averageBitrate = 1_400_000,
            contentLength = 5_000_000L,
            approxDurationMs = 30_000L,
            initRange = ByteRange(0, 739),
            indexRange = ByteRange(740, 1499),
            audioTrack = null,
            isVideo = true,
            isAudio = false,
            isProgressive = false,
        )
        val short1080 = short720.copy(
            itag = 248,
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=248",
            width = 1080,
            height = 1920,
            qualityLabel = "1080p",
            bitrate = 3_000_000,
        )
        val short480 = short720.copy(
            itag = 244,
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=244",
            width = 480,
            height = 854,
            qualityLabel = "480p",
        )
        val shortsManifest = makeDashManifest("shortUnpin1").copy(
            videoStreams = listOf(short480, short720, short1080),
        )
        whenever(mockExtractor.getCachedManifest("shortUnpin1", PlaybackRole.SHORTS)).thenReturn(shortsManifest)
        whenever(mockExtractor.getManifest("shortUnpin1", PlaybackRole.SHORTS, false)).thenReturn(shortsManifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
        )

        try {
            // Include the header and a bitrate-sized media head for the startup hint.
            val headBytes = ByteArray(386 * 1024) { it.toByte() }
            val cacheKey = InMemoryDashBuilder.buildCacheKey("shortUnpin1", short720)
            val cacheDs = CacheDataSource.Factory()
                .setCache(engine.simpleCache)
                .setUpstreamDataSourceFactory(DataSource.Factory { ByteArrayDataSource(headBytes) })
                .createDataSourceForDownloading()
            CacheWriter(
                cacheDs,
                DataSpec.Builder()
                    .setUri(short720.url)
                    .setPosition(0)
                    .setLength(headBytes.size.toLong())
                    .setKey(cacheKey)
                    .build(),
                null,
                null,
            ).cache()

            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_SHORTS,
                    videoId = "shortUnpin1",
                    role = PlaybackRole.SHORTS,
                    preferredQualityHeight = null,
                    autoPlay = false,
                ),
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_SHORTS)!!
            assertEquals(247, engine.shortsPreloadController.findPrecachedVideoStream(shortsManifest)?.itag)
            val startupParameters = player.trackSelectionParameters
            assertEquals(0, startupParameters.minVideoWidth)
            assertEquals(Int.MAX_VALUE, startupParameters.maxVideoWidth)
            assertEquals(Int.MAX_VALUE, startupParameters.maxVideoHeight)

            // Fire onRenderedFirstFrame via real ExoPlayer AnalyticsCollector!
            player.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertTrue(startupParameters === player.trackSelectionParameters)
            assertFalse(player.trackSelectionParameters.forceHighestSupportedBitrate)
            assertEquals(true, engine.getSlotSnapshot(KtuberMedia3Engine.SLOT_SHORTS)?.get("isFirstFrameRendered"))

            // Verify user-explicit setQuality before first frame is NOT cleared on first frame!
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_SHORTS,
                    videoId = "shortUnpin1",
                    role = PlaybackRole.SHORTS,
                    preferredQualityHeight = null,
                    autoPlay = false,
                ),
            )
            assertTrue(engine.setQuality(KtuberMedia3Engine.SLOT_SHORTS, 480))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            player.analyticsCollector.onRenderedFirstFrame(Any(), SystemClock.elapsedRealtime())
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertEquals(
                "User-selected portrait 480p width cap must survive the first-frame callback",
                480,
                player.trackSelectionParameters.maxVideoWidth,
            )
            assertTrue(player.trackSelectionParameters.forceHighestSupportedBitrate)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    // =========================================================================
    // [Review Round 2] Deep regression tests for bugs caught during review
    // =========================================================================

    @Test
    fun `Main thread initializeSlot, offline playVideo, and setQuality never block on HardwareCodecSelector warmup lock`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_nonblocking_main")
        val localFile = tempFolder.newFile("offline_nonblocking.mp4").apply {
            writeBytes(ByteArray(1024) { it.toByte() })
        }
        val probeStarted = CountDownLatch(1)
        val releaseProbe = CountDownLatch(1)
        val blockingSelector = HardwareCodecSelector(
            probe = {
                probeStarted.countDown()
                releaseProbe.await(5, TimeUnit.SECONDS)
                emptyList()
            },
            warmMedia3Cache = false,
        )
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
        }

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mock(),
            codecSelectorOverride = blockingSelector,
        )
        try {
            assertTrue("Warmup thread should be holding HardwareCodecSelector lock", probeStarted.await(3, TimeUnit.SECONDS))

            // All 3 Main-Thread operations MUST return immediately without waiting on releaseProbe!
            val startNs = System.nanoTime()
            engine.initializeSlot(KtuberMedia3Engine.SLOT_MAIN)
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "nonBlock001",
                    autoPlay = false,
                    localUri = localFile.absolutePath,
                ),
            )
            engine.setQuality(KtuberMedia3Engine.SLOT_MAIN, 720)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L

            assertTrue("Main thread must never block on HardwareCodecSelector probe lock (took ${elapsedMs}ms)", elapsedMs < 2_000L)
        } finally {
            releaseProbe.countDown()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `resume and setLooping during in-flight HTTP 403 recovery are honored when recovery completes`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_403_resume_inflight")
        val requestedUrls = CopyOnWriteArrayList<String>()

        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = object : BaseDataSource(true), HttpDataSource {
                override fun open(dataSpec: DataSpec): Long {
                    val uriStr = dataSpec.uri.toString()
                    requestedUrls.add(uriStr)
                    throw HttpDataSource.InvalidResponseCodeException(
                        403,
                        "Forbidden",
                        null,
                        emptyMap(),
                        dataSpec,
                        ByteArray(0),
                    )
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                override fun getUri(): Uri? = null
                override fun close() = Unit
                override fun setRequestProperty(name: String, value: String) = Unit
                override fun clearRequestProperty(name: String) = Unit
                override fun clearAllRequestProperties() = Unit
                override fun getResponseCode(): Int = 403
                override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            }

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val mockExtractor = mock<InnerTubeExtractor>()
        val oldManifest = makeProgressiveManifest("vid403Res01", "https://rr1---sn.googlevideo.com/videoplayback?itag=18&expire=OLD")
        val freshManifest = makeProgressiveManifest("vid403Res01", "https://rr2---sn.googlevideo.com/videoplayback?itag=18&expire=FRESH")

        val refreshStarted = CountDownLatch(1)
        val refreshGate = CompletableDeferred<EngineStreamManifest>()
        runBlocking {
            whenever(mockExtractor.getCachedManifest("vid403Res01", PlaybackRole.WATCH)).thenReturn(null)
            whenever(mockExtractor.getManifest("vid403Res01", PlaybackRole.WATCH, false)).thenReturn(oldManifest)
            whenever(mockExtractor.getManifest("vid403Res01", PlaybackRole.WATCH, true)).thenAnswer {
                refreshStarted.countDown()
                runBlocking { refreshGate.await() }
            }
        }

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mockExtractor,
        )
        val scope = CoroutineScope(Dispatchers.Main.immediate)
        try {
            // Start paused (autoPlay = false, loop = false) -> initial load still hits 403 -> triggers recovery!
            val playDone = AtomicBoolean(false)
            scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "vid403Res01",
                        role = PlaybackRole.WATCH,
                        autoPlay = false,
                        loop = false,
                    ),
                )
                playDone.set(true)
            }
            awaitMainCondition(timeoutMs = 3_000L) { playDone.get() }
            awaitMainCondition(timeoutMs = 5_000L) { refreshStarted.count == 0L }
            assertEquals("403 recovery should invoke forceRefresh=true", 0L, refreshStarted.count)

            // While 403 recovery is in-flight, user presses Play AND enables looping!
            engine.resume(KtuberMedia3Engine.SLOT_MAIN)
            engine.setLooping(KtuberMedia3Engine.SLOT_MAIN, true)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // Complete manifest refresh and wait for ExoPlayer to request expire=FRESH.
            refreshGate.complete(freshManifest)
            awaitMainCondition(timeoutMs = 5_000L) {
                requestedUrls.any { it.contains("expire=FRESH") }
            }

            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!
            assertTrue("resume() called during paused 403 recovery MUST start playback", player.playWhenReady)
            assertEquals(
                "setLooping(true) toggled during 403 recovery MUST NOT be clobbered by stale wasLooping",
                Player.REPEAT_MODE_ONE,
                player.repeatMode,
            )

            // Reverse case: playing video hits 403 -> user taps pause() while recovery is in-flight -> stays paused!
            val refreshStarted2 = CountDownLatch(1)
            val refreshGate2 = CompletableDeferred<EngineStreamManifest>()
            val oldManifest2 = makeProgressiveManifest("vid403Pau02", "https://rr1---sn.googlevideo.com/videoplayback?itag=18&expire=OLD2")
            val freshManifest2 = makeProgressiveManifest("vid403Pau02", "https://rr2---sn.googlevideo.com/videoplayback?itag=18&expire=FRESH2")
            runBlocking {
                whenever(mockExtractor.getCachedManifest("vid403Pau02", PlaybackRole.WATCH)).thenReturn(null)
                whenever(mockExtractor.getManifest("vid403Pau02", PlaybackRole.WATCH, false)).thenReturn(oldManifest2)
                whenever(mockExtractor.getManifest("vid403Pau02", PlaybackRole.WATCH, true)).thenAnswer {
                    refreshStarted2.countDown()
                    runBlocking { refreshGate2.await() }
                }
            }
            val playDone2 = AtomicBoolean(false)
            scope.launch {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "vid403Pau02",
                        role = PlaybackRole.WATCH,
                        autoPlay = true,
                        loop = false,
                    ),
                )
                playDone2.set(true)
            }
            awaitMainCondition(timeoutMs = 3_000L) { playDone2.get() }
            awaitMainCondition(timeoutMs = 5_000L) { refreshStarted2.count == 0L }
            assertEquals(0L, refreshStarted2.count)

            engine.pause(KtuberMedia3Engine.SLOT_MAIN)
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            refreshGate2.complete(freshManifest2)
            awaitMainCondition(timeoutMs = 5_000L) {
                requestedUrls.any { it.contains("expire=FRESH2") }
            }
            assertFalse("pause() called during playing 403 recovery MUST keep player paused", player.playWhenReady)
        } finally {
            scope.cancel()
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `buildVideoParametersBuilder filters unsupported 10-bit HDR before MIME ranking so DefaultTrackSelector picks 2160p VP9 SDR instead of 1080p AV1`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val bandwidthMeter = DefaultBandwidthMeter.Builder(context).build()
        val trackSelector = DefaultTrackSelector(context, AdaptiveTrackSelection.Factory())
        trackSelector.init({}, bandwidthMeter)

        val profileWithoutAv1Hdr = HardwareCodecProfile(
            hwAv1 = true,
            hwAv1LowLatency = true,
            hwVp9 = true,
            hwVp9LowLatency = true,
            hwAvc = true,
            hwAvcLowLatency = true,
            hwVp9Profile2 = false,
            hwAv1Main10 = false,
            displaySupportsHdr = true,
        )
        val selector = HardwareCodecSelector(probe = { emptyList() }, warmMedia3Cache = false)

        val av1Sdr1080 = EngineStreamFormat(
            itag = 399, url = "https://rr2---sn.googlevideo.com/videoplayback?itag=399",
            mimeType = "video/mp4", codecs = "av01.0.08M.08", width = 1920, height = 1080, fps = 30,
            qualityLabel = "1080p", bitrate = 2_000_000, averageBitrate = 2_000_000,
            contentLength = 10_000_000L, approxDurationMs = 60_000L,
            initRange = ByteRange(0, 739), indexRange = ByteRange(740, 1499),
            audioTrack = null, isVideo = true, isAudio = false, isProgressive = false,
        )
        val av1Hdr2160 = av1Sdr1080.copy(
            itag = 701, url = "https://rr2---sn.googlevideo.com/videoplayback?itag=701",
            codecs = "av01.0.12M.10.0.110.09.16.09.0", width = 3840, height = 2160,
            qualityLabel = "2160p60 HDR", bitrate = 14_000_000,
        )
        val vp9Sdr1080 = av1Sdr1080.copy(
            itag = 248, url = "https://rr2---sn.googlevideo.com/videoplayback?itag=248",
            mimeType = "video/webm", codecs = "vp9", bitrate = 2_400_000,
        )
        val vp9Sdr2160 = vp9Sdr1080.copy(
            itag = 313, url = "https://rr2---sn.googlevideo.com/videoplayback?itag=313",
            width = 3840, height = 2160, qualityLabel = "2160p", bitrate = 18_000_000,
        )
        val manifest = makeDashManifest("hdrMimeTest").copy(
            videoStreams = listOf(av1Sdr1080, av1Hdr2160, vp9Sdr1080, vp9Sdr2160),
        )

        val videoRendererCaps = object : RendererCapabilities {
            override fun getName(): String = "TestVideoRenderer"
            override fun getTrackType(): Int = C.TRACK_TYPE_VIDEO
            override fun supportsFormat(format: Format): Int =
                RendererCapabilities.create(
                    C.FORMAT_HANDLED,
                    RendererCapabilities.ADAPTIVE_SEAMLESS,
                    RendererCapabilities.TUNNELING_NOT_SUPPORTED,
                    RendererCapabilities.HARDWARE_ACCELERATION_SUPPORTED,
                    RendererCapabilities.DECODER_SUPPORT_PRIMARY,
                )

            override fun supportsMixedMimeTypeAdaptation(): Int = RendererCapabilities.ADAPTIVE_NOT_SUPPORTED
        }

        try {
            val dash = InMemoryDashBuilder(selector).build(
                manifest = manifest,
                preferredQualityHeight = 2160,
                profile = profileWithoutAv1Hdr,
            )!!
            val videoGroups = dash.getPeriod(0).adaptationSets
                .filter { it.type == C.TRACK_TYPE_VIDEO }
                .map { set -> TrackGroup(*set.representations.map { it.format }.toTypedArray()) }

            val params = KtuberMedia3Engine.buildVideoParametersBuilder(
                currentParams = trackSelector.parameters,
                manifest = manifest,
                maxHeight = 2160,
                codecSelector = selector,
                forceHighestBitrate = true,
                profile = profileWithoutAv1Hdr,
            ).build()
            trackSelector.setParameters(params)

            val result = trackSelector.selectTracks(
                arrayOf(videoRendererCaps),
                TrackGroupArray(*videoGroups.toTypedArray()),
                MediaSource.MediaPeriodId(0),
                Timeline.EMPTY,
            )
            val selected = result.selections[0]!!.selectedFormat
            assertEquals("Must pick 2160p VP9 SDR instead of getting locked to 1080p AV1", 2160, selected.height)
            assertEquals(MimeTypes.VIDEO_VP9, selected.sampleMimeType)
        } finally {
            trackSelector.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `buildMediaDataSourceFactory threads expectedVisitorData to suppress mismatched PoToken and extractAudioTracksFromTracks exposes isDefault`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_vd_and_tracks")
        val recordedUris = CopyOnWriteArrayList<String>()
        val payload = ByteArray(1024) { it.toByte() }
        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource = object : BaseDataSource(true), HttpDataSource {
                private var offset = 0
                private var uri: Uri? = null
                override fun open(dataSpec: DataSpec): Long {
                    recordedUris.add(dataSpec.uri.toString())
                    uri = dataSpec.uri
                    offset = 0
                    return payload.size.toLong()
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    val rem = payload.size - this.offset
                    if (rem <= 0) return C.RESULT_END_OF_INPUT
                    val n = minOf(rem, length)
                    System.arraycopy(payload, this.offset, buffer, offset, n)
                    this.offset += n
                    return n
                }

                override fun getUri(): Uri? = uri
                override fun close() {
                    uri = null
                }

                override fun setRequestProperty(name: String, value: String) = Unit
                override fun clearRequestProperty(name: String) = Unit
                override fun clearAllRequestProperties() = Unit
                override fun getResponseCode(): Int = 200
                override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
            }

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory = this
        }
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn httpFactory
        }
        val validToken = "MnS" + "A".repeat(48)
        val mockPoToken = mock<PoTokenProvider> {
            on { getCachedToken() } doReturn PoTokenBundle(
                visitorData = "CgtSessionVdAAAAA==",
                poToken = validToken,
                fetchedAtMs = System.currentTimeMillis(),
                expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                source = "test",
            )
        }
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = mock(),
        )
        try {
            val url = "https://rr2---sn.googlevideo.com/videoplayback?itag=247&clen=1024"

            // 1. Mismatched expectedVisitorData -> &pot= MUST be suppressed!
            val mismatchDs = engine.buildMediaDataSourceFactory(
                slot = KtuberMedia3Engine.SLOT_MAIN,
                videoId = "vdTest1",
                userAgent = "ua",
                useCache = false,
                expectedVisitorData = "CgtDifferentVdBBB==",
            ).createDataSource()
            mismatchDs.open(DataSpec(Uri.parse(url)))
            mismatchDs.close()
            assertFalse(
                "Mismatched expectedVisitorData must suppress &pot= injection, got=${recordedUris.last()}",
                recordedUris.last().contains("pot="),
            )

            // 2. Matching expectedVisitorData -> &pot= MUST be injected!
            val matchDs = engine.buildMediaDataSourceFactory(
                slot = KtuberMedia3Engine.SLOT_MAIN,
                videoId = "vdTest2",
                userAgent = "ua",
                useCache = false,
                expectedVisitorData = "CgtSessionVdAAAAA==",
            ).createDataSource()
            matchDs.open(DataSpec(Uri.parse(url)))
            matchDs.close()
            assertTrue(
                "Matching expectedVisitorData must inject &pot=, got=${recordedUris.last()}",
                recordedUris.last().contains("pot="),
            )

            // 3. extractAudioTracksFromTracks fallback (manifest == null) exposes isDefault from SELECTION_FLAG_DEFAULT!
            val defaultTrack = Format.Builder()
                .setId("en.4#140")
                .setSampleMimeType(MimeTypes.AUDIO_AAC)
                .setLanguage("en")
                .setLabel("English")
                .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                .build()
            val dubTrack = Format.Builder()
                .setId("vi.3#140")
                .setSampleMimeType(MimeTypes.AUDIO_AAC)
                .setLanguage("vi")
                .setLabel("Vietnamese")
                .setRoleFlags(C.ROLE_FLAG_DUB)
                .build()
            val tracks = Tracks(
                listOf(
                    Tracks.Group(TrackGroup(defaultTrack), false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(true)),
                    Tracks.Group(TrackGroup(dubTrack), false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(false)),
                ),
            )
            val extracted = engine.extractAudioTracksFromTracks(tracks)
            assertEquals(2, extracted.size)
            assertEquals(true, extracted.first { it["id"] == "en.4" }["isDefault"])
            assertEquals(false, extracted.first { it["id"] == "vi.3" }["isDefault"])
            assertEquals(true, extracted.first { it["id"] == "vi.3" }["isAutoDubbed"])

            // 4. Stopping or disposing "shorts" cancels active Shorts preloads.
            val genBeforeStop = engine.shortsPreloadController.currentGeneration()
            engine.stop(KtuberMedia3Engine.SLOT_SHORTS)
            assertTrue(
                "stop(shorts) must bump preloadGeneration to cancel active preloads",
                engine.shortsPreloadController.currentGeneration() > genBeforeStop,
            )
            val genBeforeDispose = engine.shortsPreloadController.currentGeneration()
            engine.disposeSlot(KtuberMedia3Engine.SLOT_SHORTS)
            assertTrue(
                "disposeSlot(shorts) must bump preloadGeneration to cancel active preloads",
                engine.shortsPreloadController.currentGeneration() > genBeforeDispose,
            )

            // 5. ShortsPreloadController prefers 8-bit SDR 720p over 10-bit HDR 720p.
            val hdr720Short = EngineStreamFormat(
                itag = 334,
                url = "https://rr2---sn.googlevideo.com/videoplayback?itag=334",
                mimeType = "video/webm",
                codecs = "vp09.02.51.10",
                width = 720,
                height = 1280,
                fps = 60,
                qualityLabel = "720p60 HDR",
                bitrate = 2_800_000,
                averageBitrate = 2_600_000,
                contentLength = 6_000_000L,
                approxDurationMs = 30_000L,
                initRange = ByteRange(0, 739),
                indexRange = ByteRange(740, 1499),
                audioTrack = null,
                isVideo = true,
                isAudio = false,
                isProgressive = false,
            )
            val sdr720Short = hdr720Short.copy(
                itag = 247,
                url = "https://rr2---sn.googlevideo.com/videoplayback?itag=247",
                codecs = "vp9",
                fps = 30,
                qualityLabel = "720p",
                bitrate = 1_500_000,
            )
            val hdrShortsManifest = makeDashManifest("shortHdr01").copy(
                videoStreams = listOf(hdr720Short, sdr720Short),
            )
            val pickedShort = engine.shortsPreloadController.selectPreferredShortsVideo(hdrShortsManifest)
            assertEquals("Shorts preloader must pick 8-bit SDR 720p (itag 247), not 10-bit HDR (itag 334)", 247, pickedShort?.itag)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    private fun testPlayer(): ExoPlayer = mock {
        on { currentTracks } doReturn Tracks.EMPTY
        on { videoSize } doReturn VideoSize.UNKNOWN
        on { trackSelectionParameters } doReturn TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
        on { playbackParameters } doReturn PlaybackParameters.DEFAULT
        on { playbackState } doReturn Player.STATE_IDLE
        on { currentPosition } doReturn 12_000L
        on { duration } doReturn 30_000L
    }

    private fun engineWithPlayer(
        player: ExoPlayer,
        extractor: InnerTubeExtractor,
        selector: HardwareCodecSelector? = null,
    ): KtuberMedia3Engine {
        val http = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "h2"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        return KtuberMedia3Engine(
            context = ApplicationProvider.getApplicationContext(),
            cacheDir = tempFolder.newFolder(),
            httpEngineOverride = http,
            poTokenProviderOverride = mock(),
            extractorOverride = extractor,
            playerFactoryOverride = { player },
            codecSelectorOverride = selector,
        )
    }

    private fun playerListener(player: ExoPlayer): Player.Listener {
        val captor = argumentCaptor<Player.Listener>()
        verify(player).addListener(captor.capture())
        return captor.firstValue
    }

    private fun httpError(code: Int): PlaybackException {
        val cause = HttpDataSource.InvalidResponseCodeException(
            code, "HTTP $code", null, emptyMap(), DataSpec(Uri.parse("https://example.com/v")), ByteArray(0),
        )
        return PlaybackException("HTTP $code", cause, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)
    }

    @Test
    fun extractionStartsWhileColdCodecProbeIsBlocked() = runBlocking {
        val extractor = mock<InnerTubeExtractor>()
        val probeStarted = CountDownLatch(1)
        val networkStarted = CountDownLatch(1)
        val overlapped = AtomicBoolean()
        val selector = HardwareCodecSelector(
            probe = {
                probeStarted.countDown()
                overlapped.set(networkStarted.await(3, TimeUnit.SECONDS))
                emptyList()
            },
            warmMedia3Cache = false,
        )
        whenever(extractor.getManifest("cold", PlaybackRole.WATCH, false)).thenAnswer {
            networkStarted.countDown()
            makeProgressiveManifest("cold", "https://example.com/v")
        }
        val engine = engineWithPlayer(testPlayer(), extractor, selector)
        try {
            assertTrue(probeStarted.await(3, TimeUnit.SECONDS))
            engine.playVideo(PlayVideoRequest("main", "cold"))
            assertTrue("Manifest extraction waited for codec probing", overlapped.get())
        } finally {
            networkStarted.countDown()
            engine.releaseAll()
        }
    }

    @Test
    fun eventsShareIdentityPreparedGroupsReplaceManifestAndErrorSurvivesIdle() = runBlocking {
        val player = testPlayer()
        val extractor = mock<InnerTubeExtractor>()
        val manifest = makeDashManifest("tracks")
        whenever(extractor.getManifest("tracks", PlaybackRole.WATCH, false)).thenReturn(manifest)
        val engine = engineWithPlayer(player, extractor)
        val events = mutableListOf<Map<String, Any?>>()
        engine.addListener(object : EngineEventListener {
            override fun onEngineEvent(event: Map<String, Any?>) { events.add(event) }
        })
        try {
            val request = PlayVideoRequest("main", "tracks")
            val result = engine.playVideo(request)
            val generation = result["playGeneration"] as Long
            val listener = playerListener(player)
            val analytics = argumentCaptor<AnalyticsListener>()
            verify(player).addAnalyticsListener(analytics.capture())

            val video = Format.Builder().setSampleMimeType(MimeTypes.VIDEO_H264)
                .setWidth(640).setHeight(360).build()
            val audio = Format.Builder().setSampleMimeType(MimeTypes.AUDIO_AAC)
                .setLanguage("fr").setId("fr.1#140").build()
            val tracks = Tracks(listOf(
                Tracks.Group(TrackGroup(video, video.buildUpon().setWidth(1920).setHeight(1080).build()),
                    false, intArrayOf(C.FORMAT_HANDLED, C.FORMAT_UNSUPPORTED_SUBTYPE), booleanArrayOf(true, false)),
                Tracks.Group(TrackGroup(audio), false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(true)),
            ))
            whenever(player.currentTracks).thenReturn(tracks)
            whenever(player.playbackState).thenReturn(Player.STATE_READY)
            listener.onTracksChanged(tracks)
            listener.onPlaybackStateChanged(Player.STATE_READY)
            listener.onVideoSizeChanged(VideoSize(640, 360))
            analytics.firstValue.onRenderedFirstFrame(mock(), Any(), 100L)
            assertEquals(setOf("state", "progress", "videoSize", "tracksChanged", "firstFrame"),
                events.map { it["type"] }.toSet())
            for (event in events) {
                assertEquals("tracks", event["videoId"])
                assertEquals(generation, event["playGeneration"])
            }
            val options = events.last { it["type"] == "tracksChanged" }
            assertEquals(listOf("Auto", "360p"), options["availableQualities"])
            assertEquals("fr.1", options["selectedAudioTrackId"])
            assertEquals(1, (options["availableAudioTracks"] as List<*>).size)
            assertEquals(options["availableQualities"], engine.getSlotSnapshot("main")!!["availableQualities"])
            assertFalse(engine.setQuality("main", 1080))
            assertTrue(engine.setQuality("main", 360))
            assertFalse(engine.setAudioTrack("main", "vi", "vi.3"))
            assertTrue(engine.setAudioTrack("main", "fr", "fr.1"))

            listener.onPlayerError(httpError(404))
            whenever(player.playbackState).thenReturn(Player.STATE_IDLE)
            listener.onPlaybackStateChanged(Player.STATE_IDLE)
            listener.onIsPlayingChanged(false)
            assertEquals("error", events.last { it["type"] == "state" }["status"])
            assertEquals("error", engine.getSlotSnapshot("main")!!["status"])
            verify(extractor).invalidateManifest(manifest, PlaybackRole.WATCH)
            engine.stop("main")
            val stop = events.last { it["type"] == "state" }
            assertEquals("idle", stop["status"])
            assertTrue((stop["playGeneration"] as Long) > generation)
            assertTrue((engine.playVideo(request)["playGeneration"] as Long) > stop["playGeneration"] as Long)
        } finally {
            engine.releaseAll()
        }
    }

    @Test
    fun expiry410Then403AfterPlaybackRearmsRecoveryAndTimeoutIsTerminal() = runBlocking {
        val player = testPlayer()
        val extractor = mock<InnerTubeExtractor>()
        val manifest = makeProgressiveManifest("expires", "https://example.com/v")
        whenever(extractor.getManifest("expires", PlaybackRole.WATCH, false)).thenReturn(manifest)
        whenever(extractor.getManifest("expires", PlaybackRole.WATCH, true))
            .thenReturn(manifest.copy(fetchedAtMs = 2L))
            .thenReturn(manifest.copy(fetchedAtMs = 3L))
            .thenAnswer { throw SocketTimeoutException("refresh timed out") }
            .thenReturn(manifest.copy(fetchedAtMs = 4L))
        val replacements = AtomicInteger()
        doAnswer {
            replacements.incrementAndGet()
            null
        }.whenever(player).setMediaSource(any<MediaSource>(), eq(12_000L))
        val engine = engineWithPlayer(player, extractor)
        try {
            val request = PlayVideoRequest("main", "expires")
            val generation = engine.playVideo(request)["playGeneration"]
            val listener = playerListener(player)
            for ((index, status) in listOf(410, 403).withIndex()) {
                whenever(player.playbackState).thenReturn(Player.STATE_IDLE)
                listener.onPlayerError(httpError(status))
                listener.onPlaybackStateChanged(Player.STATE_IDLE)
                assertTrue(engine.isMainSlotLoading())
                awaitMainCondition(3_000) { replacements.get() == index + 1 }
                assertEquals(index + 1, replacements.get())
                verify(extractor, times(index + 1)).getManifest("expires", PlaybackRole.WATCH, true)

                whenever(player.playbackState).thenReturn(Player.STATE_READY)
                whenever(player.isPlaying).thenReturn(true)
                listener.onPlaybackStateChanged(Player.STATE_READY)
                listener.onIsPlayingChanged(true)
                assertEquals("playing", engine.getSlotSnapshot("main")?.get("status"))
                assertEquals(index + 1, engine.telemetry.getSnapshot("main")?.retryCount)
                assertEquals(true, engine.telemetry.getSnapshot("main")?.recovered403)
            }

            whenever(player.playbackState).thenReturn(Player.STATE_IDLE)
            listener.onPlayerError(httpError(403))
            awaitMainCondition(3_000) { !engine.isMainSlotLoading() }
            verify(extractor, times(3)).getManifest("expires", PlaybackRole.WATCH, true)
            val terminal = engine.getSlotSnapshot("main")!!
            assertEquals("error", terminal["status"])
            assertTrue(terminal["errorMessage"].toString().contains("refresh timed out"))
            assertEquals(generation, terminal["playGeneration"])
            assertFalse(engine.isMainSlotLoading())
            assertEquals(3, engine.telemetry.getSnapshot("main")?.retryCount)

            val retry = engine.playVideo(request.copy(forceRefresh = true, startPositionMs = 17_500L))
            verify(extractor, times(4)).getManifest("expires", PlaybackRole.WATCH, true)
            verify(player).setMediaSource(any<MediaSource>(), eq(17_500L))
            assertTrue((retry["playGeneration"] as Long) > generation as Long)
        } finally {
            engine.releaseAll()
        }
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    private fun awaitMainCondition(timeoutMs: Long, condition: () -> Boolean) {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            Shadows.shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(25))
            if (condition()) return
            Thread.sleep(10L)
        }
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(25))
    }

    private fun makeDashManifest(videoId: String): EngineStreamManifest {
        val video1080 = EngineStreamFormat(
            itag = 248,
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=248",
            mimeType = "video/webm",
            codecs = "vp9",
            width = 1920,
            height = 1080,
            fps = 30,
            qualityLabel = "1080p",
            bitrate = 2_400_000,
            averageBitrate = 2_100_000,
            contentLength = 20_000_000L,
            approxDurationMs = 120_000L,
            initRange = ByteRange(0, 739),
            indexRange = ByteRange(740, 1499),
            audioTrack = null,
            isVideo = true,
            isAudio = false,
            isProgressive = false,
        )
        val video720 = video1080.copy(
            itag = 247,
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=247",
            width = 1280,
            height = 720,
            qualityLabel = "720p",
            bitrate = 1_200_000,
        )
        val enAudio = EngineStreamFormat(
            itag = 140,
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=140&xtags=en",
            mimeType = "audio/mp4",
            codecs = "mp4a.40.2",
            width = null,
            height = null,
            fps = null,
            qualityLabel = null,
            bitrate = 131_000,
            averageBitrate = 128_000,
            contentLength = 2_000_000L,
            approxDurationMs = 120_000L,
            initRange = ByteRange(0, 631),
            indexRange = ByteRange(632, 1199),
            audioTrack = EngineAudioTrack("en.4", "English", "en", isDefault = true, isAutoDubbed = false),
            isVideo = false,
            isAudio = true,
            isProgressive = false,
        )
        val viAudio = enAudio.copy(
            url = "https://rr2---sn.googlevideo.com/videoplayback?itag=140&xtags=vi",
            audioTrack = EngineAudioTrack("vi.3", "Vietnamese", "vi", isDefault = false, isAutoDubbed = true),
        )
        return EngineStreamManifest(
            videoId = videoId,
            title = "Manifest Title",
            durationMs = 120_000L,
            isLive = false,
            clientUsed = "ANDROID_20_10_38",
            userAgent = "com.google.android.youtube/20.10.38",
            hlsManifestUrl = null,
            dashManifestUrl = null,
            serverAbrStreamingUrl = null,
            videoStreams = listOf(video1080, video720),
            audioStreams = listOf(enAudio, viAudio),
            progressiveStreams = emptyList(),
            captionTracks = emptyList(),
            fetchedAtMs = 1_000L,
            expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 45L,
            protocol = "h3",
        )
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
