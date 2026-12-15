package com.ktuber.mediaengine.extractor

/**
 * Compact, zero-dependency RFC-8259 JSON parser & serializer.
 * Avoids Android `org.json` pitfalls (e.g. `optString` returning literal `"null"`,
 * JVM unit test stub errors, and imprecise 64-bit integer parsing).
 */
internal sealed class JsonNode {
    fun asObjectOrNull(): JsonObject? = this as? JsonObject
    fun asArrayOrNull(): JsonArray? = this as? JsonArray
    fun asStringOrNull(): String? = (this as? JsonString)?.value
    fun asBooleanOrNull(): Boolean? = (this as? JsonBoolean)?.value

    fun asLongOrNull(): Long? = when (this) {
        is JsonNumber -> raw.toLongOrNull() ?: raw.toDoubleOrNull()?.toLong()
        is JsonString -> value.trim().toLongOrNull()
        else -> null
    }

    fun asIntOrNull(): Int? = when (this) {
        is JsonNumber -> raw.toIntOrNull()
            ?: raw.toLongOrNull()?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt()
            ?: raw.toDoubleOrNull()?.takeIf { it.isFinite() && it >= Int.MIN_VALUE && it <= Int.MAX_VALUE }?.toInt()
        is JsonString -> value.trim().toIntOrNull()
        else -> null
    }

    fun asDoubleOrNull(): Double? = when (this) {
        is JsonNumber -> raw.toDoubleOrNull()
        is JsonString -> value.trim().toDoubleOrNull()
        else -> null
    }
}

internal class JsonObject(val entries: Map<String, JsonNode>) : JsonNode() {
    operator fun get(key: String): JsonNode? = entries[key]
    fun obj(key: String): JsonObject? = entries[key] as? JsonObject
    fun arr(key: String): JsonArray? = entries[key] as? JsonArray
    fun str(key: String): String? = entries[key]?.asStringOrNull()
    fun bool(key: String): Boolean? = entries[key]?.asBooleanOrNull()
    fun int(key: String): Int? = entries[key]?.asIntOrNull()
    fun long(key: String): Long? = entries[key]?.asLongOrNull()
    fun double(key: String): Double? = entries[key]?.asDoubleOrNull()
}

internal class JsonArray(val elements: List<JsonNode>) : JsonNode() {
    val size: Int get() = elements.size
    operator fun get(index: Int): JsonNode? = elements.getOrNull(index)
    fun obj(index: Int): JsonObject? = elements.getOrNull(index) as? JsonObject
    fun arr(index: Int): JsonArray? = elements.getOrNull(index) as? JsonArray
    fun str(index: Int): String? = elements.getOrNull(index)?.asStringOrNull()
}

internal class JsonString(val value: String) : JsonNode()
internal class JsonNumber(val raw: String) : JsonNode()
internal class JsonBoolean(val value: Boolean) : JsonNode()
internal data object JsonNull : JsonNode()

internal object MiniJson {
    private const val MAX_DEPTH = 256

    fun parse(text: String): JsonNode {
        val parser = Parser(text)
        val node = parser.parseValue(0)
        parser.skipWhitespace()
        if (!parser.isAtEnd()) {
            throw IllegalArgumentException("Unexpected trailing JSON content at index ${parser.pos}")
        }
        return node
    }

    fun parseBytes(bytes: ByteArray): JsonNode = parse(String(bytes, Charsets.UTF_8))

    fun parseObjectOrNull(text: String): JsonObject? {
        return try {
            parse(text).asObjectOrNull()
        } catch (_: Throwable) {
            null
        }
    }

    fun stringify(value: Any?): String {
        val sb = StringBuilder(256)
        writeValue(sb, value)
        return sb.toString()
    }

    fun quoteString(value: String): String {
        val sb = StringBuilder(value.length + 2)
        writeEscapedString(sb, value)
        return sb.toString()
    }

    private fun writeValue(sb: StringBuilder, value: Any?) {
        when (value) {
            null -> sb.append("null")
            is String -> writeEscapedString(sb, value)
            is Boolean -> sb.append(if (value) "true" else "false")
            is Number -> {
                val str = value.toString()
                if (str == "NaN" || str == "Infinity" || str == "-Infinity") {
                    sb.append("null")
                } else {
                    sb.append(str)
                }
            }
            is Map<*, *> -> {
                sb.append('{')
                var first = true
                for ((k, v) in value) {
                    if (k == null) continue
                    if (!first) sb.append(',')
                    first = false
                    writeEscapedString(sb, k.toString())
                    sb.append(':')
                    writeValue(sb, v)
                }
                sb.append('}')
            }
            is Iterable<*> -> {
                sb.append('[')
                var first = true
                for (item in value) {
                    if (!first) sb.append(',')
                    first = false
                    writeValue(sb, item)
                }
                sb.append(']')
            }
            is Array<*> -> {
                sb.append('[')
                for (i in value.indices) {
                    if (i > 0) sb.append(',')
                    writeValue(sb, value[i])
                }
                sb.append(']')
            }
            else -> writeEscapedString(sb, value.toString())
        }
    }

