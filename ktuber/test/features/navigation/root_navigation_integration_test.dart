import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/navigation/tab_reselect.dart';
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
import '../search/search_history_and_filters_test.dart'
    show MockSearchHistoryStore;

void main() {
  const channel = MethodChannel('com.ktuber/system_player');
  const id = 'dQw4w9WgXcQ';
  late ProviderContainer scope;
  late FakeKtuberPlayerBackend backend;

  Future<void> start(WidgetTester t, {String? initial}) async {
    t.view.physicalSize = const Size(400, 800);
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
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(
            InnertubeClient(
              httpClient: MockClient((_) async => http.Response('{}', 200)),
            ),
          ),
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
      await t.tap(find.byIcon(Icons.fullscreen_rounded));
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
      expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);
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
