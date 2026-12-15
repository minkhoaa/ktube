package com.ktuber.mediaengine.potoken

import com.ktuber.mediaengine.extractor.JsonArray
import com.ktuber.mediaengine.extractor.JsonNode
import com.ktuber.mediaengine.extractor.JsonObject
import com.ktuber.mediaengine.extractor.JsonString
import com.ktuber.mediaengine.extractor.MiniJson
import java.io.ByteArrayOutputStream
import java.net.URI
import java.util.Locale

data class PoTokenBundle(
    val visitorData: String,
    val poToken: String,
    val fetchedAtMs: Long,
    val expiresAtMs: Long,
    val source: String,
)

internal data class BotGuardChallenge(
    val interpreterScript: String?,
    val interpreterUrl: String?,
    val program: String,
    val globalName: String,
    val interpreterHash: String?,
    val challengeToken: String?,
    val requestKey: String,
)

internal data class IntegrityTokenData(
    val integrityToken: String,
    val estimatedTtlSecs: Long?,
    val mintRefreshThresholdSecs: Long?,
    val websafeFallbackToken: String?,
)

internal object VisitorDataParser {
    private const val XSSI_PREFIX = ")]}'"

    // YouTube protobuf visitorData starts with "Cg" (field 1 wire-type 2).
    // Modern 2025/2026 visitorData strings regularly span ~430-460 characters including
    // signed session blobs and URL-encoded padding (%3D), so allow up to 1024 chars.
    private val VISITOR_DATA_REGEX = Regex("^Cg[A-Za-z0-9_%+=/.-]{14,1024}$")

    /**
     * Parses `visitorData` from YouTube's `https://www.youtube.com/sw.js_data` payload.
     * Strips the XSSI prefix `)]}'`, checks the canonical path `root[0][2][0][0][13]`,
     * and falls back to scanning the JSON tree if YouTube shifts array indices.
     */
    fun parseFromSwJsData(rawPayload: String): String? {
        val trimmed = stripXssiPrefix(rawPayload)
        if (trimmed.isEmpty()) return null

        val root = try {
            MiniJson.parse(trimmed)
        } catch (_: Throwable) {
            return null
        }

        // Canonical path: root[0][2][0][0][13]
        val canonical = root.asArrayOrNull()
            ?.arr(0)
            ?.arr(2)
            ?.arr(0)
            ?.arr(0)
            ?.str(13)
        if (!canonical.isNullOrBlank() && isPlausibleVisitorData(canonical)) {
            return canonical.trim()
        }

        // Fallback recursive scan for a protobuf visitorData string ("Cg...").
        return findVisitorDataRecursive(root, depth = 0)
    }

    fun stripXssiPrefix(rawPayload: String): String {
        val trimmedStart = rawPayload.trimStart()
        return if (trimmedStart.startsWith(XSSI_PREFIX)) {
            trimmedStart.removePrefix(XSSI_PREFIX).trimStart()
        } else {
            trimmedStart
        }
    }

    fun isPlausibleVisitorData(candidate: String): Boolean {
        return VISITOR_DATA_REGEX.matches(candidate.trim())
    }

    private fun findVisitorDataRecursive(node: JsonNode, depth: Int): String? {
        if (depth > 12) return null
        return when (node) {
            is JsonString -> if (isPlausibleVisitorData(node.value)) node.value.trim() else null
            is JsonArray -> {
                for (child in node.elements) {
                    val found = findVisitorDataRecursive(child, depth + 1)
                    if (found != null) return found
                }
                null
            }
            is JsonObject -> {
                val direct = node.str("visitorData")
                if (!direct.isNullOrBlank() && isPlausibleVisitorData(direct)) return direct.trim()
                for (child in node.entries.values) {
                    val found = findVisitorDataRecursive(child, depth + 1)
                    if (found != null) return found
                }
                null
            }
            else -> null
        }
    }
}

