import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/endpoints/user_library_endpoint.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/playlist_detail.dart';
import '../../../core/innertube/models/user_playlist.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/storage/local_playlists_store.dart';
import '../../player/providers/player_provider.dart';

class UserPlaylistsNotifier extends StateNotifier<List<UserPlaylist>> {
  final LocalPlaylistsStore _store;
  final InnertubeClient? _client;
  int _accountSessionGeneration = 0;
  int _syncGeneration = 0;
  int _regionGeneration = 0;
  String? _country;
  Set<String>? _createdDuringSync;
  final Map<String, Future<void>> _inFlightPlaylistSyncs = {};

  UserPlaylistsNotifier(this._store, [this._client, this._country])
    : super(const []) {
    loadPlaylists();
  }

  final _consumedCursors = <String, Set<String>>{};

  bool Function()? _mutationOwner(bool syncRemote) {
    final client = _client;
    if (!syncRemote || client == null || !client.isAuthenticated) return null;
    return _accountOwner(client);
  }

  bool isPlaylistLoading(String playlistId) =>
      _inFlightPlaylistSyncs.containsKey(playlistId);

  final _orders = <String, Future<void>>{};

  UserPlaylist _applyVideoOrder(UserPlaylist list, List<String> order) {
    final remaining = <String, int>{};
    for (final id in list.videoIds) {
      remaining.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
    final ids = <String>[];
    for (final id in order.followedBy(list.videoIds)) {
      final count = remaining[id] ?? 0;
      if (count == 0) continue;
      ids.add(id);
      remaining[id] = count - 1;
    }
    return list.copyWith(videoIds: ids);
  }

  String? get _requestCountry {
    if (_country != null) return _country;
    try {
      return _client?.defaultGl;
    } catch (_) {
      return null;
    }
  }

  void _onCountryChanged(String country) {
    _country = country;
    _regionGeneration++;
    _inFlightPlaylistSyncs.clear();
    _consumedCursors.clear();
    _publishPlaylistsState(state);
    unawaited(_clearForeignCursors(country));
  }

  Future<void> _clearForeignCursors(String country) async {
    try {
      await _store.clearForeignCursors(country);
    } catch (error) {
      debugPrint('Cannot clear regional playlist cursors: $error');
    }
  }

  void _publishPlaylistsState(List<UserPlaylist> lists) {
    final country = _requestCountry;
    if (country != null) {
      lists = [
        for (final list in lists)
          if (list.continuationToken != null &&
              list.continuationCountry != country)
            list.copyWith(clearContinuationToken: true)
          else
            list,
      ];
    }
    if (_orders.isEmpty) {
      state = lists;
      return;
    }
    state = [
      for (final list in lists)
        if (_orders.containsKey(list.id))
          _applyVideoOrder(
            list,
            _findPlaylistById(list.id)?.videoIds ?? list.videoIds,
          )
        else
          list,
    ];
  }

  Future<void> loadPlaylists() async {
    final generation = _accountSessionGeneration;
    final latest = await _store.getAllPlaylists();
    if (!mounted || generation != _accountSessionGeneration) return;
    _publishPlaylistsState(latest);
    final country = _requestCountry;
    if (country != null &&
        latest.any(
          (list) =>
              list.continuationToken != null &&
              list.continuationCountry != country,
        )) {
      await _clearForeignCursors(country);
    }
  }

  bool Function() _accountOwner(InnertubeClient client) {
    final generation = _accountSessionGeneration;
    int? identity() {
      try {
        return client.identityEpoch;
      } catch (_) {
        return null;
      }
    }

    final epoch = identity();
    return () =>
        mounted &&
        generation == _accountSessionGeneration &&
        client.isAuthenticated &&
        identity() == epoch;
  }

  bool Function() _readOwner(InnertubeClient client) {
    final account = _accountOwner(client);
    final generation = _regionGeneration;
    int? revision() {
      try {
        return client.regionRevision;
      } catch (_) {
        return null;
      }
    }

    final region = revision();
    return () =>
        account() && generation == _regionGeneration && revision() == region;
  }

  Future<void> _reconcileRemotePlaylists(
    List<UserPlaylist> updates,
    bool Function() current, {
    Set<String> replaceVideosFor = const {},
    Set<String> authoritativeCursors = const {},
    Set<String>? keepRemoteIds,
  }) async {
    if (!current() || updates.isEmpty) return;
    final committed = await _store.reconcileRemotePlaylists(
      updates,
      canCommit: current,
      replaceVideosFor: replaceVideosFor,
      authoritativeCursors: authoritativeCursors,
      keepRemoteIds: keepRemoteIds,
    );
    if (!current()) return;
    for (final update in updates) {
      if (replaceVideosFor.contains(update.id)) {
        _consumedCursors.remove(update.id);
      }
    }
    _publishPlaylistsState(committed);
  }

  Future<void> syncFromYouTube() async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    final generation = ++_syncGeneration;
    final ownsRead = _readOwner(client);
    bool current() => generation == _syncGeneration && ownsRead();
    final created = _createdDuringSync = <String>{};
    Object? failure;
    Future<T?> load<T>(Future<T> Function() fetch) async {
      try {
        return await fetch();
      } catch (error) {
        failure ??= error;
        return null;
      }
    }

    final summaries = <String, RemotePlaylistSummary>{};
    Future<bool> enumerate() async {
      final seen = <String>{};
      String? cursor;
      for (var pageNumber = 0; pageNumber < 10 && current(); pageNumber++) {
        final page = await client.fetchUserPlaylistsPage(continuation: cursor);
        for (final item in page.items) {
          summaries[item.playlistId] = item;
        }
        if (page is LibraryShelfPage) return false;
        cursor = page.continuationToken;
        if (cursor == null) return page.items.isNotEmpty;
        if (cursor.isEmpty || !seen.add(cursor)) return false;
      }
      return false;
    }

    final (watchLater, likedVideos, complete) = await (
      load(() => client.fetchPlaylistPage('WL')),
      load(() => client.fetchPlaylistPage('LL')),
      load(enumerate),
    ).wait;
    if (identical(_createdDuringSync, created)) _createdDuringSync = null;
    if (!current()) return;
    await _reconcileRemotePlaylists(
      [
        if (watchLater != null)
          _detailToUserPlaylist(
            id: 'watch_later',
            defaultTitle: 'Xem sau',
            remoteId: 'WL',
            isDefault: true,
            detail: watchLater,
          ),
        if (likedVideos != null)
          _detailToUserPlaylist(
            id: 'liked_videos',
            defaultTitle: 'Video đã thích',
            remoteId: 'LL',
            isDefault: true,
            detail: likedVideos,
          ),
        for (final summary in summaries.values)
          UserPlaylist(
            id: 'yt_${summary.playlistId}',
            title: summary.title,
            isDefault: false,
            videoIds: const [],
            remoteId: summary.playlistId,
            isRemote: true,
            remoteVideoCount: summary.videoCount,
            thumbnailUrl: summary.thumbnailUrl,
          ),
      ],
      current,
      replaceVideosFor: const {'watch_later', 'liked_videos'},
      keepRemoteIds: complete == true
          ? {'WL', 'LL', ...summaries.keys, ...created}
          : null,
    );
    if (current() && failure != null) throw failure!;
  }

