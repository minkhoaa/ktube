package com.ktuber.mediaengine.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.LoadingInfo
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.SampleStream
import androidx.media3.exoplayer.trackselection.ExoTrackSelection

@OptIn(UnstableApi::class)
internal class SyncResumeMediaPeriod(
    val child: MediaPeriod,
    private val onSyncCorrection: ((requestedPositionUs: Long, correctedPositionUs: Long, rewindDistanceUs: Long) -> Unit)? = null,
) : MediaPeriod by child {
    private var initialSelection = true
    private var pendingPositionUs = C.TIME_UNSET
    private var discontinuityUs = C.TIME_UNSET

    @Volatile
    var lastRewindDistanceUs: Long = 0L
        private set

    val lastRewindDistanceMs: Long
        get() = lastRewindDistanceUs / 1_000L

    @Volatile
    var correctionCount: Int = 0
        private set

    @Volatile
    var pendingCorrectionCancelledBySeek: Boolean = false
        private set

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
        if (initialSelection && startUs != positionUs) {
            recordCorrection(positionUs, startUs)
        }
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
        if (pendingPositionUs != C.TIME_UNSET || discontinuityUs != C.TIME_UNSET) {
            pendingCorrectionCancelledBySeek = true
        }
        initialSelection = false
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
            recordCorrection(positionUs, syncUs)
            discontinuityUs = child.seekToUs(syncUs)
        } else {
            val bufferedUs = child.bufferedPositionUs
            if (bufferedUs == C.TIME_END_OF_SOURCE || bufferedUs > positionUs) {
                pendingPositionUs = C.TIME_UNSET
            }
        }
    }

    private fun recordCorrection(requestedPositionUs: Long, correctedPositionUs: Long) {
        val rewindUs = (requestedPositionUs - correctedPositionUs).coerceIn(0L, MAX_RESUME_REWIND_US)
        lastRewindDistanceUs = rewindUs
        correctionCount++
        onSyncCorrection?.invoke(requestedPositionUs, correctedPositionUs, rewindUs)
    }

    private fun previousSync(positionUs: Long): Long {
        if (positionUs <= 0L) return positionUs
        val earliest = (positionUs - MAX_RESUME_REWIND_US).coerceAtLeast(0L)
        return child.getAdjustedSeekPositionUs(positionUs, SeekParameters.PREVIOUS_SYNC)
            .takeIf { it in earliest..positionUs } ?: positionUs
    }

    companion object {
        const val MAX_REWIND_MS = 2_000L
        const val MAX_RESUME_REWIND_US = MAX_REWIND_MS * 1_000L
    }
}
