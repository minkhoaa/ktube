package com.ktuber.mediaengine.sabr.media3

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.TrackGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.decoder.DecoderInputBuffer
import androidx.media3.exoplayer.FormatHolder
import androidx.media3.exoplayer.LoadingInfo
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.SampleStream
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.Allocator
import androidx.media3.exoplayer.upstream.Loader
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.sabr.session.SabrSegmentSink
import com.ktuber.mediaengine.sabr.session.SabrSessionCoordinator
import com.ktuber.mediaengine.sabr.wire.FormatInitializationMetadata
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import com.ktuber.mediaengine.sabr.wire.SabrMediaHeader
import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

fun interface SabrHttpPostTransport {
    @Throws(IOException::class)
    fun post(
        url: String,
        body: ByteArray,
        shouldCancel: () -> Boolean,
    ): ByteArray

    @Throws(IOException::class)
    fun <T> postStream(
        url: String,
        body: ByteArray,
        shouldCancel: () -> Boolean,
        onAbortHandle: (() -> Unit) -> Unit = {},
        onStream: (InputStream) -> T,
    ): T {
        val bytes = post(url, body, shouldCancel)
        return onStream(ByteArrayInputStream(bytes))
    }
}

@OptIn(UnstableApi::class)
class SabrMediaPeriod(
    private val manifest: EngineStreamManifest,
    private val coordinator: SabrSessionCoordinator,
    private val transport: SabrHttpPostTransport,
    allocator: Allocator,
    private val videoFormats: List<EngineStreamFormat>,
    private val audioFormats: List<EngineStreamFormat>,
    private val maxBufferedAheadUs: Long = DEFAULT_MAX_BUFFERED_AHEAD_US,
    private val onFatalError: ((IOException) -> Unit)? = null,
) : MediaPeriod, Loader.Callback<SabrMediaPeriod.SabrFetchLoadable>, Loader.ReleaseCallback {

    private val loader = Loader("SabrMediaPeriod:${manifest.videoId}")
    private val videoDemuxer = SabrTrackDemuxer(allocator, C.TRACK_TYPE_VIDEO)
    private val audioDemuxer = SabrTrackDemuxer(allocator, C.TRACK_TYPE_AUDIO)
    private val seekGeneration = AtomicInteger(0)

    private val videoFormatsByItag: Map<Int, EngineStreamFormat> =
        (manifest.videoStreams + videoFormats).associateBy { it.itag }
    private val audioFormatsByItag: Map<Int, EngineStreamFormat> =
        (manifest.audioStreams + audioFormats).associateBy { it.itag }
    private val mimeByFormatKey = ConcurrentHashMap<String, String>()
    private val fedSegmentsByFormat = ConcurrentHashMap<String, MutableSet<Int>>()

    private val trackGroupLayout: TrackGroupLayout = buildTrackGroupLayout(videoFormats, audioFormats)
    private val trackGroups: TrackGroupArray = trackGroupLayout.trackGroupArray
    private val videoFormatsByGroupIndex: Map<Int, List<EngineStreamFormat>> = trackGroupLayout.videoFormatsByGroupIndex
    private val audioTrackGroupIndex: Int = trackGroupLayout.audioTrackGroupIndex

    private var callback: MediaPeriod.Callback? = null
    private var selectedVideoFormat: EngineStreamFormat? = videoFormats.firstOrNull()
    private var selectedAudioFormat: EngineStreamFormat? = audioFormats.firstOrNull()
    private var audioOnlyMode: Boolean = false
    private var lastSeekPositionUs: Long = 0L
    private var pendingSeekPositionUs: Long = C.TIME_UNSET
    private var lastError: IOException? = null
    private var released: Boolean = false

    private val videoStream = SabrSampleStream(isVideo = true)
    private val audioStream = SabrSampleStream(isVideo = false)

    override fun prepare(callback: MediaPeriod.Callback, positionUs: Long) {
        this.callback = callback
        this.lastSeekPositionUs = positionUs.coerceAtLeast(0L)
        callback.onPrepared(this)
    }

    override fun maybeThrowPrepareError() {
        lastError?.let { throw it }
    }

    override fun getTrackGroups(): TrackGroupArray = trackGroups

    override fun selectTracks(
        selections: Array<out ExoTrackSelection?>,
        mayRetainStreamFlags: BooleanArray,
        streams: Array<SampleStream?>,
        streamResetFlags: BooleanArray,
        positionUs: Long,
    ): Long {
        var nextVideo: EngineStreamFormat? = null
        var nextAudio: EngineStreamFormat? = null

        for (i in selections.indices) {
            val sel = selections[i]
            if (sel == null) {
                streams[i] = null
                continue
            }
            val groupIndex = trackGroups.indexOf(sel.trackGroup)
            val videoGroupFormats = videoFormatsByGroupIndex[groupIndex]
            if (videoGroupFormats != null) {
                val fmtIdx = sel.selectedIndexInTrackGroup.coerceIn(0, videoGroupFormats.lastIndex)
                nextVideo = videoGroupFormats[fmtIdx]
                if (!mayRetainStreamFlags[i] || streams[i] !== videoStream) {
                    streams[i] = videoStream
                    streamResetFlags[i] = true
                }
            } else if (groupIndex == audioTrackGroupIndex) {
                val fmtIdx = sel.selectedIndexInTrackGroup.coerceIn(0, audioFormats.lastIndex)
                nextAudio = audioFormats[fmtIdx]
                if (!mayRetainStreamFlags[i] || streams[i] !== audioStream) {
                    streams[i] = audioStream
                    streamResetFlags[i] = true
                }
            }
        }

        val prevVideo = selectedVideoFormat
        val prevAudio = selectedAudioFormat
        selectedVideoFormat = nextVideo
        selectedAudioFormat = nextAudio
        audioOnlyMode = nextVideo == null && nextAudio != null

        val videoChanged = prevVideo != nextVideo
        val audioChanged = prevAudio != nextAudio
        val positionMs = positionUs.coerceAtLeast(0L) / 1_000L

        if (videoChanged) {
            if (prevVideo != null) {
                val prevId = SabrSessionCoordinator.toFormatId(prevVideo)
                coordinator.segmentCache.dropSegmentsAfter(prevId, positionMs)
                fedSegmentsByFormat.remove(prevId.key)
            }
            if (!loader.isLoading) {
                videoDemuxer.resetQueueAndEpoch()
            }
            if (nextVideo != null) {
                coordinator.onManualQualitySelected(
                    height = nextVideo.height ?: 0,
                    previousHeight = prevVideo?.height,
                )
            }
        }
        if (audioChanged) {
            if (prevAudio != null) {
                val prevId = SabrSessionCoordinator.toFormatId(prevAudio)
                coordinator.segmentCache.dropSegmentsAfter(prevId, positionMs)
                fedSegmentsByFormat.remove(prevId.key)
            }
            if (!loader.isLoading) {
                audioDemuxer.resetQueueAndEpoch()
            }
            if (nextAudio != null) {
                coordinator.clearBackoffForSeekOrSwitch()
            }
        }
        if ((videoChanged || audioChanged) && loader.isLoading) {
            seekGeneration.incrementAndGet()
            pendingSeekPositionUs = positionUs.coerceAtLeast(0L)
            loader.cancelLoading()
        }

        lastSeekPositionUs = positionUs.coerceAtLeast(0L)
        return positionUs
    }

    override fun discardBuffer(positionUs: Long, toKeyframe: Boolean) {
        if (!audioOnlyMode) {
            videoDemuxer.sampleQueue.discardTo(positionUs, toKeyframe, false)
        }
        audioDemuxer.sampleQueue.discardTo(positionUs, toKeyframe, false)
    }

    override fun readDiscontinuity(): Long = C.TIME_UNSET

    override fun seekToUs(positionUs: Long): Long {
        val targetUs = positionUs.coerceAtLeast(0L)
        val videoHit = audioOnlyMode || videoDemuxer.sampleQueue.seekTo(targetUs, false)
        val audioHit = audioDemuxer.sampleQueue.seekTo(targetUs, false)
        if (videoHit && audioHit) {
            lastSeekPositionUs = targetUs
            return targetUs
        }

        seekGeneration.incrementAndGet()
        coordinator.clearBackoffForSeekOrSwitch()
        lastSeekPositionUs = targetUs

        if (loader.isLoading) {
            pendingSeekPositionUs = targetUs
            loader.cancelLoading()
        } else {
            resetDemuxersForSeek()
            startNextFetchIfAllowed(targetUs)
        }
        return targetUs
    }

    override fun getAdjustedSeekPositionUs(positionUs: Long, seekParameters: SeekParameters): Long {
        return positionUs.coerceAtLeast(0L)
    }

    override fun getBufferedPositionUs(): Long {
        val videoActive = !audioOnlyMode && selectedVideoFormat != null
        val audioActive = selectedAudioFormat != null
        val videoEnded = !videoActive || coordinator.videoEndOfTrackReached
        val audioEnded = !audioActive || coordinator.audioEndOfTrackReached
        if (videoEnded && audioEnded) {
            return C.TIME_END_OF_SOURCE
        }
        val videoBuf = if (!videoEnded) videoDemuxer.getLargestQueuedTimestampUs().coerceAtLeast(0L) else null
        val audioBuf = if (!audioEnded) audioDemuxer.getLargestQueuedTimestampUs().coerceAtLeast(0L) else null
        return when {
            videoBuf != null && audioBuf != null -> minOf(videoBuf, audioBuf)
            videoBuf != null -> videoBuf
            audioBuf != null -> audioBuf
            else -> C.TIME_END_OF_SOURCE
        }
    }

    override fun getNextLoadPositionUs(): Long = bufferedPositionUs

    override fun continueLoading(loadingInfo: LoadingInfo): Boolean {
        if (released || loader.isLoading) return false
        val videoActive = !audioOnlyMode && selectedVideoFormat != null
        val audioActive = selectedAudioFormat != null
        val videoEnded = !videoActive || coordinator.videoEndOfTrackReached
        val audioEnded = !audioActive || coordinator.audioEndOfTrackReached
        if (videoEnded && audioEnded) return false
        val bufferedUs = bufferedPositionUs
        if (bufferedUs != C.TIME_END_OF_SOURCE &&
            bufferedUs - loadingInfo.playbackPositionUs >= maxBufferedAheadUs
        ) {
            return false
        }
        val targetPosUs = if (bufferedUs > 0L && bufferedUs != C.TIME_END_OF_SOURCE) {
            bufferedUs
        } else {
            lastSeekPositionUs
        }
        return startNextFetchIfAllowed(targetPosUs)
    }

    override fun isLoading(): Boolean = loader.isLoading

    override fun reevaluateBuffer(positionUs: Long) = Unit

    fun release() {
        released = true
        seekGeneration.incrementAndGet()
        loader.release(this)
    }

    fun notifyNetworkGateOpened() {
        if (!released && !loader.isLoading) {
            callback?.onContinueLoadingRequested(this)
        }
    }

    override fun onLoadCompleted(
        loadable: SabrFetchLoadable,
        elapsedRealtimeMs: Long,
        loadDurationMs: Long,
    ) {
        if (released) return
        if (loadable.generation != seekGeneration.get()) {
            val pending = pendingSeekPositionUs
            if (pending != C.TIME_UNSET) {
                pendingSeekPositionUs = C.TIME_UNSET
                resetDemuxersForSeek()
                startNextFetchIfAllowed(pending)
            }
            return
        }
        callback?.onContinueLoadingRequested(this)
    }

    override fun onLoadCanceled(
        loadable: SabrFetchLoadable,
        elapsedRealtimeMs: Long,
        loadDurationMs: Long,
        released: Boolean,
    ) {
        if (released || this.released) return
        val pending = pendingSeekPositionUs
        if (pending != C.TIME_UNSET) {
            pendingSeekPositionUs = C.TIME_UNSET
            resetDemuxersForSeek()
            startNextFetchIfAllowed(pending)
        }
    }

    override fun onLoadError(
        loadable: SabrFetchLoadable,
        elapsedRealtimeMs: Long,
        loadDurationMs: Long,
        error: IOException,
        errorCount: Int,
    ): Loader.LoadErrorAction {
        if (released) return Loader.DONT_RETRY
        if (loadable.generation != seekGeneration.get()) {
            val pending = pendingSeekPositionUs
            if (pending != C.TIME_UNSET) {
                pendingSeekPositionUs = C.TIME_UNSET
                resetDemuxersForSeek()
                startNextFetchIfAllowed(pending)
            }
            return Loader.DONT_RETRY
        }
        lastError = error
        onFatalError?.invoke(error)
        return Loader.DONT_RETRY_FATAL
    }

    override fun onLoaderReleased() {
        videoDemuxer.release()
        audioDemuxer.release()
    }

    private fun resetDemuxersForSeek() {
        fedSegmentsByFormat.clear()
        videoDemuxer.resetQueueAndEpoch()
        audioDemuxer.resetQueueAndEpoch()
    }

    private fun resolveIsVideoAndMime(
        formatId: SabrFormatId,
        fallbackVideoItag: Int?,
        fallbackVideoMime: String,
        fallbackAudioMime: String,
    ): Pair<Boolean, String> {
        val metaMime = mimeByFormatKey[formatId.key]
        val videoFmt = videoFormatsByItag[formatId.itag]
        val audioFmt = audioFormatsByItag[formatId.itag]
        val isVideo = when {
            videoFmt != null -> true
            audioFmt != null -> false
            metaMime != null -> metaMime.startsWith("video/", ignoreCase = true)
            else -> fallbackVideoItag != null && formatId.itag == fallbackVideoItag
        }
        val rawMime = metaMime
            ?: (if (isVideo) videoFmt?.mimeType else audioFmt?.mimeType)
            ?: (if (isVideo) fallbackVideoMime else fallbackAudioMime)
        return isVideo to SabrTrackDemuxer.mimeTypeForContainer(rawMime, isVideo = isVideo)
    }

    private fun startNextFetchIfAllowed(positionUs: Long): Boolean {
        val gen = seekGeneration.get()
        val videoFmt = if (audioOnlyMode || coordinator.videoEndOfTrackReached) null else selectedVideoFormat
        val audioFmt = if (coordinator.audioEndOfTrackReached) null else selectedAudioFormat
        if (videoFmt == null && audioFmt == null) return false

        val hasCached = hasUnfedCachedSegments(videoFmt, audioFmt, positionUs / 1_000L)
        if (!hasCached && !coordinator.isNetworkAllowed()) {
            return false
        }

        val loadable = SabrFetchLoadable(
            generation = gen,
            playerTimeMs = positionUs / 1_000L,
            videoFormat = videoFmt,
            audioFormat = audioFmt,
            audioOnly = audioOnlyMode || (videoFmt == null && audioFmt != null),
        )
        loader.startLoading(loadable, this, 1)
        return true
    }

    private fun hasUnfedCachedSegments(
        videoFmt: EngineStreamFormat?,
        audioFmt: EngineStreamFormat?,
        playerTimeMs: Long,
    ): Boolean {
        if (videoFmt != null) {
            val fmtId = SabrSessionCoordinator.toFormatId(videoFmt)
            val fed = fedSegmentsByFormat[fmtId.key]
            if (coordinator.segmentCache.findContiguousSegmentsFrom(fmtId, playerTimeMs)
                    .any { fed == null || it.segmentNum !in fed }
            ) {
                return true
            }
        }
        if (audioFmt != null) {
            val fmtId = SabrSessionCoordinator.toFormatId(audioFmt)
            val fed = fedSegmentsByFormat[fmtId.key]
            if (coordinator.segmentCache.findContiguousSegmentsFrom(fmtId, playerTimeMs)
                    .any { fed == null || it.segmentNum !in fed }
            ) {
                return true
            }
        }
        return false
    }

    inner class SabrFetchLoadable(
        val generation: Int,
        private val playerTimeMs: Long,
        private val videoFormat: EngineStreamFormat?,
        private val audioFormat: EngineStreamFormat?,
        private val audioOnly: Boolean,
    ) : Loader.Loadable {
        private val cancelled = AtomicBoolean(false)
        private val backoffLock = Object()
        @Volatile private var abortActiveCall: (() -> Unit)? = null

        override fun cancelLoad() {
            cancelled.set(true)
            synchronized(backoffLock) {
                backoffLock.notifyAll()
            }
            abortActiveCall?.invoke()
        }

        private fun isCancelled(): Boolean = cancelled.get() || generation != seekGeneration.get()

        private fun awaitBackoffIfNeeded() {
            while (!isCancelled()) {
                val waitMs = coordinator.remainingBackoffMs()
                if (waitMs <= 0L) return
                synchronized(backoffLock) {
                    if (isCancelled()) return
                    try {
                        backoffLock.wait(minOf(waitMs, 100L))
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        return
                    }
                }
            }
        }

        private fun feedCachedSegmentsIfAvailable(): Boolean {
            var fedAny = false
            val targets = listOfNotNull(
                videoFormat?.let { it to true },
                audioFormat?.let { it to false },
            )
            for ((fmt, isVideo) in targets) {
                if (isCancelled()) return fedAny
                val fmtId = SabrSessionCoordinator.toFormatId(fmt)
                val cachedSegs = coordinator.segmentCache.findContiguousSegmentsFrom(fmtId, playerTimeMs)
                if (cachedSegs.isEmpty()) continue
                val fedSet = fedSegmentsByFormat.getOrPut(fmtId.key) {
                    Collections.synchronizedSet(HashSet())
                }
                val initBytes = coordinator.segmentCache.getInitSegment(fmtId)
                val demuxer = if (isVideo) videoDemuxer else audioDemuxer
                val mime = SabrTrackDemuxer.mimeTypeForContainer(fmt.mimeType, isVideo = isVideo)
                for (seg in cachedSegs) {
                    if (isCancelled()) return fedAny
                    if (fedSet.add(seg.segmentNum)) {
                        demuxer.feedSegment(fmtId, mime, initBytes, seg.bytes)
                        fedAny = true
                    }
                }
            }
            return fedAny
        }

        @Throws(IOException::class)
        override fun load() {
            if (isCancelled()) return

            if (feedCachedSegmentsIfAvailable()) return

            if (!coordinator.isNetworkAllowed()) return

            awaitBackoffIfNeeded()
            if (isCancelled()) return

            coordinator.reloadIfExpiringSoon()
            if (isCancelled()) return

            val url = coordinator.nextRequestUrl()
            val body = coordinator.buildRequestBytes(
                playerTimeMs = playerTimeMs,
                selectedVideo = videoFormat,
                selectedAudio = audioFormat,
                audioOnly = audioOnly,
            )
            val videoItag = videoFormat?.itag
            val videoMime = videoFormat?.mimeType ?: MimeTypes.VIDEO_MP4
            val audioMime = audioFormat?.mimeType ?: MimeTypes.AUDIO_MP4

            val sink = object : SabrSegmentSink {
                override fun onFormatInitialized(metadata: FormatInitializationMetadata) {
                    val fmtId = metadata.formatId ?: return
                    val mime = metadata.mimeType?.takeIf { it.isNotBlank() } ?: return
                    mimeByFormatKey[fmtId.key] = mime
                }

                override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                    if (isCancelled()) return
                    val (isVideo, mime) = resolveIsVideoAndMime(formatId, videoItag, videoMime, audioMime)
                    val demuxer = if (isVideo) videoDemuxer else audioDemuxer
                    demuxer.beginNewEpoch(formatId, mime, bytes)
                }

                override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                    if (isCancelled()) return
                    val (isVideo, mime) = resolveIsVideoAndMime(formatId, videoItag, videoMime, audioMime)
                    val demuxer = if (isVideo) videoDemuxer else audioDemuxer
                    val cachedInit = coordinator.segmentCache.getInitSegment(formatId)
                    fedSegmentsByFormat.getOrPut(formatId.key) {
                        Collections.synchronizedSet(HashSet())
                    }.add(header.segmentNum)
                    demuxer.feedSegment(formatId, mime, cachedInit, bytes)
                }
            }

            val requestEpoch = coordinator.currentSeekEpoch()
            transport.postStream(
                url = url,
                body = body,
                shouldCancel = { isCancelled() },
                onAbortHandle = { abort ->
                    abortActiveCall = abort
                    if (isCancelled()) {
                        abort()
                    }
                },
            ) { inputStream ->
                coordinator.processUmpStream(
                    input = inputStream,
                    sink = sink,
                    shouldCancel = { isCancelled() },
                    requestEpoch = requestEpoch,
                )
            }
            abortActiveCall = null
        }
    }

    private inner class SabrSampleStream(private val isVideo: Boolean) : SampleStream {
        private val queue get() = if (isVideo) videoDemuxer.sampleQueue else audioDemuxer.sampleQueue
        private val eof get() = if (isVideo) coordinator.videoEndOfTrackReached else coordinator.audioEndOfTrackReached

        override fun isReady(): Boolean = queue.isReady(eof)

        override fun maybeThrowError() {
            lastError?.let { throw it }
            queue.maybeThrowError()
        }

        override fun readData(
            formatHolder: FormatHolder,
            buffer: DecoderInputBuffer,
            readFlags: Int,
        ): Int {
            return queue.read(formatHolder, buffer, readFlags, eof)
        }

        override fun skipData(positionUs: Long): Int {
            val skipCount = queue.getSkipCount(positionUs, eof)
            queue.skip(skipCount)
            return skipCount
        }
    }

    private data class TrackGroupLayout(
        val trackGroupArray: TrackGroupArray,
        val videoFormatsByGroupIndex: Map<Int, List<EngineStreamFormat>>,
        val audioTrackGroupIndex: Int,
    )

    companion object {
        const val DEFAULT_MAX_BUFFERED_AHEAD_US = 30_000_000L

        private fun buildTrackGroupLayout(
            videoFormats: List<EngineStreamFormat>,
            audioFormats: List<EngineStreamFormat>,
        ): TrackGroupLayout {
            val groups = ArrayList<TrackGroup>()
            val videoFormatsByGroupIndex = LinkedHashMap<Int, List<EngineStreamFormat>>()
            if (videoFormats.isNotEmpty()) {
                val byMime = LinkedHashMap<String, MutableList<EngineStreamFormat>>()
                for (f in videoFormats) {
                    val mime = (MimeTypes.getVideoMediaMimeType(f.codecs) ?: f.mimeType).lowercase()
                    byMime.getOrPut(mime) { ArrayList() }.add(f)
                }
                for ((mime, fmts) in byMime) {
                    val groupIdx = groups.size
                    val built = fmts.map { f ->
                        Format.Builder()
                            .setId(f.itag.toString())
                            .setSampleMimeType(MimeTypes.getVideoMediaMimeType(f.codecs) ?: f.mimeType)
                            .setCodecs(f.codecs.ifBlank { null })
                            .setWidth(f.width ?: Format.NO_VALUE)
                            .setHeight(f.height ?: Format.NO_VALUE)
                            .setFrameRate((f.fps ?: 0).toFloat().takeIf { it > 0f } ?: Format.NO_VALUE.toFloat())
                            .setAverageBitrate(f.averageBitrate ?: f.bitrate)
                            .build()
                    }.toTypedArray()
                    groups.add(TrackGroup("sabr-video:$mime", *built))
                    videoFormatsByGroupIndex[groupIdx] = fmts
                }
            }
            var audioGroupIdx = -1
            if (audioFormats.isNotEmpty()) {
                audioGroupIdx = groups.size
                val hasExplicitDefault = audioFormats.any { it.audioTrack?.isDefault == true }
                val formats = audioFormats.mapIndexed { index, f ->
                    val isDefault = f.audioTrack?.isDefault == true || (!hasExplicitDefault && index == 0)
                    Format.Builder()
                        .setId(f.audioTrack?.id ?: f.itag.toString())
                        .setSampleMimeType(MimeTypes.getAudioMediaMimeType(f.codecs) ?: f.mimeType)
                        .setCodecs(f.codecs.ifBlank { null })
                        .setLanguage(f.audioTrack?.languageCode)
                        .setLabel(f.audioTrack?.displayName)
                        .setChannelCount(f.audioChannels ?: Format.NO_VALUE)
                        .setSampleRate(f.audioSampleRate ?: Format.NO_VALUE)
                        .setAverageBitrate(f.averageBitrate ?: f.bitrate)
                        .setSelectionFlags(if (isDefault) C.SELECTION_FLAG_DEFAULT else 0)
                        .build()
                }.toTypedArray()
                groups.add(TrackGroup("sabr-audio", *formats))
            }
            return TrackGroupLayout(
                trackGroupArray = TrackGroupArray(*groups.toTypedArray()),
                videoFormatsByGroupIndex = videoFormatsByGroupIndex,
                audioTrackGroupIndex = audioGroupIdx,
            )
        }
    }
}
