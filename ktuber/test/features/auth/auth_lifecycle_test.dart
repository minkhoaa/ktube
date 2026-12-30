import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/account_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/features/playlist/providers/playlist_provider.dart';
import 'package:ktuber/core/storage/sapisid_hasher.dart';
import 'package:ktuber/core/storage/secure_auth_store.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/auth/presentation/google_login_webview.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/main.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

Map<String, dynamic> _menu({String name = 'Khoa', String? photo}) => {
  'actions': [
    {
      'openPopupAction': {
        'popup': {
          'multiPageMenuRenderer': {
            'header': {
              'activeAccountHeaderRenderer': {
                'accountName': {'simpleText': name},
                'accountPhoto': {
                  'thumbnails': [
                    {'url': 'https://img/small'},
                    {'url': photo ?? 'https://img/large'},
                  ],
                },
              },
            },
          },
        },
      },
    },
  ],
};

const _loggedOut = {
  'responseContext': {
    'mainAppWebResponseContext': {'loggedOut': true},
  },
};

class _Request {
  final String path;
  final Map<String, String> headers;
  _Request(this.path, this.headers);
}

class _Backend {
  final requests = <_Request>[];
  Object Function(String path) respond = (path) =>
      path == 'account/account_menu' ? _menu() : {'contents': {}};

  late final http.Client httpClient = MockClient((request) async {
    final path = request.url.pathSegments.skip(2).join('/');
    requests.add(_Request(path, request.headers));
    final body = respond(path);
    if (body is int) return http.Response('denied', body);
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  });
}

class _PrivatePlaylists extends InnertubeClient {
  _PrivatePlaylists(http.Client http) : super(httpClient: http);
  final lateDetail = Completer<PlaylistDetail>();

  @override
  Future<PlaylistDetail> fetchPlaylist(String playlistId) async {
    if (isAuthenticated && playlistId == 'pending') return lateDetail.future;
    return PlaylistDetail(
      id: playlistId,
      title: isAuthenticated ? 'private' : 'guest',
      author: '',
    );
  }
}

class _MemoryStore extends SecureAuthStore {
  String? sapisid, cookie, name, avatar, pageId;
  int clears = 0;
  Completer<void>? blockPageSave;

  _MemoryStore({this.sapisid, this.cookie});

  @override
  Future<String?> getSapisid() async => sapisid;
  @override
  Future<String?> getCookieString() async => cookie;
  @override
  Future<String?> getPageId() async => pageId;
  @override
  Future<void> savePageId(String? pageId) async {
    await blockPageSave?.future;
    this.pageId = pageId;
  }
  @override
  Future<void> saveAuthSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
    String? pageId,
  }) async {
    this.sapisid = sapisid;
    cookie = cookieString;
    name = userName;
    avatar = userAvatar;
    this.pageId = pageId;
  }

  @override
  Future<void> clear() async {
    clears++;
    sapisid = cookie = name = avatar = pageId = null;
  }
}

