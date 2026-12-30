import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import '../../core/player/queue_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

void main() {
  _interactionTests();

  testWidgets(
    'hold temporarily doubles playback; release and cancellation restore the original rate',
    (t) async {
      final speeds = <double>[];
      await t.pumpWidget(_stage(width: 480, onSpeed: speeds.add));
      for (final cancel in [false, true]) {
        final finger = await t.startGesture(const Offset(30, 110));
        await t.pump(const Duration(milliseconds: 600));
        expect(speeds.last, 2);
        expect(find.text('2x >>'), findsOneWidget);
        if (cancel) {
          await finger.cancel();
        } else {
          await finger.up();
        }
        await t.pump();
        expect(speeds.last, 1.25);
        expect(find.text('2x >>'), findsNothing);
      }
      expect(speeds, [2, 1.25, 2, 1.25]);
    },
  );

  testWidgets(
    'fullscreen swipes use separate channels; lock suppresses playback gestures until unlocked',
    (t) async {
      final calls = <MethodCall>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.ktuber/system_player'),
        (call) async {
          calls.add(call);
          return call.method.startsWith('get') ? 0.5 : true;
        },
      );
      final speeds = <double>[];
      final seeks = <Duration>[];
      await t.pumpWidget(
        _stage(
          width: 600,
          fullscreen: true,
          onSpeed: speeds.add,
          onSeek: seeks.add,
        ),
      );
      for (final point in const [Offset(10, 200), Offset(590, 200), Offset(40, 10)]) {
        await t.dragFrom(point, const Offset(0, 75));
        await t.pump();
      }
      expect(calls, isEmpty);
      for (final (x, name, icon) in [
        (35.0, 'ScreenBrightness', KtuberIcons.brightness),
        (565.0, 'SystemVolume', KtuberIcons.volumeUp),
      ]) {
        await t.dragFrom(Offset(x, 200), const Offset(0, -100));
        await t.pump();
        expect(calls.last.method, 'set$name');
        expect(calls.last.arguments, greaterThan(0.5));
        expect(find.byIcon(icon), findsOneWidget);
      }
      await t.tap(find.byTooltip('Khóa màn hình'));
      await t.pump();
      expect(find.byType(Slider), findsNothing);
      await t.longPressAt(const Offset(30, 160));
      await t.tapAt(const Offset(30, 160));
      await t.tapAt(const Offset(30, 160));
      await t.pump();
      expect(speeds, isEmpty);
      expect(seeks, isEmpty);
      await t.tap(find.text('Đã khóa — Chạm để mở khóa'));
      await t.pump();
      expect(find.byType(Slider), findsOneWidget);
    },
  );

  testWidgets('autoplay controls stay actionable over the fullscreen lock', (t) async {
    final f = QueueFixture();
    await f.player.playVideo(clip('a'));
    f.status('playing');
    await t.pumpWidget(UncontrolledProviderScope(
      container: f.scope,
      child: MaterialApp(home: Scaffold(body: VideoPlayerView(onCollapse: () {}))),
    ));
    await t.pump();
    await t.tap(find.byTooltip('Toàn màn hình'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Khóa màn hình'));
    await t.pump();
    expect(find.byType(Slider), findsNothing);
    f.status('completed');
    await t.pump();
    await t.pump();
    expect(find.text('Phát ngay'), findsOneWidget);
    await t.tap(find.text('Hủy'));
    await t.pump();
    expect(find.text('Phát ngay'), findsNothing);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets(
    'autoplay switch disables countdown; cancel, play now and expiry',
    (t) async {
      final f = QueueFixture();
      await f.player.playVideo(clip('a'));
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
      await t.tap(find.byTooltip('Tắt tự động phát'));
      await t.pump();
      expect(f.scope.read(settingsProvider).autoplayEnabled, isFalse);
      f.status('completed');
      await t.pump();
      expect(find.text('Phát ngay'), findsNothing);
      await t.tap(find.byTooltip('Bật tự động phát'));
      await t.pump();
      for (final action in ['Hủy', 'Phát ngay', 'timer']) {
        await f.player.playVideo(clip('a'));
        f.status('completed');
        await t.pump();
        await t.pump();
        expect(find.text('Tiếp theo sau 5 giây'), findsOneWidget);
        await t.pump(const Duration(seconds: 4));
        expect(f.current, 'a');
        if (action != 'timer') await t.tap(find.text(action));
        await t.pump(const Duration(seconds: 2));
        expect(f.current, action == 'Hủy' ? 'a' : 'related');
      }
    },
  );
  testWidgets(
    'PlayerControlsOverlay renders play/pause, seekbar, and fullscreen button',
    (tester) async {
      bool playPauseTapped = false;
      bool fullscreenTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerControlsOverlay(
              isPlaying: true,
              isBuffering: false,
              position: const Duration(seconds: 45),
              duration: const Duration(minutes: 3),
              bufferPosition: const Duration(minutes: 1),
              isFullscreen: false,
              onPlayPause: () => playPauseTapped = true,
              onSeek: (_) {},
              onToggleFullscreen: () => fullscreenTapped = true,
              onNext: () {},
              onPrevious: () {},
              onOptionsTap: () {},
            ),
          ),
        ),
      );

      expect(find.byType(PlayerSeekBar), findsOneWidget);
      expect(find.byIcon(KtuberIcons.pause), findsOneWidget);
      expect(find.byIcon(KtuberIcons.fullscreen), findsOneWidget);

      await tester.tap(find.byIcon(KtuberIcons.pause));
      await tester.pump();
      expect(playPauseTapped, isTrue);

      await tester.tap(find.byIcon(KtuberIcons.fullscreen));
      expect(fullscreenTapped, isTrue);
    },
  );

  testWidgets('PlayerSeekBar calculates and formats duration times', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSeekBar(
            position: const Duration(minutes: 1, seconds: 20),
            duration: const Duration(minutes: 4, seconds: 0),
            bufferPosition: const Duration(minutes: 2, seconds: 0),
            onSeek: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('01:20'), findsOneWidget);
    expect(find.text('04:00'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets(
    'PlayerControlsOverlay shows replay icon on completion, fullscreen title, and quick actions',
    (tester) async {
      var liked = false;
      var qualityTapped = false;
      var chatToggled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 720,
              height: 360,
              child: PlayerControlsOverlay(
                isPlaying: false,
                isCompleted: true,
                isBuffering: false,
                isFullscreen: true,
                title: 'Video Demo Fullscreen',
                channelTitle: 'KTuber Official',
                selectedQuality: '1080p',
                position: const Duration(minutes: 3),
                duration: const Duration(minutes: 3),
                bufferPosition: const Duration(minutes: 3),
                onPlayPause: () {},
                onSeek: (_) {},
                onToggleFullscreen: () {},
                onLike: () => liked = true,
                likeCountLabel: '12 N',
                onSelectQuality: () => qualityTapped = true,
                onToggleLiveChat: () => chatToggled = true,
                isLive: true,
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(KtuberIcons.replay), findsOneWidget);
      expect(find.text('Video Demo Fullscreen'), findsOneWidget);
      expect(find.text('KTuber Official'), findsOneWidget);
      expect(find.text('12 N'), findsOneWidget);
      expect(find.text('1080p'), findsOneWidget);

      await tester.tap(find.text('12 N'));
      await tester.tap(find.text('1080p'));
      await tester.tap(find.byKey(const ValueKey('player_live_chat_toggle')));
      expect(liked, isTrue);
      expect(qualityTapped, isTrue);
      expect(chatToggled, isTrue);
    },
  );

  testWidgets(
    'horizontal swipe on video scrubs VOD with live HUD and commits on release',
    (tester) async {
      final seeks = <Duration>[];
      final hints = <Duration?>[];
      await tester.pumpWidget(
        _stage(width: 400, onSeek: seeks.add, onSeekPreview: hints.add),
      );

      final gesture = await tester.startGesture(const Offset(100, 110));
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(100, 0));
      await tester.pump();

      expect(find.byKey(const ValueKey('gesture_seek_hud')), findsOneWidget);
      expect(seeks, isEmpty);

      await gesture.up();
      await tester.pump();
      expect(find.byKey(const ValueKey('gesture_seek_hud')), findsNothing);
      expect(seeks, hasLength(1));
      expect(seeks.single, greaterThan(const Duration(seconds: 20)));
      expect(hints.whereType<Duration>().last, seeks.single);
      expect(hints.last, isNull);
      await tester.pump(const Duration(milliseconds: 400));
    },
  );

  testWidgets(
    'VOD fullscreen shows loop badge, quick speed chip, and horizontal swipe scrub',
    (tester) async {
      var loopToggled = false;
      var speedTapped = false;
      final seeks = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 720,
              height: 360,
              child: PlayerControlsOverlay(
                isPlaying: true,
                isBuffering: false,
                isFullscreen: true,
                isLooping: true,
                playbackRate: 1.5,
                position: const Duration(seconds: 60),
                duration: const Duration(minutes: 10),
                bufferPosition: const Duration(minutes: 2),
                onPlayPause: () {},
                onSeek: seeks.add,
                onToggleFullscreen: () {},
                onToggleLoop: () => loopToggled = true,
                onSelectSpeed: () => speedTapped = true,
                onSelectQuality: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('player_loop_badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('fullscreen_speed_chip')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player_loop_badge')));
      await tester.tap(find.byKey(const ValueKey('fullscreen_speed_chip')));
      expect(loopToggled, isTrue);
      expect(speedTapped, isTrue);

      final swipe = await tester.startGesture(const Offset(240, 180));
      await swipe.moveBy(const Offset(120, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('gesture_seek_hud')), findsOneWidget);
      await swipe.up();
      await tester.pump();
      expect(seeks, hasLength(1));
      expect(seeks.single, greaterThan(const Duration(seconds: 60)));
      await tester.pump(const Duration(milliseconds: 400));
    },
  );
}

Widget _stage({
  bool playing = true,
  bool fullscreen = false,
  ValueChanged<double>? onSpeed,
  bool loading = false,
  double width = 320,
  double scale = 1.3,
  ValueChanged<Duration>? onSeek,
  ValueChanged<Duration?>? onSeekPreview,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: PlayerControlsOverlay(
          isPlaying: playing,
          playbackRate: 1.25,
          onSpeed: onSpeed,
          isBuffering: loading,
          position: const Duration(seconds: 20),
          duration: const Duration(minutes: 4),
          bufferPosition: const Duration(seconds: 110),
          isFullscreen: fullscreen,
          onPlayPause: () {},
          onSeek: onSeek ?? (_) {},
          onSeekPreview: onSeekPreview,
          onToggleFullscreen: () {},
          onOptionsTap: () {},
          onCollapse: () {},
          onNext: () {},
          onPrevious: () {},
        ),
      ),
    ),
  ),
);

