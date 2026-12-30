package com.ktuber.mediaengine.extractor

import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import java.util.Locale

internal sealed class ParsePlayerResult {
    data class Success(val manifest: EngineStreamManifest) : ParsePlayerResult()
    data class Unplayable(
        val status: String,
        val reason: String?,
        val lifecycle: BroadcastLifecycle? = null,
    ) : ParsePlayerResult()
}

internal object InnerTubeParser {
    const val EXPIRE_SAFETY_MARGIN_MS: Long = 15L * 60L * 1000L
    private const val DEFAULT_FALLBACK_TTL_SECONDS: Long = 21_600L
    private val CODECS_REGEX = Regex("""codecs\s*=\s*(?:"([^"]+)"|([^;\s]+))""", RegexOption.IGNORE_CASE)

    fun parsePlayerResponse(
        videoId: String,
        rawJsonBytes: ByteArray,
        clientUsed: String,
        userAgent: String,
        protocol: String,
        extractLatencyMs: Long,
        fetchedAtMs: Long = System.currentTimeMillis(),
        visitorDataUsed: String? = null,
    ): ParsePlayerResult {
        return parsePlayerResponse(
            videoId = videoId,
            rawJson = String(rawJsonBytes, Charsets.UTF_8),
            clientUsed = clientUsed,
            userAgent = userAgent,
            protocol = protocol,
            extractLatencyMs = extractLatencyMs,
            fetchedAtMs = fetchedAtMs,
            visitorDataUsed = visitorDataUsed,
        )
    }

