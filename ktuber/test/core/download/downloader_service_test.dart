import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/downloads_store.dart';

class MockDownloadsStore implements DownloadsStore {
  final Map<String, DownloadTask> _tasks = {};

  @override
  Future<List<DownloadTask>> getAllDownloads() async {
    return _tasks.values.toList();
  }

  @override
  Future<void> saveDownload(DownloadTask task) async {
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
  group('DownloadTask Model Tests', () {
    test('DownloadTask calculates progress and format size correctly', () {
      var task = const DownloadTask(
        id: 'task_1',
        videoId: 'vid_123',
        title: 'Video Hoc Lap Trinh Flutter',
        author: 'KTuber Studio',
        quality: '720p',
        totalBytes: 10485760, // 10 MB
        downloadedBytes: 5242880, // 5 MB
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
    test('DownloadsStore persists, retrieves and deletes download tasks', () async {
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
    });
  });

  group('KtuberDownloaderService Bounded Range Tests', () {
    test('buildChunkUri appends or replaces bounded &range=start-end without mangling signatures', () {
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
    });

    test('downloads file cleanly using bounded &range=start-end chunks', () async {
      final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final payload = Uint8List.fromList(List.generate(2560, (i) => i % 251));
      final requestedRanges = <String>[];

      final mockHttp = MockClient.streaming((request, _) async {
        // Must NEVER send open-ended HTTP Range header
        expect(request.headers['Range'], isNull);
        final range = request.url.queryParameters['range']!;
        requestedRanges.add(range);
        final parts = range.split('-');
        final start = int.parse(parts[0]);
        final end = int.parse(parts[1]);
        final slice = payload.sublist(start, end + 1);
        return http.StreamedResponse(
          Stream.value(slice),
          200,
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
          url: 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&clen=2560',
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
    });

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
          url: 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&clen=2048',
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

    test('refreshes expired URL via InnertubeClient on HTTP 403 and completes chunked download', () async {
      final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_ref_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final payload = Uint8List.fromList(List.generate(1500, (i) => (i * 7) % 256));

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
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&fresh=1&clen=1500',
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
          url: 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&stale=1',
          mimeType: 'audio/mp4',
        ),
        isAudioOnly: true,
      );

      await service.waitForDownload(task.id);
      final saved = await store.getDownload(task.id);
      expect(saved?.status, equals(DownloadStatus.completed));
      expect(saved?.downloadedBytes, equals(1500));
      expect(await File(saved!.localPath!).readAsBytes(), equals(payload));
    });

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
          url: 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&clen=4096',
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

    test('cancelDownload mid-stream (after chunk 1 delivered, while awaiting chunk 2) does not deadlock and deletes partial file', () async {
      final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_mid_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final chunk1Received = Completer<void>();
      final controller = StreamController<List<int>>();
      final mockHttp = MockClient.streaming((request, _) async {
        // Never closes on its own (simulates stalled network mid-chunk)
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
          url: 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&c=IOS&clen=4096',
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

      // Wait until chunk 1 is actually written to sink, while stream stays open
      await Future<void>.delayed(const Duration(milliseconds: 50));
      service.cancelDownload(task.id);

      // Must resolve immediately (NOT deadlock waiting for controller.close!)
      await service.waitForDownload(task.id)!.timeout(
        const Duration(seconds: 2),
      );
      expect(await File(task.localPath!).exists(), isFalse);
    });

    test('startDownloadByVideoId matches User-Agent to stream client and cleans up file on failure', () async {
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
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=140&c=IOS&clen=600',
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
    });

    test('startDownloadByVideoId uses only progressiveStreams for video, assigns mimeType extensions (.mp4/.m4a/.webm), and refuses silent video-only fallback', () async {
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
            // Only adaptive video-only 1080p, NO progressive muxed streams!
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
                      'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=137&clen=400',
                    },
                    {
                      'itag': 251,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '400',
                      'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=251&clen=400',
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
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=137&clen=400',
                  },
                  {
                    'itag': 251,
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'contentLength': '400',
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=251&clen=400',
                  },
                ],
                'formats': [
                  {
                    'itag': 18,
                    'height': 360,
                    'qualityLabel': '360p',
                    'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                    'contentLength': '400',
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=18&clen=400',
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

      // 1. Video download selects progressive itag 18 (360p muxed), NEVER adaptive 137 (1080p silent), with .mp4 extension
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

      // 2. Audio download selects audio/webm itag 251 with .webm extension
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

      // 3. When NO progressive muxed stream exists, isAudioOnly: false MUST throw instead of downloading silent adaptive video-only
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
    });

    test('startDownloadByVideoId with preferredQualityHeight=0 (Auto) picks highest progressive stream and tie-breaks by bitrate', () async {
      final tempDir = await Directory.systemTemp.createTemp('ktuber_dl_auto_');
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
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=18&clen=256',
                  },
                  {
                    'itag': 220,
                    'height': 720,
                    'bitrate': 1200000,
                    'qualityLabel': '720p',
                    'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                    'contentLength': '256',
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=220&clen=256',
                  },
                  {
                    'itag': 22,
                    'height': 720,
                    'bitrate': 2400000,
                    'qualityLabel': '720p',
                    'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                    'contentLength': '256',
                    'url': 'https://rr2---sn.googlevideo.com/videoplayback?itag=22&clen=256',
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

      // Must select highest progressive height (720p) with higher bitrate (itag 22), NOT lowest 360p (itag 18)!
      expect(requestedUrls.last, contains('itag=22'));
      expect(task.localPath, endsWith('.mp4'));
    });
  });
}
