import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/account_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/secure_auth_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/auth/providers/personalization_sync_provider.dart';
import 'package:ktuber/features/auth/services/silent_cookie_refresher.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

class _MemAuthStore extends SecureAuthStore {
  String? sapisid, cookie, name, avatar, pageId;
  int clears = 0;

  _MemAuthStore({this.sapisid, this.cookie});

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
    clears++;
    sapisid = cookie = name = avatar = pageId = null;
  }
}

Map<String, dynamic> _accountMenu({
  String name = 'Khoa Main',
  String handle = '@khoamain',
}) => {
  'actions': [
    {
      'openPopupAction': {
        'popup': {
          'multiPageMenuRenderer': {
            'header': {
              'activeAccountHeaderRenderer': {
                'accountName': {'simpleText': name},
                'channelHandle': {'simpleText': handle},
                'accountPhoto': {
                  'thumbnails': [
                    {'url': 'https://img/avatar.png'},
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

Map<String, dynamic> _accountsList() => {
  'actions': [
    {
      'getMultiPageMenuAction': {
        'menu': {
          'multiPageMenuRenderer': {
            'sections': [
              {
                'accountSectionListRenderer': {
                  'contents': [
                    {
                      'accountItemSectionRenderer': {
                        'contents': [
                          {
                            'accountItemRenderer': {
                              'accountName': {'simpleText': 'Khoa Main'},
                              'channelHandle': {'simpleText': '@khoamain'},
                              'accountByline': {
                                'simpleText': '120 N người đăng ký',
                              },
                              'accountPhoto': {
                                'thumbnails': [
                                  {'url': 'https://img/main.png'},
                                ],
                              },
                              'isSelected': true,
                              'serviceEndpoint': {
                                'selectActiveIdentityEndpoint': {
                                  'supportedTokens': [
                                    {
                                      'accountStateToken': {'hasChannel': true},
                                    },
                                  ],
                                },
                              },
                            },
                          },
                          {
                            'accountItemRenderer': {
                              'accountName': {'simpleText': 'KTuber Studio'},
                              'channelHandle': {'simpleText': '@ktuberstudio'},
                              'accountByline': {
                                'simpleText': '5 N người đăng ký',
                              },
                              'accountPhoto': {
                                'thumbnails': [
                                  {'url': 'https://img/brand.png'},
                                ],
                              },
                              'isSelected': false,
                              'serviceEndpoint': {
                                'selectActiveIdentityEndpoint': {
                                  'supportedTokens': [
                                    {
                                      'pageIdToken': {'pageId': '1029384756'},
                                    },
                                  ],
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
};

Map<String, dynamic> _historyResponse(
  List<({String id, String title})> videos,
) => {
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
                      'header': {
                        'itemSectionHeaderRenderer': {
                          'title': {'simpleText': 'Hôm nay'},
                        },
                      },
                      'contents': [
                        for (final v in videos)
                          {
                            'videoRenderer': {
                              'videoId': v.id,
                              'title': {
                                'runs': [
                                  {'text': v.title},
                                ],
                              },
                              'ownerText': {
                                'runs': [
                                  {'text': 'Author'},
                                ],
                              },
                              'lengthText': {'simpleText': '3:21'},
                              'thumbnail': {
                                'thumbnails': [
                                  {'url': 'https://img/${v.id}.jpg'},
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
  group('SilentCookieRefresher', () {
    test('deduplicates concurrent refresh calls (single-flight)', () async {
      var calls = 0;
      final completer = Completer<ExtractedAuthCookies?>();
      final refresher = SilentCookieRefresher(
        loader: () {
          calls++;
          return completer.future;
        },
      );

      final f1 = refresher.refresh();
      final f2 = refresher.refresh();
      final f3 = refresher.refresh();
      expect(calls, 1);

      completer.complete((sapisid: 'NEW_KEY', cookieString: 'SAPISID=NEW_KEY'));
      final results = await Future.wait([f1, f2, f3]);
      expect(results.every((r) => r?.sapisid == 'NEW_KEY'), isTrue);
    });

    test(
      'retries once on SessionExpired and succeeds with refreshed cookie',
      () async {
        var browseAttempts = 0;
        final client = InnertubeClient(
          httpClient: MockClient((request) async {
            final path = request.url.pathSegments.skip(2).join('/');
            if (path == 'browse') {
              browseAttempts++;
              if (request.headers['Cookie'] == 'SAPISID=OLD') {
                return http.Response('unauthorized', 401);
              }
              return http.Response(jsonEncode({'contents': {}}), 200);
            }
            return http.Response(jsonEncode({}), 200);
          }),
        )..setAuthCredentials(cookie: 'SAPISID=OLD', sapisid: 'OLD');
        addTearDown(client.dispose);

        var refreshCalls = 0;
        client.setSessionExpiredRefresher(() async {
          refreshCalls++;
          client.setAuthCredentials(cookie: 'SAPISID=NEW', sapisid: 'NEW');
          return true;
        });

        final page = await client.getHomeFeedPage();
        expect(page.items, isEmpty);
        expect(browseAttempts, 2);
        expect(refreshCalls, 1);
      },
    );

    test(
      'clears session cleanly when silent refresh fails during restore',
      () async {
        var cookieClears = 0;
        final store = _MemAuthStore(sapisid: 'OLD', cookie: 'SAPISID=OLD');
        final client = InnertubeClient(
          httpClient: MockClient((_) async {
            return http.Response(
              jsonEncode({
                'responseContext': {
                  'mainAppWebResponseContext': {'loggedOut': true},
                },
              }),
              200,
            );
          }),
        );
        addTearDown(client.dispose);

        final container = ProviderContainer(
          overrides: [
            secureAuthStoreProvider.overrideWithValue(store),
            innertubeClientProvider.overrideWithValue(client),
            clearLoginCookiesProvider.overrideWithValue(
              () async => cookieClears++,
            ),
            silentCookieRefresherProvider.overrideWithValue(
              SilentCookieRefresher(loader: () async => null),
            ),
          ],
        );
        addTearDown(container.dispose);
        container.read(authProvider);
        await pumpEventQueue(times: 60);

        final auth = container.read(authProvider);
        expect(auth.isLoggedIn, isFalse);
        expect(auth.sessionExpired, isTrue);
        expect(store.clears, 1);
        expect(cookieClears, 1);
      },
    );
  });

  for (final transition in [
    'rotate',
    'logout',
    'different channel',
    'no handle',
    'optimistic restore',
  ]) {
    test(
      'concurrent expired mutations share one refresh: $transition',
      () async {
        final restoring = transition == 'optimistic restore';
        final validation = Completer<void>();
        final store = restoring
            ? _MemAuthStore(sapisid: 'old', cookie: 'SID=old')
            : _MemAuthStore();
        final cookies = <String?>[];
        final release = Completer<ExtractedAuthCookies?>();
        var refreshes = 0;
        final client = InnertubeClient(
          httpClient: MockClient((request) async {
            final cookie = request.headers['Cookie'];
            if (request.url.path.endsWith('/account_menu')) {
              if (restoring && cookie == 'SID=old') await validation.future;
              final other = cookie == 'SID=new' && transition != 'rotate';
              final handle = other
                  ? '@other'
                  : transition == 'no handle'
                  ? ''
                  : '@owner';
              return http.Response(
                jsonEncode(_accountMenu(handle: handle)),
                200,
              );
            }
            if (request.url.path.endsWith('/delete')) {
              cookies.add(cookie);
              if (cookie == 'SID=old') {
                return http.Response(
                  '{"error":{"status":"UNAUTHENTICATED"}}',
                  200,
                );
              }
            }
            return http.Response('{"success":true}', 200);
          }),
        );
        addTearDown(client.dispose);
        final scope = ProviderContainer(
          overrides: [
            secureAuthStoreProvider.overrideWithValue(store),
            innertubeClientProvider.overrideWithValue(client),
            clearLoginCookiesProvider.overrideWithValue(() async {}),
            silentCookieRefresherProvider.overrideWithValue(
              SilentCookieRefresher(
                loader: () {
                  refreshes++;
                  return release.future;
                },
              ),
            ),
          ],
        );
        addTearDown(scope.dispose);
        final auth = scope.read(authProvider.notifier);
        if (restoring) {
          await pumpEventQueue();
          expect(scope.read(authProvider).isLoggedIn, isTrue);
        } else {
          await auth.saveLoginSession(sapisid: 'old', cookieString: 'SID=old');
        }
        if (restoring || transition == 'no handle') {
          expect(scope.read(authProvider).channelHandle, isNull);
        }
        final pending = [
          for (final id in ['PL1', 'PL2'])
            expectLater(
              client.deleteRemotePlaylist(id),
              transition == 'rotate'
                  ? completes
                  : throwsA(isA<SessionExpired>()),
            ),
        ];
        await pumpEventQueue();
        expect(cookies, ['SID=old', 'SID=old']);
        expect(refreshes, 1);
        if (transition == 'logout') await auth.logout();
        release.complete((sapisid: 'new', cookieString: 'SID=new'));
        await Future.wait(pending);
        validation.complete();
        await pumpEventQueue();
        expect(cookies, [
          'SID=old',
          'SID=old',
          if (transition == 'rotate') ...['SID=new', 'SID=new'],
        ]);
        expect(store.cookie, switch (transition) {
          'rotate' => 'SID=new',
          'logout' => null,
          _ => 'SID=old',
        });
        expect(client.isAuthenticated, transition != 'logout');
      },
    );
  }

  test('runtime SessionExpired is distinct from a transient failure', () async {
    var browseStatus = 500;
    var refreshes = 0;
    final store = _MemAuthStore();
    final client = InnertubeClient(
      httpClient: MockClient((request) async {
        final path = request.url.pathSegments.skip(2).join('/');
        if (path == 'account/account_menu') {
          return http.Response.bytes(
            utf8.encode(jsonEncode(_accountMenu())),
            200,
          );
        }
        if (path == 'browse') return http.Response('{}', browseStatus);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.dispose);
    final scope = ProviderContainer(
      overrides: [
        secureAuthStoreProvider.overrideWithValue(store),
        innertubeClientProvider.overrideWithValue(client),
        clearLoginCookiesProvider.overrideWithValue(() async {}),
        silentCookieRefresherProvider.overrideWithValue(
          SilentCookieRefresher(
            loader: () async {
              refreshes++;
              return null;
            },
          ),
        ),
      ],
    );
    addTearDown(scope.dispose);
    await scope
        .read(authProvider.notifier)
        .saveLoginSession(sapisid: 'OLD', cookieString: 'SAPISID=OLD');
    expect(scope.read(authProvider).isLoggedIn, isTrue);
    await expectLater(
      client.getHomeFeedPage(),
      throwsA(isNot(isA<SessionExpired>())),
    );
    expect(scope.read(authProvider).sessionExpired, isFalse);
    expect(refreshes, 0);
    browseStatus = 401;
    await expectLater(client.getHomeFeedPage(), throwsA(isA<SessionExpired>()));
    expect(scope.read(authProvider).sessionExpired, isTrue);
    expect(scope.read(authProvider).isLoggedIn, isFalse);
    expect(refreshes, 1);
    expect(store.clears, 1);
  });

  test(
    'partial sync surfaces failed groups and clears them after retry',
    () async {
      var fail = true;
      final client = InnertubeClient(
        httpClient: MockClient((request) async {
          final path = request.url.pathSegments.skip(2).join('/');
          if (path == 'account/account_menu') {
            return http.Response.bytes(
              utf8.encode(jsonEncode(_accountMenu())),
              200,
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (fail && ['FEchannels', 'VLWL'].contains(body['browseId'])) {
            return http.Response('{}', 500);
          }
          return http.Response(jsonEncode({'contents': {}}), 200);
        }),
      );
      addTearDown(client.dispose);
      final scope = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(_MemAuthStore()),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(scope.dispose);
      await scope
          .read(authProvider.notifier)
          .saveLoginSession(sapisid: 'KEY', cookieString: 'SID=1');
      final notifier = scope.read(personalizationSyncProvider.notifier);
      await notifier.syncAll(force: true);
      final partial = scope.read(personalizationSyncProvider);
      expect(partial.historySynced, isTrue, reason: '${partial.groupErrors}');
      expect(partial.lastSyncedAt, isNotNull);
      expect(
        partial.groupErrors.keys,
        unorderedEquals([
          PersonalizationGroup.playlists,
          PersonalizationGroup.subscriptions,
        ]),
      );
      expect(partial.errorMessage, isNotNull);
      fail = false;
      await notifier.syncAll(force: true);
      expect(scope.read(personalizationSyncProvider).groupErrors, isEmpty);
      expect(
        scope.read(personalizationSyncProvider).subscriptionsSynced,
        isTrue,
      );
    },
  );

  group('AccountEndpoint & Brand Account switching', () {
    test('parses @handle and primary + Brand Account list', () {
      final profile = AccountEndpoint.parse(_accountMenu());
      expect(profile.userName, 'Khoa Main');
      expect(profile.channelHandle, '@khoamain');
      expect(profile.userAvatar, 'https://img/avatar.png');

      final channels = AccountEndpoint.parseAccountsList(_accountsList());
      expect(channels, hasLength(2));
      expect(channels[0].pageId, isNull);
      expect(channels[0].isSelected, isTrue);
      expect(channels[0].channelHandle, '@khoamain');
      expect(channels[1].pageId, '1029384756');
      expect(channels[1].isSelected, isFalse);
      expect(channels[1].userName, 'KTuber Studio');
      expect(channels[1].subscriberCountText, '5 N người đăng ký');
    });

    test(
      'sends X-Goog-PageId + context.user.onBehalfOfUser and bumps revision on switch',
      () async {
        final capturedHeaders = <String, String>{};
        final capturedBodies = <Map<String, dynamic>>[];

        final client = InnertubeClient(
          httpClient: MockClient((request) async {
            final path = request.url.pathSegments.skip(2).join('/');
            if (path == 'account/account_menu') {
              return http.Response.bytes(
                utf8.encode(jsonEncode(_accountMenu())),
                200,
                headers: const {
                  'content-type': 'application/json; charset=utf-8',
                },
              );
            }
            if (path == 'account/accounts_list') {
              return http.Response.bytes(
                utf8.encode(jsonEncode(_accountsList())),
                200,
                headers: const {
                  'content-type': 'application/json; charset=utf-8',
                },
              );
            }
            capturedHeaders
              ..clear()
              ..addAll(request.headers);
            capturedBodies.add(
              Map<String, dynamic>.from(jsonDecode(request.body) as Map),
            );
            return http.Response(jsonEncode({'contents': {}}), 200);
          }),
        );
        addTearDown(client.dispose);

        final store = _MemAuthStore(sapisid: 'KEY', cookie: 'SID=1');
        final container = ProviderContainer(
          overrides: [
            secureAuthStoreProvider.overrideWithValue(store),
            innertubeClientProvider.overrideWithValue(client),
            clearLoginCookiesProvider.overrideWithValue(() async {}),
          ],
        );
        addTearDown(container.dispose);

        container.read(authProvider);
        await pumpEventQueue(times: 60);

        final before = container.read(authProvider);
        expect(before.isLoggedIn, isTrue);
        expect(before.channelHandle, '@khoamain');
        expect(before.availableChannels, hasLength(2));

        final brand = before.availableChannels.last;
        await container.read(authProvider.notifier).switchChannel(brand);

        final after = container.read(authProvider);
        expect(after.activePageId, '1029384756');
        expect(after.userName, 'KTuber Studio');
        expect(after.sessionRevision, greaterThan(before.sessionRevision));
        expect(store.pageId, '1029384756');

        await client.getHomeFeedPage();
        expect(capturedHeaders['X-Goog-PageId'], '1029384756');
        expect(
          capturedBodies.last['context']?['user']?['onBehalfOfUser'],
          '1029384756',
        );
      },
    );
  });

  group('HistoryNotifier remote FEhistory search', () {
    test(
      'debounces query and discards stale responses when query changes',
      () async {
        final queries = <String>[];
        final oldCompleter = Completer<http.Response>();

        final client = InnertubeClient(
          httpClient: MockClient((request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final q = body['query'] as String?;
            if (q != null) {
              queries.add(q);
              if (q == 'first') return oldCompleter.future;
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode(
                    _historyResponse([(id: 'v_second', title: 'Second Match')]),
                  ),
                ),
                200,
                headers: const {
                  'content-type': 'application/json; charset=utf-8',
                },
              );
            }
            return http.Response.bytes(
              utf8.encode(jsonEncode(_historyResponse(const []))),
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }),
        )..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
        addTearDown(client.dispose);

        final dir = Directory.systemTemp.createTempSync('ktuber_hist_search_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final store = WatchHistoryStore(directoryProvider: () async => dir);
        final notifier = HistoryNotifier(store, client);
        addTearDown(notifier.dispose);
        await notifier.ready;

        notifier.setSearchQuery('f');
        notifier.setSearchQuery('first');
        await Future<void>.delayed(const Duration(milliseconds: 420));
        expect(queries, ['first']);

        notifier.setSearchQuery('second');
        await Future<void>.delayed(const Duration(milliseconds: 420));
        expect(queries, ['first', 'second']);
        expect(notifier.state.remoteSearchItems?.map((e) => e.video.id), [
          'v_second',
        ]);

        oldCompleter.complete(
          http.Response.bytes(
            utf8.encode(
              jsonEncode(
                _historyResponse([(id: 'v_first', title: 'First Match')]),
              ),
            ),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          ),
        );
        await pumpEventQueue(times: 20);
        expect(notifier.state.remoteSearchItems?.map((e) => e.video.id), [
          'v_second',
        ]);
      },
    );

    test('account reset clears cached and in-flight remote searches', () async {
      final pending = Completer<http.Response>();
      final started = Completer<void>();
      http.Response result() => http.Response.bytes(
        utf8.encode(jsonEncode(_historyResponse([(id: 'old', title: 'Cũ')]))),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
      final client = InnertubeClient(
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['query'] == 'pending') {
            started.complete();
            return pending.future;
          }
          return result();
        }),
      )..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
      addTearDown(client.dispose);
      final dir = Directory.systemTemp.createTempSync('ktuber_history_switch_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final notifier = HistoryNotifier(
        WatchHistoryStore(directoryProvider: () async => dir),
        client,
      );
      addTearDown(notifier.dispose);
      await notifier.ready;
      const local = VideoItem(
        id: 'local',
        title: 'Local',
        author: '',
        duration: '01:00',
        thumbnailUrl: '',
      );
      notifier.recordHistory(local);

      notifier.setSearchQuery('cached');
      await Future<void>.delayed(const Duration(milliseconds: 420));
      expect(notifier.state.remoteSearchItems?.single.video.id, 'old');
      await notifier.clearRemoteHistory();
      expect(notifier.state.remoteSearchItems, isNull);
      expect(notifier.state.searchQuery, isEmpty);

      notifier.setSearchQuery('pending');
      await started.future;
      expect(notifier.state.isSearchingRemote, isTrue);
      client.setAuthCredentials(
        cookie: 'SID=2',
        sapisid: 'KEY',
        pageId: 'brand',
      );
      await notifier.clearRemoteHistory();
      pending.complete(result());
      await pumpEventQueue();
      expect(notifier.state.isSearchingRemote, isFalse);
      expect(notifier.state.remoteSearchItems, isNull);
      expect(notifier.state.remoteSearchContinuation, isNull);
      expect(notifier.state.syncError, isNull);
      expect(notifier.state.items.single.video.id, local.id);
    });
  });

  group('FeedNotifier & VideoCard dontRecommendChannel', () {
    const chA1 = VideoItem(
      id: 'a1',
      title: 'A1',
      author: 'Ch A',
      channelId: 'UC_A',
      duration: '1:00',
      thumbnailUrl: '',
      dontRecommendChannelFeedbackToken: 'TOKEN_DONT_REC_A',
    );
    const chB1 = VideoItem(
      id: 'b1',
      title: 'B1',
      author: 'Ch B',
      channelId: 'UC_B',
      duration: '2:00',
      thumbnailUrl: '',
    );
    const chA2 = VideoItem(
      id: 'a2',
      title: 'A2',
      author: 'Ch A',
      channelId: 'UC_A',
      duration: '3:00',
      thumbnailUrl: '',
    );

    testWidgets(
      'channel feedback waits for undo, then commits once or flushes on dispose',
      (t) async {
        final sentTokens = <String>[];
        final notifier = FeedNotifier(
          ({continuation}) async => const HomePage(items: [chA1, chB1, chA2]),
          onDontRecommendChannel: (token) async => sentTokens.add(token),
        );
        await t.pump();

        final undo = notifier.dontRecommendChannel(chA1);
        await t.pump(feedFeedbackUndoWindow - const Duration(milliseconds: 1));
        expect(sentTokens, isEmpty);
        expect(notifier.state.items.map((v) => v.id), ['b1']);

        undo();
        expect(notifier.state.items.map((v) => v.id), ['a1', 'b1', 'a2']);
        await t.pump(feedFeedbackUndoWindow);
        expect(sentTokens, isEmpty);

        final expired = notifier.dontRecommendChannel(chA1);
        await t.pump(feedFeedbackUndoWindow);
        expired();
        expect(notifier.state.items.map((v) => v.id), ['b1']);
        expect(sentTokens, ['TOKEN_DONT_REC_A']);

        await notifier.reload();
        notifier.dontRecommendChannel(chA1);
        notifier.dispose();
        await t.pump(feedFeedbackUndoWindow);
        expect(sentTokens, ['TOKEN_DONT_REC_A', 'TOKEN_DONT_REC_A']);
      },
    );

    testWidgets(
      'shows menu item only when dontRecommendChannelFeedbackToken is present',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => VideoCard.showActions(
                    context,
                    chA1,
                    onDontRecommend: (_) => () {},
                  ),
                  child: const Text('Open A1'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open A1'));
        await tester.pumpAndSettle();
        expect(find.text('Không đề xuất kênh này'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => VideoCard.showActions(
                    context,
                    chB1,
                    onDontRecommend: (_) => () {},
                  ),
                  child: const Text('Open B1'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open B1'));
        await tester.pumpAndSettle();
        expect(find.text('Không đề xuất kênh này'), findsNothing);
      },
    );
  });

  group('SaveToPlaylistBottomSheet privacyStatus', () {
    testWidgets(
      'sends selected privacyStatus when creating a remote playlist',
      (tester) async {
        String? sentPrivacy;
        final client = InnertubeClient(
          httpClient: MockClient((request) async {
            final path = request.url.pathSegments.skip(2).join('/');
            if (path == 'playlist/create') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              sentPrivacy = body['privacyStatus'] as String?;
              return http.Response(jsonEncode({'playlistId': 'PL_NEW'}), 200);
            }
            return http.Response(jsonEncode({}), 200);
          }),
        )..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
        addTearDown(client.dispose);

        final dir = Directory.systemTemp.createTempSync('ktuber_pl_privacy_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final plStore = JsonPlaylistsStore(directoryProvider: () async => dir);

        final auth = _StaticAuthNotifier(const AuthState(isLoggedIn: true));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              localPlaylistsStoreProvider.overrideWithValue(plStore),
              authProvider.overrideWith((_) => auth),
            ],
            child: const MaterialApp(
              home: Scaffold(body: SaveToPlaylistBottomSheet(videoId: 'vid_1')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tạo danh sách phát mới'));
        await tester.pumpAndSettle();

        expect(find.text('Riêng tư'), findsOneWidget);
        expect(find.text('Không công khai'), findsOneWidget);
        expect(find.text('Công khai'), findsOneWidget);

        await tester.tap(find.text('Công khai'));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'My Public Mix');
        await tester.pump();
        await tester.tap(find.byIcon(KtuberIcons.check));
        await tester.pumpAndSettle();

        expect(sentPrivacy, 'PUBLIC');
      },
    );
  });
}

class _StaticAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  _StaticAuthNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
