import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';

import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';

class _SignedIn extends StateNotifier<AuthState> implements AuthNotifier {
  _SignedIn() : super(const AuthState(isLoggedIn: true));
  Future<void> expire() async {
    await Future<void>.value();
    state = const AuthState(sessionExpired: true, sessionRevision: 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PlaylistClient extends InnertubeClient {
  final creations = <(String, String)>[];

  @override
  bool get isAuthenticated => true;

  @override
  Future<String> createRemotePlaylist(
    String title, {
    List<String> videoIds = const [],
    String privacyStatus = 'PRIVATE',
  }) async {
    creations.add((title, privacyStatus));
    return 'PL${creations.length}';
  }
}

class _LocalPlaylists extends Fake implements LocalPlaylistsStore {
  final saved = <UserPlaylist>[];

  @override
  Future<void> clearRemotePlaylists() async {}

  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [...saved];

  @override
  Future<void> mergeRemotePlaylist(
    UserPlaylist playlist, {
    bool replaceRemoteVideos = false,
    bool Function()? canCommit,
  }) async {
    if (canCommit?.call() ?? true) saved.add(playlist);
  }
}

void main() {
  testWidgets(
    'Library sheet and pending play menu lose private data on session expiry',
    (t) async {
      final session = _SignedIn();
      final store = _LocalPlaylists()
        ..saved.add(
          UserPlaylist(
            id: 'yt_PL_A',
            title: 'Private A',
            isDefault: false,
            isRemote: true,
            remoteId: 'PL_A',
            videoIds: ['secret'],
            remoteVideoIds: {'secret'},
          ),
        );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((_) => session),
            userPlaylistsProvider.overrideWith(
              (_) => UserPlaylistsNotifier(store),
            ),
          ],
          child: MaterialApp(theme: YtTheme.light, home: const LibraryScreen()),
        ),
      );
      await t.pumpAndSettle();
      final scope = ProviderScope.containerOf(
        t.element(find.byType(LibraryScreen)),
        listen: false,
      );
      final all = find.bySemanticsLabel('Xem tất cả: Danh sách phát');
      await t.ensureVisible(all);
      await t.tap(all);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Phát Private A'));
      await t.pumpAndSettle();
      expect(find.text('Phát tất cả'), findsOneWidget);
      await session.expire();
      await t.pumpAndSettle();
      expect(find.text('Private A'), findsNothing);
      expect(find.byTooltip('Phát Private A'), findsNothing);
      await t.tap(find.text('Phát tất cả'));
      await t.pumpAndSettle();
      expect(scope.read(playbackQueueProvider).items, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'all create-playlist privacy options fit 320dp at 1.6x and save',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 720);
      addTearDown(t.view.reset);
      final client = _PlaylistClient();
      addTearDown(client.dispose);
      final store = _LocalPlaylists();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((_) => _SignedIn()),
            userPlaylistsProvider.overrideWith(
              (_) => UserPlaylistsNotifier(store, client),
            ),
          ],
          child: MaterialApp(
            theme: YtTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: const LibraryScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final (label, value) in [
        ('Không công khai', 'UNLISTED'),
        ('Công khai', 'PUBLIC'),
        ('Riêng tư', 'PRIVATE'),
      ]) {
        final add = find.byTooltip('Tạo danh sách phát mới');
        await t.ensureVisible(add);
        await t.tap(add);
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), 'List $value');
        await t.tap(find.byType(DropdownButtonFormField<String>));
        await t.pumpAndSettle();
        for (final menuLabel in ['Riêng tư', 'Không công khai', 'Công khai']) {
          expect(find.text(menuLabel).hitTestable(), findsWidgets);
        }
        await t.tap(find.text(label).last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.tap(find.widgetWithText(FilledButton, 'Tạo'));
        await t.pumpAndSettle();
        expect(client.creations.last, ('List $value', value));
      }
      expect(store.saved.map((p) => p.title), [
        'List UNLISTED',
        'List PUBLIC',
        'List PRIVATE',
      ]);
    },
  );

  testWidgets(
    'LibraryScreen renders history, settings, equalizer, and trending links',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: LibraryScreen())),
        ),
      );

      expect(find.text('Lịch sử xem'), findsOneWidget);
      expect(find.text('Cài đặt KTuber'), findsOneWidget);
      expect(find.text('Bộ Cân Bằng Âm Thanh (EQ)'), findsOneWidget);
      expect(find.text('Thịnh hành & BXH Âm nhạc'), findsOneWidget);

      await tester.tap(find.text('Cài đặt KTuber'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    },
  );
}
