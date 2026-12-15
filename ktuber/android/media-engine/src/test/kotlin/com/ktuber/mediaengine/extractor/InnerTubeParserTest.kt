package com.ktuber.mediaengine.extractor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class InnerTubeParserTest {

    @Test
    fun parsesAndroid20MultiAudioWithVietnameseDubInitIndexRangesAndCaptions() {
        val fetchedAtMs = 1_750_000_000_000L
        val earliestExpireSec = 1_750_020_000L
        val laterExpireSec = 1_750_025_000L

        val androidPlayerJson = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": {
            "videoId": "0e3GPea1Tyg",
            "title": "Squid Game In Real Life! \u2014 Ti\u1ebfng Vi\u1ec7t",
            "lengthSeconds": "1542",
            "isLiveContent": false
          },
          "streamingData": {
            "expiresInSeconds": "21540",
            "serverAbrStreamingUrl": "https://rr3---sn-42u-nbos.googlevideo.com/videoplayback?sabr=1&expire=$laterExpireSec",
            "formats": [
              {
                "itag": 18,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=$laterExpireSec&itag=18&clen=48210345",
                "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                "bitrate": 540000,
                "width": 640,
                "height": 360,
                "fps": 30,
                "qualityLabel": "360p",
                "approxDurationMs": "1542100"
              }
            ],
            "adaptiveFormats": [
              {
                "itag": 399,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=$earliestExpireSec&itag=399&mime=video%2Fmp4",
                "mimeType": "video/mp4; codecs=\"av01.0.08M.08\"",
                "bitrate": 2400000,
                "averageBitrate": 1950000,
                "width": 1920,
                "height": 1080,
                "fps": 60,
                "qualityLabel": "1080p60",
                "contentLength": "375000000",
                "approxDurationMs": "1542080",
                "initRange": { "start": "0", "end": "699" },
                "indexRange": { "start": "700", "end": "4512" }
              },
              {
                "itag": 248,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=$laterExpireSec&itag=248&mime=video%2Fwebm",
                "mimeType": "video/webm; codecs=\"vp9\"",
                "bitrate": 2100000,
                "width": 1920,
                "height": 1080,
                "fps": 30,
                "qualityLabel": "1080p",
                "contentLength": 310000000,
                "approxDurationMs": 1542080,
                "initRange": { "start": 0, "end": 221 },
                "indexRange": { "start": 222, "end": 5310 }
              },
              {
                "itag": 137,
                "signatureCipher": "s=abc&sp=sig&url=https%3A%2F%2Fexample.com",
                "mimeType": "video/mp4; codecs=\"avc1.640028\"",
                "bitrate": 3000000
              },
              {
                "itag": 251,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=$laterExpireSec&itag=251&mime=audio%2Fwebm",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 134000,
                "averageBitrate": 128000,
                "contentLength": "24800000",
                "approxDurationMs": "1542081",
                "initRange": { "start": "0", "end": "271" },
                "indexRange": { "start": "272", "end": "4890" },
                "xtags": "acont=original:lang=en",
                "audioTrack": {
                  "id": "en.4",
                  "displayName": "English original",
                  "audioIsDefault": true,
                  "isAutoDubbed": false
                }
              },
              {
                "itag": 251,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=$laterExpireSec&itag=251&mime=audio%2Fwebm&xtags=vi",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 132000,
                "contentLength": "24500000",
                "approxDurationMs": "1542081",
                "initRange": { "start": "0", "end": "271" },
                "indexRange": { "start": "272", "end": "4890" },
                "xtags": "acont=dubbed-auto:lang=vi",
                "audioTrack": {
                  "id": "vi.3",
                  "displayName": "Vietnamese",
                  "audioIsDefault": false,
                  "isAutoDubbed": true
                }
              },
              {
                "itag": 140,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=$laterExpireSec&itag=140&mime=audio%2Fmp4",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 129000,
                "xtags": "acont=dubbed:lang=es",
                "audioTrack": {
                  "id": "es-419.3",
                  "displayName": "Spanish (Latin America)",
                  "audioIsDefault": false
                }
              }
            ]
          },
          "captions": {
            "playerCaptionsTracklistRenderer": {
              "captionTracks": [
                {
                  "baseUrl": "https://www.youtube.com/api/timedtext?v=0e3GPea1Tyg&lang=vi",
                  "languageCode": "vi",
                  "vssId": ".vi",
                  "name": { "simpleText": "Tiếng Việt" }
                },
                {
                  "baseUrl": "https://www.youtube.com/api/timedtext?v=0e3GPea1Tyg&lang=en&kind=asr",
                  "languageCode": "en",
                  "kind": "asr",
                  "vssId": "a.en",
                  "name": { "runs": [ { "text": "English" }, { "text": " (auto-generated)" } ] }
                }
              ]
            }
          }
        }
        """.trimIndent()

        val result = InnerTubeParser.parsePlayerResponse(
            videoId = "0e3GPea1Tyg",
            rawJson = androidPlayerJson,
            clientUsed = "ANDROID_20_10_38",
            userAgent = ClientConfigStore.DEFAULT_ANDROID.userAgent,
            protocol = "h3",
            extractLatencyMs = 142L,
            fetchedAtMs = fetchedAtMs,
        )

        assertTrue(result is ParsePlayerResult.Success)
        val manifest = (result as ParsePlayerResult.Success).manifest
        assertEquals("0e3GPea1Tyg", manifest.videoId)
        assertEquals("Squid Game In Real Life! — Tiếng Việt", manifest.title)
        assertEquals(1_542_000L, manifest.durationMs)
        assertFalse(manifest.isLive)
        assertEquals("ANDROID_20_10_38", manifest.clientUsed)
        assertEquals("h3", manifest.protocol)
        assertEquals(142L, manifest.extractLatencyMs)
        assertNotNull(manifest.serverAbrStreamingUrl)

        // Cipher-only itag 137 must be ignored; 2 adaptive video streams remain.
        assertEquals(2, manifest.videoStreams.size)
        val av1 = manifest.videoStreams[0]
        assertEquals(399, av1.itag)
        assertEquals("video/mp4", av1.mimeType)
        assertEquals("av01.0.08M.08", av1.codecs)
        assertEquals(1920, av1.width)
        assertEquals(1080, av1.height)
        assertEquals(60, av1.fps)
        assertEquals("1080p60", av1.qualityLabel)
        assertEquals(1950000, av1.averageBitrate)
        assertEquals(375_000_000L, av1.contentLength)
        assertEquals(1_542_080L, av1.approxDurationMs)
        assertEquals(ByteRange(0L, 699L), av1.initRange)
        assertEquals(ByteRange(700L, 4512L), av1.indexRange)
        assertTrue(av1.isVideo)
        assertFalse(av1.isAudio)
        assertFalse(av1.isProgressive)

        // Multi-audio tracks preserved including vi.3 auto-dubbed.
        assertEquals(3, manifest.audioStreams.size)
        val enAudio = manifest.audioStreams[0].audioTrack!!
        assertEquals("en.4", enAudio.id)
        assertEquals("en", enAudio.languageCode)
        assertTrue(enAudio.isDefault)
        assertFalse(enAudio.isAutoDubbed)

        val viAudio = manifest.audioStreams[1].audioTrack!!
        assertEquals("vi.3", viAudio.id)
        assertEquals("Vietnamese", viAudio.displayName)
        assertEquals("vi", viAudio.languageCode)
        assertFalse(viAudio.isDefault)
        assertTrue(viAudio.isAutoDubbed)

        val esAudio = manifest.audioStreams[2].audioTrack!!
        assertEquals("es-419.3", esAudio.id)
        assertEquals("es-419", esAudio.languageCode)
        assertFalse(esAudio.isAutoDubbed)

        // Progressive stream parsed with clen extracted from URL.
        assertEquals(1, manifest.progressiveStreams.size)
        assertEquals(48_210_345L, manifest.progressiveStreams[0].contentLength)
        assertTrue(manifest.progressiveStreams[0].isProgressive)
        assertTrue(manifest.progressiveStreams[0].isVideo)
        assertTrue(manifest.progressiveStreams[0].isAudio)

        // Captions parsed for both simpleText and runs + ASR detection.
        assertEquals(2, manifest.captionTracks.size)
        assertEquals("vi", manifest.captionTracks[0].languageCode)
        assertEquals("Tiếng Việt", manifest.captionTracks[0].name)
        assertFalse(manifest.captionTracks[0].isAutoGenerated)
        assertEquals("en", manifest.captionTracks[1].languageCode)
        assertEquals("English (auto-generated)", manifest.captionTracks[1].name)
        assertTrue(manifest.captionTracks[1].isAutoGenerated)

        // Expiration = earliest expire= epoch * 1000 - 15 minutes safety margin.
        assertEquals(
            earliestExpireSec * 1_000L - InnerTubeParser.EXPIRE_SAFETY_MARGIN_MS,
            manifest.expiresAtMs,
        )

        // GGC host extraction prefers rr*.googlevideo.com.
        assertEquals(
            "rr2---sn-42u-nbos.googlevideo.com",
            InnerTubeParser.extractPrimaryGgcHost(manifest),
        )
    }

    @Test
    fun parsesIosAndAndroidVrLiveManifestsWithPathExpire() {
        val liveExpireSec = 1_750_030_000L
        val vrLiveJson = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": {
            "videoId": "rFZHOHl-L8A",
            "title": "Lofi Live 24/7",
            "lengthSeconds": "0",
            "isLive": true,
            "isLiveContent": true
          },
          "streamingData": {
            "hlsManifestUrl": "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/$liveExpireSec/id/rFZHOHl-L8A/file/index.m3u8",
            "dashManifestUrl": "https://manifest.googlevideo.com/api/manifest/dash/expire/$liveExpireSec/id/rFZHOHl-L8A"
          }
        }
        """.trimIndent()

        val result = InnerTubeParser.parsePlayerResponse(
            videoId = "rFZHOHl-L8A",
            rawJson = vrLiveJson,
            clientUsed = "ANDROID_VR_1_65_10",
            userAgent = ClientConfigStore.DEFAULT_ANDROID_VR.userAgent,
            protocol = "h3",
            extractLatencyMs = 88L,
            fetchedAtMs = 1_750_000_000_000L,
        )

        assertTrue(result is ParsePlayerResult.Success)
        val manifest = (result as ParsePlayerResult.Success).manifest
        assertTrue(manifest.isLive)
        assertEquals(0L, manifest.durationMs)
        assertNotNull(manifest.hlsManifestUrl)
        assertNotNull(manifest.dashManifestUrl)
        assertEquals(
            liveExpireSec * 1_000L - InnerTubeParser.EXPIRE_SAFETY_MARGIN_MS,
            manifest.expiresAtMs,
        )
        assertEquals("manifest.googlevideo.com", InnerTubeParser.extractPrimaryGgcHost(manifest))

        // IOS payload inferring auto-dubbed from xtags when isAutoDubbed boolean is omitted.
        val iosJson = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "videoId": "dQw4w9WgXcQ", "title": "IOS Test", "lengthSeconds": "212" },
          "streamingData": {
            "hlsManifestUrl": "https://manifest.googlevideo.com/api/manifest/hls_variant/expire/$liveExpireSec/file/index.m3u8",
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn-a5mekn6k.googlevideo.com/videoplayback?expire=$liveExpireSec&itag=140",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000,
                "xtags": "acont=dubbed-auto:lang=vi",
                "audioTrack": { "id": "vi.3", "displayName": "Vietnamese", "audioIsDefault": false }
              }
            ]
          }
        }
        """.trimIndent()
        val iosRes = InnerTubeParser.parsePlayerResponse(
            videoId = "dQw4w9WgXcQ",
            rawJson = iosJson,
            clientUsed = "IOS_20_10_4",
            userAgent = ClientConfigStore.DEFAULT_IOS.userAgent,
            protocol = "h3",
            extractLatencyMs = 95L,
        ) as ParsePlayerResult.Success
        assertEquals(1, iosRes.manifest.audioStreams.size)
        assertTrue(iosRes.manifest.audioStreams[0].audioTrack!!.isAutoDubbed)
        assertEquals("vi", iosRes.manifest.audioStreams[0].audioTrack!!.languageCode)
        assertEquals("rr1---sn-a5mekn6k.googlevideo.com", InnerTubeParser.extractPrimaryGgcHost(iosRes.manifest))
    }

    @Test
    fun reportsUnplayableStatusesAndParseErrorsCleanly() {
        val loginRequiredJson = """
        {
          "playabilityStatus": {
            "status": "LOGIN_REQUIRED",
            "reason": "Sign in to confirm you're not a bot"
          }
        }
        """.trimIndent()
        val loginRes = InnerTubeParser.parsePlayerResponse(
            videoId = "abc12345678",
            rawJson = loginRequiredJson,
            clientUsed = "ANDROID_VR_1_65_10",
            userAgent = "ua",
            protocol = "h2",
            extractLatencyMs = 50L,
        )
        assertTrue(loginRes is ParsePlayerResult.Unplayable)
        assertEquals("LOGIN_REQUIRED", (loginRes as ParsePlayerResult.Unplayable).status)
        assertEquals("Sign in to confirm you're not a bot", loginRes.reason)

        val brokenRes = InnerTubeParser.parsePlayerResponse(
            videoId = "abc12345678",
            rawJson = "{truncated",
            clientUsed = "ANDROID_20_10_38",
            userAgent = "ua",
            protocol = "h2",
            extractLatencyMs = 5L,
        )
        assertTrue(brokenRes is ParsePlayerResult.Unplayable)
        assertEquals("PARSE_ERROR", (brokenRes as ParsePlayerResult.Unplayable).status)
    }

    @Test
    fun clientConfigStoreEnforcesRoleSplitAndRuntimeVersionOverride() {
        val store = ClientConfigStore(context = null)

        val watchOrder = store.getProfilesForRole(PlaybackRole.WATCH).map { it.clientUsedLabel }
        assertEquals(
            listOf("ANDROID_20_10_38", "IOS_20_10_4", "ANDROID_VR_1_65_10"),
            watchOrder,
        )

        val shortsOrder = store.getProfilesForRole(PlaybackRole.SHORTS).map { it.clientUsedLabel }
        assertEquals(
            listOf("ANDROID_VR_1_65_10", "ANDROID_20_10_38", "IOS_20_10_4"),
            shortsOrder,
        )

        val liveOrder = store.getProfilesForRole(PlaybackRole.LIVE).map { it.clientUsedLabel }
        assertEquals(shortsOrder, liveOrder)

        val applied = store.applyRemoteConfigJson(
            """{"IOS":{"clientVersion":"20.12.9"},"ANDROID":{"clientVersion":"20.15.40"}}""",
        )
        assertTrue(applied)
        assertEquals("20.12.9", store.getProfile(ClientConfigStore.CLIENT_IOS).clientVersion)
        assertTrue(store.getProfile(ClientConfigStore.CLIENT_IOS).userAgent.contains("20.12.9"))
        assertEquals("ANDROID_20_15_40", store.getProfile(ClientConfigStore.CLIENT_ANDROID).clientUsedLabel)

        val iosProfile = store.getProfile(ClientConfigStore.CLIENT_IOS)
        val headers = store.buildPlayerRequestHeaders(iosProfile, visitorData = "CgTEST_VD")
        assertEquals("gzip", headers["Accept-Encoding"])
        assertEquals("5", headers["X-YouTube-Client-Name"])
        assertEquals("20.12.9", headers["X-YouTube-Client-Version"])
        assertEquals("CgTEST_VD", headers["X-Goog-Visitor-Id"])

        val body = store.buildPlayerRequestBody(
            videoId = "dQw4w9WgXcQ",
            profile = iosProfile,
            visitorData = "CgTEST_VD",
            poToken = "PO_TOKEN_XYZ",
        )
        val parsedBody = MiniJson.parse(body).asObjectOrNull()!!
        assertEquals("dQw4w9WgXcQ", parsedBody.str("videoId"))
        assertEquals("CgTEST_VD", parsedBody.obj("context")?.obj("client")?.str("visitorData"))
        assertEquals("PO_TOKEN_XYZ", parsedBody.obj("serviceIntegrityDimensions")?.str("poToken"))
        assertNull(parsedBody.obj("context")?.obj("client")?.int("androidSdkVersion"))
    }

    @Test
    fun parsesBase64ProtobufXtagsUnquotedCodecsAndMiniJsonEdgeCases() {
        // Real ANDROID 20.10.38 base64url protobuf xtags:
        // "dubbed-auto" -> "\n\u0014\n\u0005acont\u0012\u000bdubbed-auto\n\n\n\u0004lang\u0012\u0002vi"
        val autoDubbedXtags = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(
            "\n\u0014\n\u0005acont\u0012\u000bdubbed-auto\n\n\n\u0004lang\u0012\u0002vi".toByteArray(Charsets.ISO_8859_1),
        )
        // Human dubbed (NOT auto-dubbed): live capture from 0e3GPea1Tyg
        val humanDubbedXtags = "Cg8KBWFjb250EgZkdWJiZWQKCgoEbGFuZxICdmk"
        val json = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "videoId": "xtags_vid", "title": "Xtags", "lengthSeconds": "100" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 251,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=1800000000&itag=251",
                "mimeType": "audio/webm; codecs=opus",
                "bitrate": 128000,
                "xtags": "$autoDubbedXtags",
                "audioTrack": { "id": "vi.3", "displayName": "Tiếng Việt", "audioIsDefault": false }
              },
              {
                "itag": 139,
                "url": "https://rr2---sn-42u-nbos.googlevideo.com/videoplayback?expire=1800000000&itag=139",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.5\"",
                "bitrate": 48000,
                "xtags": "$humanDubbedXtags",
                "audioTrack": { "id": "vi.4", "displayName": "Tiếng Việt", "audioIsDefault": true }
              }
            ]
          }
        }
        """.trimIndent()

        val res = InnerTubeParser.parsePlayerResponse(
            videoId = "xtags_vid",
            rawJson = json,
            clientUsed = "ANDROID_20_10_38",
            userAgent = "ua",
            protocol = "h3",
            extractLatencyMs = 20L,
        ) as ParsePlayerResult.Success

        assertEquals("opus", res.manifest.audioStreams[0].codecs)
        assertTrue(res.manifest.audioStreams[0].audioTrack!!.isAutoDubbed)
        assertFalse(res.manifest.audioStreams[1].audioTrack!!.isAutoDubbed)

        // MiniJson: 64-bit overflow must NOT silently wrap to a bogus negative 32-bit Int,
        // and quoteString must escape JS line/paragraph separators U+2028/U+2029.
        val numObj = MiniJson.parse("""{"huge":3750000000,"ok":42}""").asObjectOrNull()!!
        assertNull(numObj.int("huge"))
        assertEquals(3_750_000_000L, numObj.long("huge"))
        assertEquals(42, numObj.int("ok"))
        val quoted = MiniJson.quoteString("a\u2028b\u2029c")
        assertTrue(quoted.contains("\\u2028"))
        assertTrue(quoted.contains("\\u2029"))
    }
}
