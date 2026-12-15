import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/innertube_context.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';

Map<String, dynamic> _buildMockPlayerPayload({
  required String videoId,
  required int expireEpochSeconds,
  bool includeViTrack = true,
  String? clientTag,
}) {
  return {
    'responseContext': {'visitorData': 'CgtTEST_VISITOR_DATA'},
    'playabilityStatus': {'status': 'OK'},
    'videoDetails': {
      'videoId': videoId,
      'title': 'Sample Video $videoId (${clientTag ?? 'ok'})',
      'lengthSeconds': '212',
      'isLiveContent': false,
    },
    'streamingData': {
      'hlsManifestUrl': 'https://manifest.googlevideo.com/api/manifest/hls_variant/$videoId',
      'dashManifestUrl': 'https://manifest.googlevideo.com/api/manifest/dash/$videoId',
      'serverAbrStreamingUrl': 'https://rr2---sn.googlevideo.com/videoplayback?sabr=1&expire=$expireEpochSeconds',
      'adaptiveFormats': [
        {
          'itag': 248,
          'mimeType': 'video/webm; codecs="vp9"',
          'width': 1920,
          'height': 1080,
          'fps': 60,
          'qualityLabel': '1080p60',
          'bitrate': 3500000,
          'averageBitrate': 2800000,
          'contentLength': '42000000',
          'approxDurationMs': '212000',
          'initRange': {'start': '0', 'end': '218'},
          'indexRange': {'start': '219', 'end': '1245'},
          'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=248&expire=$expireEpochSeconds',
        },
        {
          'itag': 136,
          'mimeType': 'video/mp4; codecs="avc1.4d401f"',
          'width': 1280,
          'height': 720,
          'bitrate': 1800000,
          'approxDurationMs': '212000',
          'initRange': {'start': 0, 'end': 740},
          'indexRange': {'start': 741, 'end': 1800},
          'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=136&expire=$expireEpochSeconds',
        },
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=251&lang=en&expire=$expireEpochSeconds',
          'audioTrack': {
            'id': 'en.4',
            'displayName': 'English original',
            'audioIsDefault': true,
          },
        },
        if (includeViTrack)
          {
            'itag': 251,
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 160000,
            'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=251&lang=vi&expire=$expireEpochSeconds',
            'audioTrack': {
              'id': 'vi.3',
              'displayName': 'Vietnamese (auto-dubbed)',
              'audioIsDefault': false,
            },
          },
      ],
    },
    'captions': {
      'playerCaptionsTracklistRenderer': {
        'captionTracks': [
          {
            'baseUrl': 'https://www.youtube.com/api/timedtext?v=$videoId&lang=vi',
            'name': {'runs': [{'text': 'Tiếng Việt'}]},
            'languageCode': 'vi',
          },
          // Duplicate language/type should be deduplicated
          {
            'baseUrl': 'https://www.youtube.com/api/timedtext?v=$videoId&lang=vi&dup=1',
            'name': {'simpleText': 'Tiếng Việt'},
            'languageCode': 'vi',
          },
          {
            'baseUrl': 'https://www.youtube.com/api/timedtext?v=$videoId&lang=en&kind=asr',
            'name': {'simpleText': 'English (auto-generated)'},
            'languageCode': 'en',
            'kind': 'asr',
          },
        ],
      },
    },
  };
}

