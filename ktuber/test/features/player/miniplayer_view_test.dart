import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/related_videos_list.dart';
import 'package:ktuber/features/player/presentation/widgets/player_more_options_sheet.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import '../../core/player/queue_fixture.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

const sampleVideo = VideoItem(
  id: 'test_id',
  title: 'Never Gonna Give You Up',
  author: 'Rick Astley',
  duration: '3:32',
  thumbnailUrl: '',
);

const _initial = KtuberPlayerState(
  status: PlaybackStatus.playing,
  currentVideo: sampleVideo,
  position: Duration(seconds: 10),
  duration: Duration(seconds: 40),
  textureId: 11,
);
Future<FakePlayerNotifier> _pump(
  WidgetTester tester, {
  double width = 320,
  double scale = 1.3,
}) async {
  final player = FakePlayerNotifier(_initial);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [playerProvider.overrideWith((ref) => player)],
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: SizedBox(width: width, child: const MiniplayerView()),
          ),
        ),
      ),
    ),
  );
  return player;
}

bool _expanded(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(MiniplayerView)),
  listen: false,
).read(playerExpandedProvider);

void main() {
  testWidgets('audio-only persists across expansion until video is enabled', (
    t,
  ) async {
    final screen = <bool>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.ktuber/system_player'),
      (call) async {
        if (call.method == 'setKeepScreenOn') {
          screen.add(call.arguments['enabled'] as bool);
        }
        return false;
      },
    );
    final f = QueueFixture();
    f.scope.read(playerExpandedProvider.notifier).state = true;
    await f.player.playVideo(clip('audio'));
    f.status('playing');
    await t.pump();
    expect(screen.last, isTrue);
    await f.player.pause();
    f.scope.read(settingsProvider.notifier).setBackgroundPlayMode('off');
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: f.scope,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (_, ref, _) => ref.watch(playerExpandedProvider)
                  ? VideoPlayerView(
                      onCollapse: () =>
                          f.scope.read(playerExpandedProvider.notifier).state =
                              false,
                    )
                  : const MiniplayerView(),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.ensureVisible(find.text('Chỉ âm thanh'));
    await t.tap(find.text('Chỉ âm thanh'));
    await t.pump();
    await t.pump();
    expect(f.scope.read(playerProvider).isPlaying, isTrue);
    expect(f.scope.read(playerProvider).isAudioOnlyMode, isTrue);
    expect(find.text('Chỉ âm thanh'), findsOneWidget);
    expect(
      find.text('Phát nền khi rời ứng dụng đang tắt trong Cài đặt.'),
      findsOneWidget,
    );
    expect(screen.last, isFalse);
    await t.tap(find.byIcon(KtuberIcons.headphones));
    await t.pump();
    expect(f.scope.read(playerProvider).isAudioOnlyMode, isTrue);
    expect(find.byKey(const ValueKey('audio_player_artwork')), findsOneWidget);
    final showVideo = find.text('Hiện video');
    await t.ensureVisible(showVideo);
    await t.tap(showVideo);
    await t.pump();
    expect(f.scope.read(playerProvider).isAudioOnlyMode, isFalse);
    expect(screen.last, isTrue);
    expect(
      f.backend.calls
          .where((c) => c.method == 'setAudioOnlyMode')
          .map((c) => c.args['enabled']),
      [true, false],
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(f.scope.read(playerProvider).isPlaying, isFalse);
    expect(screen.last, isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('Watch and miniplayer pause and resume during buffering', (
    t,
  ) async {
    final f = QueueFixture();
    await f.player.playVideo(clip('buffering'));
    f.backend.emit('main', 'state', {
      'status': 'buffering',
      'playWhenReady': true,
    });
    final expanded = f.scope.read(playerExpandedProvider.notifier)
      ..state = true;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: f.scope,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (_, ref, _) {
                return ref.watch(playerExpandedProvider)
                    ? VideoPlayerView(onCollapse: () {})
                    : const MiniplayerView();
              },
            ),
          ),
        ),
      ),
    );
    await t.pump();
    for (final watch in [true, false]) {
      expanded.state = watch;
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      await t.tap(find.byTooltip('Tạm dừng'));
      await t.pump();
      expect(f.backend.calls.last.method, 'pause');
      expect(f.scope.read(playerProvider).isLoading, isTrue);
      expect(f.scope.read(playerProvider).intendsToPlay, isFalse);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      await t.tap(find.byTooltip('Phát'));
      await t.pump();
      expect(f.backend.calls.last.method, 'resume');
      expect(f.scope.read(playerProvider).isLoading, isTrue);
      expect(f.scope.read(playerProvider).intendsToPlay, isTrue);
    }
    f.backend.emit('main', 'state', {
      'status': 'buffering',
      'playWhenReady': false,
    });
    await t.pump();
    expect(find.byTooltip('Phát'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Watch and player options report a rejected audio-only switch', (
    t,
  ) async {
    final f = QueueFixture();
    f.backend.acceptSelection = false;
    await f.player.playVideo(clip('switch'));
    f.status('playing');
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: f.scope,
        child: MaterialApp(
          home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
        ),
      ),
    );
    await t.pump();
    final action = find.text('Chỉ âm thanh');
    await t.ensureVisible(action);
    await t.tap(action);
    await t.pumpAndSettle();
    final error = find.text('Không thể bật chế độ chỉ âm thanh');
    expect(error, findsOneWidget);
    expect(f.scope.read(playerProvider).isAudioOnlyMode, isFalse);

    await t.tap(find.byTooltip('Cài đặt'));
    await t.pumpAndSettle();
    final sheetAction = find.descendant(
      of: find.byType(PlayerMoreOptionsSheet),
      matching: action,
    );
    await t.ensureVisible(sheetAction);
    await t.tap(sheetAction);
    await t.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(f.scope.read(playerProvider).isAudioOnlyMode, isFalse);
    expect(
      f.backend.calls.where((c) => c.method == 'setAudioOnlyMode'),
      hasLength(2),
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Watch plays a related video ahead of the existing queue', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 900);
    addTearDown(t.view.reset);
    final f = QueueFixture();
    await f.player.playPlaylist([clip('current'), clip('queued')]);
    f.status('playing');
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: f.scope,
        child: MaterialApp(
          home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 350));
    await t.pump();
    final related = find.byType(RelatedVideoTile);
    await t.scrollUntilVisible(
      related,
      100,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await t.tap(related);
    await t.pump();
    final queue = f.scope.read(playbackQueueProvider);
    expect(f.current, 'related');
    expect(queue.currentIndex, 1);
    expect(queue.items.map((e) => e.video.id), [
      'current',
      'related',
      'queued',
    ]);
    expect(queue.sourceType, QueueSourceType.playlist);
    await t.pump(const Duration(milliseconds: 350));
  });

  testWidgets(
    'Next is disabled without related videos and plays in place at 320dp',
    (tester) async {
      final player = await _pump(tester, scale: 1.6);
      final next = find.widgetWithIcon(IconButton, KtuberIcons.skipNext);
      expect(tester.widget<IconButton>(next).onPressed, isNull);
      player.update(
        _initial.copyWith(
          watchNextData: WatchNextResponse(
            videoId: sampleVideo.id,
            title: sampleVideo.title,
            description: '',
            channelTitle: sampleVideo.author,
            channelId: 'channel',
            relatedVideos: const [
              VideoItem(
                id: 'next',
                title: 'Next',
                author: 'Author',
                duration: '3:12',
                thumbnailUrl: '',
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.tap(next);
      expect(player.actions, ['next']);
      expect(_expanded(tester), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'keyboard can expand the mini-player without pausing or stopping',
    (tester) async {
      final player = await _pump(tester, width: 320, scale: 1.6);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(player.actions, isEmpty);
      expect(_expanded(tester), isTrue);
    },
  );

  testWidgets('keyboard play and close stay independent of expansion', (
    tester,
  ) async {
    final player = await _pump(tester);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(player.actions, ['pause']);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(player.actions, ['pause', 'stop']);
    expect(_expanded(tester), isFalse);
  });
  testWidgets(
    'screen reader identifies expansion separately from pause and close',
    (tester) async {
      final player = await _pump(tester);
      final expand = find.semantics.byLabel(RegExp('Mở rộng trình phát'));
      expect(expand, findsOne);
      tester.semantics.tap(expand);
      await tester.pump();
      expect(_expanded(tester), isTrue);
      expect(player.actions, isEmpty);
    },
  );

  testWidgets(
    'miniplayer avoids cutout and respects controls on a narrow split screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(240, 640);
      tester.view.padding = const FakeViewPadding(left: 48);
      addTearDown(tester.view.reset);
      final player = await _pump(tester, width: 240, scale: 1.6);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(const ValueKey('mini_video_poster'))).left, 48);
      expect(
        tester.getRect(find.byIcon(KtuberIcons.close)).right,
        lessThanOrEqualTo(240),
      );
      expect(
        tester.getSize(find.text(sampleVideo.title)).width,
        greaterThanOrEqualTo(44),
      );
      expect(find.byType(Texture), findsOneWidget);
      await tester.tap(find.byIcon(KtuberIcons.close));
      expect(player.actions, ['stop']);
    },
  );

  testWidgets(
    'Miniplayer shows collapsed bar with title and pause button when video is active',
    (tester) async {
      await _pump(tester);
      expect(find.text('Never Gonna Give You Up'), findsOneWidget);
      expect(find.text('Rick Astley'), findsOneWidget);
      expect(find.byIcon(KtuberIcons.pause), findsOneWidget);
    },
  );

  for (final width in [320.0, 360.0]) {
    testWidgets('miniplayer fills ${width}dp without losing controls at 1.3x', (
      tester,
    ) async {
      final player = await _pump(tester, width: width);
      final bar = find.byType(MiniplayerView);
      expect(tester.getSize(bar), Size(width, 60));
      final poster = find.byKey(const ValueKey('mini_video_poster'));
      expect(tester.getRect(poster), const Rect.fromLTWH(0, 0, 106, 60));
      final cover = find.descendant(of: poster, matching: find.byType(ColoredBox));
      expect(tester.widget<ColoredBox>(cover).color, Colors.black);
      expect(tester.widget<Texture>(find.byType(Texture)).freeze, isTrue);
      for (final button in find.byType(IconButton).evaluate()) {
        expect(
          tester.getSize(find.byWidget(button.widget)),
          const Size.square(44),
        );
      }
      player.update(_initial.copyWith(isFirstFrameRendered: true));
      await tester.pump();
      expect(poster, findsNothing);
      expect(tester.widget<Texture>(find.byType(Texture)).freeze, isFalse);
      player.update(_initial.copyWith(currentVideo: clip('next')));
      await tester.pump();
      expect(poster, findsOneWidget);
      expect(tester.widget<Texture>(find.byType(Texture)).freeze, isTrue);
      expect(tester.widget<ColoredBox>(cover).color, Colors.black);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'only the 2dp timeline changes on progress ticks, with clamping',
    (tester) async {
      final player = await _pump(tester);
      final title = find.text(sampleVideo.title);
      final before = tester.widget<Text>(title);
      final played = find.byKey(const ValueKey('miniplayer_played'));
      expect(tester.getRect(played), const Rect.fromLTWH(0, 58, 80, 2));
      player.update(_initial.copyWith(position: const Duration(seconds: 51)));
      await tester.pump();
      expect(tester.getSize(played), const Size(320, 2));
      expect(identical(tester.widget<Text>(title), before), isTrue);
      player.update(_initial.copyWith(duration: Duration.zero));
      await tester.pump();
      expect(tester.getSize(played).width, 0);
    },
  );

  testWidgets(
    'buttons never trigger expand; tap and upward swipe each expand',
    (tester) async {
      final player = await _pump(tester);
      await tester.tap(find.byIcon(KtuberIcons.pause));
      expect(player.actions, ['pause']);
      expect(_expanded(tester), isFalse);
      player.update(_initial.copyWith(status: PlaybackStatus.paused));
      await tester.pump();
      await tester.tap(find.byIcon(KtuberIcons.play));
      expect(player.actions, ['pause', 'resume']);
      await tester.drag(find.text(sampleVideo.title), const Offset(0, -80));
      await tester.pump();
      expect(_expanded(tester), isTrue);
      expect(find.byType(Texture), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester);
      await tester.tap(find.text(sampleVideo.author));
      expect(_expanded(tester), isTrue);
    },
  );

  testWidgets('cancelled, shallow and horizontal drags are not dismissals', (
    tester,
  ) async {
    final player = await _pump(tester);
    final bar = find.byType(MiniplayerView);
    final gesture = await tester.startGesture(tester.getCenter(bar));
    await gesture.moveBy(const Offset(0, 70));
    await tester.pump();
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(
      player.actions,
      isEmpty,
      reason: 'PointerCancel must not stop playback',
    );
    await tester.drag(bar, const Offset(0, 21));
    await tester.pumpAndSettle();
    await tester.drag(bar, const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(player.actions, isEmpty);
    expect(_expanded(tester), isFalse);
    await tester.drag(bar, const Offset(0, 80));
    await tester.pump();
    expect(player.actions, isEmpty);
    await tester.pumpAndSettle();
    expect(player.actions, ['stop']);
    expect(_expanded(tester), isFalse);
  });

  testWidgets('miniplayer shows and can cancel autoplay countdown', (t) async {
    final player = await _pump(t);
    final scope = ProviderScope.containerOf(t.element(find.byType(MiniplayerView)));
    scope.read(autoplayCountdownProvider.notifier).state =
        const UpNextCountdownState(sampleVideo, 4);
    await t.pump();
    expect(find.text('Tiếp theo sau 4 giây'), findsOneWidget);
    await t.tap(find.text('Hủy'));
    expect(player.actions, ['cancelAutoplay']);
  });

  testWidgets('retry and close target the right actions even with large text', (
    tester,
  ) async {
    final player = await _pump(tester, scale: 2);
    player.update(_initial.copyWith(status: PlaybackStatus.error));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Thử lại'));
    await tester.tap(find.byIcon(KtuberIcons.close));
    expect(player.actions, ['retry', 'stop']);
    expect(_expanded(tester), isFalse);
  });
}

class FakePlayerNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  FakePlayerNotifier(super.state);
  final actions = <String>[];
  void update(KtuberPlayerState value) => state = value;

  @override
  void cancelAutoplay() => actions.add('cancelAutoplay');
  @override
  Future<void> skipNext() async {
    actions.add('next');
  }

  @override
  Future<void> pause() async {
    actions.add('pause');
  }

  @override
  Future<void> resume() async {
    actions.add('resume');
  }

  @override
  Future<void> retryCurrentVideo() async {
    actions.add('retry');
  }

  @override
  Future<void> stop() async {
    actions.add('stop');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
