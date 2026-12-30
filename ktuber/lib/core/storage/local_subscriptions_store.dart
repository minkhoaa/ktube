import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../innertube/models/subscribed_channel.dart';
import 'atomic_json_store.dart';

abstract class LocalSubscriptionsStore {
  Future<List<SubscribedChannel>> getSubscriptions();
  Future<void> addSubscription(SubscribedChannel channel);
  Future<void> removeSubscription(String channelId);
  Future<bool> isSubscribed(String channelId);
}

class JsonSubscriptionsStore implements LocalSubscriptionsStore {
  JsonSubscriptionsStore({DirectoryProvider? directoryProvider})
    : _store = AtomicJsonStore(
        'subscriptions_registry.json',
        directoryProvider: directoryProvider,
        defaults: () => {},
        decode: (json) => {
          for (final row in json as List)
            row['channelId'] as String: SubscribedChannel(
              channelId: row['channelId'] as String,
              title: row['title'] as String,
              avatarUrl: row['avatarUrl'] as String?,
              hasNewVideos: row['hasNewVideos'] as bool? ?? false,
            ),
        },
        encode: (items) => [
          for (final channel in items.values)
            {
              'channelId': channel.channelId,
              'title': channel.title,
              'avatarUrl': channel.avatarUrl,
              'hasNewVideos': channel.hasNewVideos,
            },
        ],
      );

  final AtomicJsonStore<Map<String, SubscribedChannel>> _store;

  AtomicJsonReplacement backupReplacement(List<Object?> rows) =>
      _store.replacement(rows);

  @override
  Future<List<SubscribedChannel>> getSubscriptions() async =>
      List.unmodifiable((await _store.read()).values);

  @override
  Future<void> addSubscription(SubscribedChannel channel) =>
      _store.update((old) => {...old, channel.channelId: channel});

  @override
  Future<void> removeSubscription(String channelId) =>
      _store.update((old) => {...old}..remove(channelId));

  @override
  Future<bool> isSubscribed(String channelId) async =>
      (await _store.read()).containsKey(channelId);
}

final localSubscriptionsStoreProvider = Provider<LocalSubscriptionsStore>(
  (ref) => JsonSubscriptionsStore(),
);
