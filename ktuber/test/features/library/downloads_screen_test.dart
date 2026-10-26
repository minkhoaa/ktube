import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';
import 'package:ktuber/features/library/providers/downloads_provider.dart';
import 'package:ktuber/features/player/presentation/widgets/download_quality_dialog.dart';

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

void main() {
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

  testWidgets('DownloadQualityDialog displays stream formats and selection', (tester) async {
    const manifest = StreamManifest(
      videoId: 'sample_vid',
      videoStreams: [
        StreamFormat(itag: 137, qualityLabel: '1080p', url: 'https://vid1080.mp4', bitrate: 4000000, mimeType: 'video/mp4'),
        StreamFormat(itag: 22, qualityLabel: '720p', url: 'https://vid720.mp4', bitrate: 2000000, mimeType: 'video/mp4'),
      ],
      audioStreams: [
        StreamFormat(itag: 140, qualityLabel: 'Audio M4A (128kbps)', url: 'https://aud128.m4a', bitrate: 128000, mimeType: 'audio/mp4'),
      ],
      progressiveStreams: [],
    );

    StreamFormat? chosenFormat;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadQualityDialog(
            manifest: manifest,
            videoTitle: 'Sample Video Download',
            onSelectFormat: (format, isAudio) {
              chosenFormat = format;
            },
          ),
        ),
      ),
    );

    expect(find.text('Tải xuống video'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('Audio M4A (128kbps)'), findsOneWidget);

    await tester.tap(find.text('720p'));
    await tester.pumpAndSettle();

    expect(chosenFormat?.qualityLabel, '720p');
  });
}