internal object BotGuardChallengeParser {
    // Public YouTube WebPO BotGuard requestKey (BgUtils / YouTube web player).
    const val DEFAULT_WAA_REQUEST_KEY = "O43z0dpjhgX20SCx4KAo"

    private val ALLOWED_SCRIPT_HOST_SUFFIXES = listOf(
        ".google.com",
        ".gstatic.com",
        ".youtube.com",
        ".googleapis.com",
    )

    /**
     * Parses a Google WAA `/Create` response:
     * - Format A (scrambled): `[null, "<base64((utf8_byte - 97) & 0xFF)>"]`
     * - Format B (unscrambled): `[[messageId, wrappedScript, wrappedUrl, interpreterHash, program, globalName, ...]]`
     *
     * Descrambling shifts every decoded byte by `+97 (mod 256)` to recover the JSON array
     * `[messageId, wrappedScript, wrappedUrl, interpreterHash, program, globalName, _, experimentsBlob]`.
     */
    fun parseFromWaaCreateResponse(
        rawJson: String,
        requestKey: String = DEFAULT_WAA_REQUEST_KEY,
    ): BotGuardChallenge? {
        val root = try {
            MiniJson.parse(rawJson).asArrayOrNull()
        } catch (_: Throwable) {
            null
        } ?: return null

        val challengeArray: JsonArray = when {
            root.size > 1 && root[1] is JsonString -> {
                val scrambled = root.str(1) ?: return null
                val descrambled = descrambleWaaChallenge(scrambled) ?: return null
                try {
                    MiniJson.parse(descrambled).asArrayOrNull()
                } catch (_: Throwable) {
                    null
                } ?: return null
            }
            root.size >= 1 && root[0] is JsonArray -> {
                root.arr(0) ?: return null
            }
            else -> return null
        }

        val inlineScript = extractFirstNonBlankString(challengeArray.arr(1))
        val rawUrl = extractFirstNonBlankString(challengeArray.arr(2))
        val validatedUrl = rawUrl?.let(::normalizeAndValidateScriptUrl)
        val interpreterHash = challengeArray.str(3)?.takeIf { it.isNotBlank() }
        val program = challengeArray.str(4)?.takeIf { it.isNotBlank() } ?: return null
        val globalName = challengeArray.str(5)?.takeIf { it.isNotBlank() } ?: return null

        if (inlineScript.isNullOrBlank() && validatedUrl == null) {
            return null
        }

        return BotGuardChallenge(
            interpreterScript = inlineScript,
            interpreterUrl = validatedUrl,
            program = program,
            globalName = globalName,
            interpreterHash = interpreterHash,
            challengeToken = null,
            requestKey = requestKey,
        )
    }

    /**
     * Parses a fallback `/youtubei/v1/att/get` response.
     * Note: YouTube's `/att/get` omits `requestKey`, so we default to [DEFAULT_WAA_REQUEST_KEY]
     * so the subsequent `GenerateIT` exchange uses the valid YouTube WebPO request key.
     */
    fun parseFromAttGetResponse(rawJson: String): BotGuardChallenge? {
        val root = MiniJson.parseObjectOrNull(rawJson) ?: return null
        val bg = root.obj("bgChallenge") ?: return null

        val rawUrl = bg.obj("interpreterUrl")
            ?.str("privateDoNotAccessOrElseTrustedResourceUrlWrappedValue")
            ?: bg.obj("interpreterUrl")?.str("trustedResourceUrl")
            ?: bg.str("interpreterUrl")
        val normalizedUrl = rawUrl?.let(::normalizeAndValidateScriptUrl)

        val inlineScript = bg.obj("interpreterJavascript")
            ?.str("privateDoNotAccessOrElseSafeScriptWrappedValue")
            ?.takeIf { it.isNotBlank() }

        if (inlineScript == null && normalizedUrl == null) return null

        val program = bg.str("program")?.takeIf { it.isNotBlank() } ?: return null
        val globalName = bg.str("globalName")?.takeIf { it.isNotBlank() } ?: return null
        val resolvedRequestKey = bg.str("requestKey")?.takeIf { it.isNotBlank() }
            ?: root.str("requestKey")?.takeIf { it.isNotBlank() }
            ?: DEFAULT_WAA_REQUEST_KEY

        return BotGuardChallenge(
            interpreterScript = inlineScript,
            interpreterUrl = normalizedUrl,
            program = program,
            globalName = globalName,
            interpreterHash = bg.str("interpreterHash"),
            challengeToken = root.str("challenge"),
            requestKey = resolvedRequestKey,
        )
    }

