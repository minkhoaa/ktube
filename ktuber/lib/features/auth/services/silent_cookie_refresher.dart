import 'dart:async';

import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/innertube/innertube_context.dart';

typedef ExtractedAuthCookies = ({String sapisid, String cookieString});

const String kMobileChromeUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36';

/// Enables third-party cookies on Android WebView so Google OAuth redirects
/// between `accounts.google.com` and `youtube.com` keep their session.
Future<void> enableAndroidThirdPartyCookies(
  WebViewController controller,
) async {
  final platformController = controller.platform;
  if (platformController is AndroidWebViewController) {
    final cookieManager = WebViewCookieManager().platform;
    if (cookieManager is AndroidWebViewCookieManager) {
      await cookieManager.setAcceptThirdPartyCookies(platformController, true);
    }
  }
}

/// Reads cookies for both `www.youtube.com` and `m.youtube.com`, deduplicates
/// them by cookie name, and extracts `SAPISID` (falling back to
/// `__Secure-3PAPISID`).
Future<ExtractedAuthCookies?> collectYouTubeAuthCookies(
  WebViewCookieManager cookieManager,
) async {
  final merged = <String, String>{};
  for (final domain in const [
    'https://www.youtube.com',
    'https://m.youtube.com',
  ]) {
    try {
      final cookies = await cookieManager.getCookies(domain: Uri.parse(domain));
      for (final c in cookies) {
        if (c.name.isEmpty) continue;
        if (!merged.containsKey(c.name) || c.value.isNotEmpty) {
          merged[c.name] = c.value;
        }
      }
    } catch (_) {
      // Continue trying the other domain.
    }
  }

  final sapisid = (merged['SAPISID']?.isNotEmpty == true)
      ? merged['SAPISID']!
      : (merged['__Secure-3PAPISID'] ?? '');
  if (sapisid.isEmpty) return null;

  final cookieString = merged.entries
      .map((e) => '${e.key}=${e.value}')
      .join('; ');
  return (sapisid: sapisid, cookieString: cookieString);
}

/// Refreshes YouTube auth cookies in the background using a headless
/// [WebViewController] that reuses persistent cookies in [WebViewCookieManager].
///
/// Calls are single-flight deduplicated so concurrent `SessionExpired` errors
/// trigger only one WebView reload.
class SilentCookieRefresher {
  SilentCookieRefresher({
    this.timeout = const Duration(seconds: 8),
    Future<ExtractedAuthCookies?> Function()? loader,
  }) : _loader = loader;

  final Duration timeout;
  final Future<ExtractedAuthCookies?> Function()? _loader;
  Future<ExtractedAuthCookies?>? _inFlight;

  Future<ExtractedAuthCookies?> refresh() {
    final existing = _inFlight;
    if (existing != null) return existing;

    final future = _run().whenComplete(() {
      _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  Future<ExtractedAuthCookies?> _run() async {
    try {
      if (_loader != null) {
        return await _loader().timeout(timeout, onTimeout: () => null);
      }
      return await _refreshViaWebView().timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  Future<ExtractedAuthCookies?> _refreshViaWebView() async {
    final completer = Completer<ExtractedAuthCookies?>();
    final cookieManager = WebViewCookieManager();

    Future<void> checkAndComplete() async {
      if (completer.isCompleted) return;
      final cookies = await collectYouTubeAuthCookies(cookieManager);
      if (cookies != null && !completer.isCompleted) {
        completer.complete(cookies);
      }
    }

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(InnertubeContext.webUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) => unawaited(checkAndComplete()),
          onWebResourceError: (error) {
            if (error.isForMainFrame != false && !completer.isCompleted) {
              completer.complete(null);
            }
          },
        ),
      );

    await enableAndroidThirdPartyCookies(controller);
    await controller.loadRequest(Uri.parse('https://m.youtube.com'));
    return completer.future;
  }
}
