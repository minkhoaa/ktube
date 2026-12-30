import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/user_library_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';

typedef _Page = PagedResult<RemotePlaylistSummary>;
RemotePlaylistSummary _summary(String id) =>
    RemotePlaylistSummary(playlistId: id, title: id);

class _Client extends InnertubeClient {
  final cursors = <String?>[];
  final creation = Completer<String>();
  final additions = <(String, String)>[];
  final creations = <String>[];
  final ratings = <VideoRating>[];

  @override
  Future<void> rateVideo(String videoId, VideoRating rating) async {
    ratings.add(rating);
  }

  @override
  Future<void> addVideoToRemotePlaylist(
    String playlistId,
    String videoId,
  ) async {
    additions.add((playlistId, videoId));
  }

  final detailCursors = <String?>[];
  final responses = <String?>[];

  @override
  Future<String> createRemotePlaylist(
    String title, {
    List<String> videoIds = const [],
    String privacyStatus = 'PRIVATE',
  }) {
    creations.add(title);
    return creation.future;
  }

  Future<_Page> Function(String?) enumerate = (_) async =>
      _Page(items: [_summary('new')]);

  @override
  Future<_Page> fetchUserPlaylistsPage({String? continuation}) {
    cursors.add(continuation);
    return enumerate(continuation);
  }

  @override
  Future<PlaylistDetail> fetchPlaylistPage(
    String playlistId, {
    String? continuation,
  }) async {
    if (playlistId == 'paged') detailCursors.add(continuation);
    return PlaylistDetail(
      id: playlistId,
      continuationToken: playlistId == 'paged' ? responses.removeAt(0) : null,
      title: 'private',
      author: 'A',
      videos: [
        VideoItem(
          id: playlistId == 'paged' ? 'page-$continuation' : 'A-$playlistId',
          title: 'A',
          author: 'A',
          duration: '',
          thumbnailUrl: '',
        ),
      ],
    );
  }
}

