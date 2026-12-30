package com.ktuber.mediaengine.sabr

import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeParser
import com.ktuber.mediaengine.extractor.ParsePlayerResult
import com.ktuber.mediaengine.extractor.PlaybackIntent
import com.ktuber.mediaengine.extractor.PlaybackRole
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SabrProviderAndConfigTest {

    @Test
    fun clientConfigStoreOverridesSabrFlagSupportAndRoleOrder() {
        val store = ClientConfigStore()
        assertFalse(store.sabrEnabled)
        assertTrue(store.getProfile(ClientConfigStore.CLIENT_VISIONOS).supportsSabr)
        assertFalse(store.getProfile(ClientConfigStore.CLIENT_IOS_PRODUCER).supportsSabr)

        val applied = store.applyRemoteConfigJson(
            """
            {
              "sabrEnabled": true,
              "roleOrder": {"WATCH": ["MWEB", "VISIONOS", "IOS_PRODUCER"]},
              "VISIONOS": {"clientVersion": "1.05", "supportsSabr": false}
            }
            """.trimIndent(),
        )
        assertTrue(applied)
        assertTrue(store.sabrEnabled)
        assertFalse(store.getProfile(ClientConfigStore.CLIENT_VISIONOS).supportsSabr)
        assertEquals("1.05", store.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion)
        assertEquals(
            listOf("MWEB", "VISIONOS", "IOS_PRODUCER"),
            store.getProfilesForRole(PlaybackRole.WATCH).map { it.clientName },
        )
    }

    @Test
    fun innerTubeParserExtractsUstreamerConfigLastModifiedAndXtags() {
        val json = """
            {
              "videoDetails": {"videoId": "vid1", "title": "Hello", "lengthSeconds": "120"},
              "playabilityStatus": {"status": "OK"},
              "playerConfig": {
                "mediaCommonConfig": {
                  "mediaUstreamerRequestConfig": {
                    "videoPlaybackUstreamerConfig": "CgIIAQ=="
                  }
                }
              },
              "streamingData": {
                "serverAbrStreamingUrl": "https://rr1.googlevideo.com/videoplayback?sabr=1",
                "adaptiveFormats": [
                  {
                    "itag": 248,
                    "url": "https://rr1.googlevideo.com/videoplayback?expire=9999999999",
                    "mimeType": "video/webm; codecs=\"vp9\"",
                    "width": 1920,
                    "height": 1080,
                    "fps": 30,
                    "bitrate": 2000000,
                    "lastModified": "171234567890",
                    "xtags": "dr=1"
                  }
                ]
              }
            }
        """.trimIndent()
        val parsed = InnerTubeParser.parsePlayerResponse(
            videoId = "vid1",
            rawJson = json,
            clientUsed = "VISIONOS_1_02",
            userAgent = "UA",
            protocol = "h3",
            extractLatencyMs = 15L,
        )
        assertTrue(parsed is ParsePlayerResult.Success)
        val manifest = parsed.manifest
        assertEquals("CgIIAQ==", manifest.videoPlaybackUstreamerConfig)
        assertEquals(171234567890L, manifest.videoStreams.first().lastModifiedUs)
        assertEquals("dr=1", manifest.videoStreams.first().xtags)
    }

    @Test
    fun sabrProviderRejectsLiveUnknownAndSilentVideoOnly() {
        val provider = SabrStreamSourceProvider(enabled = true)
        val videoOnly = EngineStreamFormat(
            itag = 248, url = "https://rr1.googlevideo.com/vp", mimeType = "video/webm", codecs = "vp9",
            width = 1920, height = 1080, fps = 30, qualityLabel = "1080p", bitrate = 1_000_000,
            averageBitrate = null, contentLength = null, approxDurationMs = null,
            initRange = null, indexRange = null, audioTrack = null,
            isVideo = true, isAudio = false, isProgressive = false,
        )
        val base = EngineStreamManifest(
            videoId = "v1", title = "t", durationMs = 60_000L, isLive = false,
            clientUsed = "VISIONOS_1_02", userAgent = "UA", hlsManifestUrl = null, dashManifestUrl = null,
            serverAbrStreamingUrl = "https://rr1.googlevideo.com/videoplayback?sabr=1",
            videoStreams = listOf(videoOnly), audioStreams = emptyList(), progressiveStreams = emptyList(),
            captionTracks = emptyList(), fetchedAtMs = 0L, expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 10L, protocol = "h3",
        )
        assertTrue(provider.supports(base))
        assertFalse(provider.supports(base.copy(isLive = true, broadcastLifecycle = BroadcastLifecycle.LIVE_ACTIVE)))
        assertFalse(provider.supports(base.copy(broadcastLifecycle = BroadcastLifecycle.UNKNOWN)))
        assertFalse(provider.supports(base.copy(playbackIntent = PlaybackIntent.SILENT_VIDEO_ALLOWED)))
    }

    @Test
    fun circuitBreakerTripsAfterThreeFallbacksAndRecoversAfterCooldown() {
        var now = 1_000L
        val breaker = SabrCircuitBreaker(
            failureThreshold = 3,
            failureWindowMs = 600_000L,
            cooldownMs = 3_600_000L,
            clockMs = { now },
        )
        assertTrue(breaker.isAllowed())
        assertFalse(breaker.recordFallback(now))
        now += 10_000L
        assertFalse(breaker.recordFallback(now))
        now += 10_000L
        assertTrue(breaker.recordFallback(now))
        assertFalse(breaker.isAllowed(now))

        now += 3_600_001L
        assertTrue(breaker.isAllowed(now))
    }

    @Test
    fun resolveClientNamePreservesUnderscoredClients() {
        assertEquals("IOS_PRODUCER", ClientConfigStore.resolveClientName("IOS_PRODUCER_0_147_945"))
        assertEquals("ANDROID_VR", ClientConfigStore.resolveClientName("ANDROID_VR_1_65_10"))
        assertEquals("VISIONOS", ClientConfigStore.resolveClientName("VISIONOS_1_02"))
        assertEquals("ANDROID", ClientConfigStore.resolveClientName("ANDROID_20_10_38"))
        assertEquals("IOS", ClientConfigStore.resolveClientName("IOS_20_10_4"))
        assertEquals("MWEB", ClientConfigStore.resolveClientName("MWEB_2_20250401_00_00"))
        assertEquals("TVHTML5", ClientConfigStore.resolveClientName("TVHTML5_7_20250401_00_00"))
    }

    @Test
    fun sabrProviderHonorsDynamicEnabledProvider() {
        val store = ClientConfigStore()
        val provider = SabrStreamSourceProvider(
            enabled = false,
            enabledProvider = { store.sabrEnabled },
        )
        val video = EngineStreamFormat(
            itag = 248, url = "https://rr1.googlevideo.com/vp", mimeType = "video/webm", codecs = "vp9",
            width = 1920, height = 1080, fps = 30, qualityLabel = "1080p", bitrate = 1_000_000,
            averageBitrate = null, contentLength = null, approxDurationMs = null,
            initRange = null, indexRange = null, audioTrack = null,
            isVideo = true, isAudio = false, isProgressive = false,
        )
        val audio = video.copy(itag = 251, mimeType = "audio/webm", codecs = "opus", isVideo = false, isAudio = true)
        val manifest = EngineStreamManifest(
            videoId = "v1", title = "t", durationMs = 60_000L, isLive = false,
            clientUsed = "VISIONOS_1_02", userAgent = "UA", hlsManifestUrl = null, dashManifestUrl = null,
            serverAbrStreamingUrl = "https://rr1.googlevideo.com/videoplayback?sabr=1",
            videoStreams = listOf(video), audioStreams = listOf(audio), progressiveStreams = emptyList(),
            captionTracks = emptyList(), fetchedAtMs = 0L, expiresAtMs = Long.MAX_VALUE,
            extractLatencyMs = 10L, protocol = "h3",
        )
        assertFalse(provider.supports(manifest))
        store.setSabrEnabled(true)
        assertTrue(provider.supports(manifest))
        store.setSabrEnabled(false)
        assertFalse(provider.supports(manifest))
    }

    @Test
    fun playbackTelemetryRecordsSabrSessionMetricsInSnapshot() {
        val telemetry = com.ktuber.mediaengine.player.PlaybackTelemetry()
        telemetry.startSession(slot = "main", videoId = "vid-sabr")
        telemetry.markSabrMetrics(
            videoId = "vid-sabr",
            requests = 4,
            redirects = 1,
            reloads = 2,
            backoffMs = 750L,
            spsStatus = 1,
        )
        val snap = telemetry.getSnapshot("main")
        assertEquals(4, snap?.sabrRequests)
        assertEquals(1, snap?.sabrRedirects)
        assertEquals(2, snap?.sabrReloads)
        assertEquals(750L, snap?.sabrBackoffMs)
        assertEquals(1, snap?.sabrSpsStatus)
    }
}
