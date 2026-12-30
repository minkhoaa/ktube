import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/navigation/offline_provider.dart';
import 'package:ktuber/core/navigation/tab_reselect.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/playlist/providers/playlist_provider.dart';
import 'package:ktuber/features/search/presentation/widgets/search_history_view.dart';
import '../playlist/remote_playlist_lifecycle_test.dart' show page;
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import '../../core/player/player_service_test.dart'
    show FakeKtuberPlayerBackend;
import 'package:ktuber/core/theme/ktuber_icons.dart';
import '../search/search_history_and_filters_test.dart'
    show MockSearchHistoryStore;

class _Session extends StateNotifier<AuthState> implements AuthNotifier {
  _Session() : super(const AuthState(isLoggedIn: true, sessionRevision: 1));
  void expire() =>
      state = const AuthState(sessionExpired: true, sessionRevision: 2);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyRegistry extends Fake implements LocalPlaylistsStore {
  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [];
  @override
  Future<void> clearRemotePlaylists() async {}
}

void main() {
  const channel = MethodChannel('com.ktuber/system_player');
  const id = 'dQw4w9WgXcQ';
  late ProviderContainer scope;
  late FakeKtuberPlayerBackend backend;

  Future<void> start(
    WidgetTester t, {
    String? initial,
    Size size = const Size(400, 800),
    bool offline = false,
    MockClient? httpClient,
    _Session? session,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getInitialDeepLink' ? initial : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    backend = FakeKtuberPlayerBackend();
    backend.onPlayVideo = (slot, id) async {
      backend.emit(slot, 'state', {'status': 'playing'});
      return BackendPlayResult(videoId: id, durationMs: 180000);
    };
    final service = KtuberPlayerService(backend: backend);
    addTearDown(service.dispose);
    final client = InnertubeClient(
      httpClient:
          httpClient ?? MockClient((_) async => http.Response('{}', 200)),
    );
    if (session != null) {
      client.setAuthCredentials(cookie: 'SID=A', sapisid: 'A');
    }
    addTearDown(client.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          if (offline) offlineProvider.overrideWithValue(true),
          if (session != null) ...[
            authProvider.overrideWith((_) => session),
            localPlaylistsStoreProvider.overrideWithValue(_EmptyRegistry()),
          ],
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
          searchHistoryStoreProvider.overrideWithValue(
            MockSearchHistoryStore(),
          ),
        ],
        child: MaterialApp(
          home: PersistentShell(
            tabs: [
              for (var i = 0; i < 4; i++)
                if (i == 1)
                  const ShortsScreen()
                else
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SearchScreen.session(),
                        ),
                      ),
                      child: Text('open $i'),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
    scope = ProviderScope.containerOf(
      t.element(find.byType(PersistentShell)),
      listen: false,
    );
    await t.pumpAndSettle();
  }

  Future<void> native(WidgetTester t, String method, Object value) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, value)),
      (_) {},
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  testWidgets(
    'landscape IME only resizes the part of Search above the mini dock',
    (t) async {
      await start(t, initial: 'https://youtu.be/$id');
      await back(t);
      await tap(t, 'open 0');
      t.view.physicalSize = const Size(720, 360);
      t.view.padding = const FakeViewPadding(top: 24);
      t.view.viewPadding = const FakeViewPadding(top: 24);
      t.view.viewInsets = const FakeViewPadding(bottom: 200);
      await t.pumpAndSettle();
      expect(find.byType(MiniplayerView), findsOneWidget);
      final history = find.byType(SearchHistoryView);
      final bounds = t.getRect(history);
      expect(bounds.height, greaterThan(0));
      expect(bounds.bottom, closeTo(160, 1));
      await t.drag(history, const Offset(0, -60));
      await t.pumpAndSettle();
      expect(find.text('flutter tutorial').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('short rail scrolls to Library below both banners at 1.6x', (
    t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    t.view.padding = const FakeViewPadding(top: 24);
    t.view.viewPadding = const FakeViewPadding(top: 24);
    await start(t, size: const Size(840, 300), offline: true);
    scope.read(incognitoModeProvider.notifier).state = true;
    await t.pumpAndSettle();
    expect(find.text('Đang ngoại tuyến'), findsOneWidget);
    expect(find.text('Đang bật Chế độ ẩn danh'), findsOneWidget);
    expect(
      t.widget<NavigationRail>(find.byType(NavigationRail)).destinations,
      hasLength(4),
    );
    await t.ensureVisible(find.text('Thư viện'));
    await t.pumpAndSettle();
    await tap(t, 'Thư viện');
    expect(find.text('open 3'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('rail mini keeps timeline and controls above bottom gestures', (
    t,
  ) async {
    t.view.padding = const FakeViewPadding(bottom: 48);
    t.view.viewPadding = const FakeViewPadding(bottom: 48);
    await start(
      t,
      size: const Size(1024, 768),
      initial: 'https://youtu.be/$id',
    );
    await back(t);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(
      t.getBottomLeft(find.byKey(const ValueKey('miniplayer_played'))).dy,
      720,
    );
    expect(find.byIcon(KtuberIcons.pause).hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  MockClient linkedPlaylist({
    Completer<http.Response>? pending,
    Completer<http.Response>? nextPage,
  }) => MockClient((request) async {
    if (!request.url.path.endsWith('/browse')) return http.Response('{}', 200);
    final body = jsonDecode(request.body);
    if (body['browseId'] == 'VLPL_test') {
      if (pending != null) return pending.future;
      return page([id, id, 'previous'], 'page2');
    }
    if (body['continuation'] == 'page2') {
      if (nextPage != null) return nextPage.future;
      return page([id, 'next']);
    }
    return http.Response('{}', 200);
  });

  testWidgets(
    'index=4 resolves a duplicate on page two without restarting the timestamp',
    (t) async {
      await start(
        t,
        initial:
            'https://music.youtube.com/watch?v=$id&list=PL_test&index=4&t=90',
        httpClient: linkedPlaylist(),
      );
      final play = backend.calls.singleWhere(
        (call) => call.method == 'playVideo',
      );
      expect(play.args['startPositionMs'], 90000);
      final queue = scope.read(playbackQueueProvider);
      expect(queue.sourceType, QueueSourceType.playlist);
      expect(queue.items.map((e) => e.video.id), [
        id,
        id,
        'previous',
        id,
        'next',
      ]);
      expect(queue.currentIndex, 3);
      final player = scope.read(playerProvider.notifier);
      await player.skipNext();
      expect(scope.read(playerProvider).currentVideo?.id, 'next');
      await player.skipPrevious();
      expect(scope.read(playbackQueueProvider).currentIndex, 3);
      await player.skipPrevious();
      expect(scope.read(playerProvider).currentVideo?.id, 'previous');
      await t.pumpAndSettle();
    },
  );

  testWidgets('linked index=99 follows Next across the 100-item boundary', (
    t,
  ) async {
    String video(int index) => 'v${(index + 1).toString().padLeft(10, '0')}';
    var continuations = 0;
    await start(
      t,
      initial:
          'https://youtube.com/watch?v=${video(98)}&list=PL_MULTI&index=99',
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/browse')) {
          final body = jsonDecode(request.body);
          if (body['browseId'] == 'VLPL_MULTI') {
            return page(List.generate(100, video), 'after100');
          }
          if (body['continuation'] == 'after100') {
            continuations++;
            return page(List.generate(6, (i) => video(100 + i)));
          }
        }
        return http.Response('{}', 200);
      }),
    );
    expect(scope.read(playbackQueueProvider).currentIndex, 98);
    expect(
      scope.read(playbackQueueProvider).linkedPlaylist?.continuationToken,
      'after100',
    );
    await back(t);
    for (final index in [99, 100]) {
      await t.tap(find.byIcon(KtuberIcons.skipNext).hitTestable());
      await t.pumpAndSettle();
      expect(scope.read(playbackQueueProvider).currentIndex, index);
      expect(scope.read(playerProvider).currentVideo?.id, video(index));
    }
    expect(continuations, 1);
    expect(scope.read(playbackQueueProvider).items, hasLength(106));
    expect(scope.read(playbackQueueProvider).linkedPlaylist, isNull);
  });

  testWidgets('completion extends a linked queue with duplicate occurrences', (
    t,
  ) async {
    await start(
      t,
      initial: 'https://youtube.com/watch?v=$id&list=PL_test&index=2',
      httpClient: linkedPlaylist(),
    );
    final player = scope.read(playerProvider.notifier);
    await player.skipNext();
    expect(scope.read(playerProvider).currentVideo?.id, 'previous');
    player.handlePlaybackCompleted();
    await t.pumpAndSettle();
    expect(scope.read(playerProvider).currentVideo?.id, id);
    final queue = scope.read(playbackQueueProvider);
    expect(queue.currentIndex, 3);
    expect(queue.items.map((entry) => entry.video.id), [
      id,
      id,
      'previous',
      id,
      'next',
    ]);
  });

  testWidgets(
    'authenticated linked playlist is revoked even before Library sync',
    (t) async {
      final session = _Session();
      final fixture = linkedPlaylist();
      await start(
        t,
        session: session,
        initial: 'https://youtube.com/watch?v=$id&list=PL_test&index=2',
        httpClient: MockClient((request) async {
          if (request.headers['cookie'] == null) {
            return http.Response('{}', 200);
          }
          return fixture.post(request.url, body: request.body);
        }),
      );
      final lists = scope.read(userPlaylistsProvider.notifier);
      await lists.loadPlaylists();
      expect(scope.read(userPlaylistsProvider), isEmpty);
      final player = scope.read(playerProvider.notifier);
      await player.playLinkedVideo(
        'previous',
        Duration.zero,
        playlistId: 'PL_test',
        playlistIndex: 2,
      );
      await t.pumpAndSettle();
      final before = scope.read(playbackQueueProvider);
      expect(before.items, hasLength(5));
      expect(before.watchedHistoryStack.last.video.id, id);
      expect(
        [...before.items, ...before.watchedHistoryStack].map((e) => e.ownerKey),
        everyElement(session.state.ownerKey),
      );
      scope.read(innertubeClientProvider).setAuthCredentials();
      session.expire();
      await t.pumpAndSettle();
      final after = scope.read(playbackQueueProvider);
      expect(after.items, isEmpty);
      expect(after.originalItems, isEmpty);
      expect(after.watchedHistoryStack, isEmpty);
      expect(after.sourceTitle, isNull);
      expect(scope.read(playerProvider).currentVideo, isNull);
    },
  );

  testWidgets(
    'incognito linked browse stays anonymous despite the active account',
    (t) async {
      final session = _Session();
      await start(t, session: session, httpClient: linkedPlaylist());
      scope.read(incognitoModeProvider.notifier).state = true;
      await scope
          .read(playerProvider.notifier)
          .playLinkedVideo(
            id,
            Duration.zero,
            playlistId: 'PL_test',
            playlistIndex: 1,
          );
      await t.pumpAndSettle();
      final queue = scope.read(playbackQueueProvider);
      expect(queue.items, hasLength(3));
      expect(queue.items.map((entry) => entry.ownerKey), everyElement(isNull));
      session.expire();
      await t.pumpAndSettle();
      expect(scope.read(playbackQueueProvider).items, hasLength(3));
    },
  );

  for (final replay in [true, false]) {
    testWidgets(
      'late auto page cannot override ${replay ? "Replay" : "backward seek"}',
      (t) async {
        final nextPage = Completer<http.Response>();
        await start(
          t,
          initial: 'https://youtube.com/watch?v=$id&list=PL_test&index=2',
          httpClient: linkedPlaylist(nextPage: nextPage),
        );
        final player = scope.read(playerProvider.notifier);
        await player.skipNext();
        backend.emit('main', 'progress', {
          'positionMs': 180000,
          'durationMs': 180000,
        });
        backend.emit('main', 'state', {'status': 'completed'});
        await t.pump();
        expect(scope.read(playlistProvider('PL_test')).isLoadingMore, isTrue);
        if (replay) {
          await player.resume();
        } else {
          await player.seek(const Duration(seconds: 5));
        }
        nextPage.complete(page([id, 'next']));
        await t.pumpAndSettle();
        expect(scope.read(playerProvider).currentVideo?.id, 'previous');
        expect(scope.read(playbackQueueProvider).currentIndex, 2);
        expect(
          backend.calls.where((c) => c.method == 'playVideo'),
          hasLength(2),
        );
        await player.skipNext();
        expect(scope.read(playbackQueueProvider).currentIndex, 3);
        await t.pumpAndSettle();
      },
    );
  }

  testWidgets('late linked continuation cannot override a new selection', (
    t,
  ) async {
    final nextPage = Completer<http.Response>();
    await start(
      t,
      initial: 'https://youtube.com/watch?v=$id&list=PL_test&index=2',
      httpClient: linkedPlaylist(nextPage: nextPage),
    );
    final player = scope.read(playerProvider.notifier);
    await player.skipNext();
    final pending = player.skipNext();
    await t.pump();
    await player.playLinkedVideo(id, const Duration(seconds: 12));
    nextPage.complete(page([id, 'next']));
    await pending;
    await t.pumpAndSettle();
    final queue = scope.read(playbackQueueProvider);
    expect(queue.linkedPlaylist, isNull);
    expect(queue.items.single.video.id, id);
    expect(queue.sourceType, QueueSourceType.single);
    expect(
      backend.calls
          .lastWhere((c) => c.method == 'playVideo')
          .args['startPositionMs'],
      12000,
    );
  });

  testWidgets('playlist-only index selects a later page without autoplay', (
    t,
  ) async {
    await start(
      t,
      initial: 'https://youtube.com/playlist?list=PL_test&index=4',
      httpClient: linkedPlaylist(),
    );
    expect(scope.read(playerProvider).currentVideo, isNull);
    await tap(t, 'Phát từ #4');
    expect(scope.read(playbackQueueProvider).currentIndex, 3);
    expect(scope.read(playerProvider).currentVideo?.id, id);
  });

  testWidgets('out-of-range playlist index falls back to the linked video', (
    t,
  ) async {
    await start(
      t,
      initial: 'https://youtube.com/watch?v=$id&list=PL_test&index=99999',
      httpClient: linkedPlaylist(),
    );
    expect(scope.read(playbackQueueProvider).currentIndex, 0);
    expect(scope.read(playbackQueueProvider).current?.video.id, id);
  });

  testWidgets('late playlist cannot replace a newer playback of the same id', (
    t,
  ) async {
    final pending = Completer<http.Response>();
    await start(t, httpClient: linkedPlaylist(pending: pending));
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall(
          'onDeepLink',
          'https://youtube.com/watch?v=$id&list=PL_test&index=2',
        ),
      ),
      (_) {},
    );
    await t.pump();
    await t.pump();
    expect(scope.read(playerProvider).currentVideo?.id, id);
    await scope
        .read(playerProvider.notifier)
        .playLinkedVideo(id, const Duration(seconds: 33));
    pending.complete(page(['first', id, 'last']));
    await t.pumpAndSettle();
    expect(
      scope.read(playbackQueueProvider).sourceType,
      QueueSourceType.single,
    );
    expect(
      backend.calls
          .lastWhere((c) => c.method == 'playVideo')
          .args['startPositionMs'],
      33000,
    );
  });

  testWidgets(
    'four lazy tabs retain their stacks; reselect pops to root then notifies',
    (t) async {
      await start(t);
      final nav = t.widget<BottomNavigationBar>(
        find.byType(BottomNavigationBar),
      );
      expect(nav.items.map((i) => i.label), [
        'Trang chủ',
        'Shorts',
        'Kênh đăng ký',
        'Thư viện',
      ]);
      expect(find.text('Tìm kiếm'), findsNothing);
      expect(find.text('open 3', skipOffstage: false), findsNothing);
      await tap(t, 'open 0');
      final homeSearch = t.element(find.byType(SearchScreen));
      await tap(t, 'Thư viện');
      await tap(t, 'open 3');
      expect(t.element(find.byType(SearchScreen)), isNot(same(homeSearch)));
      await tap(t, 'Thư viện');
      expect(find.text('open 3'), findsOneWidget);
      expect(scope.read(tabReselectCounterProvider(3)), 0);
      await tap(t, 'Thư viện');
      expect(scope.read(tabReselectCounterProvider(3)), 1);
      await tap(t, 'Kênh đăng ký');
      await tap(t, 'Thư viện');
      await back(t);
      expect(find.text('open 2'), findsOneWidget);
      await back(t);
      expect(t.element(find.byType(SearchScreen)), same(homeSearch));
      await back(t);
      expect(find.text('open 0'), findsOneWidget);
      expect(
        ModalRoute.of(t.element(find.byType(PersistentShell)))!.popDisposition,
        RoutePopDisposition.bubble,
      );
    },
  );

  testWidgets(
    'Back: fullscreen → portrait Watch → mini → nested Search → Home; PiP preserves Search',
    (t) async {
      await start(t);
      await tap(t, 'Thư viện');
      await tap(t, 'open 3');
      final search = t.element(find.byType(SearchScreen));
      await native(t, 'onDeepLink', 'Check out https://youtu.be/$id?t=1m30s');
      final play = backend.calls.singleWhere((c) => c.method == 'playVideo');
      expect(play.args['videoId'], id);
      expect(play.args['startPositionMs'], 90000);
      final systemCalls = <MethodCall>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        systemCalls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await t.tap(find.byIcon(KtuberIcons.fullscreen));
      await t.pumpAndSettle();
      expect(scope.read(playerFullscreenProvider), isTrue);
      await back(t);
      expect(scope.read(playerFullscreenProvider), isFalse);
      expect(
        systemCalls
            .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
            .map((c) => c.arguments),
        [
          [
            'DeviceOrientation.landscapeLeft',
            'DeviceOrientation.landscapeRight',
          ],
          ['DeviceOrientation.portraitUp'],
        ],
      );
      expect(
        systemCalls
            .where((c) => c.method == 'SystemChrome.setEnabledSystemUIMode')
            .map((c) => c.arguments),
        ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge'],
      );
      expect(scope.read(playerExpandedProvider), isTrue);
      expect(find.byIcon(KtuberIcons.fullscreen), findsOneWidget);
      await back(t);
      expect(find.byType(MiniplayerView), findsOneWidget);
      expect(t.element(find.byType(SearchScreen)), same(search));
      await native(t, 'onPipModeChanged', true);
      t.view.physicalSize = const Size(160, 90);
      await t.pumpAndSettle();
      expect(
        t.getSize(find.byKey(const ValueKey('pip_full_bleed_surface'))),
        const Size(160, 90),
      );
      expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
      expect(find.byType(SearchScreen), findsNothing);
      expect(
        t.element(find.byType(SearchScreen, skipOffstage: false)),
        same(search),
      );
      t.view.physicalSize = const Size(400, 800);
      await native(t, 'onPipModeChanged', false);
      expect(t.element(find.byType(SearchScreen)), same(search));
      expect(find.byType(MiniplayerView), findsOneWidget);
      await back(t);
      expect(find.text('open 3'), findsOneWidget);
      await back(t);
      expect(find.text('open 0'), findsOneWidget);
    },
  );

  testWidgets(
    'initial playlist and warm channel and Shorts links open their targets',
    (t) async {
      await start(t, initial: 'https://www.youtube.com/playlist?list=PL_test');
      expect(
        t.widget<PlaylistScreen>(find.byType(PlaylistScreen)).playlistId,
        'PL_test',
      );
      await native(t, 'onDeepLink', 'https://youtube.com/channel/UC123');
      expect(
        t.widget<ChannelScreen>(find.byType(ChannelScreen)).channelId,
        'UC123',
      );
      await native(t, 'onDeepLink', 'https://youtube.com/shorts/$id');
      expect(find.byType(ShortsScreen), findsOneWidget);
      expect(scope.read(isShortsActiveProvider), isTrue);
      expect(
        backend.calls
            .singleWhere((c) => c.method == 'activatePreparedShort')
            .args['videoId'],
        id,
      );

      await native(t, 'onDeepLink', 'https://youtu.be/abcdefghijk');
      expect(scope.read(playerExpandedProvider), isTrue);
      await native(t, 'onDeepLink', 'https://youtube.com/shorts/12345678901');
      expect(scope.read(isShortsActiveProvider), isTrue);
      expect(
        backend.calls
            .lastWhere((c) => c.method == 'activatePreparedShort')
            .args['videoId'],
        '12345678901',
      );
    },
  );
}
