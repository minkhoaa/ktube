import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/player/viewport_idle_prefetcher.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class _PrefetchRecorder extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _PrefetchRecorder()
    : super(const KtuberPlayerState(status: PlaybackStatus.idle));

  final calls = <List<String>>[];

  @override
  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) async {
    calls.add(videos.map((video) => video.id).toList());
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _controls({
  bool hasError = false,
  bool fullscreen = false,
  VoidCallback? onRetry,
  ValueChanged<Duration>? onSeek,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 600,
      height: 337.5,
      child: PlayerControlsOverlay(
        key: const ValueKey('same-video'),
        isPlaying: !hasError,
        isBuffering: false,
        hasError: hasError,
        errorMessage: hasError ? 'Playback failed' : null,
        onRetry: onRetry,
        position: const Duration(seconds: 20),
        duration: const Duration(minutes: 4),
        bufferPosition: const Duration(seconds: 110),
        isFullscreen: fullscreen,
        onPlayPause: () {},
        onSeek: onSeek ?? (_) {},
        onToggleFullscreen: () {},
      ),
    ),
  ),
);

void main() {
  testWidgets('extent-only metrics preserve the pending prefetch deadline', (
    tester,
  ) async {
    final player = _PrefetchRecorder();
    final controller = ScrollController();
    var height = 240.0;
    var footerHeight = 200.0;
    late StateSetter updateLayout;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playerProvider.overrideWith((_) => player)],
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                updateLayout = setState;
                return SizedBox(
                  height: height,
                  child: ViewportPrefetch(
                    child: ListView(
                      controller: controller,
                      cacheExtent: 1500,
                      children: [
                        for (var i = 0; i < 8; i++)
                          ViewportPrefetchVideo(
                            video: VideoItem(
                              id: 'v$i',
                              title: 'Video $i',
                              author: 'KT',
                              duration: '01:00',
                              thumbnailUrl: '',
                            ),
                            child: const SizedBox(height: 120),
                          ),
                        SizedBox(height: footerHeight),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      final oldExtent = controller.position.maxScrollExtent;
      await tester.pump(const Duration(milliseconds: 150));
      updateLayout(() => footerHeight += 50);
      await tester.pump();
      expect(controller.position.maxScrollExtent, greaterThan(oldExtent));
      expect(controller.offset, 0);
      expect(player.calls, isEmpty);
    }
    await tester.pump(const Duration(milliseconds: 50));
    expect(player.calls, [
      ['v0', 'v1'],
    ]);

    controller.jumpTo(240);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(player.calls, hasLength(1));
    updateLayout(() => height = 120);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 349));
    expect(player.calls, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.calls.last, ['v2']);
    expect(player.calls, hasLength(2));

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('extent-only metrics preserve the FeedScreen idle deadline', (
    tester,
  ) async {
    final player = _PrefetchRecorder();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWith((_) => player),
          feedProvider.overrideWith(
            (_) => FeedNotifier(
              ({continuation}) async => HomePage(
                items: List.generate(
                  12,
                  (i) => VideoItem(
                    id: 'v$i',
                    title: 'Video $i',
                    author: 'KT',
                    duration: '01:00',
                    thumbnailUrl: '',
                  ),
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: FeedScreen()),
      ),
    );
    await tester.pump();
    final list = find.byType(ListView);
    final position = tester.widget<ListView>(list).controller!.position;
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    position.jumpTo(600);
    await tester.pump();
    for (var i = 1; i <= 2; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      ScrollMetricsNotification(
        metrics: position.copyWith(
          maxScrollExtent: position.maxScrollExtent + 50 * i,
        ),
        context: tester.element(scrollable),
      ).dispatch(tester.element(scrollable));
      expect(player.calls, isEmpty);
    }
    await tester.pump(const Duration(milliseconds: 149));
    expect(player.calls, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.calls, hasLength(1));
  });

  testWidgets('retrying the same video clears an interrupted scrub', (
    tester,
  ) async {
    final seeks = <Duration>[];
    var retry = false;
    final hud = find.byKey(const ValueKey('gesture_seek_hud'));
    await tester.pumpWidget(_controls(onSeek: seeks.add));
    final gesture = await tester.startGesture(const Offset(100, 140));
    await gesture.moveBy(const Offset(30, 0));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(hud, findsOneWidget);

    await tester.pumpWidget(
      _controls(hasError: true, onRetry: () => retry = true, onSeek: seeks.add),
    );
    await gesture.up();
    await tester.tap(find.text('Thử lại'));
    expect(retry, isTrue);
    await tester.pumpWidget(_controls(onSeek: seeks.add));
    expect(hud, findsNothing);
    expect(seeks, isEmpty);
    await tester.pump(const Duration(milliseconds: 40));
  });

  for (final (x, target) in [
    (35.0, 'ScreenBrightness'),
    (565.0, 'SystemVolume'),
  ]) {
    testWidgets('error invalidates a pending $target drag', (tester) async {
      const channel = MethodChannel('com.ktuber/system_player');
      final reply = Completer<double>();
      final methods = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return call.method == 'get$target' ? await reply.future : true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(_controls(fullscreen: true));
      final gesture = await tester.startGesture(Offset(x, 200));
      await gesture.moveBy(const Offset(0, -40));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump();
      expect(methods, ['get$target']);

      await tester.pumpWidget(_controls(fullscreen: true, hasError: true));
      reply.complete(0.5);
      await tester.pump();
      expect(methods, ['get$target']);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 40));
    });
  }

  test('ended nested cue reveals the earlier active cue', () {
    const long = CaptionLine(
      start: Duration(seconds: 1),
      duration: Duration(seconds: 9),
      text: 'Long',
    );
    const short = CaptionLine(
      start: Duration(seconds: 3),
      duration: Duration(seconds: 1),
      text: 'Short',
    );
    const lines = [long, short];
    expect(findActiveCaption(lines, const Duration(seconds: 2)), same(long));
    expect(
      findActiveCaption(lines, const Duration(milliseconds: 3500)),
      same(short),
    );
    expect(findActiveCaption(lines, const Duration(seconds: 4)), same(long));
    expect(
      findActiveCaption(lines, const Duration(milliseconds: 9999)),
      same(long),
    );
    expect(findActiveCaption(lines, const Duration(seconds: 10)), isNull);
  });
}
