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

@OptIn(UnstableApi::class)
internal class StartupAdaptiveTrackSelection private constructor(
    group: TrackGroup,
    tracks: IntArray,
    type: Int,
    bandwidthMeter: BandwidthMeter,
    adaptationCheckpoints: ImmutableList<AdaptationCheckpoint>,
    private val hint: Hint,
    private val watchDash: Boolean,
    private val clock: Clock,
) : AdaptiveTrackSelection(
    group, tracks, type, bandwidthMeter,
    FAST_MIN_DURATION_FOR_QUALITY_INCREASE_MS.toLong(),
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
    private var startupPositionUs: Long? = null
    internal var isHintConsumed: Boolean = false
        private set

    private var lastSteadyFormat: Format? = null
    private var discontinuity = false
    private var seekFormat: Format? = null
    private var seekBudget = 0L
    var canResumeSeekEarly = false
        private set

    override fun onDiscontinuity() {
        super.onDiscontinuity()
        discontinuity = watchDash
        canResumeSeekEarly = false
    }

    override fun updateSelectedTrack(
        playbackPositionUs: Long,
        bufferedDurationUs: Long,
        availableDurationUs: Long,
        queue: List<MediaChunk>,
        mediaChunkIterators: Array<MediaChunkIterator>,
    ) {
        if (queue.isNotEmpty()) {
            isHintConsumed = true
            startupIndex = null
        } else if (isHintConsumed) {
            startupIndex = null
        } else {
            val recordedPos = startupPositionUs
            if (recordedPos == null) {
                startupPositionUs = playbackPositionUs
                startupIndex = selectStartupIndex()
            } else if (playbackPositionUs != recordedPos) {
                isHintConsumed = true
                startupIndex = null
            } else {
                startupIndex = selectStartupIndex()
            }
        }
        seekFormat = if (discontinuity && queue.isEmpty()) lastSteadyFormat else null
        discontinuity = false
        seekBudget = 0L
        super.updateSelectedTrack(
            playbackPositionUs, bufferedDurationUs, availableDurationUs, queue, mediaChunkIterators,
        )
        if (watchDash && queue.isNotEmpty()) lastSteadyFormat = selectedFormat
        canResumeSeekEarly = seekFormat?.let {
            selectedFormat === it && it.bitrate > 0 && it.bitrate <= seekBudget
        } == true
        seekFormat = null
    }

    override fun canSelectFormat(format: Format, trackBitrate: Int, effectiveBitrate: Long): Boolean {
        val fits = super.canSelectFormat(format, trackBitrate, effectiveBitrate)
        if (seekFormat == null) return fits
        seekBudget = effectiveBitrate
        if (format !== seekFormat || trackBitrate <= 0) return fits
        return fits || trackBitrate * DEFAULT_BANDWIDTH_FRACTION <= effectiveBitrate * SEEK_BANDWIDTH_FRACTION
    }

    override fun getSelectedIndex(): Int = startupIndex ?: super.getSelectedIndex()

    override fun getSelectionReason(): Int =
        if (startupIndex != null) C.SELECTION_REASON_INITIAL else super.getSelectionReason()

    private fun selectStartupIndex(): Int? {
        if (!hint.enabled) return null
        val now = clock.elapsedRealtime()
        var best: Int? = null
        var lowest: Int? = null
        for (i in 0 until length()) {
            if (isTrackExcluded(i, now)) continue
            val format = getFormat(i)
            if (hint.preferredStartupFormatId != null && format.id == hint.preferredStartupFormatId) return i
            if (lowest == null || effectiveBitrateOrMax(format) < effectiveBitrateOrMax(getFormat(lowest))) lowest = i
            val tier = resolutionTier(format)
            if (tier in 1..hint.coldFastStartMaxHeight && format.frameRate <= hint.coldFastStartMaxFps) {
                val previous = best?.let(::getFormat)
                if (previous == null || tier > resolutionTier(previous) ||
                    (tier == resolutionTier(previous) && effectiveBitrateOrMax(format) > effectiveBitrateOrMax(previous))
                ) best = i
            }
        }
        return best ?: lowest
    }

    private fun effectiveBitrateOrMax(format: Format): Int = format.bitrate.takeIf { it > 0 } ?: Int.MAX_VALUE

    private fun resolutionTier(format: Format): Int = when {
        format.width > 0 && format.height > 0 -> minOf(format.width, format.height)
        else -> maxOf(format.width, format.height)
    }

    class Factory(private val clock: Clock = Clock.DEFAULT) : AdaptiveTrackSelection.Factory(
        FAST_MIN_DURATION_FOR_QUALITY_INCREASE_MS,
        DEFAULT_MAX_DURATION_FOR_QUALITY_DECREASE_MS,
        DEFAULT_MIN_DURATION_TO_RETAIN_AFTER_DISCARD_MS,
        DEFAULT_MAX_WIDTH_TO_DISCARD, DEFAULT_MAX_HEIGHT_TO_DISCARD,
        DEFAULT_BANDWIDTH_FRACTION, DEFAULT_BUFFERED_FRACTION_TO_LIVE_EDGE_FOR_QUALITY_INCREASE,
        clock,
    ) {
        @Volatile var hint = Hint()
        @Volatile var watchDash = false

        override fun createAdaptiveTrackSelection(
            group: TrackGroup,
            tracks: IntArray,
            type: Int,
            bandwidthMeter: BandwidthMeter,
            adaptationCheckpoints: ImmutableList<AdaptationCheckpoint>,
        ): AdaptiveTrackSelection {
            val startupHint = hint
            val dash = watchDash
            return if (group.type == C.TRACK_TYPE_VIDEO && (startupHint.enabled || dash)) {
                StartupAdaptiveTrackSelection(group, tracks, type, bandwidthMeter, adaptationCheckpoints, startupHint, dash, clock)
            } else {
                super.createAdaptiveTrackSelection(group, tracks, type, bandwidthMeter, adaptationCheckpoints)
            }
        }
    }

    companion object {
        private const val SEEK_BANDWIDTH_FRACTION = 0.85f
        private const val FAST_MIN_DURATION_FOR_QUALITY_INCREASE_MS = 2_500
    }
}
