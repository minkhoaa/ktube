import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/storage/downloads_store.dart';

import '../player/queue_fixture.dart' show clip;

class _Client extends InnertubeClient {
  _Client(this.audio);
  final List<StreamFormat> audio;

  @override
  Future<StreamManifest> getPlayerManifestWithOptions(
    String videoId, {
    bool isShort = false,
    bool forceRefresh = false,
  }) async => StreamManifest(
    videoId: videoId,
    audioStreams: audio,
    videoStreams: const [],
    progressiveStreams: const [],
  );
}

StreamFormat audio(String path, {int bitrate = 128000, String? track}) =>
    StreamFormat(
      itag: 140,
      mimeType: 'audio/mp4',
      url: 'https://test.invalid/$path',
      contentLength: 3,
      bitrate: bitrate,
      audioTrack: track == null
          ? null
          : AudioTrack(id: track, displayName: track),
    );

void main() {
  for (final (reason, variants) in [
    ('different bitrate', [audio('fresh', bitrate: 96000)]),
    ('unexpected track', [audio('fresh', track: 'ja.1')]),
    ('ambiguous identity', [audio('first'), audio('second')]),
  ]) {
    test(
      '403 refresh rejects $reason and preserves the original file',
      () async {
        final dir = await Directory.systemTemp.createTemp('refresh');
        addTearDown(() => dir.delete(recursive: true));
        final store = LocalDownloadsStore(directoryProvider: () async => dir);
        final client = _Client(variants);
        addTearDown(client.dispose);
        final requests = <String>[];
        final service = KtuberDownloaderService(
          store: store,
          directoryProvider: () async => dir,
          innertubeClient: client,
          httpClient: MockClient((request) async {
            requests.add(request.url.path);
            return switch (request.url.path) {
              '/old' => http.Response.bytes([1, 2, 3], 200),
              '/expired' => http.Response('', 403),
              _ => http.Response.bytes([4, 5, 6], 200),
            };
          }),
        );
        final video = clip('test');
        final original = await service.startDownload(
          video: video,
          format: audio('old'),
          isAudioOnly: true,
        );
        await service.waitForDownload(original.id);
        final replacement = await service.startDownload(
          video: video,
          format: audio('expired'),
          isAudioOnly: true,
          replaceId: original.id,
        );
        await service.waitForDownload(replacement.id);
        expect(requests, ['/old', '/expired']);
        final failed = await store.getDownload(replacement.id);
        expect(failed?.status, DownloadStatus.failed);
        expect(failed?.downloadedBytes, 0);
        expect(await File(replacement.localPath!).exists(), isFalse);
        expect((await store.getDownload(original.id))?.isCompleted, isTrue);
        expect(await File(original.localPath!).readAsBytes(), [1, 2, 3]);
      },
    );
  }
}
