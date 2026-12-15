package com.ktuber.mediaengine.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.LoadingInfo
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.SampleStream
import androidx.media3.exoplayer.trackselection.ExoTrackSelection

/**
 * Media3 1.5.1 passes an initial seek straight to track selection. Apply the sync seek
 * to the prepared period before samples reach the decoder. DASH byte-range indexes
 * and HLS variant playlists may become available only after initial track selection.
 */
@OptIn(UnstableApi::class)
internal class SyncResumeMediaPeriod(val child: MediaPeriod) : MediaPeriod by child {
    private var initialSelection = true
    private var pendingPositionUs = C.TIME_UNSET
    private var discontinuityUs = C.TIME_UNSET

    override fun prepare(callback: MediaPeriod.Callback, positionUs: Long) {
        child.prepare(object : MediaPeriod.Callback {
            override fun onPrepared(mediaPeriod: MediaPeriod) = callback.onPrepared(this@SyncResumeMediaPeriod)
            override fun onContinueLoadingRequested(source: MediaPeriod) =
                callback.onContinueLoadingRequested(this@SyncResumeMediaPeriod)
        }, positionUs)
    }

    override fun selectTracks(
        selections: Array<out ExoTrackSelection?>,
        mayRetainStreamFlags: BooleanArray,
        streams: Array<SampleStream?>,
        streamResetFlags: BooleanArray,
        positionUs: Long,
    ): Long {
        val startUs = if (initialSelection) previousSync(positionUs) else positionUs
        val selectedUs = child.selectTracks(selections, mayRetainStreamFlags, streams, streamResetFlags, startUs)
        if (initialSelection && startUs == positionUs && selectedUs > 0L) {
            pendingPositionUs = selectedUs
        }
        initialSelection = false
        return selectedUs
    }

    override fun continueLoading(loadingInfo: LoadingInfo): Boolean {
        resolvePendingPosition()
        val adjustedLoadingInfo = if (discontinuityUs == C.TIME_UNSET) loadingInfo else
            loadingInfo.buildUpon().setPlaybackPositionUs(discontinuityUs).build()
        return child.continueLoading(adjustedLoadingInfo)
    }

    override fun readDiscontinuity(): Long {
        resolvePendingPosition()
        val childDiscontinuityUs = child.readDiscontinuity()
        val positionUs = discontinuityUs
        discontinuityUs = C.TIME_UNSET
        if (childDiscontinuityUs == C.TIME_UNSET) return positionUs
        pendingPositionUs = C.TIME_UNSET
        return childDiscontinuityUs
    }

    override fun seekToUs(positionUs: Long): Long {
        pendingPositionUs = C.TIME_UNSET
        discontinuityUs = C.TIME_UNSET
        return child.seekToUs(positionUs)
    }

    private fun resolvePendingPosition() {
        val positionUs = pendingPositionUs
        if (positionUs == C.TIME_UNSET) return
        val syncUs = previousSync(positionUs)
        if (syncUs != positionUs) {
            pendingPositionUs = C.TIME_UNSET
            discontinuityUs = child.seekToUs(syncUs)
        } else {
            val bufferedUs = child.bufferedPositionUs
            if (bufferedUs == C.TIME_END_OF_SOURCE || bufferedUs > positionUs) {
                pendingPositionUs = C.TIME_UNSET
            }
        }
    }

    private fun previousSync(positionUs: Long): Long {
        if (positionUs <= 0L) return positionUs
        return child.getAdjustedSeekPositionUs(positionUs, SeekParameters.PREVIOUS_SYNC)
            .takeIf { it in 0L..positionUs } ?: positionUs
    }
}