void main() {
  test('InnertubeClient parses home feed JSON response including videoRenderer and lockupViewModel', () {
    final client = InnertubeClient();
    addTearDown(client.dispose);
    final mockJson = {
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'richGridRenderer': {
                    'contents': [
                      {
                        'richItemRenderer': {
                          'content': {
                            'videoRenderer': {
                              'videoId': 'dQw4w9WgXcQ',
                              'title': {'runs': [{'text': 'Sample Video'}]},
                              'ownerText': {
                                'runs': [
                                  {
                                    'text': 'Rick Astley',
                                    'navigationEndpoint': {
                                      'browseEndpoint': {'browseId': 'UC_rick'},
                                    },
                                  },
                                ],
                              },
                              'lengthText': {'simpleText': '3:32'},
                              'thumbnail': {
                                'thumbnails': [
                                  {'url': 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'},
                                ],
                              },
                            },
                          },
                        },
                      },
                      {
                        'richItemRenderer': {
                          'content': {
                            'lockupViewModel': {
                              'contentId': 'lockupHome1',
                              'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                              'contentImage': {
                                'thumbnailViewModel': {
                                  'image': {
                                    'sources': [
                                      {'url': 'https://i.ytimg.com/vi/lockupHome1/hqdefault.jpg'},
                                    ],
                                  },
                                },
                              },
                              'metadata': {
                                'lockupMetadataViewModel': {
                                  'title': {'content': 'Home Lockup Video'},
                                  'metadata': {
                                    'contentMetadataViewModel': {
                                      'metadataRows': [
                                        {
                                          'metadataParts': [
                                            {'text': {'content': 'Vietnam Creator'}},
                                          ],
                                        },
                                      ],
                                    },
                                  },
                                },
                              },
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    };

    final items = client.parseBrowseFeed(mockJson);
    expect(items.length, equals(2));
    expect(items[0].id, equals('dQw4w9WgXcQ'));
    expect(items[0].title, equals('Sample Video'));
    expect(items[0].author, equals('Rick Astley'));
    expect(items[0].channelId, equals('UC_rick'));
    expect(items[1].id, equals('lockupHome1'));
    expect(items[1].title, equals('Home Lockup Video'));
    expect(items[1].author, equals('Vietnam Creator'));
  });

  test('InnertubeClient parses StreamManifest metadata, ByteRanges, codecs, and Vietnamese audio tracks', () {
    final client = InnertubeClient();
    addTearDown(client.dispose);

    final mockPlayerJson = _buildMockPlayerPayload(
      videoId: '0e3GPea1Tyg',
      expireEpochSeconds: 1900000000,
    );

    final manifest = client.parsePlayerManifest('0e3GPea1Tyg', mockPlayerJson);
    expect(manifest.videoStreams, hasLength(2));
    expect(manifest.audioStreams, hasLength(2));
    expect(manifest.title, contains('0e3GPea1Tyg'));
    expect(manifest.approxDurationMs, equals(212000));
    expect(manifest.hlsManifestUrl, isNotNull);
    expect(manifest.dashManifestUrl, isNotNull);
    expect(manifest.serverAbrStreamingUrl, contains('sabr=1'));

    final vp9 = manifest.videoStreams.first;
    expect(vp9.codecs, equals('vp9'));
    expect(vp9.fps, equals(60));
    expect(vp9.contentLength, equals(42000000));
    expect(vp9.approxDurationMs, equals(212000));
    expect(vp9.initRange, equals(const ByteRange(start: 0, end: 218)));
    expect(vp9.indexRange, equals(const ByteRange(start: 219, end: 1245)));

    // Captions deduplicated & runs name parsed
    expect(manifest.captionTracks, hasLength(2));
    expect(manifest.captionTracks[0].languageCode, equals('vi'));
    expect(manifest.captionTracks[0].name, equals('Tiếng Việt'));
    expect(manifest.captionTracks[0].isAutoGenerated, isFalse);
    expect(manifest.captionTracks[1].languageCode, equals('en'));
    expect(manifest.captionTracks[1].isAutoGenerated, isTrue);

    // Vietnamese audio track detected even with vi.3 + inferred languageCode + isAutoDubbed
    final viTrack = manifest.findVietnameseAudioTrack();
    expect(viTrack, isNotNull);
    expect(viTrack!.id, equals('vi.3'));
    expect(viTrack.languageCode, equals('vi'));
    expect(viTrack.isAutoDubbed, isTrue);
    expect(viTrack.isDefault, isFalse);

    // availableQualities does not mutate videoStreams order
    expect(manifest.availableQualities, equals(['Auto', '1080p', '720p']));
    expect(manifest.videoStreams.first.itag, equals(248));
  });

  test('findVietnameseAudioTrack prefers original Vietnamese over auto-dubbed vi.* when both exist', () {
    final client = InnertubeClient();
    addTearDown(client.dispose);

    final json = {
      'streamingData': {
        'adaptiveFormats': [
          {
            'itag': 251,
            'mimeType': 'audio/webm; codecs="opus"',
            'url': 'https://googlevideo.com/vi_auto',
            'audioTrack': {
              'id': 'vi.3',
              'displayName': 'Vietnamese (auto-dubbed)',
              'audioIsDefault': false,
            },
          },
          {
            'itag': 140,
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'url': 'https://googlevideo.com/vi_orig',
            'audioTrack': {
              'id': 'vi.4',
              'displayName': 'Tiếng Việt gốc',
              'audioIsDefault': true,
            },
          },
        ],
      },
    };

    final manifest = client.parsePlayerManifest('vid_vi_both', json);
    final chosen = manifest.findVietnameseAudioTrack();
    expect(chosen, isNotNull);
    expect(chosen!.id, equals('vi.4'));
    expect(chosen.isAutoDubbed, isFalse);
  });

  test('Fused UTF-8 JSON decoder handles Vietnamese UTF-8, raw gzip bytes, and >150KB Isolate offload', () async {
    final utf8Bytes = utf8.encode(
      '{"title":"Sơn Tùng M-TP — Tiếng Việt chuẩn","count":42}',
    );
    final decoded = InnertubeClient.decodeJsonBytesSync(utf8Bytes);
    expect(decoded['title'], equals('Sơn Tùng M-TP — Tiếng Việt chuẩn'));
    expect(decoded['count'], equals(42));

    // Also transparently decompresses raw gzip bytes
    final gzipped = gzip.encode(utf8Bytes);
    final decodedGzip = InnertubeClient.decodeJsonBytesSync(gzipped);
    expect(decodedGzip['title'], equals('Sơn Tùng M-TP — Tiếng Việt chuẩn'));

    // Large payload (> 150 KB) exercises Isolate.run path on fetchWatchNext
    final filler = 'x' * 170000;
    final largeWatchNext = {
      'contents': {
        'twoColumnWatchNextResults': {
          'results': {
            'results': {
              'contents': [
                {
                  'videoPrimaryInfoRenderer': {
                    'title': {'simpleText': 'Large Payload Title'},
                  },
                },
                {
                  'videoSecondaryInfoRenderer': {
                    'attributedDescription': {'content': filler},
                  },
                },
              ],
            },
          },
        },
      },
    };

    final mockHttp = MockClient((req) async {
      expect(req.url.toString(), contains('?prettyPrint=false'));
      expect(req.headers['Accept-Encoding'], equals('gzip'));
      expect(req.headers['X-YouTube-Client-Name'], equals('1'));
      final bytes = utf8.encode(jsonEncode(largeWatchNext));
      expect(bytes.length, greaterThan(InnertubeClient.isolateDecodeThresholdBytes));
      return http.Response.bytes(bytes, 200);
    });

    final client = InnertubeClient(httpClient: mockHttp);
    addTearDown(client.dispose);
    final watchNext = await client.fetchWatchNext('big_vid');
    expect(watchNext.title, equals('Large Payload Title'));
    expect(watchNext.description.length, equals(170000));
  });

  test('getHomeFeed uses matching WEB headers + WEB payload + ?prettyPrint=false + gzip', () async {
    final requests = <http.Request>[];
    final mockHttp = MockClient((req) async {
      requests.add(req);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['context']['client']['clientName'], equals('WEB'));
      expect(
        body['context']['client']['clientVersion'],
        equals(InnertubeContext.webClientVersion),
      );
      expect(req.headers['X-YouTube-Client-Name'], equals('1'));
      expect(req.headers['Accept-Encoding'], equals('gzip'));
      expect(req.url.queryParameters['prettyPrint'], equals('false'));

      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'contents': {
              'twoColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'richGridRenderer': {
                          'contents': [
                            {
                              'richItemRenderer': {
                                'content': {
                                  'videoRenderer': {
                                    'videoId': 'home_vid_1',
                                    'title': {'simpleText': 'Home Video'},
                                    'ownerText': {'runs': [{'text': 'Channel'}]},
                                  },
                                },
                              },
                            },
                          ],
                        },
                      },
                    },
                  },
                ],
              },
            },
          }),
        ),
        200,
      );
    });

    final client = InnertubeClient(httpClient: mockHttp);
    addTearDown(client.dispose);

    final feed = await client.getHomeFeed();
    expect(requests, hasLength(1)); // No fallback search() triggered!
    expect(feed, hasLength(1));
    expect(feed.first.id, equals('home_vid_1'));
  });

  test('getPlayerManifest waterfalls IOS -> ANDROID -> ANDROID_VR and shorts prioritizes ANDROID_VR', () async {
    final seenClientNames = <String>[];
    final expireAt = DateTime.utc(2026, 6, 1, 12, 0).millisecondsSinceEpoch ~/ 1000;
    final fixedNow = DateTime.utc(2026, 6, 1, 10, 0);

    final mockHttp = MockClient((req) async {
      expect(req.url.toString(), endsWith('/player?prettyPrint=false'));
      expect(req.headers['Accept-Encoding'], equals('gzip'));
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final clientName = body['context']['client']['clientName'] as String;
      seenClientNames.add(clientName);

      if (body['videoId'] == 'vod_fallback') {
        if (clientName == 'IOS') {
          expect(req.headers['X-YouTube-Client-Name'], equals('5'));
          return http.Response('{"playabilityStatus":{"status":"LOGIN_REQUIRED"}}', 200);
        }
        if (clientName == 'ANDROID') {
          expect(req.headers['X-YouTube-Client-Name'], equals('3'));
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                _buildMockPlayerPayload(
                  videoId: 'vod_fallback',
                  expireEpochSeconds: expireAt,
                  clientTag: 'ANDROID',
                ),
              ),
            ),
            200,
          );
        }
      }

      if (body['videoId'] == 'short_fast') {
        expect(clientName, equals('ANDROID_VR'));
        expect(req.headers['X-YouTube-Client-Name'], equals('28'));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(
              _buildMockPlayerPayload(
                videoId: 'short_fast',
                expireEpochSeconds: expireAt,
                clientTag: 'ANDROID_VR',
              ),
            ),
          ),
          200,
        );
      }

      return http.Response('Not found', 404);
    });

    final client = InnertubeClient(httpClient: mockHttp, clock: () => fixedNow);
    addTearDown(client.dispose);

    final vod = await client.getPlayerManifest('vod_fallback');
    expect(seenClientNames, equals(['IOS', 'ANDROID']));
    expect(vod.clientUsed, equals('ANDROID_20_10_38'));
    expect(vod.findVietnameseAudioTrack()?.id, equals('vi.3'));

    seenClientNames.clear();
    final shortManifest = await client.getPlayerManifestWithOptions(
      'short_fast',
      isShort: true,
    );
    expect(seenClientNames, equals(['ANDROID_VR']));
    expect(shortManifest.clientUsed, equals('ANDROID_VR_1_65_10'));
  });

  test('Single-flight dedup, LRU eviction, expire-15min TTL, and clearCache race safety', () async {
    var now = DateTime.utc(2026, 6, 1, 10, 0);
    final expireAt = DateTime.utc(2026, 6, 1, 11, 0).millisecondsSinceEpoch ~/ 1000;
    var networkCalls = 0;
    Completer<void>? gate;

    final mockHttp = MockClient((req) async {
      networkCalls++;
      if (gate != null) {
        await gate.future;
      }
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final vid = body['videoId'] as String;
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(
            _buildMockPlayerPayload(
              videoId: vid,
              expireEpochSeconds: expireAt,
            ),
          ),
        ),
        200,
      );
    });

    final client = InnertubeClient(
      httpClient: mockHttp,
      clock: () => now,
      maxCacheSize: 3,
    );
    addTearDown(client.dispose);

    // 1. Single-flight deduplication: 5 concurrent calls -> 1 HTTP call
    gate = Completer<void>();
    final futures = List.generate(5, (_) => client.getPlayerManifest('vid_A'));
    gate.complete();
    gate = null;
    final manifests = await Future.wait(futures);
    expect(networkCalls, equals(1));
    expect(manifests.every((m) => identical(m, manifests.first)), isTrue);

    // 2. Cache hit at expire - 16 min (10:44 < 10:45 cutoff)
    now = DateTime.utc(2026, 6, 1, 10, 44);
    await client.getPlayerManifest('vid_A');
    expect(networkCalls, equals(1));

    // 3. Cache expired at expire - 14 min (10:46 >= 10:45 cutoff -> refetches!)
    now = DateTime.utc(2026, 6, 1, 10, 46);
    await client.getPlayerManifest('vid_A');
    expect(networkCalls, equals(2));

    // Reset clock before expire for LRU eviction test
    now = DateTime.utc(2026, 6, 1, 10, 10);
    client.clearCache();
    networkCalls = 0;

    await client.getPlayerManifest('lru_1'); // [lru_1]
    await client.getPlayerManifest('lru_2'); // [lru_1, lru_2]
    await client.getPlayerManifest('lru_3'); // [lru_1, lru_2, lru_3]
    expect(networkCalls, equals(3));
    expect(client.manifestCacheLength, equals(3));

    // Touch lru_1 so lru_2 becomes least-recently-used: [lru_2, lru_3, lru_1]
    await client.getPlayerManifest('lru_1');
    expect(networkCalls, equals(3));

    // Adding lru_4 evicts lru_2 (not lru_1!): [lru_3, lru_1, lru_4]
    await client.getPlayerManifest('lru_4');
    expect(networkCalls, equals(4));
    expect(client.manifestCacheLength, equals(3));

    // lru_1 is still cached; lru_2 triggers a new network request
    await client.getPlayerManifest('lru_1');
    expect(networkCalls, equals(4));
    await client.getPlayerManifest('lru_2');
    expect(networkCalls, equals(5));

    // 4. clearCache() during an in-flight request prevents stale repopulation
    gate = Completer<void>();
    final inFlight = client.getPlayerManifest('wifi_vid');
    client.clearCache(); // Simulates Wi-Fi -> 4G switch while request is in flight
    gate.complete();
    gate = null;
    await inFlight;
    expect(client.manifestCacheLength, equals(0));
  });

  test('search, fetchShortsFeed, and fetchLiveChat use WEB InnerTube without youtube_explode_dart', () async {
    final endpoints = <String>[];
    final mockHttp = MockClient((req) async {
      endpoints.add(req.url.path);
      expect(req.url.queryParameters['prettyPrint'], equals('false'));
      expect(req.headers['X-YouTube-Client-Name'], equals('1'));

      if (req.url.path.endsWith('/search')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        if (body['query'] == '#shorts') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'contents': {
                  'shortsLockupViewModel': {
                    'entityId': 'shorts-shelf-item-sh_99',
                    'overlayMetadata': {
                      'primaryText': {'content': 'Search Short'},
                    },
                    'thumbnailViewModel': {
                      'image': {
                        'sources': [
                          {'url': 'https://i.ytimg.com/vi/sh_99/oardefault.jpg'},
                        ],
                      },
                    },
                  },
                },
              }),
            ),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'contents': {
                'twoColumnSearchResultsRenderer': {
                  'primaryContents': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'itemSectionRenderer': {
                            'contents': [
                              {
                                'videoRenderer': {
                                  'videoId': 'search_1',
                                  'title': {'simpleText': 'Flutter Media3'},
                                  'ownerText': {'runs': [{'text': 'Dev'}]},
                                },
                              },
                            ],
                          },
                        },
                      ],
                    },
                  },
                },
              },
            }),
          ),
          200,
        );
      }

      if (req.url.path.endsWith('/browse')) {
        // Return empty FEshorts to verify fallback to WEB /search #shorts
        return http.Response('{}', 200);
      }

      if (req.url.path.endsWith('/live_chat/get_live_chat')) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'continuationContents': {
                'liveChatContinuation': {
                  'actions': [
                    {
                      'addChatItemAction': {
                        'item': {
                          'liveChatTextMessageRenderer': {
                            'id': 'msg_1',
                            'authorName': {'simpleText': 'Viewer1'},
                            'message': {'runs': [{'text': 'Hello live!'}]},
                          },
                        },
                      },
                    },
                  ],
                  'continuations': [
                    {'timedContinuationData': {'continuation': 'NEXT_CHAT'}},
                  ],
                },
              },
            }),
          ),
          200,
        );
      }

      return http.Response('{}', 200);
    });

    final client = InnertubeClient(httpClient: mockHttp);
    addTearDown(client.dispose);

    final searchRes = await client.search('flutter media3');
    expect(searchRes, hasLength(1));
    expect(searchRes.first.id, equals('search_1'));

    final shorts = (await client.fetchShortsFeed()).items;
    expect(shorts, hasLength(1));
    expect(shorts.first.videoId, equals('sh_99'));
    expect(
      shorts.first.thumbnailUrl,
      equals('https://i.ytimg.com/vi/sh_99/oardefault.jpg'),
    );
    // Must go straight to WEB /search #shorts without wasting a 400 call on /browse FEshorts
    expect(endpoints.where((p) => p.endsWith('/browse')), isEmpty);

    final chat = await client.fetchLiveChat('CHAT_TOKEN_1');
    expect(chat.messages, hasLength(1));
    expect(chat.messages.first.messageText, equals('Hello live!'));
    expect(chat.continuationToken, equals('NEXT_CHAT'));
  });

  test('Failed single-flight manifest request cleans up in-flight map so retry succeeds', () async {
    var attempts = 0;
    final expireAt =
        DateTime.utc(2026, 6, 1, 12, 0).millisecondsSinceEpoch ~/ 1000;
    final mockHttp = MockClient((req) async {
      attempts++;
      if (attempts <= 3) {
        // All 3 clients fail on first getPlayerManifest attempt
        return http.Response('Internal Server Error', 500);
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(
            _buildMockPlayerPayload(
              videoId: 'retry_vid',
              expireEpochSeconds: expireAt,
            ),
          ),
        ),
        200,
      );
    });

    final client = InnertubeClient(
      httpClient: mockHttp,
      clock: () => DateTime.utc(2026, 6, 1, 10, 0),
    );
    addTearDown(client.dispose);

    await expectLater(
      () => client.getPlayerManifest('retry_vid'),
      throwsException,
    );
    expect(attempts, equals(3)); // IOS -> ANDROID -> ANDROID_VR

    // Retry must succeed cleanly instead of returning a stuck failed Future
    final manifest = await client.getPlayerManifest('retry_vid');
    expect(manifest.videoId, equals('retry_vid'));
    expect(manifest.clientUsed, equals('IOS_20_10_4'));
    expect(attempts, equals(4));
  });

  test('getRelatedVideos delegates to WEB /next and fetchCaptions decodes WebVTT', () async {
    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/next')) {
        expect(req.headers['X-YouTube-Client-Name'], equals('1'));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'contents': {
                'twoColumnWatchNextResults': {
                  'secondaryResults': {
                    'secondaryResults': {
                      'results': [
                        {
                          'lockupViewModel': {
                            'contentId': 'rel_lockup_9',
                            'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                            'metadata': {
                              'lockupMetadataViewModel': {
                                'title': {'content': 'Related Lockup'},
                              },
                            },
                          },
                        },
                      ],
                    },
                  },
                },
              },
            }),
          ),
          200,
        );
      }
      return http.Response.bytes(
        gzip.encode(
          utf8.encode('WEBVTT\n\n00:00:01.000 --> 00:00:02.500\nXin chào!\n'),
        ),
        200,
      );
    });

    final client = InnertubeClient(httpClient: mockHttp);
    addTearDown(client.dispose);

    final related = await client.getRelatedVideos('src_vid');
    expect(related, hasLength(1));
    expect(related.first.id, equals('rel_lockup_9'));

    final captions = await client.fetchCaptions(
      'https://www.youtube.com/api/timedtext?v=src_vid&lang=vi',
    );
    expect(captions, hasLength(1));
    expect(captions.first.text, equals('Xin chào!'));
  });

  test('Live stream waterfall falls through IOS (no HLS/DASH) to ANDROID 20.10.38 and ignores empty-URL SABR-only streams', () async {
    final seenClients = <String>[];
    final mockHttp = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final clientName = body['context']['client']['clientName'] as String;
      seenClients.add(clientName);

      if (body['videoId'] == 'live_stream_1') {
        if (clientName == 'IOS') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'videoDetails': {
                  'videoId': 'live_stream_1',
                  'title': 'Live News',
                  'isLive': true,
                  'isLiveContent': true,
                },
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 137,
                      'mimeType': 'video/mp4; codecs="avc1"',
                      'url': 'https://rr2.googlevideo.com/live_seg',
                    },
                  ],
                },
              }),
            ),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'videoDetails': {
                'videoId': 'live_stream_1',
                'title': 'Live News',
                'isLive': true,
                'isLiveContent': true,
              },
              'streamingData': {
                'hlsManifestUrl': 'https://manifest.googlevideo.com/hls/live.m3u8',
                'dashManifestUrl': 'https://manifest.googlevideo.com/dash/live.mpd',
                'adaptiveFormats': [
                  {
                    'itag': 137,
                    'mimeType': 'video/mp4; codecs="avc1"',
                    'url': 'https://rr2.googlevideo.com/live_seg',
                  },
                ],
              },
            }),
          ),
          200,
        );
      }

      // SABR-only (empty URLs on IOS -> falls through to ANDROID)
      if (clientName == 'IOS') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'serverAbrStreamingUrl': 'https://rr2.googlevideo.com/sabr',
                'adaptiveFormats': [
                  {'itag': 248, 'mimeType': 'video/webm; codecs="vp9"'},
                ],
              },
            }),
          ),
          200,
        );
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(
            _buildMockPlayerPayload(
              videoId: 'sabr_vid',
              expireEpochSeconds: 1900000000,
            ),
          ),
        ),
        200,
      );
    });

    final client = InnertubeClient(
      httpClient: mockHttp,
      clock: () => DateTime.utc(2026, 6, 1, 10, 0),
    );
    addTearDown(client.dispose);

    final liveManifest = await client.getPlayerManifest('live_stream_1');
    expect(seenClients, equals(['IOS', 'ANDROID']));
    expect(liveManifest.isLive, isTrue);
    expect(liveManifest.clientUsed, equals('ANDROID_20_10_38'));
    expect(liveManifest.hlsManifestUrl, isNotNull);
    expect(liveManifest.dashManifestUrl, isNotNull);

    seenClients.clear();
    final sabrFallback = await client.getPlayerManifest('sabr_vid');
    expect(seenClients, equals(['IOS', 'ANDROID']));
    expect(sabrFallback.hasPlayableStreams, isTrue);

    // Blank videoId rejected immediately without network requests
    await expectLater(
      () => client.getPlayerManifest('   '),
      throwsArgumentError,
    );
  });

  test('getSearchSuggestions enforces UTF-8, decodes ISO-8859-1 fallback cleanly, and XML captions strip entity-encoded HTML tags', () async {
    var callCount = 0;
    final mockHttp = MockClient((req) async {
      if (req.url.host.contains('suggestqueries')) {
        callCount++;
        expect(req.url.queryParameters['oe'], equals('utf-8'));
        expect(req.url.queryParameters['ie'], equals('utf-8'));
        if (callCount == 1) {
          // UTF-8 gzipped response
          return http.Response.bytes(
            gzip.encode(
              utf8.encode(
                'window.google.ac.h(["son tung",[["sơn tùng m-tp",0],["sơn tùng",0]]])',
              ),
            ),
            200,
            headers: {'content-type': 'text/javascript; charset=UTF-8'},
          );
        }
        // ISO-8859-1 fallback response
        return http.Response.bytes(
          latin1.encode(
            r'window.google.ac.h(["son tung",[["s\u01A1n tùng m-tp",0]]])',
          ),
          200,
          headers: {'content-type': 'text/javascript; charset=ISO-8859-1'},
        );
      }
      // YouTube XML caption with entity-encoded <font><b> tags
      return http.Response.bytes(
        utf8.encode(
          '<?xml version="1.0" encoding="utf-8" ?><transcript>'
          '<text start="0.5" dur="2.0">&lt;font color=&quot;#00BCE7&quot;&gt;&lt;b&gt;Xin chào &amp; cảm ơn!&lt;/b&gt;&lt;/font&gt;</text>'
          '</transcript>',
        ),
        200,
      );
    });

    final client = InnertubeClient(httpClient: mockHttp);
    addTearDown(client.dispose);

    final utf8Sug = await client.getSearchSuggestions('son tung');
    expect(utf8Sug, equals(['sơn tùng m-tp', 'sơn tùng']));

    final latin1Sug = await client.getSearchSuggestions('son tung');
    expect(latin1Sug, equals(['sơn tùng m-tp']));

    final captions = await client.fetchCaptions(
      'https://www.youtube.com/api/timedtext?v=test&lang=vi',
    );
    expect(captions, hasLength(1));
    expect(captions.first.text, equals('Xin chào & cảm ơn!'));
  });

  test('clearCache() detaches in-flight requests so post-network-switch requests do not hang on stale sockets', () async {
    final gate1 = Completer<void>();
    var calls = 0;
    final mockHttp = MockClient((req) async {
      calls++;
      final currentCall = calls;
      if (currentCall == 1) {
        await gate1.future;
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(
            _buildMockPlayerPayload(
              videoId: 'net_switch_vid',
              expireEpochSeconds: 1900000000,
              clientTag: 'call_$currentCall',
            ),
          ),
        ),
        200,
      );
    });

    final client = InnertubeClient(
      httpClient: mockHttp,
      clock: () => DateTime.utc(2026, 6, 1, 10, 0),
    );
    addTearDown(client.dispose);

    final staleWifiFuture = client.getPlayerManifest('net_switch_vid');
    client.clearCache(); // Network switched Wi-Fi -> 4G

    // Second call must NOT wait on staleWifiFuture (gate1 is still pending!)
    final fresh4gManifest = await client.getPlayerManifest('net_switch_vid');
    expect(calls, equals(2));
    expect(fresh4gManifest.title, contains('call_2'));

    gate1.complete();
    await staleWifiFuture;
    // Cache must retain fresh4gManifest, not stale call_1
    final cached = await client.getPlayerManifest('net_switch_vid');
    expect(cached.title, contains('call_2'));
  });
}