    fun parsePlayerResponse(
        videoId: String,
        rawJson: String,
        clientUsed: String,
        userAgent: String,
        protocol: String,
        extractLatencyMs: Long,
        fetchedAtMs: Long = System.currentTimeMillis(),
        visitorDataUsed: String? = null,
    ): ParsePlayerResult {
        val root = try {
            MiniJson.parse(rawJson).asObjectOrNull()
        } catch (t: Throwable) {
            return ParsePlayerResult.Unplayable("PARSE_ERROR", t.message)
        } ?: return ParsePlayerResult.Unplayable("PARSE_ERROR", "Root JSON is not an object")

        val videoDetails = root.obj("videoDetails")
        if (videoDetails?.entries?.containsKey("videoId") == true && videoDetails.str("videoId") != videoId) {
            return ParsePlayerResult.Unplayable("VIDEO_ID_MISMATCH", "Player response identity mismatch")
        }
        val playability = root.obj("playabilityStatus")
        val status = playability?.str("status")?.uppercase(Locale.US) ?: "UNKNOWN"
        if (status != "OK") {
            val reason = playability?.str("reason")
                ?: playability?.obj("errorScreen")
                    ?.obj("playerErrorMessageRenderer")
                    ?.obj("reason")
                    ?.let(::extractText)
            val unplayableLifecycle = if (root.obj("videoDetails")?.bool("isUpcoming") == true) {
                BroadcastLifecycle.LIVE_UPCOMING
            } else classifyUnplayableLifecycle(status, playability, reason)
            return ParsePlayerResult.Unplayable(status, reason, unplayableLifecycle)
        }

        val title = videoDetails?.str("title")
        val rawLengthSeconds = videoDetails?.long("lengthSeconds")
        val lengthSeconds = rawLengthSeconds ?: 0L
        val liveBroadcastDetails = root.obj("microformat")
            ?.obj("playerMicroformatRenderer")
            ?.obj("liveBroadcastDetails")

        val streamingData = root.obj("streamingData")
        val hlsManifestUrl = streamingData?.str("hlsManifestUrl")?.takeIf(::isHttpResource)
        val dashManifestUrl = streamingData?.str("dashManifestUrl")?.takeIf(::isHttpResource)
        val serverAbrStreamingUrl = streamingData?.str("serverAbrStreamingUrl")?.takeIf { it.isNotBlank() }
        val videoPlaybackUstreamerConfig = root.obj("playerConfig")
            ?.obj("mediaCommonConfig")
            ?.obj("mediaUstreamerRequestConfig")
            ?.str("videoPlaybackUstreamerConfig")
            ?.takeIf { it.isNotBlank() }
        val expiresInSeconds = streamingData?.long("expiresInSeconds")

        val progressiveStreams = ArrayList<EngineStreamFormat>()
        streamingData?.arr("formats")?.elements?.forEach { node ->
            val obj = node.asObjectOrNull() ?: return@forEach
            parseFormat(obj, isProgressive = true)?.let { progressiveStreams.add(it) }
        }

        val videoStreams = ArrayList<EngineStreamFormat>()
        val audioStreams = ArrayList<EngineStreamFormat>()
        streamingData?.arr("adaptiveFormats")?.elements?.forEach { node ->
            val obj = node.asObjectOrNull() ?: return@forEach
            val parsed = parseFormat(obj, isProgressive = false) ?: return@forEach
            if (parsed.isVideo) {
                videoStreams.add(parsed)
            } else if (parsed.isAudio) {
                audioStreams.add(parsed)
            }
        }

        val explicitIsLive = videoDetails?.bool("isLive") == true ||
            liveBroadcastDetails?.bool("isLiveNow") == true
        if (!explicitIsLive && videoDetails?.bool("isUpcoming") == true) {
            return ParsePlayerResult.Unplayable("LIVE_STREAM_OFFLINE", null, BroadcastLifecycle.LIVE_UPCOMING)
        }
        val isLiveDvrEnabled = videoDetails?.bool("isLiveDvrEnabled") == true
        val isLiveContent = videoDetails?.bool("isLiveContent") == true || liveBroadcastDetails != null ||
            explicitIsLive || isLiveDvrEnabled
        val hasEndTimestamp = !liveBroadcastDetails?.str("endTimestamp").isNullOrBlank()
        val hasCompleteDirectVod = progressiveStreams.any { it.isVideo && it.isAudio } ||
            (videoStreams.any { it.url.isNotBlank() } && audioStreams.any { it.url.isNotBlank() })
        val broadcastLifecycle = classifyBroadcastLifecycle(
            explicitIsLive = explicitIsLive,
            isLiveContent = isLiveContent,
            rawLengthSeconds = rawLengthSeconds,
            hasEndTimestamp = hasEndTimestamp,
            hasCompleteDirectVod = hasCompleteDirectVod,
            hasManifestUrl = hlsManifestUrl != null || dashManifestUrl != null,
        )
        val isLive = broadcastLifecycle == BroadcastLifecycle.LIVE_ACTIVE

        val captionTracks = parseCaptionTracks(root)
        val storyboardSpec = parseStoryboardSpec(root)

        val durationMs = computeDurationMs(
            lengthSeconds = lengthSeconds,
            videoStreams = videoStreams,
            audioStreams = audioStreams,
            progressiveStreams = progressiveStreams,
        )

        val expiresAtMs = computeExpiresAtMs(
            fetchedAtMs = fetchedAtMs,
            expiresInSeconds = expiresInSeconds,
            urls = sequence {
                videoStreams.forEach { yield(it.url) }
                audioStreams.forEach { yield(it.url) }
                progressiveStreams.forEach { yield(it.url) }
                if (hlsManifestUrl != null) yield(hlsManifestUrl)
                if (dashManifestUrl != null) yield(dashManifestUrl)
                if (serverAbrStreamingUrl != null) yield(serverAbrStreamingUrl)
            },
        )

        return ParsePlayerResult.Success(
            EngineStreamManifest(
                videoId = videoId,
                title = title,
                durationMs = durationMs,
                isLive = isLive,
                clientUsed = clientUsed,
                userAgent = userAgent,
                hlsManifestUrl = hlsManifestUrl,
                dashManifestUrl = dashManifestUrl,
                serverAbrStreamingUrl = serverAbrStreamingUrl,
                videoStreams = videoStreams,
                audioStreams = audioStreams,
                progressiveStreams = progressiveStreams,
                captionTracks = captionTracks,
                fetchedAtMs = fetchedAtMs,
                expiresAtMs = computeConservativeExpiresAtMs(fetchedAtMs, expiresAtMs),
                authorizationExpiresAtMs = expiresAtMs,
                extractLatencyMs = extractLatencyMs,
                protocol = protocol,
                visitorDataUsed = visitorDataUsed,
                broadcastLifecycle = broadcastLifecycle,
                isLiveContent = isLiveContent,
                isLiveDvrEnabled = isLiveDvrEnabled,
                hasExplicitDuration = rawLengthSeconds != null && rawLengthSeconds >= 0L,
                videoPlaybackUstreamerConfig = videoPlaybackUstreamerConfig,
                storyboardSpec = storyboardSpec,
            ),
        )
    }

