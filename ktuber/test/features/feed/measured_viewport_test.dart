import 'dart:async';

import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class _Recorder extends KtuberPlayerBackend {
  final calls = <List<String>>[];
  @override
  Stream<BackendPlayerEvent> get events => const Stream.empty();

  @override
  Future<BackendInitResult> initialize(String slot) async =>
      const BackendInitResult(textureId: 17);

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> ids, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    calls.add(List.of(ids));
    return true;
  }

  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_Recorder> _mount(
  WidgetTester tester,
  double width,
  double scale,
) async {
  final videos = List.generate(
    64,
    (i) => VideoItem(
      id: 'v$i',
      title: i % 3 == 0 ? 'V$i' : 'A long title which needs a second line $i',
      author: i.isEven ? 'A' : 'A longer channel name',
      thumbnailUrl: '',
      duration: '10:53',
      publishedTime: i.isEven ? null : '2 giờ trước',
    ),
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 640);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final backend = _Recorder();
  final player = KtuberPlayerService(backend: backend);
  addTearDown(player.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        feedProvider.overrideWith(
          (ref) =>
              FeedNotifier(({continuation}) async => HomePage(items: videos)),
        ),
        playerServiceProvider.overrideWithValue(player),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => MediaQuery(
            data: MediaQuery.of(
              ctx,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: const FeedScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return backend;
}

Future<void> _verifyIdle(WidgetTester tester, _Recorder backend) async {
  final previous = backend.calls.length;
  await tester.pump(const Duration(milliseconds: 449));
  expect(backend.calls.length, previous);
  await tester.pump(const Duration(milliseconds: 1));
  expect(backend.calls.length, previous + 1);
  final bounds = tester.getRect(find.byType(ListView));
  final visible = <String, Rect>{};
  for (final element in find.byType(VideoCard).evaluate()) {
    final box = element.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.overlaps(bounds)) {
      visible[(element.widget as VideoCard).video.id] = rect;
    }
  }
  final ids = backend.calls.last;
  expect(ids, isNotEmpty);
  expect(ids.length, lessThanOrEqualTo(2));
  expect(ids.toSet().length, ids.length);
  expect(
    ids.every(visible.containsKey),
    isTrue,
    reason: 'prefetched $ids outside actual visible cards $visible',
  );
  final center = visible.entries.where(
    (row) => row.value.contains(bounds.center),
  );
  if (center.isNotEmpty) expect(ids, contains(center.single.key));
}

void main() {
  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 1.3, 1.6]) {
      testWidgets(
        'Idle prefetch only covers visible mixed-height rows at $width / $scale',
        (tester) async {
          final backend = await _mount(tester, width, scale);
          final controller = tester
              .widget<ListView>(find.byType(ListView))
              .controller!;
          for (final offset in [6000.0, 3000.0, 9000.0]) {
            controller.jumpTo(offset);
            await tester.pump();
            await _verifyIdle(tester, backend);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
  testWidgets(
    'A short viewport must not prefetch a card from the cache extent',
    (tester) async {
      final backend = await _mount(tester, 360, 1.0);
      tester.view.physicalSize = const Size(360, 260);
      await tester.pump();
      await _verifyIdle(tester, backend);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('A parked feed recomputes its visible set after resize', (
    tester,
  ) async {
    final backend = await _mount(tester, 320, 1.3);
    final controller = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;
    controller.jumpTo(6000);
    await tester.pump();
    await _verifyIdle(tester, backend);
    tester.view.physicalSize = const Size(360, 275);
    await tester.pump();
    await _verifyIdle(tester, backend);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Pull to refresh stays busy until the replacement feed arrives', (
    tester,
  ) async {
    const first = VideoItem(
      id: 'v1',
      title: 'First',
      author: 'A',
      thumbnailUrl: '',
      duration: '10:53',
    );
    const second = VideoItem(
      id: 'v2',
      title: 'Second',
      author: 'B',
      thumbnailUrl: '',
      duration: '10:53',
    );
    final pending = Completer<List<VideoItem>>();
    var loads = 0;
    final backend = _Recorder();
    final player = KtuberPlayerService(backend: backend);
    addTearDown(player.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedProvider.overrideWith(
            (_) => FeedNotifier(
              ({continuation}) async => HomePage(
                items: ++loads == 1 ? const [first] : await pending.future,
              ),
            ),
          ),
          playerServiceProvider.overrideWithValue(player),
        ],
        child: const MaterialApp(home: FeedScreen()),
      ),
    );
    await tester.pump();
    final indicator = tester.state<RefreshIndicatorState>(
      find.byType(RefreshIndicator),
    );
    var complete = false;
    final refresh = indicator.show().then((_) => complete = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 450));
    expect(loads, 2);
    expect(complete, isFalse);
    expect(find.text('First'), findsOneWidget);
    pending.complete([second]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await refresh;
    expect(find.text('Second'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
