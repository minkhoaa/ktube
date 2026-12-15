import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/download_option.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';
import 'package:ktuber/features/player/presentation/widgets/download_quality_dialog.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class MockDownloadsStore implements DownloadsStore {
  final List<DownloadTask> _list;
  MockDownloadsStore(this._list);

  @override
  Future<List<DownloadTask>> getAllDownloads() async => _list;
  @override
  Future<void> saveDownload(DownloadTask task) async {}
  @override
  Future<void> removeDownload(String id) async {
    _list.removeWhere((t) => t.id == id);
  }
  @override
  Future<DownloadTask?> getDownload(String id) async => null;
}

class _Transfers extends Fake implements KtuberDownloaderService {
  final calls = <String>[];
  @override
  bool isActive(String taskId) => true;
  @override
  Future<void> pauseDownload(String taskId) async => calls.add('pause:$taskId');
  @override
  Future<void> resumeDownload(
    String taskId, {
    void Function(DownloadTask)? onProgress,
  }) async => calls.add('resume:$taskId');
  @override
  Future<void> retryDownload(
    String taskId, {
    void Function(DownloadTask)? onProgress,
  }) async => calls.add('retry:$taskId');
  @override
  Future<void> cancelDownload(String taskId) async =>
      calls.add('cancel:$taskId');
}

