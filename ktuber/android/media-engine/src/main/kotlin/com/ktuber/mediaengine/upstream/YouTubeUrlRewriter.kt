package com.ktuber.mediaengine.upstream

import java.io.ByteArrayOutputStream
import java.net.URI
import java.net.URLEncoder
import java.util.Locale

internal object YouTubeUrlRewriter {
    private val EXPIRE_PATH_REGEX = Regex("/expire/(\\d{9,12})(?:/|$)")

    fun isGoogleVideoPlaybackUrl(url: String): Boolean {
        val uri = parseUriOrNull(url) ?: return false
        val scheme = uri.scheme?.lowercase(Locale.US) ?: return false
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host?.lowercase(Locale.US) ?: return false
        val path = uri.rawPath ?: return false
        return host.endsWith(".googlevideo.com") && path == "/videoplayback"
    }

    fun supportsQueryRanges(url: String): Boolean = isGoogleVideoPlaybackUrl(url) &&
        !isSabrPlaybackUrl(url) && !hasNonEmptyQueryParam(url, "range")

    fun isSabrPlaybackUrl(url: String): Boolean {
        return extractRawQueryParam(url, "sabr") == "1"
    }

    fun extractHost(url: String): String? {
        return parseUriOrNull(url)?.host?.takeIf { it.isNotBlank() }
    }

    fun extractGoogleVideoHost(url: String): String? {
        val host = extractHost(url) ?: return null
        return if (host.lowercase(Locale.US).endsWith(".googlevideo.com")) host else null
    }

    fun extractContentLength(url: String): Long? {
        val rawValue = extractRawQueryParam(url, "clen") ?: return null
        return rawValue.toLongOrNull()?.takeIf { it > 0L }
    }

    fun extractExpireEpochSeconds(url: String): Long? {
        extractRawQueryParam(url, "expire")?.toLongOrNull()?.takeIf { it > 0L }?.let { return it }
        val pathMatch = EXPIRE_PATH_REGEX.find(url)
        return pathMatch?.groupValues?.getOrNull(1)?.toLongOrNull()?.takeIf { it > 0L }
    }

    fun extractLastModified(url: String): Long? = extractRawQueryParam(url, "lmt")?.toLongOrNull()

    fun hasNonEmptyQueryParam(url: String, paramName: String): Boolean {
        val raw = extractRawQueryParam(url, paramName) ?: return false
        return !isEffectivelyBlankParamValue(raw)
    }

    fun stripQueryParam(url: String, paramName: String): String {
        val hashIdx = url.indexOf('#')
        val withoutFragment = if (hashIdx >= 0) url.substring(0, hashIdx) else url
        val fragment = if (hashIdx >= 0) url.substring(hashIdx) else ""

        val queryIdx = withoutFragment.indexOf('?')
        if (queryIdx < 0) return url
        val basePart = withoutFragment.substring(0, queryIdx)
        val rawQuery = withoutFragment.substring(queryIdx + 1)
        if (rawQuery.isEmpty()) return url

        val keptParams = ArrayList<String>()
        var removedAny = false
        for (segment in rawQuery.split('&')) {
            if (segment.isEmpty()) continue
            val eqIdx = segment.indexOf('=')
            val key = if (eqIdx >= 0) segment.substring(0, eqIdx) else segment
            if (key == paramName) {
                removedAny = true
                continue
            }
            keptParams.add(segment)
        }
        if (!removedAny) return url

        val sb = StringBuilder(url.length)
        sb.append(basePart)
        if (keptParams.isNotEmpty()) {
            sb.append('?')
            for (i in keptParams.indices) {
                if (i > 0) sb.append('&')
                sb.append(keptParams[i])
            }
        }
        sb.append(fragment)
        return sb.toString()
    }

    fun extractVisitorData(url: String): String? {
        return extractRawQueryParam(url, "vd")?.takeIf { it.isNotBlank() }
            ?: extractRawQueryParam(url, "visitor_data")?.takeIf { it.isNotBlank() }
    }

    fun visitorDataMatches(a: String, b: String): Boolean {
        val normA = normalizeVisitorData(a)
        val normB = normalizeVisitorData(b)
        return normA.isNotEmpty() && normA == normB
    }

    internal fun normalizeVisitorData(raw: String): String {
        var current = raw.trim()
        if (current.isEmpty()) return ""
        repeat(2) {
            val decoded = percentDecodePreservingPlus(current)
            if (decoded == current) return current.trimEnd('=')
            current = decoded
        }
        return current.trimEnd('=')
    }

