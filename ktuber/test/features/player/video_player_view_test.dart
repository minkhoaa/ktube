import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/core/innertube/models/live_chat_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/live_chat_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';

const _track = CaptionTrack(
  languageCode: 'vi',
  name: 'Tiếng Việt',
  url: 'test',
  isDefault: true,
);
const _clip = VideoItem(
  id: 'one',
  title: 'Phim',
  author: 'Kênh',
  duration: '09:00',
  thumbnailUrl: '',
);

const _nextClip = VideoItem(
  id: 'two',
  title: 'Phim 2',
  author: 'Kênh',
  duration: '09:00',
  thumbnailUrl: '',
);

class _Comments implements InnertubeClient {
  final requests = <String>[];
  final pages = <String, Completer<List<CommentThread>>>{};

  @override
  Future<List<CommentThread>> fetchComments(String token) {
    requests.add(token);
    return (pages[token] = Completer<List<CommentThread>>()).future;
  }

  void finish(String token) => pages[token]!.complete([
    CommentThread(
      commentId: token,
      authorName: 'Author $token',
      text: 'Comment $token',
      publishedTimeText: '',
    ),
  ]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _Player()
    : super(
        const KtuberPlayerState(
          status: PlaybackStatus.playing,
          currentVideo: _clip,
          textureId: 8,
          isFirstFrameRendered: true,
          duration: Duration(minutes: 9),
          videoWidth: 1920,
          videoHeight: 1080,
          captionTracks: [
            CaptionTrack(languageCode: 'en', name: 'English', url: 'test-en'),
            _track,
          ],
        ),
      );
  int retries = 0;
  final seeks = <Duration>[];

  void showVideo(VideoItem video, {bool ready = true}) {
    state = state.copyWith(
      currentVideo: video,
      status: ready ? PlaybackStatus.playing : PlaybackStatus.loading,
      isFirstFrameRendered: ready,
      watchNextData: WatchNextResponse(
        videoId: video.id,
        title: video.title,
        description: '',
        channelTitle: video.author,
        channelId: '',
        commentContinuationToken: video.id,
        relatedVideos: video == _clip ? const [_nextClip] : const [],
      ),
    );
  }

  @override
  Future<void> skipNext() => playVideo(_nextClip);

  @override
  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) async {
    showVideo(video, ready: false);
  }

  @override
  Future<void> seek(Duration pos) async {
    seeks.add(pos);
    state = state.copyWith(position: pos);
  }

  void moveTo(int seconds) =>
      state = state.copyWith(position: Duration(seconds: seconds));

  void tick() => state = state.copyWith(position: const Duration(seconds: 1));
  void fail() => state = state.copyWith(
    status: PlaybackStatus.error,
    errorMessage: 'Mất kết nối',
  );
  @override
  Future<void> retryCurrentVideo() async {
    retries++;
  }

