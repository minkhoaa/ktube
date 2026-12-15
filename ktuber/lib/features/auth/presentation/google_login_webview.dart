import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../providers/auth_provider.dart';

class GoogleLoginWebView extends ConsumerStatefulWidget {
  const GoogleLoginWebView({super.key});

  @override
  ConsumerState<GoogleLoginWebView> createState() => _GoogleLoginWebViewState();
}

class _GoogleLoginWebViewState extends ConsumerState<GoogleLoginWebView> {
  late final WebViewController _controller;
  bool _isLoading = true;
  bool _loginHandled = false;
  String? _error;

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
      await _controller.loadRequest(Uri.parse('https://m.youtube.com/signin'));
    } catch (_) {
      _failed('Không tải được trang đăng nhập.');
    }
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Mobile Safari/537.36',
      )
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
    _load();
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
      final cookies = await cookieManager.getCookies(
        domain: Uri.parse('https://www.youtube.com'),
      );
      if (_loginHandled || !mounted) return;

      String sapisid = '';
      final StringBuffer cookieBuffer = StringBuffer();

      for (final c in cookies) {
        cookieBuffer.write('${c.name}=${c.value}; ');
        if (c.name == 'SAPISID' ||
            (sapisid.isEmpty && c.name == '__Secure-3PAPISID')) {
          sapisid = c.value;
        }
      }

      if (sapisid.isNotEmpty) {
        if (_loginHandled || !mounted) return;
        _loginHandled = true;
        try {
          await ref
              .read(authProvider.notifier)
              .saveLoginSession(
                sapisid: sapisid,
                cookieString: cookieBuffer.toString(),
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
