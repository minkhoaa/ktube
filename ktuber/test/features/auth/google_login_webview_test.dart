import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ktuber/features/auth/services/silent_cookie_refresher.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewCookieManager;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/auth/presentation/google_login_webview.dart';
import 'package:ktuber/features/auth/providers/auth_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('[P0-9] GoogleLoginWebView double-pop race & unmounted setState guards', () {
    late _FakeWebViewPlatform fakePlatform;

    setUp(() {
      fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
    });

    test('fake cookie manager bypasses the native bridge', () async {
      const channel = MethodChannel('com.ktuber/auth_cookies');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        calls++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      fakePlatform.cookiesToReturn = const [
        WebViewCookie(name: 'SAPISID', value: 'fake==', domain: 'youtube.com'),
      ];
      final auth = await collectYouTubeAuthCookies(WebViewCookieManager());
      expect(auth?.sapisid, 'fake==');
      expect(calls, 0);
    });

    testWidgets(
      'concurrent onPageStarted + onPageFinished with SAPISID cookies save session once and pop exactly once (never pops underlying route)',
      (tester) async {
        final saveCompleter = Completer<void>();
        var saveCount = 0;
        final spyAuth = _SpyAuthNotifier(
          onSave: () {
            saveCount++;
            return saveCompleter.future;
          },
        );

        fakePlatform.cookiesToReturn = const [
          WebViewCookie(
            name: 'SAPISID',
            value: 'secret_sapisid_123',
            domain: 'https://m.youtube.com',
          ),
          WebViewCookie(
            name: 'SID',
            value: 'sid_abc',
            domain: 'https://m.youtube.com',
          ),
        ];

        bool? loginResult;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((ref) => spyAuth),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () async {
                      loginResult = await Navigator.of(context).push<bool>(
                        MaterialPageRoute<bool>(
                          builder: (_) => const GoogleLoginWebView(),
                        ),
                      );
                    },
                    child: const Text('Underlying Library Route'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Underlying Library Route'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(GoogleLoginWebView), findsOneWidget);

        final cookieCompleter = Completer<List<WebViewCookie>>();
        fakePlatform.pendingCookies = cookieCompleter;

        final delegate = fakePlatform.lastDelegate!;
        delegate.onPageStarted?.call('https://m.youtube.com/?redirect=1');
        delegate.onPageFinished?.call('https://m.youtube.com/?redirect=1');
        delegate.onPageStarted?.call('https://m.youtube.com/?redirect=2');
        delegate.onPageFinished?.call('https://m.youtube.com/?redirect=2');
        await tester.pump();

        cookieCompleter.complete(fakePlatform.cookiesToReturn);
        await tester.pump();
        await tester.pump();

        await tester.tap(find.byIcon(KtuberIcons.close));
        await tester.pump();

        expect(saveCount, 1);
        expect(find.byType(GoogleLoginWebView), findsOneWidget);

        saveCompleter.complete();
        await tester.pumpAndSettle();

        expect(loginResult, isTrue);
        expect(find.byType(GoogleLoginWebView), findsNothing);
        expect(find.text('Underlying Library Route'), findsOneWidget);

        delegate.onPageStarted?.call('https://m.youtube.com/late_start');
        delegate.onPageFinished?.call('https://m.youtube.com/late_finish');
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'saveLoginSession error resets _loginHandled so subsequent redirect succeeds cleanly',
      (tester) async {
        var saveAttempts = 0;
        final spyAuth = _SpyAuthNotifier(
          onSave: () async {
            saveAttempts++;
            if (saveAttempts == 1) {
              throw Exception('Transient secure storage error');
            }
          },
        );

        fakePlatform.cookiesToReturn = const [
          WebViewCookie(
            name: '__Secure-3PAPISID',
            value: 'secure_sapisid_999',
            domain: 'https://m.youtube.com',
          ),
        ];

        bool? loginResult;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((ref) => spyAuth),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () async {
                      loginResult = await Navigator.of(context).push<bool>(
                        MaterialPageRoute<bool>(
                          builder: (_) => const GoogleLoginWebView(),
                        ),
                      );
                    },
                    child: const Text('Root'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Root'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final delegate = fakePlatform.lastDelegate!;

        delegate.onPageFinished?.call('https://m.youtube.com/attempt1');
        await tester.pump();
        await tester.pump();
        expect(saveAttempts, 1);
        expect(find.byType(GoogleLoginWebView), findsOneWidget);

        delegate.onPageFinished?.call('https://m.youtube.com/attempt2');
        await tester.pump();
        await tester.pumpAndSettle();
        expect(saveAttempts, 2);
        expect(loginResult, isTrue);
        expect(find.byType(GoogleLoginWebView), findsNothing);
        expect(find.text('Root'), findsOneWidget);
      },
    );
  });
}

class _FakeWebViewPlatform extends WebViewPlatform {
  List<WebViewCookie> cookiesToReturn = const [];
  Completer<List<WebViewCookie>>? pendingCookies;
  _FakeNavigationDelegate? lastDelegate;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _FakeWebViewController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    lastDelegate = _FakeNavigationDelegate(params);
    return lastDelegate!;
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);

  @override
  PlatformWebViewCookieManager createPlatformCookieManager(
    PlatformWebViewCookieManagerCreationParams params,
  ) => _FakeCookieManager(
    params,
    () => pendingCookies?.future ?? Future.value(cookiesToReturn),
  );
}

class _FakeWebViewController extends PlatformWebViewController {
  _FakeWebViewController(super.params) : super.implementation();

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setUserAgent(String? userAgent) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {}
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  PageEventCallback? onPageStarted;
  PageEventCallback? onPageFinished;

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}

  _FakeNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {
    this.onPageStarted = onPageStarted;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {
    this.onPageFinished = onPageFinished;
  }
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _FakeCookieManager extends PlatformWebViewCookieManager {
  final Future<List<WebViewCookie>> Function() _cookiesGetter;

  _FakeCookieManager(super.params, this._cookiesGetter)
    : super.implementation();

  @override
  Future<List<WebViewCookie>> getCookies(Uri url) => _cookiesGetter();
}

class _SpyAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  final Future<void> Function() onSave;

  _SpyAuthNotifier({required this.onSave}) : super(const AuthState());

  @override
  Future<void> saveLoginSession({
    required String sapisid,
    required String cookieString,
    String? userName,
    String? userAvatar,
  }) => onSave();

  @override
  Future<void> checkLoginStatus() async {}

  @override
  Future<void> logout() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
