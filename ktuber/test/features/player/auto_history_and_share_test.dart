import 'dart:async';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import '../../core/player/queue_fixture.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/download_option.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/library/providers/downloads_provider.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

void main() {
  const video = VideoItem(
    id: 'video123',
    title: 'Test video',
    author: 'Test channel',
    duration: '1:00',
    thumbnailUrl: '',
  );

  testWidgets(
    'pause saves progress; online and offline reopen pass resume position to Media3',
    (t) async {
      final f = QueueFixture();
      await f.player.playVideo(video);
      f.status('playing');
      f.progress(15000);
      await t.pump();
      expect(f.scope.read(historyProvider).items.single.positionMs, 15000);
      f.progress(17000);
      await t.pump();
      await f.player.pause();
      await t.pump();
      await f.player.playOfflineVideo(video: video, localPath: '/clip');
      expect(f.lastPlay['startPositionMs'], 17000);
      f.status('playing');
      f.progress(30000);
      await t.pump();
      await f.player.stop();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: f.scope,
          child: MaterialApp(
            home: Scaffold(
              body: VideoCard(video: video, onTap: () {}),
            ),
          ),
        ),
      );
      final bar = t.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, .5);
      expect(bar.color, KtuberPalette.light.actionBg);
      await f.player.playVideo(video);
      expect(f.lastPlay['startPositionMs'], 30000);
      await f.player.playVideo(video, startPositionMs: 0);
      expect(f.lastPlay['startPositionMs'], 0);
      final history = f.scope.read(historyProvider.notifier);
      for (final seconds in [5, 57]) {
        history.updateProgress(
          video.id,
          Duration(seconds: seconds),
          const Duration(minutes: 1),
        );
        expect(history.getResumePosition(video.id), Duration.zero);
      }
    },
  );

  test(
    'playVideo records the video in history after playback starts',
    () async {
      final fakeService = _FakePlayerService();
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(fakeService),
          innertubeClientProvider.overrideWithValue(_FakeInnertubeClient()),
        ],
      );
      addTearDown(container.dispose);

      await container.read(playerProvider.notifier).playVideo(video);

      expect(container.read(historyProvider).items, hasLength(1));
      expect(container.read(historyProvider).items.single.video.id, video.id);
    },
  );

  for (final outcome in ['accepted', 'storage failure', 'unmounted']) {
    testWidgets('Watch download waits for registration: $outcome', (
      tester,
    ) async {
      const nativePlayer = MethodChannel(AndroidMedia3Backend.methodChannelName);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(nativePlayer, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(nativePlayer, null));
      final downloads = _PendingDownload();
      final client = _FakeInnertubeClient();
      addTearDown(client.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWith((ref) => _MockPlayerNotifier(video)),
            innertubeClientProvider.overrideWithValue(client),
            downloadsProvider.overrideWith((ref) => downloads),
            downloaderServiceProvider.overrideWithValue(_NoDuplicateDownloader()),
          ],
          child: const MaterialApp(
            home: Scaffold(body: VideoPlayerView(onCollapse: _noop)),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Tải xuống'));
      await tester.tap(find.text('Tải xuống'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('360p MP4 (Video + Audio)'));
      await tester.pumpAndSettle();
      expect(downloads.started, isTrue);
      final success = find.text('Bắt đầu tải Test video (360p)');
      final early = success.evaluate().length;
      if (outcome == 'unmounted') {
        await tester.pumpWidget(const SizedBox.shrink());
      }
      if (outcome == 'accepted') {
        downloads.result.complete();
      } else {
        downloads.result.completeError(
          const FileSystemException('registry write failed'),
        );
      }
      await tester.pumpAndSettle();
      expect(early, 0);
      expect(success, outcome == 'accepted' ? findsOneWidget : findsNothing);
      expect(
        find.text('Không thể bắt đầu tải xuống. Vui lòng thử lại.'),
        outcome == 'storage failure' ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Share copies the video URL and shows a confirmation', (
    tester,
  ) async {
    String? copiedText;
    const channel = SystemChannels.platform;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => _MockPlayerNotifier(video)),
          subscriptionsProvider.overrideWith(
            (ref) => _MockSubscriptionsNotifier(),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: VideoPlayerView(onCollapse: _noop)),
        ),
      ),
    );

    await tester.tap(find.text('Chia sẻ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chia sẻ liên kết'));
    await tester.pumpAndSettle();

    expect(copiedText, 'https://youtu.be/${video.id}');
    expect(find.text('Đã sao chép liên kết video'), findsOneWidget);
  });
}

