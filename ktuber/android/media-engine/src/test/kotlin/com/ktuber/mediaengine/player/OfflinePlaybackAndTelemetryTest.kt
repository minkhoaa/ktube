package com.ktuber.mediaengine.player

import android.content.Context
import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.TrackGroup
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.decoder.DecoderInputBuffer
import androidx.media3.exoplayer.BaseRenderer
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.FormatHolder
import androidx.media3.exoplayer.LoadingInfo
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.BaseMediaSource
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.SampleStream
import androidx.media3.exoplayer.source.SinglePeriodTimeline
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.Allocator
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.ByteRange
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeExtractor
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.HttpResult
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import kotlinx.coroutines.runBlocking
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.eq
import org.mockito.kotlin.inOrder
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.verify
import org.mockito.kotlin.verifyNoInteractions
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.io.File
import java.io.FileNotFoundException

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class OfflinePlaybackAndTelemetryTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun `resolveLocalMediaUri handles file URIs, encoded and raw special chars, raw paths, content URIs, and rejects missing or remote URIs`() {
        val plainFile = tempFolder.newFile("offline_video.mp4").apply {
            writeBytes(byteArrayOf(0, 0, 0, 24, 102, 116, 121, 112))
        }
        val specialFile = File(tempFolder.root, "my video #1.mp4").apply {
            writeBytes(byteArrayOf(1, 2, 3, 4))
        }

        // 1. null / blank -> null (fall through to online InnerTube path)
        assertNull(KtuberMedia3Engine.resolveLocalMediaUri(null))
        assertNull(KtuberMedia3Engine.resolveLocalMediaUri("   "))

        // 2. Plain existing absolute path -> canonical file:// Uri
        val fromPath = KtuberMedia3Engine.resolveLocalMediaUri(plainFile.absolutePath)
        assertEquals(Uri.fromFile(plainFile), fromPath)

        // 3. file:// URI (properly percent-encoded)
        val encodedUriStr = Uri.fromFile(specialFile).toString()
        assertTrue(encodedUriStr.contains("%20"))
        assertTrue(encodedUriStr.contains("%23"))
        assertEquals(Uri.fromFile(specialFile), KtuberMedia3Engine.resolveLocalMediaUri(encodedUriStr))

        // 4. file:// URI with unencoded spaces and '#'
        val unencodedFileUri = "file://${specialFile.absolutePath}"
        assertEquals(Uri.fromFile(specialFile), KtuberMedia3Engine.resolveLocalMediaUri(unencodedFileUri))

        // 4b. file://localhost/... URI with unencoded spaces and '#'
        val localhostFileUri = "file://localhost${specialFile.absolutePath}"
        assertEquals(Uri.fromFile(specialFile), KtuberMedia3Engine.resolveLocalMediaUri(localhostFileUri))

        // 4c. Single-slash RFC 8089 file:/... URI with unencoded spaces and '#'
        val singleSlashFileUri = "file:${specialFile.absolutePath}"
        assertEquals(Uri.fromFile(specialFile), KtuberMedia3Engine.resolveLocalMediaUri(singleSlashFileUri))

        // 5. content:// URI passes through when authority is present, rejects empty content://
        val contentUri = KtuberMedia3Engine.resolveLocalMediaUri("content://media/external/video/media/99")
        assertEquals("content", contentUri?.scheme)

        var emptyContentThrew = false
        try {
            KtuberMedia3Engine.resolveLocalMediaUri("content://")
        } catch (_: IllegalArgumentException) {
            emptyContentThrew = true
        }
        assertTrue("Expected IllegalArgumentException for empty content:// URI", emptyContentThrew)

        // 6. Missing plain path -> FileNotFoundException
        var missingPathThrew = false
        try {
            KtuberMedia3Engine.resolveLocalMediaUri(File(tempFolder.root, "missing.mp4").absolutePath)
        } catch (_: FileNotFoundException) {
            missingPathThrew = true
        }
        assertTrue("Expected FileNotFoundException for missing plain path", missingPathThrew)

        // 7. Missing file:// URI -> FileNotFoundException
        var missingFileUriThrew = false
        try {
            KtuberMedia3Engine.resolveLocalMediaUri("file://${File(tempFolder.root, "missing2.mp4").absolutePath}")
        } catch (_: FileNotFoundException) {
            missingFileUriThrew = true
        }
        assertTrue("Expected FileNotFoundException for missing file:// URI", missingFileUriThrew)

        // 8. Directory instead of file -> FileNotFoundException
        var dirThrew = false
        try {
            KtuberMedia3Engine.resolveLocalMediaUri(tempFolder.root.absolutePath)
        } catch (_: FileNotFoundException) {
            dirThrew = true
        }
        assertTrue("Expected FileNotFoundException for directory path", dirThrew)

        // 9. Remote http/https URL -> IllegalArgumentException (never bypasses InnerTube via DefaultHttpDataSource)
        var remoteThrew = false
        try {
            KtuberMedia3Engine.resolveLocalMediaUri("https://example.com/video.mp4")
        } catch (_: IllegalArgumentException) {
            remoteThrew = true
        }
        assertTrue("Expected IllegalArgumentException for remote https:// URI", remoteThrew)
    }

    @Test
    fun `playVideo with valid localUri creates ProgressiveMediaSource via DefaultDataSource without ever calling InnerTubeExtractor`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_offline_cache")
        val payload = ByteArray(4096) { i -> ((i * 13) and 0xFF).toByte() }
        val localFile = tempFolder.newFile("downloaded_clip.mp4").apply {
            writeBytes(payload)
        }

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
        }
        val mockPoToken = mock<PoTokenProvider>()
        val mockExtractor = mock<InnerTubeExtractor>()

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = mockExtractor,
        )

        try {
            // A. Play via file:// URI
            val resultFromUri = engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "offline_vid_1",
                    title = "Downloaded Title",
                    author = "Offline Channel",
                    autoPlay = false,
                    localUri = Uri.fromFile(localFile).toString(),
                ),
            )

            assertEquals("offline_vid_1", resultFromUri["videoId"])
            assertEquals(KtuberMedia3Engine.QUALITY_OFFLINE, resultFromUri["selectedQuality"])
            assertEquals(listOf(KtuberMedia3Engine.QUALITY_OFFLINE), resultFromUri["availableQualities"])
            assertEquals(KtuberMedia3Engine.LOCAL_CLIENT_USED, resultFromUri["clientUsed"])
            assertEquals(KtuberMedia3Engine.LOCAL_PROTOCOL, resultFromUri["protocol"])

            // CRITICAL: InnerTubeExtractor MUST NOT be touched at all!
            verifyNoInteractions(mockExtractor)

            val player = engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)
            assertNotNull(player)
            assertEquals("offline_vid_1", player!!.currentMediaItem?.mediaId)
            assertEquals(Uri.fromFile(localFile), player.currentMediaItem?.localConfiguration?.uri)
            assertEquals("Downloaded Title", player.currentMediaItem?.mediaMetadata?.title?.toString())
            assertEquals("Offline Channel", player.currentMediaItem?.mediaMetadata?.artist?.toString())

            val telemetryMap = engine.getTelemetry(KtuberMedia3Engine.SLOT_MAIN)
            assertEquals(KtuberMedia3Engine.LOCAL_TRANSPORT, telemetryMap["transport"])
            assertEquals(KtuberMedia3Engine.LOCAL_CLIENT_USED, telemetryMap["clientUsed"])
            assertEquals(KtuberMedia3Engine.LOCAL_PROTOCOL, telemetryMap["protocol"])
            assertEquals(KtuberMedia3Engine.LOCAL_SOURCE_PROVIDER, telemetryMap["sourceProvider"])
            assertEquals(false, telemetryMap["manifestCacheHit"])

            // Verify DefaultDataSource.Factory reads exact bytes from the resolved local file URI
            val ds = DefaultDataSource.Factory(context).createDataSource()
            val openedLength = ds.open(DataSpec(Uri.fromFile(localFile)))
            assertEquals(payload.size.toLong(), openedLength)
            val readBuf = ByteArray(payload.size)
            var offset = 0
            while (offset < payload.size) {
                val n = ds.read(readBuf, offset, payload.size - offset)
                if (n == C.RESULT_END_OF_INPUT) break
                offset += n
            }
            ds.close()
            assertEquals(payload.size, offset)
            assertArrayEquals(payload, readBuf)

            // B. Play via plain existing filesystem path (no file:// prefix)
            val resultFromPath = engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "offline_vid_2",
                    title = "Raw Path Clip",
                    autoPlay = false,
                    localUri = localFile.absolutePath,
                ),
            )
            assertEquals("offline_vid_2", resultFromPath["videoId"])
            engine.setPlaybackRate("main", 1.5)
            engine.setLooping("main", true)
            val snapshot = engine.getSlotSnapshot("main")!!
            assertEquals(resultFromPath["playGeneration"], snapshot["playGeneration"])
            assertEquals(1.5, snapshot["playbackRate"])
            assertEquals(true, snapshot["isLooping"])
            assertEquals(true, snapshot["isOffline"])
            assertEquals(localFile.absolutePath, snapshot["localUri"])
            assertEquals(KtuberMedia3Engine.LOCAL_CLIENT_USED, resultFromPath["clientUsed"])
            verifyNoInteractions(mockExtractor)

            // B2. setQuality during offline playback MUST NOT cap resolution or drop "Offline" label
            val tracksEvents = mutableListOf<Map<String, Any?>>()
            val qualityListener = object : EngineEventListener {
                override fun onEngineEvent(event: Map<String, Any?>) {
                    if (event["type"] == "tracksChanged") {
                        tracksEvents.add(event)
                    }
                }
            }
            engine.addListener(qualityListener)
            assertFalse(engine.setQuality(KtuberMedia3Engine.SLOT_MAIN, 360))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            engine.removeListener(qualityListener)
            assertTrue("Expected tracksChanged event on offline setQuality", tracksEvents.isNotEmpty())
            assertEquals(KtuberMedia3Engine.QUALITY_OFFLINE, tracksEvents.last()["selectedQuality"])
            assertEquals(
                Int.MAX_VALUE,
                engine.getPlayerOrNull(KtuberMedia3Engine.SLOT_MAIN)!!.trackSelectionParameters.maxVideoHeight,
            )

            // C. Missing local file fails with FileNotFoundException, emits error, and NEVER hits network
            val emittedStatuses = mutableListOf<String>()
            engine.addListener(
                object : EngineEventListener {
                    override fun onEngineEvent(event: Map<String, Any?>) {
                        if (event["type"] == "state") {
                            (event["status"] as? String)?.let(emittedStatuses::add)
                        }
                    }
                },
            )
            var threwMissing = false
            try {
                engine.playVideo(
                    PlayVideoRequest(
                        slot = KtuberMedia3Engine.SLOT_MAIN,
                        videoId = "offline_missing",
                        autoPlay = false,
                        localUri = "file://${File(tempFolder.root, "does_not_exist.mp4").absolutePath}",
                    ),
                )
            } catch (_: FileNotFoundException) {
                threwMissing = true
            }
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue("Expected FileNotFoundException for nonexistent localUri", threwMissing)
            assertTrue("Expected error state event to be emitted", emittedStatuses.contains(KtuberMedia3Engine.STATUS_ERROR))
            verifyNoInteractions(mockExtractor)
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `playVideo telemetry manifestCacheHit matches exact PlaybackRole instead of conflating SHORTS and WATCH`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_role_cache_hit")

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        val mockPoToken = mock<PoTokenProvider>()
        val mockExtractor = mock<InnerTubeExtractor>()

        val sampleFormat = EngineStreamFormat(
            itag = 18,
            url = "https://rr1---sn.googlevideo.com/videoplayback?itag=18",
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
        val shortsManifest = EngineStreamManifest(
            videoId = "shared_vid_01",
            title = "Shared Video",
            durationMs = 30_000L,
            isLive = false,
            clientUsed = "ANDROID_VR_1_65_10",
            userAgent = "ua",
            hlsManifestUrl = null,
            dashManifestUrl = null,
            serverAbrStreamingUrl = null,
            videoStreams = emptyList(),
            audioStreams = emptyList(),
            progressiveStreams = listOf(sampleFormat),
            captionTracks = emptyList(),
            fetchedAtMs = 1_000L,
            expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 40L,
            protocol = "h3",
        )
        val watchManifest = shortsManifest.copy(clientUsed = "ANDROID_20_10_38")

        // Cache has SHORTS entry for shared_vid_01, NOT WATCH!
        // Legacy getCachedManifest(videoId) would return non-null, while role-scoped getCachedManifest(videoId, WATCH) returns null!
        whenever(mockExtractor.getCachedManifest("shared_vid_01")).thenReturn(shortsManifest)
        whenever(mockExtractor.getCachedManifest("shared_vid_01", PlaybackRole.SHORTS)).thenReturn(shortsManifest)
        whenever(mockExtractor.getCachedManifest("shared_vid_01", PlaybackRole.WATCH)).thenReturn(null)
        whenever(mockExtractor.getManifest("shared_vid_01", PlaybackRole.WATCH, false)).thenReturn(watchManifest)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = mockExtractor,
        )

        try {
            // 1. Play as WATCH when only SHORTS was cached -> manifestCacheHit MUST be false!
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "shared_vid_01",
                    role = PlaybackRole.WATCH,
                    autoPlay = false,
                ),
            )
            assertEquals(false, engine.getTelemetry(KtuberMedia3Engine.SLOT_MAIN)["manifestCacheHit"])
            verify(mockExtractor).getCachedManifest("shared_vid_01", PlaybackRole.WATCH)
            verify(mockExtractor, never()).getCachedManifest("shared_vid_01")

            // 2. Now WATCH is cached -> second play as WATCH reports manifestCacheHit == true!
            whenever(mockExtractor.getCachedManifest("shared_vid_01", PlaybackRole.WATCH)).thenReturn(watchManifest)
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "shared_vid_01",
                    role = PlaybackRole.WATCH,
                    autoPlay = false,
                ),
            )
            assertEquals(true, engine.getTelemetry(KtuberMedia3Engine.SLOT_MAIN)["manifestCacheHit"])
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `real InnerTubeExtractor separates SHORTS and WATCH cache entries for manifestCacheHit telemetry`() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_real_extractor_role_cache")
        val httpCalls = AtomicInteger(0)
        val futureExpireEpochSec = (System.currentTimeMillis() / 1000L) + 7_200L
        val playerJson = """
            {
              "playabilityStatus": {"status": "OK"},
              "videoDetails": {
                "videoId": "real_vid_01",
                "title": "Real Extractor Video",
                "lengthSeconds": "35",
                "isLiveContent": false
              },
              "streamingData": {
                "expiresInSeconds": "21540",
                "formats": [
                  {
                    "itag": 18,
                    "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=18&expire=$futureExpireEpochSec",
                    "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                    "bitrate": 500000,
                    "width": 640,
                    "height": 360,
                    "fps": 30,
                    "qualityLabel": "360p",
                    "approxDurationMs": "35000"
                  }
                ]
              }
            }
        """.trimIndent().toByteArray(Charsets.UTF_8)

        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
            on { getMedia3DataSourceFactory(any()) } doReturn DefaultHttpDataSource.Factory()
        }
        whenever(mockHttpEngine.postJson(any(), any(), any())).thenAnswer {
            httpCalls.incrementAndGet()
            HttpResult(
                statusCode = 200,
                bodyBytes = playerJson,
                protocol = "h3",
                elapsedMs = 15L,
            )
        }
        val mockPoToken = mock<PoTokenProvider>()
        val realExtractor = InnerTubeExtractor(context, mockHttpEngine, mockPoToken)

        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mockPoToken,
            extractorOverride = realExtractor,
        )

        try {
            // 1. Play as SHORTS -> populates (real_vid_01, SHORTS) in real ManifestCache
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_SHORTS,
                    videoId = "real_vid_01",
                    role = PlaybackRole.SHORTS,
                    autoPlay = false,
                ),
            )
            assertEquals(false, engine.getTelemetry(KtuberMedia3Engine.SLOT_SHORTS)["manifestCacheHit"])
            assertNotNull(realExtractor.getCachedManifest("real_vid_01", PlaybackRole.SHORTS))
            assertNull(realExtractor.getCachedManifest("real_vid_01", PlaybackRole.WATCH))
            assertNotNull(realExtractor.getCachedManifest("real_vid_01"))
            assertEquals(1, httpCalls.get())

            // 2. Play same videoId as WATCH -> MUST NOT report cache hit from SHORTS entry!
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "real_vid_01",
                    role = PlaybackRole.WATCH,
                    autoPlay = false,
                ),
            )
            assertEquals(false, engine.getTelemetry(KtuberMedia3Engine.SLOT_MAIN)["manifestCacheHit"])
            assertNotNull(realExtractor.getCachedManifest("real_vid_01", PlaybackRole.WATCH))
            assertEquals(2, httpCalls.get())

            // 3. Second WATCH play -> real cache hit with ZERO additional HTTP calls!
            engine.playVideo(
                PlayVideoRequest(
                    slot = KtuberMedia3Engine.SLOT_MAIN,
                    videoId = "real_vid_01",
                    role = PlaybackRole.WATCH,
                    autoPlay = false,
                ),
            )
            assertEquals(true, engine.getTelemetry(KtuberMedia3Engine.SLOT_MAIN)["manifestCacheHit"])
            assertEquals(2, httpCalls.get())
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `refreshPausedFrameOnMain nudges 1ms with SeekParameters EXACT to bypass ExoPlayer same-ms no-op and skips non-ready or audio-only`() {
        // 1. Paused VOD in STATE_READY at 42_350ms -> switches to EXACT, seeks to 42_349ms, restores CLOSEST_SYNC
        val pausedPlayer = mock<ExoPlayer> {
            on { playbackState } doReturn Player.STATE_READY
            on { playWhenReady } doReturn false
            on { isCurrentMediaItemLive } doReturn false
            on { isCurrentMediaItemSeekable } doReturn true
            on { currentPosition } doReturn 42_350L
            on { duration } doReturn 120_000L
            on { seekParameters } doReturn SeekParameters.CLOSEST_SYNC
            on { currentTracks } doReturn Tracks.EMPTY
        }
        assertTrue(KtuberMedia3Engine.refreshPausedFrameOnMain(pausedPlayer))
        val order = inOrder(pausedPlayer)
        order.verify(pausedPlayer).setSeekParameters(SeekParameters.EXACT)
        order.verify(pausedPlayer).seekTo(42_349L)
        order.verify(pausedPlayer).setSeekParameters(SeekParameters.CLOSEST_SYNC)

        // 1b. Paused VOD at 0ms -> nudges to 1ms (still frame 0, bypasses same-ms short-circuit!)
        val pausedAtZero = mock<ExoPlayer> {
            on { playbackState } doReturn Player.STATE_READY
            on { playWhenReady } doReturn false
            on { isCurrentMediaItemLive } doReturn false
            on { isCurrentMediaItemSeekable } doReturn true
            on { currentPosition } doReturn 0L
            on { duration } doReturn 60_000L
            on { seekParameters } doReturn SeekParameters.CLOSEST_SYNC
            on { currentTracks } doReturn Tracks.EMPTY
        }
        assertTrue(KtuberMedia3Engine.refreshPausedFrameOnMain(pausedAtZero))
        val orderZero = inOrder(pausedAtZero)
        orderZero.verify(pausedAtZero).setSeekParameters(SeekParameters.EXACT)
        orderZero.verify(pausedAtZero).seekTo(1L)
        orderZero.verify(pausedAtZero).setSeekParameters(SeekParameters.CLOSEST_SYNC)

        // 1c. Audio-only tracks (no C.TRACK_TYPE_VIDEO) -> skips pointless flush
        val audioGroup = TrackGroup(
            Format.Builder().setSampleMimeType(MimeTypes.AUDIO_AAC).build(),
        )
        val audioOnlyTracks = Tracks(
            listOf(
                Tracks.Group(
                    audioGroup,
                    false,
                    intArrayOf(C.FORMAT_HANDLED),
                    booleanArrayOf(true),
                ),
            ),
        )
        val audioOnlyPlayer = mock<ExoPlayer> {
            on { playbackState } doReturn Player.STATE_READY
            on { playWhenReady } doReturn false
            on { isCurrentMediaItemLive } doReturn false
            on { isCurrentMediaItemSeekable } doReturn true
            on { currentPosition } doReturn 10_000L
            on { duration } doReturn 60_000L
            on { currentTracks } doReturn audioOnlyTracks
        }
        assertFalse(KtuberMedia3Engine.refreshPausedFrameOnMain(audioOnlyPlayer))
        verify(audioOnlyPlayer, never()).seekTo(any<Long>())

        // 2. Actively playing -> must NOT seek
        val playingPlayer = mock<ExoPlayer> {
            on { playbackState } doReturn Player.STATE_READY
            on { playWhenReady } doReturn true
            on { isCurrentMediaItemLive } doReturn false
            on { isCurrentMediaItemSeekable } doReturn true
        }
        assertFalse(KtuberMedia3Engine.refreshPausedFrameOnMain(playingPlayer))
        verify(playingPlayer, never()).seekTo(any<Long>())

        // 3. Buffering / Idle / Ended -> must NOT seek
        for (state in listOf(Player.STATE_IDLE, Player.STATE_BUFFERING, Player.STATE_ENDED)) {
            val nonReadyPlayer = mock<ExoPlayer> {
                on { playbackState } doReturn state
                on { playWhenReady } doReturn false
                on { isCurrentMediaItemLive } doReturn false
                on { isCurrentMediaItemSeekable } doReturn true
            }
            assertFalse(KtuberMedia3Engine.refreshPausedFrameOnMain(nonReadyPlayer))
            verify(nonReadyPlayer, never()).seekTo(any<Long>())
        }

        // 4. Live stream paused -> must NOT seek
        val livePlayer = mock<ExoPlayer> {
            on { playbackState } doReturn Player.STATE_READY
            on { playWhenReady } doReturn false
            on { isCurrentMediaItemLive } doReturn true
            on { isCurrentMediaItemSeekable } doReturn true
        }
        assertFalse(KtuberMedia3Engine.refreshPausedFrameOnMain(livePlayer))
        verify(livePlayer, never()).seekTo(any<Long>())

        // 5. Unseekable stream paused -> must NOT seek
        val unseekablePlayer = mock<ExoPlayer> {
            on { playbackState } doReturn Player.STATE_READY
            on { playWhenReady } doReturn false
            on { isCurrentMediaItemLive } doReturn false
            on { isCurrentMediaItemSeekable } doReturn false
        }
        assertFalse(KtuberMedia3Engine.refreshPausedFrameOnMain(unseekablePlayer))
        verify(unseekablePlayer, never()).seekTo(any<Long>())
    }

    @Test
    fun `Media3 pre-prepare seek starts exact and wrapped resume starts at the previous sync frame`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        for (syncResume in listOf(false, true)) {
            val resetsUs = CopyOnWriteArrayList<Long>()
            val player = ExoPlayer.Builder(
                context,
                RenderersFactory { _, _, _, _, _ -> arrayOf(SpyVideoRenderer(resetsUs)) },
            )
                .setLooper(Looper.getMainLooper())
                .setSeekParameters(SeekParameters.CLOSEST_SYNC)
                .build()
            try {
                val source = SpySeekableMediaSource(
                    durationUs = 30_000_000L,
                    recordedSeeksUs = CopyOnWriteArrayList(),
                    includeVideoTrack = true,
                    syncResume = syncResume,
                )
                if (syncResume) {
                    player.setMediaSource(source, 15_500L)
                } else {
                    player.setMediaSource(source)
                    player.seekTo(15_500L)
                }
                player.prepare()
                awaitMainCondition(3_000L) { player.playbackState == Player.STATE_READY }
                val expectedPositionMs = if (syncResume) 14_000L else 15_500L
                assertEquals(expectedPositionMs, player.currentPosition)
                assertEquals(expectedPositionMs * 1_000L, resetsUs.first())
            } finally {
                player.release()
            }
        }
    }

    @Test
    fun `resume that waits for a segment index seeks before loading the media chunk`() {
        val child = mock<MediaPeriod>()
        val positionUs = 15_500_000L
        val syncUs = 14_000_000L
        whenever(child.getAdjustedSeekPositionUs(positionUs, SeekParameters.PREVIOUS_SYNC))
            .thenReturn(positionUs, positionUs, syncUs)
        whenever(child.selectTracks(any(), any(), any(), any(), eq(positionUs))).thenReturn(positionUs)
        whenever(child.bufferedPositionUs).thenReturn(positionUs)
        whenever(child.seekToUs(syncUs)).thenReturn(syncUs)
        whenever(child.readDiscontinuity()).thenReturn(C.TIME_UNSET)

        val period = SyncResumeMediaPeriod(child)
        assertEquals(positionUs, period.selectTracks(emptyArray(), booleanArrayOf(), emptyArray(), booleanArrayOf(), positionUs))
        val loadingInfo = LoadingInfo.Builder().setPlaybackPositionUs(positionUs).build()
        period.continueLoading(loadingInfo)
        period.continueLoading(loadingInfo)

        val ordered = inOrder(child)
        ordered.verify(child).continueLoading(loadingInfo)
        ordered.verify(child).seekToUs(syncUs)
        ordered.verify(child).continueLoading(loadingInfo.buildUpon().setPlaybackPositionUs(syncUs).build())
        assertEquals(syncUs, period.readDiscontinuity())
        assertEquals(C.TIME_UNSET, period.readDiscontinuity())
    }

    @Test
    fun `real Media3 ExoPlayer actually invokes MediaPeriod seekToUs and video renderer reset on refreshPausedFrameOnMain instead of short-circuiting`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val recordedSeeksUs = CopyOnWriteArrayList<Long>()
        val recordedRendererResetsUs = CopyOnWriteArrayList<Long>()
        val spyVideoRenderer = SpyVideoRenderer(recordedRendererResetsUs)
        val spySource = SpySeekableMediaSource(
            durationUs = 30_000_000L, // 30s VOD
            recordedSeeksUs = recordedSeeksUs,
            includeVideoTrack = true,
        )

        val player = ExoPlayer.Builder(
            context,
            RenderersFactory { _, _, _, _, _ -> arrayOf(spyVideoRenderer) },
        )
            .setLooper(Looper.getMainLooper())
            .setSeekParameters(SeekParameters.CLOSEST_SYNC)
            .build()

        try {
            player.setMediaSource(spySource)
            player.playWhenReady = false
            player.prepare()
            awaitMainCondition(timeoutMs = 3_000L) { player.playbackState == Player.STATE_READY }
            assertEquals(Player.STATE_READY, player.playbackState)
            assertFalse(player.playWhenReady)

            // 1. Seek to 15_000ms first and settle in paused STATE_READY
            player.setSeekParameters(SeekParameters.EXACT)
            player.seekTo(15_000L)
            player.setSeekParameters(SeekParameters.CLOSEST_SYNC)
            awaitMainCondition(timeoutMs = 3_000L) {
                recordedSeeksUs.isNotEmpty() && player.playbackState == Player.STATE_READY
            }
            assertEquals(listOf(15_000_000L), recordedSeeksUs.toList())
            recordedSeeksUs.clear()
            recordedRendererResetsUs.clear()

            // 2. Prove the bug we fixed: exact seek to currentPosition (15_000ms) is a NO-OP in Media3!
            player.setSeekParameters(SeekParameters.EXACT)
            player.seekTo(player.currentPosition)
            player.setSeekParameters(SeekParameters.CLOSEST_SYNC)
            drainMainAndPlaybackThread()
            assertTrue(
                "Expected Media3 ExoPlayerImplInternal to short-circuit same-ms EXACT seek",
                recordedSeeksUs.isEmpty(),
            )
            assertTrue(
                "Expected video renderer NOT to reset on short-circuited same-ms EXACT seek",
                recordedRendererResetsUs.isEmpty(),
            )

            // 3. Prove our fix: refreshPausedFrameOnMain ACTUALLY triggers MediaPeriod.seekToUs
            //    AND resets the video renderer at 14_999ms!
            assertTrue(KtuberMedia3Engine.refreshPausedFrameOnMain(player))
            awaitMainCondition(timeoutMs = 3_000L) {
                recordedSeeksUs.isNotEmpty() && player.playbackState == Player.STATE_READY
            }
            assertEquals(listOf(14_999_000L), recordedSeeksUs.toList())
            assertEquals(listOf(14_999_000L), recordedRendererResetsUs.toList())
            assertEquals(SeekParameters.CLOSEST_SYNC, player.seekParameters)
            assertFalse(player.playWhenReady)

            // 4. Also verify at pos == 0ms -> nudges to 1ms (1_000us) and invokes seekToUs + renderer reset!
            player.setSeekParameters(SeekParameters.EXACT)
            player.seekTo(0L)
            player.setSeekParameters(SeekParameters.CLOSEST_SYNC)
            awaitMainCondition(timeoutMs = 3_000L) {
                player.currentPosition == 0L && player.playbackState == Player.STATE_READY
            }
            recordedSeeksUs.clear()
            recordedRendererResetsUs.clear()

            assertTrue(KtuberMedia3Engine.refreshPausedFrameOnMain(player))
            awaitMainCondition(timeoutMs = 3_000L) {
                recordedSeeksUs.isNotEmpty() && player.playbackState == Player.STATE_READY
            }
            assertEquals(listOf(1_000L), recordedSeeksUs.toList())
            assertEquals(listOf(1_000L), recordedRendererResetsUs.toList())
            assertEquals(SeekParameters.CLOSEST_SYNC, player.seekParameters)
        } finally {
            player.release()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test
    fun `engine refreshPausedFrame suppresses transient STATUS_LOADING events while repainting paused frame`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("engine_refresh_paused_suppress")
        val recordedSeeksUs = CopyOnWriteArrayList<Long>()
        val mockHttpEngine = mock<UnifiedHttpEngine> {
            on { activeTransport } doReturn "http_engine_h3"
        }
        val engine = KtuberMedia3Engine(
            context = context,
            cacheDir = cacheDir,
            httpEngineOverride = mockHttpEngine,
            poTokenProviderOverride = mock(),
            extractorOverride = mock(),
        )

        try {
            val player = engine.getOrCreatePlayer(KtuberMedia3Engine.SLOT_MAIN)
            player.setMediaSource(
                SpySeekableMediaSource(
                    durationUs = 30_000_000L,
                    recordedSeeksUs = recordedSeeksUs,
                    includeVideoTrack = false,
                ),
            )
            player.playWhenReady = false
            player.prepare()
            awaitMainCondition(timeoutMs = 3_000L) { player.playbackState == Player.STATE_READY }
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            // Move to 15_000ms while paused
            player.setSeekParameters(SeekParameters.EXACT)
            player.seekTo(15_000L)
            player.setSeekParameters(SeekParameters.CLOSEST_SYNC)
            awaitMainCondition(timeoutMs = 3_000L) {
                player.currentPosition == 15_000L && player.playbackState == Player.STATE_READY
            }
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            val exoSawBuffering = CopyOnWriteArrayList<Int>()
            player.addListener(
                object : Player.Listener {
                    override fun onPlaybackStateChanged(playbackState: Int) {
                        exoSawBuffering.add(playbackState)
                    }
                },
            )
            val statusesDuringRefresh = mutableListOf<String>()
            engine.addListener(
                object : EngineEventListener {
                    override fun onEngineEvent(event: Map<String, Any?>) {
                        if (event["type"] == "state") {
                            (event["status"] as? String)?.let(statusesDuringRefresh::add)
                        }
                    }
                },
            )

            assertTrue(engine.refreshPausedFrame(KtuberMedia3Engine.SLOT_MAIN))
            awaitMainCondition(timeoutMs = 3_000L) {
                player.currentPosition == 14_999L && player.playbackState == Player.STATE_READY
            }
            Shadows.shadowOf(Looper.getMainLooper()).idle()

            assertEquals(14_999L, player.currentPosition)
            assertTrue(
                "Expected real ExoPlayer to transition through STATE_BUFFERING during refresh seek, saw=$exoSawBuffering",
                exoSawBuffering.contains(Player.STATE_BUFFERING),
            )
            assertFalse(
                "refreshPausedFrame must NOT flash STATUS_LOADING while repainting paused frame, saw=$statusesDuringRefresh",
                statusesDuringRefresh.contains(KtuberMedia3Engine.STATUS_LOADING),
            )
        } finally {
            engine.releaseAll()
            Shadows.shadowOf(Looper.getMainLooper()).idle()
        }
    }

    private fun awaitMainCondition(timeoutMs: Long, condition: () -> Boolean) {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            if (condition()) return
            Thread.sleep(10L)
        }
        Shadows.shadowOf(Looper.getMainLooper()).idle()
    }

    private fun drainMainAndPlaybackThread() {
        repeat(8) {
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(15L)
        }
        Shadows.shadowOf(Looper.getMainLooper()).idle()
    }

    private class SpyVideoRenderer(
        private val recordedResetsUs: CopyOnWriteArrayList<Long>,
    ) : BaseRenderer(C.TRACK_TYPE_VIDEO) {
        override fun getName(): String = "SpyVideoRenderer"

        override fun supportsFormat(format: Format): Int {
            return if (MimeTypes.isVideo(format.sampleMimeType)) {
                RendererCapabilities.create(C.FORMAT_HANDLED)
            } else {
                RendererCapabilities.create(C.FORMAT_UNSUPPORTED_TYPE)
            }
        }

        override fun onPositionReset(positionUs: Long, joining: Boolean) {
            recordedResetsUs.add(positionUs - streamOffsetUs)
        }

        override fun render(positionUs: Long, elapsedRealtimeUs: Long) = Unit

        override fun isReady(): Boolean = true

        override fun isEnded(): Boolean = false
    }

    private class SpySeekableMediaSource(
        private val durationUs: Long,
        private val recordedSeeksUs: CopyOnWriteArrayList<Long>,
        private val includeVideoTrack: Boolean,
        private val syncResume: Boolean = false,
    ) : BaseMediaSource() {
        private val item = MediaItem.Builder()
            .setMediaId("spy_vod")
            .setUri("file:///spy_vod.mp4")
            .build()

        override fun getMediaItem(): MediaItem = item

        override fun prepareSourceInternal(mediaTransferListener: TransferListener?) {
            refreshSourceInfo(
                SinglePeriodTimeline(
                    durationUs,
                    /* isSeekable = */ true,
                    /* isDynamic = */ false,
                    /* useLiveConfiguration = */ false,
                    /* manifest = */ null,
                    item,
                ),
            )
        }

        override fun maybeThrowSourceInfoRefreshError() = Unit

        override fun createPeriod(
            id: MediaSource.MediaPeriodId,
            allocator: Allocator,
            startPositionUs: Long,
        ): MediaPeriod {
            val period = SpyMediaPeriod(recordedSeeksUs, includeVideoTrack)
            return if (syncResume) SyncResumeMediaPeriod(period) else period
        }

        override fun releasePeriod(mediaPeriod: MediaPeriod) = Unit

        override fun releaseSourceInternal() = Unit
    }

    private class SpyMediaPeriod(
        private val recordedSeeksUs: CopyOnWriteArrayList<Long>,
        includeVideoTrack: Boolean,
    ) : MediaPeriod {
        private val tracks = if (includeVideoTrack) {
            TrackGroupArray(
                TrackGroup(
                    Format.Builder()
                        .setSampleMimeType(MimeTypes.VIDEO_H264)
                        .setWidth(1920)
                        .setHeight(1080)
                        .build(),
                ),
            )
        } else {
            TrackGroupArray()
        }

        override fun prepare(callback: MediaPeriod.Callback, positionUs: Long) {
            callback.onPrepared(this)
        }

        override fun maybeThrowPrepareError() = Unit

        override fun getTrackGroups(): TrackGroupArray = tracks

        override fun selectTracks(
            selections: Array<out ExoTrackSelection?>,
            mayRetainStreamFlags: BooleanArray,
            streams: Array<out SampleStream?>,
            streamResetFlags: BooleanArray,
            positionUs: Long,
        ): Long {
            @Suppress("UNCHECKED_CAST")
            val mutableStreams = streams as Array<SampleStream?>
            for (i in selections.indices) {
                if (selections[i] == null) {
                    mutableStreams[i] = null
                } else if (mutableStreams[i] == null) {
                    mutableStreams[i] = object : SampleStream {
                        override fun isReady(): Boolean = true
                        override fun maybeThrowError() = Unit
                        override fun readData(
                            formatHolder: FormatHolder,
                            buffer: DecoderInputBuffer,
                            readFlags: Int,
                        ): Int = C.RESULT_NOTHING_READ
                        override fun skipData(positionUs: Long): Int = 0
                    }
                    streamResetFlags[i] = true
                }
            }
            return positionUs
        }

        override fun discardBuffer(positionUs: Long, toKeyframe: Boolean) = Unit

        override fun readDiscontinuity(): Long = C.TIME_UNSET

        override fun seekToUs(positionUs: Long): Long {
            recordedSeeksUs.add(positionUs)
            return positionUs
        }

        override fun getAdjustedSeekPositionUs(
            positionUs: Long,
            seekParameters: SeekParameters,
        ): Long {
            val prevSyncUs = (positionUs / 2_000_000L) * 2_000_000L
            val nextSyncUs = prevSyncUs + 2_000_000L
            return seekParameters.resolveSeekPositionUs(positionUs, prevSyncUs, nextSyncUs)
        }

        override fun getBufferedPositionUs(): Long = C.TIME_END_OF_SOURCE

        override fun getNextLoadPositionUs(): Long = C.TIME_END_OF_SOURCE

        override fun continueLoading(loadingInfo: LoadingInfo): Boolean = false

        override fun isLoading(): Boolean = false

        override fun reevaluateBuffer(positionUs: Long) = Unit
    }
}