void _interactionTests() {
  for (final cancel in [false, true]) {
    testWidgets(
      'dismissing during a scrub ignores late pointer cancel=$cancel',
      (tester) async {
        final targets = <Duration>[];
        await tester.pumpWidget(_stage(width: 360, onSeek: targets.add));
        final pointer = await tester.startGesture(
          tester.getCenter(find.byType(Slider)),
        );
        await pointer.moveBy(const Offset(50, 0));
        await tester.pump();
        expect(find.byKey(const ValueKey('seek_preview')), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        if (cancel) {
          await pointer.cancel();
        } else {
          await pointer.up();
        }
        await tester.pump(const Duration(seconds: 4));
        expect(tester.takeException(), isNull);
        expect(targets, isEmpty);
      },
    );
  }

  testWidgets('three rapid taps accumulate; cancelled second tap never seeks', (
    tester,
  ) async {
    final targets = <Duration>[];
    await tester.pumpWidget(_stage(width: 400, onSeek: targets.add));
    const p = Offset(376, 110);
    await tester.tapAt(p);
    await tester.pump(const Duration(milliseconds: 60));
    final cancelled = await tester.startGesture(p);
    await cancelled.cancel();
    await tester.pump(const Duration(milliseconds: 400));
    expect(targets, isEmpty);
    for (var n = 0; n < 4; n++) {
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 65));
    }
    expect(targets.map((d) => d.inSeconds), [30, 40, 50]);
    expect(find.text('+30s'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 850));
    expect(find.text('+30s'), findsNothing);
  });

  testWidgets(
    '3.5 s hide timeout suspends for held scrub and restarts at release',
    (tester) async {
      final targets = <Duration>[];
      await tester.pumpWidget(_stage(width: 360, onSeek: targets.add));
      await tester.pump(const Duration(milliseconds: 3000));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.byIcon(KtuberIcons.pause).hitTestable(), findsOneWidget);
      expect(targets, isEmpty);
      await gesture.up();
      await tester.pump();
      expect(targets, hasLength(1));
      await tester.pump(const Duration(milliseconds: 3499));
      expect(find.byIcon(KtuberIcons.pause).hitTestable(), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.byIcon(KtuberIcons.pause).hitTestable(), findsNothing);
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pumpWidget(
        _stage(width: 360, playing: false, loading: true),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byIcon(KtuberIcons.fullscreen).hitTestable(),
        findsOneWidget,
      );
      await tester.pumpWidget(_stage(width: 360, playing: false));
      await tester.pump(const Duration(seconds: 5));
      expect(
        find.byIcon(KtuberIcons.play).hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'narrow portrait top, transport and seek controls never collide',
    (tester) async {
      for (final width in [320.0, 360.0]) {
        for (final scale in [1.0, 1.3, 1.6]) {
          await tester.pumpWidget(_stage(width: width, scale: scale));
          expect(tester.takeException(), isNull);
          final middle = tester.getCenter(find.byIcon(KtuberIcons.pause));
          expect(middle, tester.getCenter(find.byType(PlayerControlsOverlay)));
          final slider = tester.getRect(find.byType(Slider));
          expect(slider.height, greaterThanOrEqualTo(32));
          expect(slider.width, greaterThanOrEqualTo(width - 84));
          expect(
            tester.getRect(find.byIcon(KtuberIcons.settings)).bottom,
            lessThan(middle.dy - 24),
          );
          expect(slider.top, greaterThan(middle.dy + 24));
        }
      }
    },
  );
}
