package com.ktuber.mediaengine.download

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import kotlin.math.abs

object AdaptiveMediaMuxer {
    fun mux(video: File, audio: File, output: File) {
        val inputs = listOf(video.canonicalFile, audio.canonicalFile)
        val target = output.canonicalFile
        require(inputs.distinct().size == 2 && target !in inputs) { "Media paths must be distinct" }
        require(inputs.all { it.isFile && it.length() > 0 }) { "Missing or empty media track" }
        require(!output.exists() && output.parentFile?.isDirectory == true) {
            "Invalid mux output path"
        }
        muxAtomically(video, audio, output) { staging ->
            withExtractor(video) { videoExtractor ->
                withExtractor(audio) { audioExtractor ->
                    val videoFormat = selectTrack(videoExtractor, "video/")
                    val audioFormat = selectTrack(audioExtractor, "audio/")
                    val outputFormat = container(
                        output.extension,
                        videoFormat.getString(MediaFormat.KEY_MIME),
                        audioFormat.getString(MediaFormat.KEY_MIME),
                        Build.VERSION.SDK_INT,
                    )
                    val muxer = MediaMuxer(staging.path, outputFormat)
                    try {
                        if (output.extension == "mp4" && videoFormat.containsKey(MediaFormat.KEY_ROTATION)) {
                            muxer.setOrientationHint(videoFormat.getInteger(MediaFormat.KEY_ROTATION))
                        }
                        val videoTrack = muxer.addTrack(videoFormat)
                        val audioTrack = muxer.addTrack(audioFormat)
                        muxer.start()
                        copySamples(
                            videoExtractor, audioExtractor, muxer, videoTrack, audioTrack,
                            maxOf(videoFormat.maxInputSize(), audioFormat.maxInputSize()),
                        )
                        muxer.stop()
                    } finally {
                        muxer.release()
                    }
                    withExtractor(staging) { result ->
                        validateDuration(videoFormat, selectTrack(result, "video/"))
                        validateDuration(audioFormat, selectTrack(result, "audio/"))
                    }
                }
            }
        }
    }

    internal fun container(extension: String, video: String?, audio: String?, sdk: Int): Int {
        if (extension == "mp4" && audio == MediaFormat.MIMETYPE_AUDIO_AAC &&
            (video == MediaFormat.MIMETYPE_VIDEO_AVC ||
                video == MediaFormat.MIMETYPE_VIDEO_HEVC && sdk >= 24 ||
                video == MediaFormat.MIMETYPE_VIDEO_AV1 && sdk >= 34)
        ) return MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
        if (extension == "webm" && sdk >= 29 && audio == MediaFormat.MIMETYPE_AUDIO_OPUS &&
            video == MediaFormat.MIMETYPE_VIDEO_VP9
        ) return MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM
        throw IllegalArgumentException("Incompatible tracks for .$extension on this Android version")
    }

    internal fun muxAtomically(video: File, audio: File, output: File, write: (File) -> Unit) {
        val staging = File("${output.path}.mux.part")
        if (!staging.createNewFile()) throw IOException("Mux staging file already exists")
        try {
            write(staging)
            if (staging.length() <= 0) throw IOException("Muxed output is empty")
            RandomAccessFile(staging, "rw").use { it.fd.sync() }
            if (output.exists() || !staging.renameTo(output)) {
                throw IOException("Could not finalize muxed media")
            }
            video.delete()
            audio.delete()
        } finally {
            staging.delete()
        }
    }

    private inline fun <T> withExtractor(file: File, read: (MediaExtractor) -> T): T {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            return read(extractor)
        } finally {
            extractor.release()
        }
    }

    private fun selectTrack(extractor: MediaExtractor, prefix: String): MediaFormat {
        for (index in 0 until extractor.trackCount) {
            val format = extractor.getTrackFormat(index)
            if (format.getString(MediaFormat.KEY_MIME)?.startsWith(prefix) == true) {
                extractor.selectTrack(index)
                return format
            }
        }
        throw IllegalArgumentException("Missing ${prefix.trimEnd('/')} track")
    }

    private fun validateDuration(input: MediaFormat, output: MediaFormat) {
        val duration = output.durationUs()
        val expected = input.durationUs()
        if (duration <= 0 || expected > 0 && abs(duration - expected) > maxOf(1_000_000L, expected / 100)) {
            throw IOException("Muxed track duration is invalid")
        }
    }

    private fun MediaFormat.durationUs(): Long =
        if (containsKey(MediaFormat.KEY_DURATION)) getLong(MediaFormat.KEY_DURATION) else 0

    private fun MediaFormat.maxInputSize(): Int =
        if (containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 0

    private fun copySamples(
        video: MediaExtractor,
        audio: MediaExtractor,
        muxer: MediaMuxer,
        videoTrack: Int,
        audioTrack: Int,
        maxInputSize: Int,
    ) {
        var buffer = ByteBuffer.allocateDirect(maxOf(1024 * 1024, maxInputSize))
        val info = MediaCodec.BufferInfo()
        if (video.sampleTrackIndex < 0 || audio.sampleTrackIndex < 0) {
            throw IOException("Media track contains no samples")
        }
        val startOffsetUs = minOf(0L, video.sampleTime, audio.sampleTime)
        // Interleave the two sources while preserving each extractor's sample order.
        while (video.sampleTrackIndex >= 0 || audio.sampleTrackIndex >= 0) {
            val useVideo = audio.sampleTrackIndex < 0 ||
                video.sampleTrackIndex >= 0 && video.sampleTime <= audio.sampleTime
            val extractor = if (useVideo) video else audio
            if (Build.VERSION.SDK_INT >= 28) {
                val size = extractor.sampleSize
                if (size > Int.MAX_VALUE) throw IOException("Media sample is too large")
                if (size > buffer.capacity()) buffer = ByteBuffer.allocateDirect(size.toInt())
            }
            val flags = extractor.sampleFlags
            if (flags and (MediaExtractor.SAMPLE_FLAG_ENCRYPTED or MediaExtractor.SAMPLE_FLAG_PARTIAL_FRAME) != 0) {
                throw IOException("Unsupported encoded media sample")
            }
            buffer.clear()
            val size = extractor.readSampleData(buffer, 0)
            if (size <= 0 || size > buffer.capacity()) throw IOException("Invalid media sample size")
            info.set(
                0, size, extractor.sampleTime - startOffsetUs,
                if (flags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0,
            )
            muxer.writeSampleData(if (useVideo) videoTrack else audioTrack, buffer, info)
            extractor.advance()
        }
    }
}
