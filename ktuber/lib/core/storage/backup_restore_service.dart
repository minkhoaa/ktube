import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'atomic_json_store.dart';
import 'local_playlists_store.dart';
import 'local_subscriptions_store.dart';
import 'settings_store.dart';
import 'watch_history_store.dart';

class BackupRestoreService {
  BackupRestoreService({
    required this.settings,
    required this.playlists,
    required this.subscriptions,
    required this.history,
    DirectoryProvider? directoryProvider,
  }) : _directory = directoryProvider ?? getApplicationDocumentsDirectory;

  static const schemaVersion = 1;
  static const fileName = 'ktuber_backup.json';
  final SettingsStore settings;
  final LocalPlaylistsStore playlists;
  final LocalSubscriptionsStore subscriptions;
  final WatchHistoryStore history;
  final DirectoryProvider _directory;

  static Map<String, Object?> _extractExportableSettings(
    Map<String, Object?> values,
  ) {
    return {
      for (final key in SettingsStore.defaults.keys)
        if (!SettingsStore.deviceOnlyKeys.contains(key) &&
            values.containsKey(key))
          key: values[key],
    };
  }

  Future<String> exportJson() async {
    final (prefs, lists, channels, watched) = await (
      settings.load(),
      playlists.getAllPlaylists(),
      subscriptions.getSubscriptions(),
      history.load(),
    ).wait;
    return const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': schemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'settings': _extractExportableSettings(prefs),
      'playlists': [
        for (final list in lists) list.toMap()..remove('continuationToken'),
      ],
      'subscriptions': [
        for (final channel in channels)
          {
            'channelId': channel.channelId,
            'title': channel.title,
            'avatarUrl': channel.avatarUrl,
            'hasNewVideos': channel.hasNewVideos,
          },
      ],
      'history': {
        'items': [
          for (final item in watched.items)
            item.toMap()..remove('feedbackToken'),
        ],
        'isPaused': watched.isPaused,
      },
    });
  }

  Future<void> restoreJson(String input) async {
    final payload = _decodeBackupPayload(input);
    final playlistStore = playlists;
    final subscriptionStore = subscriptions;
    if (playlistStore is! JsonPlaylistsStore ||
        subscriptionStore is! JsonSubscriptionsStore) {
      throw const FormatException(
        'Kho dữ liệu hiện tại không hỗ trợ khôi phục.',
      );
    }
    late final List<AtomicJsonReplacement> batch;
    try {
      final prefs = payload['settings'] as Map<String, Object?>;
      final lists = _validateBackupRows(payload['playlists'], 'id', 'title');
      for (final list in lists) {
        list.remove('continuationToken');
        final ids = list['videoIds'] as List;
        if (ids.any((id) => id is! String || id.isEmpty)) {
          throw const FormatException();
        }
        if (list['entries'] != null) {
          _validateBackupRows(list['entries'], 'id', 'title');
        }
      }
      final channels = _validateBackupRows(
        payload['subscriptions'],
        'channelId',
        'title',
      );
      final watched = payload['history'] as Map<String, Object?>;
      if (watched['isPaused'] is! bool) throw const FormatException();
      final items = (watched['items'] as List).cast<Map<String, Object?>>();
      for (final item in items) {
        item.remove('feedbackToken');
        final video = item['video'] as Map<String, Object?>;
        if (video['id'] is! String ||
            (video['id'] as String).isEmpty ||
            [
              item['positionMs'],
              item['durationMs'],
            ].any((v) => v != null && (v is! int || v < 0))) {
          throw const FormatException();
        }
      }
      final current = await settings.load();
      batch = [
        settings.backupReplacement({
          ..._extractExportableSettings(prefs),
          for (final key in SettingsStore.deviceOnlyKeys) key: current[key],
        }),
        playlistStore.backupReplacement(lists),
        subscriptionStore.backupReplacement(channels),
        history.backupReplacement({...watched, 'items': items}),
      ];
    } catch (_) {
      throw const FormatException('Dữ liệu trong bản sao lưu không hợp lệ.');
    }
    await AtomicJsonStore.replaceAll(batch);
  }

  static List<Map<String, Object?>> _validateBackupRows(
    Object? rows,
    String idKey,
    String titleKey,
  ) {
    final result = (rows as List).cast<Map<String, Object?>>();
    final ids = <String>{};
    for (final row in result) {
      final id = row[idKey];
      if (id is! String ||
          id.trim().isEmpty ||
          !ids.add(id) ||
          row[titleKey] is! String) {
        throw const FormatException();
      }
    }
    return result;
  }

  static Map<String, Object?> _decodeBackupPayload(String input) {
    final Object? payload;
    try {
      payload = jsonDecode(input);
    } on FormatException {
      throw const FormatException('JSON sao lưu không hợp lệ.');
    }
    if (payload is! Map<String, Object?>) {
      throw const FormatException('Bản sao lưu phải là một đối tượng JSON.');
    }
    if (payload['schemaVersion'] is! int ||
        payload['schemaVersion'] != schemaVersion) {
      throw const FormatException('Phiên bản bản sao lưu không được hỗ trợ.');
    }
    return payload;
  }

  Future<void> exportToFile() async {
    final data = _decodeBackupPayload(await exportJson());
    final directory = await _directory();
    final store = AtomicJsonStore<Map<String, Object?>>(
      fileName,
      directoryProvider: () async => directory,
      defaults: () => {},
      decode: (value) => value as Map<String, Object?>,
      encode: (value) => value,
    );
    await AtomicJsonStore.replaceAll([store.replacement(data)]);
  }

  Future<String> readBackupFile() async {
    try {
      return await File(
        '${(await _directory()).path}/$fileName',
      ).readAsString();
    } on PathNotFoundException {
      throw const FormatException('Chưa có tệp sao lưu đã lưu.');
    }
  }

  Future<void> copyJson() async =>
      Clipboard.setData(ClipboardData(text: await exportJson()));

  Future<String> readClipboardJson() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
}

final backupRestoreServiceProvider = Provider<BackupRestoreService>((ref) {
  return BackupRestoreService(
    settings: ref.watch(settingsStoreProvider),
    playlists: ref.watch(localPlaylistsStoreProvider),
    subscriptions: ref.watch(localSubscriptionsStoreProvider),
    history: ref.watch(watchHistoryStoreProvider),
  );
});
