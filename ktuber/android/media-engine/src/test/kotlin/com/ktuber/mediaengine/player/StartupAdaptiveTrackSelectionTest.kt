package com.ktuber.mediaengine.player

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.Timeline
import androidx.media3.common.TrackGroup
import androidx.media3.common.util.Clock
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.chunk.MediaChunk
import androidx.media3.exoplayer.source.chunk.MediaChunkIterator
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.BandwidthMeter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class StartupAdaptiveTrackSelectionTest {
    private val meter = mock<BandwidthMeter> {
        on { bitrateEstimate } doReturn 50_000_000L
        on { timeToFirstByteEstimateUs } doReturn C.TIME_UNSET
    }
    private val clock = mock<Clock> { on { elapsedRealtime() } doReturn 1_000L }
    private val low = video("243", 360, 30, 450_000)
    private val cellular = video("244", 480, 30, 800_000)
    private val cellular60 = video("296", 480, 60, 1_400_000)
    private val wifi = video("247", 720, 30, 1_200_000)
    private val wifi60 = video("302", 720, 60, 2_400_000)
    private val hd = video("248", 1080, 30, 3_000_000)
    private val tracks = arrayOf(low, cellular, cellular60, wifi, wifi60, hd)

    @Test
    fun cachedFormatWinsUntilQueueHasChunksThenMedia3ControlsAbr() {
        val selection = selection("302", 480)
        assertEquals(wifi60, selection.selectedFormat)
        update(selection)
        assertEquals(wifi60, selection.selectedFormat)
        assertEquals(C.SELECTION_REASON_INITIAL, selection.selectionReason)
        assertEquals(tracks.size, selection.length())

        val queued = listOf(chunk(wifi60))
        update(selection, queued, bufferedUs = 5_000_000)
        assertEquals("ABR keeps the last queued format before the upgrade threshold", wifi60, selection.selectedFormat)
        update(selection, queued, bufferedUs = 12_000_000)
        assertEquals(hd, selection.selectedFormat)
        assertEquals(C.SELECTION_REASON_ADAPTIVE, selection.selectionReason)
        assertEquals(tracks.size, selection.length())
    }

    @Test
    fun missingCacheHintUsesHighestResolutionWithinBothCaps() {
        val wifiSelection = selection("not-in-group", 720)
        update(wifiSelection)
        assertEquals(wifi, wifiSelection.selectedFormat)
        val meteredSelection = selection(null, 480)
        update(meteredSelection)
        assertEquals(cellular, meteredSelection.selectedFormat)
        assertTrue(meteredSelection.excludeTrack(meteredSelection.selectedIndex, 5_000L))
        update(meteredSelection)
        assertEquals(low, meteredSelection.selectedFormat)
    }

    @Test
    fun noTrackWithinCapFallsBackToLowestBitrate() {
        val selection = selection(null, 240)
        update(selection)
        assertEquals(low, selection.selectedFormat)
    }

    private fun selection(id: String?, height: Int): ExoTrackSelection {
        val factory = StartupAdaptiveTrackSelection.Factory(clock).apply {
            hint = StartupAdaptiveTrackSelection.Hint(id, height, 35, enabled = true)
        }
        val group = TrackGroup(*tracks)
        return factory.createTrackSelections(
            arrayOf(ExoTrackSelection.Definition(group, tracks.indices.toList().toIntArray(), 0)),
            meter, MediaSource.MediaPeriodId(0), Timeline.EMPTY,
        )[0]!!
    }

    private fun update(selection: ExoTrackSelection, queue: List<MediaChunk> = emptyList(), bufferedUs: Long = 0) =
        selection.updateSelectedTrack(0, bufferedUs, C.TIME_UNSET, queue, Array(selection.length()) { MediaChunkIterator.EMPTY })

    private fun video(id: String, resolution: Int, fps: Int, bitrate: Int): Format = Format.Builder()
        .setId(id).setSampleMimeType(MimeTypes.VIDEO_VP9)
        .setWidth(resolution).setHeight(resolution * 16 / 9).setFrameRate(fps.toFloat())
        .setAverageBitrate(bitrate).build()

    private fun chunk(format: Format): MediaChunk = object : MediaChunk(
        mock<DataSource>(), DataSpec.Builder().setUri("https://example.com/video").build(), format,
        C.SELECTION_REASON_INITIAL, null, 0, 5_000_000, 0,
    ) {
        override fun isLoadCompleted() = true
        override fun cancelLoad() = Unit
        override fun load() = Unit
    }
}
