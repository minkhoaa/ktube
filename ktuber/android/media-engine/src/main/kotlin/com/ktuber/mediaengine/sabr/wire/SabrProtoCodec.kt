package com.ktuber.mediaengine.sabr.wire

import java.io.ByteArrayOutputStream
import java.nio.charset.StandardCharsets

data class SabrFormatId(
    val itag: Int = 0,
    val lastModified: Long = 0L,
    val xtags: String? = null,
) {
    val key: String
        get() = "$itag:$lastModified:${xtags.orEmpty()}"
}

data class SabrTimeRange(
    val startTicks: Long = 0L,
    val durationTicks: Long = 0L,
    val timescale: Int = 0,
) {
    fun startMs(): Long = if (timescale > 0) (startTicks * 1_000L) / timescale else 0L
    fun durationMs(): Long = if (timescale > 0) (durationTicks * 1_000L) / timescale else 0L
}

data class SabrByteRange(
    val start: Int = 0,
    val end: Int = 0,
)

data class SabrBufferedRange(
    val formatId: SabrFormatId,
    val startTimeMs: Long,
    val durationMs: Long,
    val startSegmentIndex: Int,
    val endSegmentIndex: Int,
    val timeRange: SabrTimeRange? = null,
)

data class SabrPartialSegment(
    val formatId: SabrFormatId? = null,
    val lmt: Long = 0L,
    val sequenceNumber: Int = 0,
    val timeRange: SabrTimeRange? = null,
    val offsetFromStartOfSegment: Int = 0,
    val estimatedDurationMs: Long = 0L,
)

data class SabrVideoFormatCapability(
    val videoCodec: Int,
    val efficient: Boolean = true,
    val maxHeight: Int = 0,
    val maxWidth: Int = 0,
    val maxFramerate: Int = 0,
    val maxBitrateBps: Int = 0,
    val is10BitSupported: Boolean = false,
)

data class SabrAudioFormatCapability(
    val audioCodec: Int,
    val numChannels: Int = 0,
    val maxBitrateBps: Int = 0,
    val spatialCapabilityBitmask: Int = 0,
)

data class SabrMediaCapabilities(
    val videoFormatCapabilities: List<SabrVideoFormatCapability> = emptyList(),
    val audioFormatCapabilities: List<SabrAudioFormatCapability> = emptyList(),
    val hdrModeBitmask: Int = 0,
)

data class SabrClientAbrState(
    val timeSinceLastManualFormatSelectionMs: Long? = null,
    val lastManualDirection: Int? = null,
    val lastManualSelectedResolution: Int? = null,
    val detailedNetworkType: Int? = null,
    val clientViewportWidth: Int? = null,
    val clientViewportHeight: Int? = null,
    val stickyResolution: Int? = null,
    val clientViewportIsFlexible: Boolean = false,
    val bandwidthEstimateBytesPerSec: Long = 20_000_000L,
    val playerTimeMs: Long = 0L,
    val timeSinceLastSeekMs: Long = 0L,
    val visibility: Int = 2,
    val playbackRate: Float? = null,
    val elapsedWallTimeMs: Long = 1_000L,
    val mediaCapabilities: SabrMediaCapabilities? = null,
    val timeSinceLastActionMs: Long = 1_000L,
    val enabledTrackTypesBitfield: Int = TRACK_TYPE_VIDEO_AND_AUDIO,
    val drcEnabled: Boolean = false,
    val isPrefetch: Boolean = false,
    val audioTrackId: String? = null,
    val enableSabrHostFallback: Boolean = true,
    val supportsChangeType: Boolean = false,
) {
    companion object {
        const val TRACK_TYPE_VIDEO_AND_AUDIO = 0
        const val TRACK_TYPE_AUDIO_ONLY = 1
    }
}

data class SabrClientInfo(
    val hl: String = "vi",
    val deviceMake: String? = null,
    val deviceModel: String? = null,
    val clientName: Int,
    val clientVersion: String,
    val osName: String? = null,
    val osVersion: String? = null,
)

data class SabrContextData(
    val type: Int,
    val value: ByteArray,
)

data class SabrStreamerContext(
    val clientInfo: SabrClientInfo,
    val poToken: ByteArray? = null,
    val playbackCookie: ByteArray? = null,
    val sabrContexts: List<SabrContextData> = emptyList(),
    val unsentSabrContexts: List<Int> = emptyList(),
)

