import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

class _SlowStore extends Fake implements LocalPlaylistsStore {
  final gate = Completer<void>();
  final created = <String>[];
  final saved = <String>[];
  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => const [];
  @override
  Future<UserPlaylist> createPlaylist(
    String title, {
    bool Function()? canCommit,
    String? withVideoId,
    VideoItem? video,
  }) async {
    created.add(title);
    await gate.future;
    if (withVideoId != null) {
      await addVideoToPlaylist('p', withVideoId, video: video);
    }
    return UserPlaylist(id: 'p', title: title, videoIds: [], isDefault: false);
  }

  @override
  Future<bool> isVideoInPlaylist(String playlistId, String videoId) async =>
      false;
  @override
  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) async {
    saved.add(videoId);
  }
}

Future<_SlowStore> _show(WidgetTester t, {double scale = 1}) async {
  final store = _SlowStore();
  await t.pumpWidget(
    ProviderScope(
      overrides: [localPlaylistsStoreProvider.overrideWithValue(store)],
      child: MaterialApp(
        builder: (_, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                isScrollControlled: true,
                context: context,
                builder: (_) =>
                    const SaveToPlaylistBottomSheet(videoId: 'initial'),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('Open'));
  await t.pumpAndSettle();
  await t.tap(find.text('Tạo danh sách phát mới'));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField), 'My playlist');
  await t.pump();
  return store;
}

void main() {
  testWidgets(
    'Create keeps the field and save action above a landscape keyboard',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(640, 240);
      addTearDown(t.view.reset);
      final store = await _show(t, scale: 1.6);
      t.view.viewInsets = const FakeViewPadding(bottom: 176);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      expect(find.byTooltip('Tạo').hitTestable(), findsOneWidget);
      await t.tap(find.byTooltip('Tạo'));
      store.gate.complete();
      await t.pumpAndSettle();
      expect(store.saved, ['initial']);
    },
  );

  testWidgets(
    'Done submits a nonempty title once, blank confirmation stays disabled',
    (t) async {
      final store = await _show(t);
      await t.enterText(find.byType(TextField), '  ');
      await t.pump();
      expect(
        t
            .widget<IconButton>(find.widgetWithIcon(IconButton, KtuberIcons.check))
            .onPressed,
        isNull,
      );
      await t.enterText(find.byType(TextField), '  New  ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      store.gate.complete();
      await t.pumpAndSettle();
      expect(store.created, ['New']);
      expect(store.saved, ['initial']);
    },
  );

  testWidgets('rapid confirm creates one playlist and saves exactly once', (
    t,
  ) async {
    final store = await _show(t);
    await t.tap(find.byTooltip('Tạo'));
    await t.tap(find.byTooltip('Tạo'));
    store.gate.complete();
    await t.pumpAndSettle();
    expect(store.created, ['My playlist']);
    expect(store.saved, ['initial']);
  });
  testWidgets('dismissing sheet during create still saves to the chosen list', (
    t,
  ) async {
    final store = await _show(t);
    await t.tap(find.byTooltip('Tạo'));
    Navigator.of(t.element(find.byType(TextField))).pop();
    await t.pumpAndSettle();
    store.gate.complete();
    await t.pumpAndSettle();
    expect(store.saved, ['initial']);
    expect(t.takeException(), isNull);
  });
}
