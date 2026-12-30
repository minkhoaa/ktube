package com.ktuber.mediaengine.player

import android.os.SystemClock
import androidx.media3.common.MediaItem
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.ForwardingTimeline
import androidx.media3.exoplayer.source.SinglePeriodTimeline

@UnstableApi
internal fun sourceTimeline(
    item: MediaItem,
    live: Boolean = false,
    seekable: Boolean = true,
    durationUs: Long = 30_000_000L,
    defaultUs: Long = 0L,
): Timeline = object : ForwardingTimeline(
    SinglePeriodTimeline(durationUs, seekable, live, live, null, item),
) {
    private val sourceUid = Any()

    override fun getWindow(windowIndex: Int, window: Window, defaultPositionProjectionUs: Long): Window {
        super.getWindow(windowIndex, window, defaultPositionProjectionUs)
        window.uid = sourceUid
        window.defaultPositionUs = defaultUs
        return window
    }
}

@UnstableApi
internal fun ExoPlayer.frameEvent(): AnalyticsListener.EventTime = AnalyticsListener.EventTime(
    SystemClock.elapsedRealtime(), currentTimeline, 0, null, 0L, currentTimeline, 0, null, 0L, 0L,
)
