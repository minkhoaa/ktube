import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/endpoints/discovery_endpoint.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = SubscribedChannel(
    channelId: 'UC_local',
    title: 'Local Channel',
  );

  test('JSON store persists subscriptions between store instances', () async {
    final directory = await Directory.systemTemp.createTemp(
      'subscriptions-test',
    );
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async => directory.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
      await directory.delete(recursive: true);
    });

    await JsonSubscriptionsStore().addSubscription(channel);
    final restored = await JsonSubscriptionsStore().getSubscriptions();

    expect(restored.map((item) => item.channelId), ['UC_local']);
    expect(await JsonSubscriptionsStore().isSubscribed('UC_local'), isTrue);
  });

  test(
    'HTTP 200 rejection reports sync failure but keeps the local decision',
    () async {
      final store = _MemorySubscriptionsStore();
      final client = InnertubeClient(
        httpClient: MockClient(
          (request) async => http.Response(
            request.url.path.endsWith('/subscribe')
                ? '{"success":false}'
                : '{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}}}',
            200,
          ),
        ),
      )..setAuthCredentials(cookie: 'SID=A', sapisid: 'key');
      addTearDown(client.dispose);
      final ids = LocalSubscribedIdsNotifier(store: store, client: client);
      addTearDown(ids.dispose);
      await ids.ready;
      for (final subscribed in [true, false]) {
        await expectLater(
          ids.toggleSubscribe(channel),
          throwsA(isA<SubscriptionSyncException>()),
        );
        expect(await store.isSubscribed(channel.channelId), subscribed);
        expect(ids.state.contains(channel.channelId), subscribed);
      }
    },
  );

  test('toggleSubscribe adds and removes a local subscription', () async {
    final store = _MemorySubscriptionsStore();
    final notifier = SubscriptionsNotifier(client: _FakeClient(), store: store);
    addTearDown(notifier.dispose);
    await Future<void>.delayed(Duration.zero);

    await notifier.toggleSubscribe(channel);
    expect(
      notifier.state.channels.map((item) => item.channelId),
      contains('UC_local'),
    );
    expect(await store.isSubscribed('UC_local'), isTrue);

    await notifier.toggleSubscribe(channel);
    expect(
      notifier.state.channels.map((item) => item.channelId),
      isNot(contains('UC_local')),
    );
    expect(await store.isSubscribed('UC_local'), isFalse);
  });

  test('loadSubscriptions unions local and remote channel IDs', () async {
    final store = _MemorySubscriptionsStore()..items.add(channel);
    final notifier = SubscriptionsNotifier(
      client: _FakeClient(authenticated: true),
      store: store,
    );
    addTearDown(notifier.dispose);
    await Future<void>.delayed(Duration.zero);

    expect(notifier.state.channels.map((item) => item.channelId).toSet(), {
      'UC_local',
      'UC_remote',
    });
  });
}

class _MemorySubscriptionsStore implements LocalSubscriptionsStore {
  final List<SubscribedChannel> items = [];

  @override
  Future<List<SubscribedChannel>> getSubscriptions() async => List.of(items);

  @override
  Future<void> addSubscription(SubscribedChannel channel) async {
    items.removeWhere((item) => item.channelId == channel.channelId);
    items.add(channel);
  }

  @override
  Future<void> removeSubscription(String channelId) async {
    items.removeWhere((item) => item.channelId == channelId);
  }

  @override
  Future<bool> isSubscribed(String channelId) async =>
      items.any((item) => item.channelId == channelId);
}

class _FakeClient extends InnertubeClient {
  _FakeClient({this.authenticated = false});

  final bool authenticated;

  @override
  bool get isAuthenticated => authenticated;

  @override
  Future<DiscoveryPage> getChannelTabPage(
    String channelId, {
    ChannelTab tab = ChannelTab.videos,
    String? params,
    String? continuation,
  }) async => const DiscoveryPage(items: []);

  @override
  Future<SubscriptionsPage> getSubscriptionsFeedPage({
    String? continuation,
  }) async => const SubscriptionsPage(
    items: [],
    channels: [
      SubscribedChannel(channelId: 'UC_remote', title: 'Remote Channel'),
    ],
  );
}
