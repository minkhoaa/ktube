import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/channel_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/history_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/next_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/playlist_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/user_library_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/playback_history_reporter.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/secure_auth_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/auth/providers/personalization_sync_provider.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/player/providers/video_rating_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

class _CapturedRequest {
  final String method;
  final Uri url;
  final String path;
  final Map<String, String> headers;
  final Map<String, dynamic> body;

  _CapturedRequest({
    required this.method,
    required this.url,
    required this.path,
    required this.headers,
    required this.body,
  });
}

class _MemoryAuthStore extends SecureAuthStore {
  String? sapisid, cookie, name, avatar, pageId;
  _MemoryAuthStore();

  @override
  Future<String?> getSapisid() async => sapisid;
  @override
  Future<String?> getCookieString() async => cookie;
  @override
  Future<String?> getPageId() async => pageId;
  @override
  Future<void> savePageId(String? pageId) async => this.pageId = pageId;
  @override
  Future<void> saveAuthSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
    String? pageId,
  }) async {
    this.sapisid = sapisid;
    cookie = cookieString;
    name = userName;
    avatar = userAvatar;
    this.pageId = pageId;
  }

  @override
  Future<void> clear() async {
    sapisid = cookie = name = avatar = pageId = null;
  }
}

Map<String, dynamic> _accountMenuJson() => {
  'actions': [
    {
      'openPopupAction': {
        'popup': {
          'multiPageMenuRenderer': {
            'header': {
              'activeAccountHeaderRenderer': {
                'accountName': {'simpleText': 'Khoa User'},
                'accountPhoto': {
                  'thumbnails': [
                    {'url': 'https://img/avatar.jpg'},
                  ],
                },
              },
            },
          },
        },
      },
    },
  ],
};