    private fun writeEscapedString(sb: StringBuilder, value: String) {
        sb.append('"')
        for (i in value.indices) {
            when (val ch = value[i]) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                '<' -> sb.append("\\u003c") // Safe for inline HTML/JS embedding
                '\u2028' -> sb.append("\\u2028") // Line separator breaks older JS string literals
                '\u2029' -> sb.append("\\u2029") // Paragraph separator breaks older JS string literals
                else -> {
                    if (ch.code < 0x20) {
                        sb.append("\\u")
                        val hex = ch.code.toString(16)
                        repeat(4 - hex.length) { sb.append('0') }
                        sb.append(hex)
                    } else {
                        sb.append(ch)
                    }
                }
            }
        }
        sb.append('"')
    }

    private class Parser(private val src: String) {
        var pos: Int = 0
            private set

        fun isAtEnd(): Boolean = pos >= src.length

        fun skipWhitespace() {
            while (pos < src.length) {
                when (src[pos]) {
                    ' ', '\t', '\r', '\n' -> pos++
                    else -> return
                }
            }
        }

        fun parseValue(depth: Int): JsonNode {
            if (depth > MAX_DEPTH) {
                throw IllegalArgumentException("JSON nesting exceeds maximum depth $MAX_DEPTH")
            }
            skipWhitespace()
            if (pos >= src.length) {
                throw IllegalArgumentException("Unexpected end of JSON input")
            }
            return when (src[pos]) {
                '{' -> parseObject(depth + 1)
                '[' -> parseArray(depth + 1)
                '"' -> JsonString(parseString())
                't' -> parseLiteral("true", JsonBoolean(true))
                'f' -> parseLiteral("false", JsonBoolean(false))
                'n' -> parseLiteral("null", JsonNull)
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected character '${src[pos]}' at index $pos")
            }
        }

        private fun parseObject(depth: Int): JsonObject {
            pos++ // '{'
            skipWhitespace()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return JsonObject(emptyMap())
            }
            val map = LinkedHashMap<String, JsonNode>()
            while (true) {
                skipWhitespace()
                if (pos >= src.length || src[pos] != '"') {
                    throw IllegalArgumentException("Expected object key string at index $pos")
                }
                val key = parseString()
                skipWhitespace()
                if (pos >= src.length || src[pos] != ':') {
                    throw IllegalArgumentException("Expected ':' after key '$key' at index $pos")
                }
                pos++ // ':'
                val value = parseValue(depth)
                map[key] = value
                skipWhitespace()
                if (pos >= src.length) {
                    throw IllegalArgumentException("Unterminated JSON object")
                }
                when (src[pos]) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return JsonObject(map)
                    }
                    else -> throw IllegalArgumentException("Expected ',' or '}' at index $pos")
                }
            }
        }

        private fun parseArray(depth: Int): JsonArray {
            pos++ // '['
            skipWhitespace()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return JsonArray(emptyList())
            }
            val list = ArrayList<JsonNode>()
            while (true) {
                list.add(parseValue(depth))
                skipWhitespace()
                if (pos >= src.length) {
                    throw IllegalArgumentException("Unterminated JSON array")
                }
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return JsonArray(list)
                    }
                    else -> throw IllegalArgumentException("Expected ',' or ']' at index $pos")
                }
            }
        }

        private fun parseString(): String {
            pos++ // opening '"'
            val start = pos
            // Fast path: scan for strings with no escape sequences.
            while (pos < src.length) {
                val c = src[pos]
                if (c == '"') {
                    val result = src.substring(start, pos)
                    pos++
                    return result
                }
                if (c == '\\') {
                    break
                }
                if (c.code < 0x20) {
                    throw IllegalArgumentException("Unescaped control character in string at index $pos")
                }
                pos++
            }
            val sb = StringBuilder(pos - start + 16)
            sb.append(src, start, pos)
            while (pos < src.length) {
                val c = src[pos++]
                when (c) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (pos >= src.length) {
                            throw IllegalArgumentException("Unterminated escape sequence")
                        }
                        when (val esc = src[pos++]) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (pos + 4 > src.length) {
                                    throw IllegalArgumentException("Incomplete unicode escape at index $pos")
                                }
                                val codeUnit = parseHex4(pos)
                                pos += 4
                                sb.append(codeUnit.toChar())
                            }
                            else -> throw IllegalArgumentException("Invalid escape '\\$esc' at index ${pos - 1}")
                        }
                    }
                    else -> {
                        if (c.code < 0x20) {
                            throw IllegalArgumentException("Unescaped control character in string at index ${pos - 1}")
                        }
                        sb.append(c)
                    }
                }
            }
            throw IllegalArgumentException("Unterminated JSON string")
        }

        private fun parseHex4(index: Int): Int {
            var result = 0
            for (i in 0 until 4) {
                val c = src[index + i]
                val digit = when (c) {
                    in '0'..'9' -> c - '0'
                    in 'a'..'f' -> 10 + (c - 'a')
                    in 'A'..'F' -> 10 + (c - 'A')
                    else -> throw IllegalArgumentException("Invalid hex digit '$c' in unicode escape")
                }
                result = (result shl 4) or digit
            }
            return result
        }

        private fun parseNumber(): JsonNumber {
            val start = pos
            if (src[pos] == '-') pos++
            if (pos >= src.length || src[pos] !in '0'..'9') {
                throw IllegalArgumentException("Invalid number at index $start")
            }
            if (src[pos] == '0') {
                pos++
            } else {
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            if (pos < src.length && src[pos] == '.') {
                pos++
                if (pos >= src.length || src[pos] !in '0'..'9') {
                    throw IllegalArgumentException("Invalid fractional number at index $start")
                }
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            if (pos < src.length && (src[pos] == 'e' || src[pos] == 'E')) {
                pos++
                if (pos < src.length && (src[pos] == '+' || src[pos] == '-')) pos++
                if (pos >= src.length || src[pos] !in '0'..'9') {
                    throw IllegalArgumentException("Invalid exponent in number at index $start")
                }
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            return JsonNumber(src.substring(start, pos))
        }

        private fun parseLiteral(literal: String, node: JsonNode): JsonNode {
            if (!src.regionMatches(pos, literal, 0, literal.length)) {
                throw IllegalArgumentException("Expected '$literal' at index $pos")
            }
            pos += literal.length
            return node
        }
    }
}