data class VideoPlaybackAbrRequest(
    val clientAbrState: SabrClientAbrState,
    val initializationFormatIds: List<SabrFormatId> = emptyList(),
    val bufferedRanges: List<SabrBufferedRange> = emptyList(),
    val mediaStartTimeMs: Long? = null,
    val videoPlaybackUstreamerConfig: ByteArray? = null,
    val partialSegments: List<SabrPartialSegment> = emptyList(),
    val selectedAudioFormatIds: List<SabrFormatId> = emptyList(),
    val selectedVideoFormatIds: List<SabrFormatId> = emptyList(),
    val streamerContext: SabrStreamerContext,
)

data class FormatInitializationMetadata(
    val videoId: String? = null,
    val formatId: SabrFormatId? = null,
    val endTimeMs: Long = 0L,
    val endSegmentNum: Long = 0L,
    val mimeType: String? = null,
    val initSegmentRange: SabrByteRange? = null,
    val indexRange: SabrByteRange? = null,
    val endTimeTicks: Long = 0L,
    val endTimeTimescale: Long = 0L,
    val clipId: String? = null,
)

data class SabrMediaHeader(
    val headerId: Int = 0,
    val videoId: String? = null,
    val itag: Int = 0,
    val lmt: Long = 0L,
    val xtags: String? = null,
    val segmentByteRangeStart: Long = 0L,
    val compressionType: Int = COMPRESSION_NONE,
    val isInitializationSegment: Boolean = false,
    val segmentNum: Int = 0,
    val bitrateBps: Long = 0L,
    val startMs: Long = 0L,
    val durationMs: Long = 0L,
    val formatId: SabrFormatId? = null,
    val segmentLengthBytes: Long = 0L,
    val timeRange: SabrTimeRange? = null,
    val segmentLmt: Long = 0L,
    val offsetFromStartOfSegment: Long = 0L,
    val partialBytesToReturn: Long = 0L,
) {
    fun resolvedStartMs(): Long {
        val tr = timeRange
        if (tr != null && tr.timescale > 0 && (tr.startTicks > 0L || startMs == 0L)) {
            return tr.startMs()
        }
        return startMs
    }

    fun resolvedDurationMs(): Long {
        val tr = timeRange
        if (tr != null && tr.timescale > 0 && tr.durationTicks > 0L) {
            return tr.durationMs()
        }
        return durationMs
    }

    fun resolvedFormatId(): SabrFormatId {
        return formatId ?: SabrFormatId(itag = itag, lastModified = lmt, xtags = xtags)
    }

    companion object {
        const val COMPRESSION_NONE = 0
        const val COMPRESSION_GZIP = 1
        const val COMPRESSION_BROTLI = 2
    }
}

data class NextRequestPolicy(
    val targetAudioReadaheadMs: Int = 0,
    val targetVideoReadaheadMs: Int = 0,
    val maxTimeSinceLastRequestMs: Int = 0,
    val backoffTimeMs: Int = 0,
    val minAudioReadaheadMs: Int = 0,
    val minVideoReadaheadMs: Int = 0,
    val playbackCookie: ByteArray? = null,
    val videoId: String? = null,
    val sendInitialSabrRequest: Boolean = false,
)

data class StreamProtectionStatus(
    val status: Int = STATUS_UNKNOWN,
    val maxRetries: Int = 0,
) {
    companion object {
        const val STATUS_UNKNOWN = 0
        const val STATUS_OK = 1
        const val STATUS_ATTESTATION_PENDING = 2
        const val STATUS_ATTESTATION_REJECTED = 3
    }
}

data class SabrRedirect(val url: String? = null)

data class SabrError(val type: String? = null, val code: Int = 0)

data class SabrSeek(
    val seekMediaTime: Long = 0L,
    val seekMediaTimescale: Int = 0,
    val seekSource: Int = 0,
) {
    fun seekTimeMs(): Long = if (seekMediaTimescale > 0) (seekMediaTime * 1_000L) / seekMediaTimescale else 0L
}

data class ReloadPlaybackContext(val reloadToken: String? = null)

