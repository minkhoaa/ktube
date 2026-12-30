import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/atomic_json_store.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';

const video = VideoItem(
  id: 'v',
  title: 'Saved title',
  author: 'Creator',
  duration: '2:05',
  thumbnailUrl: 'https://example.com/thumb',
  channelId: 'channel',
  viewCount: '1K',
  publishedTime: 'today',
  channelAvatarUrl: 'avatar',
);

void main() {
  late Directory dir;
  Future<Directory> directory() async => dir;
  File file(String name) => File('${dir.path}/$name');
  AtomicJsonStore<int> counter() => AtomicJsonStore(
    'count.json',
    directoryProvider: directory,
    defaults: () => 0,
    decode: (json) => json as int,
    encode: (count) => count,
  );

  setUp(
    () async => dir = await Directory.systemTemp.createTemp('ktuber_atomic_'),
  );
  tearDown(() => dir.delete(recursive: true));

  for (final contents in ['{bad', '[1,2]']) {
    test(
      'malformed or invalid schema $contents is never overwritten',
      () async {
        final target = await file('count.json').writeAsString(contents);
        final store = counter();
        expect(await store.read(), 0);
        await expectLater(
          store.update((old) => old + 1),
          throwsA(isA<FileSystemException>()),
        );
        expect(await target.readAsString(), contents);
        await target.writeAsString('41');
        expect(await store.update((old) => old + 1), 42);
      },
    );
  }

  test(
    'lost ownership after reconciliation discards the staged file',
    () async {
      final target = await file('count.json').writeAsString('1');
      var owner = true;
      final result = await counter().update((value) {
        Future.microtask(() => owner = false);
        return value + 1;
      }, canCommit: () => owner);
      expect(owner, isFalse);
      expect(result, 1);
      expect(await target.readAsString(), '1');
      expect(await dir.list().map((entry) => entry.path).toList(), [
        target.path,
      ]);
    },
  );

  test('writes replace the inode and leave no temporary files', () async {
    final target = await file('count.json').writeAsString('1');
    final handle = await target.open();
    try {
      await counter().update((old) => old + 1);
      expect(utf8.decode(await handle.read(10)), '1');
      expect(await target.readAsString(), '2');
      expect(await dir.list().map((entry) => entry.path).toList(), [
        target.path,
      ]);
    } finally {
      await handle.close();
    }
  });

  test('concurrent transactions across instances never lose updates', () async {
    await Future.wait([
      for (int i = 0; i < 50; i++) counter().update((old) => old + 1),
    ]);
    expect(await counter().read(), 50);
  });

  test('missing directory plugin preserves in-memory transactions', () async {
    final store = LocalSearchHistoryStore(
      directoryProvider: () async => throw MissingPluginException(),
    );
    await store.addQuery('one');
    await store.addQuery('two');
    expect(await store.getHistory(), ['two', 'one']);
    await store.clearAll();
    expect(await store.getHistory(), isEmpty);
  });

  test(
    'unreadable playlists, subscriptions and history reject mutations',
    () async {
      const names = [
        'playlists_registry.json',
        'subscriptions_registry.json',
        'search_history.json',
      ];
      for (final name in names) {
        await file(name).writeAsString('{');
      }
      final playlists = JsonPlaylistsStore(directoryProvider: directory);
      expect(await playlists.getAllPlaylists(), hasLength(2));
      final subscriptions = JsonSubscriptionsStore(
        directoryProvider: directory,
      );
      final history = LocalSearchHistoryStore(directoryProvider: directory);
      for (final operation in <Future<void> Function()>[
        () => playlists.createPlaylist('New'),
        () => subscriptions.removeSubscription('x'),
        () => history.addQuery('new'),
        history.clearAll,
      ]) {
        await expectLater(operation(), throwsA(isA<FileSystemException>()));
      }
      for (final name in names) {
        expect(await file(name).readAsString(), '{');
      }
    },
  );

  test(
    'concurrent subscription and search mutations survive reopening',
    () async {
      await Future.wait([
        for (int i = 0; i < 36; i++)
          LocalSearchHistoryStore(directoryProvider: directory).addQuery('q$i'),
        for (int i = 0; i < 4; i++)
          JsonSubscriptionsStore(directoryProvider: directory).addSubscription(
            SubscribedChannel(channelId: 'c$i', title: 'channel'),
          ),
      ]);
      final queries = await LocalSearchHistoryStore(
        directoryProvider: directory,
      ).getHistory();
      expect(queries, hasLength(30));
      expect(queries.first, 'q35');
      expect(
        await JsonSubscriptionsStore(
          directoryProvider: directory,
        ).getSubscriptions(),
        hasLength(4),
      );
    },
  );

  test(
    'legacy playlists retain IDs and store rich metadata independent of history',
    () async {
      await file('playlists_registry.json').writeAsString(
        jsonEncode([
          {
            'id': 'p',
            'title': 'Old',
            'videoIds': ['legacy'],
          },
        ]),
      );
      JsonPlaylistsStore open() =>
          JsonPlaylistsStore(directoryProvider: directory);
      final store = open();
      await store.addVideoToPlaylist('p', video.id, video: video);
      await store.reorderVideos('p', 1, 0);
      await store.renamePlaylist('p', '  New  ');
      final playlist = (await open().getAllPlaylists()).last;
      expect(playlist.title, 'New');
      expect(playlist.videoIds, ['v', 'legacy']);
      expect(playlist.entries.keys, ['v']);
      final entry = playlist.entries['v']!;
      expect(entry.toMap(), {
        ...video.toMap(),
        'addedAt': entry.addedAt.toIso8601String(),
      });
      await store.removeVideoFromPlaylist('p', video.id);
      expect((await open().getAllPlaylists()).last.entries, isEmpty);
      await Future.wait([
        for (int i = 0; i < 2; i++)
          open().toggleVideoInPlaylist('p', 'v', video: video),
      ]);
      expect(await store.isVideoInPlaylist('p', 'v'), isFalse);
      await expectLater(
        store.renamePlaylist('watch_later', 'bad'),
        throwsArgumentError,
      );
      await expectLater(
        store.deletePlaylist('liked_videos'),
        throwsArgumentError,
      );
      await store.deletePlaylist('p');
      expect(await open().getAllPlaylists(), hasLength(2));
    },
  );

  test(
    'settings merge independent changes, validate values and round-trip',
    () async {
      SettingsStore open() => SettingsStore(directoryProvider: directory);
      expect(await open().load(), SettingsStore.defaults);
      final values = {
        ...SettingsStore.defaults,
        'themeMode': 'dark',
        'backgroundPlayMode': 'headphones',
        'captionLanguageCode': 'vi',
        'captionFontScale': 1.25,
        'eqEnabled': true,
        'eqBands': [1.5, 2.0, 0.0, -1.0, 3.0],
      };
      await open().save(values);
      expect(await open().load(), values);
      await Future.wait([
        open().save({
          'themeMode': 'unknown',
          'eqBands': [1],
        }),
        open().save({'captionsEnabled': true, 'captionLanguageCode': null}),
      ]);
      final restored = await open().load();
      expect(restored['themeMode'], SettingsStore.defaults['themeMode']);
      expect(restored['eqBands'], SettingsStore.defaults['eqBands']);
      expect(restored['captionsEnabled'], isTrue);
      expect(restored['captionLanguageCode'], isNull);
      expect(restored['captionFontScale'], 1.25);
    },
  );

  test(
    'a mutation during notifier startup merges with saved settings and respects paused history',
    () async {
      final history = WatchHistoryStore(directoryProvider: directory);
      final settings = SettingsStore(directoryProvider: directory);
      await history.update((_) => (items: const [], isPaused: true));
      await settings.save({'eqEnabled': true, 'defaultWifiQuality': '1080p'});
      final scope = ProviderContainer(
        overrides: [
          watchHistoryStoreProvider.overrideWithValue(history),
          settingsStoreProvider.overrideWithValue(settings),
        ],
      );
      addTearDown(scope.dispose);
      scope.read(historyProvider.notifier).recordHistory(video);
      scope.read(settingsProvider.notifier).setDoubleTapSeekSeconds(20);
      expect((await history.load()).items, isEmpty);
      expect(scope.read(historyProvider).isPaused, isTrue);
      final saved = await settings.load();
      expect(saved['eqEnabled'], isTrue);
      expect(saved['doubleTapSeekSeconds'], 20);
      expect(scope.read(settingsProvider).defaultWifiQuality, '1080p');
    },
  );

  test(
    'watch history retains complete video, time, progress, pause and newest 500',
    () async {
      WatchHistoryStore open() =>
          WatchHistoryStore(directoryProvider: directory);
      final items = [
        for (int i = 0; i < 502; i++)
          HistoryItem(
            video: video,
            watchedAt: DateTime.utc(2026, 1, 1, 0, i),
            positionMs: i,
            durationMs: 1000,
            isCompleted: i == 500,
          ),
      ];
      await open().update((_) => (items: items, isPaused: true));
      final restored = await open().load();
      expect(restored.isPaused, isTrue);
      expect(restored.items, hasLength(500));
      expect(restored.items.first.toMap(), items.last.toMap());
      expect(restored.items.first.watchProgress, .501);
      expect(restored.items[1].watchProgress, 1.0);
      expect(restored.items.last.watchedAt, items[2].watchedAt);
    },
  );
}
