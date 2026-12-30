import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/account_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/storage/secure_auth_store.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/auth/services/silent_cookie_refresher.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

http.Response menu(String handle) => http.Response(
  jsonEncode({
    'actions': [
      {
        'openPopupAction': {
          'popup': {
            'multiPageMenuRenderer': {
              'header': {
                'activeAccountHeaderRenderer': {
                  'accountName': {'simpleText': 'same name'},
                  'channelHandle': {'simpleText': handle},
                },
              },
            },
          },
        },
      },
    ],
  }),
  200,
);

http.Response rejected() => http.Response(
  '{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}}}',
  200,
);

void main() {
  test('cookie parser round-trips padding and embedded equals', () {
    const raw = 'SID=a=b==; SAPISID=abc==';
    expect(parseYouTubeCookieHeaders(raw, null), (
      sapisid: 'abc==',
      cookieString: raw,
    ));
    expect(parseYouTubeCookieHeaders('=bad;invalid;SAPISID=;', null), isNull);
  });

  test('WWW wins conflicts and only missing auth cookies come from mobile', () {
    final result = parseYouTubeCookieHeaders(
      'SID=;SID=first;SID=second;SAPISID=www==;HSID=',
      'SID=other;SAPISID=mobile;HSID=filled;PREF=no',
    );
    expect(result?.cookieString, 'SID=first; SAPISID=www==; HSID=filled');
    expect(result?.sapisid, 'www==');
    expect(
      parseYouTubeCookieHeaders(null, '__Secure-3PAPISID=a%3D==')?.sapisid,
      'a%3D==',
    );
    expect(
      parseYouTubeCookieHeaders('SAPISID=', 'SAPISID=m==')?.cookieString,
      'SAPISID=m==',
    );
  });

  test(
    'missing bridge is unavailable, not empty; raw Android headers stay separate',
    () async {
      const channel = MethodChannel('com.ktuber/auth_cookies');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      expect(
        (await readAndroidYouTubeCookies()).status,
        RefreshStatus.temporarilyUnavailable,
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getYouTubeCookies');
        expect(call.arguments, isNull);
        return {
          'https://www.youtube.com': 'SID=a=b==',
          'https://m.youtube.com': 'SAPISID=abc==',
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(
        (await readAndroidYouTubeCookies()).credentials?.cookieString,
        'SID=a=b==; SAPISID=abc==',
      );
    },
  );

  test('refresh flights never share cookies across owners', () async {
    var count = 0;
    final refresher = SilentCookieRefresher(
      loader: () async {
        final id = '${++count}';
        return (cookieString: 'SID=$id', sapisid: id);
      },
    );
    final results = await Future.wait([
      for (final owner in ['a', 'a', 'b']) refresher.refreshResult(owner),
    ]);
    expect(results.map((r) => r.credentials?.sapisid), ['1', '1', '2']);
  });

  group('stored session verification', () {
    late SecureAuthStore store;
    late InnertubeClient client;
    late ProviderContainer scope;
    late Future<http.Response> Function(http.Request) respond;
    late Future<ExtractedAuthCookies?> Function() load;
    late int clears;

    setUp(() async {
      clears = 0;
      store = SecureAuthStore();
      await store.saveAuthSession(
        sapisid: 'old',
        cookieString: 'SID=old',
        pageId: 'brand',
      );
      await store.saveChannelHandle('@owner');
      load = () async =>
          (sapisid: 'new==', cookieString: 'SID=a=b==; SAPISID=new==');
      respond = (_) async => rejected();
      client = InnertubeClient(
        homeDiscoveryPolicy: HomeDiscoveryPolicy.personalizedWhenAuthenticated,
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/accounts_list')) {
            return http.Response('{"actions":[]}', 200);
          }
          return respond(req);
        }),
      );
      scope = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(store),
          innertubeClientProvider.overrideWithValue(client),
          clearLoginCookiesProvider.overrideWithValue(() async => clears++),
          silentCookieRefresherProvider.overrideWithValue(
            SilentCookieRefresher(
              timeout: const Duration(milliseconds: 10),
              loader: () => load(),
            ),
          ),
        ],
      );
      addTearDown(client.dispose);
      addTearDown(scope.dispose);
    });

    Future<void> restore() async {
      scope.read(authProvider);
      await pumpEventQueue(times: 50);
    }

    for (final outcome in ['same', 'other', 'unanchored', 'transport']) {
      test(
        'restore validates replacement identity and Brand page: $outcome',
        () async {
          if (outcome == 'unanchored') await store.saveChannelHandle(null);
          final requests = <http.Request>[];
          respond = (req) async {
            requests.add(req);
            if (req.headers['Cookie'] == 'SID=old') return rejected();
            if (outcome == 'transport') throw const SocketException('dns');
            return menu(outcome == 'other' ? '@other' : '@owner');
          };
          await restore();
          final auth = scope.read(authProvider);
          expect(auth.isLoggedIn, outcome == 'same');
          expect(auth.verificationPending, outcome != 'same');
          expect(
            await store.getCookieString(),
            outcome == 'same' ? 'SID=a=b==; SAPISID=new==' : 'SID=old',
          );
          expect(
            await store.getChannelHandle(),
            outcome == 'unanchored' ? null : '@owner',
          );
          expect(clears, 0);
          expect(requests.length, outcome == 'unanchored' ? 1 : 2);
          for (final req in requests) {
            expect(req.headers['X-Goog-PageId'], 'brand');
            expect(
              jsonDecode(req.body)['context']['user']['onBehalfOfUser'],
              'brand',
            );
          }
        },
      );
    }

    test(
      'silent refresh timeout retains credentials; deferred retry is not optimistic',
      () async {
        load = () => Completer<ExtractedAuthCookies?>().future;
        await restore();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(scope.read(authProvider).verificationPending, isTrue);
        expect(await store.getCookieString(), 'SID=old');
        expect(clears, 0);
        final gate = Completer<http.Response>();
        respond = (_) => gate.future;
        final retry = scope.read(authProvider.notifier).checkLoginStatus();
        await pumpEventQueue();
        expect(scope.read(authProvider).isLoggedIn, isFalse);
        await expectLater(
          client.getHomeFeedPage(),
          throwsA(isA<HomeVerificationPending>()),
        );
        await expectLater(
          client.deleteRemotePlaylist('id'),
          throwsA(isA<SessionExpired>()),
        );
        gate.complete(menu('@owner'));
        await retry;
        expect(scope.read(authProvider).verificationPending, isFalse);
        expect(client.isAuthenticated, isTrue);
      },
    );

    test(
      'a legacy empty SID is repaired only after both account menus agree',
      () async {
        await store.saveAuthSession(
          sapisid: 'old',
          cookieString: 'SID=; SAPISID=old',
          pageId: 'brand',
        );
        final cookies = <String?>[];
        respond = (req) async {
          cookies.add(req.headers['Cookie']);
          return menu('@owner');
        };
        await restore();
        expect(cookies, ['SID=; SAPISID=old', 'SID=a=b==; SAPISID=new==']);
        expect(await store.getSapisid(), 'new==');
        expect(await store.getChannelHandle(), '@owner');
        expect(await store.getPageId(), 'brand');
      },
    );

    test(
      'unchanged positively rejected credentials expire exactly once',
      () async {
        load = () async => (sapisid: 'old', cookieString: 'SID=old');
        await restore();
        expect(scope.read(authProvider).sessionExpired, isTrue);
        expect(await store.getChannelHandle(), isNull);
        expect(clears, 1);
      },
    );

    test(
      'unexpected account menu schema does not expire a stored session',
      () async {
        respond = (_) async => http.Response('{"actions":[]}', 200);
        load = () async => null;
        await restore();
        expect(scope.read(authProvider).verificationPending, isTrue);
        expect(await store.getSapisid(), 'old');
        expect(clears, 0);
      },
    );

    test(
      'legacy verification earns an anchor and runtime DNS failure never deletes it',
      () async {
        await store.saveChannelHandle(null);
        respond = (_) async => menu('@owner');
        await restore();
        expect(await store.getChannelHandle(), '@owner');
        respond = (_) async => rejected();
        load = () async => throw const SocketException('dns');
        await expectLater(
          client.fetchWatchNext('v'),
          throwsA(isA<SessionExpired>()),
        );
        expect(scope.read(authProvider).verificationPending, isTrue);
        expect(await store.getCookieString(), 'SID=old');
        expect(clears, 0);
      },
    );
  });
}
