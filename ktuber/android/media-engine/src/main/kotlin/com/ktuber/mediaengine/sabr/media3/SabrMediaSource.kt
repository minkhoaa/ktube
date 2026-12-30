package com.ktuber.mediaengine.sabr.media3

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.source.BaseMediaSource
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.SinglePeriodTimeline
import androidx.media3.exoplayer.upstream.Allocator
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.sabr.session.SabrSessionCoordinator
import java.io.IOException

@OptIn(UnstableApi::class)
class SabrMediaSource(
    private val manifest: EngineStreamManifest,
    private val coordinator: SabrSessionCoordinator,
    private val transport: SabrHttpPostTransport,
    private val videoFormats: List<EngineStreamFormat>,
    private val audioFormats: List<EngineStreamFormat>,
    private val onFatalError: ((IOException) -> Unit)? = null,
) : BaseMediaSource() {

    private var periodCreationCount = 0

    private val mediaItem: MediaItem = MediaItem.Builder()
        .setMediaId(manifest.videoId)
        .setUri(manifest.serverAbrStreamingUrl.orEmpty())
        .build()

    override fun getMediaItem(): MediaItem = mediaItem

    override fun prepareSourceInternal(mediaTransferListener: TransferListener?) {
        val durationUs = if (manifest.durationMs > 0L) {
            manifest.durationMs * 1_000L
        } else {
            C.TIME_UNSET
        }
        val timeline = SinglePeriodTimeline(
            durationUs,
 durationUs != C.TIME_UNSET,
 false,
 false,
 manifest,
            mediaItem,
        )
        refreshSourceInfo(timeline)
    }

    override fun maybeThrowSourceInfoRefreshError() = Unit

    override fun createPeriod(
        id: MediaSource.MediaPeriodId,
        allocator: Allocator,
        startPositionUs: Long,
    ): MediaPeriod {
        if (coordinator.videoEndOfTrackReached ||
            coordinator.audioEndOfTrackReached ||
            periodCreationCount > 0 ||
            id.windowSequenceNumber > 0L
        ) {
            coordinator.resetForReplay()
        }
        periodCreationCount++
        return SabrMediaPeriod(
            manifest = manifest,
            coordinator = coordinator,
            transport = transport,
            allocator = allocator,
            videoFormats = videoFormats,
            audioFormats = audioFormats,
            onFatalError = onFatalError,
        )
    }

    override fun releasePeriod(mediaPeriod: MediaPeriod) {
        if (mediaPeriod is SabrMediaPeriod) {
            mediaPeriod.release()
        }
    }

    override fun releaseSourceInternal() = Unit
}
