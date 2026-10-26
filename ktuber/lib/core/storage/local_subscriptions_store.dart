import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../innertube/models/subscribed_channel.dart';

abstract class LocalSubscriptionsStore {
  Future<List<SubscribedChannel>> getSubscriptions();
  Future<void> addSubscription(SubscribedChannel channel);
  Future<void> removeSubscription(String channelId);
  Future<bool> isSubscribed(String channelId);
}

class JsonSubscriptionsStore implements LocalSubscriptionsStore {
  static const _fileName = 'subscriptions_registry.json';
  List<SubscribedChannel>? _cache;

  Future<File> _getFile() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$_fileName');
  }

  @override
  Future<List<SubscribedChannel>> getSubscriptions() async {
    if (_cache != null) return List.unmodifiable(_cache!);
    try {
      final file = await _getFile();
      if (await file.exists()) {
        final records = jsonDecode(await file.readAsString()) as List;
        _cache = records.map((record) {
          final json = record as Map<String, dynamic>;
          return SubscribedChannel(
            channelId: json['channelId'] as String,
            title: json['title'] as String,
            avatarUrl: json['avatarUrl'] as String?,
            hasNewVideos: json['hasNewVideos'] as bool? ?? false,
          );
        }).toList();
      }
    } catch (_) {
      // Corrupt or unavailable storage should not prevent offline operation.
    }
    _cache ??= [];
    return List.unmodifiable(_cache!);
  }

  Future<void> _save() async {
    try {
      final file = await _getFile();
      await file.writeAsString(
        jsonEncode(
          _cache!
              .map(
                (channel) => {
                  'channelId': channel.channelId,
                  'title': channel.title,
                  'avatarUrl': channel.avatarUrl,
                  'hasNewVideos': channel.hasNewVideos,
                },
              )
              .toList(),
        ),
      );
    } catch (_) {
      // Keep the in-memory registry usable when filesystem access fails.
    }
  }

  @override
  Future<void> addSubscription(SubscribedChannel channel) async {
    final subscriptions = (await getSubscriptions()).toList();
    final index = subscriptions.indexWhere(
      (item) => item.channelId == channel.channelId,
    );
    if (index == -1) {
      subscriptions.add(channel);
    } else {
      subscriptions[index] = channel;
    }
    _cache = subscriptions;
    await _save();
  }

  @override
  Future<void> removeSubscription(String channelId) async {
    _cache = (await getSubscriptions())
        .where((item) => item.channelId != channelId)
        .toList();
    await _save();
  }

  @override
  Future<bool> isSubscribed(String channelId) async =>
      (await getSubscriptions()).any((item) => item.channelId == channelId);
}

final localSubscriptionsStoreProvider = Provider<LocalSubscriptionsStore>((
  ref,
) {
  return JsonSubscriptionsStore();
});
