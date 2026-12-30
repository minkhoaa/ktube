import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

import 'player_service_test.dart' show FakeKtuberPlayerBackend;

VideoItem clip(String id) => VideoItem(
  id: id,
  title: 'Clip $id',
  author: 'Artist',
  duration: '1:00',
  thumbnailUrl: '',
);

class _Client extends InnertubeClient {
  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async =>
      WatchNextResponse(
        videoId: videoId,
        title: videoId,
        description: '',
        channelId: '',
        channelTitle: '',
        relatedVideos: [clip('related')],
      );
}

class QueueFixture {
  final backend = FakeKtuberPlayerBackend();
  late final ProviderContainer scope;
  PlayerNotifier get player => scope.read(playerProvider.notifier);
  String? get current => scope.read(playerProvider).currentVideo?.id;
  Map<String, dynamic> get lastPlay =>
      backend.calls.lastWhere((call) => call.method == 'playVideo').args;

  QueueFixture({
    bool renderWatchFrame = true,
    List<Override> overrides = const [],
  }) {
    backend.renderWatchFrameOnPlay = renderWatchFrame;
    final service = KtuberPlayerService(backend: backend);
    final client = _Client();
    scope = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
        ...overrides,
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(scope.dispose);
  }

  void status(String status) =>
      backend.emit('main', 'state', {'status': status});
  void progress(int ms) =>
      backend.emit('main', 'progress', {
        'positionMs': ms, 'durationMs': 60000, 'confirmedPositionMs': ms,
      });
}
