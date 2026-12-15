import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'player_service_test.dart' show FakeKtuberPlayerBackend;
import 'queue_fixture.dart' show clip;

const json3 =
    '''{"events":[{"tStartMs":3000,"dDurationMs":500,"segs":[{"utf8":"Last"}]},
  {"tStartMs":1000,"dDurationMs":1000,"segs":[{"utf8":"Xin "},{"utf8":"chào"}]},
  {"tStartMs":2500,"segs":[{"utf8":"\\n"}]}]}''';

void main() {
  test(
    'JSON3 joins segments, sorts cues and binary search respects gaps and ends',
    () {
      final lines = CaptionLine.parse(json3);
      CaptionLine? at(int ms) =>
          findActiveCaption(lines, Duration(milliseconds: ms));
      expect(lines, hasLength(2));
      expect(at(999), isNull);
      expect(at(1000)?.text, 'Xin chào');
      expect(at(1999)?.text, 'Xin chào');
      expect(at(2000), isNull);
      expect(at(3000)?.text, 'Last');
      expect(at(3500), isNull);
      expect(findActiveCaption([], Duration.zero), isNull);
    },
  );

  test('large JSON3 HTTP responses parse off the UI isolate', () async {
    final client = InnertubeClient(
      httpClient: MockClient(
        (request) async => http.Response(
          '${' ' * 40000}$json3',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    final lines = await client.fetchCaptionLines(
      'https://example.org/captions?fmt=json3',
    );
    expect(lines.first.text, 'Xin chào');
  });

  test('WebVTT, SRT and timed XML have the same timing and markup cleanup', () {
    for (final text in [
      'WEBVTT\n\n00:01.000 --> 00:03.000 align:start\n<b>Hi</b>',
      '1\n00:00:01,000 --> 00:00:03,000\nHi',
      '<text start="1" dur="2">Hi</text>',
    ]) {
      final line = CaptionLine.parse(text).single;
      expect(line.text, 'Hi');
      expect(line.start.inSeconds, 1);
      expect(line.duration.inSeconds, 2);
    }
  });

  test(
    'CC cache avoids duplicate HTTP, retries empty cues and restores preferences across videos',
    () async {
      final dir = await Directory.systemTemp.createTemp('ktuber-caption');
      addTearDown(() => dir.delete(recursive: true));
      SettingsStore store() =>
          SettingsStore(directoryProvider: () async => dir);
      final gets = <String>[];
      final client = InnertubeClient(
        httpClient: MockClient((request) async {
          if (request.method == 'POST') return http.Response('{}', 200);
          gets.add(request.url.path);
          return http.Response(
            gets.length == 1 ? '' : json3,
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final backend = FakeKtuberPlayerBackend()
        ..onPlayVideo = (_, id) async => BackendPlayResult(
          videoId: id,
          captionTracks: [
            for (final lang in ['en', 'vi'])
              CaptionTrack(
                languageCode: lang,
                name: lang,
                url: 'https://example.org/$id/$lang?fmt=json3',
              ),
          ],
        );
      final service = KtuberPlayerService(backend: backend);
      final scope = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(store()),
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(scope.dispose);
      final player = scope.read(playerProvider.notifier);
      await player.playVideo(clip('A'));
      final vi = scope.read(playerProvider).captionTracks.last;
      await player.selectCaptionTrack(vi);
      expect(scope.read(playerProvider).captionError?.track, vi);
      await player.selectCaptionTrack(vi);
      expect(scope.read(playerProvider).captionError, isNull);
      await player.selectCaptionTrack(null);
      await player.selectCaptionTrack(vi);
      expect(gets, ['/A/vi', '/A/vi']);
      expect(scope.read(playerProvider).captionLines.first.text, 'Xin chào');
      scope.read(settingsProvider.notifier).setCaptionFontScale(1.25);
      final saved = SettingsState.fromMap(await store().load());
      expect(saved.captionsEnabled, isTrue);
      expect(saved.captionLanguageCode, 'vi');
      expect(saved.captionFontScale, 1.25);
      await player.playVideo(clip('B'));
      await Future<void>.delayed(Duration.zero);
      expect(
        scope.read(playerProvider).selectedCaptionTrack?.languageCode,
        'vi',
      );
      expect(gets.last, '/B/vi');
      await player.selectCaptionTrack(null);
      await player.playVideo(clip('C'));
      expect(scope.read(playerProvider).selectedCaptionTrack, isNull);
      await store().load();
    },
  );
}
