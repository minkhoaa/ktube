package com.ktuber.mediaengine.sabr.wire

import java.io.IOException
import java.io.InputStream

object UmpPartId {
    const val UNKNOWN = 0
    const val ONESIE_HEADER = 10
    const val ONESIE_DATA = 11
    const val ONESIE_ENCRYPTED_MEDIA = 12
    const val MEDIA_HEADER = 20
    const val MEDIA = 21
    const val MEDIA_END = 22
    const val CONFIG = 30
    const val LIVE_METADATA = 31
    const val HOSTNAME_CHANGE_HINT_DEPRECATED = 32
    const val LIVE_METADATA_PROMISE = 33
    const val LIVE_METADATA_PROMISE_CANCELLATION = 34
    const val NEXT_REQUEST_POLICY = 35
    const val USTREAMER_VIDEO_AND_FORMAT_METADATA = 36
    const val FORMAT_SELECTION_CONFIG = 37
    const val USTREAMER_SELECTED_MEDIA_STREAM = 38
    const val FORMAT_INITIALIZATION_METADATA = 42
    const val SABR_REDIRECT = 43
    const val SABR_ERROR = 44
    const val SABR_SEEK = 45
    const val RELOAD_PLAYER_RESPONSE = 46
    const val PLAYBACK_START_POLICY = 47
    const val ALLOWED_CACHED_FORMATS = 48
    const val START_BW_SAMPLING_HINT = 49
    const val PAUSE_BW_SAMPLING_HINT = 50
    const val SELECTABLE_FORMATS = 51
    const val REQUEST_IDENTIFIER = 52
    const val REQUEST_CANCELLATION_POLICY = 53
    const val ONESIE_PREFETCH_REJECTION = 54
    const val TIMELINE_CONTEXT = 55
    const val REQUEST_PIPELINING = 56
    const val SABR_CONTEXT_UPDATE = 57
    const val STREAM_PROTECTION_STATUS = 58
    const val SABR_CONTEXT_SENDING_POLICY = 59
    const val LAWNMOWER_POLICY = 60
    const val SABR_ACK = 61
    const val END_OF_TRACK = 62
    const val CACHE_LOAD_POLICY = 63
    const val LAWNMOWER_MESSAGING_POLICY = 64
    const val PREWARM_CONNECTION = 65
    const val PLAYBACK_DEBUG_INFO = 66
    const val SNACKBAR_MESSAGE = 67
    const val NETWORK_TIMING = 68
    const val CUEPOINT_LIST = 69
    const val STITCHED_REGIONS_OF_INTEREST = 70
    const val STITCHED_SEGMENTS_METADATA_LIST = 71
    const val PROBE_SUCCESS = 72
}

data class UmpVarIntResult(val value: Long, val nextOffset: Int)

interface UmpPartListener {
    fun onPart(partType: Int, data: ByteArray, offset: Int, length: Int)

    fun onPartialPart(
        partType: Int,
        chunk: ByteArray,
        chunkOffset: Int,
        chunkLength: Int,
        partOffset: Long,
        totalSize: Long,
    ): Boolean = false
}

