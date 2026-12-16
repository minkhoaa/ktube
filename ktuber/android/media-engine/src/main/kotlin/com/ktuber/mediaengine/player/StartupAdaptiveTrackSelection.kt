package com.ktuber.mediaengine.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.TrackGroup
import androidx.media3.common.util.Clock
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.chunk.MediaChunk
import androidx.media3.exoplayer.source.chunk.MediaChunkIterator
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection
import androidx.media3.exoplayer.upstream.BandwidthMeter
import com.google.common.collect.ImmutableList

/** Steers the first chunk without changing the track indices owned by the DASH sample stream. */
@OptIn(UnstableApi::class)
internal class StartupAdaptiveTrackSelection private constructor(
    group: TrackGroup,
    tracks: IntArray,
    type: Int,
    bandwidthMeter: BandwidthMeter,
    adaptationCheckpoints: ImmutableList<AdaptationCheckpoint>,
    private val hint: Hint,
    private val clock: Clock,
) : AdaptiveTrackSelection(
    group, tracks, type, bandwidthMeter,
    DEFAULT_MIN_DURATION_FOR_QUALITY_INCREASE_MS.toLong(),
    DEFAULT_MAX_DURATION_FOR_QUALITY_DECREASE_MS.toLong(),
    DEFAULT_MIN_DURATION_TO_RETAIN_AFTER_DISCARD_MS.toLong(),
    DEFAULT_MAX_WIDTH_TO_DISCARD, DEFAULT_MAX_HEIGHT_TO_DISCARD,
    DEFAULT_BANDWIDTH_FRACTION, DEFAULT_BUFFERED_FRACTION_TO_LIVE_EDGE_FOR_QUALITY_INCREASE,
    adaptationCheckpoints, clock,
) {
    data class Hint(
        val preferredStartupFormatId: String? = null,
        val coldFastStartMaxHeight: Int = 0,
        val coldFastStartMaxFps: Int = 35,
        val enabled: Boolean = false,
    )

    private var startupIndex = selectStartupIndex()

    override fun updateSelectedTrack(
        playbackPositionUs: Long,
        bufferedDurationUs: Long,
        availableDurationUs: Long,
        queue: List<MediaChunk>,
        mediaChunkIterators: Array<MediaChunkIterator>,
    ) {
        // Let Media3 initialize its ABR state even on chunk zero. On later calls it uses
        // the last queued chunk's format/reason as the starting point for hysteresis.
        startupIndex = if (queue.isEmpty()) selectStartupIndex() else null
        super.updateSelectedTrack(
            playbackPositionUs, bufferedDurationUs, availableDurationUs, queue, mediaChunkIterators,
        )
    }

    override fun getSelectedIndex(): Int = startupIndex ?: super.getSelectedIndex()

    override fun getSelectionReason(): Int =
        if (startupIndex != null) C.SELECTION_REASON_INITIAL else super.getSelectionReason()

    private fun selectStartupIndex(): Int? {
        val now = clock.elapsedRealtime()
        var best: Int? = null
        var lowest: Int? = null
        for (i in 0 until length()) {
            if (isTrackExcluded(i, now)) continue
            val format = getFormat(i)
            if (hint.preferredStartupFormatId != null && format.id == hint.preferredStartupFormatId) return i
            if (lowest == null || bitrate(format) < bitrate(getFormat(lowest))) lowest = i
            val tier = resolutionTier(format)
            if (tier in 1..hint.coldFastStartMaxHeight && format.frameRate <= hint.coldFastStartMaxFps) {
                val previous = best?.let(::getFormat)
                if (previous == null || tier > resolutionTier(previous) ||
                    (tier == resolutionTier(previous) && bitrate(format) > bitrate(previous))
                ) best = i
            }
        }
        return best ?: lowest
    }

    private fun bitrate(format: Format): Int = format.bitrate.takeIf { it > 0 } ?: Int.MAX_VALUE

    private fun resolutionTier(format: Format): Int = when {
        format.width > 0 && format.height > 0 -> minOf(format.width, format.height)
        else -> maxOf(format.width, format.height)
    }

    class Factory(private val clock: Clock = Clock.DEFAULT) : AdaptiveTrackSelection.Factory(
        DEFAULT_MIN_DURATION_FOR_QUALITY_INCREASE_MS,
        DEFAULT_MAX_DURATION_FOR_QUALITY_DECREASE_MS,
        DEFAULT_MIN_DURATION_TO_RETAIN_AFTER_DISCARD_MS,
        DEFAULT_MAX_WIDTH_TO_DISCARD, DEFAULT_MAX_HEIGHT_TO_DISCARD,
        DEFAULT_BANDWIDTH_FRACTION, DEFAULT_BUFFERED_FRACTION_TO_LIVE_EDGE_FOR_QUALITY_INCREASE,
        clock,
    ) {
        // Set on main before installing the source; each selection snapshots its own hint.
        @Volatile var hint = Hint()

        override fun createAdaptiveTrackSelection(
            group: TrackGroup,
            tracks: IntArray,
            type: Int,
            bandwidthMeter: BandwidthMeter,
            adaptationCheckpoints: ImmutableList<AdaptationCheckpoint>,
        ): AdaptiveTrackSelection {
            val startupHint = hint
            return if (group.type == C.TRACK_TYPE_VIDEO && startupHint.enabled) {
                StartupAdaptiveTrackSelection(group, tracks, type, bandwidthMeter, adaptationCheckpoints, startupHint, clock)
            } else {
                super.createAdaptiveTrackSelection(group, tracks, type, bandwidthMeter, adaptationCheckpoints)
            }
        }
    }
}
