package com.ktuber.mediaengine.sabr.wire

import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.VideoCodecFamily
import com.ktuber.mediaengine.extractor.EngineStreamFormat

object MediaCapabilitiesBuilder {
    const val VIDEO_CODEC_AVC = 2
    const val VIDEO_CODEC_VP9 = 4
    const val VIDEO_CODEC_AV1 = 8

    const val AUDIO_CODEC_AAC = 1
    const val AUDIO_CODEC_OPUS = 3
    const val AUDIO_CODEC_EAC3 = 5
    const val AUDIO_CODEC_AC3 = 7

    fun build(
        videoFormat: EngineStreamFormat?,
        audioFormat: EngineStreamFormat?,
        allowHdr: Boolean = false,
        allowSurround: Boolean = false,
    ): SabrMediaCapabilities {
        val videoCaps = videoFormat?.let { buildVideoCapability(it, allowHdr) }?.let(::listOf).orEmpty()
        val audioCaps = audioFormat?.let { buildAudioCapability(it, allowSurround) }?.let(::listOf).orEmpty()
        return SabrMediaCapabilities(
            videoFormatCapabilities = videoCaps,
            audioFormatCapabilities = audioCaps,
            hdrModeBitmask = if (allowHdr) 3 else 0,
        )
    }

    fun buildVideoCapability(
        format: EngineStreamFormat,
        allowHdr: Boolean = false,
    ): SabrVideoFormatCapability? {
        val codecId = when (HardwareCodecSelector.classifyCodec(format.codecs, format.mimeType)) {
            VideoCodecFamily.AV1 -> VIDEO_CODEC_AV1
            VideoCodecFamily.VP9 -> VIDEO_CODEC_VP9
            VideoCodecFamily.AVC -> VIDEO_CODEC_AVC
            else -> return null
        }
        val isHdr = format.itag in HDR_ITAGS
        if (isHdr && !allowHdr) return null
        return SabrVideoFormatCapability(
            videoCodec = codecId,
            efficient = true,
            maxWidth = format.width ?: 0,
            maxHeight = format.height ?: 0,
            maxFramerate = format.fps ?: 0,
            maxBitrateBps = format.bitrate.coerceAtLeast(0),
            is10BitSupported = allowHdr && isHdr,
        )
    }

    fun buildAudioCapability(
        format: EngineStreamFormat,
        allowSurround: Boolean = false,
    ): SabrAudioFormatCapability? {
        val codecsLower = format.codecs.lowercase()
        val mimeLower = format.mimeType.lowercase()
        val codecId = when {
            codecsLower.contains("opus") || mimeLower.contains("opus") || format.itag in OPUS_ITAGS -> AUDIO_CODEC_OPUS
            codecsLower.contains("ec-3") || codecsLower.contains("eac3") -> {
                if (!allowSurround) return null
                AUDIO_CODEC_EAC3
            }
            codecsLower.contains("ac-3") || codecsLower.contains("ac3") -> {
                if (!allowSurround) return null
                AUDIO_CODEC_AC3
            }
            codecsLower.contains("mp4a") || mimeLower.contains("mp4") || format.itag in AAC_ITAGS -> AUDIO_CODEC_AAC
            else -> return null
        }
        val spatial = if (codecId == AUDIO_CODEC_EAC3 || codecId == AUDIO_CODEC_AC3) 1 else 0
        return SabrAudioFormatCapability(
            audioCodec = codecId,
            numChannels = format.audioChannels ?: 2,
            maxBitrateBps = format.bitrate.coerceAtLeast(0),
            spatialCapabilityBitmask = spatial,
        )
    }

    private val HDR_ITAGS = setOf(
        330, 331, 332, 333, 334, 335, 336, 337,
        694, 695, 696, 697, 698, 699, 700, 701, 702, 703,
    )
    private val OPUS_ITAGS = setOf(249, 250, 251, 338, 600, 774)
    private val AAC_ITAGS = setOf(139, 140, 141, 256, 258, 327)
}