    fun extractPrimaryGgcHost(manifest: EngineStreamManifest): String? {
        val allUrls = sequence {
            manifest.videoStreams.forEach { yield(it.url) }
            manifest.audioStreams.forEach { yield(it.url) }
            manifest.progressiveStreams.forEach { yield(it.url) }
            manifest.serverAbrStreamingUrl?.let { yield(it) }
            manifest.hlsManifestUrl?.let { yield(it) }
            manifest.dashManifestUrl?.let { yield(it) }
        }
        var fallbackHost: String? = null
        for (url in allUrls) {
            val host = YouTubeUrlRewriter.extractGoogleVideoHost(url) ?: continue
            if (host.startsWith("rr", ignoreCase = true)) {
                return host
            }
            if (fallbackHost == null) {
                fallbackHost = host
            }
        }
        return fallbackHost
    }

    private fun isHttpResource(url: String): Boolean =
        (url.startsWith("https://", true) || url.startsWith("http://", true)) &&
            YouTubeUrlRewriter.extractHost(url) != null && !YouTubeUrlRewriter.isSabrPlaybackUrl(url)

    private fun parseFormat(obj: JsonObject, isProgressive: Boolean): EngineStreamFormat? {
        val url = obj.str("url")?.takeIf(::isHttpResource) ?: return null
        val itag = obj.int("itag") ?: return null
        val rawMimeType = obj.str("mimeType")?.takeIf { it.isNotBlank() } ?: return null

        val mimeType = rawMimeType.substringBefore(';').trim().lowercase(Locale.US)
        if (mimeType !in setOf("video/mp4", "video/webm", "audio/webm", "audio/mp4", "audio/mpeg")) return null
        val codecsMatch = CODECS_REGEX.find(rawMimeType)
        val codecs = (codecsMatch?.groupValues?.getOrNull(1)?.takeIf { it.isNotEmpty() }
            ?: codecsMatch?.groupValues?.getOrNull(2))
            ?.trim()
            .orEmpty()

        val isVideo = mimeType.startsWith("video/")
        val isAudio = if (isProgressive) {
            mimeType.startsWith("audio/") || codecs.isBlank() || obj.int("audioChannels") != null ||
                codecs.split(',').any { it.trim().substringBefore('.') in setOf("mp4a", "opus", "vorbis", "ac-3", "ec-3") }
        } else {
            mimeType.startsWith("audio/")
        }

        val width = obj.int("width")
        val height = obj.int("height")
        val fps = obj.int("fps")
        val qualityLabel = obj.str("qualityLabel")?.takeIf { it.isNotBlank() }
        val bitrate = obj.int("bitrate") ?: obj.int("averageBitrate") ?: 0
        val averageBitrate = obj.int("averageBitrate")
        val contentLength = obj.long("contentLength")
            ?: YouTubeUrlRewriter.extractContentLength(url)
        val approxDurationMs = obj.long("approxDurationMs")
        val initRange = parseByteRange(obj.obj("initRange"))
        val indexRange = parseByteRange(obj.obj("indexRange"))
        val rawXtags = obj.str("xtags")
        val audioTrack = parseAudioTrack(obj.obj("audioTrack"), rawXtags)
        val isDrc = isAudio && (obj.bool("isDrc") == true || inferIsDrc(rawXtags))

        return EngineStreamFormat(
            itag = itag,
            url = url,
            mimeType = mimeType,
            codecs = codecs,
            width = width,
            height = height,
            fps = fps,
            qualityLabel = qualityLabel,
            bitrate = bitrate,
            averageBitrate = averageBitrate,
            contentLength = contentLength,
            approxDurationMs = approxDurationMs,
            initRange = initRange,
            indexRange = indexRange,
            audioTrack = audioTrack,
            isVideo = isVideo,
            isAudio = isAudio,
            isProgressive = isProgressive,
            audioChannels = obj.int("audioChannels")?.takeIf { it > 0 },
            audioSampleRate = obj.int("audioSampleRate")?.takeIf { it > 0 },
            isDrc = isDrc,
            lastModifiedUs = obj.long("lastModified")?.takeIf { it > 0L },
            xtags = rawXtags?.takeIf { it.isNotBlank() },
        )
    }

    private fun parseByteRange(obj: JsonObject?): ByteRange? {
        if (obj == null) return null
        val start = obj.long("start") ?: return null
        val end = obj.long("end") ?: return null
        if (start < 0L || end < start) return null
        return ByteRange(start = start, end = end)
    }

