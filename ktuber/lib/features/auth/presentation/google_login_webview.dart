import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/innertube/innertube_context.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/yt_theme.dart';
import '../providers/auth_provider.dart';
import '../services/silent_cookie_refresher.dart';

class GoogleLoginWebView extends ConsumerStatefulWidget {
  const GoogleLoginWebView({super.key});

  @override
  ConsumerState<GoogleLoginWebView> createState() => _GoogleLoginWebViewState();
}

class _GoogleLoginWebViewState extends ConsumerState<GoogleLoginWebView> {
  late final WebViewController _controller;
  bool _isLoading = true;
  bool _loginHandled = false;
  bool _isDesktopMode = false;
  String? _error;

  String get _activeUserAgent =>
      _isDesktopMode ? InnertubeContext.webUserAgent : kMobileChromeUserAgent;

  Uri get _signInUri => Uri.parse(
    _isDesktopMode
        ? 'https://www.youtube.com/signin'
        : 'https://m.youtube.com/signin',
  );

  void _showLoginError(String message) {
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _error = message;
    });
  }

  Future<void> _loadSignInPage() async {
    setState(() {
      _error = null;
      _isLoading = true;
    });
    try {
      await _controller.loadRequest(_signInUri);
    } catch (_) {
      _showLoginError('Không tải được trang đăng nhập.');
    }
  }

  Future<void> _toggleDesktopMode() async {
    if (_loginHandled) return;
    setState(() {
      _isDesktopMode = !_isDesktopMode;
      _error = null;
      _isLoading = true;
    });
    try {
      await _controller.setUserAgent(_activeUserAgent);
      await _controller.loadRequest(_signInUri);
    } catch (_) {
      _showLoginError('Không thể chuyển đổi chế độ hiển thị.');
    }
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_activeUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) {
              _showLoginError(error.description);
            }
          },
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() => _isLoading = true);
            _checkCookies(url);
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            _checkCookies(url);
          },
        ),
      );
    enableAndroidThirdPartyCookies(_controller).whenComplete(() {
      if (mounted) _loadSignInPage();
    });
  }

  Future<void> _checkCookies(String url) async {
    if (_loginHandled || !mounted || _error != null && _isLoading) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !(uri.host == 'youtube.com' || uri.host.endsWith('.youtube.com'))) {
      return;
    }
    try {
      final cookieManager = WebViewCookieManager();
      final result = await collectYouTubeCookieResult(cookieManager);
      if (_loginHandled || !mounted) return;
      if (result.status == RefreshStatus.temporarilyUnavailable) {
        _showLoginError('Không đọc được cookie đăng nhập.');
        return;
      }
      final extracted = result.credentials;

      if (extracted != null) {
        if (_loginHandled || !mounted) return;
        _loginHandled = true;
        try {
          await ref
              .read(authProvider.notifier)
              .saveLoginSession(
                sapisid: extracted.sapisid,
                cookieString: extracted.cookieString,
              );
          if (mounted) {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop(true);
            }
          }
        } catch (_) {
          _loginHandled = false;
          _showLoginError('Không thể xác minh hoặc lưu phiên đăng nhập.');
        }
      }
    } catch (_) {
      if (!_loginHandled) _showLoginError('Không đọc được cookie đăng nhập.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || _loginHandled) return;
        try {
          final back = await _controller.canGoBack();
          if (!context.mounted || _loginHandled) return;
          if (back) {
            await _controller.goBack();
          } else {
            _loginHandled = true;
            Navigator.pop(context, false);
          }
        } catch (_) {
          _showLoginError('Không thể quay lại trang trước.');
        }
      },
      child: Scaffold(
        backgroundColor: p.canvas,
        appBar: AppBar(
          backgroundColor: p.canvas,
          title: Text(
            'Đăng nhập tài khoản Google',
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          leading: IconButton(
            tooltip: 'Đóng',
            icon: const Icon(KtuberIcons.close),
            onPressed: () {
              if (_loginHandled) return;
              _loginHandled = true;
              final navigator = Navigator.of(context);
              if (navigator.canPop()) {
                navigator.pop(false);
              }
            },
          ),
          actions: [
            IconButton(
              tooltip: _isDesktopMode
                  ? 'Chuyển sang giao diện di động'
                  : 'Chuyển sang giao diện máy tính',
              icon: Icon(
                _isDesktopMode ? KtuberIcons.mobile : KtuberIcons.desktop,
              ),
              onPressed: _toggleDesktopMode,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Stack(
            children: [
              WebViewWidget(controller: _controller),
              if (_error != null)
                ColoredBox(
                  color: p.canvas,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(KtuberIcons.error, size: 42, color: p.danger),
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: p.inkPrimary),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _loadSignInPage,
                            child: const Text('Thử lại'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_isLoading)
                Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: p.actionBg,
                    backgroundColor: Colors.transparent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
