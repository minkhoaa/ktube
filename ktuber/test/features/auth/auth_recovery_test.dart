import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/account_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/history_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/user_library_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/navigation/offline_provider.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/secure_auth_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/auth/providers/personalization_sync_provider.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class _Client extends InnertubeClient {
  final verified = Completer<void>();
  Object initialFailure = const SocketException('offline');
  Completer<void>? firstRequest;
  int menus = 0;
  int homes = 0;
  int history = 0;
  int playlists = 0;
  int subscriptions = 0;

  @override
  Future<AccountProfile> fetchAccountMenu({
    required String cookie,
    required String sapisid,
    String? pageId,
  }) async {
    if (++menus == 1) {
      await firstRequest?.future;
      throw initialFailure;
    }
    await verified.future;
    return (userName: 'Owner', channelHandle: '@owner', userAvatar: null);
  }

  @override
  Future<List<AccountChannel>> fetchAccountsList({
    String? cookie,
    String? sapisid,
  }) async => [];

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async {
    if (!isAuthenticated) throw const HomeVerificationPending();
    homes++;
    return const HomePage(items: []);
  }

  @override
  Future<HistoryPageResult> getWatchHistoryPage({
    String? continuation,
    String? query,
    int initialOffsetIndex = 0,
  }) async {
    if (++history == 1) throw const SocketException('dns');
    return const HistoryPageResult();
  }

  @override
  Future<PlaylistDetail> fetchPlaylistPage(
    String playlistId, {
    String? continuation,
  }) async => PlaylistDetail(id: playlistId, title: playlistId, author: '');

  @override
  Future<PagedResult<RemotePlaylistSummary>> fetchUserPlaylistsPage({
    String? continuation,
  }) async {
    playlists++;
    return const PagedResult(items: []);
  }

  @override
  Future<List<SubscribedChannel>> fetchAllSubscribedChannels({
    int maxPages = 5,
  }) async {
    subscriptions++;
    return [];
  }
}

void main() {
  test(
    'an optimistic account request failing just after reconnect catches up once',
    () async {
      final store = SecureAuthStore();
      await store.saveAuthSession(sapisid: 'key', cookieString: 'SID=old');
      final client = _Client()..firstRequest = Completer<void>();
      addTearDown(client.dispose);
      final scope = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(store),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(scope.dispose);
      scope.read(authProvider);
      await pumpEventQueue();
      expect(client.menus, 1);
      expect(scope.read(authProvider).isLoggedIn, isTrue);
      await scope
          .read(networkRecoveryProvider.notifier)
          .recover(RecoveryReason.online, 1);
      client.firstRequest!.complete();
      await pumpEventQueue();
      expect(client.menus, 2);
      expect(scope.read(authProvider).verificationPending, isTrue);
      expect(client.isAuthenticated, isFalse);
      client.verified.complete();
      await pumpEventQueue();
      expect(scope.read(authProvider).isLoggedIn, isTrue);
      expect(client.menus, 2);
    },
  );

  test(
    'deferred HTTP 429 keeps credentials but is not a connectivity retry',
    () async {
      final store = SecureAuthStore();
      await store.saveAuthSession(sapisid: 'key', cookieString: 'SID=old');
      final client = _Client()
        ..initialFailure = const InnertubeHttpException('account_menu', 429)
        ..verified.complete();
      addTearDown(client.dispose);
      final scope = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(store),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(scope.dispose);
      scope.read(authProvider);
      await pumpEventQueue();
      expect(scope.read(authProvider).verificationPending, isTrue);
      await scope
          .read(networkRecoveryProvider.notifier)
          .recover(RecoveryReason.online, 1);
      expect(client.menus, 1);
      expect(await store.getSapisid(), 'key');
    },
  );

  test(
    'pending Home retry verifies the account before fetching once',
    () async {
      final store = SecureAuthStore();
      await store.saveAuthSession(sapisid: 'key', cookieString: 'SID=old');
      final client = _Client();
      addTearDown(client.dispose);
      final scope = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(store),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(scope.dispose);
      scope.read(authProvider);
      await pumpEventQueue();
      scope.listen(feedProvider, (_, _) {});
      expect(scope.read(feedProvider).verificationPending, true);
      final retry = scope.read(feedProvider.notifier).reload();
      await pumpEventQueue();
      expect(client.homes, 0);
      expect(client.menus, 2);
      client.verified.complete();
      await retry;
      await scope.pump();
      expect(scope.read(feedProvider).verificationPending, false);
      expect(client.homes, 1);
    },
  );

  test(
    'reconnect verifies once before Feed and sync; next revision retries only failed history',
    () async {
      final store = SecureAuthStore();
      await store.saveAuthSession(
        sapisid: 'key',
        cookieString: 'SID=old',
        pageId: 'brand',
      );
      await store.saveChannelHandle('@owner');
      final dir = await Directory.systemTemp.createTemp('auth_recovery');
      addTearDown(() => dir.delete(recursive: true));
      final client = _Client();
      addTearDown(client.dispose);
      final scope = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(store),
          innertubeClientProvider.overrideWithValue(client),
          watchHistoryStoreProvider.overrideWithValue(
            WatchHistoryStore(directoryProvider: () async => dir),
          ),
          localPlaylistsStoreProvider.overrideWithValue(
            JsonPlaylistsStore(directoryProvider: () async => dir),
          ),
          localSubscriptionsStoreProvider.overrideWithValue(
            JsonSubscriptionsStore(directoryProvider: () async => dir),
          ),
        ],
      );
      addTearDown(scope.dispose);
      scope.read(authProvider);
      await pumpEventQueue();
      expect(scope.read(authProvider).verificationPending, isTrue);
      scope.listen(feedProvider, (_, _) {});
      scope.listen(personalizationSyncProvider, (_, _) {});
      final coordinator = scope.read(networkRecoveryProvider.notifier);
      final first = coordinator.recover(RecoveryReason.online, 1);
      final second = coordinator.recover(RecoveryReason.replacement, 2);
      await pumpEventQueue();
      expect(client.menus, 2);
      expect(client.isAuthenticated, isFalse);
      expect(scope.read(authProvider).isLoggedIn, isFalse);
      expect(scope.read(networkRecoveryProvider), isNull);
      expect(
        client.homes + client.history + client.playlists + client.subscriptions,
        0,
      );
      client.verified.complete();
      await Future.wait([first, second]);

      Future<PersonalizationSyncState> settled() async {
        await scope.pump();
        for (var i = 0; i < 200; i++) {
          final state = scope.read(personalizationSyncProvider);
          if (!state.isSyncing && state.lastSyncedAt != null) return state;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        fail('Sync did not complete');
      }

      final partial = await settled();
      expect(scope.read(authProvider).activePageId, 'brand');
      expect(scope.read(authProvider).verificationPending, isFalse);
      expect(partial.groupErrors.keys, [PersonalizationGroup.history]);
      expect(
        (client.homes, client.history, client.playlists, client.subscriptions),
        (1, 1, 1, 1),
      );

      await coordinator.recover(RecoveryReason.foreground, 2);
      expect((await settled()).groupErrors, isEmpty);
      await coordinator.recover(RecoveryReason.foreground, 2);
      await pumpEventQueue();
      expect(
        (client.homes, client.history, client.playlists, client.subscriptions),
        (1, 2, 1, 1),
      );
      expect(client.menus, 2);
    },
  );
}
