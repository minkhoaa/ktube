import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/auth/providers/incognito_mode_provider.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/autoplay_countdown_overlay.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

import '../../core/player/player_service_test.dart'
    show FakeKtuberPlayerBackend;
import '../../core/player/queue_fixture.dart' show clip;

WatchNextResponse _next(
  String id,
  String? target, {
  List<VideoItem> related = const [],
}) => WatchNextResponse(
  videoId: id,
  title: 'Current',
  description: '',
  channelId: '',
  channelTitle: '',
  autoplayVideoId: target,
  relatedVideos: related,
);

class _Session extends StateNotifier<AuthState> implements AuthNotifier {
  _Session() : super(const AuthState());
  void login(int revision, {String? page}) => state = AuthState(
    isLoggedIn: true,
    sessionRevision: revision,
    activePageId: page,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends InnertubeClient {
  Future<WatchNextResponse> Function(String) respond = (id) async =>
      _next(id, 'MUSIC_B', related: [clip('NEWS_A'), clip('MUSIC_B')]);
  int failedPages = 0;

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) => respond(videoId);

  @override
  Future<PlaylistDetail> fetchPlaylistPage(
    String playlistId, {
    String? continuation,
  }) async {
    if (continuation != null) {
      failedPages++;
      throw StateError('page unavailable');
    }
    return PlaylistDetail(
      id: playlistId,
      title: 'Linked',
      author: '',
      videos: [clip('SELF'), clip('LAST')],
      continuationToken: 'more',
    );
  }
}

class _DelayedBackend extends FakeKtuberPlayerBackend {
  final accepted = Completer<bool>();

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    await super.prefetchWatchCandidates(videoIds);
    return accepted.future;
  }
}

class _Fixture {
  final FakeKtuberPlayerBackend backend;
  final client = _Client();
  final session = _Session();
  late final ProviderContainer scope;
  PlayerNotifier get player => scope.read(playerProvider.notifier);
  String? get current => scope.read(playerProvider).currentVideo?.id;
  UpNextCountdownState? get countdown => scope.read(autoplayCountdownProvider);
  Iterable<List<String>> get warmed => backend.calls
      .where((call) => call.method == 'prefetchWatch')
      .map((call) => call.args['videoIds'] as List<String>);

  _Fixture({FakeKtuberPlayerBackend? backend})
    : backend = backend ?? FakeKtuberPlayerBackend() {
    this.backend.renderWatchFrameOnPlay = true;
    final service = KtuberPlayerService(backend: this.backend);
    scope = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
        authProvider.overrideWith((ref) => session),
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(scope.dispose);
  }

  Future<void> start(WidgetTester tester) async {
    await player.playVideo(clip('SELF'));
    backend.emit('main', 'state', {'status': 'playing'});
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> complete(WidgetTester tester) async {
    backend.emit('main', 'state', {'status': 'completed'});
    await tester.pump();
  }
}

void main() {
  testWidgets(
    'manual Next, countdown, Play Now and prefetch agree without changing display order',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      expect(f.warmed.single, ['MUSIC_B', 'NEWS_A']);
      expect(
        f.scope
            .read(playerProvider)
            .watchNextData!
            .relatedVideos
            .map((v) => v.id),
        ['NEWS_A', 'MUSIC_B'],
      );
      await f.complete(t);
      expect(f.countdown?.nextVideo.title, 'Clip MUSIC_B');
      f.player.playUpNext();
      await t.pump();
      expect(f.current, 'MUSIC_B');
      await f.start(t);
      await f.player.skipNext();
      expect(f.current, 'MUSIC_B');
    },
  );