class UmpStreamParser(
    private val listener: UmpPartListener,
    private val streamingPartTypes: Set<Int> = DEFAULT_STREAMING_PART_TYPES,
) {
    private var buf = ByteArray(0)
    private var bufStart = 0
    private var bufEnd = 0

    private var pendingType: Int = -1
    private var pendingOffset: Long = 0L
    private var pendingTotalSize: Long = 0L

    var hasTruncatedTrailingData: Boolean = false
        private set

    fun feed(chunk: ByteArray, offset: Int = 0, length: Int = chunk.size - offset) {
        if (length <= 0) return
        appendToBuffer(chunk, offset, length)
        parseAvailable()
    }

    fun finish(): Boolean {
        parseAvailable()
        val truncated = pendingType >= 0 || availableBytes() > 0
        hasTruncatedTrailingData = truncated
        return !truncated
    }

    fun reset() {
        bufStart = 0
        bufEnd = 0
        pendingType = -1
        pendingOffset = 0L
        pendingTotalSize = 0L
        hasTruncatedTrailingData = false
    }

    private fun availableBytes(): Int = bufEnd - bufStart

    private fun appendToBuffer(src: ByteArray, srcOffset: Int, length: Int) {
        val avail = availableBytes()
        if (avail == 0) {
            if (buf.size < length) {
                buf = ByteArray(maxOf(length, INITIAL_CAPACITY))
            }
            System.arraycopy(src, srcOffset, buf, 0, length)
            bufStart = 0
            bufEnd = length
            return
        }
        val neededLong = avail.toLong() + length.toLong()
        if (neededLong > MAX_BUFFERED_PART_BYTES.toLong()) {
            throw IOException(
                "UMP buffered part exceeded max size of $MAX_BUFFERED_PART_BYTES bytes (needed=$neededLong)",
            )
        }
        val needed = neededLong.toInt()
        if (bufEnd + length <= buf.size) {
            System.arraycopy(src, srcOffset, buf, bufEnd, length)
            bufEnd += length
        } else if (needed <= buf.size) {
            System.arraycopy(buf, bufStart, buf, 0, avail)
            System.arraycopy(src, srcOffset, buf, avail, length)
            bufStart = 0
            bufEnd = needed
        } else {
            var newCap = maxOf(buf.size.toLong() * 2L, INITIAL_CAPACITY.toLong())
            while (newCap < neededLong) {
                newCap = minOf(newCap * 2L, MAX_BUFFERED_PART_BYTES.toLong())
                if (newCap < neededLong && newCap == MAX_BUFFERED_PART_BYTES.toLong()) {
                    throw IOException(
                        "UMP buffered part exceeded max size of $MAX_BUFFERED_PART_BYTES bytes",
                    )
                }
            }
            val next = ByteArray(newCap.toInt())
            System.arraycopy(buf, bufStart, next, 0, avail)
            System.arraycopy(src, srcOffset, next, avail, length)
            buf = next
            bufStart = 0
            bufEnd = needed
        }
    }

    private fun parseAvailable() {
        while (true) {
            if (pendingType >= 0) {
                val avail = availableBytes()
                if (avail == 0) return
                val remaining = pendingTotalSize - pendingOffset
                val toDeliver = minOf(avail.toLong(), remaining).toInt()
                val consumed = listener.onPartialPart(
                    partType = pendingType,
                    chunk = buf,
                    chunkOffset = bufStart,
                    chunkLength = toDeliver,
                    partOffset = pendingOffset,
                    totalSize = pendingTotalSize,
                )
                if (!consumed) return
                bufStart += toDeliver
                pendingOffset += toDeliver
                if (bufStart == bufEnd) {
                    bufStart = 0
                    bufEnd = 0
                }
                if (pendingOffset == pendingTotalSize) {
                    pendingType = -1
                    pendingOffset = 0L
                    pendingTotalSize = 0L
                }
                continue
            }

            val typeResult = readVarInt(buf, bufStart, bufEnd) ?: return
            val sizeResult = readVarInt(buf, typeResult.nextOffset, bufEnd) ?: return
            val partType = typeResult.value.toInt()
            val partSize = sizeResult.value
            val payloadStart = sizeResult.nextOffset
            val availPayload = bufEnd - payloadStart

            if (partSize < 0L) {
                hasTruncatedTrailingData = true
                return
            }

            if (partType !in streamingPartTypes && partSize > MAX_BUFFERED_PART_BYTES.toLong()) {
                throw IOException(
                    "UMP non-streaming part $partType size $partSize exceeds limit $MAX_BUFFERED_PART_BYTES",
                )
            }

            if (availPayload >= partSize) {
                bufStart = payloadStart
                val len = partSize.toInt()
                if (partType in streamingPartTypes && len > 0) {
                    val streamed = listener.onPartialPart(
                        partType = partType,
                        chunk = buf,
                        chunkOffset = bufStart,
                        chunkLength = len,
                        partOffset = 0L,
                        totalSize = partSize,
                    )
                    if (!streamed) {
                        listener.onPart(partType, buf, bufStart, len)
                    }
                } else {
                    listener.onPart(partType, buf, bufStart, len)
                }
                bufStart += len
                if (bufStart == bufEnd) {
                    bufStart = 0
                    bufEnd = 0
                }
                continue
            }

            if (partType in streamingPartTypes && availPayload >= 1) {
                val streamed = listener.onPartialPart(
                    partType = partType,
                    chunk = buf,
                    chunkOffset = payloadStart,
                    chunkLength = availPayload,
                    partOffset = 0L,
                    totalSize = partSize,
                )
                if (streamed) {
                    pendingType = partType
                    pendingOffset = availPayload.toLong()
                    pendingTotalSize = partSize
                    bufStart = 0
                    bufEnd = 0
                    return
                }
            }

            return
        }
    }

    companion object {
        private const val INITIAL_CAPACITY = 4096
        const val MAX_BUFFERED_PART_BYTES = 16 * 1024 * 1024
        val DEFAULT_STREAMING_PART_TYPES: Set<Int> = setOf(UmpPartId.MEDIA)

        fun readVarInt(data: ByteArray, offset: Int, end: Int = data.size): UmpVarIntResult? {
            if (offset >= end) return null
            val firstByte = data[offset].toInt() and 0xFF
            val byteLength = when {
                firstByte < 128 -> 1
                firstByte < 192 -> 2
                firstByte < 224 -> 3
                firstByte < 240 -> 4
                else -> 5
            }
            if (offset + byteLength > end) return null

            val value: Long = when (byteLength) {
                1 -> firstByte.toLong()
                2 -> {
                    val b2 = data[offset + 1].toInt() and 0xFF
                    ((firstByte and 0x3F) or (b2 shl 6)).toLong()
                }
                3 -> {
                    val b2 = data[offset + 1].toInt() and 0xFF
                    val b3 = data[offset + 2].toInt() and 0xFF
                    ((firstByte and 0x1F) or (b2 shl 5) or (b3 shl 13)).toLong()
                }
                4 -> {
                    val b2 = data[offset + 1].toInt() and 0xFF
                    val b3 = data[offset + 2].toInt() and 0xFF
                    val b4 = data[offset + 3].toInt() and 0xFF
                    ((firstByte and 0x0F) or (b2 shl 4) or (b3 shl 12) or (b4 shl 20)).toLong()
                }
                else -> {
                    val b1 = data[offset + 1].toLong() and 0xFF
                    val b2 = data[offset + 2].toLong() and 0xFF
                    val b3 = data[offset + 3].toLong() and 0xFF
                    val b4 = data[offset + 4].toLong() and 0xFF
                    b1 or (b2 shl 8) or (b3 shl 16) or (b4 shl 24)
                }
            }
            return UmpVarIntResult(value = value, nextOffset = offset + byteLength)
        }

        fun encodeVarInt(value: Long): ByteArray {
            require(value in 0L..0xFFFF_FFFFL) { "UMP varint out of range: $value" }
            return when {
                value < 128L -> byteArrayOf(value.toByte())
                value < 16384L -> byteArrayOf(
                    (0x80L or (value and 0x3FL)).toByte(),
                    ((value shr 6) and 0xFFL).toByte(),
                )
                value < 2097152L -> byteArrayOf(
                    (0xC0L or (value and 0x1FL)).toByte(),
                    ((value shr 5) and 0xFFL).toByte(),
                    ((value shr 13) and 0xFFL).toByte(),
                )
                value < 268435456L -> byteArrayOf(
                    (0xE0L or (value and 0x0FL)).toByte(),
                    ((value shr 4) and 0xFFL).toByte(),
                    ((value shr 12) and 0xFFL).toByte(),
                    ((value shr 20) and 0xFFL).toByte(),
                )
                else -> byteArrayOf(
                    0xF0.toByte(),
                    (value and 0xFFL).toByte(),
                    ((value shr 8) and 0xFFL).toByte(),
                    ((value shr 16) and 0xFFL).toByte(),
                    ((value shr 24) and 0xFFL).toByte(),
                )
            }
        }

        fun parseStream(
            input: InputStream,
            parser: UmpStreamParser,
            bufferSize: Int = 32 * 1024,
            shouldCancel: () -> Boolean = { false },
        ): Boolean {
            val scratch = ByteArray(bufferSize)
            while (true) {
                if (shouldCancel()) return false
                val read = input.read(scratch)
                if (read < 0) break
                if (read > 0) {
                    parser.feed(scratch, 0, read)
                }
            }
            return parser.finish()
        }
    }
}
