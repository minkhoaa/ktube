import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/player/queue_fixture.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/core/innertube/endpoints/comments_endpoint.dart';
import 'package:ktuber/core/innertube/models/live_chat_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/live_chat_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';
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
  var manifestRequests = 0;
  @override
  Future<StreamManifest> getPlayerManifest(String videoId) async {
    manifestRequests++;
    throw StateError('Unexpected manifest extraction');
  }
  @override
  Future<LiveChatResponse> fetchLiveChat(String continuationToken) async {
    requests.add(continuationToken);
    return const LiveChatResponse(messages: [], continuationToken: 'more');
  }

  final pages = <String, Completer<List<CommentThread>>>{};

  @override
  Future<CommentsPageResult> fetchComments(String token) {
    requests.add(token);
    return (pages[token] = Completer<List<CommentThread>>()).future.then((rows) => CommentsPageResult(threads: rows));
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
  void setOffline({bool audioOnly = false}) {
    state = state.copyWith(isOffline: true, isAudioOnlyMode: audioOnly);
  }

  void setTelemetry(Map<String, dynamic> telemetry) {
    state = state.copyWith(lastTelemetry: telemetry);
  }

  void setBufferingAfterFrame(Duration position) {
    state = state.copyWith(
      status: PlaybackStatus.loading,
      isFirstFrameRendered: true,
      position: position,
    );
  }

  int retries = 0;
  final seeks = <Duration>[];

  void showVideo(
    VideoItem video, {
    bool ready = true,
    String? chat,
    String description = '',
  }) {
    state = state.copyWith(
      currentVideo: video,
      status: ready ? PlaybackStatus.playing : PlaybackStatus.loading,
      isFirstFrameRendered: ready,
      watchNextData: WatchNextResponse(
        videoId: video.id,
        title: video.title,
        description: description,
        liveChatContinuation: chat,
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

  void tick([int ms = 1000]) => state = state.copyWith(
    position: Duration(milliseconds: ms),
    bufferPosition: Duration(milliseconds: ms + 1000),
  );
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
  testWidgets('Stats for Nerds shows P0-A timings, clients and standby mode', (
    tester,
  ) async {
    final player = _Player()..setTelemetry({
      'ttffMs': 202,
      'visitorDataWaitMs': 23,
      'decoderInitDurationMs': 45,
      'attemptedClients': ['IOS', 'ANDROID_VR'],
      'preDecodedHit': true,
      'standbyBufferingHit': true,
      'retryCount': 2,
      'recovered403': true,
    });
    await _watch(tester, player);
    await tester.tap(find.byTooltip('Cài đặt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thống kê tốc độ (TTFF)'));
    await tester.pumpAndSettle();
    for (final text in [
      '202 ms',
      'Chờ Visitor Data',
      '23 ms',
      'Khởi tạo bộ giải mã',
      '45 ms',
      'Các client đã thử',
      'IOS, ANDROID_VR',
      'Standby Hit',
      'Pre-decoded',
      'Số lần thử lại',
      '2',
      'Khôi phục lỗi 403',
      'Có',
    ]) {
      expect(find.text(text), findsOneWidget);
    }

    player.setTelemetry({
      'visitorDataWaitMs': 0,
      'retryCount': 0,
      'recovered403': false,
      'standbyBufferingHit': true,
    });
    await tester.pump();
    expect(find.text('Standby Buffering'), findsOneWidget);
    expect(find.text('Pre-decoded'), findsNothing);
    expect(find.text('Chờ Visitor Data'), findsNothing);
    expect(find.text('Số lần thử lại'), findsNothing);
    expect(find.text('Khôi phục lỗi 403'), findsNothing);
  });

  testWidgets('offline Watch hides online sections even with stale Watch data', (tester) async {
    final player = _Player()..showVideo(_clip, chat: 'stale')..setOffline();
    await _watch(tester, player);
    expect(find.text('Đang phát ngoại tuyến'), findsOneWidget);
    for (final text in ['Đăng ký', 'Tải xuống', 'Bình luận', 'Trò chuyện trực tiếp',
        'Video đề xuất tiếp theo']) {
      expect(find.text(text), findsNothing);
    }
    expect(find.text('Phát nền'), findsOneWidget);
    expect(find.text('Hẹn giờ'), findsOneWidget);
    expect(find.byType(PlayerControlsOverlay), findsOneWidget);
  });

  testWidgets('download sheet uses native cached formats without Dart extraction', (tester) async {
    final client = _Comments();
    final calls = <MethodCall>[];
    const channel = MethodChannel(AndroidMedia3Backend.methodChannelName);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'getCachedManifestFormats') return null;
      return {
        'videoId': _clip.id,
        'approxDurationMs': 1000,
        'videoStreams': [
          {'itag': 137, 'url': 'https://media.invalid/video', 'mimeType': 'video/mp4',
           'codecs': 'avc1.640028', 'height': 1080, 'contentLength': 4194304},
        ],
        'audioStreams': [
          {'itag': 140, 'url': 'https://media.invalid/audio',
           'mimeType': 'audio/mp4', 'codecs': 'mp4a.40.2', 'contentLength': 524288},
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _watch(tester, _Player(), client: client);
    await tester.ensureVisible(find.text('Tải xuống'));
    await tester.tap(find.text('Tải xuống'));
    await tester.pumpAndSettle();
    expect(find.text('1080p MP4 (Video + Audio)'), findsOneWidget);
    expect(find.textContaining('≈ 4.5 MB'), findsOneWidget);
    expect(client.manifestRequests, 0);
    expect(calls.single.arguments, {'videoId': _clip.id});
  });

  testWidgets(
    'description timestamps seek Watch and timestamp sharing uses the native chooser',
    (t) async {
      final player = _Player()
        ..showVideo(_clip, description: '1:23 Intro #music');
      await _watch(t, player);
      await t.tap(find.text('...thêm'));
      await t.pumpAndSettle();
      await t.tapAt(
        t.getTopLeft(find.text('1:23 Intro #music')) + const Offset(10, 10),
      );
      await t.pumpAndSettle();
      expect(player.seeks, [const Duration(seconds: 83)]);
      MethodCall? share;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.ktuber/system_player'),
        (call) async {
          if (call.method == 'shareText') share = call;
          return true;
        },
      );
      await t.tap(find.text('Chia sẻ'));
      await t.pumpAndSettle();
      await t.tap(find.text('Chia sẻ từ 1:23'));
      await t.pumpAndSettle();
      expect(share?.arguments['text'], 'https://youtu.be/one?t=83');
    },
  );

  testWidgets(
    'description links dispatch HTTP URLs and hashtag searches separately',
    (t) async {
      final player = _Player()
        ..showVideo(
          _clip,
          description: 'https://example.org/foo?t=1:23\n#âmNhạc',
        );
      await _watch(t, player);
      final links = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.ktuber/system_player'),
        (call) async {
          if (call.method == 'openUrl') links.add(call.arguments as String);
          return true;
        },
      );
      await t.tap(find.text('...thêm'));
      await t.pumpAndSettle();
      final description = t.getRect(
        find.text('https://example.org/foo?t=1:23\n#âmNhạc'),
      );
      await t.tapAt(description.topLeft + const Offset(12, 10));
      await t.pump();
      expect(links, ['https://example.org/foo?t=1:23']);
      await t.tapAt(description.bottomLeft + const Offset(12, -10));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '#âmNhạc',
      );
      expect(player.seeks, isEmpty);
    },
  );

  testWidgets(
    'chat mounts only on demand, advances continuation and stops on close',
    (t) async {
      final client = _Comments();
      await _watch(
        t,
        _Player()..showVideo(_clip, chat: 'first'),
        client: client,
      );
      expect(client.requests, isEmpty);
      await t.tap(find.text('Trò chuyện trực tiếp'));
      await t.pumpAndSettle();
      expect(find.byType(LiveChatOverlay), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(client.requests, ['first', 'more']);
      await t.tap(find.byTooltip('Đóng trò chuyện'));
      await t.pump();
      await t.pump(const Duration(seconds: 10));
      expect(client.requests, hasLength(2));
    },
  );

  testWidgets('fullscreen zoom switches texture fit and resets on exit', (
    t,
  ) async {
    await _watch(t, _Player());
    await t.tap(find.byTooltip('Toàn màn hình'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Thu phóng lấp đầy'));
    await t.pump();
    BoxFit fit() => t
        .widget<FittedBox>(
          find.ancestor(
            of: find.byType(Texture),
            matching: find.byType(FittedBox),
          ),
        )
        .fit;
    expect(fit(), BoxFit.cover);
    expect(find.text('Thu phóng lấp đầy'), findsOneWidget);
    await t.tap(find.byTooltip('Thoát toàn màn hình'));
    await t.pumpAndSettle();
    expect(fit(), BoxFit.contain);
  });

  testWidgets(
    'end of video pauses instead of advancing the queue; countdown follows the deadline',
    (t) async {
      final f = QueueFixture();
      await f.player.playPlaylist([clip('a'), clip('b')]);
      f.status('playing');
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: f.scope,
          child: MaterialApp(
            home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Cài đặt'));
      await t.pumpAndSettle();
      await t.tap(find.text('Hẹn giờ tắt nhạc'));
      await t.pumpAndSettle();
      f.player.setSleepTimer(const Duration(minutes: 15));
      await t.pump();
      await t.pump(const Duration(seconds: 28));
      expect(find.text('Còn 14:32'), findsOneWidget);
      await t.tap(find.text('Hết video hiện tại'));
      await t.pumpAndSettle();
      f.status('completed');
      await t.pump();
      await t.pump(const Duration(seconds: 6));
      expect(f.current, 'a');
      expect(f.scope.read(playerProvider).status, PlaybackStatus.paused);
      expect(f.scope.read(sleepTimerProvider), isNull);
      expect(f.scope.read(autoplayCountdownProvider), isNull);
    },
  );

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
    'Watch reveals the first frame immediately and shows mid-playback buffering',
    (tester) async {
      const next = VideoItem(
        id: 'poster', title: 'Poster', author: '', duration: '1:00',
        thumbnailUrl: 'https://example.invalid/poster.jpg',
      );
      final player = _Player()..showVideo(_clip);
      await _watch(tester, player);
      final poster = find.byKey(const ValueKey('video_poster_overlay'));
      final image = find.descendant(of: poster, matching: find.byType(CachedNetworkImage));
      final spinner = find.descendant(
        of: find.byType(PlayerControlsOverlay),
        matching: find.byType(CircularProgressIndicator),
      );
      final texture = tester.element(find.byType(Texture));
      expect(poster, findsNothing);
      player.showVideo(next, ready: false);
      await tester.pump();
      expect(image, findsOneWidget);
      expect(spinner, findsOneWidget);
      expect(tester.widget<CachedNetworkImage>(image).memCacheWidth, 400);
      expect(tester.element(find.byType(Texture)), same(texture));
      player.setBufferingAfterFrame(Duration.zero);
      await tester.pump();
      expect(poster, findsNothing);
      expect(image, findsNothing);
      expect(spinner, findsNothing);
      player.setBufferingAfterFrame(const Duration(seconds: 2));
      await tester.pump();
      expect(poster, findsNothing);
      expect(spinner, findsOneWidget);
      player.showVideo(_clip, ready: false);
      await tester.pump();
      expect(poster, findsOneWidget);
      player.showVideo(next);
      player.setOffline(audioOnly: true);
      await tester.pump();
      expect(find.byKey(const ValueKey('audio_player_artwork')), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsWidgets);
    },
  );

  testWidgets('Watch seek bar unsubscribes when fully faded and resumes on tap', (tester) async {
    final player = _Player();
    await _watch(tester, player);
    final seekBar = find.byType(PlayerSeekBar, skipOffstage: false);
    expect(seekBar, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 3500));
    await tester.pump(const Duration(milliseconds: 90));
    expect(seekBar, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pump();
    for (var i = 1; i <= 4; i++) {
      player.tick(i * 250);
      await tester.pump(const Duration(milliseconds: 250));
      expect(seekBar, findsNothing);
    }
    await tester.tapAt(const Offset(16, 90));
    await tester.pump(const Duration(milliseconds: 350));
    final bar = tester.widget<PlayerSeekBar>(seekBar);
    expect(bar.position, const Duration(seconds: 1));
    expect(bar.bufferPosition, const Duration(seconds: 2));
  });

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
