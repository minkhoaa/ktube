package com.ktuber.mediaengine.sabr

import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.ParserException
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.trackselection.FixedTrackSelection
import androidx.media3.exoplayer.upstream.DefaultAllocator
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineAudioTrack
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.sabr.cache.CachedSabrSegment
import com.ktuber.mediaengine.sabr.cache.SabrPrefetcher
import com.ktuber.mediaengine.sabr.cache.SabrSegmentCache
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
import com.ktuber.mediaengine.sabr.media3.SabrMediaPeriod
import com.ktuber.mediaengine.sabr.media3.SabrMediaSource
import com.ktuber.mediaengine.sabr.media3.SabrTrackDemuxer
import com.ktuber.mediaengine.sabr.session.SabrFatalErrorException
import com.ktuber.mediaengine.sabr.session.SabrSegmentSink
import com.ktuber.mediaengine.sabr.session.SabrSessionCallbacks
import com.ktuber.mediaengine.sabr.session.SabrSessionCoordinator
import com.ktuber.mediaengine.sabr.session.SabrSoftBlockedException
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import com.ktuber.mediaengine.sabr.wire.SabrMediaHeader
import com.ktuber.mediaengine.sabr.wire.SabrProtoCodec
import com.ktuber.mediaengine.sabr.wire.SabrTimeRange
import com.ktuber.mediaengine.sabr.wire.StreamProtectionStatus
import com.ktuber.mediaengine.sabr.wire.UmpPartId
import com.ktuber.mediaengine.sabr.wire.UmpPartListener
import com.ktuber.mediaengine.sabr.wire.UmpStreamParser
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.NavigableSet
import java.util.TreeSet
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.GZIPOutputStream
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.verify
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class Group4SabrBlockersTest {

    private val noopSink = object : SabrSegmentSink {
        override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
        override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
    }

    private fun videoFormat(
        itag: Int,
        mimeType: String = "video/webm",
        codecs: String = "vp9",
        height: Int = 720,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr1.googlevideo.com/v$itag",
        mimeType = mimeType,
        codecs = codecs,
        width = height * 16 / 9,
        height = height,
        fps = 30,
        qualityLabel = "${height}p",
        bitrate = 1_500_000,
        averageBitrate = null,
        contentLength = null,
        approxDurationMs = null,
        initRange = null,
        indexRange = null,
        audioTrack = null,
        isVideo = true,
        isAudio = false,
        isProgressive = false,
    )

    private fun audioFormat(
        itag: Int,
        id: String = "a$itag",
        lang: String = "en",
        isDefault: Boolean = false,
    ) = EngineStreamFormat(
        itag = itag,
        url = "https://rr1.googlevideo.com/a$itag",
        mimeType = "audio/webm",
        codecs = "opus",
        width = null,
        height = null,
        fps = null,
        qualityLabel = null,
        bitrate = 128_000,
        averageBitrate = null,
        contentLength = null,
        approxDurationMs = null,
        initRange = null,
        indexRange = null,
        audioTrack = EngineAudioTrack(
            id = id,
            displayName = lang,
            languageCode = lang,
            isDefault = isDefault,
        ),
        isVideo = false,
        isAudio = true,
        isProgressive = false,
        audioChannels = 2,
    )

    private fun manifest(
        videoId: String = "vid-g4",
        videos: List<EngineStreamFormat> = listOf(videoFormat(248)),
        audios: List<EngineStreamFormat> = listOf(audioFormat(251, isDefault = true)),
        url: String? = "https://rr1.googlevideo.com/videoplayback?sabr=1",
    ) = EngineStreamManifest(
        videoId = videoId,
        title = "Group 4 Test",
        durationMs = 120_000L,
        isLive = false,
        clientUsed = "VISIONOS_1_02",
        userAgent = "UA",
        hlsManifestUrl = null,
        dashManifestUrl = null,
        serverAbrStreamingUrl = url,
        videoStreams = videos,
        audioStreams = audios,
        progressiveStreams = emptyList(),
        captionTracks = emptyList(),
        fetchedAtMs = 0L,
        expiresAtMs = 9_999_999_999_999L,
        extractLatencyMs = 10L,
        protocol = "h3",
        visitorDataUsed = "vis-g4",
        broadcastLifecycle = BroadcastLifecycle.VOD,
        videoPlaybackUstreamerConfig = "CgIIAQ==",
    )

    private fun ump(type: Int, payload: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(UmpStreamParser.encodeVarInt(type.toLong()))
        out.write(UmpStreamParser.encodeVarInt(payload.size.toLong()))
        out.write(payload)
        return out.toByteArray()
    }

    private fun mediaSegmentUmp(
        headerId: Int,
        videoId: String,
        itag: Int,
        segmentNum: Int,
        payload: ByteArray,
        isInit: Boolean = false,
        compression: Int = SabrMediaHeader.COMPRESSION_NONE,
    ): ByteArray {
        val hw = SabrProtoCodec.ProtoWriter().apply {
            writeVarintField(1, headerId.toLong())
            writeString(2, videoId)
            writeVarintField(3, itag.toLong())
            writeVarintField(7, compression.toLong())
            writeBool(8, isInit)
            writeVarintField(9, segmentNum.toLong())
            writeMessage(15, SabrProtoCodec.encodeTimeRange(SabrTimeRange(segmentNum * 5_000L, 5_000L, 1_000)))
        }.toByteArray()
        val idBytes = UmpStreamParser.encodeVarInt(headerId.toLong())
        return ump(UmpPartId.MEDIA_HEADER, hw) +
            ump(UmpPartId.MEDIA, idBytes + payload) +
            ump(UmpPartId.MEDIA_END, idBytes)
    }

    @Test
    fun netB2_demuxerRethrowsParserExceptionOnCorruptWebmEbml() {
        val allocator = DefaultAllocator(true, 16 * 1024)
        val demuxer = SabrTrackDemuxer(allocator, C.TRACK_TYPE_VIDEO)
        try {
            val corruptEbml = byteArrayOf(
                0x1A, 0x45, 0xDF.toByte(), 0xA3.toByte(),
                0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10,
                0x42, 0x82.toByte(), 0x84.toByte(),
                'b'.code.toByte(), 'a'.code.toByte(), 'd'.code.toByte(), '!'.code.toByte(),
                0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            )
            assertFailsWith<ParserException> {
                demuxer.beginNewEpoch(SabrFormatId(itag = 248), MimeTypes.VIDEO_WEBM, corruptEbml)
            }
        } finally {
            demuxer.release()
        }
    }

    @Test
    fun netB3_attestationPendingZeroByteResponsesAreBounded() {
        val spsPending = SabrProtoCodec.ProtoWriter().apply {
            writeVarintField(1, StreamProtectionStatus.STATUS_ATTESTATION_PENDING.toLong())
        }.toByteArray()
        val frame = ump(UmpPartId.STREAM_PROTECTION_STATUS, spsPending)

        var mwebMintAttempts = 0
        val mwebCoord = SabrSessionCoordinator(
            initialManifest = manifest(),
            clientProfile = ClientConfigStore.DEFAULT_MWEB,
            segmentCache = SabrSegmentCache("vid-g4-mweb"),
            callbacks = object : SabrSessionCallbacks {
                override fun onMintPoToken(visitorData: String?): ByteArray {
                    mwebMintAttempts++
                    return byteArrayOf(1, 2, 3, 4)
                }
            },
        )
        repeat(SabrSessionCoordinator.MAX_CONSECUTIVE_ATTESTATION_PENDING - 1) {
            mwebCoord.processUmpResponse(frame, noopSink)
        }
        assertFailsWith<SabrSoftBlockedException> {
            mwebCoord.processUmpResponse(frame, noopSink)
        }
        assertTrue(mwebMintAttempts >= 1)

        var visionMintAttempts = 0
        val visionCoord = SabrSessionCoordinator(
            initialManifest = manifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("vid-g4-vision"),
            callbacks = object : SabrSessionCallbacks {
                override fun onMintPoToken(visitorData: String?): ByteArray {
                    visionMintAttempts++
                    return byteArrayOf(1, 2, 3, 4)
                }
            },
        )
        repeat(SabrSessionCoordinator.MAX_CONSECUTIVE_ATTESTATION_PENDING - 1) {
            visionCoord.processUmpResponse(frame, noopSink)
        }
        assertFailsWith<SabrSoftBlockedException> {
            visionCoord.processUmpResponse(frame, noopSink)
        }
        assertEquals(0, visionMintAttempts)
    }

    @Test
    fun netB4_postStreamInvokesOnCallCreatedBeforeExecuteAndSupportsAbort() {
        val server = MockWebServer()
        server.enqueue(MockResponse().setBody("ok").setBodyDelay(5, TimeUnit.SECONDS))
        server.start()
        val engine = UnifiedHttpEngine(ApplicationProvider.getApplicationContext())
        val callbackInvoked = AtomicBoolean(false)
        var capturedAbort: (() -> Unit)? = null
        try {
            val thread = Thread {
                runCatching {
                    engine.postStream(
                        url = server.url("/sabr").toString(),
                        headers = mapOf("Content-Type" to "application/x-protobuf"),
                        bodyBytes = byteArrayOf(1, 2, 3),
                        onCallCreated = { abort ->
                            capturedAbort = abort
                            callbackInvoked.set(true)
                        },
                    ) { statusCode, input, _ ->
                        statusCode to input.readBytes()
                    }
                }
            }
            thread.start()
            val deadline = System.currentTimeMillis() + 3_000L
            while (!callbackInvoked.get() && System.currentTimeMillis() < deadline) {
                Thread.sleep(10L)
            }
            assertTrue(callbackInvoked.get(), "onCallCreated must be invoked before execute blocks")
            assertNotNull(capturedAbort)
            capturedAbort?.invoke()
            thread.join(3_000L)
            assertFalse(thread.isAlive, "Aborted postStream call should terminate promptly")
        } finally {
            engine.close()
            server.shutdown()
        }
    }

    @Test
    fun netB5a_selectTracksDropsPrevVideoCacheNotNextVideo() {
        val vp9 = videoFormat(248, mimeType = "video/webm", codecs = "vp9", height = 1080)
        val vp9Low = videoFormat(243, mimeType = "video/webm", codecs = "vp9", height = 360)
        val audio = audioFormat(251, isDefault = true)
        val cache = SabrSegmentCache("vid-g4")
        val coord = SabrSessionCoordinator(
            initialManifest = manifest(videos = listOf(vp9, vp9Low), audios = listOf(audio)),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = cache,
        )
        val prevId = SabrSessionCoordinator.toFormatId(vp9)
        val nextId = SabrSessionCoordinator.toFormatId(vp9Low)
        cache.putSegment(CachedSabrSegment(prevId, 1, 0L, 5_000L, null, ByteArray(16) { 1 }))
        cache.putSegment(CachedSabrSegment(prevId, 2, 5_000L, 5_000L, null, ByteArray(16) { 2 }))
        cache.putSegment(CachedSabrSegment(nextId, 1, 0L, 5_000L, null, ByteArray(16) { 3 }))
        cache.putSegment(CachedSabrSegment(nextId, 2, 5_000L, 5_000L, null, ByteArray(16) { 4 }))

        val allocator = DefaultAllocator(true, 16 * 1024)
        val period = SabrMediaPeriod(
            manifest = manifest(videos = listOf(vp9, vp9Low), audios = listOf(audio)),
            coordinator = coord,
            transport = SabrHttpPostTransport { _, _, _ -> ByteArray(0) },
            allocator = allocator,
            videoFormats = listOf(vp9, vp9Low),
            audioFormats = listOf(audio),
        )
        try {
            val videoGroup = period.trackGroups.get(0)
            val audioGroup = period.trackGroups.get(1)
            val selections = arrayOf(
                FixedTrackSelection(videoGroup, 1),
                FixedTrackSelection(audioGroup, 0),
            )
            val streams = arrayOfNulls<androidx.media3.exoplayer.source.SampleStream>(2)
            val resets = BooleanArray(2)
            period.selectTracks(selections, BooleanArray(2), streams, resets, 0L)

            assertNull(cache.getSegment(prevId, 1))
            assertNull(cache.getSegment(prevId, 2))
            assertNotNull(cache.getSegment(nextId, 1))
            assertNotNull(cache.getSegment(nextId, 2))
        } finally {
            period.release()
        }
    }

    @Test
    fun netB5b_asymmetricTrackEofDoesNotPinBufferedPosition() {
        val video = videoFormat(248)
        val audio = audioFormat(251, isDefault = true)
        val cache = SabrSegmentCache("vid-g4")
        val coord = SabrSessionCoordinator(
            initialManifest = manifest(videos = listOf(video), audios = listOf(audio)),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = cache,
        )
        val allocator = DefaultAllocator(true, 16 * 1024)
        val period = SabrMediaPeriod(
            manifest = manifest(videos = listOf(video), audios = listOf(audio)),
            coordinator = coord,
            transport = SabrHttpPostTransport { _, _, _ -> ByteArray(0) },
            allocator = allocator,
            videoFormats = listOf(video),
            audioFormats = listOf(audio),
        )
        try {
            val fmt248 = SabrProtoCodec.encodeFormatId(SabrFormatId(itag = 248))
            val eotVideo = SabrProtoCodec.ProtoWriter().apply { writeMessage(1, fmt248) }.toByteArray()
            coord.processUmpResponse(ump(UmpPartId.END_OF_TRACK, eotVideo), noopSink)

            assertTrue(coord.videoEndOfTrackReached)
            assertFalse(coord.audioEndOfTrackReached)
            assertNotEquals(C.TIME_END_OF_SOURCE, period.bufferedPositionUs)

            val fmt251 = SabrProtoCodec.encodeFormatId(SabrFormatId(itag = 251))
            val eotAudio = SabrProtoCodec.ProtoWriter().apply { writeMessage(1, fmt251) }.toByteArray()
            coord.processUmpResponse(ump(UmpPartId.END_OF_TRACK, eotAudio), noopSink)
            assertEquals(C.TIME_END_OF_SOURCE, period.bufferedPositionUs)
        } finally {
            period.release()
        }
    }

    @Test
    fun netB5c_createPeriodResetsCoordinatorForReplay() {
        val video = videoFormat(248)
        val audio = audioFormat(251, isDefault = true)
        val m = manifest(videos = listOf(video), audios = listOf(audio))
        val coord = SabrSessionCoordinator(
            initialManifest = m,
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("vid-g4"),
        )
        coord.buildRequestBytes(playerTimeMs = 45_000L, selectedVideo = video, selectedAudio = audio)
        val fmt248 = SabrProtoCodec.encodeFormatId(SabrFormatId(itag = 248))
        val policyAndEot = ump(
            UmpPartId.NEXT_REQUEST_POLICY,
            SabrProtoCodec.ProtoWriter().apply { writeVarintField(4, 5_000L) }.toByteArray(),
        ) + ump(
            UmpPartId.END_OF_TRACK,
            SabrProtoCodec.ProtoWriter().apply { writeMessage(1, fmt248) }.toByteArray(),
        )
        coord.processUmpResponse(policyAndEot, noopSink)
        assertTrue(coord.videoEndOfTrackReached)
        assertEquals(45_000L, coord.lastPlayerTimeMs)

        val source = SabrMediaSource(
            manifest = m,
            coordinator = coord,
            transport = SabrHttpPostTransport { _, _, _ -> ByteArray(0) },
            videoFormats = listOf(video),
            audioFormats = listOf(audio),
        )
        val period = source.createPeriod(
            MediaSource.MediaPeriodId("vid-g4", 1L),
            DefaultAllocator(true, 16 * 1024),
            0L,
        )
        try {
            assertFalse(coord.videoEndOfTrackReached)
            assertFalse(coord.audioEndOfTrackReached)
            assertEquals(0L, coord.lastPlayerTimeMs)
            assertEquals(0L, coord.remainingBackoffMs())
        } finally {
            source.releasePeriod(period)
        }
    }

    @Test
    fun netB5d_trackGroupsSeparateVideoCodecsAndMarkDefaultAudio() {
        val vp9 = videoFormat(248, mimeType = "video/webm", codecs = "vp9", height = 1080)
        val av1 = videoFormat(399, mimeType = "video/mp4", codecs = "av01.0.08M.08", height = 1080)
        val audioAlt = audioFormat(251, id = "es", lang = "es", isDefault = false)
        val audioDefault = audioFormat(251, id = "en", lang = "en", isDefault = true)
        val m = manifest(videos = listOf(vp9, av1), audios = listOf(audioAlt, audioDefault))
        val coord = SabrSessionCoordinator(
            initialManifest = m,
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("vid-g4"),
        )
        val period = SabrMediaPeriod(
            manifest = m,
            coordinator = coord,
            transport = SabrHttpPostTransport { _, _, _ -> ByteArray(0) },
            allocator = DefaultAllocator(true, 16 * 1024),
            videoFormats = listOf(vp9, av1),
            audioFormats = listOf(audioAlt, audioDefault),
        )
        try {
            assertEquals(3, period.trackGroups.length)
            val audioGroup = period.trackGroups.get(2)
            assertEquals(0, audioGroup.getFormat(0).selectionFlags and C.SELECTION_FLAG_DEFAULT)
            assertEquals(
                C.SELECTION_FLAG_DEFAULT,
                audioGroup.getFormat(1).selectionFlags and C.SELECTION_FLAG_DEFAULT,
            )
        } finally {
            period.release()
        }
    }

    @Test
    fun netB7_writeToDiskReleasesHoleSpanOnFailureAndSkipsReleaseWhenCached() {
        val simpleCache = mock<SimpleCache>()
        val holeSpan = CacheSpan("sabr:vid-b7:248:0:init", 0L, 3L, 0L, null)
        assertFalse(holeSpan.isCached)
        whenever(simpleCache.startReadWriteNonBlocking(any(), any(), any())).thenReturn(holeSpan)
        whenever(simpleCache.startFile(any(), any(), any())).thenThrow(RuntimeException("disk full"))

        val cache = SabrSegmentCache(videoId = "vid-b7", diskCache = simpleCache)
        cache.putInitSegment(SabrFormatId(itag = 248), byteArrayOf(1, 2, 3))
        verify(simpleCache).releaseHoleSpan(holeSpan)

        val cachedCache = mock<SimpleCache>()
        val tmpFile = java.nio.file.Files.createTempFile("sabr-b7", ".bin").toFile()
        try {
            tmpFile.writeBytes(byteArrayOf(4, 5, 6))
            val cachedSpan = CacheSpan("sabr:vid-b7b:248:0:init", 0L, 3L, 0L, tmpFile)
            assertTrue(cachedSpan.isCached)
            whenever(cachedCache.startReadWriteNonBlocking(any(), any(), any())).thenReturn(cachedSpan)
            val cache2 = SabrSegmentCache(videoId = "vid-b7b", diskCache = cachedCache)
            cache2.putInitSegment(SabrFormatId(itag = 248), byteArrayOf(4, 5, 6))
            verify(cachedCache, never()).releaseHoleSpan(cachedSpan)
        } finally {
            tmpFile.delete()
        }
    }

    @Test
    fun netL6_restoreFromDiskCapsPreloadedMediaBytesAt2MiB() {
        val tmpDir = java.nio.file.Files.createTempDirectory("sabr-restore-test").toFile()
        try {
            val fmt = SabrFormatId(itag = 248)
            val writerCache = SabrSegmentCache(videoId = "vid-l6")
            val simpleCache = mock<SimpleCache>()
            val keySet = LinkedHashSet<String>()
            val spanMap = HashMap<String, CacheSpan>()
            val initKey = writerCache.initKey(fmt)
            val initFile = File(tmpDir, "init.bin").apply { writeBytes(ByteArray(32) { 7 }) }
            val initSpan = CacheSpan(initKey, 0L, initFile.length(), 0L, initFile)
            keySet.add(initKey)
            spanMap[initKey] = initSpan

            val payloadSize = 1024 * 1024
            for (segNum in 1..4) {
                val segKey = writerCache.segmentKey(fmt, segNum)
                val segFile = File(tmpDir, "seg_$segNum.bin")
                val buf = java.nio.ByteBuffer.allocate(20 + payloadSize)
                buf.putInt(0x53423031)
                buf.putLong((segNum - 1) * 5_000L)
                buf.putLong(5_000L)
                buf.put(ByteArray(payloadSize) { segNum.toByte() })
                segFile.writeBytes(buf.array())
                val segSpan = CacheSpan(segKey, 0L, segFile.length(), 0L, segFile)
                keySet.add(segKey)
                spanMap[segKey] = segSpan
            }

            whenever(simpleCache.keys).thenReturn(keySet)
            whenever(simpleCache.getCachedSpans(any())).thenAnswer { inv ->
                val k = inv.arguments[0] as String
                val set: NavigableSet<CacheSpan> = TreeSet { a, b -> a.position.compareTo(b.position) }
                spanMap[k]?.let { set.add(it) }
                set
            }
            whenever(simpleCache.startReadWriteNonBlocking(any(), any(), any())).thenAnswer { inv ->
                spanMap[inv.arguments[0] as String]
            }

            val readerCache = SabrSegmentCache(videoId = "vid-l6", diskCache = simpleCache)
            val restored = readerCache.restoreFromDisk(listOf(fmt))
            assertEquals(3, restored)
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun netB9_staleSeekEpochIgnoresEndOfTrackAndBackoffPolicy() {
        val coord = SabrSessionCoordinator(
            initialManifest = manifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("vid-g4"),
        )
        val staleEpoch = coord.currentSeekEpoch()
        coord.clearBackoffForSeekOrSwitch()

        val payload = ump(
            UmpPartId.NEXT_REQUEST_POLICY,
            SabrProtoCodec.ProtoWriter().apply { writeVarintField(4, 15_000L) }.toByteArray(),
        ) + ump(UmpPartId.END_OF_TRACK, ByteArray(0))

        coord.processUmpResponse(payload, noopSink, requestEpoch = staleEpoch)
        assertFalse(coord.videoEndOfTrackReached)
        assertFalse(coord.audioEndOfTrackReached)
        assertEquals(0L, coord.remainingBackoffMs())
    }

    @Test
    fun netB10_applyReloadedManifestThrowsWhenUrlMissing() {
        val coord = SabrSessionCoordinator(
            initialManifest = manifest(url = "https://rr1.googlevideo.com/vp?sabr=1"),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("vid-g4"),
        )
        val blankReload = manifest(url = "   ")
        assertFailsWith<SabrFatalErrorException> {
            coord.applyReloadedManifest(blankReload)
        }
        assertEquals("https://rr1.googlevideo.com/vp?sabr=1", coord.currentStreamingUrl)
    }

    @Test
    fun netB11_umpParserRejectsOversizedNonStreamingPart() {
        val parser = UmpStreamParser(
            listener = object : UmpPartListener {
                override fun onPart(partType: Int, data: ByteArray, offset: Int, length: Int) = Unit
            },
        )
        val header = UmpStreamParser.encodeVarInt(UmpPartId.MEDIA_HEADER.toLong()) +
            UmpStreamParser.encodeVarInt((UmpStreamParser.MAX_BUFFERED_PART_BYTES + 1).toLong())
        assertFailsWith<IOException> {
            parser.feed(header)
        }
    }

    @Test
    fun netB11_gzipDecompressionBombThrowsIOException() {
        val coord = SabrSessionCoordinator(
            initialManifest = manifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = SabrSegmentCache("vid-g4"),
        )
        val bombBytes = ByteArrayOutputStream().use { bos ->
            GZIPOutputStream(bos).use { gz ->
                val chunk = ByteArray(64 * 1024)
                var written = 0L
                val target = SabrSessionCoordinator.MAX_DECOMPRESSED_SEGMENT_BYTES + 64 * 1024
                while (written < target) {
                    gz.write(chunk)
                    written += chunk.size
                }
            }
            bos.toByteArray()
        }
        val frame = mediaSegmentUmp(
            headerId = 1,
            videoId = "vid-g4",
            itag = 248,
            segmentNum = 1,
            payload = bombBytes,
            isInit = false,
            compression = SabrMediaHeader.COMPRESSION_GZIP,
        )
        assertFailsWith<IOException> {
            coord.processUmpResponse(frame, noopSink)
        }
    }

    @Test
    fun netB12_prefetchReportsFailureWhenMediaBytesReceivedButZeroCachedSegments() {
        val video = videoFormat(248)
        val audio = audioFormat(251, isDefault = true)
        val cache = SabrSegmentCache("vid-g4")
        val hw = SabrProtoCodec.ProtoWriter().apply {
            writeVarintField(1, 1L)
            writeString(2, "vid-g4")
            writeVarintField(3, 248L)
            writeVarintField(9, 1L)
        }.toByteArray()
        val idBytes = UmpStreamParser.encodeVarInt(1L)
        val truncated = ump(UmpPartId.MEDIA_HEADER, hw) + ump(UmpPartId.MEDIA, idBytes + ByteArray(64) { 9 })

        val res = SabrPrefetcher.prefetchInitialSegments(
            manifest = manifest(videos = listOf(video), audios = listOf(audio)),
            clientConfigStore = ClientConfigStore(),
            segmentCache = cache,
            transport = SabrHttpPostTransport { _, _, _ -> truncated },
            selectedVideo = video,
            selectedAudio = audio,
        )
        assertFalse(res.succeeded)
        assertEquals(0, res.cachedSegments)
    }

    @Test
    fun netB16_stripsExistingRnQueryParamAndReEmitsEvictedInit() {
        assertEquals(
            "https://rr2.googlevideo.com/vp?expire=999&sabr=1",
            SabrSessionCoordinator.stripRnQueryParam("https://rr2.googlevideo.com/vp?rn=4&expire=999&sabr=1"),
        )
        assertEquals(
            "https://rr2.googlevideo.com/vp?sabr=1",
            SabrSessionCoordinator.stripRnQueryParam("https://rr2.googlevideo.com/vp?sabr=1&rn=12"),
        )

        val cache = SabrSegmentCache("vid-g4")
        val coord = SabrSessionCoordinator(
            initialManifest = manifest(),
            clientProfile = ClientConfigStore.DEFAULT_VISIONOS,
            segmentCache = cache,
        )
        var initCount = 0
        val sink = object : SabrSegmentSink {
            override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                initCount++
            }
            override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
        }
        val initBytes = byteArrayOf(0, 0, 0, 24, 'f'.code.toByte(), 't'.code.toByte(), 'y'.code.toByte(), 'p'.code.toByte())
        val frame = mediaSegmentUmp(1, "vid-g4", 248, 0, initBytes, isInit = true)
        coord.processUmpResponse(frame, sink)
        assertEquals(1, initCount)

        cache.clear()
        coord.processUmpResponse(frame, sink)
        assertEquals(2, initCount)
    }

    @Test
    fun netB17_streamSourceResolverMarksSabrCandidateChangedWhenVideoMimeExcluded() {
        val vp9 = videoFormat(248, mimeType = "video/webm", codecs = "vp9")
        val avc = videoFormat(137, mimeType = "video/mp4", codecs = "avc1.640028")
        val audio = audioFormat(251, isDefault = true)
        val m = manifest(videos = listOf(vp9, avc), audios = listOf(audio))
        val sabrProvider = SabrStreamSourceProvider(
            enabled = true,
            sabrMediaSourceFactory = SabrMediaSourceFactory { _, _, _ -> mock() },
        )
        val resolver = StreamSourceResolver(listOf(sabrProvider))
        val dsFactory = mock<DataSource.Factory>()

        val full = resolver.resolve(m, dsFactory)
        val filtered = resolver.resolve(
            manifest = m,
            dataSourceFactory = dsFactory,
            excludedVideoMimes = setOf(MimeTypes.VIDEO_VP9),
        )
        assertNotNull(full)
        assertNotNull(filtered)
        assertNotEquals(full.candidateId, filtered.candidateId)
        assertTrue(filtered.candidateId.contains(":without="))
    }
}
