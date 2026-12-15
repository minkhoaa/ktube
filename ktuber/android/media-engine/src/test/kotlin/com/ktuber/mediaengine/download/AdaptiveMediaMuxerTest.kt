package com.ktuber.mediaengine.download

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

class AdaptiveMediaMuxerTest {
    @get:Rule
    val folder = TemporaryFolder()

    @Test
    fun rejectsMissingEmptyAndAliasedInputsBeforeOpeningExtractor() {
        val video = folder.newFile("clip.video.part")
        val audio = folder.newFile("clip.audio.part").apply { writeText("audio") }
        val output = File(folder.root, "clip.mp4")
        assertThrows(IllegalArgumentException::class.java) { AdaptiveMediaMuxer.mux(video, audio, output) }
        video.writeText("video")
        assertThrows(IllegalArgumentException::class.java) { AdaptiveMediaMuxer.mux(video, video, output) }
        assertThrows(IllegalArgumentException::class.java) { AdaptiveMediaMuxer.mux(video, audio, video) }
        assertThrows(IllegalArgumentException::class.java) {
            AdaptiveMediaMuxer.mux(File(folder.root, "missing"), audio, output)
        }
        assertFalse(output.exists())
    }

    @Test
    fun selectsOnlySupportedCodecPairs() {
        val aac = "audio/mp4a-latm"
        assertEquals(0, AdaptiveMediaMuxer.container("mp4", "video/avc", aac, 24))
        assertEquals(0, AdaptiveMediaMuxer.container("mp4", "video/hevc", aac, 24))
        assertEquals(0, AdaptiveMediaMuxer.container("mp4", "video/av01", aac, 34))
        assertEquals(1, AdaptiveMediaMuxer.container("webm", "video/x-vnd.on2.vp9", "audio/opus", 29))
        assertThrows(IllegalArgumentException::class.java) {
            AdaptiveMediaMuxer.container("mp4", "video/av01", aac, 33)
        }
        assertThrows(IllegalArgumentException::class.java) {
            AdaptiveMediaMuxer.container("mp4", "video/avc", "audio/opus", 34)
        }
    }

    @Test
    fun cleansStagingOnErrorAndPreservesInputsUntilFinalRename() {
        val video = folder.newFile("clip.video.part").apply { writeText("video") }
        val audio = folder.newFile("clip.audio.part").apply { writeText("audio") }
        val output = File(folder.root, "clip.mp4")
        assertThrows(IOException::class.java) {
            AdaptiveMediaMuxer.muxAtomically(video, audio, output) { staging ->
                staging.writeText("invalid")
                throw IOException("invalid duration")
            }
        }
        assertThrows(IOException::class.java) {
            AdaptiveMediaMuxer.muxAtomically(video, audio, output) { }
        }
        assertEquals(setOf(video.name, audio.name), folder.root.list()!!.toSet())
        AdaptiveMediaMuxer.muxAtomically(video, audio, output) { staging ->
            assertTrue(video.exists() && audio.exists())
            assertFalse(output.exists())
            staging.writeText("validated output")
        }
        assertEquals(setOf(output.name), folder.root.list()!!.toSet())
        assertEquals("validated output", output.readText())
    }
}