    private fun parseAudioTrack(audioTrackObj: JsonObject?, xtags: String?): EngineAudioTrack? {
        if (audioTrackObj == null) return null
        val id = audioTrackObj.str("id")?.takeIf { it.isNotBlank() } ?: return null
        val displayName = audioTrackObj.str("displayName")?.takeIf { it.isNotBlank() } ?: id
        val languageCode = audioTrackObj.str("languageCode")?.takeIf { it.isNotBlank() }
            ?: extractLanguageCodeFromTrackId(id)
        val isDefault = audioTrackObj.bool("audioIsDefault") == true

        val explicitAutoDubbed = audioTrackObj.bool("isAutoDubbed")
        val isAutoDubbed = explicitAutoDubbed ?: inferAutoDubbed(displayName, xtags)

        return EngineAudioTrack(
            id = id,
            displayName = displayName,
            languageCode = languageCode,
            isDefault = isDefault,
            isAutoDubbed = isAutoDubbed,
        )
    }

    private fun extractLanguageCodeFromTrackId(trackId: String): String? {
        val base = trackId.substringBefore('.').trim()
        return base.takeIf { it.isNotEmpty() }
    }

    private fun inferIsDrc(xtags: String?): Boolean {
        if (xtags.isNullOrBlank()) return false
        val lowerXtags = xtags.lowercase(Locale.US)
        if (lowerXtags.contains("drc=1")) return true
        if (!lowerXtags.contains('=')) {
            val decoded = BotGuardChallengeParser.decodeBase64Flexible(xtags)
            if (decoded != null && decoded.isNotEmpty()) {
                val decodedStr = String(decoded, Charsets.ISO_8859_1)
                if (decodedStr.contains("drc\u0012\u00011")) return true
            }
        }
        return false
    }

    private fun inferAutoDubbed(displayName: String, xtags: String?): Boolean {
        if (!xtags.isNullOrBlank()) {
            val lowerXtags = xtags.lowercase(Locale.US)
            if (lowerXtags.contains("acont=dubbed-auto") || lowerXtags.contains("dubbed-auto")) {
                return true
            }
            if (lowerXtags.contains("acont=original")) {
                return false
            }
            if (!lowerXtags.contains('=')) {
                val decoded = BotGuardChallengeParser.decodeBase64Flexible(xtags)
                if (decoded != null && decoded.isNotEmpty()) {
                    val decodedLower = String(decoded, Charsets.ISO_8859_1).lowercase(Locale.US)
                    if (decodedLower.contains("dubbed-auto")) {
                        return true
                    }
                    if (decodedLower.contains("original")) {
                        return false
                    }
                }
            }
        }
        val lowerName = displayName.lowercase(Locale.US)
        return lowerName.contains("auto-dubbed") ||
            lowerName.contains("auto dubbed") ||
            lowerName.contains("tự động lồng tiếng")
    }

    private fun parseCaptionTracks(root: JsonObject): List<EngineCaptionTrack> {
        val tracksArray = root.obj("captions")
            ?.obj("playerCaptionsTracklistRenderer")
            ?.arr("captionTracks")
            ?: return emptyList()

        val result = ArrayList<EngineCaptionTrack>(tracksArray.size)
        for (node in tracksArray.elements) {
            val obj = node.asObjectOrNull() ?: continue
            val baseUrl = obj.str("baseUrl")?.takeIf { it.isNotBlank() } ?: continue
            val languageCode = obj.str("languageCode")?.takeIf { it.isNotBlank() } ?: continue
            val name = extractText(obj.obj("name")).ifBlank { languageCode }
            val kind = obj.str("kind")
            val vssId = obj.str("vssId")
            val isAutoGenerated = kind.equals("asr", ignoreCase = true) ||
                vssId?.startsWith("a.", ignoreCase = true) == true
            val isTranslatable = obj.bool("isTranslatable") ?: true
            result.add(
                EngineCaptionTrack(
                    baseUrl = baseUrl,
                    languageCode = languageCode,
                    name = name,
                    isAutoGenerated = isAutoGenerated,
                    isTranslatable = isTranslatable,
                ),
            )
        }
        return result
    }

    private fun parseStoryboardSpec(root: JsonObject): String? {
        val storyboards = root.obj("storyboards") ?: return null
        return storyboards.obj("playerStoryboardSpecRenderer")?.str("spec")?.takeIf { it.isNotBlank() }
            ?: storyboards.obj("playerLiveStoryboardSpecRenderer")?.str("spec")?.takeIf { it.isNotBlank() }
    }

    private fun extractText(obj: JsonObject?): String {
        if (obj == null) return ""
        obj.str("simpleText")?.takeIf { it.isNotBlank() }?.let { return it }
        val runs = obj.arr("runs") ?: return ""
        val sb = StringBuilder()
        for (run in runs.elements) {
            val text = run.asObjectOrNull()?.str("text") ?: continue
            sb.append(text)
        }
        return sb.toString()
    }

