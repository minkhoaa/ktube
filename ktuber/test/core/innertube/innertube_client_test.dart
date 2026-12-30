import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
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
  test('non-WEB manifest responses never replace an authenticated visitor', () async {
    final client = InnertubeClient(httpClient: MockClient((_) async =>
      http.Response.bytes(utf8.encode(jsonEncode(_buildMockPlayerPayload(
        videoId: 'manifest', expireEpochSeconds: 2000000000,
      ))), 200),
    ))
      ..setAuthCredentials(cookie: 'SID=owner', sapisid: 'key')
      ..setVisitorData('owner');
    addTearDown(client.dispose);
    await client.getPlayerManifest('manifest');
    expect(client.visitorData, 'owner');
  });

  test(
    'incognito isolates discovery, suggestions and late /next visitor data',
    () async {
      final requests = <http.Request>[];
      final started = Completer<void>();
      final release = Completer<void>();
      final client =
          InnertubeClient(
              httpClient: MockClient((request) async {
                requests.add(request);
                if (request.method == 'GET') {
                  return http.Response('["q",[]]', 200);
                }
                if (request.url.path.endsWith('/next') && !started.isCompleted) {
                  started.complete();
                  await release.future;
                }
                return http.Response(
                  '{"contents":{},"responseContext":{"visitorData":"private"}}',
                  200,
                );
              }),
            )
            ..setAuthCredentials(
              cookie: 'SID=A',
              sapisid: 'key',
              pageId: 'brand',
            )
            ..setVisitorData('account-visitor');
      addTearDown(client.dispose);
      final scope = ProviderContainer(
        overrides: [innertubeClientProvider.overrideWithValue(client)],
      );
      addTearDown(scope.dispose);
      final mode = scope.read(incognitoModeProvider.notifier);
      mode.state = true;
      await client.getSearchSuggestions('q');
      await client.searchPage('q');
      await client.searchPage('q', continuation: 'cursor');
      await client.getHomeFeedPage();
      final pending = client.fetchWatchNext('id');
      await started.future;
      expect(requests, hasLength(5));
      for (final req in requests) {
        for (final key in [
          'Cookie',
          'Authorization',
          'X-Goog-PageId',
          'X-Goog-Visitor-Id',
        ]) {
          expect(req.headers[key], isNull);
        }
        expect(req.body, isNot(contains('onBehalfOfUser')));
        expect(req.body, isNot(contains('account-visitor')));
      }
      mode.state = false;
      release.complete();
      await pending;
      expect(client.visitorData, 'account-visitor');
      final privatePlayback = client.anonymousSession();
      addTearDown(privatePlayback.dispose);
      await privatePlayback.getRelatedVideosPage(
        'id',
        continuation: 'private',
      );
      expect(requests.last.headers['Cookie'], isNull);
      expect(requests.last.headers['Authorization'], isNull);
      expect(requests.last.headers['X-Goog-PageId'], isNull);
      expect(client.visitorData, 'account-visitor');
      await client.searchPage('restored');
      expect(requests.last.headers['Cookie'], 'SID=A');
      expect(
        requests.last.headers['Authorization'],
        startsWith('SAPISIDHASH '),
      );
      expect(requests.last.headers['X-Goog-PageId'], 'brand');
      expect(requests.last.body, contains('onBehalfOfUser'));
    },
  );

  for (final duringRefresh in [false, true]) {
    test(
      'mutation cannot cross channel switch (during refresh: $duringRefresh)',
      () async {
        final started = Completer<void>();
        final resume = Completer<void>();
        var sends = 0;
        var refreshes = 0;
        final client = InnertubeClient(
          httpClient: MockClient((req) async {
            sends++;
            if (!duringRefresh && sends == 1) {
              started.complete();
              await resume.future;
            }
            return http.Response('denied', 401);
          }),
        )..setAuthCredentials(cookie: 'SID=A', sapisid: 'key', pageId: 'A');
        addTearDown(client.dispose);
        client.setSessionExpiredRefresher(() async {
          refreshes++;
          if (duringRefresh) {
            started.complete();
            await resume.future;
          }
          return true;
        });
        final pending = expectLater(
          client.deleteRemotePlaylist('PLx'),
          throwsA(anything),
        );
        await started.future;
        client.setAuthCredentials(cookie: 'SID=A', sapisid: 'key', pageId: 'B');
        resume.complete();
        await pending;
        expect(sends, 1);
        expect(refreshes, duringRefresh ? 1 : 0);
      },
    );
  }

  test(
    'subscription success requires accepted actions and uses selected channel',
    () async {
      var response = <String, dynamic>{'success': true};
      final client = InnertubeClient(
        httpClient: MockClient((req) async {
          expect(req.headers['X-Goog-PageId'], 'brand');
          expect(
            jsonDecode(req.body)['context']['user']['onBehalfOfUser'],
            'brand',
          );
          return http.Response(jsonEncode(response), 200);
        }),
      )..setAuthCredentials(cookie: 'SID=A', sapisid: 'key', pageId: 'brand');
      addTearDown(client.dispose);
      for (final call in [client.subscribeChannel, client.unsubscribeChannel]) {
        response = {
          'success': true,
          'actionResults': [
            {'status': 'STATUS_SUCCEEDED'},
          ],
          'actions': [
            {
              'addToToastAction': {
                'text': {'simpleText': 'Subscription added'},
              },
            },
          ],
        };
        expect(await call('UC'), isTrue);
        for (final rejection in <Map<String, dynamic>>[
          {'success': false},
          {
            'error': {'message': 'denied'},
          },
          {'status': 'ERROR'},
          {
            'actionResults': [
              {'status': 'STATUS_FAILED'},
            ],
          },
          {
            'actions': [
              {'errorToastAction': {}},
            ],
          },
          {
            'actions': [
              {'rejectionAction': {}},
            ],
          },
          {'loggedOut': true},
          {
            'alerts': [
              {
                'alertRenderer': {'type': 'ERROR'},
              },
            ],
          },
          {
            'responseContext': {
              'mainAppWebResponseContext': {'loggedOut': true},
            },
          },
          {
            'actions': [
              {
                'addToToastAction': {
                  'item': {
                    'notificationActionRenderer': {
                      'responseText': {'simpleText': 'Request failed'},
                    },
                  },
                },
              },
            ],
          },
        ]) {
          response = rejection;
          await expectLater(call('UC'), throwsA(anything));
        }
      }
    },
  );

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

    expect(manifest.captionTracks, hasLength(2));
    expect(manifest.captionTracks[0].languageCode, equals('vi'));
    expect(manifest.captionTracks[0].name, equals('Tiếng Việt'));
    expect(manifest.captionTracks[0].isAutoGenerated, isFalse);
    expect(manifest.captionTracks[1].languageCode, equals('en'));
    expect(manifest.captionTracks[1].isAutoGenerated, isTrue);

    final viTrack = manifest.findVietnameseAudioTrack();
    expect(viTrack, isNotNull);
    expect(viTrack!.id, equals('vi.3'));
    expect(viTrack.languageCode, equals('vi'));
    expect(viTrack.isAutoDubbed, isTrue);
    expect(viTrack.isDefault, isFalse);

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

    final gzipped = gzip.encode(utf8Bytes);
    final decodedGzip = InnertubeClient.decodeJsonBytesSync(gzipped);
    expect(decodedGzip['title'], equals('Sơn Tùng M-TP — Tiếng Việt chuẩn'));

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
    expect(requests, hasLength(1));
    expect(feed, hasLength(1));
    expect(feed.first.id, equals('home_vid_1'));
  });

  test('getPlayerManifest tries IOS_PRODUCER cold and VISIONOS when visitorData is warm, and deduplicates DRC audio', () async {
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
        if (clientName == 'IOS_PRODUCER') {
          expect(req.headers['X-YouTube-Client-Name'], equals('92'));
          return http.Response('{"playabilityStatus":{"status":"LOGIN_REQUIRED"}}', 200);
        }
        if (clientName == 'VISIONOS') {
          expect(req.headers['X-YouTube-Client-Name'], equals('101'));
          final payload = _buildMockPlayerPayload(
            videoId: 'vod_fallback',
            expireEpochSeconds: expireAt,
            clientTag: 'VISIONOS',
          );
          payload['responseContext'] = {'visitorData': 'CgWARM_VISITOR_DATA_123456'};
          (payload['streamingData']['adaptiveFormats'] as List).add({
            'itag': 251,
            'url': 'https://rr2.googlevideo.com/videoplayback?itag=251&drc=1&expire=$expireAt',
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 199000,
            'isDrc': true,
            'audioTrack': {'id': 'vi.3', 'displayName': 'Tiếng Việt'},
          });
          return http.Response.bytes(utf8.encode(jsonEncode(payload)), 200);
        }
      }

      if (body['videoId'] == 'short_warm') {
        expect(clientName, equals('VISIONOS'));
        expect(req.headers['X-YouTube-Client-Name'], equals('101'));
        expect(req.headers['X-Goog-Visitor-Id'], equals('CgWARM_VISITOR_DATA_123456'));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode(
              _buildMockPlayerPayload(
                videoId: 'short_warm',
                expireEpochSeconds: expireAt,
                clientTag: 'VISIONOS',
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
    expect(seenClientNames, equals(['IOS_PRODUCER', 'VISIONOS']));
    expect(vod.clientUsed, equals('VISIONOS_1_02'));
    expect(vod.findVietnameseAudioTrack()?.id, equals('vi.3'));
    expect(
      vod.audioStreams.where((s) => s.itag == 251 && s.audioTrack?.id == 'vi.3'),
      hasLength(1),
    );
    expect(
      vod.audioStreams.firstWhere((s) => s.itag == 251 && s.audioTrack?.id == 'vi.3').url,
      isNot(contains('drc=1')),
    );

    seenClientNames.clear();
    final shortManifest = await client.getPlayerManifestWithOptions(
      'short_warm',
      isShort: true,
    );
    expect(seenClientNames, equals(['VISIONOS']));
    expect(shortManifest.clientUsed, equals('VISIONOS_1_02'));
  });

  test(
    'country scopes player cache, direct contexts, suggestions and explicit Trending',
    () async {
      final sent = <String>[];
      final client = InnertubeClient(
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            sent.add('suggest:${request.url.queryParameters['gl']}');
            return http.Response('[]', 200);
          }
          final body = jsonDecode(request.body);
          final path = request.url.pathSegments.last;
          sent.add('$path:${body['context']['client']['gl']}');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                path == 'player'
                    ? _buildMockPlayerPayload(
                        videoId: 'region',
                        expireEpochSeconds: 2000000000,
                      )
                    : {'contents': {}},
              ),
            ),
            200,
          );
        }),
      );
      addTearDown(client.dispose);
      final vn = await client.getPlayerManifest('region');
      client.setDefaultGl('jp');
      final jp = await client.getPlayerManifest('region');
      expect(jp.profileRevision, greaterThan(vn.profileRevision));
      client.setDefaultGl('JP');
      expect(await client.getPlayerManifest('region'), same(jp));
      await client.getSearchSuggestions('country');
      await client.fetchLiveChat('chat');
      await client.fetchPlaylist('PL');
      await client.getTrendingPage(country: 'KR', continuation: 'trending');
      expect(sent, [
        'player:VN',
        'player:JP',
        'suggest:JP',
        'get_live_chat:JP',
        'browse:JP',
        'browse:KR',
      ]);
      for (final type in InnertubeClientType.values) {
        final payload = InnertubeContext.buildPayloadFor(type, gl: 'JP');
        expect(payload['context']['client']['gl'], 'JP');
      }
    },
  );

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

    gate = Completer<void>();
    final futures = List.generate(5, (_) => client.getPlayerManifest('vid_A'));
    gate.complete();
    gate = null;
    final manifests = await Future.wait(futures);
    expect(networkCalls, equals(1));
    expect(manifests.every((m) => identical(m, manifests.first)), isTrue);

    now = DateTime.utc(2026, 6, 1, 10, 44);
    await client.getPlayerManifest('vid_A');
    expect(networkCalls, equals(1));

    now = DateTime.utc(2026, 6, 1, 10, 46);
    await client.getPlayerManifest('vid_A');
    expect(networkCalls, equals(2));

    now = DateTime.utc(2026, 6, 1, 10, 10);
    client.clearCache();
    networkCalls = 0;

    await client.getPlayerManifest('lru_1');
    await client.getPlayerManifest('lru_2');
    await client.getPlayerManifest('lru_3');
    expect(networkCalls, equals(3));
    expect(client.manifestCacheLength, equals(3));

    await client.getPlayerManifest('lru_1');
    expect(networkCalls, equals(3));

    await client.getPlayerManifest('lru_4');
    expect(networkCalls, equals(4));
    expect(client.manifestCacheLength, equals(3));

    await client.getPlayerManifest('lru_1');
    expect(networkCalls, equals(4));
    await client.getPlayerManifest('lru_2');
    expect(networkCalls, equals(5));

    gate = Completer<void>();
    final inFlight = client.getPlayerManifest('wifi_vid');
    client.clearCache();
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
      if (attempts <= 5) {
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
    expect(attempts, equals(5));

    final manifest = await client.getPlayerManifest('retry_vid');
    expect(manifest.videoId, equals('retry_vid'));
    expect(manifest.clientUsed, equals('IOS_PRODUCER_0_147_945'));
    expect(attempts, equals(6));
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

  test('Live stream waterfall falls through clients without HLS/DASH to ANDROID 20.10.38 and ignores empty-URL SABR-only streams', () async {
    final seenClients = <String>[];
    final mockHttp = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final clientName = body['context']['client']['clientName'] as String;
      seenClients.add(clientName);

      if (body['videoId'] == 'live_stream_1') {
        if (clientName == 'IOS_PRODUCER' || clientName == 'VISIONOS') {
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

      if (clientName == 'IOS_PRODUCER') {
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
    expect(seenClients, equals(['IOS_PRODUCER', 'VISIONOS', 'ANDROID']));
    expect(liveManifest.isLive, isTrue);
    expect(liveManifest.clientUsed, equals('ANDROID_20_10_38'));
    expect(liveManifest.hlsManifestUrl, isNotNull);
    expect(liveManifest.dashManifestUrl, isNotNull);

    seenClients.clear();
    final sabrFallback = await client.getPlayerManifest('sabr_vid');
    expect(seenClients, equals(['IOS_PRODUCER', 'VISIONOS']));
    expect(sabrFallback.hasPlayableStreams, isTrue);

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
        return http.Response.bytes(
          latin1.encode(
            r'window.google.ac.h(["son tung",[["s\u01A1n tùng m-tp",0]]])',
          ),
          200,
          headers: {'content-type': 'text/javascript; charset=ISO-8859-1'},
        );
      }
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
    client.clearCache();

    final fresh4gManifest = await client.getPlayerManifest('net_switch_vid');
    expect(calls, equals(2));
    expect(fresh4gManifest.title, contains('call_2'));

    gate1.complete();
    await staleWifiFuture;
    final cached = await client.getPlayerManifest('net_switch_vid');
    expect(cached.title, contains('call_2'));
  });
}
