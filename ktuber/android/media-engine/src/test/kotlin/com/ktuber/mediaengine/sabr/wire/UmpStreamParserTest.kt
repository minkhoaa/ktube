package com.ktuber.mediaengine.sabr.wire

import java.io.ByteArrayOutputStream
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class UmpStreamParserTest {

    @Test
    fun varIntRoundTripAcrossAllWidths() {
        val values = listOf(0L, 1L, 127L, 128L, 16383L, 16384L, 2097151L, 2097152L, 268435455L, 268435456L, 0x7FFF_FFFFL)
        for (v in values) {
            val enc = UmpStreamParser.encodeVarInt(v)
            val dec = UmpStreamParser.readVarInt(enc, 0, enc.size)
            assertEquals(v, dec?.value, "Failed round-trip for $v")
            assertEquals(enc.size, dec?.nextOffset, "Wrong byte length for $v")
        }
    }

    @Test
    fun parsesOneByteChunksAccurately() {
        val payloadA = byteArrayOf(10, 20, 30, 40)
        val payloadB = byteArrayOf(1, 2, 3)
        val stream = buildUmpFrame(UmpPartId.MEDIA_HEADER, payloadA) +
            buildUmpFrame(UmpPartId.NEXT_REQUEST_POLICY, payloadB)

        val parts = ArrayList<Pair<Int, ByteArray>>()
        val parser = UmpStreamParser(
            listener = object : UmpPartListener {
                override fun onPart(partType: Int, data: ByteArray, offset: Int, length: Int) {
                    parts.add(partType to data.copyOfRange(offset, offset + length))
                }
            },
        )
        for (b in stream) {
            parser.feed(byteArrayOf(b))
        }
        assertTrue(parser.finish())
        assertFalse(parser.hasTruncatedTrailingData)
        assertEquals(2, parts.size)
        assertEquals(UmpPartId.MEDIA_HEADER, parts[0].first)
        assertContentEquals(payloadA, parts[0].second)
        assertEquals(UmpPartId.NEXT_REQUEST_POLICY, parts[1].first)
        assertContentEquals(payloadB, parts[1].second)
    }

    @Test
    fun streamsLargeMediaPartViaOnPartialPart() {
        val mediaPayload = ByteArray(1000) { (it and 0xFF).toByte() }
        val stream = buildUmpFrame(UmpPartId.MEDIA, mediaPayload)

        val reassembled = ByteArrayOutputStream()
        var partialCalls = 0
        val parser = UmpStreamParser(
            listener = object : UmpPartListener {
                override fun onPart(partType: Int, data: ByteArray, offset: Int, length: Int) {
                    error("MEDIA should have been streamed via onPartialPart")
                }

                override fun onPartialPart(
                    partType: Int,
                    chunk: ByteArray,
                    chunkOffset: Int,
                    chunkLength: Int,
                    partOffset: Long,
                    totalSize: Long,
                ): Boolean {
                    assertEquals(UmpPartId.MEDIA, partType)
                    assertEquals(mediaPayload.size.toLong(), totalSize)
                    reassembled.write(chunk, chunkOffset, chunkLength)
                    partialCalls++
                    return true
                }
            },
        )

        var pos = 0
        while (pos < stream.size) {
            val end = minOf(pos + 73, stream.size)
            parser.feed(stream, pos, end - pos)
            pos = end
        }
        assertTrue(parser.finish())
        assertTrue(partialCalls > 1)
        assertContentEquals(mediaPayload, reassembled.toByteArray())
    }

    @Test
    fun detectsTruncatedTrailingDataAtEof() {
        val full = buildUmpFrame(UmpPartId.MEDIA, ByteArray(100) { 7 })
        val truncated = full.copyOfRange(0, full.size - 10)
        val parser = UmpStreamParser(
            listener = object : UmpPartListener {
                override fun onPart(partType: Int, data: ByteArray, offset: Int, length: Int) = Unit
                override fun onPartialPart(
                    partType: Int,
                    chunk: ByteArray,
                    chunkOffset: Int,
                    chunkLength: Int,
                    partOffset: Long,
                    totalSize: Long,
                ): Boolean = true
            },
        )
        parser.feed(truncated)
        assertFalse(parser.finish())
        assertTrue(parser.hasTruncatedTrailingData)
    }

    private fun buildUmpFrame(partType: Int, payload: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(UmpStreamParser.encodeVarInt(partType.toLong()))
        out.write(UmpStreamParser.encodeVarInt(payload.size.toLong()))
        out.write(payload)
        return out.toByteArray()
    }
}