data class SabrContextUpdate(
    val type: Int = 0,
    val scope: Int = 0,
    val value: ByteArray = ByteArray(0),
    val sendByDefault: Boolean = false,
    val writePolicy: Int = WRITE_POLICY_UNSPECIFIED,
) {
    companion object {
        const val WRITE_POLICY_UNSPECIFIED = 0
        const val WRITE_POLICY_OVERWRITE = 1
        const val WRITE_POLICY_KEEP_EXISTING = 2
    }
}

data class SabrContextSendingPolicy(
    val startPolicy: List<Int> = emptyList(),
    val stopPolicy: List<Int> = emptyList(),
    val discardPolicy: List<Int> = emptyList(),
)

object SabrProtoCodec {
    private const val WIRE_VARINT = 0
    private const val WIRE_64BIT = 1
    private const val WIRE_BYTES = 2
    private const val WIRE_32BIT = 5

    fun encodeVideoPlaybackAbrRequest(req: VideoPlaybackAbrRequest): ByteArray {
        val out = ProtoWriter()
        out.writeMessage(1, encodeClientAbrState(req.clientAbrState))
        for (fmt in req.initializationFormatIds) {
            out.writeMessage(2, encodeFormatId(fmt))
        }
        for (br in req.bufferedRanges) {
            out.writeMessage(3, encodeBufferedRange(br))
        }
        req.mediaStartTimeMs?.let { out.writeVarintField(4, it) }
        req.videoPlaybackUstreamerConfig?.takeIf { it.isNotEmpty() }?.let { out.writeBytes(5, it) }
        for (ps in req.partialSegments) {
            out.writeMessage(6, encodePartialSegment(ps))
        }
        for (fmt in req.selectedAudioFormatIds) {
            out.writeMessage(16, encodeFormatId(fmt))
        }
        for (fmt in req.selectedVideoFormatIds) {
            out.writeMessage(17, encodeFormatId(fmt))
        }
        out.writeMessage(19, encodeStreamerContext(req.streamerContext))
        return out.toByteArray()
    }

    fun encodeFormatId(fmt: SabrFormatId): ByteArray {
        val out = ProtoWriter()
        if (fmt.itag != 0) out.writeVarintField(1, fmt.itag.toLong())
        if (fmt.lastModified != 0L) out.writeVarintField(2, fmt.lastModified)
        if (!fmt.xtags.isNullOrEmpty()) out.writeString(3, fmt.xtags)
        return out.toByteArray()
    }

    fun encodeTimeRange(tr: SabrTimeRange): ByteArray {
        val out = ProtoWriter()
        out.writeVarintField(1, tr.startTicks)
        out.writeVarintField(2, tr.durationTicks)
        out.writeVarintField(3, tr.timescale.toLong())
        return out.toByteArray()
    }

    fun encodeBufferedRange(br: SabrBufferedRange): ByteArray {
        val out = ProtoWriter()
        out.writeMessage(1, encodeFormatId(br.formatId))
        out.writeVarintField(2, br.startTimeMs)
        out.writeVarintField(3, br.durationMs)
        out.writeVarintField(4, br.startSegmentIndex.toLong())
        out.writeVarintField(5, br.endSegmentIndex.toLong())
        br.timeRange?.let { out.writeMessage(6, encodeTimeRange(it)) }
        return out.toByteArray()
    }

    fun encodePartialSegment(ps: SabrPartialSegment): ByteArray {
        val out = ProtoWriter()
        ps.formatId?.let { out.writeMessage(1, encodeFormatId(it)) }
        if (ps.lmt != 0L) out.writeVarintField(2, ps.lmt)
        if (ps.sequenceNumber != 0) out.writeVarintField(3, ps.sequenceNumber.toLong())
        ps.timeRange?.let { out.writeMessage(4, encodeTimeRange(it)) }
        if (ps.offsetFromStartOfSegment != 0) out.writeVarintField(5, ps.offsetFromStartOfSegment.toLong())
        if (ps.estimatedDurationMs != 0L) out.writeVarintField(6, ps.estimatedDurationMs)
        return out.toByteArray()
    }