    private fun classifyUnplayableLifecycle(
        status: String,
        playability: JsonObject?,
        reason: String?,
    ): BroadcastLifecycle? {
        if (status == "LIVE_UPCOMING" || status == "UPCOMING") return BroadcastLifecycle.LIVE_UPCOMING
        if (status != "LIVE_STREAM_OFFLINE" && status != "LIVE_OFFLINE") return null
        val offlineSlate = playability?.obj("liveStreamability")
            ?.obj("liveStreamabilityRenderer")
            ?.obj("offlineSlate")
            ?.obj("liveStreamOfflineSlateRenderer")
        val hasScheduledStart = offlineSlate?.long("scheduledStartTime") != null
        val lowerReason = reason?.lowercase(Locale.US).orEmpty()
        val mentionsUpcoming = lowerReason.contains("premiere") ||
            lowerReason.contains("live in") ||
            lowerReason.contains("upcoming") ||
            lowerReason.contains("starts in") ||
            lowerReason.contains("scheduled")
        return if (hasScheduledStart || mentionsUpcoming) {
            BroadcastLifecycle.LIVE_UPCOMING
        } else {
            BroadcastLifecycle.LIVE_OFFLINE
        }
    }

    private fun classifyBroadcastLifecycle(
        explicitIsLive: Boolean,
        isLiveContent: Boolean,
        rawLengthSeconds: Long?,
        hasEndTimestamp: Boolean,
        hasCompleteDirectVod: Boolean,
        hasManifestUrl: Boolean,
    ): BroadcastLifecycle {
        if (explicitIsLive) return BroadcastLifecycle.LIVE_ACTIVE
        if (isLiveContent) {
            return when {
                hasEndTimestamp -> BroadcastLifecycle.LIVE_ARCHIVED
                rawLengthSeconds == 0L -> BroadcastLifecycle.LIVE_ACTIVE
                hasCompleteDirectVod && rawLengthSeconds != null && rawLengthSeconds > 0L ->
                    BroadcastLifecycle.LIVE_ARCHIVED
                hasManifestUrl -> BroadcastLifecycle.UNKNOWN
                hasCompleteDirectVod -> BroadcastLifecycle.LIVE_ARCHIVED
                else -> BroadcastLifecycle.UNKNOWN
            }
        }
        return BroadcastLifecycle.VOD
    }

    private fun computeDurationMs(
        lengthSeconds: Long,
        videoStreams: List<EngineStreamFormat>,
        audioStreams: List<EngineStreamFormat>,
        progressiveStreams: List<EngineStreamFormat>,
    ): Long {
        if (lengthSeconds > 0L) return lengthSeconds * 1_000L
        return videoStreams.firstNotNullOfOrNull { it.approxDurationMs?.takeIf { d -> d > 0L } }
            ?: audioStreams.firstNotNullOfOrNull { it.approxDurationMs?.takeIf { d -> d > 0L } }
            ?: progressiveStreams.firstNotNullOfOrNull { it.approxDurationMs?.takeIf { d -> d > 0L } }
            ?: 0L
    }

    private fun computeExpiresAtMs(
        fetchedAtMs: Long,
        expiresInSeconds: Long?,
        urls: Sequence<String>,
    ): Long {
        var earliestExpireSec: Long? = null
        for (url in urls) {
            val exp = YouTubeUrlRewriter.extractExpireEpochSeconds(url) ?: continue
            if (earliestExpireSec == null || exp < earliestExpireSec) {
                earliestExpireSec = exp
            }
        }
        fun deadline(base: Long, seconds: Long): Long =
            if (seconds > (Long.MAX_VALUE - base) / 1_000L) Long.MAX_VALUE else base + seconds * 1_000L
        val urlDeadline = earliestExpireSec?.let { deadline(0L, it) }
        val responseDeadline = expiresInSeconds?.takeIf { it >= 0L }?.let { deadline(fetchedAtMs, it) }
        return minOf(urlDeadline ?: Long.MAX_VALUE, responseDeadline ?: Long.MAX_VALUE)
            .takeUnless { urlDeadline == null && responseDeadline == null }
            ?: deadline(fetchedAtMs, DEFAULT_FALLBACK_TTL_SECONDS)
    }

    internal fun computeConservativeExpiresAtMs(fetchedAtMs: Long, hardExpiresAtMs: Long): Long {
        val rawTtlMs = hardExpiresAtMs - fetchedAtMs
        if (rawTtlMs <= 0L) return hardExpiresAtMs
        val marginMs = minOf(EXPIRE_SAFETY_MARGIN_MS, rawTtlMs / 3L)
        return hardExpiresAtMs - marginMs
    }
}
