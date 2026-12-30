package com.ktuber.mediaengine.sabr.cache

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.cache.ContentMetadataMutations
import androidx.media3.datasource.cache.SimpleCache
import com.ktuber.mediaengine.sabr.wire.SabrBufferedRange
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import com.ktuber.mediaengine.sabr.wire.SabrTimeRange
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.LinkedHashMap
import java.util.TreeMap

data class CachedSabrSegment(
    val formatId: SabrFormatId,
    val segmentNum: Int,
    val startMs: Long,
    val durationMs: Long,
    val timeRange: SabrTimeRange?,
    val bytes: ByteArray,
)

@OptIn(UnstableApi::class)
class SabrSegmentCache(
    private val videoId: String,
    private val maxMemoryBytes: Long = DEFAULT_MAX_MEMORY_BYTES,
    private val diskCache: SimpleCache? = null,
) {
    private val lock = Any()
    private val initSegments = LinkedHashMap<String, ByteArray>()
    private val segmentsByFormat = LinkedHashMap<String, TreeMap<Int, CachedSabrSegment>>()
    private val formatIds = LinkedHashMap<String, SabrFormatId>()
    private val lruOrder = LinkedHashMap<String, Int>(64, 0.75f, true)
    private var currentMemoryBytes: Long = 0L

    fun putInitSegment(formatId: SabrFormatId, bytes: ByteArray) {
        if (bytes.isEmpty()) return
        synchronized(lock) {
            val key = formatId.key
            val prev = initSegments.put(key, bytes)
            formatIds[key] = formatId
            currentMemoryBytes += bytes.size - (prev?.size ?: 0)
            evictIfNeeded(protectInit = true)
        }
        writeToDiskSafe(initKey(formatId), bytes)
    }

    fun getInitSegment(formatId: SabrFormatId): ByteArray? {
        synchronized(lock) {
            initSegments[formatId.key]?.let { return it }
        }
        val fromDisk = readFromDiskSafe(initKey(formatId)) ?: return null
        synchronized(lock) {
            val prev = initSegments.put(formatId.key, fromDisk)
            formatIds[formatId.key] = formatId
            currentMemoryBytes += fromDisk.size - (prev?.size ?: 0)
            evictIfNeeded(protectInit = true)
        }
        return fromDisk
    }

    fun putSegment(segment: CachedSabrSegment) {
        if (segment.bytes.isEmpty()) return
        synchronized(lock) {
            val fmtKey = segment.formatId.key
            val segKey = segmentKey(segment.formatId, segment.segmentNum)
            val map = segmentsByFormat.getOrPut(fmtKey) { TreeMap() }
            val prev = map.put(segment.segmentNum, segment)
            formatIds[fmtKey] = segment.formatId
            currentMemoryBytes += segment.bytes.size - (prev?.bytes?.size ?: 0)
            lruOrder[segKey] = segment.bytes.size
            evictIfNeeded(protectInit = false)
        }
        writeToDiskSafe(segmentKey(segment.formatId, segment.segmentNum), encodeSegmentEnvelope(segment))
    }

    fun getSegment(formatId: SabrFormatId, segmentNum: Int): CachedSabrSegment? {
        synchronized(lock) {
            val seg = segmentsByFormat[formatId.key]?.get(segmentNum)
            if (seg != null) {
                lruOrder[segmentKey(formatId, segmentNum)] = seg.bytes.size
                return seg
            }
        }
        val raw = readFromDiskSafe(segmentKey(formatId, segmentNum)) ?: return null
        val restored = decodeSegmentEnvelope(formatId, segmentNum, raw) ?: return null
        synchronized(lock) {
            val fmtKey = formatId.key
            val segKey = segmentKey(formatId, segmentNum)
            val map = segmentsByFormat.getOrPut(fmtKey) { TreeMap() }
            val prev = map.put(segmentNum, restored)
            formatIds[fmtKey] = formatId
            currentMemoryBytes += restored.bytes.size - (prev?.bytes?.size ?: 0)
            lruOrder[segKey] = restored.bytes.size
            evictIfNeeded(protectInit = false)
        }
        return restored
    }

    fun restoreFromDisk(knownFormatIds: List<SabrFormatId>): Int {
        val cache = diskCache ?: return 0
        if (knownFormatIds.isEmpty()) return 0
        val prefix = "sabr:$videoId:"
        val byItagAndHash = HashMap<String, SabrFormatId>(knownFormatIds.size)
        for (fmt in knownFormatIds) {
            byItagAndHash["${fmt.itag}:${xtagsHash(fmt.xtags)}"] = fmt
        }
        val keys = runCatching { cache.keys.filter { it.startsWith(prefix) } }.getOrNull() ?: return 0
        var restoredCount = 0
        var restoredMediaBytes = 0L
        for (key in keys) {
            val suffix = key.removePrefix(prefix)
            val parts = suffix.split(':')
            if (parts.size < 3) continue
            val fmtId = byItagAndHash["${parts[0]}:${parts[1]}"] ?: continue
            if (parts.size == 3 && parts[2] == "init") {
                if (getInitSegment(fmtId) != null) restoredCount++
            } else if (parts.size == 4 && parts[2] == "seg") {
                if (restoredMediaBytes >= MAX_RESTORE_MEDIA_BYTES) continue
                val segNum = parts[3].toIntOrNull() ?: continue
                val restored = getSegment(fmtId, segNum)
                if (restored != null) {
                    restoredCount++
                    restoredMediaBytes += restored.bytes.size
                }
            }
        }
        return restoredCount
    }

    fun findContiguousSegmentsFrom(formatId: SabrFormatId, positionMs: Long): List<CachedSabrSegment> {
        synchronized(lock) {
            val map = segmentsByFormat[formatId.key] ?: return emptyList()
            val startSeg = map.values.firstOrNull { seg ->
                positionMs in seg.startMs until (seg.startMs + seg.durationMs)
            } ?: if (positionMs == 0L) {
                map.values.firstOrNull { it.startMs <= 500L }
            } else {
                null
            } ?: return emptyList()

            val result = ArrayList<CachedSabrSegment>(4)
            var expectedSegNum = startSeg.segmentNum
            for (seg in map.tailMap(startSeg.segmentNum, true).values) {
                if (seg.segmentNum != expectedSegNum) break
                result.add(seg)
                lruOrder[segmentKey(formatId, seg.segmentNum)] = seg.bytes.size
                expectedSegNum++
            }
            return result
        }
    }

    fun findSegmentCovering(formatId: SabrFormatId, positionMs: Long): CachedSabrSegment? {
        synchronized(lock) {
            val map = segmentsByFormat[formatId.key] ?: return null
            for (seg in map.values) {
                val endMs = seg.startMs + seg.durationMs
                if (positionMs in seg.startMs until endMs) {
                    lruOrder[segmentKey(formatId, seg.segmentNum)] = seg.bytes.size
                    return seg
                }
            }
            return null
        }
    }

    fun dropSegmentsAfter(formatId: SabrFormatId, afterPositionMs: Long) {
        synchronized(lock) {
            val fmtKey = formatId.key
            val map = segmentsByFormat[fmtKey] ?: return
            val iter = map.entries.iterator()
            while (iter.hasNext()) {
                val entry = iter.next()
                val seg = entry.value
                if (seg.startMs + seg.durationMs > afterPositionMs) {
                    currentMemoryBytes -= seg.bytes.size
                    lruOrder.remove(segmentKey(formatId, seg.segmentNum))
                    iter.remove()
                }
            }
            if (map.isEmpty()) {
                segmentsByFormat.remove(fmtKey)
            }
        }
    }

    fun buildBufferedRanges(onlyFormatKeys: Set<String>? = null): List<SabrBufferedRange> {
        synchronized(lock) {
            val result = ArrayList<SabrBufferedRange>()
            for ((fmtKey, map) in segmentsByFormat) {
                if (onlyFormatKeys != null && fmtKey !in onlyFormatKeys) continue
                if (map.isEmpty()) continue
                val fmtId = formatIds[fmtKey] ?: continue

                var runStartSeg: CachedSabrSegment? = null
                var runEndSeg: CachedSabrSegment? = null
                var runDurationMs = 0L

                for (seg in map.values) {
                    if (runStartSeg == null) {
                        runStartSeg = seg
                        runEndSeg = seg
                        runDurationMs = seg.durationMs
                    } else if (seg.segmentNum == runEndSeg!!.segmentNum + 1) {
                        runEndSeg = seg
                        runDurationMs += seg.durationMs
                    } else {
                        result.add(
                            SabrBufferedRange(
                                formatId = fmtId,
                                startTimeMs = runStartSeg.startMs,
                                durationMs = runDurationMs,
                                startSegmentIndex = runStartSeg.segmentNum,
                                endSegmentIndex = runEndSeg.segmentNum,
                            ),
                        )
                        runStartSeg = seg
                        runEndSeg = seg
                        runDurationMs = seg.durationMs
                    }
                }
                if (runStartSeg != null && runEndSeg != null) {
                    result.add(
                        SabrBufferedRange(
                            formatId = fmtId,
                            startTimeMs = runStartSeg.startMs,
                            durationMs = runDurationMs,
                            startSegmentIndex = runStartSeg.segmentNum,
                            endSegmentIndex = runEndSeg.segmentNum,
                        ),
                    )
                }
            }
            return result
        }
    }

    fun totalMemoryBytes(): Long = synchronized(lock) { currentMemoryBytes }

    fun clear() {
        synchronized(lock) {
            initSegments.clear()
            segmentsByFormat.clear()
            formatIds.clear()
            lruOrder.clear()
            currentMemoryBytes = 0L
        }
    }

    fun initKey(formatId: SabrFormatId): String =
        "sabr:$videoId:${formatId.itag}:${xtagsHash(formatId.xtags)}:init"

    fun segmentKey(formatId: SabrFormatId, segmentNum: Int): String =
        "sabr:$videoId:${formatId.itag}:${xtagsHash(formatId.xtags)}:seg:$segmentNum"

    private fun evictIfNeeded(protectInit: Boolean) {
        if (currentMemoryBytes <= maxMemoryBytes) return
        val iter = lruOrder.entries.iterator()
        while (currentMemoryBytes > maxMemoryBytes && iter.hasNext()) {
            val (key, size) = iter.next()
            iter.remove()
            removeByKey(key)
            currentMemoryBytes = (currentMemoryBytes - size).coerceAtLeast(0L)
        }
        if (!protectInit && currentMemoryBytes > maxMemoryBytes) {
            val initIter = initSegments.entries.iterator()
            while (currentMemoryBytes > maxMemoryBytes && initIter.hasNext()) {
                val entry = initIter.next()
                currentMemoryBytes = (currentMemoryBytes - entry.value.size).coerceAtLeast(0L)
                initIter.remove()
            }
        }
    }

    private fun removeByKey(segKey: String) {
        val segNum = segKey.substringAfterLast(':').toIntOrNull() ?: return
        for (map in segmentsByFormat.values) {
            val removed = map.remove(segNum)
            if (removed != null && segmentKey(removed.formatId, segNum) == segKey) {
                return
            } else if (removed != null) {
                map[segNum] = removed
            }
        }
    }

    private fun writeToDiskSafe(key: String, bytes: ByteArray) {
        val cache = diskCache ?: return
        runCatching {
            val span = cache.startReadWriteNonBlocking(key, 0L, bytes.size.toLong()) ?: return
            var file: java.io.File? = null
            try {
                if (!span.isCached) {
                    val startedFile = cache.startFile(key, 0L, bytes.size.toLong())
                    file = startedFile
                    FileOutputStream(startedFile).use { it.write(bytes) }
                    val mutations = ContentMetadataMutations()
                    ContentMetadataMutations.setContentLength(mutations, bytes.size.toLong())
                    cache.applyContentMetadataMutations(key, mutations)
                    cache.commitFile(startedFile, bytes.size.toLong())
                    file = null
                }
            } catch (_: Throwable) {
                file?.delete()
            } finally {
                if (!span.isCached) {
                    cache.releaseHoleSpan(span)
                }
            }
        }
    }

    private fun readFromDiskSafe(key: String): ByteArray? {
        val cache = diskCache ?: return null
        return runCatching {
            val candidate = cache.getCachedSpans(key).firstOrNull { it.position == 0L && it.isCached } ?: return null
            val span = cache.startReadWriteNonBlocking(key, 0L, candidate.length.coerceAtLeast(1L)) ?: return null
            try {
                if (!span.isCached) return null
                val file = span.file ?: return null
                if (!file.exists()) return null
                file.readBytes().takeIf { it.isNotEmpty() }
            } catch (_: Throwable) {
                null
            } finally {
                if (!span.isCached) {
                    cache.releaseHoleSpan(span)
                }
            }
        }.getOrNull()
    }

    private fun encodeSegmentEnvelope(segment: CachedSabrSegment): ByteArray {
        val buf = ByteBuffer.allocate(SEGMENT_ENVELOPE_HEADER_BYTES + segment.bytes.size)
        buf.putInt(SEGMENT_ENVELOPE_MAGIC)
        buf.putLong(segment.startMs)
        buf.putLong(segment.durationMs)
        buf.put(segment.bytes)
        return buf.array()
    }

    private fun decodeSegmentEnvelope(
        formatId: SabrFormatId,
        segmentNum: Int,
        raw: ByteArray,
    ): CachedSabrSegment? {
        if (raw.size <= SEGMENT_ENVELOPE_HEADER_BYTES) return null
        val buf = ByteBuffer.wrap(raw)
        if (buf.int != SEGMENT_ENVELOPE_MAGIC) return null
        val startMs = buf.long
        val durationMs = buf.long
        val payload = ByteArray(raw.size - SEGMENT_ENVELOPE_HEADER_BYTES)
        buf.get(payload)
        return CachedSabrSegment(
            formatId = formatId,
            segmentNum = segmentNum,
            startMs = startMs,
            durationMs = durationMs,
            timeRange = null,
            bytes = payload,
        )
    }

    companion object {
        const val DEFAULT_MAX_MEMORY_BYTES = 16L * 1024L * 1024L
        const val MAX_RESTORE_MEDIA_BYTES = 2L * 1024L * 1024L
        private const val SEGMENT_ENVELOPE_MAGIC = 0x53423031
        private const val SEGMENT_ENVELOPE_HEADER_BYTES = 20

        fun xtagsHash(xtags: String?): String {
            if (xtags.isNullOrEmpty()) return "0"
            return Integer.toHexString(xtags.hashCode())
        }
    }
}
