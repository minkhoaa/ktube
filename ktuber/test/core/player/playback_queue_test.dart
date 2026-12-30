import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/player/playback_queue.dart';

import 'package:ktuber/features/player/providers/player_provider.dart';

import 'queue_fixture.dart';

void main() {
  late ProviderContainer scope;
  late PlaybackQueueNotifier queue;
  PlaybackQueueState order() => scope.read(playbackQueueProvider);
  final entries = [
    for (final id in ['a', 'b', 'c']) QueueEntry(video: clip(id)),
  ];

  setUp(() {
    scope = ProviderContainer();
    queue = scope.read(playbackQueueProvider.notifier);
  });
  tearDown(() => scope.dispose());

  test(
    'single sessions keep at most 50 previous entries including local paths',
    () {
      for (var i = 0; i < 53; i++) {
        queue.playSingle(clip('$i'), localPath: '/$i');
      }
      expect(order().watchedHistoryStack, hasLength(50));
      expect(queue.previousEntry()?.localPath, '/51');
      expect(queue.previousEntry()?.video.id, '50');
      queue.clear();
      expect(order().currentIndex, -1);
      expect(queue.previousEntry(), isNull);
    },
  );

  test(
    'shuffle restores exact order and active occurrence including duplicates',
    () {
      final list = [...entries, entries.first];
      queue.playList(list, shuffle: true);
      final current = queue.nextEntry();
      queue.toggleShuffle();
      expect(order().items.map((e) => e.video.id), ['a', 'b', 'c', 'a']);
      expect(order().current, same(current));
      queue.jumpTo(3);
      queue.toggleShuffle();
      queue.toggleShuffle();
      expect(order().currentIndex, 3);
      expect(() => order().items.clear(), throwsUnsupportedError);
    },
  );

  test('repeat one is native, only all wraps, single changes reset one', () {
    queue.playList(entries, startIndex: 2);
    expect(queue.nextEntry(), isNull);
    queue.cycleRepeatMode();
    expect(order().repeatMode, QueueRepeatMode.one);
    expect(queue.nextEntry(), isNull);
    queue.cycleRepeatMode();
    expect(queue.nextEntry(), entries.first);
    queue.cycleRepeatMode();
    expect(order().repeatMode, QueueRepeatMode.off);
    queue.setRepeatMode(QueueRepeatMode.one);
    queue.playSingle(clip('b'));
    expect(order().repeatMode, QueueRepeatMode.off);
  });

  test('insert, reorder and remove preserve the playing entry and cursor', () {
    queue.playSingle(clip('a'));
    queue.addToQueue(clip('c'));
    queue.playNext(clip('b'), localPath: '/b');
    expect(order().sourceType, QueueSourceType.custom);
    expect(queue.nextEntry()?.localPath, '/b');
    queue.reorder(2, 0);
    expect(order().currentIndex, 2);
    queue.removeAt(0);
    expect(order().current?.video.id, 'b');
    queue.reorder(1, 0);
    expect(order().currentIndex, 0);
    queue.removeAt(0);
    expect(order().current?.video.id, 'a');
    queue.removeAt(0);
    expect(order().currentIndex, -1);
  });

  test(
    'play now moves the exact upcoming entry and retains shuffle history',
    () {
      queue.playSingle(clip('watched'));
      final offline = QueueEntry(video: clip('offline'), localPath: '/file');
      queue.playList([...entries, offline], sourceTitle: 'Playlist');
      final history = order().watchedHistoryStack;
      queue.toggleShuffle();
      final remaining = order().items
          .skip(1)
          .where((e) => e != offline)
          .toList();
      expect(queue.playNowPreservingQueue(clip('offline')), same(offline));
      expect(order().current, same(offline));
      expect(order().items.skip(2), remaining);
      expect(order().watchedHistoryStack, same(history));
      expect(order().sourceTitle, 'Playlist');
      queue.toggleShuffle();
      expect(order().items.map((e) => e.video.id), ['a', 'offline', 'b', 'c']);
      expect(order().current, same(offline));
    },
  );

  testWidgets(
    'mixed offline queue advances immediately and wraps only with repeat all',
    (t) async {
      final f = QueueFixture();
      await f.player.playQueue([
        QueueEntry(video: clip('a'), localPath: '/a'),
        QueueEntry(video: clip('b'), localPath: '/b'),
      ], source: QueueSourceType.downloads);
      f.status('completed');
      await t.pump();
      expect(f.lastPlay['localUri'], 'file:///b');
      final queue = f.scope.read(playbackQueueProvider.notifier);
      queue.setRepeatMode(QueueRepeatMode.all);
      f.status('completed');
      await t.pump();
      expect(f.lastPlay['localUri'], 'file:///a');
    },
  );

  for (final accepted in [true, false]) {
    testWidgets('mid-video seek (accepted: $accepted) keeps autoplay', (
      t,
    ) async {
      final f = QueueFixture();
      f.backend.onSeek = (_, _) async => accepted;
      await f.player.playVideo(clip('a'));
      f.status('playing');
      await t.pump(const Duration(milliseconds: 400));
      await f.player.seek(const Duration(seconds: 10));
      f.status('completed');
      await t.pump();
      expect(f.scope.read(autoplayCountdownProvider), isNotNull);
      await t.pump(const Duration(seconds: 6));
      expect(f.current, 'related');
      expect(
        f.backend.calls.where((c) => c.method == 'playVideo'),
        hasLength(2),
      );
    });
  }

  testWidgets('explicit cancellation survives later seeks', (t) async {
    final f = QueueFixture();
    await f.player.playVideo(clip('a'));
    f.status('playing');
    await t.pump(const Duration(milliseconds: 400));
    f.player.cancelAutoplay();
    await f.player.seek(const Duration(seconds: 5));
    f.status('completed');
    await t.pump();
    await t.pump(const Duration(seconds: 6));
    expect(f.current, 'a');
  });

  testWidgets('seek and replay both cancel pending autoplay', (t) async {
    final f = QueueFixture();
    for (final replay in [false, true]) {
      await f.player.playVideo(clip('a'));
      f.status('completed');
      await t.pump();
      if (replay) {
        await f.player.resume();
      } else {
        await f.player.seek(const Duration(seconds: 2));
      }
      await t.pump(const Duration(seconds: 6));
      expect(f.current, 'a');
    }
  });

  testWidgets(
    'headset previous seeks after 3s, navigates at 3s; next advances',
    (t) async {
      final f = QueueFixture();
      await f.player.playPlaylist([clip('a'), clip('b')], startIndex: 1);
      for (final ms in [3001, 3000]) {
        f.progress(ms);
        await t.pump();
        f.backend.emit('main', 'mediaAction', {'action': 'previous'});
        await t.pump();
        expect(f.current, ms > 3000 ? 'b' : 'a');
      }
      expect(
        f.backend.calls
            .singleWhere((c) => c.method == 'seekTo')
            .args['positionMs'],
        0,
      );
      f.backend.emit('main', 'mediaAction', {'action': 'next'});
      await t.pump();
      expect(f.current, 'b');
      await f.player.toggleLoop(true);
      await f.player.playVideo(clip('c'));
      expect(f.lastPlay['loop'], isFalse);
    },
  );
}
