import 'dart:async';

import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/main.dart';
import '../../core/player/queue_fixture.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

void main() {
  testWidgets('light and system preferences reach MaterialApp', (t) async {
    final scope = ProviderContainer(
      overrides: [
        feedProvider.overrideWith(
          (_) =>
              FeedNotifier(({continuation}) async => const HomePage(items: [])),
        ),
      ],
    );
    addTearDown(scope.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(container: scope, child: const KTuberApp()),
    );
    final settings = scope.read(settingsProvider.notifier);
    settings.setThemeMode(ThemeMode.light);
    await t.pumpAndSettle();
    MaterialApp app() => t.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app().themeMode, ThemeMode.light);
    expect(app().theme!.scaffoldBackgroundColor, KtuberPalette.light.canvas);
    expect(app().darkTheme!.brightness, Brightness.dark);
    settings.setThemeMode(ThemeMode.system);
    await t.pump();
    expect(app().themeMode, ThemeMode.system);
  });

  testWidgets('metered quality and audio language apply to Watch and prefetch', (
    t,
  ) async {
    var metered = true;
    var networkQueries = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.ktuber/system_player'),
      (call) async {
        if (call.method != 'isMeteredNetwork') return false;
        networkQueries++;
        return metered;
      },
    );
    final f = QueueFixture();
    final settings = f.scope.read(settingsProvider.notifier);
    await settings.ready;
    settings.setDefaultCellularQuality('360p');
    settings.setDefaultWifiQuality('1080p');
    settings.toggleVietnameseDub(false);
    const live = VideoItem(
      id: 'live',
      title: 'Live',
      author: '',
      duration: 'LIVE',
      thumbnailUrl: '',
    );
    const short = VideoItem(
      id: 'short',
      title: 'Short',
      author: '',
      duration: '0:30',
      thumbnailUrl: '',
      isShort: true,
    );
    await f.player.prefetchWatchCandidates([live, short]);
    expect(f.backend.calls.last.args, {
      'videoIds': ['live', 'short'],
      'precacheFirst': true,
      'roles': {'live': 'live', 'short': 'shorts'},
      'preferVietnameseAudio': false,
      'preferredQualityHeight': 360,
    });
    await f.player.prefetchPointerDown(live);
    expect(f.backend.calls.last.args, {
      'videoId': 'live',
      'role': 'live',
      'preferVietnameseAudio': false,
      'preferredQualityHeight': 360,
    });
    expect(networkQueries, 1);
    metered = false;
    final lifecycle = f.scope.read(appLifecycleStateProvider.notifier);
    lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
    lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await t.pump();
    await f.player.prefetchWatchCandidates([live, short]);
    expect(f.backend.calls.last.args['preferredQualityHeight'], 1080);
    await f.player.prefetchPointerDown(live);
    expect(f.backend.calls.last.args['preferredQualityHeight'], 1080);
    await f.player.playVideo(live);
    expect(f.lastPlay['role'], 'live');
    expect(f.lastPlay['preferVietnameseAudio'], isFalse);
    expect(f.lastPlay['preferredQualityHeight'], 1080);
    expect(networkQueries, 2);
    await t.pump(const Duration(milliseconds: 300));
  });

  testWidgets(
    'a newer tap or play supersedes prefetch awaiting classification',
    (t) async {
      for (final startPlayback in [false, true]) {
        final classification = Completer<bool>();
        var queries = 0;
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.ktuber/system_player'),
          (call) async {
            if (call.method != 'isMeteredNetwork') return false;
            queries++;
            return classification.future;
          },
        );
        final f = QueueFixture(renderWatchFrame: false);
        final viewport = f.player.prefetchWatchCandidates([clip('idle')]);
        final pointer = f.player.prefetchPointerDown(clip('old-tap'));
        await t.pump();
        final current = startPlayback
            ? f.player.playVideo(clip('new-tap'))
            : f.player.prefetchPointerDown(clip('new-tap'));
        await t.pump();
        expect(queries, 1);
        classification.complete(false);
        expect(await viewport, isFalse);
        await pointer;
        await current;
        expect(
          f.backend.calls.where((c) => c.method == 'prefetchWatch'),
          isEmpty,
        );
        final pointerCalls = f.backend.calls.where(
          (c) => c.method == 'prefetchPointerDown',
        );
        expect(
          pointerCalls.map((c) => c.args['videoId']),
          startPlayback ? [] : ['new-tap'],
        );
        if (startPlayback) expect(f.lastPlay['videoId'], 'new-tap');
        await t.pump(const Duration(milliseconds: 300));
      }
    },
  );

  test('playback preferences survive notifier recreation', () async {
    final store = SettingsStore();
    final settings = SettingsNotifier(store);
    await settings.ready;
    settings.setAutoplayEnabled(false);
    settings.setAutoPipEnabled(false);
    settings.setBackgroundPlayMode('headphones');
    settings.dispose();
    final scope = ProviderContainer(
      overrides: [settingsStoreProvider.overrideWithValue(store)],
    );
    addTearDown(scope.dispose);
    await scope.read(settingsProvider.notifier).ready;
    final state = scope.read(settingsProvider);
    expect(state.autoplayEnabled, isFalse);
    expect(state.autoPipEnabled, isFalse);
    expect(state.backgroundPlayMode, 'headphones');
  });

  testWidgets(
    'clear cache confirms, evicts media, refreshes size and preserves settings',
    (t) async {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      var bytes = 2097152;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(AndroidMedia3Backend.methodChannelName),
        (call) async {
          if (call.method == 'getCacheSizeBytes') return bytes;
          expect(call.method, 'clearMediaCache');
          bytes = 0;
          return true;
        },
      );
      final f = QueueFixture();
      f.scope.read(settingsProvider.notifier).setAutoplayEnabled(false);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: f.scope,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await t.pumpAndSettle();
      final cacheTile = find.ancestor(
        of: find.text('2.00 MB'),
        matching: find.byType(ListTile),
      );
      await t.ensureVisible(cacheTile);
      await t.tap(find.text('Xóa bộ nhớ đệm (Cache)'));
      await t.pumpAndSettle();
      expect(bytes, 2097152);
      await t.tap(find.text('Xóa'));
      await t.pumpAndSettle();
      expect(find.text('0.00 MB'), findsOneWidget);
      expect(f.scope.read(settingsProvider).autoplayEnabled, isFalse);
    },
  );

  for (final (setting, current, alternate) in [
    ('Chế độ giao diện', 'Theo hệ thống', 'Sáng'),
    ('Tua khi chạm đúp', '10 giây', '15 giây'),
    ('Mạng Wi-Fi', 'Auto', '1080p'),
    ('Mạng di động (4G/5G)', '480p', '720p'),
  ]) {
    testWidgets('$setting announces the current choice and updates it', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: SettingsScreen())),
      );
      Future<void> open() async {
        await tester.ensureVisible(find.text(setting));
        await tester.pumpAndSettle();
        await tester.tap(find.text(setting));
        await tester.pumpAndSettle();
      }

      Finder choice(String label) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(label),
      );

      await open();
      expect(
        tester.getSemantics(choice(current)),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(choice(alternate)),
        isSemantics(isSelected: false),
      );
      await tester.tap(choice(alternate));
      await tester.pumpAndSettle();
      await open();
      expect(
        tester.getSemantics(choice(alternate)),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(choice(current)),
        isSemantics(isSelected: false),
      );
    });
  }

  testWidgets('selected quality fits a narrow dialog at large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(240, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (_, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.6,
            maxScaleFactor: 1.6,
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Mạng Wi-Fi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mạng Wi-Fi'));
    await tester.pumpAndSettle();
    final selected = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('Auto'),
    );
    final text = tester.renderObject<RenderParagraph>(selected);
    expect(
      text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 4),
      ),
      hasLength(1),
    );
  });

  testWidgets('theme dialog updates the selected theme mode', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );

    await tester.tap(find.text('Chế độ giao diện'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Sáng'),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).themeMode, ThemeMode.light);
  });

  testWidgets('seek duration dialog updates the selected duration', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );

    await tester.tap(find.text('Tua khi chạm đúp'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 giây'));
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).doubleTapSeekSeconds, 15);
  });
}
