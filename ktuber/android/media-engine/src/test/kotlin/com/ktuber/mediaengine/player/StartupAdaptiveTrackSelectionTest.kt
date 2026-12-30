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
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.analytics.PlayerId
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.source.chunk.MediaChunk
import androidx.media3.exoplayer.source.chunk.MediaChunkIterator
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.BandwidthMeter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.mockito.kotlin.whenever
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
        update(selection, queued, bufferedUs = 1_500_000)
        assertEquals("ABR keeps the last queued format before the fast 2.5s upgrade threshold", wifi60, selection.selectedFormat)
        update(selection, queued, bufferedUs = 3_000_000)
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

    @Test
    fun emptyQueueAfterSeekDoesNotReapplyObsoleteStartupHint() {
        val selection = selection("302", 480) as StartupAdaptiveTrackSelection
        update(selection, playbackPositionUs = 0L)
        assertEquals(wifi60, selection.selectedFormat)
        assertEquals(C.SELECTION_REASON_INITIAL, selection.selectionReason)

        update(selection, queue = listOf(chunk(wifi60)), playbackPositionUs = 0L, bufferedUs = 12_000_000L)
        assertTrue(selection.isHintConsumed)
        assertEquals(hd, selection.selectedFormat)
        assertEquals(C.SELECTION_REASON_ADAPTIVE, selection.selectionReason)

        update(selection, queue = emptyList(), playbackPositionUs = 30_000_000L, bufferedUs = 0L)
        assertTrue(selection.selectedFormat != wifi60 || selection.selectionReason != C.SELECTION_REASON_INITIAL)
        assertEquals(C.SELECTION_REASON_ADAPTIVE, selection.selectionReason)
        assertEquals("Seek with empty queue must let ABR pick hd, not obsolete hint wifi60", hd, selection.selectedFormat)
    }

    @Test
    fun emptyQueueAtNewPositionBeforeFirstChunkConsumesStartupHint() {
        val selection = selection("244", 480) as StartupAdaptiveTrackSelection
        update(selection, playbackPositionUs = 0L)
        assertEquals(cellular, selection.selectedFormat)

        update(selection, queue = emptyList(), playbackPositionUs = 15_000_000L)
        assertTrue(selection.isHintConsumed)
        assertEquals("New position must not reapply startup hint 244", hd, selection.selectedFormat)
    }

    @Test
    fun excludedFormatIsNeverChosenToSatisfyCachedStartupHint() {
        val selection = selection("302", 480)
        val cachedIdx = selection.indexOf(wifi60)
        assertTrue(selection.excludeTrack(cachedIdx, 5_000L))

        update(selection, playbackPositionUs = 0L)
        assertTrue("Excluded cached format 302 must never be selected", selection.selectedFormat.id != "302")
        assertEquals(cellular, selection.selectedFormat)
    }

    @Test
    fun dashSeekRetainsQualityForOneDecisionEvenOnRapidSeeksButNotOnSlowLinks() {
        val selection = selection(null, 0, dash = true) as StartupAdaptiveTrackSelection
        update(selection)
        update(selection, listOf(chunk(hd)), bufferedUs = 40_000_000)
        whenever(meter.bitrateEstimate).thenReturn(3_800_000L)
        for (target in listOf(60_000_000L, 90_000_000L)) {
            selection.onDiscontinuity()
            update(selection, playbackPositionUs = target)
            assertEquals(hd, selection.selectedFormat)
            assertFalse(selection.canResumeSeekEarly)
        }
        update(selection, listOf(chunk(hd)), bufferedUs = 5_000_000)
        assertEquals(wifi60, selection.selectedFormat)
        whenever(meter.bitrateEstimate).thenReturn(1_000_000L)
        selection.onDiscontinuity()
        update(selection, playbackPositionUs = 120_000_000L)
        assertEquals(low, selection.selectedFormat)
        assertFalse(selection.canResumeSeekEarly)
    }

    @Test
    fun bufferedSeekAndExcludedTracksNeverReceiveTheExtraMargin() {
        val selection = selection(null, 0, dash = true) as StartupAdaptiveTrackSelection
        update(selection)
        update(selection, listOf(chunk(hd)), bufferedUs = 40_000_000)
        whenever(meter.bitrateEstimate).thenReturn(3_800_000L)
        selection.onDiscontinuity()
        update(selection, listOf(chunk(hd)), bufferedUs = 4_000_000)
        assertEquals(wifi60, selection.selectedFormat)
        assertFalse(selection.canResumeSeekEarly)
        assertTrue(selection.excludeTrack(selection.selectedIndex, 5_000L))
        selection.onDiscontinuity()
        update(selection, playbackPositionUs = 140_000_000L)
        assertTrue(selection.selectedFormat != wifi60)
        assertFalse(selection.canResumeSeekEarly)
    }

    @Test
    fun earlyStartIsSpeedAdjustedAndRestrictedToHealthyActiveDashSeeks() {
        whenever(meter.bitrateEstimate).thenReturn(3_800_000L)
        val selection = selection(null, 0, dash = true) as StartupAdaptiveTrackSelection
        var standby = false
        val control = KtuberMedia3Engine.WatchLoadControl { standby }
        val id = PlayerId.UNSET
        fun params(us: Long, speed: Float = 1f, rebuffer: Boolean = false) = LoadControl.Parameters(
            id, Timeline.EMPTY, MediaSource.MediaPeriodId(0), 0, us, speed, true, rebuffer, C.TIME_UNSET,
        )
        control.onPrepared(id)
        control.onTracksSelected(params(0), TrackGroupArray(selection.trackGroup), arrayOf(selection))
        update(selection)
        assertFalse(control.shouldStartPlayback(params(250_000)))
        assertTrue(control.shouldStartPlayback(params(500_000)))
        update(selection, listOf(chunk(wifi60)), bufferedUs = 15_000_000)
        whenever(meter.bitrateEstimate).thenReturn(20_000_000L)
        selection.onDiscontinuity()
        update(selection, playbackPositionUs = 30_000_000L)
        assertEquals(wifi60, selection.selectedFormat)
        assertFalse(control.shouldStartPlayback(params(249_999)))
        assertTrue(control.shouldStartPlayback(params(250_000)))
        assertFalse(control.shouldStartPlayback(params(250_000, speed = 2f)))
        assertTrue(control.shouldStartPlayback(params(500_000, speed = 2f)))
        assertFalse(control.shouldStartPlayback(params(500_000, rebuffer = true)))
        standby = true
        assertFalse(control.shouldStartPlayback(params(250_000)))
        standby = false
        update(selection, listOf(chunk(wifi60)), bufferedUs = 4_000_000)
        assertFalse(control.shouldStartPlayback(params(250_000)))
        control.onReleased(id)
    }

    private fun selection(id: String?, height: Int, dash: Boolean = false): ExoTrackSelection {
        val factory = StartupAdaptiveTrackSelection.Factory(clock).apply {
            watchDash = dash
            hint = StartupAdaptiveTrackSelection.Hint(id, height, 35, enabled = !dash)
        }
        val group = TrackGroup(*tracks)
        return factory.createTrackSelections(
            arrayOf(ExoTrackSelection.Definition(group, tracks.indices.toList().toIntArray(), 0)),
            meter, MediaSource.MediaPeriodId(0), Timeline.EMPTY,
        )[0]!!
    }

    private fun update(
        selection: ExoTrackSelection,
        queue: List<MediaChunk> = emptyList(),
        bufferedUs: Long = 0,
        playbackPositionUs: Long = 0,
    ) = selection.updateSelectedTrack(
        playbackPositionUs, bufferedUs, C.TIME_UNSET, queue, Array(selection.length()) { MediaChunkIterator.EMPTY },
    )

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