  Future<void> recordRemoteLike(String videoId, {VideoItem? video}) async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    await _reconcileRemotePlaylists([
      UserPlaylist(
        id: 'liked_videos',
        title: 'Video đã thích',
        isDefault: true,
        remoteId: 'LL',
        videoIds: [videoId],
        remoteVideoIds: {videoId},
        entries: {
          if (video != null) videoId: PlaylistVideoEntry.fromVideo(video),
        },
      ),
    ], _accountOwner(client));
  }

  Future<void> syncPlaylistVideos(
    String playlistId, {
    bool loadMore = false,
  }) async {
    final client = _client;
    if (client == null || !client.isAuthenticated) return;
    final current = _findPlaylistById(playlistId);
    final remoteId = current?.effectiveRemoteId;
    if (current == null || remoteId == null || remoteId.isEmpty) return;
    if (loadMore &&
        (current.continuationToken == null ||
            current.continuationToken!.isEmpty ||
            current.continuationCountry != _requestCountry)) {
      return;
    }
    final existing = _inFlightPlaylistSyncs[playlistId];
    if (existing != null) return existing;
    final ownsSync = _readOwner(client);
    final future = () async {
      try {
        final cursor = loadMore ? current.continuationToken : null;
        final detail = await client.fetchPlaylistPage(
          remoteId,
          continuation: cursor,
        );
        if (!ownsSync()) return;
        final consumed = {
          if (cursor != null) ...?_consumedCursors[playlistId],
          ?cursor,
        };
        final next = detail.continuationToken;
        final page = _detailToUserPlaylist(
          id: current.id,
          defaultTitle: current.title,
          remoteId: remoteId,
          isDefault: current.isDefault,
          isRemote: current.isRemote,
          detail: detail,
        );
        await _reconcileRemotePlaylists(
          [
            if (next == null || next.isEmpty || consumed.contains(next))
              page.copyWith(clearContinuationToken: true)
            else
              page,
          ],
          ownsSync,
          replaceVideosFor: {if (!loadMore) current.id},
          authoritativeCursors: {current.id},
        );
        if (ownsSync()) _consumedCursors[playlistId] = consumed;
      } catch (_) {}
    }();
    _inFlightPlaylistSyncs[playlistId] = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightPlaylistSyncs[playlistId], future)) {
        _inFlightPlaylistSyncs.remove(playlistId);
      }
    }
  }

  Future<void> clearRemotePlaylists() async {
    _accountSessionGeneration++;
    _createdDuringSync = null;
    _inFlightPlaylistSyncs.clear();
    _consumedCursors.clear();
    state = [
      for (final playlist in state)
        if (!playlist.isRemote) playlist.withoutRemoteEntries(),
    ];
    await _store.clearRemotePlaylists();
    await loadPlaylists();
  }

  UserPlaylist _detailToUserPlaylist({
    required String id,
    required String defaultTitle,
    required String remoteId,
    required bool isDefault,
    bool isRemote = false,
    required PlaylistDetail detail,
  }) {
    final ids = [for (final v in detail.videos) v.id];
    final entries = {
      for (final v in detail.videos) v.id: PlaylistVideoEntry.fromVideo(v),
    };
    return UserPlaylist(
      id: id,
      title: isDefault
          ? defaultTitle
          : (detail.title.isNotEmpty ? detail.title : defaultTitle),
      isDefault: isDefault,
      videoIds: ids,
      entries: entries,
      remoteId: remoteId,
      isRemote: isRemote,
      remoteVideoCount: detail.parsedVideoCount ?? ids.length,
      thumbnailUrl: detail.thumbnailUrl,
      continuationToken: detail.continuationToken,
      continuationCountry: detail.continuationToken == null
          ? null
          : _requestCountry,
      setVideoIds: detail.setVideoIds,
      remoteVideoIds: ids.toSet(),
    );
  }

  UserPlaylist? _findPlaylistById(String playlistId) =>
      state.where((p) => p.id == playlistId).firstOrNull;

  Future<UserPlaylist> createPlaylist(
    String title, {
    String? withVideoId,
    VideoItem? video,
    String privacyStatus = 'PRIVATE',
    bool syncRemote = true,
  }) async {
    final id = withVideoId ?? video?.id;
    String? createdRemoteId;
    final current = _mutationOwner(syncRemote);
    void requireOwner() {
      if (current != null && !current()) {
        throw StateError('Playlist creation cancelled');
      }
    }

    if (current != null) {
      try {
        createdRemoteId = await _client!.createRemotePlaylist(
          title,
          videoIds: id == null ? const [] : [id],
          privacyStatus: privacyStatus,
        );
      } catch (_) {}
    }

    requireOwner();
    if (createdRemoteId != null && createdRemoteId.isNotEmpty) {
      _createdDuringSync?.add(createdRemoteId);
      final remoteList = UserPlaylist(
        id: 'yt_$createdRemoteId',
        title: title.trim(),
        isDefault: false,
        videoIds: id == null ? const [] : [id],
        entries: {
          if (id != null && video != null)
            id: PlaylistVideoEntry.fromVideo(video),
        },
        remoteId: createdRemoteId,
        isRemote: true,
        remoteVideoCount: id == null ? 0 : 1,
        thumbnailUrl: video?.thumbnailUrl,
        remoteVideoIds: id == null ? const {} : {id},
      );
      await _store.mergeRemotePlaylist(
        remoteList,
        replaceRemoteVideos: true,
        canCommit: current,
      );
      requireOwner();
      await loadPlaylists();
      requireOwner();
      return _findPlaylistById(remoteList.id) ?? remoteList;
    }

    final playlist = await _store.createPlaylist(
      title,
      canCommit: current,
      withVideoId: id,
      video: video,
    );
    requireOwner();
    await loadPlaylists();
    requireOwner();
    return playlist;
  }

  Future<void> _reloadPlaylistsAfter(Future<void> operation) async {
    await operation;
    await loadPlaylists();
  }

  Future<void> _syncMembershipChange({
    required bool Function() current,
    required UserPlaylist? playlist,
    required String videoId,
    required bool added,
  }) async {
    final client = _client;
    if (client == null || playlist == null || !current()) return;
    final remoteId = playlist.effectiveRemoteId;
    if (remoteId == null || remoteId.isEmpty) return;
    try {
      if (remoteId == 'LL') {
        await client.rateVideo(
          videoId,
          added ? VideoRating.like : VideoRating.removelike,
        );
      } else if (added) {
        await client.addVideoToRemotePlaylist(remoteId, videoId);
      } else {
        await client.removeVideoFromRemotePlaylist(
          remoteId,
          videoId,
          setVideoId: playlist.setVideoIds[videoId],
        );
      }
    } catch (_) {}
  }

  Future<void> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
    bool syncRemote = true,
  }) async {
    final current = _mutationOwner(syncRemote);
    final before = _findPlaylistById(playlistId);
    final nowPresent = await _store.toggleVideoInPlaylist(
      playlistId,
      videoId,
      video: video,
    );
    await loadPlaylists();
    if (current != null && current()) {
      unawaited(
        _syncMembershipChange(
          current: current,
          playlist: before ?? _findPlaylistById(playlistId),
          videoId: videoId,
          added: nowPresent,
        ),
      );
    }
  }

  Future<void> addVideoToPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
    bool syncRemote = true,
  }) async {
    final current = _mutationOwner(syncRemote);
    final before = _findPlaylistById(playlistId);
    final alreadyPresent = before?.videoIds.contains(videoId) ?? false;
    await _reloadPlaylistsAfter(
      _store.addVideoToPlaylist(playlistId, videoId, video: video),
    );
    if (current != null && !alreadyPresent) {
      unawaited(
        _syncMembershipChange(
          current: current,
          playlist: _findPlaylistById(playlistId) ?? before,
          videoId: videoId,
          added: true,
        ),
      );
    }
  }

  Future<void> renamePlaylist(
    String playlistId,
    String newTitle, {
    bool syncRemote = true,
  }) async {
    final current = _mutationOwner(syncRemote);
    final target = _findPlaylistById(playlistId);
    await _reloadPlaylistsAfter(_store.renamePlaylist(playlistId, newTitle));
    final remoteId = target?.remoteId;
    if (current?.call() == true &&
        remoteId != null &&
        remoteId.isNotEmpty &&
        remoteId != 'WL' &&
        remoteId != 'LL') {
      unawaited(
        _client!.renameRemotePlaylist(remoteId, newTitle).catchError((_) {}),
      );
    }
  }

  Future<void> deletePlaylist(
    String playlistId, {
    bool syncRemote = true,
  }) async {
    final current = _mutationOwner(syncRemote);
    final target = _findPlaylistById(playlistId);
    await _reloadPlaylistsAfter(_store.deletePlaylist(playlistId));
    final remoteId = target?.remoteId;
    if (current?.call() == true &&
        remoteId != null &&
        remoteId.isNotEmpty &&
        remoteId != 'WL' &&
        remoteId != 'LL') {
      unawaited(_client!.deleteRemotePlaylist(remoteId).catchError((_) {}));
    }
  }

  Future<void> removeVideoFromPlaylist(
    String playlistId,
    String videoId, {
    bool syncRemote = true,
  }) async {
    final current = _mutationOwner(syncRemote);
    final before = _findPlaylistById(playlistId);
    final wasPresent = before?.videoIds.contains(videoId) ?? false;
    await _reloadPlaylistsAfter(
      _store.removeVideoFromPlaylist(playlistId, videoId),
    );
    if (current != null && wasPresent) {
      unawaited(
        _syncMembershipChange(
          current: current,
          playlist: before,
          videoId: videoId,
          added: false,
        ),
      );
    }
  }

  Future<void> reorderVideos(
    String playlistId,
    int oldIndex,
    int newIndex, {
    bool syncRemote = true,
  }) async {
    final before = _findPlaylistById(playlistId);
    if (before == null) throw StateError('Unknown playlist: $playlistId');
    if (oldIndex == newIndex) return;
    final after = before.reordered(oldIndex, newIndex);
    final previous = _orders[playlistId];
    final client = _client;
    final current = _mutationOwner(syncRemote);

    Future<void> persist() async {
      if (previous != null) await previous;
      try {
        await _store.reorderVideos(playlistId, oldIndex, newIndex);
      } catch (_) {
        if (mounted) {
          state = [
            for (final list in state)
              if (list.id == playlistId)
                _applyVideoOrder(list, before.videoIds)
              else
                list,
          ];
        }
        rethrow;
      }
      final remoteId = before.effectiveRemoteId;
      final setId = before.setVideoIds[after.videoIds[newIndex]];
      if (syncRemote &&
          remoteId != null &&
          remoteId.isNotEmpty &&
          remoteId != 'LL' &&
          setId != null &&
          setId.isNotEmpty &&
          current?.call() == true) {
        unawaited(
          client!
              .reorderRemotePlaylistVideo(
                remoteId,
                setVideoId: setId,
                movedAfterSetVideoId: newIndex > 0
                    ? before.setVideoIds[after.videoIds[newIndex - 1]]
                    : null,
              )
              .catchError((_) {}),
        );
      }
    }

    final operation = Future.microtask(persist);
    _orders[playlistId] = operation;
    state = [for (final list in state) list.id == playlistId ? after : list];
    try {
      await operation;
    } finally {
      if (_orders[playlistId] == operation) _orders.remove(playlistId);
    }
  }
}

final userPlaylistsProvider =
    StateNotifierProvider<UserPlaylistsNotifier, List<UserPlaylist>>((ref) {
      final notifier = UserPlaylistsNotifier(
        ref.watch(localPlaylistsStoreProvider),
        ref.watch(innertubeClientProvider),
        ref.read(requestCountryProvider),
      );
      ref.listen(
        requestCountryProvider,
        (_, country) => notifier._onCountryChanged(country),
      );
      return notifier;
    });
