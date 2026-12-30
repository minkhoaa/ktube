package com.ktuber.mediaengine.sabr.cache

import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNull

class SabrSegmentCacheTest {

    @Test
    fun buildsNonContiguousBufferedRangesWithoutClosingHoles() {
        val cache = SabrSegmentCache(videoId = "abc123")
        val fmt = SabrFormatId(itag = 248, lastModified = 99L)

        for (i in listOf(0, 1, 2, 4, 5)) {
            cache.putSegment(
                CachedSabrSegment(
                    formatId = fmt,
                    segmentNum = i,
                    startMs = i * 5_000L,
                    durationMs = 5_000L,
                    timeRange = null,
                    bytes = ByteArray(10) { i.toByte() },
                ),
            )
        }

        val ranges = cache.buildBufferedRanges()
        assertEquals(2, ranges.size)
        assertEquals(0, ranges[0].startSegmentIndex)
        assertEquals(2, ranges[0].endSegmentIndex)
        assertEquals(15_000L, ranges[0].durationMs)

        assertEquals(4, ranges[1].startSegmentIndex)
        assertEquals(5, ranges[1].endSegmentIndex)
        assertEquals(10_000L, ranges[1].durationMs)
    }

    @Test
    fun dropSegmentsAfterRemovesOnlyFutureSegments() {
        val cache = SabrSegmentCache(videoId = "abc123")
        val fmt = SabrFormatId(itag = 137, lastModified = 1L)
        val init = byteArrayOf(1, 2, 3)
        cache.putInitSegment(fmt, init)
        for (i in 0..3) {
            cache.putSegment(CachedSabrSegment(fmt, i, i * 2_000L, 2_000L, null, ByteArray(16)))
        }
        cache.dropSegmentsAfter(fmt, afterPositionMs = 4_000L)
        val ranges = cache.buildBufferedRanges()
        assertEquals(1, ranges.size)
        assertEquals(0, ranges[0].startSegmentIndex)
        assertEquals(1, ranges[0].endSegmentIndex)
        assertContentEquals(init, cache.getInitSegment(fmt))
    }

    @Test
    fun lruEvictsOldestSegmentsWhenOverBudget() {
        val cache = SabrSegmentCache(videoId = "abc123", maxMemoryBytes = 250L)
        val fmt = SabrFormatId(itag = 248, lastModified = 1L)
        val init = ByteArray(50) { 9 }
        cache.putInitSegment(fmt, init)
        cache.putSegment(CachedSabrSegment(fmt, 1, 0L, 1_000L, null, ByteArray(100)))
        cache.putSegment(CachedSabrSegment(fmt, 2, 1_000L, 1_000L, null, ByteArray(100)))
        cache.putSegment(CachedSabrSegment(fmt, 3, 2_000L, 1_000L, null, ByteArray(100)))

        assertNull(cache.getSegment(fmt, 1))
        assertContentEquals(init, cache.getInitSegment(fmt))
    }

    @Test
    fun findContiguousSegmentsStopsAtHoles() {
        val cache = SabrSegmentCache(videoId = "abc123")
        val fmt = SabrFormatId(itag = 248, lastModified = 1L)
        cache.putSegment(CachedSabrSegment(fmt, 1, 0L, 5_000L, null, ByteArray(16) { 1 }))
        cache.putSegment(CachedSabrSegment(fmt, 2, 5_000L, 5_000L, null, ByteArray(16) { 2 }))
        cache.putSegment(CachedSabrSegment(fmt, 4, 15_000L, 5_000L, null, ByteArray(16) { 4 }))

        val fromZero = cache.findContiguousSegmentsFrom(fmt, 0L)
        assertEquals(listOf(1, 2), fromZero.map { it.segmentNum })

        val fromMid = cache.findContiguousSegmentsFrom(fmt, 6_000L)
        assertEquals(listOf(2), fromMid.map { it.segmentNum })

        val fromHole = cache.findContiguousSegmentsFrom(fmt, 12_000L)
        assertEquals(emptyList(), fromHole)
    }
}