void main() {
  group('SAPISIDHASH', () {
    test('defaults to the youtube.com origin used by web headers', () {
      final header = SapisidHasher.generateHeader(
        sapisid: 'KEY',
        timestampSeconds: 1700000000,
      );
      final digest = sha1.convert(
        utf8.encode('1700000000 KEY https://www.youtube.com'),
      );
      expect(header, 'SAPISIDHASH 1700000000_$digest');
    });

    test('is recomputed for every request from the current clock', () async {
      final backend = _Backend();
      var now = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000);
      final client = InnertubeClient(httpClient: backend.httpClient, clock: () => now)
        ..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
      addTearDown(client.dispose);

      await client.fetchAccountMenu(cookie: 'SID=1', sapisid: 'KEY');
      now = now.add(const Duration(seconds: 90));
      await client.fetchAccountMenu(cookie: 'SID=1', sapisid: 'KEY');

      final headers = backend.requests.map((r) => r.headers).toList();
      expect(headers[0]['Origin'], 'https://www.youtube.com');
      expect(headers[0]['Authorization'], startsWith('SAPISIDHASH 1700000000_'));
      expect(headers[1]['Authorization'], startsWith('SAPISIDHASH 1700000090_'));
      expect(headers[0]['Authorization'], isNot(headers[1]['Authorization']));
      expect(headers[0]['Cookie'], 'SID=1');
    });

    test('regular requests carry a fresh hash and logout stops sending it', () async {
      final backend = _Backend()..respond = (_) => {'contents': {}};
      var now = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000);
      final client = InnertubeClient(httpClient: backend.httpClient, clock: () => now)
        ..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
      addTearDown(client.dispose);
      Future<void> call() async {
        try {
          await client.getHomeFeedPage();
        } catch (_) {}
      }

      await call();
      now = now.add(const Duration(seconds: 5));
      await call();
      client.setAuthCredentials();
      await call();
      final auth = backend.requests.map((r) => r.headers['Authorization']).toList();
      expect(auth[0], startsWith('SAPISIDHASH 1700000000_'));
      expect(auth[1], startsWith('SAPISIDHASH 1700000005_'));
      expect(auth[2], isNull);
      expect(client.isAuthenticated, isFalse);
    });
  });

  group('account_menu profile validation', () {
    test('parses the active account name and best avatar', () {
      final profile = AccountEndpoint.parse(_menu(name: 'Khoa Tran'));
      expect(profile.userName, 'Khoa Tran');
      expect(profile.userAvatar, 'https://img/large');
    });

    test('logged-out and anonymous responses are an expired session', () {
      expect(
        () => AccountEndpoint.parse(_loggedOut),
        throwsA(isA<SessionExpired>()),
      );
      expect(
        () => AccountEndpoint.parse({'actions': []}),
        throwsA(isA<SessionExpired>()),
      );
    });

    test('unauthenticated 403 stays an HTTP failure, authenticated is expiry', () async {
      final backend = _Backend()..respond = (_) => 403;
      final anonymous = InnertubeClient(httpClient: backend.httpClient);
      addTearDown(anonymous.dispose);
      await expectLater(anonymous.getHomeFeedPage(), throwsA(isNot(isA<SessionExpired>())));
      final signedIn = InnertubeClient(httpClient: backend.httpClient)
        ..setAuthCredentials(cookie: 'SID=1', sapisid: 'KEY');
      addTearDown(signedIn.dispose);
      await expectLater(signedIn.getHomeFeedPage(), throwsA(isA<SessionExpired>()));
    });
  });

  group('AuthNotifier lifecycle', () {
    late _Backend backend;
    late InnertubeClient client;
    late int cookieClears;

    ProviderContainer container(_MemoryStore store) {
      final c = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(store),
          innertubeClientProvider.overrideWithValue(client),
          clearLoginCookiesProvider.overrideWithValue(() async => cookieClears++),
        ],
      );
      addTearDown(c.dispose);
      c.read(authProvider);
      return c;
    }

    setUp(() {
      backend = _Backend();
      client = InnertubeClient(httpClient: backend.httpClient);
      cookieClears = 0;
      addTearDown(client.dispose);
    });

    Future<void> settle() => pumpEventQueue(times: 60);

    test(
      'logout evicts open and closed details and rejects late private data',
      () async {
        final remote = _PrivatePlaylists(backend.httpClient);
        addTearDown(remote.dispose);
        client = remote;
        final scope = container(_MemoryStore(sapisid: 'KEY', cookie: 'SID=1'));
        await settle();
        final open = playlistProvider('open');
        final closed = playlistProvider('closed');
        final pending = playlistProvider('pending');
        scope.listen(open, (_, _) {});
        scope.listen(pending, (_, _) {});
        final route = scope.listen(closed, (_, _) {});
        await settle();
        expect(scope.read(open).playlist?.title, 'private');
        expect(scope.read(closed).playlist?.title, 'private');
        route.close();
        await scope.read(authProvider.notifier).logout();
        expect(scope.read(open).playlist?.title, isNot('private'));
        scope.listen(closed, (_, _) {});
        remote.lateDetail.complete(
          const PlaylistDetail(id: 'pending', title: 'private', author: 'A'),
        );
        await settle();
        for (final provider in [open, closed, pending]) {
          expect(scope.read(provider).playlist?.title, 'guest');
        }
      },
    );

    for (final logout in [true, false]) {
      test(
        'blocked channel switch loses to ${logout ? 'logout' : 'newer switch'}',
        () async {
          final store = _MemoryStore(sapisid: 'KEY', cookie: 'SID=1');
          final scope = container(store);
          await settle();
          final auth = scope.read(authProvider.notifier);
          final gate = store.blockPageSave = Completer<void>();
          final first = auth.switchChannel(
            const AccountChannel(pageId: 'A', userName: 'A'),
          );
          await settle();
          store.blockPageSave = null;
          final last = logout
              ? auth.logout()
              : auth.switchChannel(
                  const AccountChannel(pageId: 'B', userName: 'B'),
                );
          await settle();
          gate.complete();
          await Future.wait([first, last]);
          expect(scope.read(authProvider).isLoggedIn, !logout);
          expect(scope.read(authProvider).activePageId, logout ? null : 'B');
          expect(client.isAuthenticated, !logout);
          expect(client.activePageId, logout ? null : 'B');
          expect(store.pageId, logout ? null : 'B');
        },
      );
    }

    test('restores stored credentials after validating the real profile', () async {
      final c = container(_MemoryStore(sapisid: 'KEY', cookie: 'SID=1'));
      expect(c.read(authProvider).isRestoring, isTrue);
      await settle();
      final state = c.read(authProvider);
      expect(state.isRestoring, isFalse);
      expect(state.isLoggedIn, isTrue);
      expect(state.userName, 'Khoa');
      expect(state.userAvatar, 'https://img/large');
      expect(client.isAuthenticated, isTrue);
      expect(backend.requests.first.path, 'account/account_menu');
    });

    test('FLT-L1: checkLoginStatus unblocks isRestoring before account_menu completes', () async {
      final gate = Completer<void>();
      final slowClient = InnertubeClient(
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('account/account_menu')) {
            await gate.future;
            return http.Response.bytes(utf8.encode(jsonEncode(_menu())), 200);
          }
          return http.Response.bytes(utf8.encode(jsonEncode({'contents': {}})), 200);
        }),
      );
      addTearDown(slowClient.dispose);
      final c = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(
            _MemoryStore(sapisid: 'KEY', cookie: 'SID=1'),
          ),
          innertubeClientProvider.overrideWithValue(slowClient),
          clearLoginCookiesProvider.overrideWithValue(() async {}),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(authProvider).isRestoring, isTrue);
      await pumpEventQueue(times: 5);
      expect(c.read(authProvider).isRestoring, isFalse);
      expect(c.read(authProvider).isLoggedIn, isTrue);
      gate.complete();
      await settle();
      expect(c.read(authProvider).userName, 'Khoa');
    });

    test('nothing stored resolves to a clean signed-out state', () async {
      final c = container(_MemoryStore());
      await settle();
      expect(c.read(authProvider).isLoggedIn, isFalse);
      expect(c.read(authProvider).isRestoring, isFalse);
      expect(backend.requests, isEmpty);
    });

    test('an expired stored session clears storage and WebView cookies', () async {
      backend.respond = (_) => _loggedOut;
      final store = _MemoryStore(sapisid: 'KEY', cookie: 'SID=1');
      final c = container(store);
      await settle();
      await settle();
      final state = c.read(authProvider);
      expect(state.isLoggedIn, isFalse);
      expect(state.sessionExpired, isTrue);
      expect(store.sapisid, isNull);
      expect(store.clears, 1);
      expect(cookieClears, 1);
      expect(client.isAuthenticated, isFalse);
    });

    test('a transient network failure never wipes a stored session', () async {
      backend.respond = (_) => 500;
      final store = _MemoryStore(sapisid: 'KEY', cookie: 'SID=1');
      final c = container(store);
      await settle();
      await settle();
      expect(c.read(authProvider).isLoggedIn, isFalse);
      expect(c.read(authProvider).isRestoring, isFalse);
      expect(c.read(authProvider).errorMessage, isNotNull);
      expect(store.sapisid, 'KEY');
      expect(cookieClears, 0);
    });

    test('login saves the validated profile; invalid credentials are not saved', () async {
      final store = _MemoryStore();
      final c = container(store);
      await settle();
      await c
          .read(authProvider.notifier)
          .saveLoginSession(sapisid: 'KEY', cookieString: 'SID=1');
      expect(c.read(authProvider).userName, 'Khoa');
      expect(store.name, 'Khoa');
      expect(store.sapisid, 'KEY');

      final other = _MemoryStore();
      backend.respond = (_) => _loggedOut;
      final c2 = container(other);
      await settle();
      await expectLater(
        c2
            .read(authProvider.notifier)
            .saveLoginSession(sapisid: 'BAD', cookieString: 'SID=2'),
        throwsA(isA<SessionExpired>()),
      );
      expect(other.sapisid, isNull);
    });

    test('login and logout refetch Home with the new credentials', () async {
      final store = _MemoryStore();
      final c = container(store);
      c.listen(feedProvider, (_, _) {});
      await settle();
      int homes() => backend.requests.where((r) => r.path == 'browse').length;
      final anonymous = homes();
      expect(anonymous, 1);
      expect(
        backend.requests.last.headers.containsKey('Authorization'),
        isFalse,
      );

      await c
          .read(authProvider.notifier)
          .saveLoginSession(sapisid: 'KEY', cookieString: 'SID=1');
      await settle();
      expect(homes(), anonymous + 1);
      expect(
        backend.requests.last.headers['Authorization'],
        startsWith('SAPISIDHASH '),
      );

      await c.read(authProvider.notifier).logout();
      await settle();

      expect(c.read(authProvider).isLoggedIn, isFalse);
      expect(store.sapisid, isNull);
      expect(store.clears, 1);
      expect(cookieClears, 1);
      expect(client.isAuthenticated, isFalse);
      expect(homes(), anonymous + 2);
      expect(
        backend.requests.last.headers.containsKey('Authorization'),
        isFalse,
      );
    });

    test('W2.7: logout and account switch reset native playback identity non-blockingly', () async {
      final spy = _IdentityResetSpyService();
      addTearDown(spy.dispose);
      final c = ProviderContainer(
        overrides: [
          secureAuthStoreProvider.overrideWithValue(_MemoryStore()),
          innertubeClientProvider.overrideWithValue(client),
          clearLoginCookiesProvider.overrideWithValue(() async {
            cookieClears++;
          }),
          playerServiceProvider.overrideWithValue(spy),
        ],
      );
      addTearDown(c.dispose);
      c.read(authProvider);
      await settle();

      await c
          .read(authProvider.notifier)
          .saveLoginSession(sapisid: 'KEY', cookieString: 'SID=1');
      expect(spy.resets, 0);

      await c
          .read(authProvider.notifier)
          .saveLoginSession(sapisid: 'KEY_2', cookieString: 'SID=2');
      await settle();
      expect(spy.resets, 1);

      await c.read(authProvider.notifier).logout();
      await settle();
      expect(spy.resets, 2);
      expect(c.read(authProvider).isLoggedIn, isFalse);
    });
  });

  group('eager bootstrap', () {
    testWidgets(
      'stored credentials reach the first Home request, never a later Library visit',
      (t) async {
        final backend = _Backend();
        final client = InnertubeClient(httpClient: backend.httpClient);
        addTearDown(client.dispose);
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              secureAuthStoreProvider.overrideWithValue(
                _MemoryStore(sapisid: 'KEY', cookie: 'SID=1'),
              ),
              innertubeClientProvider.overrideWithValue(client),
            ],
            child: const KTuberApp(),
          ),
        );
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 20));
        }
        final browse = backend.requests.firstWhere((r) => r.path == 'browse');
        expect(browse.headers['Cookie'], 'SID=1');
        expect(browse.headers['Authorization'], startsWith('SAPISIDHASH '));
        expect(
          backend.requests.indexWhere((r) => r.path == 'account/account_menu'),
          lessThan(backend.requests.indexOf(browse)),
        );
      },
    );
  });

  group('GoogleLoginWebView navigation', () {
    late _WebPlatform platform;
    setUp(() {
      platform = _WebPlatform();
      WebViewPlatform.instance = platform;
    });

    Future<void> open(WidgetTester t) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => const GoogleLoginWebView()),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    testWidgets('system Back walks WebView history before leaving login', (t) async {
      await open(t);
      platform.history = 2;
      await t.binding.handlePopRoute();
      await t.pump();
      expect(platform.backs, 1);
      expect(find.byType(GoogleLoginWebView), findsOneWidget);

      platform.history = 0;
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(platform.backs, 1);
      expect(find.byType(GoogleLoginWebView), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('a main-frame error shows actionable UI and Retry reloads', (t) async {
      await open(t);
      final loads = platform.loads;
      platform.fail(
        const WebResourceError(
          errorCode: -2,
          description: 'net::ERR_INTERNET_DISCONNECTED',
          isForMainFrame: true,
        ),
      );
      await t.pump();
      expect(find.text('net::ERR_INTERNET_DISCONNECTED'), findsOneWidget);
      await t.tap(find.text('Thử lại'));
      await t.pump();
      expect(platform.loads, loads + 1);
      expect(find.text('net::ERR_INTERNET_DISCONNECTED'), findsNothing);
    });

    testWidgets('sub-resource errors do not replace the page', (t) async {
      await open(t);
      platform.fail(
        const WebResourceError(
          errorCode: -1,
          description: 'image blocked',
          isForMainFrame: false,
        ),
      );
      await t.pump();
      expect(find.text('image blocked'), findsNothing);
    });
  });
}

class _WebPlatform extends WebViewPlatform {
  int history = 0, backs = 0, loads = 0;
  WebResourceErrorCallback? _onError;
  PageEventCallback? onFinished;

  void fail(WebResourceError error) => _onError?.call(error);

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _WebController(params, this);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _WebDelegate(params, this);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _WebWidget(params);

  @override
  PlatformWebViewCookieManager createPlatformCookieManager(
    PlatformWebViewCookieManagerCreationParams params,
  ) => _Cookies(params);
}

class _WebController extends PlatformWebViewController {
  final _WebPlatform platform;
  _WebController(super.params, this.platform) : super.implementation();
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setUserAgent(String? userAgent) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}
  @override
  Future<void> loadRequest(LoadRequestParams params) async => platform.loads++;
  @override
  Future<bool> canGoBack() async => platform.history > 1;
  @override
  Future<void> goBack() async => platform.backs++;
}

class _WebDelegate extends PlatformNavigationDelegate {
  final _WebPlatform platform;
  _WebDelegate(super.params, this.platform) : super.implementation();
  @override
  Future<void> setOnPageStarted(PageEventCallback cb) async {}
  @override
  Future<void> setOnPageFinished(PageEventCallback cb) async =>
      platform.onFinished = cb;
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback cb) async =>
      platform._onError = cb;
}

class _WebWidget extends PlatformWebViewWidget {
  _WebWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _Cookies extends PlatformWebViewCookieManager {
  _Cookies(super.params) : super.implementation();
  @override
  Future<List<WebViewCookie>> getCookies(Uri url) async => const [];
}

class _IdentityResetSpyService extends KtuberPlayerService {
  int resets = 0;

  @override
  Future<bool> resetPlaybackIdentityContext() async {
    resets++;
    return true;
  }

  @override
  Future<void> dispose() async {}
}