    fun encodeMediaCapabilities(caps: SabrMediaCapabilities): ByteArray {
        val out = ProtoWriter()
        for (vc in caps.videoFormatCapabilities) {
            val v = ProtoWriter()
            v.writeVarintField(1, vc.videoCodec.toLong())
            v.writeBool(2, vc.efficient)
            if (vc.maxHeight > 0) v.writeVarintField(3, vc.maxHeight.toLong())
            if (vc.maxWidth > 0) v.writeVarintField(4, vc.maxWidth.toLong())
            if (vc.maxFramerate > 0) v.writeVarintField(11, vc.maxFramerate.toLong())
            if (vc.maxBitrateBps > 0) v.writeVarintField(12, vc.maxBitrateBps.toLong())
            v.writeBool(15, vc.is10BitSupported)
            out.writeMessage(1, v.toByteArray())
        }
        for (ac in caps.audioFormatCapabilities) {
            val a = ProtoWriter()
            a.writeVarintField(1, ac.audioCodec.toLong())
            if (ac.numChannels > 0) a.writeVarintField(2, ac.numChannels.toLong())
            if (ac.maxBitrateBps > 0) a.writeVarintField(3, ac.maxBitrateBps.toLong())
            a.writeVarintField(6, ac.spatialCapabilityBitmask.toLong())
            out.writeMessage(2, a.toByteArray())
        }
        if (caps.hdrModeBitmask != 0) {
            out.writeVarintField(5, caps.hdrModeBitmask.toLong())
        }
        return out.toByteArray()
    }

    fun encodeClientAbrState(state: SabrClientAbrState): ByteArray {
        val out = ProtoWriter()
        state.timeSinceLastManualFormatSelectionMs?.let { out.writeVarintField(13, it) }
        state.lastManualDirection?.let { out.writeSint32(14, it) }
        state.lastManualSelectedResolution?.let { out.writeVarintField(16, it.toLong()) }
        state.detailedNetworkType?.let { out.writeVarintField(17, it.toLong()) }
        state.clientViewportWidth?.let { out.writeVarintField(18, it.toLong()) }
        state.clientViewportHeight?.let { out.writeVarintField(19, it.toLong()) }
        state.stickyResolution?.let { out.writeVarintField(21, it.toLong()) }
        out.writeBool(22, state.clientViewportIsFlexible)
        out.writeVarintField(23, state.bandwidthEstimateBytesPerSec)
        out.writeVarintField(28, state.playerTimeMs)
        out.writeVarintField(29, state.timeSinceLastSeekMs)
        out.writeVarintField(34, state.visibility.toLong())
        state.playbackRate?.let { out.writeFloat(35, it) }
        out.writeVarintField(36, state.elapsedWallTimeMs)
        state.mediaCapabilities?.let { out.writeMessage(38, encodeMediaCapabilities(it)) }
        out.writeVarintField(39, state.timeSinceLastActionMs)
        out.writeVarintField(40, state.enabledTrackTypesBitfield.toLong())
        out.writeBool(46, state.drcEnabled)
        if (state.isPrefetch) out.writeBool(61, true)
        state.audioTrackId?.takeIf { it.isNotEmpty() }?.let { out.writeString(69, it) }
        out.writeBool(71, state.enableSabrHostFallback)
        out.writeBool(85, state.supportsChangeType)
        return out.toByteArray()
    }

    fun encodeStreamerContext(ctx: SabrStreamerContext): ByteArray {
        val out = ProtoWriter()
        val ci = ProtoWriter()
        ci.writeString(1, ctx.clientInfo.hl)
        ctx.clientInfo.deviceMake?.takeIf { it.isNotEmpty() }?.let { ci.writeString(12, it) }
        ctx.clientInfo.deviceModel?.takeIf { it.isNotEmpty() }?.let { ci.writeString(13, it) }
        ci.writeVarintField(16, ctx.clientInfo.clientName.toLong())
        ci.writeString(17, ctx.clientInfo.clientVersion)
        ctx.clientInfo.osName?.takeIf { it.isNotEmpty() }?.let { ci.writeString(18, it) }
        ctx.clientInfo.osVersion?.takeIf { it.isNotEmpty() }?.let { ci.writeString(19, it) }
        out.writeMessage(1, ci.toByteArray())

        ctx.poToken?.takeIf { it.isNotEmpty() }?.let { out.writeBytes(2, it) }
        ctx.playbackCookie?.takeIf { it.isNotEmpty() }?.let { out.writeBytes(3, it) }
        for (sc in ctx.sabrContexts) {
            val s = ProtoWriter()
            s.writeVarintField(1, sc.type.toLong())
            s.writeBytes(2, sc.value)
            out.writeMessage(5, s.toByteArray())
        }
        for (unsent in ctx.unsentSabrContexts) {
            out.writeVarintField(6, unsent.toLong())
        }
        return out.toByteArray()
    }

