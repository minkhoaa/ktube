import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class _Player extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _Player()
    : super(
        const KtuberPlayerState(
          currentVideo: VideoItem(
            id: 'watch',
            title: 'Phim',
            author: 'Kênh',
            duration: '02:56',
            thumbnailUrl: '',
          ),
          status: PlaybackStatus.paused,
          position: Duration(seconds: 30),
          duration: Duration(seconds: 176),
          textureId: 21,
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _pip = StateProvider<bool>((ref) => false);
Future<ProviderContainer> _shell(WidgetTester t) async {
  t.view.physicalSize = const Size(320, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        playerProvider.overrideWith((_) => _Player()),
        isInPipModeProvider.overrideWith((ref) => ref.watch(_pip)),
      ],
      child: MaterialApp(
        home: PersistentShell(
          tabs: [
            for (int i = 0; i < 3; i++)
              Align(
                alignment: Alignment.topLeft,
                child: TextButton(onPressed: () {}, child: Text('tab-body-$i')),
              ),
          ],
        ),
      ),
    ),
  );
  await t.pump();
  return ProviderScope.containerOf(
    t.element(find.byType(PersistentShell)),
    listen: false,
  );
}

Future<BuildContext?> _tab(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.tab);
  await t.pump(const Duration(milliseconds: 100));
  return FocusManager.instance.primaryFocus?.context;
}

void main() {
  testWidgets(
    'Watch follows a drag, snaps back or minimizes with one texture',
    (t) async {
      final state = await _shell(t);
      final surface = find.byType(PlayerControlsOverlay);
      final texture = find.byType(Texture, skipOffstage: false);
      await t.tap(find.byType(MiniplayerView));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(texture, findsOneWidget);
      expect(t.getTopLeft(surface).dy, greaterThan(0));
      await t.pumpAndSettle();

      final finger = await t.startGesture(t.getCenter(surface));
      await finger.moveBy(const Offset(0, 60));
      await t.pump();
      expect(t.getTopLeft(surface).dy, closeTo(60, 1));
      expect(texture, findsOneWidget);
      await finger.up();
      await t.pumpAndSettle();
      expect(t.getTopLeft(surface).dy, 0);
      expect(state.read(playerExpandedProvider), isTrue);

      await t.drag(surface, const Offset(0, 140));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(texture, findsOneWidget);
      expect(
        find.descendant(of: find.byType(VideoPlayerView), matching: texture),
        findsOneWidget,
      );
      await t.pumpAndSettle();
      expect(state.read(playerExpandedProvider), isFalse);
      expect(
        find.descendant(of: find.byType(MiniplayerView), matching: texture),
        findsOneWidget,
      );
      expect(texture, findsOneWidget);
    },
  );
  testWidgets('tab traversal skips the offstage player and inactive tabs', (
    t,
  ) async {
    final state = await _shell(t);
    await t.tap(find.text('Shorts'));
    await t.pumpAndSettle();
    expect(state.read(activeTabIndexProvider), 1);
    expect(find.byType(MiniplayerView), findsOneWidget);
    expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
    var active = false;
    for (int i = 0; i < 12; i++) {
      final c = await _tab(t);
      expect(c?.findAncestorWidgetOfExactType<VideoPlayerView>(), isNull);
      final tab = c?.findAncestorWidgetOfExactType<TextButton>()?.child;
      if (tab is Text) {
        expect(tab.data, 'tab-body-1');
        active = true;
      }
    }
    expect(active, isTrue);
  });
  testWidgets(
    'expanded player keeps background actions out of semantics and focus until collapse',
    (t) async {
      final state = await _shell(t);
      expect(find.semantics.byLabel('tab-body-0'), findsOne);
      await t.tap(find.byType(MiniplayerView));
      await t.pumpAndSettle();
      expect(state.read(playerExpandedProvider), isTrue);
      expect(find.semantics.byLabel('tab-body-0'), findsNothing);
      expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
      var playerFocusable = false;
      for (int i = 0; i < 20; i++) {
        final c = await _tab(t);
        final button = c?.findAncestorWidgetOfExactType<TextButton>()?.child;
        expect(button is Text && button.data == 'tab-body-0', isFalse);
        if (c?.findAncestorWidgetOfExactType<VideoPlayerView>() != null) {
          playerFocusable = true;
        }
      }
      expect(playerFocusable, isTrue);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(state.read(playerExpandedProvider), isFalse);
      expect(find.semantics.byLabel('tab-body-0'), findsOne);
      expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
    },
  );
  testWidgets(
    'PiP hides tab focus and restores the miniplayer without cloning a Texture',
    (t) async {
      final state = await _shell(t);
      state.read(_pip.notifier).state = true;
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('pip_full_bleed_surface')),
        findsOneWidget,
      );
      expect(find.semantics.byLabel('tab-body-0'), findsNothing);
      expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
      for (int i = 0; i < 3; i++) {
        expect(
          (await _tab(t))?.findAncestorWidgetOfExactType<TextButton>(),
          isNull,
        );
      }
      state.read(_pip.notifier).state = false;
      await t.pumpAndSettle();
      expect(find.semantics.byLabel('tab-body-0'), findsOne);
      expect(find.byType(MiniplayerView), findsOneWidget);
      expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
    },
  );
  testWidgets(
    'a faded player cannot activate hidden controls via Tab and Enter',
    (t) async {
      int actions = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 200,
                  child: PlayerControlsOverlay(
                    isPlaying: true,
                    isBuffering: false,
                    position: Duration.zero,
                    duration: const Duration(minutes: 2),
                    bufferPosition: Duration.zero,
                    isFullscreen: false,
                    onPlayPause: () => actions++,
                    onSeek: (_) => actions++,
                    onToggleFullscreen: () => actions++,
                    onCollapse: () => actions++,
                    onOptionsTap: () => actions++,
                  ),
                ),
                TextButton(onPressed: () {}, child: const Text('Other')),
              ],
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 3550));
      await t.pump(const Duration(milliseconds: 190));
      final scrim = find.byKey(const ValueKey('player_scrim'));
      expect(t.widget<AnimatedOpacity>(scrim).opacity, 0);
      await _tab(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(actions, 0);
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      t.semantics.tap(find.semantics.byLabel('Hiện điều khiển'));
      await t.pumpAndSettle();
      expect(t.widget<AnimatedOpacity>(scrim).opacity, 1);
      t.semantics.tap(find.semantics.byLabel('Ẩn điều khiển'));
      await t.pumpAndSettle();
      expect(t.widget<AnimatedOpacity>(scrim).opacity, 0);
      expect(actions, 0);
      await t.tapAt(const Offset(24, 100));
      await t.pump(const Duration(milliseconds: 350));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.widget<AnimatedOpacity>(scrim).opacity, 1);
      await t.tap(find.byTooltip('Tạm dừng'));
      await t.pump();
      expect(actions, 1);
    },
  );
}
