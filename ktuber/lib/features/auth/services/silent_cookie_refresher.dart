import 'dart:async';

import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/innertube/innertube_context.dart';

typedef ExtractedAuthCookies = ({String sapisid, String cookieString});

const String kMobileChromeUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36';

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

const _www = 'https://www.youtube.com';
const _mobile = 'https://m.youtube.com';
const _channel = MethodChannel('com.ktuber/auth_cookies');
const _authNames = {
  'SID',
  'HSID',
  'SSID',
  'APISID',
  'SAPISID',
  'SIDCC',
  '__Secure-1PSID',
  '__Secure-3PSID',
  '__Secure-1PAPISID',
  '__Secure-3PAPISID',
  '__Secure-1PSIDTS',
  '__Secure-3PSIDTS',
  '__Secure-1PSIDCC',
  '__Secure-3PSIDCC',
};

bool needsCookieRepair(String header, String sapisid) {
  for (final pair in header.split(';')) {
    final split = pair.indexOf('=');
    if (split < 0 || !_authNames.contains(pair.substring(0, split).trim())) {
      continue;
    }
    if (pair.substring(split + 1).trim().isEmpty) return true;
  }
  final parsed = parseYouTubeCookieHeaders(header, null);
  return parsed != null && parsed.sapisid != sapisid;
}

ExtractedAuthCookies? parseYouTubeCookieHeaders(String? www, String? mobile) {
  final merged = <String, String>{};
  void add(String? header, {required bool mobileOnly}) {
    for (final piece in (header ?? '').split(';')) {
      final pair = piece.trim();
      final separator = pair.indexOf('=');
      if (separator <= 0 || pair.contains(RegExp(r'[\r\n]'))) continue;
      final name = pair.substring(0, separator).trim();
      final value = pair.substring(separator + 1);
      if (name.isEmpty || mobileOnly && !_authNames.contains(name)) continue;
      if (merged[name]?.isNotEmpty == true || mobileOnly && value.isEmpty) {
        continue;
      }
      merged[name] = value;
    }
  }

  add(www, mobileOnly: false);
  add(mobile, mobileOnly: true);
  final primary = merged['SAPISID'];
  final key = primary != null && primary.isNotEmpty
      ? primary
      : merged['__Secure-3PAPISID'];
  if (key == null || key.isEmpty) return null;
  return (
    sapisid: key,
    cookieString: merged.entries.map((e) => '${e.key}=${e.value}').join('; '),
  );
}

enum RefreshStatus {
  refreshed,
  noUsableSession,
  temporarilyUnavailable,
  identityMismatch,
  unsupportedPlatform,
}

class CookieRefreshResult {
  final RefreshStatus status;
  final ExtractedAuthCookies? credentials;
  const CookieRefreshResult.unavailable()
    : status = RefreshStatus.temporarilyUnavailable,
      credentials = null;
  const CookieRefreshResult.unsupported()
    : status = RefreshStatus.unsupportedPlatform,
      credentials = null;
  const CookieRefreshResult.fromCookies(this.credentials)
    : status = credentials == null
          ? RefreshStatus.noUsableSession
          : RefreshStatus.refreshed;
}

Future<CookieRefreshResult> readAndroidYouTubeCookies() async {
  try {
    final headers = await _channel.invokeMapMethod<String, String?>(
      'getYouTubeCookies',
    );
    if (headers == null ||
        !headers.containsKey(_www) ||
        !headers.containsKey(_mobile)) {
      return const CookieRefreshResult.unavailable();
    }
    return CookieRefreshResult.fromCookies(
      parseYouTubeCookieHeaders(headers[_www], headers[_mobile]),
    );
  } catch (_) {
    return const CookieRefreshResult.unavailable();
  }
}

Future<CookieRefreshResult> collectYouTubeCookieResult(
  WebViewCookieManager manager,
) async {
  if (manager.platform is AndroidWebViewCookieManager) {
    return readAndroidYouTubeCookies();
  }
  Future<String> read(String origin) async {
    final cookies = await manager.getCookies(domain: Uri.parse(origin));
    return cookies.map((c) => '${c.name}=${c.value}').join('; ');
  }

  try {
    return CookieRefreshResult.fromCookies(
      parseYouTubeCookieHeaders(await read(_www), await read(_mobile)),
    );
  } catch (_) {
    return const CookieRefreshResult.unavailable();
  }
}

Future<ExtractedAuthCookies?> collectYouTubeAuthCookies(
  WebViewCookieManager cookieManager,
) async => (await collectYouTubeCookieResult(cookieManager)).credentials;

class SilentCookieRefresher {
  SilentCookieRefresher({
    this.timeout = const Duration(seconds: 8),
    Future<ExtractedAuthCookies?> Function()? loader,
  }) : _loader = loader;

  final Duration timeout;
  final Future<ExtractedAuthCookies?> Function()? _loader;
  final _inFlight = <Object, Future<CookieRefreshResult>>{};

  Future<ExtractedAuthCookies?> refresh() async =>
      (await refreshResult(this)).credentials;

  Future<CookieRefreshResult> refreshResult(Object owner) =>
      _inFlight.putIfAbsent(
        owner,
        () => _executeCookieRefresh().whenComplete(() {
          _inFlight.remove(owner);
        }),
      );

  Future<CookieRefreshResult> recollect(Object owner) async {
    if (_loader != null) return refreshResult(owner);
    try {
      if (WebViewPlatform.instance == null) {
        return const CookieRefreshResult.unsupported();
      }
      return await collectYouTubeCookieResult(
        WebViewCookieManager(),
      ).timeout(timeout);
    } catch (_) {
      return const CookieRefreshResult.unavailable();
    }
  }

  Future<CookieRefreshResult> _executeCookieRefresh() async {
    try {
      if (_loader != null) {
        return CookieRefreshResult.fromCookies(
          await _loader().timeout(timeout),
        );
      }
      if (WebViewPlatform.instance == null) {
        return const CookieRefreshResult.unsupported();
      }
      return await _refreshViaWebView().timeout(timeout);
    } catch (_) {
      return const CookieRefreshResult.unavailable();
    }
  }

  Future<CookieRefreshResult> _refreshViaWebView() async {
    final completer = Completer<CookieRefreshResult>();
    final manager = WebViewCookieManager();
    final controller = WebViewController();
    void finish(CookieRefreshResult result) {
      if (!completer.isCompleted) completer.complete(result);
    }

    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(InnertubeContext.webUserAgent);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (url) async {
          if (completer.isCompleted) return;
          final uri = Uri.tryParse(url);
          if (uri == null ||
              uri.scheme != 'https' ||
              !const {
                'www.youtube.com',
                'm.youtube.com',
                'youtube.com',
              }.contains(uri.host)) {
            finish(const CookieRefreshResult.unavailable());
            return;
          }
          finish(await collectYouTubeCookieResult(manager));
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame != false) {
            finish(const CookieRefreshResult.unavailable());
          }
        },
        onHttpError: (error) {
          final uri = error.request?.uri;
          if (uri == null || uri.path.isEmpty || uri.path == '/') {
            finish(const CookieRefreshResult.unavailable());
          }
        },
      ),
    );
    await enableAndroidThirdPartyCookies(controller);
    await controller.loadRequest(Uri.parse(_mobile));
    return completer.future;
  }
}
