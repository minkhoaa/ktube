package com.ktuber.mediaengine.sabr.media3

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.ParserException
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.SampleQueue
import androidx.media3.exoplayer.upstream.Allocator
import androidx.media3.extractor.DefaultExtractorInput
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.TrackOutput
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.extractor.mp4.FragmentedMp4Extractor
import androidx.media3.extractor.text.SubtitleParser
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import java.io.ByteArrayInputStream
import java.io.IOException

@OptIn(UnstableApi::class)
class SabrTrackDemuxer(
    allocator: Allocator,
    private val expectedTrackType: Int,
) {
    val sampleQueue: SampleQueue = SampleQueue.createWithoutDrm(allocator)

    @Volatile var activeFormatKey: String? = null
        private set
    @Volatile var activeMimeType: String? = null
        private set
    @Volatile var epochCount: Int = 0
        private set
    @Volatile var initInjectCount: Int = 0
        private set

    private var extractor: Extractor? = null
    private var virtualOffset: Long = 0L
    private var lastFormat: Format? = null
    private val positionHolder = PositionHolder()

    private val extractorOutput = object : ExtractorOutput {
        override fun track(id: Int, type: Int): TrackOutput {
            return if (type == expectedTrackType || type == C.TRACK_TYPE_UNKNOWN) {
                sampleQueue
            } else {
                NoOpTrackOutput
            }
        }

        override fun endTracks() = Unit

        override fun seekMap(seekMap: SeekMap) = Unit
    }

    fun beginNewEpoch(
        formatId: SabrFormatId,
        mimeType: String,
        initSegment: ByteArray?,
    ) {
        releaseExtractor()
        activeFormatKey = formatId.key
        activeMimeType = mimeType
        virtualOffset = 0L
        epochCount++
        val next = createExtractor(mimeType)
        next.init(extractorOutput)
        extractor = next
        if (initSegment != null && initSegment.isNotEmpty()) {
            feedBytes(initSegment)
            initInjectCount++
        }
    }

    fun feedSegment(
        formatId: SabrFormatId,
        mimeType: String,
        initSegment: ByteArray?,
        payload: ByteArray,
    ) {
        if (extractor == null || activeFormatKey != formatId.key) {
            beginNewEpoch(formatId, mimeType, initSegment)
        }
        feedBytes(payload)
    }

    fun resetQueueAndEpoch() {
        releaseExtractor()
        activeFormatKey = null
        virtualOffset = 0L
        sampleQueue.reset(false)
    }

    fun release() {
        releaseExtractor()
        sampleQueue.release()
    }

    fun getLargestQueuedTimestampUs(): Long = sampleQueue.largestQueuedTimestampUs

    private fun feedBytes(bytes: ByteArray) {
        val ext = extractor ?: return
        val inputStream = ByteArrayInputStream(bytes)
        val input = DefaultExtractorInput(
            ArrayDataReader(inputStream),
            virtualOffset,
            virtualOffset + bytes.size,
        )
        var result = Extractor.RESULT_CONTINUE
        try {
            while (result != Extractor.RESULT_END_OF_INPUT) {
                if (input.position - virtualOffset >= bytes.size) break
                result = ext.read(input, positionHolder)
                if (result == Extractor.RESULT_SEEK) {
                    break
                }
            }
        } catch (e: ParserException) {
            throw e
        } catch (_: IOException) {
        } finally {
            virtualOffset += bytes.size
        }
    }

    private fun releaseExtractor() {
        extractor?.release()
        extractor = null
    }

    private fun createExtractor(mimeType: String): Extractor {
        val lower = mimeType.lowercase()
        return if (lower.contains("webm") || lower.contains("matroska")) {
            MatroskaExtractor(
                SubtitleParser.Factory.UNSUPPORTED,
                MatroskaExtractor.FLAG_EMIT_RAW_SUBTITLE_DATA or MatroskaExtractor.FLAG_DISABLE_SEEK_FOR_CUES,
            )
        } else {
            FragmentedMp4Extractor(
                SubtitleParser.Factory.UNSUPPORTED,
                FragmentedMp4Extractor.FLAG_EMIT_RAW_SUBTITLE_DATA,
            )
        }
    }

    private class ArrayDataReader(
        private val stream: ByteArrayInputStream,
    ) : androidx.media3.common.DataReader {
        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            return stream.read(buffer, offset, length)
        }
    }

    private object NoOpTrackOutput : TrackOutput {
        override fun format(format: Format) = Unit
        override fun sampleData(
            input: androidx.media3.common.DataReader,
            length: Int,
            allowEndOfInput: Boolean,
            sampleDataPart: Int,
        ): Int {
            val skip = ByteArray(minOf(length, 4096))
            val read = input.read(skip, 0, skip.size)
            return if (read < 0) C.RESULT_END_OF_INPUT else read
        }

        override fun sampleData(data: ParsableByteArray, length: Int, sampleDataPart: Int) {
            data.skipBytes(length)
        }

        override fun sampleMetadata(
            timeUs: Long,
            flags: Int,
            size: Int,
            offset: Int,
            cryptoData: TrackOutput.CryptoData?,
        ) = Unit
    }

    companion object {
        fun mimeTypeForContainer(mimeType: String, isVideo: Boolean): String {
            val lower = mimeType.lowercase()
            return when {
                lower.contains("webm") -> if (isVideo) MimeTypes.VIDEO_WEBM else MimeTypes.AUDIO_WEBM
                else -> if (isVideo) MimeTypes.VIDEO_MP4 else MimeTypes.AUDIO_MP4
            }
        }
    }
}
