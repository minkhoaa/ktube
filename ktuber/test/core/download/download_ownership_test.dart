import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';

class _BadRow extends DownloadTask {
  const _BadRow()
    : super(id: 'bad', videoId: 'x', title: 'Bad row', quality: '');
  @override
  Map<String, dynamic> toMap() => {...super.toMap(), 'invalid': Object()};
}

class _BlockedRemoval extends Fake implements DownloadsStore {
  @override
  Future<List<DownloadTask>> getAllDownloads() async => const [
    DownloadTask(
      id: 'kept',
      videoId: 'v',
      quality: '720p',
      title: 'Keep me',
      status: DownloadStatus.completed,
    ),
  ];
  @override
  Future<void> removeDownload(String id) async =>
      throw const FileSystemException('write failed');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late File registry;
  late LocalDownloadsStore store;
  late KtuberDownloaderService service;
  late Future<http.Response> Function(http.Request) reply;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ktuber_ownership_');
    registry = File('${dir.path}/downloads_registry.json');
    messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
    store = LocalDownloadsStore();
    reply = (r) async => http.Response.bytes(
      List.filled(3, int.parse(r.url.pathSegments.last)),
      200,
    );
    service = KtuberDownloaderService(
      store: store,
      directoryProvider: () async => dir,
      httpClient: MockClient((r) => reply(r)),
    );
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });

  Future<DownloadTask> start(int payload) => service.startDownload(
    video: const VideoItem(
      id: 'abc123',
      title: 'Same title',
      author: '',
      duration: '',
      thumbnailUrl: '',
    ),
    format: StreamFormat(
      itag: 22,
      mimeType: 'video/mp4',
      contentLength: 3,
      url: 'https://test.invalid/$payload',
    ),
    isAudioOnly: false,
  );
  Future<DownloadTask> complete(int payload) async {
    final row = await start(payload);
    await service.waitForDownload(row.id);
    return (await store.getDownload(row.id))!;
  }

  Future<void> checkBytes(DownloadTask task, int value) async {
    final reopened = await LocalDownloadsStore().getDownload(task.id);
    expect(reopened?.isCompleted, isTrue);
    expect(reopened?.localPath, task.localPath);
    expect(await File(task.localPath!).readAsBytes(), List.filled(3, value));
  }

  for (final oldFirst in [true, false]) {
    test(
      'repeat video+itag: independent files, remove older first = $oldFirst',
      () async {
        final a = await complete(1);
        final b = await complete(2);
        expect(a.id, isNot(b.id));
        expect(a.localPath, isNot(b.localPath));
        await checkBytes(a, 1);
        await checkBytes(b, 2);
        final removed = oldFirst ? a : b;
        final kept = oldFirst ? b : a;
        await store.removeDownload(removed.id);
        expect(await File(removed.localPath!).exists(), isFalse);
        await checkBytes(kept, oldFirst ? 2 : 1);
      },
    );
  }

  test('concurrent starts for one format persist independent rows', () async {
    final jobs = await Future.wait([for (int i = 1; i <= 6; i++) start(i)]);
    for (final row in jobs) {
      await service.waitForDownload(row.id);
    }
    expect(jobs.map((t) => t.id).toSet(), hasLength(jobs.length));
    expect(jobs.map((t) => t.localPath).toSet(), hasLength(jobs.length));
    for (final (index, row) in jobs.indexed) {
      await checkBytes(row, index + 1);
    }
  });

  test('failed repeat leaves the completed file intact', () async {
    final a = await complete(1);
    reply = (_) async => http.Response('unavailable', 500);
    final b = await complete(2);
    expect(b.status, DownloadStatus.failed);
    expect(await File(b.localPath!).exists(), isFalse);
    await checkBytes(a, 1);
  });

  test(
    'cancel and remove while repeat waits for data never damages its sibling',
    () async {
      final a = await complete(1);
      final gate = Completer<http.Response>();
      reply = (_) => gate.future;
      final b = await start(2);
      service.cancelDownload(b.id);
      final removing = store.removeDownload(b.id);
      gate.complete(http.Response.bytes([2, 2, 2], 200));
      await service.waitForDownload(b.id);
      await removing;
      expect(await LocalDownloadsStore().getDownload(b.id), isNull);
      expect(await File(b.localPath!).exists(), isFalse);
      await checkBytes(a, 1);
    },
  );

  test('legacy file survives until its last reference is removed', () async {
    final owner = await Directory('${dir.path}/downloads').create();
    final file = await File('${owner.path}/legacy.mp4').writeAsBytes([42]);
    for (final id in ['z', 'a']) {
      await store.saveDownload(
        DownloadTask(
          id: id,
          videoId: 'v',
          title: 'Same title',
          quality: '720p',
          status: DownloadStatus.completed,
          localPath: file.path,
        ),
      );
    }
    await store.removeDownload('a');
    final survivor = await LocalDownloadsStore().getDownload('z');
    expect(survivor?.localPath, file.path);
    expect(await file.readAsBytes(), [42]);
    await store.removeDownload('z');
    expect(await file.exists(), isFalse);
  });

  test(
    'failed serialization cannot poison the cache or damage prior data',
    () async {
      final a = await complete(1);
      final before = await registry.readAsBytes();
      await expectLater(
        store.saveDownload(const _BadRow()),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      expect(await store.getDownload('bad'), isNull);
      expect(await registry.readAsBytes(), before);
      final b = await complete(2);
      await checkBytes(a, 1);
      await checkBytes(b, 2);
    },
  );

  test(
    'failed registry replacement retains file and cache for retry',
    () async {
      final a = await complete(1);
      final original = await registry.rename('${registry.path}.old');
      final blocked = await Directory(registry.path).create();
      try {
        await store.removeDownload(a.id);
      } on FileSystemException {
        // A reported write failure is valid; destroying a file first is not.
      }
      await blocked.delete();
      await original.rename(registry.path);
      expect((await store.getDownload(a.id))?.isCompleted, isTrue);
      await checkBytes(a, 1);
      await store.removeDownload(a.id);
      expect(await File(a.localPath!).exists(), isFalse);
    },
  );

  test('registry removal cannot unlink unrelated documents', () async {
    final outside = await File('${dir.path}/unrelated.txt').writeAsBytes([42]);
    await store.saveDownload(
      DownloadTask(
        id: 'unusual',
        videoId: 'v',
        title: 'unexpected',
        quality: '',
        localPath: outside.path,
      ),
    );
    await store.removeDownload('unusual');
    expect(await outside.readAsBytes(), [42]);
    expect(await store.getDownload('unusual'), isNull);
  });

  test(
    'failed initial commit rolls back only the newly reserved file',
    () async {
      final a = await complete(1);
      final old = await registry.rename('${registry.path}.old');
      final blocked = await Directory(registry.path).create();
      try {
        await expectLater(start(2), throwsA(isA<FileSystemException>()));
      } finally {
        await blocked.delete();
        await old.rename(registry.path);
      }
      expect((await store.getAllDownloads()).map((e) => e.id), [a.id]);
      expect(
        (await File(a.localPath!).parent.list().toList()).map((e) => e.path),
        [a.localPath],
      );
      await checkBytes(a, 1);
    },
  );

  test(
    'a stale store cannot remove another active store’s legacy reference',
    () async {
      final owner = await Directory('${dir.path}/downloads').create();
      final file = await File('${owner.path}/shared.mp4').writeAsBytes([37]);
      final first = DownloadTask(
        id: 'a',
        videoId: 'v',
        title: 'copy',
        quality: '720p',
        localPath: file.path,
        status: DownloadStatus.completed,
      );
      await store.saveDownload(first);
      await LocalDownloadsStore().saveDownload(first.copyWith(id: 'b'));
      await store.removeDownload('a');
      expect(
        (await LocalDownloadsStore().getDownload('b'))?.localPath,
        file.path,
      );
      expect(await file.readAsBytes(), [37]);
    },
  );

  testWidgets('failed deletion reports the issue and keeps the row visible', (
    t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          downloadsStoreProvider.overrideWithValue(_BlockedRemoval()),
          downloaderServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Xóa bản tải xuống'));
    await t.pumpAndSettle();
    await t.tap(find.text('Xóa'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Keep me'), findsOneWidget);
    expect(
      find.text('Không thể xóa bản tải xuống. Vui lòng thử lại.'),
      findsOneWidget,
    );
  });
}
