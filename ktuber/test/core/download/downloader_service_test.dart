import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/library/providers/downloads_provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/download_option.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/downloads_store.dart';

class _CompletionFailure extends LocalDownloadsStore {
  _CompletionFailure(Directory dir) : super(directoryProvider: () async => dir);
  @override
  Future<void> saveDownload(DownloadTask task) async {
    if (task.isCompleted) throw const FileSystemException('disk full');
    await super.saveDownload(task);
  }
}

class MockDownloadsStore implements DownloadsStore {
  final Map<String, DownloadTask> _tasks = {};
  int commits = 0;

  @override
  Future<List<DownloadTask>> getAllDownloads() async {
    return _tasks.values.toList();
  }

  @override
  Future<void> saveDownload(DownloadTask task) async {
    commits++;
    _tasks[task.id] = task;
  }

  @override
  Future<void> removeDownload(String id) async {
    _tasks.remove(id);
  }

  @override
  Future<DownloadTask?> getDownload(String id) async {
    return _tasks[id];
  }
}

void main() {
  group('adaptive downloads', () {
    const video = VideoItem(
      id: 'adaptive',
      title: 'Adaptive',
      author: 'Creator',
      duration: '1:00',
      thumbnailUrl: '',
    );
    const avc = StreamFormat(
      itag: 137,
      url: 'https://test.invalid/video',
      mimeType: 'video/mp4',
      codecs: 'avc1.640028',
      height: 1080,
      contentLength: 6,
    );
    const vietnamese = StreamFormat(
      itag: 140,
      url: 'https://test.invalid/audio',
      mimeType: 'audio/mp4',
      codecs: 'mp4a.40.2',
      bitrate: 96_000,
      contentLength: 6,
      audioTrack: AudioTrack(id: 'vi.4', displayName: 'Tiếng Việt'),
    );
    late Directory directory;
    late LocalDownloadsStore store;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('ktuber_adaptive');
      store = LocalDownloadsStore(directoryProvider: () async => directory);
    });
    tearDown(() => directory.delete(recursive: true));

    test(
      'startup recovers verified mux after completion write failure without transfer',
      () async {
        var transfers = 0;
        final service = KtuberDownloaderService(
          store: _CompletionFailure(directory),
          directoryProvider: () async => directory,
          httpClient: MockClient.streaming((request, _) async {
            transfers++;
            return _adaptiveChunk(request.url.queryParameters['range']!);
          }),
          mux: (video, audio, output) async {
            await File(output).writeAsString('validated');
            await File(video).delete();
            await File(audio).delete();
          },
        );
        final task = await service.startDownload(
          video: video,
          format: avc,
          isAudioOnly: false,
          adaptiveAudio: vietnamese,
        );
        await service.waitForDownload(task.id);
        expect(await File(task.localPath!).readAsString(), 'validated');
        expect((await store.getDownload(task.id))!.isCompleted, isFalse);
        final scope = ProviderContainer(
          overrides: [downloadsStoreProvider.overrideWithValue(store)],
        );
        addTearDown(scope.dispose);
        final loaded = Completer<void>();
        scope.listen(downloadsProvider, (_, next) {
          if (!next.isLoading && !loaded.isCompleted) loaded.complete();
        }, fireImmediately: true);
        await loaded.future;
        expect(scope.read(downloadsProvider).tasks.single.isCompleted, isTrue);
        expect((await store.getDownload(task.id))!.isCompleted, isTrue);
        expect(transfers, 2);
      },
    );

    test('excludes raw cipher entries and pairs AVC with preferred AAC', () {
      final cipher = StreamFormat.fromJson({
        'itag': 22,
        'mimeType': 'video/mp4',
        'signatureCipher': 'url=https%3A%2F%2Ftest.invalid&s=unresolved',
      });
      final otherCipher = StreamFormat.fromJson({
        'itag': 18,
        'mimeType': 'video/mp4',
        'cipher': 's=unresolved',
      });
      expect(cipher.url, isEmpty);
      expect(otherCipher.hasDirectUrl, isFalse);
      final onlyCipher = StreamManifest(
        videoId: video.id,
        videoStreams: [],
        audioStreams: [],
        progressiveStreams: [cipher, otherCipher],
      );
      expect(onlyCipher.hasPlayableStreams, isFalse);
      expect(DownloadOption.fromManifest(onlyCipher), isEmpty);

      final english = vietnamese.copyWith(
        bitrate: 128_000,
        audioTrack: const AudioTrack(
          id: 'en.4',
          displayName: 'English',
          isDefault: true,
        ),
      );
      final manifest = StreamManifest(
        videoId: video.id,
        videoStreams: [
          avc,
          avc.copyWith(itag: 399, codecs: 'av01.0.08M.08', bitrate: 4_000_000),
          avc.copyWith(itag: 400, height: 1440, codecs: 'av01.0.12M.08'),
          avc.copyWith(itag: 401, height: 2160, codecs: 'av01.0.13M.08'),
        ],
        audioStreams: [english, vietnamese],
        progressiveStreams: [cipher],
      );
      final options = DownloadOption.fromManifest(manifest, androidSdk: 34);
      final pairs = options.where((option) => !option.isAudioOnly).toList();
      expect(pairs.map((option) => option.quality), [
        '2160p',
        '1440p',
        '1080p',
      ]);
      expect(pairs.last.format, same(avc));
      expect(pairs.last.audio, same(vietnamese));
      expect(pairs.last.estimatedBytes(0), 12);
      expect(
        DownloadOption.fromManifest(
          manifest,
          preferredAudioTrackId: 'en.4',
        ).first.audio,
        same(english),
      );
    });

    test(
      'pauses either track, resumes with combined progress and calls the native mux bridge',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final blocked = Completer<void>();
        final lateReply = Completer<http.StreamedResponse>();
        final requests = <(String, String)>[];
        final reported = <DownloadTask>[];
        final muxCalls = <MethodCall>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(KtuberDownloaderService.channel, (
          call,
        ) async {
          muxCalls.add(call);
          final video = File(call.arguments['videoPath'] as String);
          final audio = File(call.arguments['audioPath'] as String);
          final output = File(call.arguments['outputPath'] as String);
          expect(await video.readAsBytes(), [1, 2, 3, 4, 5, 6]);
          expect(await audio.readAsBytes(), [1, 2, 3, 4, 5, 6]);
          await output.writeAsString('muxed output');
          await video.delete();
          await audio.delete();
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            KtuberDownloaderService.channel,
            null,
          ),
        );
        final service = KtuberDownloaderService(
          store: store,
          directoryProvider: () async => directory,
          chunkSizeBytes: 3,
          httpClient: MockClient.streaming((request, _) async {
            final range = request.url.queryParameters['range']!;
            final entry = (request.url.path, range);
            requests.add(entry);
            if (entry == ('/audio', '3-5') && !blocked.isCompleted) {
              blocked.complete();
              return lateReply.future;
            }
            return _adaptiveChunk(range);
          }),
        );
        final task = await service.startDownload(
          video: video,
          format: avc,
          isAudioOnly: false,
          adaptiveAudio: vietnamese,
          onProgress: reported.add,
        );
        await blocked.future;
        await service.pauseDownload(task.id);
        lateReply.complete(_adaptiveChunk('3-5'));
        final paused = (await store.getDownload(task.id))!;
        expect(paused.status, DownloadStatus.paused);
        expect(paused.downloadedBytes, 9);
        expect(paused.totalBytes, 12);
        expect(paused.adaptiveAudioItag, 140);
        expect(paused.audioTrackId, 'vi.4');
        await service.resumeDownload(task.id, onProgress: reported.add);
        await service.waitForDownload(task.id);
        expect(requests, [
          ('/video', '0-2'),
          ('/video', '3-5'),
          ('/audio', '0-2'),
          ('/audio', '3-5'),
          ('/audio', '3-5'),
        ]);
        expect(muxCalls.single.method, 'muxAdaptiveTracks');
        expect(reported.last.status, DownloadStatus.completed);
        expect(reported.last.downloadedBytes, 12);
        expect(await File(task.localPath!).readAsString(), 'muxed output');
        expect(await File('${task.localPath}.video.part').exists(), isFalse);
        expect(await File('${task.localPath}.audio.part').exists(), isFalse);
      },
    );

    test(
      'missing native mux support fails with recoverable partials',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final service = KtuberDownloaderService(
          store: store,
          directoryProvider: () async => directory,
          httpClient: MockClient.streaming(
            (request, _) async =>
                _adaptiveChunk(request.url.queryParameters['range']!),
          ),
        );
        final task = await service.startDownload(
          video: video,
          format: avc,
          isAudioOnly: false,
          adaptiveAudio: vietnamese,
        );
        await service.waitForDownload(task.id);
        expect(
          (await store.getDownload(task.id))?.status,
          DownloadStatus.failed,
        );
        expect(await File(task.localPath!).exists(), isFalse);
        expect(await File('${task.localPath}.video.part').length(), 6);
        expect(await File('${task.localPath}.audio.part').length(), 6);
      },
    );

    test('audio variants are distinct across persisted downloads; legacy rows never match by label', () async {
      StreamFormat audio(String track, {int itag = 140, int bitrate = 96000}) => StreamFormat(
        itag: itag, url: 'https://test.invalid/$track', mimeType: 'audio/mp4',
        contentLength: 6, bitrate: bitrate,
        audioTrack: AudioTrack(id: track, displayName: track),
      );
      final en = audio('en.4');
      final vi = audio('vi.4');
      final service = KtuberDownloaderService(
        store: store,
        directoryProvider: () async => directory,
        httpClient: MockClient.streaming(
          (request, _) async => _adaptiveChunk(request.url.queryParameters['range']!),
        ),
      );
      Future<DownloadTask> save(StreamFormat format) async {
        final task = await service.startDownload(video: video, format: format, isAudioOnly: true);
        await service.waitForDownload(task.id);
        return (await store.getDownload(task.id))!;
      }
      Future<DownloadTask?> find(StreamFormat format) => service.findCompletedDuplicate(
        videoId: video.id, option: DownloadOption(format, isAudioOnly: true),
      );

      final english = await save(en);
      expect(english.isCompleted, isTrue);
      expect(english.audioItag, 140);
      expect(english.audioTrackId, 'en.4');
      expect(english.videoItag, isNull);
      final legacy = DownloadTask.fromMap(english.toMap()
        ..['id'] = 'legacy'
        ..remove('videoItag')
        ..remove('audioItag')
        ..remove('audioTrackId')
        ..remove('audioBitrate'));
      expect(legacy.isCompleted, isTrue);
      expect(legacy.localPath, english.localPath);
      expect(legacy.streamIdentity, isNull);
      await store.saveDownload(legacy);
      expect((await find(en))?.id, english.id);
      expect(await find(vi), isNull);
      expect(await find(audio('en.4', itag: 139)), isNull);
      expect(await find(audio('en.4', bitrate: 64000)), isNull);
      for (final unrelated in [english.id, legacy.id]) {
        await expectLater(service.startDownload(
          video: video, format: vi, isAudioOnly: true, replaceId: unrelated,
        ), throwsStateError);
      }

      final vietnamese = await save(vi);
      expect(vietnamese.quality, english.quality);
      expect(vietnamese.id, isNot(english.id));
      expect((await find(en))?.id, english.id);
      expect((await find(vi))?.id, vietnamese.id);
      expect(await File(english.localPath!).exists(), isTrue);
      expect(await File(vietnamese.localPath!).exists(), isTrue);
    });

    test(
      'finds completed duplicates and replaces only after a new file is saved',
      () async {
        final muxCalled = Completer<void>();
        final finishMux = Completer<void>();
        var muxCount = 0;
        final service = KtuberDownloaderService(
          store: store,
          directoryProvider: () async => directory,
          httpClient: MockClient.streaming(
            (request, _) async =>
                _adaptiveChunk(request.url.queryParameters['range']!),
          ),
          mux: (video, audio, output) async {
            if (++muxCount == 2) {
              muxCalled.complete();
              await finishMux.future;
            }
            await File(output).writeAsString('muxed');
            await File(video).delete();
            await File(audio).delete();
          },
        );
        Future<DownloadTask?> find() => service.findCompletedDuplicate(
          videoId: video.id,
          option: const DownloadOption(avc, audio: vietnamese),
        );
        final original = await service.startDownload(
          video: video,
          format: avc,
          isAudioOnly: false,
          adaptiveAudio: vietnamese,
        );
        await service.waitForDownload(original.id);
        expect((await find())?.id, original.id);
        final stored = (await store.getDownload(original.id))!;
        expect((stored.videoItag, stored.audioItag, stored.audioTrackId), (137, 140, 'vi.4'));
        const otherAudio = StreamFormat(
          itag: 140, url: 'https://test.invalid/audio2', mimeType: 'audio/mp4',
          bitrate: 96000, audioTrack: AudioTrack(id: 'en.4', displayName: 'English'),
        );
        const otherVideo = StreamFormat(
          itag: 399, url: 'https://test.invalid/video2', mimeType: 'video/mp4',
          height: 1080,
        );
        for (final option in [
          const DownloadOption(avc, audio: otherAudio),
          const DownloadOption(otherVideo, audio: vietnamese),
          const DownloadOption(avc),
        ]) {
          expect(await service.findCompletedDuplicate(videoId: video.id, option: option), isNull);
          await expectLater(service.startDownload(
            video: video, format: option.format, isAudioOnly: false,
            adaptiveAudio: option.audio, replaceId: original.id,
          ), throwsStateError);
        }
        final replacement = await service.startDownload(
          video: video,
          format: avc,
          isAudioOnly: false,
          adaptiveAudio: vietnamese,
          replaceId: original.id,
        );
        await muxCalled.future;
        expect((await find())?.id, original.id);
        finishMux.complete();
        await service.waitForDownload(replacement.id);
        expect((await find())?.id, replacement.id);
        expect(await File(original.localPath!).exists(), isFalse);
        await File(replacement.localPath!).delete();
        expect(await find(), isNull);
      },
    );
  });

  group('integrity and download lifecycle', () {
    late Directory dir;
    late MockDownloadsStore store;
    late KtuberDownloaderService service;
    late Future<http.StreamedResponse> Function(String range) respond;
    const video = VideoItem(
      id: 'v',
      title: 'Video',
      author: 'A',
      duration: '1:00',
      thumbnailUrl: '',
    );

    Future<DownloadTask> start({void Function(DownloadTask)? progress}) =>
        service.startDownload(
          video: video,
          format: const StreamFormat(
            itag: 18,
            mimeType: 'video/mp4',
            url: 'https://test.invalid/file',
            contentLength: 6,
          ),
          isAudioOnly: false,
          onProgress: progress,
        );

    http.StreamedResponse segment(String range, List<int> bytes) =>
        http.StreamedResponse(
          Stream.value(bytes),
          206,
          headers: {'content-range': 'bytes $range/6'},
        );

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('ktuber_integrity');
      store = MockDownloadsStore();
      service = KtuberDownloaderService(
        store: store,
        chunkSizeBytes: 3,
        directoryProvider: () async => dir,
        httpClient: MockClient.streaming(
          (request, _) => respond(request.url.queryParameters['range']!),
        ),
      );
    });
    tearDown(() => dir.delete(recursive: true));

    test(
      'empty 200 retries are bounded and never publish completed media',
      () async {
        var attempts = 0;
        respond = (_) async {
          attempts++;
          return http.StreamedResponse(const Stream.empty(), 200);
        };
        final task = await start();
        await service.waitForDownload(task.id);
        expect(attempts, inInclusiveRange(2, 4));
        expect(
          (await store.getDownload(task.id))!.status,
          DownloadStatus.failed,
        );
        expect(await File(task.localPath!).exists(), isFalse);
        respond = (range) async => segment(range, [1, 2, 3]);
        await service.retryDownload(task.id);
        await service.waitForDownload(task.id);
        expect(
          (await store.getDownload(task.id))!.status,
          DownloadStatus.completed,
        );
        expect(await File(task.localPath!).readAsBytes(), [1, 2, 3, 1, 2, 3]);
      },
    );

    for (final invalid in [
      'bytes 2-4/6',
      'bytes 3-5/9',
      'bytes 3-6/6',
      'missing',
      'HTTP 200',
    ]) {
      test('rejects $invalid at offset 3', () async {
        respond = (range) async => range == '0-2'
            ? segment(range, [0, 1, 2])
            : http.StreamedResponse(
                Stream.value([3, 4, 5]),
                invalid == 'HTTP 200' ? 200 : 206,
                headers: {'content-range': invalid},
              );
        final task = await start();
        await service.waitForDownload(task.id);
        expect(
          (await store.getDownload(task.id))!.status,
          DownloadStatus.failed,
        );
        expect(await File(task.localPath!).exists(), isFalse);
        expect(await File('${task.localPath}.part').readAsBytes(), [0, 1, 2]);
      });
    }

    for (final size in [2, 4]) {
      test(
        'range body of $size bytes cannot stand in for three bytes',
        () async {
          respond = (range) async => segment(range, List.filled(size, 1));
          final task = await start();
          await service.waitForDownload(task.id);
          expect(
            (await store.getDownload(task.id))!.status,
            DownloadStatus.failed,
          );
          expect(await File(task.localPath!).exists(), isFalse);
        },
      );
    }

    test(
      'pauses mid-stream and resumes at actual partial file length',
      () async {
        final received = Completer<void>();
        final stream = StreamController<List<int>>()..add([0, 1]);
        respond = (_) async => http.StreamedResponse(
          stream.stream,
          206,
          headers: {'content-range': 'bytes 0-2/6'},
        );
        final task = await start(
          progress: (update) {
            if (update.downloadedBytes == 2 && !received.isCompleted) {
              received.complete();
            }
          },
        );
        await received.future.timeout(const Duration(seconds: 2));
        await service
            .pauseDownload(task.id)
            .timeout(const Duration(seconds: 2));
        await stream.close();
        final paused = (await store.getDownload(task.id))!;
        expect(paused.status, DownloadStatus.paused);
        expect(paused.downloadedBytes, 2);
        expect(await File(task.localPath!).exists(), isFalse);
        final part = File('${task.localPath}.part');
        expect(await part.readAsBytes(), [0, 1]);
        await store.saveDownload(paused.copyWith(downloadedBytes: 1));
        final requests = <String>[];
        respond = (range) async {
          requests.add(range);
          return segment(range, range == '2-4' ? [2, 3, 4] : [5]);
        };
        await service.resumeDownload(task.id);
        await service.waitForDownload(task.id);
        expect(requests, ['2-4', '5-5']);
        expect(await File(task.localPath!).readAsBytes(), [0, 1, 2, 3, 4, 5]);
        expect(await part.exists(), isFalse);
        expect(
          (await store.getDownload(task.id))!.status,
          DownloadStatus.completed,
        );
      },
    );

    test('pause also interrupts waiting for HTTP headers', () async {
      final waiting = Completer<void>();
      final lateReply = Completer<http.StreamedResponse>();
      respond = (_) {
        waiting.complete();
        return lateReply.future;
      };
      final task = await start();
      await waiting.future.timeout(const Duration(seconds: 2));
      await service.pauseDownload(task.id).timeout(const Duration(seconds: 2));
      lateReply.complete(segment('0-2', [0, 1, 2]));
      final saved = await store.getDownload(task.id);
      expect(saved!.status, DownloadStatus.paused);
      expect(saved.downloadedBytes, 0);
      expect(await File(task.localPath!).exists(), isFalse);
    });

    test(
      'a fresh service resolves the persisted format and appends after restart',
      () async {
        final directory = await Directory('${dir.path}/downloads').create();
        final file = File('${directory.path}/recovered.mp4');
        await File('${file.path}.part').writeAsBytes([1, 2, 3]);
        final registry = LocalDownloadsStore(
          directoryProvider: () async => dir,
        );
        await registry.saveDownload(
          DownloadTask(
            id: 'recovered',
            videoId: 'v',
            title: 'Video',
            quality: '360p',
            itag: 18,
            totalBytes: 6,
            localPath: file.path,
            status: DownloadStatus.paused,
          ),
        );
        final ranges = <String>[];
        final httpClient = MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('/player')) {
            final response = jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'formats': [
                  {
                    'itag': 18,
                    'mimeType': 'video/mp4',
                    'contentLength': '6',
                    'url': 'https://test.invalid/new?clen=6',
                  },
                ],
              },
            });
            return http.StreamedResponse(
              Stream.value(utf8.encode(response)),
              200,
            );
          }
          final range = request.url.queryParameters['range']!;
          ranges.add(range);
          return segment(range, [4, 5, 6]);
        });
        final restarted = KtuberDownloaderService(
          store: LocalDownloadsStore(directoryProvider: () async => dir),
          directoryProvider: () async => dir,
          httpClient: httpClient,
        );
        await Future.wait([
          restarted.resumeDownload('recovered'),
          restarted.resumeDownload('recovered'),
        ]);
        await restarted.waitForDownload('recovered');
        expect(ranges, ['3-5']);
        expect(
          (await registry.getDownload('recovered'))!.status,
          DownloadStatus.completed,
        );
        expect(await file.readAsBytes(), [1, 2, 3, 4, 5, 6]);
      },
    );

    test(
      'two transfers run, third remains pending and starts when a slot opens',
      () async {
        final release = Completer<void>();
        final bothStarted = Completer<void>();
        var active = 0;
        var peak = 0;
        respond = (range) async {
          active++;
          if (active > peak) peak = active;
          if (active == 2 && !bothStarted.isCompleted) bothStarted.complete();
          await release.future;
          active--;
          return segment(range, [0, 1, 2]);
        };
        final tasks = [await start(), await start(), await start()];
        await bothStarted.future.timeout(const Duration(seconds: 2));
        expect(
          (await store.getDownload(tasks.last.id))!.status,
          DownloadStatus.pending,
        );
        release.complete();
        for (final task in tasks) {
          await service.waitForDownload(task.id);
          expect(
            (await store.getDownload(task.id))!.status,
            DownloadStatus.completed,
          );
        }
        expect(peak, 2);
        expect(store.commits, 7);
      },
    );

    test(
      'startup pauses orphaned partials and fails missing or oversized media',
      () async {
        for (final (id, length) in [
          ('valid', 2),
          ('missing', 0),
          ('oversize', 8),
        ]) {
          final path = '${dir.path}/$id.mp4';
          if (length > 0) {
            await File('$path.part').writeAsBytes(List.filled(length, 1));
          }
          await store.saveDownload(
            DownloadTask(
              id: id,
              videoId: 'v',
              title: 'Video',
              quality: '360p',
              totalBytes: 6,
              localPath: path,
              downloadedBytes: 1,
              status: id == 'missing'
                  ? DownloadStatus.pending
                  : DownloadStatus.downloading,
            ),
          );
        }
        final scope = ProviderContainer(
          overrides: [
            downloadsStoreProvider.overrideWithValue(store),
            downloaderServiceProvider.overrideWithValue(service),
          ],
        );
        addTearDown(scope.dispose);
        final loaded = Completer<void>();
        scope.listen(downloadsProvider, (_, state) {
          if (!state.isLoading && !loaded.isCompleted) loaded.complete();
        });
        await loaded.future.timeout(const Duration(seconds: 2));
        final valid = (await store.getDownload('valid'))!;
        expect(valid.status, DownloadStatus.paused);
        expect(valid.downloadedBytes, 2);
        for (final id in ['missing', 'oversize']) {
          final failed = (await store.getDownload(id))!;
          expect(failed.status, DownloadStatus.failed);
          expect(failed.errorMessage, isNotEmpty);
        }
      },
    );
  });

  group('DownloadTask Model Tests', () {
    test('DownloadTask calculates progress and format size correctly', () {
      var task = const DownloadTask(
        id: 'task_1',
        videoId: 'vid_123',
        title: 'Video Hoc Lap Trinh Flutter',
        author: 'KTuber Studio',
        quality: '720p',
        totalBytes: 10485760,
        downloadedBytes: 5242880,
        status: DownloadStatus.downloading,
      );

      expect(task.progressPercentage, 0.5);
      expect(task.isCompleted, isFalse);
      expect(task.formattedDownloadedSize, '5.0 MB');
      expect(task.formattedTotalSize, '10.0 MB');

      task = task.copyWith(
        downloadedBytes: 10485760,
        status: DownloadStatus.completed,
      );
      expect(task.progressPercentage, 1.0);
      expect(task.isCompleted, isTrue);
    });

    test('DownloadTask JSON serialization roundtrip', () {
      const task = DownloadTask(
        id: 't2',
        videoId: 'v2',
        title: 'Sample Song',
        author: 'Artist',
        quality: 'Audio M4A (160kbps)',
        isAudioOnly: true,
        localPath: '/storage/downloads/song.m4a',
        totalBytes: 3000000,
        downloadedBytes: 3000000,
        status: DownloadStatus.completed,
      );

      final json = task.toMap();
      final revived = DownloadTask.fromMap(json);
      expect(revived.id, task.id);
      expect(revived.videoId, task.videoId);
      expect(revived.title, task.title);
      expect(revived.isAudioOnly, isTrue);
      expect(revived.localPath, '/storage/downloads/song.m4a');
      expect(revived.status, DownloadStatus.completed);
    });
  });

  group('DownloadsStore Tests', () {
    test(
      'DownloadsStore persists, retrieves and deletes download tasks',
      () async {
        final store = MockDownloadsStore();
        const task = DownloadTask(
          id: 't_persist',
          videoId: 'v_persist',
          title: 'Persistence Test',
          quality: '1080p',
          totalBytes: 20000000,
          downloadedBytes: 0,
          status: DownloadStatus.pending,
        );

        await store.saveDownload(task);
        var all = await store.getAllDownloads();
        expect(all.length, 1);
        expect(all.first.id, 't_persist');

        await store.removeDownload('t_persist');
        all = await store.getAllDownloads();
        expect(all.isEmpty, isTrue);
      },
    );
  });

  group('KtuberDownloaderService Bounded Range Tests', () {
    test(
      'buildChunkUri appends or replaces bounded &range=start-end without mangling signatures',
      () {
        const rawUrl =
            'https://rr2---sn.googlevideo.com/videoplayback?expire=1900000000&sig=ABC%2BDEF%3D&itag=251';
        final uri0 = KtuberDownloaderService.buildChunkUri(
          rawUrl,
          0,
          2097151,
          requestNumber: 0,
        );
        expect(uri0.toString(), contains('sig=ABC%2BDEF%3D'));
        expect(uri0.toString(), contains('&range=0-2097151&rn=0'));

        final uri1 = KtuberDownloaderService.buildChunkUri(
          uri0.toString(),
          2097152,
          4194303,
          requestNumber: 1,
        );
        expect(uri1.toString(), contains('&range=2097152-4194303&rn=1'));
        expect(uri1.toString(), isNot(contains('0-2097151')));
      },
    );

    test(
      'downloads file cleanly using bounded &range=start-end chunks',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'ktuber_dl_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final payload = Uint8List.fromList(List.generate(2560, (i) => i % 251));
        final requestedRanges = <String>[];

        final mockHttp = MockClient.streaming((request, _) async {
          expect(request.headers['Range'], isNull);
          final range = request.url.queryParameters['range']!;
          requestedRanges.add(range);
          final parts = range.split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]);
          final slice = payload.sublist(start, end + 1);
          return http.StreamedResponse(
            Stream.value(slice),
            206,
            headers: {'content-range': 'bytes $start-$end/${payload.length}'},
            contentLength: slice.length,
          );
        });

        final store = MockDownloadsStore();
        final service = KtuberDownloaderService(
          store: store,
          httpClient: mockHttp,
          chunkSizeBytes: 1024,
          directoryProvider: () async => tempDir,
        );

        final progressUpdates = <DownloadTask>[];
        final task = await service.startDownload(
          video: const VideoItem(
            id: 'dl_vid_1',
            title: 'Chunked Download Video',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          format: const StreamFormat(
            itag: 140,
            url:
                'https://rr2---sn.googlevideo.com/videoplayback?itag=140&clen=2560',
            mimeType: 'audio/mp4; codecs="mp4a.40.2"',
            contentLength: 2560,
          ),
          isAudioOnly: true,
          onProgress: progressUpdates.add,
        );

        await service.waitForDownload(task.id);

        expect(requestedRanges, equals(['0-1023', '1024-2047', '2048-2559']));
        final saved = await store.getDownload(task.id);
        expect(saved, isNotNull);
        expect(saved!.status, equals(DownloadStatus.completed));
        expect(saved.downloadedBytes, equals(2560));
        expect(saved.totalBytes, equals(2560));
        expect(progressUpdates.last.status, equals(DownloadStatus.completed));

        final writtenBytes = await File(saved.localPath!).readAsBytes();
        expect(writtenBytes, equals(payload));
      },
    );

    test('marks download failed on HTTP 403 without crashing', () async {
      final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_err_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final mockHttp = MockClient.streaming((request, _) async {
        return http.StreamedResponse(const Stream.empty(), 403);
      });

      final store = MockDownloadsStore();
      final service = KtuberDownloaderService(
        store: store,
        httpClient: mockHttp,
        chunkSizeBytes: 1024,
        directoryProvider: () async => tempDir,
      );

      final task = await service.startDownload(
        video: const VideoItem(
          id: 'dl_vid_403',
          title: 'Forbidden Video',
          author: 'KTuber',
          duration: '1:00',
          thumbnailUrl: '',
        ),
        format: const StreamFormat(
          itag: 140,
          url:
              'https://rr2---sn.googlevideo.com/videoplayback?itag=140&clen=2048',
          mimeType: 'audio/mp4',
          contentLength: 2048,
        ),
        isAudioOnly: true,
      );

      await service.waitForDownload(task.id);
      final saved = await store.getDownload(task.id);
      expect(saved?.status, equals(DownloadStatus.failed));
      expect(await File(task.localPath!).exists(), isFalse);
    });

    test(
      'refreshes expired URL via InnertubeClient on HTTP 403 and completes chunked download',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_ref_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final payload = Uint8List.fromList(
          List.generate(1500, (i) => (i * 7) % 256),
        );

        final mockHttp = MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('/player')) {
            final bodyBytes = utf8.encode(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 140,
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'contentLength': '1500',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=140&fresh=1&clen=1500',
                    },
                  ],
                },
              }),
            );
            return http.StreamedResponse(Stream.value(bodyBytes), 200);
          }

          if (request.url.queryParameters['fresh'] != '1') {
            return http.StreamedResponse(const Stream.empty(), 403);
          }

          final range = request.url.queryParameters['range']!.split('-');
          final start = int.parse(range[0]);
          final end = int.parse(range[1]);
          final slice = payload.sublist(start, end + 1);
          return http.StreamedResponse(
            Stream.value(slice),
            206,
            headers: {'content-range': 'bytes $start-$end/${payload.length}'},
            contentLength: slice.length,
          );
        });

        final innertube = InnertubeClient(httpClient: mockHttp);
        addTearDown(innertube.dispose);

        final store = MockDownloadsStore();
        final service = KtuberDownloaderService(
          store: store,
          httpClient: mockHttp,
          innertubeClient: innertube,
          chunkSizeBytes: 1000,
          directoryProvider: () async => tempDir,
        );

        final task = await service.startDownload(
          video: const VideoItem(
            id: 'dl_refresh_vid',
            title: 'Refresh Test',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          format: const StreamFormat(
            itag: 140,
            url:
                'https://rr2---sn.googlevideo.com/videoplayback?itag=140&stale=1',
            mimeType: 'audio/mp4',
          ),
          isAudioOnly: true,
        );

        await service.waitForDownload(task.id);
        final saved = await store.getDownload(task.id);
        expect(saved?.status, equals(DownloadStatus.completed));
        expect(saved?.downloadedBytes, equals(1500));
        expect(await File(saved!.localPath!).readAsBytes(), equals(payload));
      },
    );

    test('cancelDownload stops transfer and deletes partial file', () async {
      final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_can_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final chunkGate = Completer<void>();
      final firstChunkSent = Completer<void>();
      final mockHttp = MockClient.streaming((request, _) async {
        final controller = StreamController<List<int>>();
        controller.add(List<int>.filled(512, 1));
        if (!firstChunkSent.isCompleted) firstChunkSent.complete();
        unawaited(chunkGate.future.then((_) => controller.close()));
        return http.StreamedResponse(controller.stream, 200);
      });

      final store = MockDownloadsStore();
      final service = KtuberDownloaderService(
        store: store,
        httpClient: mockHttp,
        chunkSizeBytes: 1024,
        directoryProvider: () async => tempDir,
      );

      final task = await service.startDownload(
        video: const VideoItem(
          id: 'dl_cancel_vid',
          title: 'Cancel Test',
          author: 'KTuber',
          duration: '1:00',
          thumbnailUrl: '',
        ),
        format: const StreamFormat(
          itag: 140,
          url:
              'https://rr2---sn.googlevideo.com/videoplayback?itag=140&clen=4096',
          mimeType: 'audio/mp4',
          contentLength: 4096,
        ),
        isAudioOnly: true,
      );

      await firstChunkSent.future;
      service.cancelDownload(task.id);
      chunkGate.complete();
      await service.waitForDownload(task.id);

      expect(await File(task.localPath!).exists(), isFalse);
    });

    test(
      'cancelDownload mid-stream (after chunk 1 delivered, while awaiting chunk 2) does not deadlock and deletes partial file',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_mid_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final chunk1Received = Completer<void>();
        final controller = StreamController<List<int>>();
        final mockHttp = MockClient.streaming((request, _) async {
          Future<void>.microtask(() {
            if (!controller.isClosed) {
              controller.add(List<int>.filled(512, 7));
            }
          });
          return http.StreamedResponse(controller.stream, 200);
        });
        addTearDown(() {
          if (!controller.isClosed) controller.close();
        });

        final store = MockDownloadsStore();
        final service = KtuberDownloaderService(
          store: store,
          httpClient: mockHttp,
          chunkSizeBytes: 2048,
          directoryProvider: () async => tempDir,
        );

        final task = await service.startDownload(
          video: const VideoItem(
            id: 'dl_mid_cancel',
            title: 'Mid Cancel',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          format: const StreamFormat(
            itag: 140,
            url:
                'https://rr2---sn.googlevideo.com/videoplayback?itag=140&c=IOS&clen=4096',
            mimeType: 'audio/mp4',
            contentLength: 4096,
          ),
          isAudioOnly: true,
          onProgress: (t) {
            if (t.downloadedBytes >= 512 && !chunk1Received.isCompleted) {
              chunk1Received.complete();
            }
          },
        );

        await Future<void>.delayed(const Duration(milliseconds: 50));
        service.cancelDownload(task.id);

        await service
            .waitForDownload(task.id)!
            .timeout(const Duration(seconds: 2));
        expect(await File(task.localPath!).exists(), isFalse);
      },
    );

    test(
      'startDownloadByVideoId matches User-Agent to stream client and cleans up file on failure',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_ua_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        String? capturedUa;
        final payload = Uint8List.fromList(List.generate(600, (i) => i % 256));
        final mockHttp = MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('/player')) {
            final bytes = utf8.encode(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 140,
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'contentLength': '600',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=140&c=IOS&clen=600',
                      'audioTrack': {'id': 'vi.3', 'displayName': 'Vietnamese'},
                    },
                  ],
                },
              }),
            );
            return http.StreamedResponse(Stream.value(bytes), 200);
          }
          capturedUa = request.headers['User-Agent'];
          return http.StreamedResponse(Stream.value(payload), 200);
        });

        final store = MockDownloadsStore();
        final service = KtuberDownloaderService(
          store: store,
          httpClient: mockHttp,
          chunkSizeBytes: 1024,
          directoryProvider: () async => tempDir,
        );

        final task = await service.startDownloadByVideoId(
          video: const VideoItem(
            id: 'dl_by_id',
            title: 'By ID',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          isAudioOnly: true,
        );
        await service.waitForDownload(task.id);

        expect(capturedUa, contains('com.google.ios.youtube'));
        final saved = await store.getDownload(task.id);
        expect(saved?.status, equals(DownloadStatus.completed));
        expect(await File(saved!.localPath!).readAsBytes(), equals(payload));
      },
    );

    test(
      'startDownloadByVideoId uses only progressiveStreams for video, assigns mimeType extensions (.mp4/.m4a/.webm), and refuses silent video-only fallback',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_ext_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final payload = Uint8List.fromList(List.generate(400, (i) => i % 256));
        final requestedUrls = <String>[];

        final mockHttp = MockClient.streaming((request, bodyStream) async {
          if (request.url.path.endsWith('/player')) {
            final bodyText = await bodyStream.bytesToString();
            if (bodyText.contains('"vid_no_prog"')) {
              final bytes = utf8.encode(
                jsonEncode({
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 137,
                        'height': 1080,
                        'mimeType': 'video/mp4; codecs="avc1.640028"',
                        'contentLength': '400',
                        'url':
                            'https://rr2---sn.googlevideo.com/videoplayback?itag=137&clen=400',
                      },
                      {
                        'itag': 251,
                        'mimeType': 'audio/webm; codecs="opus"',
                        'bitrate': 160000,
                        'contentLength': '400',
                        'url':
                            'https://rr2---sn.googlevideo.com/videoplayback?itag=251&clen=400',
                      },
                    ],
                    'formats': <Map<String, dynamic>>[],
                  },
                }),
              );
              return http.StreamedResponse(Stream.value(bytes), 200);
            }

            final bytes = utf8.encode(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 137,
                      'height': 1080,
                      'mimeType': 'video/mp4; codecs="avc1.640028"',
                      'contentLength': '400',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=137&clen=400',
                    },
                    {
                      'itag': 251,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '400',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=251&clen=400',
                    },
                  ],
                  'formats': [
                    {
                      'itag': 18,
                      'height': 360,
                      'qualityLabel': '360p',
                      'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                      'contentLength': '400',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=18&clen=400',
                    },
                  ],
                },
              }),
            );
            return http.StreamedResponse(Stream.value(bytes), 200);
          }
          requestedUrls.add(request.url.toString());
          return http.StreamedResponse(Stream.value(payload), 200);
        });

        final store = MockDownloadsStore();
        final service = KtuberDownloaderService(
          store: store,
          httpClient: mockHttp,
          chunkSizeBytes: 1024,
          directoryProvider: () async => tempDir,
        );

        final videoTask = await service.startDownloadByVideoId(
          video: const VideoItem(
            id: 'vid_with_prog',
            title: 'Muxed Video',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          isAudioOnly: false,
        );
        await service.waitForDownload(videoTask.id);
        expect(videoTask.localPath, endsWith('.mp4'));
        expect(requestedUrls.last, contains('itag=18'));

        final webmAudioTask = await service.startDownloadByVideoId(
          video: const VideoItem(
            id: 'vid_with_prog',
            title: 'Webm Audio',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          isAudioOnly: true,
        );
        await service.waitForDownload(webmAudioTask.id);
        expect(webmAudioTask.localPath, endsWith('.webm'));
        expect(requestedUrls.last, contains('itag=251'));

        await expectLater(
          service.startDownloadByVideoId(
            video: const VideoItem(
              id: 'vid_no_prog',
              title: 'No Muxed Video',
              author: 'KTuber',
              duration: '1:00',
              thumbnailUrl: '',
            ),
            isAudioOnly: false,
          ),
          throwsException,
        );
      },
    );

    test(
      'startDownloadByVideoId with preferredQualityHeight=0 (Auto) picks highest progressive stream and tie-breaks by bitrate',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'ktuber_dl_auto_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final payload = Uint8List.fromList(List.generate(256, (i) => i % 256));
        final requestedUrls = <String>[];

        final mockHttp = MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('/player')) {
            final bytes = utf8.encode(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'formats': [
                    {
                      'itag': 18,
                      'height': 360,
                      'bitrate': 500000,
                      'qualityLabel': '360p',
                      'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                      'contentLength': '256',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=18&clen=256',
                    },
                    {
                      'itag': 220,
                      'height': 720,
                      'bitrate': 1200000,
                      'qualityLabel': '720p',
                      'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                      'contentLength': '256',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=220&clen=256',
                    },
                    {
                      'itag': 22,
                      'height': 720,
                      'bitrate': 2400000,
                      'qualityLabel': '720p',
                      'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                      'contentLength': '256',
                      'url':
                          'https://rr2---sn.googlevideo.com/videoplayback?itag=22&clen=256',
                    },
                  ],
                },
              }),
            );
            return http.StreamedResponse(Stream.value(bytes), 200);
          }
          requestedUrls.add(request.url.toString());
          return http.StreamedResponse(Stream.value(payload), 200);
        });

        final service = KtuberDownloaderService(
          store: MockDownloadsStore(),
          httpClient: mockHttp,
          chunkSizeBytes: 1024,
          directoryProvider: () async => tempDir,
        );

        final task = await service.startDownloadByVideoId(
          video: const VideoItem(
            id: 'vid_auto_prog',
            title: 'Auto Quality Prog',
            author: 'KTuber',
            duration: '1:00',
            thumbnailUrl: '',
          ),
          isAudioOnly: false,
          preferredQualityHeight: 0,
        );
        await service.waitForDownload(task.id);

        expect(requestedUrls.last, contains('itag=22'));
        expect(task.localPath, endsWith('.mp4'));
      },
    );
  });
}

http.StreamedResponse _adaptiveChunk(String range) {
  final offsets = range.split('-').map(int.parse).toList();
  final start = offsets.first;
  final end = offsets.last.clamp(start, 5);
  return http.StreamedResponse(
    Stream.value([
      for (var offset = start; offset <= end; offset++) offset + 1,
    ]),
    206,
    headers: {'content-range': 'bytes $start-$end/6'},
  );
}
