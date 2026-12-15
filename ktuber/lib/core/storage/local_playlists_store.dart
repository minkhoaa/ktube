import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../innertube/models/user_playlist.dart';

abstract class LocalPlaylistsStore {
  Future<List<UserPlaylist>> getAllPlaylists();
  Future<UserPlaylist> createPlaylist(String title);
  Future<void> addVideoToPlaylist(String playlistId, String videoId);
  Future<void> removeVideoFromPlaylist(String playlistId, String videoId);
  Future<bool> isVideoInPlaylist(String playlistId, String videoId);
}

class JsonPlaylistsStore implements LocalPlaylistsStore {
  static const _fileName = 'playlists_registry.json';
  final Future<Directory> Function() _directoryProvider;
  List<UserPlaylist>? _cache;

  JsonPlaylistsStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider =
          directoryProvider ?? getApplicationDocumentsDirectory;

  Future<File> _getFile() async =>
      File('${(await _directoryProvider()).path}/$_fileName');

  List<UserPlaylist> _defaults() => [
    UserPlaylist(
      id: 'watch_later',
      title: 'Xem sau',
      isDefault: true,
      videoIds: const [],
    ),
    UserPlaylist(
      id: 'liked_videos',
      title: 'Video đã thích',
      isDefault: true,
      videoIds: const [],
    ),
  ];

  @override
  Future<List<UserPlaylist>> getAllPlaylists() async {
    if (_cache != null) return List.unmodifiable(_cache!);
    try {
      final file = await _getFile();
      if (await file.exists()) {
        final records = jsonDecode(await file.readAsString()) as List;
        _cache = records.map((record) {
          final json = record as Map<String, dynamic>;
          return UserPlaylist(
            id: json['id'] as String,
            title: json['title'] as String,
            isDefault: json['isDefault'] as bool? ?? false,
            videoIds: (json['videoIds'] as List? ?? []).cast<String>(),
            updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
          );
        }).toList();
      }
    } catch (_) {}
    _cache ??= _defaults();
    if (!_cache!.any((playlist) => playlist.id == 'watch_later')) {
      _cache!.insert(0, _defaults()[0]);
    }
    if (!_cache!.any((playlist) => playlist.id == 'liked_videos')) {
      _cache!.insert(1, _defaults()[1]);
    }
    await _save();
    return List.unmodifiable(_cache!);
  }

  Future<void> _save() async {
    try {
      final file = await _getFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(
          _cache!
              .map(
                (playlist) => {
                  'id': playlist.id,
                  'title': playlist.title,
                  'isDefault': playlist.isDefault,
                  'videoIds': playlist.videoIds,
                  'updatedAt': playlist.updatedAt.toIso8601String(),
                },
              )
              .toList(),
        ),
      );
    } catch (_) {}
  }

  @override
  Future<UserPlaylist> createPlaylist(String title) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw ArgumentError('Playlist title cannot be empty');
    }
    await getAllPlaylists();
    final playlist = UserPlaylist(
      id: 'playlist_${DateTime.now().microsecondsSinceEpoch}',
      title: normalizedTitle,
      isDefault: false,
      videoIds: const [],
    );
    _cache!.add(playlist);
    await _save();
    return playlist;
  }

  @override
  Future<void> addVideoToPlaylist(String playlistId, String videoId) async {
    await getAllPlaylists();
    final index = _cache!.indexWhere((playlist) => playlist.id == playlistId);
    if (index < 0) return;
    final playlist = _cache![index];
    if (playlist.videoIds.contains(videoId)) return;
    _cache![index] = playlist.copyWith(
      videoIds: [...playlist.videoIds, videoId],
      updatedAt: DateTime.now(),
    );
    await _save();
  }

  @override
  Future<void> removeVideoFromPlaylist(
    String playlistId,
    String videoId,
  ) async {
    await getAllPlaylists();
    final index = _cache!.indexWhere((playlist) => playlist.id == playlistId);
    if (index < 0) return;
    final playlist = _cache![index];
    if (!playlist.videoIds.contains(videoId)) return;
    _cache![index] = playlist.copyWith(
      videoIds: playlist.videoIds.where((id) => id != videoId).toList(),
      updatedAt: DateTime.now(),
    );
    await _save();
  }

  @override
  Future<bool> isVideoInPlaylist(String playlistId, String videoId) async =>
      (await getAllPlaylists()).any(
        (playlist) =>
            playlist.id == playlistId && playlist.videoIds.contains(videoId),
      );
}

final localPlaylistsStoreProvider = Provider<LocalPlaylistsStore>(
  (ref) => JsonPlaylistsStore(),
);