void _noop() {}

class _FakePlayerService extends KtuberPlayerService {
  final _controller = StreamController<KtuberPlayerState>.broadcast();
  KtuberPlayerState _state = const KtuberPlayerState(
    status: PlaybackStatus.idle,
  );

  @override
  Stream<KtuberPlayerState> get stateStream => _controller.stream;

  @override
  KtuberPlayerState get state => _state;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> pauseShorts() async {}

  @override
  Future<void> playVideoById(
    VideoItem video, {
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    bool autoPlay = true,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
    String? role,
  }) async {
    _state = KtuberPlayerState(
      status: PlaybackStatus.playing,
      currentVideo: video,
      isFirstFrameRendered: true,
    );
    _controller.add(_state);
  }

  @override
  Future<void> playStream(
    VideoItem video,
    StreamManifest manifest, {
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    String? localUri,
    String? role,
  }) async {
    _state = KtuberPlayerState(
      status: PlaybackStatus.playing,
      currentVideo: video,
    );
    _controller.add(_state);
  }

  @override
  Future<bool> pause() async {
    _state = _state.copyWith(status: PlaybackStatus.paused);
    _controller.add(_state);
    return true;
  }

  @override
  Future<bool> resume() async {
    _state = _state.copyWith(status: PlaybackStatus.playing);
    _controller.add(_state);
    return true;
  }

  @override
  Future<bool> stop() async {
    _state = KtuberPlayerState(
      status: PlaybackStatus.idle,
      textureId: _state.textureId,
    );
    _controller.add(_state);
    return true;
  }

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

class _FakeInnertubeClient extends InnertubeClient {
  @override
  Future<StreamManifest> getPlayerManifest(
    String videoId, {
    bool forceRefresh = false,
  }) async => const StreamManifest(
    videoId: 'video123',
    videoStreams: [],
    audioStreams: [],
    progressiveStreams: [
      StreamFormat(
        itag: 18,
        url: 'https://test.invalid/clip',
        mimeType: 'video/mp4',
        qualityLabel: '360p',
      ),
    ],
  );

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async =>
      const WatchNextResponse(
        videoId: 'video123',
        title: 'Test video',
        description: '',
        channelId: 'channel',
        channelTitle: 'Test channel',
      );
}

class _MockPlayerNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _MockPlayerNotifier(VideoItem video)
    : super(
        KtuberPlayerState(status: PlaybackStatus.playing, currentVideo: video),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSubscriptionsNotifier extends StateNotifier<SubscriptionsState>
    implements SubscriptionsNotifier {
  _MockSubscriptionsNotifier()
    : super(const SubscriptionsState(channels: [], isAuthenticated: false));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingDownload extends StateNotifier<DownloadsState>
    implements DownloadsNotifier {
  _PendingDownload() : super(const DownloadsState());
  final result = Completer<void>();
  bool started = false;

  @override
  Future<void> startDownload({
    required VideoItem video,
    required StreamFormat format,
    required bool isAudioOnly,
    StreamFormat? adaptiveAudio,
    String? replaceId,
  }) {
    started = true;
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoDuplicateDownloader extends Fake implements KtuberDownloaderService {
  @override
  Future<DownloadTask?> findCompletedDuplicate({
    required String videoId,
    required DownloadOption option,
  }) async => null;
}
