package com.ktuber.mediaengine.dash

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.dash.manifest.AdaptationSet
import androidx.media3.exoplayer.dash.manifest.DashManifest
import androidx.media3.exoplayer.dash.manifest.Period
import androidx.media3.exoplayer.dash.manifest.Representation
import com.ktuber.mediaengine.extractor.PlaybackIntent
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.EngineStreamManifest

@OptIn(UnstableApi::class)
class InMemoryDashBuilder(
    private val codecSelector: HardwareCodecSelector = HardwareCodecSelector(),
) {

    fun canBuild(manifest: EngineStreamManifest): Boolean = hasDashCandidates(manifest)

    fun build(
        manifest: EngineStreamManifest,
        preferredQualityHeight: Int = 0,
        preferVietnameseAudio: Boolean = true,
        profile: HardwareCodecProfile = codecSelector.getProfile(),
    ): DashManifest? {
        if (!canBuild(manifest)) return null

        val validVideos = manifest.videoStreams.filter { it.isVideo && hasValidDashRanges(it) }
        val validAudios = manifest.audioStreams.filter { it.isAudio && hasValidDashRanges(it) }

        val selectedVideos = rankVideoStreams(validVideos, preferredQualityHeight, profile)
        if (selectedVideos.isEmpty()) return null

        val adaptationSets = mutableListOf<AdaptationSet>()
        var nextAdaptationSetId = 0L

        val videoGroups = LinkedHashMap<VideoAdaptationKey, MutableList<EngineStreamFormat>>()
        for (stream in selectedVideos) {
            val family = HardwareCodecSelector.classifyCodec(stream.codecs, stream.mimeType)
            val container = normalizeContainerMimeType(stream.mimeType, isVideo = true)
            val isHdr = isHdrOrTenBitStream(stream)
            videoGroups.getOrPut(VideoAdaptationKey(family, container, isHdr)) { mutableListOf() }.add(stream)
        }

        val codecPriority = codecSelector.preferredCodecOrderForHeight(preferredQualityHeight, profile)
            .withIndex()
            .associate { (idx, family) -> family to idx }

        val orderedVideoGroups = videoGroups.entries.sortedWith(
            compareBy<Map.Entry<VideoAdaptationKey, MutableList<EngineStreamFormat>>> { entry ->
                if (entry.key.isHdr) 1 else 0
            }.thenBy { entry ->
                codecPriority[entry.key.family] ?: Int.MAX_VALUE
            }.thenByDescending { entry ->
                entry.value.maxOfOrNull { HardwareCodecSelector.effectiveResolutionTier(it) } ?: 0
            },
        )

        val hasBothSdrAndHdr = orderedVideoGroups.any { !it.key.isHdr } &&
            orderedVideoGroups.any { it.key.isHdr }

        for ((groupKey, groupStreams) in orderedVideoGroups) {
            val reps = groupStreams
                .distinctBy { it.itag }
                .mapNotNull { stream ->
                    buildVideoRepresentation(
                        videoId = manifest.videoId,
                        stream = stream,
                        markAsDefault = hasBothSdrAndHdr && !groupKey.isHdr,
                    )
                }
            if (reps.isNotEmpty()) {
                adaptationSets.add(
                    AdaptationSet(
                        nextAdaptationSetId++,
                        C.TRACK_TYPE_VIDEO,
                        reps,
                        emptyList(),
                        emptyList(),
                        emptyList(),
                    ),
                )
            }
        }

        val preferredAudio = selectPreferredAudio(manifest.copy(audioStreams = validAudios), preferVietnameseAudio)
        val alternateGroups = validAudios
            .filterNot { buildAudioFormatId(it) == preferredAudio?.let(::buildAudioFormatId) }
            .groupBy { resolveAudioTrackKey(it) to normalizeContainerMimeType(it.mimeType, isVideo = false) }
            .values.sortedByDescending { group -> group.maxOf { audioPreferenceScore(it, preferVietnameseAudio) } }
        val orderedAudioGroups = listOfNotNull(preferredAudio?.let(::listOf)) + alternateGroups

        for (groupStreams in orderedAudioGroups) {
            val reps = groupStreams
                .sortedWith(
                    compareBy<EngineStreamFormat> { if (it.isDrc) 1 else 0 }
                        .thenByDescending { it.averageBitrate ?: it.bitrate },
                )
                .distinctBy { it.itag }
                .mapNotNull { stream ->
                    buildAudioRepresentation(
                        videoId = manifest.videoId,
                        stream = stream,
                        markAsDefault = stream === preferredAudio,
                    )
                }
            if (reps.isNotEmpty()) {
                adaptationSets.add(
                    AdaptationSet(
                        nextAdaptationSetId++,
                        C.TRACK_TYPE_AUDIO,
                        reps,
                        emptyList(),
                        emptyList(),
                        emptyList(),
                    ),
                )
            }
        }

        if (adaptationSets.none { it.type == C.TRACK_TYPE_VIDEO }) return null
        if (manifest.playbackIntent != PlaybackIntent.SILENT_VIDEO_ALLOWED &&
            adaptationSets.none { it.type == C.TRACK_TYPE_AUDIO }) return null

        val durationMs = resolveDurationMs(manifest, validVideos, validAudios)
        val period = Period(manifest.videoId, 0L, adaptationSets)

        return DashManifest(
 C.TIME_UNSET,
 durationMs,
 DEFAULT_MIN_BUFFER_TIME_MS,
 false,
 C.TIME_UNSET,
 C.TIME_UNSET,
 C.TIME_UNSET,
 C.TIME_UNSET,
 null,
 null,
 null,
 null,
 listOf(period),
        )
    }

    internal fun rankVideoStreams(
        streams: List<EngineStreamFormat>,
        targetHeight: Int,
        profile: HardwareCodecProfile,
    ): List<EngineStreamFormat> {
        val (hdr, sdr) = filterEligibleVideoStreams(streams, profile).partition(::isHdrOrTenBitStream)
        return codecSelector.selectAndRankVideoStreams(sdr, targetHeight, profile) +
            codecSelector.selectAndRankVideoStreams(hdr, targetHeight, profile)
    }

    private data class VideoAdaptationKey(
        val family: VideoCodecFamily,
        val container: String,
        val isHdr: Boolean,
    )

    private fun buildVideoRepresentation(
        videoId: String,
        stream: EngineStreamFormat,
        markAsDefault: Boolean = false,
    ): Representation? {
        val initRange = stream.initRange ?: return null
        val indexRange = stream.indexRange ?: return null
        val containerMime = normalizeContainerMimeType(stream.mimeType, isVideo = true)
        val sampleMime = resolveVideoSampleMimeType(stream.codecs, containerMime)

        val avgBitrate = (stream.averageBitrate ?: stream.bitrate).takeIf { it > 0 } ?: Format.NO_VALUE
        val peakBitrate = stream.bitrate.takeIf { it > 0 } ?: avgBitrate

        val formatBuilder = Format.Builder()
            .setId(buildVideoFormatId(stream))
            .setContainerMimeType(containerMime)
            .setSampleMimeType(sampleMime)
            .setAverageBitrate(avgBitrate)
            .setPeakBitrate(peakBitrate)

        if (markAsDefault) {
            formatBuilder.setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
        }

        if (stream.codecs.isNotBlank()) {
            formatBuilder.setCodecs(stream.codecs)
        }
        stream.width?.takeIf { it > 0 }?.let { formatBuilder.setWidth(it) }
        stream.height?.takeIf { it > 0 }?.let { formatBuilder.setHeight(it) }
        stream.fps?.takeIf { it > 0 }?.let { formatBuilder.setFrameRate(it.toFloat()) }
        val label = stream.qualityLabel?.takeIf { it.isNotBlank() }
            ?: HardwareCodecSelector.effectiveResolutionTier(stream).takeIf { it > 0 }?.let { "${it}p" }
        if (label != null) {
            formatBuilder.setLabel(label)
        }

        return Representation.SingleSegmentRepresentation.newInstance(
 Representation.REVISION_ID_DEFAULT,
 formatBuilder.build(),
 stream.url,
 initRange.start,
 initRange.end,
 indexRange.start,
 indexRange.end,
 emptyList(),
 buildCacheKey(videoId, stream),
 stream.contentLength ?: C.LENGTH_UNSET.toLong(),
        )
    }

    private fun buildAudioRepresentation(
        videoId: String,
        stream: EngineStreamFormat,
        markAsDefault: Boolean,
    ): Representation? {
        val initRange = stream.initRange ?: return null
        val indexRange = stream.indexRange ?: return null
        val containerMime = normalizeContainerMimeType(stream.mimeType, isVideo = false)
        val sampleMime = resolveAudioSampleMimeType(stream.codecs, containerMime)
        val audioTrack = stream.audioTrack

        var selectionFlags = 0
        if (markAsDefault) {
            selectionFlags = selectionFlags or C.SELECTION_FLAG_DEFAULT
        }

        var roleFlags = 0
        if (audioTrack?.isAutoDubbed == true) {
            roleFlags = roleFlags or C.ROLE_FLAG_DUB
        } else if (audioTrack?.isDefault == true) {
            roleFlags = roleFlags or C.ROLE_FLAG_MAIN
        }

        val avgBitrate = (stream.averageBitrate ?: stream.bitrate).takeIf { it > 0 } ?: Format.NO_VALUE
        val peakBitrate = stream.bitrate.takeIf { it > 0 } ?: avgBitrate

        val formatBuilder = Format.Builder()
            .setId(buildAudioFormatId(stream))
            .setContainerMimeType(containerMime)
            .setSampleMimeType(sampleMime)
            .setAverageBitrate(avgBitrate)
            .setPeakBitrate(peakBitrate)
            .setSelectionFlags(selectionFlags)
            .setRoleFlags(roleFlags)
            .setChannelCount(stream.audioChannels ?: 2)
            .setSampleRate(stream.audioSampleRate ?: if (sampleMime == MimeTypes.AUDIO_OPUS) 48_000 else 44_100)

        if (stream.codecs.isNotBlank()) {
            formatBuilder.setCodecs(stream.codecs)
        }
        val resolvedLang = resolveAudioLanguageCode(audioTrack?.languageCode, audioTrack?.id)
        resolvedLang?.let { formatBuilder.setLanguage(it) }
        audioTrack?.displayName?.takeIf { it.isNotBlank() }?.let { formatBuilder.setLabel(it) }

        return Representation.SingleSegmentRepresentation.newInstance(
 Representation.REVISION_ID_DEFAULT,
 formatBuilder.build(),
 stream.url,
 initRange.start,
 initRange.end,
 indexRange.start,
 indexRange.end,
 emptyList(),
 buildCacheKey(videoId, stream),
 stream.contentLength ?: C.LENGTH_UNSET.toLong(),
        )
    }

    private fun resolveDurationMs(
        manifest: EngineStreamManifest,
        videos: List<EngineStreamFormat>,
        audios: List<EngineStreamFormat>,
    ): Long {
        if (manifest.durationMs > 0L) return manifest.durationMs
        val maxApprox = (videos + audios)
            .mapNotNull { it.approxDurationMs }
            .filter { it > 0L }
            .maxOrNull()
        return maxApprox ?: C.TIME_UNSET
    }

    companion object {
        internal fun hasDashCandidates(manifest: EngineStreamManifest): Boolean {
            if (manifest.isUnavailable || manifest.isActiveLive || manifest.broadcastLifecycle == BroadcastLifecycle.UNKNOWN) {
                return false
            }
            if (!manifest.videoStreams.any { it.isVideo && hasValidDashRanges(it) }) return false
            if (manifest.audioStreams.any { it.isAudio && hasValidDashRanges(it) }) return true
            val hasCompleteAlternative = !manifest.hlsManifestUrl.isNullOrBlank() ||
                manifest.progressiveStreams.any { it.url.isNotBlank() }
            return manifest.playbackIntent == PlaybackIntent.SILENT_VIDEO_ALLOWED &&
                manifest.audioStreams.isEmpty() && !hasCompleteAlternative
        }

        internal fun hasValidDashRanges(stream: EngineStreamFormat): Boolean {
            val init = stream.initRange ?: return false
            val index = stream.indexRange ?: return false
            if (stream.url.isBlank() || stream.codecs.isBlank() || stream.isVideo == stream.isAudio ||
                init.start < 0 || init.end < init.start || index.start <= init.end || index.end < index.start ||
                index.end == Long.MAX_VALUE || (stream.contentLength != null && index.end >= stream.contentLength)
            ) return false
            val container = stream.mimeType.substringBefore(';').trim().lowercase()
            val sample = if (stream.isVideo) MimeTypes.getVideoMediaMimeType(stream.codecs)
                else MimeTypes.getAudioMediaMimeType(stream.codecs)
            return when (container) {
                MimeTypes.VIDEO_WEBM -> stream.isVideo && sample in setOf(MimeTypes.VIDEO_VP8, MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_AV1)
                MimeTypes.VIDEO_MP4 -> stream.isVideo && sample in setOf(MimeTypes.VIDEO_H264, MimeTypes.VIDEO_H265, MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_VP9)
                MimeTypes.AUDIO_WEBM -> stream.isAudio && sample in setOf(MimeTypes.AUDIO_OPUS, MimeTypes.AUDIO_VORBIS)
                MimeTypes.AUDIO_MP4 -> stream.isAudio && sample in setOf(MimeTypes.AUDIO_AAC, MimeTypes.AUDIO_OPUS, MimeTypes.AUDIO_AC3, MimeTypes.AUDIO_E_AC3)
                else -> false
            }
        }

        private const val DEFAULT_MIN_BUFFER_TIME_MS = 1_500L
        private val HDR_CODEC_TOKEN_REGEX = Regex(
            """(?:^|[,\s])(?:vp09\.0[23](?:\.|$|[,\s])|av01\.\d+\.\d+[mh]\.(?:10|12)(?:\.|$|[,\s])|(?:hev1|hvc1)\.2(?:\.|$|[,\s]))""",
        )

        fun isHdrOrTenBitCodec(codecs: String): Boolean {
            val lower = codecs.lowercase().trim()
            if (lower.isEmpty()) return false
            return HDR_CODEC_TOKEN_REGEX.containsMatchIn(lower)
        }

        fun isHdrOrTenBitStream(stream: EngineStreamFormat): Boolean {
            return isHdrOrTenBitCodec(stream.codecs) ||
                (stream.qualityLabel?.contains("hdr", ignoreCase = true) == true)
        }

        fun isHdrSupportedByProfile(
            stream: EngineStreamFormat,
            profile: HardwareCodecProfile,
        ): Boolean {
            if (!isHdrOrTenBitStream(stream)) return true
            if (!profile.displaySupportsHdr) return false
            val family = HardwareCodecSelector.classifyCodec(stream.codecs, stream.mimeType)
            return when (family) {
                VideoCodecFamily.AV1 -> profile.hwAv1 && profile.hwAv1Main10
                VideoCodecFamily.VP9 -> profile.hwVp9 && profile.hwVp9Profile2
                VideoCodecFamily.HEVC -> profile.hwHevcMain10
                else -> false
            }
        }

        fun filterEligibleVideoStreams(
            streams: List<EngineStreamFormat>,
            profile: HardwareCodecProfile,
        ): List<EngineStreamFormat> {
            val valid = streams.filter { it.isVideo && it.url.isNotBlank() }
            if (valid.isEmpty()) return emptyList()
            val sdrVideos = valid.filterNot(::isHdrOrTenBitStream)
            if (sdrVideos.isEmpty()) return valid
            return valid.filter { stream ->
                !isHdrOrTenBitStream(stream) || isHdrSupportedByProfile(stream, profile)
            }.ifEmpty { sdrVideos }
        }

        fun buildCacheKey(videoId: String, stream: EngineStreamFormat): String {
            val audioPart = stream.audioTrack?.id
                ?.takeIf { it.isNotBlank() }
                ?.let { "/aud/$it" }
                ?: ""
            val drcPart = if (stream.isDrc) "/drc" else ""
            val length = stream.contentLength ?: YouTubeUrlRewriter.extractContentLength(stream.url)
            val revision = YouTubeUrlRewriter.extractLastModified(stream.url)
            val container = stream.mimeType.substringBefore(';').trim().lowercase()
            val geometry = "${stream.initRange?.start}-${stream.initRange?.end}:${stream.indexRange?.start}-${stream.indexRange?.end}"
            return "ktuber:/v/$videoId/itag/${stream.itag}$audioPart$drcPart/rev/$length:$geometry:$revision:$container:${stream.codecs}"
        }

        internal fun buildVideoFormatId(stream: EngineStreamFormat): String = stream.itag.toString()

        fun buildAudioFormatId(stream: EngineStreamFormat): String {
            val trackId = stream.audioTrack?.id?.takeIf { it.isNotBlank() }
            return if (trackId != null) "$trackId#${stream.itag}" else stream.itag.toString()
        }

        fun extractAudioTrackIdFromFormatId(formatId: String?): String? {
            if (formatId.isNullOrBlank()) return null
            val idx = formatId.indexOf('#')
            return if (idx > 0) formatId.substring(0, idx) else formatId
        }

        fun resolveAudioTrackKey(stream: EngineStreamFormat): String {
            return stream.audioTrack?.id?.takeIf { it.isNotBlank() }
                ?: stream.audioTrack?.languageCode?.takeIf { it.isNotBlank() }
                ?: "default"
        }

        private val BCP47_PREFIX_REGEX = Regex("^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]{2,8})*$")

        fun resolveAudioLanguageCode(languageCode: String?, trackId: String?): String? {
            languageCode?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
            val candidate = trackId?.substringBefore('.')?.replace('_', '-')?.trim()
                ?.takeIf { it.isNotEmpty() } ?: return null
            if (BCP47_PREFIX_REGEX.matches(candidate)) {
                return candidate
            }
            val primary = candidate.substringBefore('-')
            return primary.takeIf { it.length in 2..3 && it.all(Char::isLetter) }
        }

        fun audioPreferenceScore(stream: EngineStreamFormat, preferVietnameseAudio: Boolean): Int {
            if (preferVietnameseAudio && isVietnameseAudio(stream)) {
                return if (stream.audioTrack?.isAutoDubbed == true) 2 else 3
            }
            return if (stream.audioTrack?.isDefault == true) 1 else 0
        }

        fun isVietnameseAudio(stream: EngineStreamFormat): Boolean {
            val lang = stream.audioTrack?.languageCode?.lowercase() ?: ""
            val id = stream.audioTrack?.id?.lowercase() ?: ""
            val name = stream.audioTrack?.displayName?.lowercase() ?: ""
            return lang == "vi" || lang.startsWith("vi-") || lang.startsWith("vi_") ||
                id == "vi" || id.startsWith("vi.") || id.startsWith("vi-") || id.startsWith("vi_") ||
                name.contains("vietnamese") || name.contains("tiếng việt") || name.contains("tieng viet")
        }

        fun normalizeContainerMimeType(rawMime: String, isVideo: Boolean): String {
            val base = rawMime.substringBefore(';').trim().lowercase()
            if (base.isNotEmpty()) return base
            return if (isVideo) MimeTypes.VIDEO_MP4 else MimeTypes.AUDIO_MP4
        }

        fun resolveVideoSampleMimeType(codecs: String, containerMime: String): String {
            val fromCodecs = MimeTypes.getVideoMediaMimeType(codecs)
            if (!fromCodecs.isNullOrBlank()) return fromCodecs
            return when (HardwareCodecSelector.classifyCodec(codecs, containerMime)) {
                VideoCodecFamily.AV1 -> MimeTypes.VIDEO_AV1
                VideoCodecFamily.VP9 -> MimeTypes.VIDEO_VP9
                VideoCodecFamily.HEVC -> MimeTypes.VIDEO_H265
                VideoCodecFamily.AVC -> MimeTypes.VIDEO_H264
                VideoCodecFamily.OTHER -> containerMime
            }
        }

        internal fun selectPreferredAudio(
            manifest: EngineStreamManifest,
            preferVietnameseAudio: Boolean,
            audioTrackId: String? = null,
        ): EngineStreamFormat? {
            val available = manifest.audioStreams.filter {
                it.url.isNotBlank() && (audioTrackId == null || it.audioTrack?.id == audioTrackId)
            }
            return available.filter(::hasValidDashRanges).ifEmpty { available }.minWithOrNull(
                compareByDescending<EngineStreamFormat> { audioPreferenceScore(it, preferVietnameseAudio) }
                    .thenBy { if (it.isDrc) 1 else 0 }
                    .thenBy {
                        when {
                            it.itag == 251 && audioSampleMimeType(it) == MimeTypes.AUDIO_OPUS -> 0
                            it.itag == 140 && audioSampleMimeType(it) == MimeTypes.AUDIO_AAC -> 1
                            audioSampleMimeType(it) == MimeTypes.AUDIO_OPUS -> 2
                            audioSampleMimeType(it) == MimeTypes.AUDIO_AAC -> 3
                            else -> 4
                        }
                    }.thenByDescending { it.averageBitrate ?: it.bitrate }
                    .thenBy { buildAudioFormatId(it) },
            )
        }

        internal fun audioSampleMimeType(stream: EngineStreamFormat): String =
            resolveAudioSampleMimeType(stream.codecs, normalizeContainerMimeType(stream.mimeType, isVideo = false))

        fun resolveAudioSampleMimeType(codecs: String, containerMime: String): String {
            val fromCodecs = MimeTypes.getAudioMediaMimeType(codecs)
            if (!fromCodecs.isNullOrBlank()) return fromCodecs
            val lower = codecs.lowercase()
            return when {
                lower.contains("opus") -> MimeTypes.AUDIO_OPUS
                lower.contains("mp4a") || lower.contains("aac") -> MimeTypes.AUDIO_AAC
                lower.contains("ec-3") || lower.contains("eac3") -> MimeTypes.AUDIO_E_AC3
                lower.contains("ac-3") -> MimeTypes.AUDIO_AC3
                containerMime == MimeTypes.AUDIO_WEBM -> MimeTypes.AUDIO_OPUS
                else -> MimeTypes.AUDIO_AAC
            }
        }
    }
}
