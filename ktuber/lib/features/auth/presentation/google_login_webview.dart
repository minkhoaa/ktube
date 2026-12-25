import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/innertube/innertube_context.dart';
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

  void _failed(String message) {
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _error = message;
    });
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _isLoading = true;
    });
    try {
      await _controller.loadRequest(_signInUri);
    } catch (_) {
      _failed('Không tải được trang đăng nhập.');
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
      _failed('Không thể chuyển đổi chế độ hiển thị.');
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
            if (error.isForMainFrame != false) _failed(error.description);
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
      if (mounted) _load();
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
      final extracted = await collectYouTubeAuthCookies(cookieManager);
      if (_loginHandled || !mounted) return;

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
          _failed('Không thể xác minh hoặc lưu phiên đăng nhập.');
        }
      }
    } catch (_) {
      if (!_loginHandled) _failed('Không đọc được cookie đăng nhập.');
    }
  }

  @override
  Widget build(BuildContext context) {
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
          _failed('Không thể quay lại trang trước.');
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0F0F),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F0F0F),
          title: const Text(
            'Đăng nhập tài khoản Google',
            style: TextStyle(fontSize: 16),
          ),
          leading: IconButton(
            tooltip: 'Đóng',
            icon: const Icon(Icons.close),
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
                _isDesktopMode ? Icons.phone_android : Icons.desktop_windows,
              ),
              onPressed: _toggleDesktopMode,
            ),
          ],
        ),
        body: Stack(
          children: [
            WebViewWidget(controller: _controller),
            if (_error != null)
              Center(
                child: Material(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_isLoading)
              const Align(
                alignment: Alignment.topCenter,
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: Color(0xffff0033),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