    private fun percentDecodePreservingPlus(input: String): String {
        if (!input.contains('%')) return input
        val out = ByteArrayOutputStream(input.length)
        var i = 0
        while (i < input.length) {
            val ch = input[i]
            if (ch == '%' && i + 2 < input.length) {
                val hi = Character.digit(input[i + 1], 16)
                val lo = Character.digit(input[i + 2], 16)
                if (hi >= 0 && lo >= 0) {
                    out.write((hi shl 4) or lo)
                    i += 3
                    continue
                }
            }
            if (ch.code < 0x80) {
                out.write(ch.code)
            } else {
                out.write(ch.toString().toByteArray(Charsets.UTF_8))
            }
            i++
        }
        return String(out.toByteArray(), Charsets.UTF_8)
    }

    fun rewritePlaybackUrl(
        url: String,
        rangeStart: Long,
        rangeEnd: Long,
        requestNumber: Long,
        poToken: String?,
    ): String {
        require(rangeStart >= 0L) { "rangeStart must be >= 0 (was $rangeStart)" }
        require(rangeEnd >= rangeStart) { "rangeEnd ($rangeEnd) must be >= rangeStart ($rangeStart)" }
        require(requestNumber > 0L) { "requestNumber must be > 0 (was $requestNumber)" }

        val hashIdx = url.indexOf('#')
        val withoutFragment = if (hashIdx >= 0) url.substring(0, hashIdx) else url
        val fragment = if (hashIdx >= 0) url.substring(hashIdx) else ""

        val queryIdx = withoutFragment.indexOf('?')
        val basePart = if (queryIdx >= 0) withoutFragment.substring(0, queryIdx) else withoutFragment
        val rawQuery = if (queryIdx >= 0) withoutFragment.substring(queryIdx + 1) else ""

        var alreadyHasPot = false
        val keptParams = ArrayList<String>()

        if (rawQuery.isNotEmpty()) {
            val segments = rawQuery.split('&')
            for (segment in segments) {
                if (segment.isEmpty()) continue
                val eqIdx = segment.indexOf('=')
                val key = if (eqIdx >= 0) segment.substring(0, eqIdx) else segment
                val value = if (eqIdx >= 0) segment.substring(eqIdx + 1) else ""

                if (key == "range" || key == "rn") {
                    continue
                }
                if (key == "pot") {
                    if (isEffectivelyBlankParamValue(value)) {
                        continue
                    }
                    alreadyHasPot = true
                }
                keptParams.add(segment)
            }
        }

        keptParams.add("range=$rangeStart-$rangeEnd")
        keptParams.add("rn=$requestNumber")
        if (!alreadyHasPot && !poToken.isNullOrBlank()) {
            val encodedPot = URLEncoder.encode(poToken.trim(), "UTF-8")
            keptParams.add("pot=$encodedPot")
        }

        val sb = StringBuilder(url.length + 64)
        sb.append(basePart)
        sb.append('?')
        for (i in keptParams.indices) {
            if (i > 0) sb.append('&')
            sb.append(keptParams[i])
        }
        sb.append(fragment)
        return sb.toString()
    }

    private fun isEffectivelyBlankParamValue(value: String): Boolean {
        if (value.isBlank()) return true
        return percentDecodePreservingPlus(value).isBlank()
    }

    private fun extractRawQueryParam(url: String, paramName: String): String? {
        val hashIdx = url.indexOf('#')
        val withoutFragment = if (hashIdx >= 0) url.substring(0, hashIdx) else url
        val queryIdx = withoutFragment.indexOf('?')
        if (queryIdx < 0) return null
        val rawQuery = withoutFragment.substring(queryIdx + 1)
        if (rawQuery.isEmpty()) return null

        var firstBlankMatch: String? = null
        var start = 0
        while (start <= rawQuery.length) {
            val amp = rawQuery.indexOf('&', start)
            val end = if (amp >= 0) amp else rawQuery.length
            val segment = rawQuery.substring(start, end)
            val eqIdx = segment.indexOf('=')
            if (eqIdx > 0) {
                val key = segment.substring(0, eqIdx)
                if (key == paramName) {
                    val value = segment.substring(eqIdx + 1)
                    if (!isEffectivelyBlankParamValue(value)) {
                        return value
                    }
                    if (firstBlankMatch == null) {
                        firstBlankMatch = value
                    }
                }
            }
            if (amp < 0) break
            start = amp + 1
        }
        return firstBlankMatch
    }

    private fun parseUriOrNull(url: String): URI? {
        return try {
            val authorityAndPath = url.substringBefore('?').substringBefore('#')
            URI(authorityAndPath)
        } catch (_: Throwable) {
            null
        }
    }
}
