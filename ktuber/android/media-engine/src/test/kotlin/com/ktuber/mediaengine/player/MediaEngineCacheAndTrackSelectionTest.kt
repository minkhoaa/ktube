package com.ktuber.mediaengine.player

import android.content.Context
import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.Timeline
import androidx.media3.common.TrackGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.TrackGroupArray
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
import com.ktuber.mediaengine.potoken.PoTokenProvider
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import com.ktuber.mediaengine.upstream.YouTubeRangeDataSourceFactory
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
import org.mockito.kotlin.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.IOException

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class MediaEngineCacheAndTrackSelectionTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val flagshipSelector = HardwareCodecSelector(
        probe = {
            listOf(
                CodecCapabilityInfo(MimeTypes.VIDEO_AV1, "c2.qti.av1.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_VP9, "c2.qti.vp9.decoder.low_latency", false, true, true),
                CodecCapabilityInfo(MimeTypes.VIDEO_H264, "c2.qti.avc.decoder.low_latency", false, true, true),
            )
        },
        warmMedia3Cache = false,
    )

    private val flagshipProfile = HardwareCodecProfile(
        hwAv1 = true,
        hwAv1LowLatency = true,
        hwVp9 = true,
        hwVp9LowLatency = true,
        hwAvc = true,
        hwAvcLowLatency = true,
    )

    private class FakeGgcHttpDataSource(
        private val mediaBytes: ByteArray,
        private val rejectOldExpire: () -> Boolean,
        private val recordedUris: MutableList<String>,
    ) : BaseDataSource(/* isNetwork = */ true), HttpDataSource {

        private var openedUri: Uri? = null
        private var sliceStart: Int = 0
        private var sliceEndExclusive: Int = 0
        private var readPos: Int = 0

        override fun open(dataSpec: DataSpec): Long {
            val uriStr = dataSpec.uri.toString()
            recordedUris.add(uriStr)

            if (rejectOldExpire() && uriStr.contains("expire=OLD")) {
                throw HttpDataSource.InvalidResponseCodeException(
                    403,
                    "Forbidden (expired URL)",
                    null,
                    emptyMap(),
                    dataSpec,
                    ByteArray(0),
                )
            }

            val rangeMatch = Regex("[?&]range=(\\d+)-(\\d+)").find(uriStr)
                ?: throw IOException("Expected &range=start-end in $uriStr")
            val reqStart = rangeMatch.groupValues[1].toInt()
            val reqEndInclusive = rangeMatch.groupValues[2].toInt()
            if (reqStart >= mediaBytes.size) {
                throw HttpDataSource.InvalidResponseCodeException(
                    416,
                    "Range Not Satisfiable",
                    null,
                    emptyMap(),
                    dataSpec,
                    ByteArray(0),
                )
            }

            sliceStart = reqStart
            sliceEndExclusive = minOf(reqEndInclusive + 1, mediaBytes.size)
            readPos = sliceStart
            openedUri = dataSpec.uri
            transferStarted(dataSpec)
            return (sliceEndExclusive - sliceStart).toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            val remaining = sliceEndExclusive - readPos
            if (remaining <= 0) return C.RESULT_END_OF_INPUT
            val toCopy = minOf(length, remaining)
            System.arraycopy(mediaBytes, readPos, buffer, offset, toCopy)
            readPos += toCopy
            bytesTransferred(toCopy)
            return toCopy
        }

        override fun getUri(): Uri? = openedUri

        override fun close() {
            if (openedUri != null) {
                openedUri = null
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
    fun `StableUriDataSource prevents exo_redir poisoning so fresh URLs work after expiry or IP switch while hitting SimpleCache`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_stable_uri")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(10L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )

        val totalSize = 320 * 1024 // 320 KiB
        val preloadSize = 256 * 1024 // 256 KiB
        val payload = ByteArray(totalSize) { i -> (i * 31 + 7).toByte() }
        val cacheKey = "ktuber:/v/short123/itag/247"
        val oldUrl = "https://rr2---sn.googlevideo.com/videoplayback?itag=247&expire=OLD&clen=$totalSize"
        val freshUrl = "https://rr2---sn.googlevideo.com/videoplayback?itag=247&expire=NEW&clen=$totalSize"

        var oldUrlExpired = false
        val recordedUris = mutableListOf<String>()
        val poTokenProvider: PoTokenProvider = mock()

        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource {
                return FakeGgcHttpDataSource(payload, { oldUrlExpired }, recordedUris)
            }

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory {
                return this
            }
        }
        val rangeFactory = YouTubeRangeDataSourceFactory(
            upstreamFactory = httpFactory,
            poTokenProvider = poTokenProvider,
            initialChunkBytes = preloadSize.toLong(),
        )
        val stableFactory = StableUriDataSourceFactory(rangeFactory)
        val cacheFactory = CacheDataSource.Factory()
            .setCache(simpleCache)
            .setUpstreamDataSourceFactory(stableFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

        try {
            // 1. Preload first 256 KiB using oldUrl (simulating ShortsPreloadController).
            val preloadSpec = DataSpec.Builder()
                .setUri(oldUrl)
                .setPosition(0L)
                .setLength(preloadSize.toLong())
                .setKey(cacheKey)
                .build()
            CacheWriter(cacheFactory.createDataSourceForDownloading(), preloadSpec, null, null).cache()

            assertEquals(1, recordedUris.size)
            assertTrue(recordedUris[0].contains("expire=OLD"))
            assertTrue(recordedUris[0].contains("range=0-${preloadSize - 1}"))

            // Critical assertion: SimpleCache exo_redir MUST remain null (never poisoned with &range=...&expire=OLD).
            val redirectedUri = ContentMetadata.getRedirectedUri(simpleCache.getContentMetadata(cacheKey))
            assertNull("exo_redir must NOT be polluted by rewritten chunk URL", redirectedUri)

            // 2. Simulate Wi-Fi <-> 4G IP switch or 6h URL expiry: oldUrl now returns HTTP 403!
            oldUrlExpired = true
            recordedUris.clear()

            // 3. Playback reads full 320 KiB using freshUrl + same cacheKey.
            val readDataSource = cacheFactory.createDataSource()
            val readSpec = DataSpec.Builder()
                .setUri(freshUrl)
                .setPosition(0L)
                .setLength(totalSize.toLong())
                .setKey(cacheKey)
                .build()
            val actual = ByteArray(totalSize)
            readDataSource.open(readSpec)
            var totalRead = 0
            while (totalRead < totalSize) {
                val n = readDataSource.read(actual, totalRead, totalSize - totalRead)
                if (n == C.RESULT_END_OF_INPUT) break
                totalRead += n
            }
            readDataSource.close()

            // Verify byte-for-byte integrity across cached head (0..256KB) + fresh tail (256KB..320KB).
            assertEquals(totalSize, totalRead)
            assertArrayEquals(payload, actual)

            // Verify 0..256KB came 100% from SimpleCache and ONLY 256KB..320KB hit network with expire=NEW!
            assertEquals(1, recordedUris.size)
            assertTrue("Must use fresh URL on cache miss, got: ${recordedUris[0]}", recordedUris[0].contains("expire=NEW"))
            assertTrue(
                "Must only request uncached tail range=$preloadSize-${totalSize - 1}, got: ${recordedUris[0]}",
                recordedUris[0].contains("range=$preloadSize-${totalSize - 1}"),
            )
        } finally {
            simpleCache.release()
        }
    }

    @Test
    fun `raw YouTubeRangeDataSource without StableUriDataSource poisons exo_redir with expired URL (regression proof)`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_unwrapped_proof")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(10L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )

        val totalSize = 320 * 1024
        val preloadSize = 256 * 1024
        val payload = ByteArray(totalSize) { it.toByte() }
        val cacheKey = "ktuber:/v/short_unwrapped/itag/247"
        val oldUrl = "https://rr2---sn.googlevideo.com/videoplayback?itag=247&expire=OLD&clen=$totalSize"
        val recordedUris = mutableListOf<String>()
        val poTokenProvider: PoTokenProvider = mock()

        val httpFactory = object : HttpDataSource.Factory {
            override fun createDataSource(): HttpDataSource {
                return FakeGgcHttpDataSource(payload, { false }, recordedUris)
            }

            override fun setDefaultRequestProperties(defaultRequestProperties: MutableMap<String, String>): HttpDataSource.Factory {
                return this
            }
        }
        val rawRangeFactory = YouTubeRangeDataSourceFactory(
            upstreamFactory = httpFactory,
            poTokenProvider = poTokenProvider,
            initialChunkBytes = preloadSize.toLong(),
        )
        val rawCacheFactory = CacheDataSource.Factory()
            .setCache(simpleCache)
            .setUpstreamDataSourceFactory(rawRangeFactory)

        try {
            val preloadSpec = DataSpec.Builder()
                .setUri(oldUrl)
                .setPosition(0L)
                .setLength(preloadSize.toLong())
                .setKey(cacheKey)
                .build()
            CacheWriter(rawCacheFactory.createDataSourceForDownloading(), preloadSpec, null, null).cache()

            val poisonedRedir = ContentMetadata.getRedirectedUri(simpleCache.getContentMetadata(cacheKey))
            assertNotNull("Without StableUriDataSource, CacheDataSource persists exo_redir", poisonedRedir)
            assertTrue(poisonedRedir.toString().contains("expire=OLD"))
            assertTrue(poisonedRedir.toString().contains("range=0-${preloadSize - 1}"))
        } finally {
            simpleCache.release()
        }
    }

    @Test
    fun `DefaultTrackSelector picks 2160p VP9 when AV1 stops at 1080p, 2160p AV1 when both have 4K, and handles portrait Shorts`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val bandwidthMeter = DefaultBandwidthMeter.Builder(context).build()
        val startupFactory = StartupAdaptiveTrackSelection.Factory()
        val trackSelector = DefaultTrackSelector(context, startupFactory)
        trackSelector.init({}, bandwidthMeter)

        val videoRendererCaps = object : RendererCapabilities {
            override fun getName(): String = "TestVideoRenderer"
            override fun getTrackType(): Int = C.TRACK_TYPE_VIDEO
            override fun supportsFormat(format: Format): Int {
                return if (MimeTypes.isVideo(format.sampleMimeType)) {
                    RendererCapabilities.create(
                        C.FORMAT_HANDLED,
                        RendererCapabilities.ADAPTIVE_SEAMLESS,
                        RendererCapabilities.TUNNELING_NOT_SUPPORTED,
                        RendererCapabilities.HARDWARE_ACCELERATION_SUPPORTED,
                        RendererCapabilities.DECODER_SUPPORT_PRIMARY,
                    )
                } else {
                    RendererCapabilities.create(C.FORMAT_UNSUPPORTED_TYPE)
                }
            }

            override fun supportsMixedMimeTypeAdaptation(): Int = RendererCapabilities.ADAPTIVE_NOT_SUPPORTED
        }

        fun selectSingleVideoFormat(
            manifest: EngineStreamManifest,
            maxHeight: Int,
            precachedShorts: EngineStreamFormat? = null,
            currentParams: androidx.media3.common.TrackSelectionParameters = trackSelector.parameters,
        ): Format {
            val dash = InMemoryDashBuilder(flagshipSelector).build(
                manifest = manifest,
                preferredQualityHeight = maxHeight,
                profile = flagshipProfile,
            )!!
            val videoGroups = dash.getPeriod(0).adaptationSets
                .filter { it.type == C.TRACK_TYPE_VIDEO }
                .map { set -> TrackGroup(*set.representations.map { it.format }.toTypedArray()) }
            val trackGroupArray = TrackGroupArray(*videoGroups.toTypedArray())

            startupFactory.hint = StartupAdaptiveTrackSelection.Hint(
                preferredStartupFormatId = precachedShorts?.let(InMemoryDashBuilder::buildVideoFormatId),
                enabled = precachedShorts != null,
            )
            val params = KtuberMedia3Engine.buildVideoParametersBuilder(
                currentParams = currentParams,
                manifest = manifest,
                maxHeight = maxHeight,
                startupCandidate = precachedShorts,
                codecSelector = flagshipSelector,
            ).build()
            trackSelector.setParameters(params)

            val result = trackSelector.selectTracks(
                arrayOf(videoRendererCaps),
                trackGroupArray,
                MediaSource.MediaPeriodId(0),
                Timeline.EMPTY,
            )
            val selection = result.selections[0]
            assertNotNull("Expected a video track selection", selection)
            return selection!!.selectedFormat
        }

        // Case 1: Mixed codec ladder — AV1 up to 1080p, VP9 up to 2160p -> user selects 2160p -> MUST pick 2160p VP9!
        val vp9Only4kManifest = makeManifest(
            videos = listOf(
                makeVideoFormat(399, 1920, 1080, "video/mp4", "av01.0.08M.08", 2_000_000),
                makeVideoFormat(248, 1920, 1080, "video/webm", "vp9", 2_500_000),
                makeVideoFormat(313, 3840, 2160, "video/webm", "vp9", 18_000_000),
            ),
        )
        val pickedVp94k = selectSingleVideoFormat(vp9Only4kManifest, maxHeight = 2160)
        assertEquals(2160, pickedVp94k.height)
        assertEquals(MimeTypes.VIDEO_VP9, pickedVp94k.sampleMimeType)

        // Case 2: Both AV1 2160p & VP9 2160p exist -> user selects 2160p -> MUST pick 2160p HW AV1!
        val both4kManifest = vp9Only4kManifest.copy(
            videoStreams = vp9Only4kManifest.videoStreams +
                makeVideoFormat(401, 3840, 2160, "video/mp4", "av01.0.12M.08", 12_000_000),
        )
        val pickedAv14k = selectSingleVideoFormat(both4kManifest, maxHeight = 2160)
        assertEquals(2160, pickedAv14k.height)
        assertEquals(MimeTypes.VIDEO_AV1, pickedAv14k.sampleMimeType)

        // Case 3: Portrait 9:16 Shorts (1080x1920, 720x1280, 480x854, 360x640)
        val short720 = makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_500_000)
        val portraitManifest = makeManifest(
            videos = listOf(
                makeVideoFormat(243, 360, 640, "video/webm", "vp9", 400_000),
                makeVideoFormat(244, 480, 854, "video/webm", "vp9", 800_000),
                short720,
                makeVideoFormat(248, 1080, 1920, "video/webm", "vp9", 3_000_000),
            ),
        )
        // Selecting 1080p on vertical video MUST pick 1080x1920 (NOT drop to 480x854!).
        val pickedPortrait1080 = selectSingleVideoFormat(portraitManifest, maxHeight = 1080)
        assertEquals(1080, pickedPortrait1080.width)
        assertEquals(1920, pickedPortrait1080.height)

        // Precached Shorts Auto mode starts at 720x1280 without locking the adaptive group.
        val pickedPrecachedShort = selectSingleVideoFormat(
            manifest = portraitManifest,
            maxHeight = 0,
            precachedShorts = short720,
        )
        assertEquals(720, pickedPrecachedShort.width)
        assertEquals(1280, pickedPrecachedShort.height)

        // An explicit 480p selection still picks 480x854.
        val pickedDowngraded480 = selectSingleVideoFormat(
            manifest = portraitManifest,
            maxHeight = 480,
            precachedShorts = null,
            currentParams = trackSelector.parameters,
        )
        assertEquals(480, pickedDowngraded480.width)
        assertEquals(854, pickedDowngraded480.height)

        trackSelector.release()
        org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
    }

    @Test
    fun `ShortsPreloadController selects 720x1280 vertical Short instead of 360x640 and detects cached head bytes`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cacheDir = tempFolder.newFolder("cache_shorts_selector")
        val simpleCache = SimpleCache(
            cacheDir,
            LeastRecentlyUsedCacheEvictor(10L * 1024L * 1024L),
            StandaloneDatabaseProvider(context),
        )

        try {
            val controller = ShortsPreloadController(
                extractor = mock<InnerTubeExtractor>(),
                httpEngine = mock<UnifiedHttpEngine>(),
                poTokenProvider = mock<PoTokenProvider>(),
                simpleCache = simpleCache,
                codecSelector = flagshipSelector,
            )

            val short360 = makeVideoFormat(243, 360, 640, "video/webm", "vp9", 400_000)
            val short480 = makeVideoFormat(244, 480, 854, "video/webm", "vp9", 800_000)
            val short720 = makeVideoFormat(247, 720, 1280, "video/webm", "vp9", 1_500_000)
            val short1080 = makeVideoFormat(248, 1080, 1920, "video/webm", "vp9", 3_000_000)

            val viAuto = makeAudioFormat(140, "vi.3", "vi", isAutoDubbed = true)
            val viHuman = makeAudioFormat(140, "vi.4", "vi", isAutoDubbed = false)
            val enDefault = makeAudioFormat(140, "en.4", "en", isDefault = true)

            val manifest = makeManifest(
                videoId = "vertShort01",
                videos = listOf(short360, short480, short720, short1080),
                audios = listOf(enDefault, viAuto, viHuman),
            )

            // MUST pick 720x1280 (itag 247), NOT 360x640 (itag 243)!
            assertEquals(247, controller.selectPreferredShortsVideo(manifest)?.itag)
            // MUST prefer original/human Vietnamese (vi.4) over auto-dubbed (vi.3).
            assertEquals("vi.4", controller.selectPreferredShortsAudio(manifest, preferVietnameseAudio = true)?.audioTrack?.id)
            // Before caching, findPrecachedVideoStream returns null.
            assertNull(controller.findPrecachedVideoStream(manifest))

            fun cacheHead(videoId: String, bytes: Int) {
                val cacheDs = CacheDataSource.Factory()
                    .setCache(simpleCache)
                    .setUpstreamDataSourceFactory { androidx.media3.datasource.ByteArrayDataSource(ByteArray(bytes)) }
                    .createDataSourceForDownloading()
                CacheWriter(
                    cacheDs,
                    DataSpec.Builder()
                        .setUri(short720.url)
                        .setLength(bytes.toLong())
                        .setKey(InMemoryDashBuilder.buildCacheKey(videoId, short720))
                        .build(),
                    null,
                    null,
                ).cache()
            }
            val headerBytes = (short720.indexRange!!.end + 1).toInt()
            cacheHead(manifest.videoId, headerBytes)
            assertNull("A cached index is not a cached media head", controller.findPrecachedVideoStream(manifest))
            val mediaBytes = 281_250 // 1.5 Mbps for 1.5 seconds
            cacheHead(manifest.videoId, headerBytes + mediaBytes - 1)
            assertNull(controller.findPrecachedVideoStream(manifest))
            cacheHead(manifest.videoId, headerBytes + mediaBytes)
            assertEquals(247, controller.findPrecachedVideoStream(manifest)?.itag)

            val smallLength = headerBytes + 300
            val smallStream = short720.copy(contentLength = smallLength.toLong())
            cacheHead("shortFixture", smallLength - 1)
            assertFalse(ShortsPreloadController.hasCachedHeadBytes(simpleCache, "shortFixture", smallStream))
            cacheHead("shortFixture", smallLength)
            assertTrue(ShortsPreloadController.hasCachedHeadBytes(simpleCache, "shortFixture", smallStream))
            controller.release()
        } finally {
            simpleCache.release()
        }
    }

    private fun makeVideoFormat(
        itag: Int,
        width: Int,
        height: Int,
        mimeType: String,
        codecs: String,
        bitrate: Int,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag",
        mimeType = mimeType,
        codecs = codecs,
        width = width,
        height = height,
        fps = 30,
        qualityLabel = "${minOf(width, height)}p",
        bitrate = bitrate,
        averageBitrate = bitrate,
        contentLength = 10_000_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 739),
        indexRange = ByteRange(740, 1499),
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun makeAudioFormat(
        itag: Int,
        trackId: String,
        lang: String,
        isDefault: Boolean = false,
        isAutoDubbed: Boolean = false,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr2---sn.googlevideo.com/videoplayback?itag=$itag&xtags=$trackId",
        mimeType = "audio/mp4",
        codecs = "mp4a.40.2",
        width = null,
        height = null,
        fps = null,
        qualityLabel = null,
        bitrate = 131_000,
        averageBitrate = 128_000,
        contentLength = 1_500_000L,
        approxDurationMs = 60_000L,
        initRange = ByteRange(0, 631),
        indexRange = ByteRange(632, 1199),
        audioTrack = EngineAudioTrack(
            id = trackId,
            displayName = lang,
            languageCode = lang,
            isDefault = isDefault,
            isAutoDubbed = isAutoDubbed,
        ),
        isVideo = false,
        isAudio = true,
        isProgressive = false,
    )

    private fun makeManifest(
        videoId: String = "testVid",
        videos: List<EngineStreamFormat>,
        audios: List<EngineStreamFormat> = emptyList(),
    ) = EngineStreamManifest(
        videoId = videoId,
        title = "Test",
        durationMs = 60_000L,
        isLive = false,
        clientUsed = "ANDROID_20_10_38",
        userAgent = "com.google.android.youtube/20.10.38",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = null,
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = 1_000L,
        expiresAtMs = 21_600_000L,
        extractLatencyMs = 50L,
        protocol = "h3",
    )
}