Map<String, dynamic> _historyPage1Json() => {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'secondaryContents': {
        'browseFeedActionsRenderer': {
          'contents': [
            {
              'buttonRenderer': {
                'text': {'simpleText': 'Tạm dừng lịch sử xem'},
                'navigationEndpoint': {
                  'confirmDialogEndpoint': {
                    'content': {
                      'confirmDialogRenderer': {
                        'confirmButton': {
                          'buttonRenderer': {
                            'serviceEndpoint': {
                              'feedbackEndpoint': {
                                'feedbackToken': 'PAUSE_TOKEN_1',
                              },
                            },
                          },
                        },
                      },
                    },
                  },
                },
              },
            },
            {
              'buttonRenderer': {
                'text': {'simpleText': 'Xóa tất cả lịch sử xem'},
                'navigationEndpoint': {
                  'confirmDialogEndpoint': {
                    'content': {
                      'confirmDialogRenderer': {
                        'confirmButton': {
                          'buttonRenderer': {
                            'serviceEndpoint': {
                              'feedbackEndpoint': {
                                'feedbackToken': 'CLEAR_TOKEN_1',
                              },
                            },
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
      'tabs': [
        {
          'tabRenderer': {
            'selected': true,
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'itemSectionRenderer': {
                      'header': {
                        'itemSectionHeaderRenderer': {
                          'title': {'simpleText': 'Hôm nay'},
                        },
                      },
                      'contents': [
                        {
                          'videoRenderer': {
                            'videoId': 'hist_vid_1',
                            'title': {'simpleText': 'Remote Watched Video 1'},
                            'ownerText': {
                              'runs': [
                                {
                                  'text': 'Channel One',
                                  'navigationEndpoint': {
                                    'browseEndpoint': {'browseId': 'UC_1'},
                                  },
                                },
                              ],
                            },
                            'lengthText': {'simpleText': '10:00'},
                            'thumbnail': {
                              'thumbnails': [
                                {'url': 'https://img/h1.jpg'},
                              ],
                            },
                            'thumbnailOverlays': [
                              {
                                'thumbnailOverlayResumePlaybackRenderer': {
                                  'percentDurationWatched': 50,
                                },
                              },
                            ],
                            'menu': {
                              'menuRenderer': {
                                'topLevelButtons': [
                                  {
                                    'buttonRenderer': {
                                      'tooltip': 'Xóa khỏi danh sách video đã xem',
                                      'icon': {'iconType': 'CLOSE'},
                                      'serviceEndpoint': {
                                        'feedbackEndpoint': {
                                          'feedbackToken': 'REMOVE_HIST_1',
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
                  {
                    'continuationItemRenderer': {
                      'continuationEndpoint': {
                        'continuationCommand': {'token': 'HIST_CONT_2'},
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

Map<String, dynamic> _historyPage2Json() => {
  'onResponseReceivedActions': [
    {
      'appendContinuationItemsAction': {
        'continuationItems': [
          {
            'itemSectionRenderer': {
              'header': {
                'itemSectionHeaderRenderer': {
                  'title': {'simpleText': 'Hôm qua'},
                },
              },
              'contents': [
                {
                  'videoRenderer': {
                    'videoId': 'hist_vid_2',
                    'title': {'simpleText': 'Remote Watched Video 2'},
                    'ownerText': {'simpleText': 'Channel Two'},
                    'lengthText': {'simpleText': '04:00'},
                    'thumbnail': {
                      'thumbnails': [
                        {'url': 'https://img/h2.jpg'},
                      ],
                    },
                    'thumbnailOverlays': [
                      {
                        'thumbnailOverlayResumePlaybackRenderer': {
                          'percentDurationWatched': 98,
                        },
                      },
                    ],
                  },
                },
              ],
            },
          },
        ],
      },
    },
  ],
};

Map<String, dynamic> _playlistBrowseJson(
  String title,
  List<({String id, String title, String setId})> videos, {
  String? continuation,
}) => {
  'header': {
    'playlistHeaderRenderer': {
      'title': {'simpleText': title},
      'ownerText': {'simpleText': 'Khoa User'},
      'numVideosText': {'simpleText': '${videos.length} video'},
    },
  },
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'itemSectionRenderer': {
                      'contents': [
                        {
                          'playlistVideoListRenderer': {
                            'contents': [
                              for (final v in videos)
                                {
                                  'playlistVideoRenderer': {
                                    'videoId': v.id,
                                    'setVideoId': v.setId,
                                    'title': {'simpleText': v.title},
                                    'shortBylineText': {'simpleText': 'Creator'},
                                    'lengthText': {'simpleText': '05:00'},
                                    'thumbnail': {
                                      'thumbnails': [
                                        {'url': 'https://img/${v.id}.jpg'},
                                      ],
                                    },
                                  },
                                },
                              if (continuation != null)
                                {
                                  'continuationItemRenderer': {
                                    'continuationEndpoint': {
                                      'continuationCommand': {
                                        'token': continuation,
                                      },
                                    },
                                  },
                                },
                            ],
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
      ],
    },
  },
};

Map<String, dynamic> _userPlaylistsJson() => {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'selected': true,
            'content': {
              'richGridRenderer': {
                'contents': [
                  {
                    'richItemRenderer': {
                      'content': {
                        'gridPlaylistRenderer': {
                          'playlistId': 'PL_custom_1',
                          'title': {'simpleText': 'Nhạc Chill 2026'},
                          'videoCountShortText': {'simpleText': '2'},
                          'thumbnail': {
                            'thumbnails': [
                              {'url': 'https://img/chill.jpg'},
                            ],
                          },
                        },
                      },
                    },
                  },
                  {
                    'richItemRenderer': {
                      'content': {
                        'gridPlaylistRenderer': {
                          'playlistId': 'WL',
                          'title': {'simpleText': 'Watch Later'},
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

Map<String, dynamic> _channelsJson() => {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'selected': true,
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'itemSectionRenderer': {
                      'contents': [
                        {
                          'channelRenderer': {
                            'channelId': 'UC_sub_remote_1',
                            'title': {'simpleText': 'Remote Sub Channel'},
                            'thumbnail': {
                              'thumbnails': [
                                {'url': 'https://img/sub1.jpg'},
                              ],
                            },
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
      ],
    },
  },
};

void main() {
  group('Endpoint parsers for history, playlists, subscriptions, and watch-next', () {
    test('HistoryEndpoint parses date groups, progress, tokens, and controls', () {
      final now = DateTime(2026, 12, 25, 12, 0);
      final page = HistoryEndpoint.parse(_historyPage1Json(), now: now);

      expect(page.items, hasLength(1));
      final item = page.items.single;
      expect(item.video.id, 'hist_vid_1');
      expect(item.video.channelId, 'UC_1');
      expect(item.durationMs, 600000);
      expect(item.positionMs, 300000);
      expect(item.watchProgress, closeTo(0.5, 0.01));
      expect(item.isCompleted, isFalse);
      expect(item.feedbackToken, 'REMOVE_HIST_1');
      expect(item.isRemote, isTrue);
      expect(page.continuationToken, 'HIST_CONT_2');
      expect(page.isHistoryPaused, isFalse);
      expect(page.pauseFeedbackToken, 'PAUSE_TOKEN_1');
      expect(page.clearAllFeedbackToken, 'CLEAR_TOKEN_1');

      final page2 = HistoryEndpoint.parse(
        _historyPage2Json(),
        now: now,
        initialOffsetIndex: 1,
      );
      expect(page2.items.single.video.id, 'hist_vid_2');
      expect(page2.items.single.isCompleted, isTrue);
      expect(page2.items.single.watchedAt.day, 24);
    });

    test('UserLibraryEndpoint parses playlists (excluding WL/LL) and FEchannels', () {
      final playlists = UserLibraryEndpoint.parseUserPlaylistsPage(
        _userPlaylistsJson(),
      );
      expect(playlists.items, hasLength(1));
      expect(playlists.items.single.playlistId, 'PL_custom_1');
      expect(playlists.items.single.title, 'Nhạc Chill 2026');
      expect(playlists.items.single.videoCount, 2);
      expect(playlists.items.single.thumbnailUrl, 'https://img/chill.jpg');

      final channels = UserLibraryEndpoint.parseSubscribedChannelsPage(
        _channelsJson(),
      );
      expect(channels.items.single.channelId, 'UC_sub_remote_1');
      expect(channels.items.single.title, 'Remote Sub Channel');
    });

    test('PlaylistEndpoint parses setVideoIds and continuationToken', () {
      final detail = PlaylistEndpoint.parsePlaylistJson(
        _playlistBrowseJson('Watch Later', [
          (id: 'wl_1', title: 'WL Video 1', setId: 'SET_WL_1'),
        ], continuation: 'PL_CONT_2'),
        'WL',
      );
      expect(detail.videos.single.id, 'wl_1');
      expect(detail.setVideoIds['wl_1'], 'SET_WL_1');
      expect(detail.continuationToken, 'PL_CONT_2');
      expect(detail.parsedVideoCount, 1);
    });

    test('NextEndpoint parses 2026 likeStatus, likeCount, and isSubscribed', () {
      final watch = NextEndpoint.parseWatchNextJson({
        'contents': {
          'twoColumnWatchNextResults': {
            'results': {
              'results': {
                'contents': [
                  {
                    'videoPrimaryInfoRenderer': {
                      'title': {'simpleText': 'Demo Video'},
                      'videoActions': {
                        'menuRenderer': {
                          'topLevelButtons': [
                            {
                              'segmentedLikeDislikeButtonViewModel': {
                                'likeButtonViewModel': {
                                  'likeButtonViewModel': {
                                    'likeStatusEntity': {'likeStatus': 'LIKE'},
                                    'toggleButtonViewModel': {
                                      'toggleButtonViewModel': {
                                        'isToggled': true,
                                        'defaultButtonViewModel': {
                                          'buttonViewModel': {'title': '12 N'},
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
                  {
                    'videoSecondaryInfoRenderer': {
                      'owner': {
                        'videoOwnerRenderer': {
                          'title': {'simpleText': 'Creator'},
                          'navigationEndpoint': {
                            'browseEndpoint': {'browseId': 'UC_creator'},
                          },
                        },
                      },
                      'subscribeButton': {
                        'subscribeButtonViewModel': {'subscribed': true},
                      },
                    },
                  },
                ],
              },
            },
          },
        },
      }, 'vid_1');

      expect(watch.likeStatus, RemoteLikeStatus.like);
      expect(watch.likeCount, 12000);
      expect(watch.isSubscribed, isTrue);
    });

    test('ChannelEndpoint detects 2026 subscriptionStateEntity', () {
      final detail = ChannelEndpoint.parseChannel({
        'metadata': {
          'channelMetadataRenderer': {
            'externalId': 'UC_test',
            'title': 'Test Channel',
          },
        },
        'frameworkUpdates': {
          'entityBatchUpdate': {
            'mutations': [
              {
                'payload': {
                  'subscriptionStateEntity': {'subscribed': true},
                },
              },
            ],
          },
        },
      }, 'UC_test');

      expect(detail.isSubscribed, isTrue);
    });
  });

  group('PlaybackHistoryReporter', () {
    test('reports playback start, throttled watchtime, and final paused ping when authenticated', () async {
      final requests = <_CapturedRequest>[];
      final httpClient = MockClient((req) async {
        final body = req.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(req.body) as Map<String, dynamic>;
        requests.add(
          _CapturedRequest(
            method: req.method,
            url: req.url,
            path: req.url.path,
            headers: req.headers,
            body: body,
          ),
        );
        if (req.url.path.endsWith('/player')) {
          return http.Response(
            jsonEncode({
              'videoDetails': {'lengthSeconds': '300'},
              'playbackTracking': {
                'videostatsPlaybackUrl': {
                  'baseUrl': 'https://www.youtube.com/api/stats/playback?ei=abc',
                },
                'videostatsWatchtimeUrl': {
                  'baseUrl': 'https://www.youtube.com/api/stats/watchtime?ei=abc',
                },
              },
            }),
            200,
          );
        }
        return http.Response('', 204);
      });

      final client = InnertubeClient(httpClient: httpClient)
        ..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
      addTearDown(client.dispose);

      var paused = false;
      final reporter = PlaybackHistoryReporter(
        client: client,
        isHistoryPaused: () => paused,
      );

      reporter.onPlaybackStarted('vid_track', positionMs: 5000, durationMs: 300000);
      await pumpEventQueue(times: 20);

      // Should have called /player, /api/stats/playback, and initial /api/stats/watchtime
      expect(requests.map((r) => r.path), [
        '/youtubei/v1/player',
        '/api/stats/playback',
        '/api/stats/watchtime',
      ]);
      expect(requests[1].url.queryParameters['docid'], 'vid_track');
      expect(requests[1].url.queryParameters['cpn']?.length, 16);
      expect(requests[1].headers['Cookie'], 'SID=1');

      // Progress below 20s threshold is throttled
      reporter.onProgress(
        'vid_track',
        positionMs: 15000,
        durationMs: 300000,
      );
      await pumpEventQueue(times: 10);
      expect(requests, hasLength(3));

      // Progress >= 20s sends a watchtime heartbeat
      reporter.onProgress(
        'vid_track',
        positionMs: 30000,
        durationMs: 300000,
      );
      await pumpEventQueue(times: 10);
      expect(requests, hasLength(4));
      expect(requests.last.path, '/api/stats/watchtime');
      expect(requests.last.url.queryParameters['st'], '5.000');
      expect(requests.last.url.queryParameters['et'], '30.000');

      // Pause/complete flushes final state
      reporter.onPausedOrCompleted(
        'vid_track',
        positionMs: 42000,
        durationMs: 300000,
        completed: true,
      );
      await pumpEventQueue(times: 10);
      expect(requests, hasLength(5));
      expect(requests.last.url.queryParameters['et'], '42.000');
      expect(requests.last.url.queryParameters['final'], '1');

      // History paused blocks reporting for next video
      paused = true;
      reporter.onPlaybackStarted('vid_paused');
      await pumpEventQueue(times: 10);
      expect(requests, hasLength(5));
    });
  });

  group('Full PersonalizationSyncNotifier 2-way lifecycle', () {
    late Directory tempDir;
    late List<_CapturedRequest> requests;
    late InnertubeClient client;
    late _MemoryAuthStore authStore;
    late WatchHistoryStore historyStore;
    late JsonPlaylistsStore playlistsStore;
    late JsonSubscriptionsStore subscriptionsStore;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ktuber_sync_test');
      requests = [];
      final mockHttp = MockClient((req) async {
        final body = req.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(req.body) as Map<String, dynamic>;
        final path = req.url.pathSegments.skip(2).join('/');
        requests.add(
          _CapturedRequest(
            method: req.method,
            url: req.url,
            path: path,
            headers: req.headers,
            body: body,
          ),
        );

        http.Response jsonRes(Object data) =>
            http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

        if (req.url.host.contains('suggestqueries')) {
          return http.Response.bytes(
            utf8.encode('["test",[["personalized query",0]]]'),
            200,
          );
        }
        if (path == 'account/account_menu') {
          return jsonRes(_accountMenuJson());
        }
        if (path == 'browse') {
          final browseId = body['browseId'] as String?;
          final cont = body['continuation'] as String?;
          if (cont == 'HIST_CONT_2') {
            return jsonRes(_historyPage2Json());
          }
          if (browseId == 'FEhistory') {
            return jsonRes(_historyPage1Json());
          }
          if (browseId == 'VLWL') {
            return jsonRes(
              _playlistBrowseJson('Watch Later', [
                (id: 'wl_remote', title: 'Remote WL Video', setId: 'SET_WL_R'),
              ]),
            );
          }
          if (browseId == 'VLLL') {
            return jsonRes(
              _playlistBrowseJson('Liked Videos', [
                (id: 'll_remote', title: 'Remote Liked Video', setId: 'SET_LL_R'),
              ]),
            );
          }
          if (browseId == 'FEplaylist_aggregation') {
            return jsonRes(_userPlaylistsJson());
          }
          if (browseId == 'VLPL_custom_1') {
            return jsonRes(
              _playlistBrowseJson('Nhạc Chill 2026', [
                (id: 'chill_1', title: 'Chill Track 1', setId: 'SET_C_1'),
                (id: 'chill_2', title: 'Chill Track 2', setId: 'SET_C_2'),
              ]),
            );
          }
          if (browseId == 'FEchannels') {
            return jsonRes(_channelsJson());
          }
          return jsonRes({'contents': {}});
        }
        if (path == 'playlist/create') {
          return jsonRes({'playlistId': 'PL_created_remote'});
        }
        if (path == 'browse/edit_playlist' ||
            path == 'playlist/delete' ||
            path == 'feedback' ||
            path.startsWith('like/')) {
          return jsonRes({'status': 'STATUS_SUCCEEDED'});
        }
        return jsonRes({});
      });

      client = InnertubeClient(httpClient: mockHttp);
      authStore = _MemoryAuthStore();
      historyStore = WatchHistoryStore(directoryProvider: () async => tempDir);
      playlistsStore = JsonPlaylistsStore(directoryProvider: () async => tempDir);
      subscriptionsStore = JsonSubscriptionsStore(
        directoryProvider: () async => tempDir,
      );
    });

    tearDown(() async {
      client.dispose();
      await tempDir.delete(recursive: true);
    });

    test('login syncs history, WL, LL, custom playlists, subscriptions; mutations push 2-way; logout cleans account data while keeping local data', () async {
      final fakePlayerService = _NoopPlayerService();
      addTearDown(fakePlayerService.dispose);
      final container = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(authStore),
          innertubeClientProvider.overrideWithValue(client),
          clearLoginCookiesProvider.overrideWithValue(() async {}),
          watchHistoryStoreProvider.overrideWithValue(historyStore),
          localPlaylistsStoreProvider.overrideWithValue(playlistsStore),
          localSubscriptionsStoreProvider.overrideWithValue(subscriptionsStore),
          playerServiceProvider.overrideWithValue(fakePlayerService),
        ],
      );
      addTearDown(container.dispose);

      // Seed guest-local data BEFORE login
      final historyNotifier = container.read(historyProvider.notifier);
      await historyNotifier.ready;
      historyNotifier.recordHistory(
        const VideoItem(
          id: 'local_hist_1',
          title: 'Local Watched Video',
          author: 'Local Author',
          duration: '03:00',
          thumbnailUrl: '',
        ),
      );
      final playlistsNotifier = container.read(userPlaylistsProvider.notifier);
      await playlistsNotifier.loadPlaylists();
      await playlistsNotifier.addVideoToPlaylist('watch_later', 'local_wl_1');
      final localCustom = await playlistsNotifier.createPlaylist('Local Only List');
      await subscriptionsStore.addSubscription(
        const SubscribedChannel(channelId: 'UC_local_only', title: 'Local Ch'),
      );

      // Activate auth & personalization sync coordinator
      container.read(authProvider);
      container.read(personalizationSyncProvider);
      await pumpEventQueue(times: 30);

      // Perform login!
      await container
          .read(authProvider.notifier)
          .saveLoginSession(sapisid: 'KEY', cookieString: 'SID=1');
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final sync = container.read(personalizationSyncProvider);
        if (!sync.isSyncing && sync.lastSyncedAt != null) break;
      }

      // 1. History synced & merged (remote + local)
      final historyState = container.read(historyProvider);
      expect(
        historyState.items.map((i) => i.video.id),
        containsAll(['local_hist_1', 'hist_vid_1']),
      );
      expect(historyState.continuationToken, 'HIST_CONT_2');

      // Paginate older history
      await historyNotifier.loadMoreRemote();
      expect(
        container.read(historyProvider).items.map((i) => i.video.id),
        contains('hist_vid_2'),
      );

      // Remove remote history video sends /feedback token
      historyNotifier.removeVideo('hist_vid_1');
      await pumpEventQueue(times: 20);
      expect(
        requests.any(
          (r) =>
              r.path == 'feedback' &&
              (r.body['feedbackTokens'] as List?)?.contains('REMOVE_HIST_1') ==
                  true,
        ),
        isTrue,
      );

      // 2. Watch Later, Liked Videos, AND custom YouTube playlists synced!
      final lists = container.read(userPlaylistsProvider);
      final wl = lists.firstWhere((p) => p.id == 'watch_later');
      final ll = lists.firstWhere((p) => p.id == 'liked_videos');
      final ytCustom = lists.firstWhere((p) => p.id == 'yt_PL_custom_1');
      expect(wl.videoIds, containsAll(['wl_remote', 'local_wl_1']));
      expect(ll.videoIds, contains('ll_remote'));
      expect(ytCustom.title, 'Nhạc Chill 2026');
      expect(ytCustom.videoCount, 2);

      // Lazy load custom YouTube playlist videos
      await playlistsNotifier.syncPlaylistVideos('yt_PL_custom_1');
      final loadedCustom = container
          .read(userPlaylistsProvider)
          .firstWhere((p) => p.id == 'yt_PL_custom_1');
      expect(loadedCustom.videoIds, ['chill_1', 'chill_2']);

      // 2-way playlist edit: remove video uses setVideoId
      await playlistsNotifier.removeVideoFromPlaylist('yt_PL_custom_1', 'chill_1');
      await pumpEventQueue(times: 20);
      expect(
        requests.any(
          (r) =>
              r.path == 'browse/edit_playlist' &&
              r.body['playlistId'] == 'PL_custom_1' &&
              ((r.body['actions'] as List).first as Map)['setVideoId'] ==
                  'SET_C_1',
        ),
        isTrue,
      );

      // 2-way playlist create pushes to playlist/create
      final created = await playlistsNotifier.createPlaylist(
        'Workout Mix',
        withVideoId: 'vid_new',
      );
      expect(created.remoteId, 'PL_created_remote');
      expect(
        requests.any(
          (r) =>
              r.path == 'playlist/create' && r.body['title'] == 'Workout Mix',
        ),
        isTrue,
      );

      // 3. Full subscribed channels synced immediately to localSubscribedIdsProvider
      expect(
        container.read(localSubscribedIdsProvider),
        containsAll(['UC_local_only', 'UC_sub_remote_1']),
      );

      // 4. Home Feed "Không quan tâm" sends feedback token to YouTube
      final feed = FeedNotifier(
        ({continuation}) async => const HomePage(
          items: [
            VideoItem(
              id: 'home_v1',
              title: 'Home Vid',
              author: 'Ch',
              duration: '02:00',
              thumbnailUrl: '',
              notInterestedFeedbackToken: 'NOT_INT_TOKEN',
            ),
          ],
        ),
        onNotInterested: (token) => client.sendFeedback([token]),
      );
      addTearDown(feed.dispose);
      await pumpEventQueue(times: 10);
      feed.hide(feed.state.items.single);
      await pumpEventQueue(times: 10);
      expect(
        requests.any(
          (r) =>
              r.path == 'feedback' &&
              (r.body['feedbackTokens'] as List?)?.contains('NOT_INT_TOKEN') ==
                  true,
        ),
        isTrue,
      );

      // 5. VideoRatingNotifier reconciles remote LIKE / DISLIKE from /next
      container.read(videoRatingProvider.notifier).syncFromWatchNext(
        'vid_disliked_remote',
        RemoteLikeStatus.dislike,
      );
      expect(container.read(videoRatingProvider), contains('vid_disliked_remote'));

      // 6. Personalized search suggestions include Cookie when authenticated
      final suggestions = await client.getSearchSuggestions('test');
      expect(suggestions, ['personalized query']);
      expect(
        requests.last.headers['Cookie'],
        'SID=1',
      );

      // 7. Logout cleanly clears account-synced data while preserving guest-local data!
      await container.read(authProvider.notifier).logout();
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final sync = container.read(personalizationSyncProvider);
        final history = container.read(historyProvider);
        final lists = container.read(userPlaylistsProvider);
        final subIds = container.read(localSubscribedIdsProvider);
        if (!sync.isSyncing &&
            sync.lastSyncedAt == null &&
            history.items.length == 1 &&
            !lists.any((p) => p.id == 'yt_PL_custom_1') &&
            subIds.contains('UC_local_only') &&
            !subIds.contains('UC_sub_remote_1')) {
          break;
        }
      }

      // Local watch history preserved, remote history purged
      expect(
        container.read(historyProvider).items.map((i) => i.video.id),
        ['local_hist_1'],
      );
      // Local playlists & local saves preserved, remote playlists & remote-only items purged
      final afterLogoutLists = container.read(userPlaylistsProvider);
      expect(
        afterLogoutLists.firstWhere((p) => p.id == 'watch_later').videoIds,
        ['local_wl_1'],
      );
      expect(
        afterLogoutLists.firstWhere((p) => p.id == 'liked_videos').videoIds,
        isEmpty,
      );
      expect(
        afterLogoutLists.any((p) => p.id == 'yt_PL_custom_1'),
        isFalse,
      );
      expect(
        afterLogoutLists.any((p) => p.id == localCustom.id),
        isTrue,
      );
      // Local subscription preserved, remote-only subscription purged
      expect(
        container.read(localSubscribedIdsProvider),
        {'UC_local_only'},
      );
    });

    testWidgets('LibraryScreen, HistoryScreen, and PlaylistScreen display synced YouTube data', (
      tester,
    ) async {
      authStore
        ..sapisid = 'KEY'
        ..cookie = 'SID=1';

      final fakePlayerService = _NoopPlayerService();
      addTearDown(fakePlayerService.dispose);
      final container = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(authStore),
          innertubeClientProvider.overrideWithValue(client),
          clearLoginCookiesProvider.overrideWithValue(() async {}),
          watchHistoryStoreProvider.overrideWithValue(historyStore),
          localPlaylistsStoreProvider.overrideWithValue(playlistsStore),
          localSubscriptionsStoreProvider.overrideWithValue(subscriptionsStore),
          playerServiceProvider.overrideWithValue(fakePlayerService),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() async {
        container.read(authProvider);
        container.read(personalizationSyncProvider);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final auth = container.read(authProvider);
          final sync = container.read(personalizationSyncProvider);
          if (auth.isLoggedIn && !sync.isSyncing && sync.lastSyncedAt != null) {
            break;
          }
        }
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: LibraryScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Khoa User'), findsOneWidget);
      expect(find.text('Đồng bộ'), findsOneWidget);
      expect(find.text('Remote Watched Video 1'), findsOneWidget);
      expect(find.text('Nhạc Chill 2026'), findsOneWidget);

      // Open HistoryScreen and verify synced item + progress bar
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: HistoryScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('Remote Watched Video 1'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsWidgets);

      // Open synced custom YouTube playlist in PlaylistScreen and verify videos load
      await tester.runAsync(() async {
        await container
            .read(userPlaylistsProvider.notifier)
            .syncPlaylistVideos('yt_PL_custom_1');
      });
      final chillList = container
          .read(userPlaylistsProvider)
          .firstWhere((p) => p.id == 'yt_PL_custom_1');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: PlaylistScreen.local(chillList, const {}),
          ),
        ),
      );
      await tester.pump();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pump();
      expect(find.text('Chill Track 1'), findsOneWidget);
      expect(find.text('Chill Track 2'), findsOneWidget);
      expect(chillList.videoIds, ['chill_1', 'chill_2']);
    });
  });
}

class _NoopPlayerService extends KtuberPlayerService {
  @override
  Future<void> dispose() async {}
}
