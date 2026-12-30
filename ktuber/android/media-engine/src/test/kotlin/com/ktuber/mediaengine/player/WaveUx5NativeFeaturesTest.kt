package com.ktuber.mediaengine.player

import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.InnerTubeParser
import com.ktuber.mediaengine.extractor.ParsePlayerResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class WaveUx5NativeFeaturesTest {

    @Test
    fun parserExtractsStoryboardSpecAndCaptionTranslatability() {
        val json = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": {
            "videoId": "sb123456789",
            "title": "Storyboard Demo",
            "lengthSeconds": "300"
          },
          "storyboards": {
            "playerStoryboardSpecRenderer": {
              "spec": "https://i.ytimg.com/sb/sb123456789/storyboard3_L${'$'}L/${'$'}N.jpg?sqp=-oaymwENSDfyq4qpAwVwAcABBqLzl_8DBgjS08GuBg==|48#27#100#10#10#0#default#abc|80#45#150#10#10#2000#M${'$'}M#def|160#90#150#5#5#2000#M${'$'}M#ghi"
            }
          },
          "captions": {
            "playerCaptionsTracklistRenderer": {
              "captionTracks": [
                {
                  "baseUrl": "https://www.youtube.com/api/timedtext?v=sb123456789&lang=en",
                  "languageCode": "en",
                  "name": { "simpleText": "English" },
                  "isTranslatable": true
                },
                {
                  "baseUrl": "https://www.youtube.com/api/timedtext?v=sb123456789&lang=ja",
                  "languageCode": "ja",
                  "name": { "simpleText": "Japanese" },
                  "isTranslatable": false
                }
              ]
            }
          },
          "streamingData": {
            "expiresInSeconds": "21600",
            "formats": [
              {
                "itag": 18,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=18&expire=1900000000",
                "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                "bitrate": 500000,
                "width": 640,
                "height": 360
              }
            ]
          }
        }
        """.trimIndent()

        val result = InnerTubeParser.parsePlayerResponse(
            videoId = "sb123456789",
            rawJson = json,
            clientUsed = "ANDROID",
            userAgent = "TestAgent",
            protocol = "h3",
            extractLatencyMs = 10L,
        )
        assertTrue(result is ParsePlayerResult.Success)
        val manifest = (result as ParsePlayerResult.Success).manifest
        assertNotNull(manifest.storyboardSpec)
        assertTrue(manifest.storyboardSpec!!.contains("160#90#150#5#5#2000"))
        assertEquals(2, manifest.captionTracks.size)
        assertTrue(manifest.captionTracks[0].isTranslatable)
        assertFalse(manifest.captionTracks[1].isTranslatable)
    }

    @Test
    fun sessionAudioEffectsTracksAndClampsLoudnessGain() {
        val effects = SessionAudioEffects()
        assertFalse(effects.requested)
        assertFalse(effects.hasPendingLoudness)

        effects.configure(emptyList(), bassBoost = 0, virtualizer = 0, loudnessMb = 1500)
        assertTrue(effects.requested)
        assertTrue(effects.hasPendingLoudness)

        val statusNoSession = effects.bind(0)
        assertEquals(false, statusNoSession["applied"])
        assertTrue(statusNoSession.containsKey("loudnessSupported"))
        assertNull(statusNoSession["error"])

        effects.configure(emptyList(), bassBoost = 0, virtualizer = 0, loudnessMb = 0)
        assertFalse(effects.requested)
        assertFalse(effects.hasPendingLoudness)
        assertEquals(true, effects.bind(0)["applied"])
    }

    @Test
    fun enginePersistsSkipSilenceAndLoudnessOnSlot() {
        val engine = KtuberMedia3Engine(ApplicationProvider.getApplicationContext())
        try {
            assertFalse(engine.isSkipSilenceEnabled(KtuberMedia3Engine.SLOT_MAIN))
            assertTrue(engine.setSkipSilence(KtuberMedia3Engine.SLOT_MAIN, true))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue(engine.isSkipSilenceEnabled(KtuberMedia3Engine.SLOT_MAIN))

            val loudnessStatus = engine.setEqualizer(
                KtuberMedia3Engine.SLOT_MAIN,
                emptyList(),
                loudnessGainMb = 600,
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertTrue(loudnessStatus.containsKey("loudnessSupported"))
            assertTrue(engine.hasPendingLoudness(KtuberMedia3Engine.SLOT_MAIN))

            engine.setEqualizer(
                KtuberMedia3Engine.SLOT_MAIN,
                emptyList(),
                loudnessGainMb = 0,
            )
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse(engine.hasPendingLoudness(KtuberMedia3Engine.SLOT_MAIN))

            assertTrue(engine.setSkipSilence(KtuberMedia3Engine.SLOT_MAIN, false))
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertFalse(engine.isSkipSilenceEnabled(KtuberMedia3Engine.SLOT_MAIN))
        } finally {
            engine.releaseAll()
        }
    }
}
