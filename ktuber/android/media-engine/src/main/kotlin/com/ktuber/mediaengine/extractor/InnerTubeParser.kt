package com.ktuber.mediaengine.extractor

import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import java.util.Locale

internal sealed class ParsePlayerResult {
    data class Success(val manifest: EngineStreamManifest) : ParsePlayerResult()
    data class Unplayable(val status: String, val reason: String?) : ParsePlayerResult()
}

/**
 * Pure-JVM parser for InnerTube `/youtubei/v1/player` responses across
 * `ANDROID 20.10.38`, `IOS 20.10.4`, and `ANDROID_VR 1.65.10`.
 */
internal object InnerTubeParser {
    const val EXPIRE_SAFETY_MARGIN_MS: Long = 15L * 60L * 1000L // 15 minutes
    private const val DEFAULT_FALLBACK_TTL_SECONDS: Long = 21_600L // 6 hours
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

        val playability = root.obj("playabilityStatus")
        val status = playability?.str("status")?.uppercase(Locale.US) ?: "UNKNOWN"
        if (status != "OK") {
            val reason = playability?.str("reason")
                ?: playability?.obj("errorScreen")
                    ?.obj("playerErrorMessageRenderer")
                    ?.obj("reason")
                    ?.let(::extractText)
            return ParsePlayerResult.Unplayable(status, reason)
        }

        val videoDetails = root.obj("videoDetails")
        val resolvedVideoId = videoDetails?.str("videoId")?.takeIf { it.isNotBlank() } ?: videoId
        val title = videoDetails?.str("title")
        val lengthSeconds = videoDetails?.long("lengthSeconds") ?: 0L
        val isLive = videoDetails?.bool("isLive") == true ||
            (videoDetails?.bool("isLiveContent") == true && lengthSeconds == 0L)

        val streamingData = root.obj("streamingData")
        val hlsManifestUrl = streamingData?.str("hlsManifestUrl")?.takeIf { it.isNotBlank() }
        val dashManifestUrl = streamingData?.str("dashManifestUrl")?.takeIf { it.isNotBlank() }
        val serverAbrStreamingUrl = streamingData?.str("serverAbrStreamingUrl")?.takeIf { it.isNotBlank() }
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

        val captionTracks = parseCaptionTracks(root)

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
                videoId = resolvedVideoId,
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
                expiresAtMs = expiresAtMs,
                extractLatencyMs = extractLatencyMs,
                protocol = protocol,
                visitorDataUsed = visitorDataUsed,
            ),
        )
    }

    /**
     * Extracts the primary Google Video CDN host (`rr*.googlevideo.com` preferred)
     * from a parsed manifest so `UnifiedHttpEngine.prewarmDualSockets(host)` can fire immediately.
     */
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

    private fun parseFormat(obj: JsonObject, isProgressive: Boolean): EngineStreamFormat? {
        val url = obj.str("url")?.takeIf { it.isNotBlank() } ?: return null
        val itag = obj.int("itag") ?: return null
        val rawMimeType = obj.str("mimeType")?.takeIf { it.isNotBlank() } ?: return null

        val mimeType = rawMimeType.substringBefore(';').trim().lowercase(Locale.US)
        val codecsMatch = CODECS_REGEX.find(rawMimeType)
        val codecs = (codecsMatch?.groupValues?.getOrNull(1)?.takeIf { it.isNotEmpty() }
            ?: codecsMatch?.groupValues?.getOrNull(2))
            ?.trim()
            .orEmpty()

        val isVideo = mimeType.startsWith("video/")
        val isAudio = if (isProgressive) {
            mimeType.startsWith("video/") || mimeType.startsWith("audio/")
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
        val audioTrack = parseAudioTrack(obj.obj("audioTrack"), obj.str("xtags"))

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

    private fun inferAutoDubbed(displayName: String, xtags: String?): Boolean {
        if (!xtags.isNullOrBlank()) {
            val lowerXtags = xtags.lowercase(Locale.US)
            if (lowerXtags.contains("acont=dubbed-auto") || lowerXtags.contains("dubbed-auto")) {
                return true
            }
            if (lowerXtags.contains("acont=original")) {
                return false
            }
            // ANDROID 20.x / IOS 20.x encode xtags as base64url protobuf (e.g. "\n\x0f\n\x05acont\x12\x0bdubbed-auto").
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
            result.add(
                EngineCaptionTrack(
                    baseUrl = baseUrl,
                    languageCode = languageCode,
                    name = name,
                    isAutoGenerated = isAutoGenerated,
                ),
            )
        }
        return result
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
        if (earliestExpireSec != null) {
            return earliestExpireSec * 1_000L - EXPIRE_SAFETY_MARGIN_MS
        }
        val ttlSec = expiresInSeconds?.takeIf { it > 0L } ?: DEFAULT_FALLBACK_TTL_SECONDS
        return fetchedAtMs + ttlSec * 1_000L - EXPIRE_SAFETY_MARGIN_MS
    }
}