    fun decodeEndOfTrackFormatId(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrFormatId? {
        if (length <= 0) return null
        return runCatching {
            val r = ProtoReader(data, offset, offset + length)
            var nested: SabrFormatId? = null
            var directItag = 0
            var directLmt = 0L
            var directXtags: String? = null
            while (r.hasMore()) {
                val tag = r.readVarint()
                val fieldNum = (tag ushr 3).toInt()
                val wireType = (tag and 0x7L).toInt()
                when (fieldNum) {
                    1 -> when (wireType) {
                        WIRE_BYTES -> {
                            val slice = r.readSlice()
                            nested = decodeFormatId(data, slice.first, slice.second)
                        }
                        WIRE_VARINT -> directItag = r.readVarint().toInt()
                        else -> r.skip(wireType)
                    }
                    2 -> if (wireType == WIRE_VARINT) directLmt = r.readVarint() else r.skip(wireType)
                    3 -> if (wireType == WIRE_BYTES) directXtags = r.readString() else r.skip(wireType)
                    else -> r.skip(wireType)
                }
            }
            when {
                nested != null && nested.itag > 0 -> nested
                directItag > 0 -> SabrFormatId(itag = directItag, lastModified = directLmt, xtags = directXtags)
                else -> null
            }
        }.getOrNull()
    }

    fun decodeFormatId(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): SabrFormatId {
        var itag = 0
        var lastModified = 0L
        var xtags: String? = null
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) itag = r.readVarint().toInt() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) lastModified = r.readVarint() else r.skip(wireType)
                3 -> if (wireType == WIRE_BYTES) xtags = r.readString() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrFormatId(itag = itag, lastModified = lastModified, xtags = xtags)
    }

    fun decodeTimeRange(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): SabrTimeRange {
        var startTicks = 0L
        var durationTicks = 0L
        var timescale = 0
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) startTicks = r.readVarint() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) durationTicks = r.readVarint() else r.skip(wireType)
                3 -> if (wireType == WIRE_VARINT) timescale = r.readVarint().toInt() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrTimeRange(startTicks = startTicks, durationTicks = durationTicks, timescale = timescale)
    }

    private fun decodeByteRange(data: ByteArray, offset: Int, length: Int): SabrByteRange {
        var start = 0
        var end = 0
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                3 -> if (wireType == WIRE_VARINT) start = r.readVarint().toInt() else r.skip(wireType)
                4 -> if (wireType == WIRE_VARINT) end = r.readVarint().toInt() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrByteRange(start = start, end = end)
    }

    fun decodeFormatInitializationMetadata(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): FormatInitializationMetadata {
        var videoId: String? = null
        var formatId: SabrFormatId? = null
        var endTimeMs = 0L
        var endSegmentNum = 0L
        var mimeType: String? = null
        var initRange: SabrByteRange? = null
        var indexRange: SabrByteRange? = null
        var endTimeTicks = 0L
        var endTimeTimescale = 0L
        var clipId: String? = null
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_BYTES) videoId = r.readString() else r.skip(wireType)
                2 -> if (wireType == WIRE_BYTES) {
                    val slice = r.readSlice()
                    formatId = decodeFormatId(data, slice.first, slice.second)
                } else r.skip(wireType)
                3 -> if (wireType == WIRE_VARINT) endTimeMs = r.readVarint() else r.skip(wireType)
                4 -> if (wireType == WIRE_VARINT) endSegmentNum = r.readVarint() else r.skip(wireType)
                5 -> if (wireType == WIRE_BYTES) mimeType = r.readString() else r.skip(wireType)
                6 -> if (wireType == WIRE_BYTES) {
                    val slice = r.readSlice()
                    initRange = decodeByteRange(data, slice.first, slice.second)
                } else r.skip(wireType)
                7 -> if (wireType == WIRE_BYTES) {
                    val slice = r.readSlice()
                    indexRange = decodeByteRange(data, slice.first, slice.second)
                } else r.skip(wireType)
                9 -> if (wireType == WIRE_VARINT) endTimeTicks = r.readVarint() else r.skip(wireType)
                10 -> if (wireType == WIRE_VARINT) endTimeTimescale = r.readVarint() else r.skip(wireType)
                11 -> if (wireType == WIRE_BYTES) clipId = r.readString() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return FormatInitializationMetadata(
            videoId = videoId,
            formatId = formatId,
            endTimeMs = endTimeMs,
            endSegmentNum = endSegmentNum,
            mimeType = mimeType,
            initSegmentRange = initRange,
            indexRange = indexRange,
            endTimeTicks = endTimeTicks,
            endTimeTimescale = endTimeTimescale,
            clipId = clipId,
        )
    }

    fun decodeMediaHeader(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrMediaHeader {
        var headerId = 0
        var videoId: String? = null
        var itag = 0
        var lmt = 0L
        var xtags: String? = null
        var segByteStart = 0L
        var compressionType = 0
        var isInit = false
        var segmentNum = 0
        var bitrateBps = 0L
        var startMs = 0L
        var durationMs = 0L
        var formatId: SabrFormatId? = null
        var segLenBytes = 0L
        var timeRange: SabrTimeRange? = null
        var segLmt = 0L
        var offsetFromStart = 0L
        var partialBytes = 0L
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) headerId = r.readVarint().toInt() else r.skip(wireType)
                2 -> if (wireType == WIRE_BYTES) videoId = r.readString() else r.skip(wireType)
                3 -> if (wireType == WIRE_VARINT) itag = r.readVarint().toInt() else r.skip(wireType)
                4 -> if (wireType == WIRE_VARINT) lmt = r.readVarint() else r.skip(wireType)
                5 -> if (wireType == WIRE_BYTES) xtags = r.readString() else r.skip(wireType)
                6 -> if (wireType == WIRE_VARINT) segByteStart = r.readVarint() else r.skip(wireType)
                7 -> if (wireType == WIRE_VARINT) compressionType = r.readVarint().toInt() else r.skip(wireType)
                8 -> if (wireType == WIRE_VARINT) isInit = r.readVarint() != 0L else r.skip(wireType)
                9 -> if (wireType == WIRE_VARINT) segmentNum = r.readVarint().toInt() else r.skip(wireType)
                10 -> if (wireType == WIRE_VARINT) bitrateBps = r.readVarint() else r.skip(wireType)
                11 -> if (wireType == WIRE_VARINT) startMs = r.readVarint() else r.skip(wireType)
                12 -> if (wireType == WIRE_VARINT) durationMs = r.readVarint() else r.skip(wireType)
                13 -> if (wireType == WIRE_BYTES) {
                    val slice = r.readSlice()
                    formatId = decodeFormatId(data, slice.first, slice.second)
                } else r.skip(wireType)
                14 -> if (wireType == WIRE_VARINT) segLenBytes = r.readVarint() else r.skip(wireType)
                15 -> if (wireType == WIRE_BYTES) {
                    val slice = r.readSlice()
                    timeRange = decodeTimeRange(data, slice.first, slice.second)
                } else r.skip(wireType)
                16 -> if (wireType == WIRE_VARINT) segLmt = r.readVarint() else r.skip(wireType)
                17 -> if (wireType == WIRE_VARINT) offsetFromStart = r.readVarint() else r.skip(wireType)
                18 -> if (wireType == WIRE_VARINT) partialBytes = r.readVarint() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrMediaHeader(
            headerId = headerId,
            videoId = videoId,
            itag = itag,
            lmt = lmt,
            xtags = xtags,
            segmentByteRangeStart = segByteStart,
            compressionType = compressionType,
            isInitializationSegment = isInit,
            segmentNum = segmentNum,
            bitrateBps = bitrateBps,
            startMs = startMs,
            durationMs = durationMs,
            formatId = formatId,
            segmentLengthBytes = segLenBytes,
            timeRange = timeRange,
            segmentLmt = segLmt,
            offsetFromStartOfSegment = offsetFromStart,
            partialBytesToReturn = partialBytes,
        )
    }

    fun decodeNextRequestPolicy(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): NextRequestPolicy {
        var targetAudio = 0
        var targetVideo = 0
        var maxSinceLast = 0
        var backoffMs = 0
        var minAudio = 0
        var minVideo = 0
        var cookie: ByteArray? = null
        var videoId: String? = null
        var sendInitial = false
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) targetAudio = r.readVarint().toInt() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) targetVideo = r.readVarint().toInt() else r.skip(wireType)
                3 -> if (wireType == WIRE_VARINT) maxSinceLast = r.readVarint().toInt() else r.skip(wireType)
                4 -> if (wireType == WIRE_VARINT) backoffMs = r.readVarint().toInt() else r.skip(wireType)
                5 -> if (wireType == WIRE_VARINT) minAudio = r.readVarint().toInt() else r.skip(wireType)
                6 -> if (wireType == WIRE_VARINT) minVideo = r.readVarint().toInt() else r.skip(wireType)
                7 -> if (wireType == WIRE_BYTES) cookie = r.readBytes() else r.skip(wireType)
                8 -> if (wireType == WIRE_BYTES) videoId = r.readString() else r.skip(wireType)
                9 -> if (wireType == WIRE_VARINT) sendInitial = r.readVarint() != 0L else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return NextRequestPolicy(
            targetAudioReadaheadMs = targetAudio,
            targetVideoReadaheadMs = targetVideo,
            maxTimeSinceLastRequestMs = maxSinceLast,
            backoffTimeMs = backoffMs,
            minAudioReadaheadMs = minAudio,
            minVideoReadaheadMs = minVideo,
            playbackCookie = cookie,
            videoId = videoId,
            sendInitialSabrRequest = sendInitial,
        )
    }

    fun decodeStreamProtectionStatus(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): StreamProtectionStatus {
        var status = 0
        var maxRetries = 0
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) status = r.readVarint().toInt() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) maxRetries = r.readVarint().toInt() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return StreamProtectionStatus(status = status, maxRetries = maxRetries)
    }

    fun decodeSabrRedirect(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrRedirect {
        var url: String? = null
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            if (fieldNum == 1 && wireType == WIRE_BYTES) {
                url = r.readString()
            } else {
                r.skip(wireType)
            }
        }
        return SabrRedirect(url = url)
    }

    fun decodeSabrError(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrError {
        var type: String? = null
        var code = 0
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_BYTES) type = r.readString() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) code = r.readVarint().toInt() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrError(type = type, code = code)
    }

    fun decodeSabrSeek(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrSeek {
        var time = 0L
        var timescale = 0
        var source = 0
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) time = r.readVarint() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) timescale = r.readVarint().toInt() else r.skip(wireType)
                3 -> if (wireType == WIRE_VARINT) source = r.readVarint().toInt() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrSeek(seekMediaTime = time, seekMediaTimescale = timescale, seekSource = source)
    }

    fun decodeReloadPlaybackContext(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): ReloadPlaybackContext {
        var token: String? = null
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            if (fieldNum == 1 && wireType == WIRE_BYTES) {
                val slice = r.readSlice()
                val inner = ProtoReader(data, slice.first, slice.first + slice.second)
                while (inner.hasMore()) {
                    val itag = inner.readVarint()
                    val ifield = (itag ushr 3).toInt()
                    val iwire = (itag and 0x7L).toInt()
                    if (ifield == 1 && iwire == WIRE_BYTES) {
                        token = inner.readString()
                    } else {
                        inner.skip(iwire)
                    }
                }
            } else {
                r.skip(wireType)
            }
        }
        return ReloadPlaybackContext(reloadToken = token)
    }

    fun decodeSabrContextUpdate(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrContextUpdate {
        var type = 0
        var scope = 0
        var value = ByteArray(0)
        var sendByDefault = false
        var writePolicy = 0
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> if (wireType == WIRE_VARINT) type = r.readVarint().toInt() else r.skip(wireType)
                2 -> if (wireType == WIRE_VARINT) scope = r.readVarint().toInt() else r.skip(wireType)
                3 -> if (wireType == WIRE_BYTES) value = r.readBytes() else r.skip(wireType)
                4 -> if (wireType == WIRE_VARINT) sendByDefault = r.readVarint() != 0L else r.skip(wireType)
                5 -> if (wireType == WIRE_VARINT) writePolicy = r.readVarint().toInt() else r.skip(wireType)
                else -> r.skip(wireType)
            }
        }
        return SabrContextUpdate(
            type = type,
            scope = scope,
            value = value,
            sendByDefault = sendByDefault,
            writePolicy = writePolicy,
        )
    }

    fun decodeSabrContextSendingPolicy(
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): SabrContextSendingPolicy {
        val start = ArrayList<Int>()
        val stop = ArrayList<Int>()
        val discard = ArrayList<Int>()
        val r = ProtoReader(data, offset, offset + length)
        while (r.hasMore()) {
            val tag = r.readVarint()
            val fieldNum = (tag ushr 3).toInt()
            val wireType = (tag and 0x7L).toInt()
            when (fieldNum) {
                1 -> readPackedOrSingleInt(r, wireType, start)
                2 -> readPackedOrSingleInt(r, wireType, stop)
                3 -> readPackedOrSingleInt(r, wireType, discard)
                else -> r.skip(wireType)
            }
        }
        return SabrContextSendingPolicy(startPolicy = start, stopPolicy = stop, discardPolicy = discard)
    }

    private fun readPackedOrSingleInt(r: ProtoReader, wireType: Int, target: MutableList<Int>) {
        when (wireType) {
            WIRE_VARINT -> target.add(r.readVarint().toInt())
            WIRE_BYTES -> {
                val slice = r.readSlice()
                val packed = ProtoReader(r.data, slice.first, slice.first + slice.second)
                while (packed.hasMore()) {
                    target.add(packed.readVarint().toInt())
                }
            }
            else -> r.skip(wireType)
        }
    }

    internal class ProtoWriter {
        private val out = ByteArrayOutputStream(128)

        fun writeVarintField(fieldNumber: Int, value: Long) {
            writeVarint(((fieldNumber shl 3) or WIRE_VARINT).toLong())
            writeVarint(value)
        }

        fun writeSint32(fieldNumber: Int, value: Int) {
            val zigzag = (value shl 1) xor (value shr 31)
            writeVarintField(fieldNumber, zigzag.toLong() and 0xFFFF_FFFFL)
        }

        fun writeBool(fieldNumber: Int, value: Boolean) {
            writeVarintField(fieldNumber, if (value) 1L else 0L)
        }

        fun writeFloat(fieldNumber: Int, value: Float) {
            writeVarint(((fieldNumber shl 3) or WIRE_32BIT).toLong())
            val bits = java.lang.Float.floatToRawIntBits(value)
            out.write(bits and 0xFF)
            out.write((bits ushr 8) and 0xFF)
            out.write((bits ushr 16) and 0xFF)
            out.write((bits ushr 24) and 0xFF)
        }

        fun writeString(fieldNumber: Int, value: String) {
            writeBytes(fieldNumber, value.toByteArray(StandardCharsets.UTF_8))
        }

        fun writeBytes(fieldNumber: Int, value: ByteArray) {
            writeVarint(((fieldNumber shl 3) or WIRE_BYTES).toLong())
            writeVarint(value.size.toLong())
            out.write(value)
        }

        fun writeMessage(fieldNumber: Int, encoded: ByteArray) {
            writeBytes(fieldNumber, encoded)
        }

        private fun writeVarint(v: Long) {
            var value = v
            while (true) {
                if ((value and 0x7FL.inv()) == 0L) {
                    out.write(value.toInt())
                    return
                }
                out.write(((value and 0x7FL) or 0x80L).toInt())
                value = value ushr 7
            }
        }

        fun toByteArray(): ByteArray = out.toByteArray()
    }

    internal class ProtoReader(
        val data: ByteArray,
        private var pos: Int,
        private val end: Int,
    ) {
        fun hasMore(): Boolean = pos < end

        fun readVarint(): Long {
            var result = 0L
            var shift = 0
            while (pos < end && shift < 64) {
                val b = data[pos++].toLong() and 0xFFL
                result = result or ((b and 0x7FL) shl shift)
                if ((b and 0x80L) == 0L) return result
                shift += 7
            }
            return result
        }

        fun readSlice(): Pair<Int, Int> {
            val len = readVarint().toInt().coerceAtLeast(0)
            val start = pos
            val clampedLen = minOf(len, (end - start).coerceAtLeast(0))
            pos = start + clampedLen
            return start to clampedLen
        }

        fun readBytes(): ByteArray {
            val (start, len) = readSlice()
            return data.copyOfRange(start, start + len)
        }

        fun readString(): String {
            val (start, len) = readSlice()
            return String(data, start, len, StandardCharsets.UTF_8)
        }

        fun skip(wireType: Int) {
            when (wireType) {
                WIRE_VARINT -> readVarint()
                WIRE_64BIT -> pos = minOf(pos + 8, end)
                WIRE_BYTES -> readSlice()
                WIRE_32BIT -> pos = minOf(pos + 4, end)
                else -> pos = end
            }
        }
    }
}