    /**
     * Parses a WAA `GenerateIT` response:
     * `[integrityToken, estimatedTtlSecs, mintRefreshThresholdSecs, websafeFallbackToken]`
     */
    fun parseIntegrityTokenResponse(rawJson: String): IntegrityTokenData? {
        val arr = try {
            MiniJson.parse(rawJson).asArrayOrNull()
        } catch (_: Throwable) {
            null
        } ?: return null

        val integrityToken = arr.str(0)?.trim()?.takeIf { it.isNotBlank() } ?: return null
        val estimatedTtlSecs = arr[1]?.asLongOrNull()?.takeIf { it > 0L }
        val mintRefreshThresholdSecs = arr[2]?.asLongOrNull()?.takeIf { it > 0L }
        val websafeFallbackToken = arr.str(3)?.trim()?.takeIf { it.isNotBlank() }

        return IntegrityTokenData(
            integrityToken = integrityToken,
            estimatedTtlSecs = estimatedTtlSecs,
            mintRefreshThresholdSecs = mintRefreshThresholdSecs,
            websafeFallbackToken = websafeFallbackToken,
        )
    }

    fun descrambleWaaChallenge(scrambledBase64: String): String? {
        val decoded = decodeBase64Flexible(scrambledBase64) ?: return null
        if (decoded.isEmpty()) return null
        val out = ByteArray(decoded.size)
        for (i in decoded.indices) {
            out[i] = ((decoded[i].toInt() + 97) and 0xFF).toByte()
        }
        return String(out, Charsets.UTF_8)
    }

    /**
     * Pure-JVM Base64 & Base64URL decoder (safe on Android API 24+ and JVM unit tests).
     * Handles standard `+ / =` as well as websafe `- _ .` and optional missing padding.
     */
    fun decodeBase64Flexible(input: String): ByteArray? {
        val out = ByteArrayOutputStream((input.length * 3) / 4 + 4)
        var buffer = 0
        var bits = 0
        for (i in input.indices) {
            val ch = input[i]
            val value = when (ch) {
                in 'A'..'Z' -> ch.code - 'A'.code
                in 'a'..'z' -> ch.code - 'a'.code + 26
                in '0'..'9' -> ch.code - '0'.code + 52
                '+', '-' -> 62
                '/', '_' -> 63
                '=', '.' -> break
                ' ', '\n', '\r', '\t' -> continue
                else -> return null
            }
            buffer = (buffer shl 6) or value
            bits += 6
            if (bits >= 8) {
                bits -= 8
                out.write((buffer shr bits) and 0xFF)
            }
        }
        return out.toByteArray()
    }

    fun normalizeAndValidateScriptUrl(rawUrl: String): String? {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return null
        val normalized = when {
            trimmed.startsWith("//") -> "https:$trimmed"
            trimmed.startsWith("https://", ignoreCase = true) -> trimmed
            else -> return null
        }
        val uri = try {
            URI(normalized)
        } catch (_: Throwable) {
            return null
        }
        val scheme = uri.scheme?.lowercase(Locale.US) ?: return null
        val host = uri.host?.lowercase(Locale.US) ?: return null
        if (scheme != "https") return null
        val allowed = ALLOWED_SCRIPT_HOST_SUFFIXES.any { suffix ->
            host.endsWith(suffix) || host == suffix.removePrefix(".")
        }
        return if (allowed) normalized else null
    }