void main() {
  testWidgets('pause, resume, retry and cancel dispatch to the selected task', (
    tester,
  ) async {
    final service = _Transfers();
    final store = MockDownloadsStore([
      for (final status in [
        DownloadStatus.downloading,
        DownloadStatus.paused,
        DownloadStatus.failed,
        DownloadStatus.pending,
      ])
        DownloadTask(
          id: status.name,
          videoId: 'v',
          quality: '360p',
          title: status.name,
          status: status,
          totalBytes: 100,
        ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadsStoreProvider.overrideWithValue(store),
          downloaderServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    for (final tooltip in ['Tạm dừng', 'Tiếp tục', 'Thử lại']) {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pump();
    }
    await tester.tap(find.byTooltip('Hủy tải xuống').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hủy tải xuống'));
    await tester.pumpAndSettle();
    expect(service.calls, [
      'pause:downloading',
      'resume:paused',
      'retry:failed',
      'cancel:pending',
    ]);
    expect(find.text('pending'), findsNothing);
  });

  testWidgets('missing media cannot play and can be redownloaded or deleted', (
    tester,
  ) async {
    final spy = _SpyOfflinePlayerNotifier();
    final service = _Transfers();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => spy),
          downloaderServiceProvider.overrideWithValue(service),
          downloadsStoreProvider.overrideWithValue(
            MockDownloadsStore([
              const DownloadTask(
                id: 'gone',
                videoId: 'v',
                title: 'Missing',
                quality: '720p',
                localPath: '/missing/ktuber-file.mp4',
                status: DownloadStatus.completed,
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Missing'));
    await tester.pumpAndSettle();
    expect(spy.lastOfflineVideo, isNull);
    expect(find.text('Không tìm thấy tệp đã tải.'), findsWidgets);
    expect(find.byTooltip('Xóa bản tải xuống'), findsOneWidget);
    await tester.tap(find.byTooltip('Tải lại'));
    await tester.pump();
    expect(service.calls, ['retry:gone']);
  });

  testWidgets('DownloadsScreen renders empty state when no downloads', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadsStoreProvider.overrideWithValue(MockDownloadsStore([])),
        ],
        child: const MaterialApp(
          home: DownloadsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Video đã tải xuống'), findsOneWidget);
    expect(find.text('Chưa có video tải xuống'), findsOneWidget);
  });

  testWidgets('DownloadsScreen renders downloaded items and in-progress items', (tester) async {
    final tasks = [
      const DownloadTask(
        id: 'd1',
        videoId: 'vid1',
        title: 'Video Hoan Tat',
        author: 'Tac gia 1',
        quality: '720p',
        status: DownloadStatus.completed,
        totalBytes: 15000000,
        downloadedBytes: 15000000,
      ),
      const DownloadTask(
        id: 'd2',
        videoId: 'vid2',
        title: 'Video Dang Tai',
        author: 'Tac gia 2',
        quality: '1080p',
        status: DownloadStatus.downloading,
        totalBytes: 50000000,
        downloadedBytes: 25000000,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadsStoreProvider.overrideWithValue(MockDownloadsStore(tasks)),
          downloaderServiceProvider.overrideWithValue(_Transfers()),
        ],
        child: const MaterialApp(
          home: DownloadsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Video Hoan Tat'), findsOneWidget);
    expect(find.text('Video Dang Tai'), findsOneWidget);
    expect(find.textContaining('50%'), findsOneWidget);
  });

  testWidgets('DownloadQualityDialog shows adaptive pairs, progressive video and audio options', (tester) async {
    const manifest = StreamManifest(
      videoId: 'sample_vid',
      videoStreams: [
        StreamFormat(
          itag: 137,
          qualityLabel: '1080p',
          height: 1080,
          url: 'https://vid1080.mp4',
          bitrate: 4000000,
          contentLength: 4194304,
          mimeType: 'video/mp4; codecs="avc1.640028"',
        ),
      ],
      audioStreams: [
        StreamFormat(
          itag: 140,
          qualityLabel: 'Audio M4A (128kbps)',
          url: 'https://aud128.m4a',
          bitrate: 128000,
          contentLength: 524288,
          mimeType: 'audio/mp4; codecs="mp4a.40.2"',
        ),
        StreamFormat(
          itag: 251,
          url: 'https://aud160.webm',
          bitrate: 160000,
          mimeType: 'audio/webm; codecs="opus"',
        ),
      ],
      progressiveStreams: [
        StreamFormat(
          itag: 22,
          qualityLabel: '720p',
          height: 720,
          url: 'https://prog720.mp4',
          bitrate: 2000000,
          mimeType: 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
        ),
        StreamFormat(
          itag: 18,
          qualityLabel: '360p',
          height: 360,
          url: 'https://prog360.mp4',
          bitrate: 600000,
          mimeType: 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
        ),
      ],
    );

    DownloadOption? chosen;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadQualityDialog(
            manifest: manifest,
            videoTitle: 'Sample Video Download',
            onSelectOption: (option) => chosen = option,
          ),
        ),
      ),
    );

    expect(find.text('Tải xuống video'), findsOneWidget);
    expect(find.text('Video (có âm thanh)'), findsOneWidget);
    expect(find.text('720p MP4 (Video + Audio)'), findsOneWidget);
    expect(find.text('360p MP4 (Video + Audio)'), findsOneWidget);
    expect(find.text('1080p MP4 (Video + Audio)'), findsOneWidget);
    expect(find.textContaining('≈ 4.5 MB'), findsOneWidget);
    // Audio-only streams show exact .m4a and .webm extensions
    expect(find.text('Âm thanh (Audio-only)'), findsOneWidget);
    expect(find.textContaining('.m4a'), findsWidgets);
    expect(find.textContaining('.webm'), findsWidgets);

    await tester.tap(find.text('1080p MP4 (Video + Audio)'));
    await tester.pumpAndSettle();

    expect(chosen?.format.itag, 137);
    expect(chosen?.audio?.itag, 140);
    expect(chosen?.isAudioOnly, isFalse);
  });

  testWidgets('DownloadQualityDialog shows empty video state when only adaptive video-only streams exist', (tester) async {
    const manifest = StreamManifest(
      videoId: 'adaptive_only',
      videoStreams: [
        StreamFormat(
          itag: 137,
          qualityLabel: '1080p',
          height: 1080,
          url: 'https://vid1080.mp4',
          bitrate: 4000000,
          mimeType: 'video/mp4',
        ),
      ],
      audioStreams: [
        StreamFormat(
          itag: 251,
          url: 'https://aud.webm',
          bitrate: 160000,
          mimeType: 'audio/webm; codecs="opus"',
        ),
      ],
      progressiveStreams: [],
    );

    DownloadOption? chosen;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadQualityDialog(
            manifest: manifest,
            videoTitle: 'Adaptive Only Video',
            onSelectOption: (option) => chosen = option,
          ),
        ),
      ),
    );

    expect(find.textContaining('1080p'), findsNothing);
    expect(find.text('Không có luồng video kèm âm thanh khả dụng'), findsOneWidget);
    await tester.tap(find.text('Audio WEBM (.webm)'));
    await tester.pumpAndSettle();
    expect(chosen?.format.itag, 251);
    expect(chosen?.isAudioOnly, isTrue);
  });

  testWidgets('An audio download opens offline artwork Watch and returns to Downloads on Back', (tester) async {
    final directory = Directory.systemTemp.createTempSync('offline_playback');
    addTearDown(() => directory.deleteSync(recursive: true));
    final media = File('${directory.path}/audio.m4a')..writeAsBytesSync([1]);
    final artwork = File('${media.path}.artwork')..writeAsBytesSync(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ/0AAAAASUVORK5CYII=',
    ));
    final tasks = [
      DownloadTask(
        id: 'd_offline_1',
        videoId: 'vid_offline_1',
        title: 'Offline Video Ready',
        author: 'Creator',
        quality: 'Audio M4A',
        isAudioOnly: true,
        status: DownloadStatus.completed,
        totalBytes: 12000000,
        downloadedBytes: 12000000,
        localPath: media.path,
      ),
    ];
    final spyNotifier = _SpyOfflinePlayerNotifier();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadsStoreProvider.overrideWithValue(MockDownloadsStore(tasks)),
          playerProvider.overrideWith((ref) => spyNotifier),
        ],
        child: MaterialApp(
          home: PersistentShell(
            tabs: [
              Builder(
                builder: (context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DownloadsScreen(),
                        ),
                      );
                    },
                    child: const Text('Open Downloads'),
                  ),
                ),
              ),
              const SizedBox(),
              const SizedBox(),
              const SizedBox(),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Downloads'));
    await tester.pumpAndSettle();
    expect(find.text('Offline Video Ready'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DownloadsScreen)),
    );
    await tester.tap(find.text('Offline Video Ready'));
    await tester.pumpAndSettle();

    expect(spyNotifier.lastOfflineVideo?.id, 'vid_offline_1');
    expect(
      spyNotifier.lastLocalPath,
      media.path,
    );
    expect(container.read(playerExpandedProvider), isTrue);
    expect(find.byType(VideoPlayerView), findsOneWidget);
    expect(spyNotifier.lastIsAudioOnly, isTrue);
    final audioView = find.byKey(const ValueKey('audio_player_artwork'));
    expect(audioView, findsOneWidget);
    final images = tester.widgetList<Image>(
      find.descendant(of: audioView, matching: find.byType(Image)),
    );
    expect(images.map((image) => (image.image as FileImage).file.path), contains(artwork.path));
    expect(find.descendant(of: find.byType(VideoPlayerView), matching: find.byType(Texture)), findsNothing);
    expect(find.text('Đang phát ngoại tuyến'), findsOneWidget);
    expect(find.text('Tải xuống'), findsNothing);
    expect(find.text('Bình luận'), findsNothing);
    expect(find.byType(DownloadsScreen), findsNothing);
    expect(find.text('Open Downloads'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DownloadsScreen), findsOneWidget);
    expect(find.byType(MiniplayerView).hitTestable(), findsOneWidget);
    expect(find.widgetWithText(DownloadsScreen, 'Offline Video Ready'), findsOneWidget);
    expect(container.read(playerExpandedProvider), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Open Downloads'), findsOneWidget);
  });
}

class _SpyOfflinePlayerNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  VideoItem? lastOfflineVideo;
  String? lastLocalPath;
  bool? lastIsAudioOnly;

  _SpyOfflinePlayerNotifier()
    : super(const KtuberPlayerState(status: PlaybackStatus.idle));

  @override
  Future<void> playOfflineVideo({
    required VideoItem video,
    String? localPath,
    String? localUri,
    bool isAudioOnly = false,
    int? startPositionMs,
  }) async {
    lastOfflineVideo = video;
    lastIsAudioOnly = isAudioOnly;
    state = KtuberPlayerState(
      status: PlaybackStatus.playing,
      currentVideo: video,
      isOffline: true,
      isAudioOnlyMode: isAudioOnly,
      localUri: localPath == null ? localUri : Uri.file(localPath).toString(),
      textureId: 11,
    );
    lastLocalPath = localPath ?? localUri;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
