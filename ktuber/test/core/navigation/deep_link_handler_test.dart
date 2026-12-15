import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/navigation/deep_link_handler.dart';

void main() {
  const id = 'dQw4w9WgXcQ';

  for (final raw in [
    'youtube.com/watch?v=$id',
    'https://www.youtube.com/watch?feature=shared&v=$id',
    'http://m.youtube.com/watch?v=$id',
    'https://youtu.be/$id?si=abc',
    'https://youtube.com/live/$id',
    'youtube.com/embed/$id',
    'Check out https://youtu.be/$id',
    'Shared: (https://youtu.be/$id). More text',
  ]) {
    test('video: $raw', () {
      final link = parseYouTubeUrl(raw)!;
      expect(link.type, YouTubeLinkType.video);
      expect(link.id, id);
      expect(link.start, Duration.zero);
    });
  }

  test('numeric and compound timestamps; watch preserves playlist context', () {
    final link = parseYouTubeUrl(
      'https://youtube.com/watch?v=$id&list=PL_1&t=1m30s',
    )!;
    expect(link.type, YouTubeLinkType.video);
    expect(link.id, id);
    expect(link.playlistId, 'PL_1');
    expect(link.start.inSeconds, 90);
    expect(parseYouTubeUrl('youtu.be/$id?t=90')!.start.inSeconds, 90);
    expect(parseYouTubeUrl('youtu.be/$id?t=1h2m3s')!.start.inSeconds, 3723);
    expect(parseYouTubeUrl('youtu.be/$id?t=-10')!.start, Duration.zero);
  });

  for (final (path, type, target) in [
    ('shorts/$id', YouTubeLinkType.shorts, id),
    ('channel/UC_abc-123', YouTubeLinkType.channel, 'UC_abc-123'),
    ('@handle.test', YouTubeLinkType.channel, '@handle.test'),
    ('playlist?list=PL_1', YouTubeLinkType.playlist, 'PL_1'),
  ]) {
    test('target: $path', () {
      final link = parseYouTubeUrl('https://youtube.com/$path')!;
      expect(link.type, type);
      expect(link.id, target);
    });
  }

  test('ignores malformed, unsupported and lookalike URLs', () {
    for (final raw in [
      '',
      'hello',
      'https://example.org/watch?v=$id',
      'https://notyoutube.com/watch?v=$id',
      'https://youtube.com.invalid/watch?v=$id',
      'https://evil.com/https://youtu.be/$id',
      'ftp://youtu.be/$id',
      'youtube.com/watch',
      'youtu.be/',
      'youtu.be/bad',
      'youtube.com/shorts/%FF',
      'youtube.com/@',
      'youtube.com/channel/nope',
      'youtube.com/playlist?list=',
      'youtube.com/feed/trending',
    ]) {
      expect(parseYouTubeUrl(raw), isNull, reason: raw);
    }
  });

  test(
    'channel handles resolve to a browse ID before requesting the channel',
    () async {
      final requests = <String>[];
      final client = InnertubeClient(
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body);
          requests.add(body['url'] ?? body['browseId']);
          return http.Response(
            body['url'] != null
                ? '{"endpoint":{"browseEndpoint":{"browseId":"UC123"}}}'
                : '{"metadata":{"channelMetadataRenderer":{"title":"Channel"}}}',
            200,
          );
        }),
      );
      await client.fetchChannel('@handle');
      expect(requests, ['https://www.youtube.com/@handle', 'UC123']);
    },
  );
}