    /**
     * Validates a minted GVS `poToken`. Note: when bound to a modern ~450-char `visitorData`,
     * the websafe-base64 `poToken` can reach ~650-900 chars, so allow up to 2048 chars.
     */
    fun isPlausiblePoToken(token: String?): Boolean {
        if (token.isNullOrBlank()) return false
        val trimmed = token.trim()
        if (trimmed.length < 16 || trimmed.length > 2048) return false
        return trimmed.all { ch ->
            ch in 'A'..'Z' ||
                ch in 'a'..'z' ||
                ch in '0'..'9' ||
                ch == '-' ||
                ch == '_' ||
                ch == '=' ||
                ch == '+' ||
                ch == '/' ||
                ch == '.'
        }
    }

    private fun extractFirstNonBlankString(arr: JsonArray?): String? {
        if (arr == null) return null
        for (node in arr.elements) {
            val s = node.asStringOrNull()
            if (!s.isNullOrBlank()) return s
        }
        return null
    }
}

internal class PoTokenCache(
    private val tokenTtlMs: Long = DEFAULT_PO_TOKEN_TTL_MS,
    private val refreshMarginMs: Long = DEFAULT_REFRESH_MARGIN_MS,
    private val visitorDataTtlMs: Long = DEFAULT_VISITOR_DATA_TTL_MS,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    private data class VisitorDataEntry(
        val value: String,
        val fetchedAtMs: Long,
    )

    @Volatile
    private var tokenBundle: PoTokenBundle? = null

    @Volatile
    private var visitorDataEntry: VisitorDataEntry? = null

    fun getValidToken(): PoTokenBundle? {
        val bundle = tokenBundle ?: return null
        val now = clockMs()
        return if (bundle.poToken.isNotBlank() && now < bundle.expiresAtMs) bundle else null
    }

    fun needsTokenRefresh(): Boolean {
        val bundle = tokenBundle ?: return true
        if (bundle.poToken.isBlank()) return true
        val now = clockMs()
        return now >= (bundle.expiresAtMs - refreshMarginMs)
    }

    fun putToken(
        visitorData: String,
        poToken: String,
        source: String,
        fetchedAtMs: Long = clockMs(),
        expiresAtMs: Long = fetchedAtMs + tokenTtlMs,
    ): PoTokenBundle {
        val bundle = PoTokenBundle(
            visitorData = visitorData,
            poToken = poToken,
            fetchedAtMs = fetchedAtMs,
            expiresAtMs = expiresAtMs,
            source = source,
        )
        tokenBundle = bundle
        return bundle
    }

    fun restoreToken(bundle: PoTokenBundle?) {
        if (bundle != null && bundle.poToken.isNotBlank() && clockMs() < bundle.expiresAtMs) {
            tokenBundle = bundle
        }
    }

    fun getFreshVisitorData(): String? {
        val entry = visitorDataEntry ?: return null
        if (entry.value.isBlank()) return null
        val now = clockMs()
        return if (now - entry.fetchedAtMs < visitorDataTtlMs) entry.value else null
    }

    fun getStaleVisitorDataOrNull(): String? = visitorDataEntry?.value?.takeIf { it.isNotBlank() }

    fun putVisitorData(value: String, fetchedAtMs: Long = clockMs()) {
        if (value.isBlank()) return
        visitorDataEntry = VisitorDataEntry(value = value, fetchedAtMs = fetchedAtMs)
    }

    fun clear() {
        tokenBundle = null
        visitorDataEntry = null
    }

    companion object {
        const val DEFAULT_PO_TOKEN_TTL_MS: Long = 6L * 60L * 60L * 1000L // 6 hours
        const val MIN_PO_TOKEN_TTL_MS: Long = 30L * 60L * 1000L // 30 minutes
        const val DEFAULT_REFRESH_MARGIN_MS: Long = 45L * 60L * 1000L // refresh 45m before expiry
        const val DEFAULT_VISITOR_DATA_TTL_MS: Long = 12L * 60L * 60L * 1000L // 12 hours
    }
}