void main() {
  late Directory dir;
  late _Client client;
  late UserPlaylistsNotifier lists;
  late JsonPlaylistsStore store;
  late int transactions;
  Future<void> Function()? beforeRead;

  Future<void> seed(String id) => store.mergeRemotePlaylist(
    UserPlaylist(
      id: 'yt_$id',
      title: id,
      isDefault: false,
      remoteId: id,
      isRemote: true,
      videoIds: ['cached'],
      remoteVideoIds: {'cached'},
    ),
  );

  setUp(() async {
    transactions = 0;
    dir = await Directory.systemTemp.createTemp('playlist-reconcile');
    store = JsonPlaylistsStore(
      directoryProvider: () async {
        transactions++;
        await beforeRead?.call();
        return dir;
      },
    );
    client = _Client()..setAuthCredentials(cookie: 'SID=A', sapisid: 'a');
    lists = UserPlaylistsNotifier(store, client);
    await lists.loadPlaylists();
  });
  tearDown(() async {
    beforeRead = null;
    lists.dispose();
    client.dispose();
    await dir.delete(recursive: true);
  });

  test(
    '100 summaries across two pages plus WL/LL use one registry transaction',
    () async {
      await seed('last');
      await seed('gone');
      await seed('edited');
      await store.addVideoToPlaylist('yt_edited', 'offline');
      client.enumerate = (cursor) async => cursor == null
          ? _Page(
              items: List.generate(99, (i) => _summary('p$i')),
              continuationToken: 'next',
            )
          : _Page(items: [_summary('last')]);
      transactions = 0;
      await lists.syncFromYouTube();
      expect(client.cursors, [null, 'next']);
      expect(transactions, 1);
      final disk = {
        for (final list in await store.getAllPlaylists()) list.id: list,
      };
      expect(disk.length, 103);
      expect(disk['yt_last']!.videoIds, ['cached']);
      expect(disk['yt_edited']!.videoIds, contains('offline'));
      expect(disk['yt_gone'], isNull);
      expect(disk['watch_later']!.videoIds, ['A-WL']);
      expect(disk['liked_videos']!.videoIds, ['A-LL']);
    },
  );

  test('account switch revokes remote lists before storage cleanup', () async {
    await lists.syncFromYouTube();
    await seed('private');
    final local = await store.createPlaylist('local');
    await lists.loadPlaylists();
    expect(lists.state.any((p) => p.isRemote), isTrue);
    final gate = Completer<void>();
    beforeRead = () => gate.future;
    client.setAuthCredentials(cookie: 'SID=B', sapisid: 'b');
    final clear = lists.clearRemotePlaylists();
    expect(lists.state.any((p) => p.isRemote), isFalse);
    expect(lists.state.map((p) => p.id), contains(local.id));
    expect(lists.state.expand((p) => p.videoIds), isNot(contains('A-LL')));
    gate.complete();
    await clear;
  });

  test(
    'same-account reconciliation cannot reverse a committed unlike',
    () async {
      await lists.syncFromYouTube();
      final entered = Completer<void>();
      final release = Completer<void>();
      beforeRead = () {
        beforeRead = null;
        entered.complete();
        return release.future;
      };
      final toggle = lists.toggleVideoInPlaylist('liked_videos', 'A-LL');
      await entered.future;
      final refresh = lists.syncFromYouTube();
      await pumpEventQueue();
      release.complete();
      await Future.wait([toggle, refresh]);
      expect(
        lists.state.firstWhere((p) => p.id == 'liked_videos').videoIds,
        contains('A-LL'),
      );
      expect(client.ratings, [VideoRating.removelike]);
    },
  );

  for (final revoke in [false, true]) {
    test(
      'overlapping Library refresh ${revoke ? "revokes on logout" : "preserves same-account add and create"}',
      () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        final inventory = Completer<_Page>();
        client.enumerate = (_) => inventory.future;
        beforeRead = () {
          beforeRead = null;
          entered.complete();
          return release.future;
        };
        final add = lists.addVideoToPlaylist('watch_later', 'pending');
        await entered.future;
        final create = lists.createPlaylist('new list');
        expect(client.creations, ['new list']);
        final refresh = lists.syncFromYouTube();
        final check = revoke
            ? expectLater(create, throwsStateError)
            : expectLater(create, completion(isA<UserPlaylist>()));
        final cleanup = revoke
            ? lists.clearRemotePlaylists()
            : Future<void>.value();
        if (revoke) client.setAuthCredentials();
        release.complete();
        client.creation.complete('PL_created');
        await Future.wait([add, check, cleanup]);
        inventory.complete(_Page(items: [_summary('old')]));
        await refresh;
        expect(client.additions, revoke ? isEmpty : [('WL', 'pending')]);
        for (final snapshot in [lists.state, await store.getAllPlaylists()]) {
          expect(snapshot.any((list) => list.id == 'yt_PL_created'), !revoke);
          if (!revoke) {
            expect(
              snapshot.firstWhere((p) => p.id == 'watch_later').videoIds,
              contains('pending'),
            );
          }
        }
      },
    );
  }

  for (final operation in [
    'WL',
    'custom',
    'toggle',
    'remove',
    'rename',
    'delete',
  ]) {
    test('deferred $operation cannot dispatch under another account', () async {
      final requests = <http.Request>[];
      final remote = InnertubeClient(
        httpClient: MockClient((req) async {
          requests.add(req);
          return http.Response('{}', 200);
        }),
      )..setAuthCredentials(cookie: 'SID=A', sapisid: 'A');
      addTearDown(remote.dispose);
      await seed('mix');
      final notifier = UserPlaylistsNotifier(store, remote);
      addTearDown(notifier.dispose);
      await notifier.loadPlaylists();
      final entered = Completer<void>();
      final release = Completer<void>();
      beforeRead = () {
        beforeRead = null;
        entered.complete();
        return release.future;
      };
      final pending = switch (operation) {
        'WL' => notifier.addVideoToPlaylist('watch_later', 'v'),
        'toggle' => notifier.toggleVideoInPlaylist('liked_videos', 'v'),
        'remove' => notifier.removeVideoFromPlaylist('yt_mix', 'cached'),
        'rename' => notifier.renamePlaylist('yt_mix', 'new'),
        'delete' => notifier.deletePlaylist('yt_mix'),
        _ => notifier.addVideoToPlaylist('yt_mix', 'v'),
      };
      await entered.future;
      remote.setAuthCredentials(cookie: 'SID=B', sapisid: 'B');
      release.complete();
      await pending;
      await pumpEventQueue();
      expect(requests, isEmpty);
    });
  }

  for (final success in [true, false]) {
    test(
      'logout discards late creation (success: $success) and fallback',
      () async {
        final pending = lists.createPlaylist(
          'A private',
          withVideoId: 'private',
        );
        client.setAuthCredentials();
        await lists.clearRemotePlaylists();
        if (success) {
          client.creation.complete('PL_A');
        } else {
          client.creation.completeError(StateError('offline'));
        }
        await expectLater(pending, throwsStateError);
        for (final snapshot in [lists.state, await store.getAllPlaylists()]) {
          expect(snapshot.where((list) => !list.isDefault), isEmpty);
        }
      },
    );

    test(
      'account switch blocks queued creation commit (success: $success)',
      () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        beforeRead = () {
          beforeRead = null;
          entered.complete();
          return release.future;
        };
        final pending = lists.createPlaylist(
          'A private',
          withVideoId: 'private',
        );
        if (success) {
          client.creation.complete('PL_A');
        } else {
          client.creation.completeError(StateError('offline'));
        }
        await entered.future;
        client.setAuthCredentials(cookie: 'SID=B', sapisid: 'B');
        release.complete();
        await expectLater(pending, throwsStateError);
        expect(
          (await store.getAllPlaylists()).where((p) => !p.isDefault),
          isEmpty,
        );
      },
    );
  }

  test(
    'logout detaches only offline custom saves without account metadata',
    () async {
      await seed('mix');
      await seed('remoteOnly');
      await store.updatePlaylistMetadata(
        'yt_mix',
        (list) => list.copyWith(
          thumbnailUrl: 'private',
          continuationToken: 'next',
          remoteVideoCount: 12,
          setVideoIds: {'cached': 'membership'},
        ),
      );
      await store.addVideoToPlaylist(
        'yt_mix',
        'offline',
        video: const VideoItem(
          id: 'offline',
          title: 'Offline',
          author: 'Local',
          thumbnailUrl: '',
          duration: '',
        ),
      );
      await lists.clearRemotePlaylists();
      final saved = (await store.getAllPlaylists())
          .where((p) => !p.isDefault)
          .single;
      expect(saved.id, isNot(startsWith('yt_')));
      expect(saved.title, isNot('mix'));
      expect(saved.videoIds, ['offline']);
      expect(saved.entries.keys, ['offline']);
      expect(saved.entries['offline']!.title, 'Offline');
      expect(saved.remoteId, isNull);
      expect(saved.isRemote, isFalse);
      expect(saved.remoteVideoCount, isNull);
      expect(saved.thumbnailUrl, isNull);
      expect(saved.remoteVideoIds, isEmpty);
      expect(saved.setVideoIds, isEmpty);
      expect(saved.continuationToken, isNull);
    },
  );

  for (final terminal in [null, 'b', 'a']) {
    test(
      'detail clears terminal cursor $terminal; summary keeps active cursor',
      () async {
        await seed('paged');
        await lists.loadPlaylists();
        client.responses.addAll(['a', 'b', terminal]);
        await lists.syncPlaylistVideos('yt_paged');
        client.enumerate = (_) async => _Page(items: [_summary('paged')]);
        await lists.syncFromYouTube();
        UserPlaylist paged() =>
            lists.state.firstWhere((p) => p.id == 'yt_paged');
        expect(paged().continuationToken, 'a');
        await lists.syncPlaylistVideos('yt_paged', loadMore: true);
        expect(paged().continuationToken, 'b');
        await lists.syncPlaylistVideos('yt_paged', loadMore: true);
        await lists.loadPlaylists();
        expect(paged().continuationToken, isNull);
        expect(paged().videoIds, ['page-null', 'page-a', 'page-b']);
        await lists.syncPlaylistVideos('yt_paged', loadMore: true);
        expect(client.detailCursors, [null, 'a', 'b']);
      },
    );
  }

  for (final mode in ['error', 'repeat', 'limit']) {
    test('incomplete enumeration ($mode) cannot prune', () async {
      await seed('keep');
      client.enumerate = (cursor) async {
        if (cursor != null && mode == 'error') throw StateError('page two');
        return _Page(
          items: [_summary('first')],
          continuationToken: mode == 'limit'
              ? 'page-${client.cursors.length}'
              : 'same',
        );
      };
      if (mode == 'error') {
        await expectLater(lists.syncFromYouTube(), throwsStateError);
      } else {
        await lists.syncFromYouTube();
      }
      expect(client.cursors.length, mode == 'limit' ? 10 : 2);
      expect(await store.isVideoInPlaylist('yt_keep', 'cached'), isTrue);
    });
  }

  test('FElibrary fallback is not an authoritative inventory', () async {
    await seed('keep');
    final remote = InnertubeClient(
      httpClient: MockClient((req) async {
        final id = jsonDecode(req.body)['browseId'];
        final contents = id == 'FElibrary'
            ? [
                {
                  'gridPlaylistRenderer': {
                    'playlistId': 'PLshown',
                    'title': {'simpleText': 'Shown'},
                  },
                },
              ]
            : [];
        return http.Response(jsonEncode({'contents': contents}), 200);
      }),
    )..setAuthCredentials(cookie: 'SID=A', sapisid: 'a');
    addTearDown(remote.dispose);
    final sync = UserPlaylistsNotifier(store, remote);
    addTearDown(sync.dispose);
    await sync.syncFromYouTube();
    expect(
      sync.state.map((list) => list.id),
      containsAll(['yt_PLshown', 'yt_keep']),
    );
  });

  for (final detail in [true, false]) {
    test(
      'logout cancels queued ${detail ? "detail" : "registry"} writes before disk commit',
      () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        beforeRead = () {
          beforeRead = null;
          entered.complete();
          return release.future;
        };
        final pending = detail
            ? lists.syncPlaylistVideos('watch_later')
            : lists.syncFromYouTube();
        await entered.future;
        final snapshot = store.getAllPlaylists();
        final logout = lists.clearRemotePlaylists();
        release.complete();
        await Future.wait([pending, logout]);
        for (final data in [
          await snapshot,
          await store.getAllPlaylists(),
          lists.state,
        ]) {
          expect(data.expand((list) => list.videoIds), isEmpty);
          expect(data.any((list) => list.isRemote), isFalse);
        }
      },
    );
  }

  test(
    'late A response cannot prune B or erase a concurrent local edit',
    () async {
      final lateA = Completer<_Page>();
      client.enumerate = (_) => lateA.future;
      final pending = lists.syncFromYouTube();
      await pumpEventQueue();
      await lists.clearRemotePlaylists();
      client.setAuthCredentials(cookie: 'SID=B', sapisid: 'b');
      final pageB = Completer<_Page>();
      client.enumerate = (_) => pageB.future;
      final next = lists.syncFromYouTube();
      await store.addVideoToPlaylist('watch_later', 'offline');
      pageB.complete(_Page(items: [_summary('B')]));
      await next;
      lateA.complete(_Page(items: [_summary('A')]));
      await pending;
      final disk = await store.getAllPlaylists();
      expect(disk.where((p) => p.isRemote).single.id, 'yt_B');
      expect(
        disk.firstWhere((p) => p.id == 'watch_later').videoIds,
        contains('offline'),
      );
    },
  );
}