  for (final enabled in [true, false]) {
    testWidgets(
      'Watch, Miniplayer, PiP and countdown agree: ${enabled ? 'ID only' : 'self only'}',
      (t) async {
        bool? pipNext;
        const channel = MethodChannel('com.ktuber/system_player');
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          if (call.method == 'setAutoPipEnabled') {
            pipNext = call.arguments['next'];
          }
          return false;
        });
        final f = _Fixture();
        f.client.respond = (id) async => enabled
            ? _next(id, 'UNLISTED')
            : _next(id, id, related: [clip(id)]);
        await f.start(t);
        expect(pipNext, enabled);
        expect(f.player.canSkipNext, enabled);
        for (final watch in [true, false]) {
          f.scope.read(playerExpandedProvider.notifier).state = watch;
          await t.pumpWidget(
            UncontrolledProviderScope(
              container: f.scope,
              child: MaterialApp(
                home: Scaffold(
                  body: watch
                      ? VideoPlayerView(onCollapse: () {})
                      : const MiniplayerView(),
                ),
              ),
            ),
          );
          await t.pump();
          final next = t.widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Video tiếp theo',
            ),
          );
          expect(next.onPressed != null, enabled);
        }
        await t.pumpWidget(const SizedBox());
        await f.complete(t);
        expect(f.countdown?.nextVideo.id, enabled ? 'UNLISTED' : null);
        await t.pump(const Duration(seconds: 6));
        expect(f.current, enabled ? 'UNLISTED' : 'SELF');
        if (!enabled) expect(f.warmed, isEmpty);
      },
    );
  }

  testWidgets('Shorts shelf cannot outrank a Watch video', (t) async {
    final f = _Fixture();
    f.client.respond = (id) async => _next(
      id,
      null,
      related: [clip('SHORT').withChannel(short: true), clip('VOD')],
    );
    await f.start(t);
    expect(f.warmed.single, ['VOD']);
    await f.complete(t);
    expect(f.countdown?.nextVideo.id, 'VOD');
    f.player.cancelAutoplay();
  });

  testWidgets(
    'queue supersedes countdown; only manual Next falls through at queue end',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      await f.complete(t);
      expect(f.countdown, isNotNull);
      f.scope.read(playbackQueueProvider.notifier).playNext(clip('QUEUE'));
      expect(f.countdown, isNull);
      f.player.playUpNext();
      await t.pump();
      expect(f.current, 'SELF');
      expect(f.warmed.last, ['QUEUE', 'MUSIC_B']);
      f.player.handlePlaybackCompleted();
      await t.pump();
      expect(f.current, 'QUEUE');
      await f.complete(t);
      await t.pump(const Duration(seconds: 6));
      expect(f.current, 'QUEUE');
      expect(f.countdown, isNull);
      await f.player.skipNext();
      expect(f.current, 'MUSIC_B');
    },
  );

  testWidgets(
    'failed linked continuation never falls through to the server target',
    (t) async {
      final f = _Fixture();
      await f.player.playLinkedVideo(
        'SELF',
        Duration.zero,
        playlistId: 'PL',
        playlistIndex: 0,
      );
      await t.pump();
      await f.player.skipNext();
      await t.pump();
      expect(f.current, 'LAST');
      expect(
        f.scope.read(playerProvider).watchNextData?.autoplayVideoId,
        'MUSIC_B',
      );
      await f.complete(t);
      await t.pump(const Duration(seconds: 6));
      expect(f.client.failedPages, 1);
      expect(f.countdown, isNull);
      await f.player.skipNext();
      expect(f.client.failedPages, 2);
      expect(f.scope.read(playbackQueueProvider).needsLinkedPage, isTrue);
      expect(f.current, 'LAST');
    },
  );

  for (final change in ['login', 'account', 'brand', 'incognito', 'country']) {
    testWidgets(
      '$change revokes countdown and prefetch without cancelling new owner',
      (t) async {
        final f = _Fixture();
        if (change != 'login') f.session.login(1);
        f.scope.read(playerExpandedProvider.notifier).state = true;
        await f.start(t);
        await f.complete(t);
        await t.pump(const Duration(seconds: 4));
        expect(f.countdown?.secondsRemaining, 1);
        expect(f.scope.read(watchStandbyCandidatesProvider)?.ids, {'MUSIC_B'});
        final fresh = Completer<WatchNextResponse>();
        f.client.respond = (_) => fresh.future;
        switch (change) {
          case 'login':
          case 'account':
            f.session.login(2);
          case 'brand':
            f.session.login(1, page: 'other');
          case 'incognito':
            f.scope.read(incognitoModeProvider.notifier).state = true;
          case 'country':
            f.scope.read(requestCountryProvider.notifier).state = 'JP';
        }
        expect(f.countdown, isNull);
        expect(f.scope.read(watchStandbyCandidatesProvider), isNull);
        expect(f.player.canSkipNext, isFalse);
        f.player.playUpNext();
        await t.pump(const Duration(seconds: 2));
        expect(f.current, 'SELF');
        fresh.complete(_next('SELF', 'FRESH'));
        await t.pump();
        expect(f.countdown?.secondsRemaining, 5);
        expect(f.countdown?.nextVideo.id, 'FRESH');
        expect(f.warmed.last, ['FRESH']);
        await t.pump(const Duration(seconds: 5));
        expect(f.current, 'FRESH');
      },
    );
  }

  testWidgets(
    'late previous login response and refresh cannot undo explicit cancellation',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      await f.complete(t);
      f.player.cancelAutoplay();
      final stale = Completer<WatchNextResponse>();
      f.client.respond = (_) => stale.future;
      f.session.login(1);
      f.client.respond = (id) async => _next(id, 'FRESH');
      f.session.login(2);
      await t.pump();
      stale.complete(_next('SELF', 'STALE'));
      await t.pump();
      expect(
        f.scope.read(playerProvider).watchNextData?.autoplayVideoId,
        'FRESH',
      );
      expect(f.countdown, isNull);
      await t.pump(const Duration(seconds: 6));
      expect(f.current, 'SELF');
    },
  );

  testWidgets('stale Play Now button cannot accept a replacement countdown', (
    t,
  ) async {
    final f = _Fixture();
    await f.start(t);
    await f.complete(t);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: f.scope,
        child: const MaterialApp(
          home: Scaffold(body: AutoplayCountdownOverlay()),
        ),
      ),
    );
    final stale = t.widget<FilledButton>(find.byType(FilledButton)).onPressed!;
    f.client.respond = (id) async => _next(id, 'FRESH');
    f.session.login(1);
    await t.pump();
    expect(f.countdown?.nextVideo.id, 'FRESH');
    stale();
    expect(f.current, 'SELF');
    await t.tap(find.text('Phát ngay'));
    await t.pump();
    expect(f.current, 'FRESH');
  });

  testWidgets(
    'late native prefetch acknowledgement cannot republish a revoked standby hint',
    (t) async {
      final backend = _DelayedBackend();
      final f = _Fixture(backend: backend);
      f.scope.read(playerExpandedProvider.notifier).state = true;
      await f.start(t);
      expect(f.warmed.single.first, 'MUSIC_B');
      f.client.respond = (id) async => _next(id, null);
      f.session.login(1);
      backend.accepted.complete(true);
      await t.pump();
      expect(f.scope.read(watchStandbyCandidatesProvider), isNull);
      expect(f.player.canSkipNext, isFalse);
    },
  );

  testWidgets('Shorts ownership revokes Play Now and expiry', (t) async {
    final f = _Fixture();
    await f.start(t);
    await f.complete(t);
    expect(f.countdown, isNotNull);
    f.scope.read(playbackOwnerProvider.notifier).state = PlaybackOwner.shorts;
    expect(f.countdown, isNull);
    f.player.playUpNext();
    await t.pump(const Duration(seconds: 6));
    expect(f.current, 'SELF');
  });
}