  @override
  Future<void> selectCaptionTrack(CaptionTrack? track) async {
    state = state.copyWith(
      clearSelectedCaptionTrack: track == null,
      selectedCaptionTrack: track,
      captionLines: track == null
          ? const []
          : [
              CaptionLine(
                start: Duration.zero,
                duration: const Duration(seconds: 50),
                text: track.name,
              ),
            ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Pip implements PipController {
  (int, int)? dims;
  @override
  bool get isInPipMode => false;
  @override
  Stream<bool> get pipModeStream => const Stream.empty();
  @override
  Future<bool> enterPipMode({
    int aspectRatioWidth = 16,
    int aspectRatioHeight = 9,
  }) async {
    dims = (aspectRatioWidth, aspectRatioHeight);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _watch(
  WidgetTester tester,
  _Player player, {
  _Comments? client,
  VoidCallback? onCollapse,
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => player),
        if (client != null) innertubeClientProvider.overrideWithValue(client),
        pipControllerProvider.overrideWithValue(_Pip()),
      ],
      child: MaterialApp(
        home: Scaffold(body: VideoPlayerView(onCollapse: onCollapse ?? () {})),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('Like survives Watch recreation and excludes Dislike', (t) async {
    final scope = ProviderContainer(
      overrides: [playerProvider.overrideWith((_) => _Player())],
    );
    addTearDown(scope.dispose);
    Future<void> mount() async {
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(
            home: Scaffold(
              body: VideoPlayerView(key: UniqueKey(), onCollapse: () {}),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    bool liked() => scope
        .read(userPlaylistsProvider)
        .firstWhere((p) => p.id == 'liked_videos')
        .videoIds
        .contains(_clip.id);
    await mount();
    await t.tap(find.byIcon(Icons.thumb_up_outlined));
    await t.pumpAndSettle();
    expect(liked(), isTrue);
    await mount();
    expect(find.byIcon(Icons.thumb_up_rounded), findsOneWidget);
    await t.tap(find.byIcon(Icons.thumb_down_outlined));
    await t.pumpAndSettle();
    expect(liked(), isFalse);
    expect(find.byIcon(Icons.thumb_down), findsOneWidget);
    await t.tap(find.byIcon(Icons.thumb_up_outlined));
    await t.pumpAndSettle();
    expect(liked(), isTrue);
    expect(find.byIcon(Icons.thumb_down), findsNothing);
  });

  testWidgets('only a non-fullscreen video accepts a short downward fling', (
    tester,
  ) async {
    var collapses = 0;
    await _watch(tester, _Player(), onCollapse: () => collapses++);
    final video = find.byType(PlayerControlsOverlay);
    await tester.fling(video, const Offset(0, 70), 1200);
    await tester.pumpAndSettle();
    expect(collapses, 1);
    await tester.tap(find.byIcon(Icons.fullscreen_rounded));
    await tester.pumpAndSettle();
    await tester.drag(video, const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(collapses, 1);
  });
  testWidgets(
    'Watch reuses pending comments only for the same video and ignores late A after B',
    (tester) async {
      final client = _Comments();
      final player = _Player()..showVideo(_clip);
      await _watch(tester, player, client: client);

      Future<void> open() async {
        await tester.tap(find.text('Bình luận'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      Future<void> close() async {
        await tester.tap(find.byTooltip('Đóng bình luận'));
        await tester.pumpAndSettle();
      }

      await open();
      await close();
      await open();
      expect(client.requests, ['one']);
      await close();
      await tester.tap(find.byTooltip('Video tiếp theo'));
      await tester.pump();
      player.showVideo(_nextClip);
      await tester.pumpAndSettle();
      await open();
      expect(client.requests, ['one', 'two']);
      final sheet = find.byType(CommentsBottomSheet);
      expect(tester.widget<CommentsBottomSheet>(sheet).isLoading, isTrue);
      client.finish('two');
      await tester.pumpAndSettle();
      expect(find.text('Author two'), findsOneWidget);
      client.finish('one');
      await tester.pumpAndSettle();
      expect(find.text('Author two'), findsOneWidget);
      expect(find.text('Author one'), findsNothing);
      await close();
      expect(find.text('Comment two'), findsOneWidget);
    },
  );

  testWidgets(
    'Watch covers a reused texture immediately then fades only on the new first frame',
    (tester) async {
      final player = _Player()..showVideo(_clip);
      await _watch(tester, player);
      double opacity() => tester
          .widget<FadeTransition>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('video_poster_overlay')),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      final texture = tester.element(find.byType(Texture));
      expect(opacity(), 0);
      await tester.tap(find.byTooltip('Video tiếp theo'));
      await tester.pump();
      expect(tester.element(find.byType(Texture)), same(texture));
      final initial = opacity();
      await tester.pump(const Duration(milliseconds: 50));
      expect([initial, opacity()], [1, 1]);
      player.showVideo(_nextClip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(opacity(), closeTo(.5, .01));
      await tester.pump(const Duration(milliseconds: 50));
      expect(opacity(), 0);
    },
  );

  testWidgets(
    'Watch uses the selected double-tap interval for both directions, bursts and edge clamping',
    (tester) async {
      final player = _Player()..moveTo(480);
      await _watch(tester, player);
      Future<void> choose(int seconds) async {
        final nav = Navigator.of(tester.element(find.byType(VideoPlayerView)));
        unawaited(
          nav.push(
            MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tua khi chạm đúp'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('$seconds giây'));
        await tester.pumpAndSettle();
        expect(find.text('$seconds giây'), findsOneWidget);
        nav.pop();
        await tester.pumpAndSettle();
      }

      Future<void> taps(double x, int count) async {
        for (var i = 0; i < count; i++) {
          await tester.tapAt(Offset(x, 110));
          await tester.pump(const Duration(milliseconds: 65));
        }
      }

      await choose(30);
      await taps(376, 2);
      expect(player.seeks.last.inSeconds, 510);
      expect(find.text('+30s'), findsOneWidget);
      await taps(376, 1);
      expect(player.seeks.last.inSeconds, 540);
      expect(find.text('+60s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 800));
      player.moveTo(525);
      await tester.pump();
      await taps(376, 2);
      expect(player.seeks.last.inSeconds, 540);
      expect(find.text('+15s'), findsOneWidget);
      await taps(376, 1);
      expect(find.text('+15s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 800));
      await choose(5);
      await taps(24, 2);
      expect(player.seeks.last.inSeconds, 535);
      expect(find.text('-5s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 800));
      player.moveTo(2);
      await tester.pump();
      await taps(24, 2);
      expect(player.seeks.last, Duration.zero);
      expect(find.text('-2s'), findsOneWidget);
    },
  );

  testWidgets(
    'watch player wires native PiP, default CC, isolated ticks and error retry',
    (tester) async {
      final player = _Player();
      final pip = _Pip();
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWith((ref) => player),
            pipControllerProvider.overrideWithValue(pip),
          ],
          child: MaterialApp(
            home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
          ),
        ),
      );
      await tester.pump();
      final cc = find.byIcon(Icons.closed_caption_outlined);
      await tester.tap(cc);
      await tester.pump();
      expect(find.byKey(const ValueKey('cc_enabled')), findsOneWidget);
      expect(find.text('Tiếng Việt'), findsOneWidget);
      final upper = tester.getRect(find.text('Tiếng Việt'));
      final bar = tester.getRect(find.byType(Slider));
      expect(upper.bottom, lessThan(bar.top));
      final overlay = tester.widget<PlayerControlsOverlay>(
        find.byType(PlayerControlsOverlay),
      );
      player.tick();
      await tester.pump();
      expect(
        tester.widget<PlayerControlsOverlay>(
          find.byType(PlayerControlsOverlay),
        ),
        same(overlay),
      );
      await tester.pump(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.getRect(find.text('Tiếng Việt')).bottom,
        greaterThan(upper.bottom + 40),
      );
      await tester.tapAt(const Offset(16, 90));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(cc);
      await tester.pump();
      expect(find.byKey(const ValueKey('cc_enabled')), findsNothing);
      expect(find.text('Tiếng Việt'), findsNothing);
      await tester.tap(find.byIcon(Icons.picture_in_picture_alt_rounded));
      await tester.pump();
      expect(pip.dims, (1920, 1080));
      player.fail();
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.ensureVisible(find.text('Thử lại'));
      await tester.tap(find.text('Thử lại'));
      expect(player.retries, 1);
      expect(find.byType(Texture, skipOffstage: false), findsOneWidget);
    },
  );

  testWidgets(
    '320dp live chat handles long moderator, buyer and channel labels at 1.3x',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: SizedBox(
                width: 320,
                child: LiveChatOverlay(
                  onClose: () {},
                  messages: [
                    LiveChatItem(
                      id: '1',
                      authorName: 'Kênh rất dài ' * 7,
                      messageText: 'Chào bạn!',
                      isModerator: true,
                    ),
                    LiveChatItem(
                      id: '2',
                      authorName: 'Tên dài ' * 7,
                      messageText: 'Cảm ơn',
                      superChatAmount: '1000000 đ',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(IconButton)).shortestSide,
        greaterThanOrEqualTo(44),
      );
    },
  );
}
