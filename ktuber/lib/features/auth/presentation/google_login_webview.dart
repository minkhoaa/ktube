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
      )
      ..loadRequest(Uri.parse('https://m.youtube.com/signin'));
  }

  Future<void> _checkCookies(String url) async {
    if (_loginHandled || !mounted) return;
    try {
      final cookieManager = WebViewCookieManager();
      // On m.youtube.com domains
      final cookies = await cookieManager.getCookies(
        domain: Uri.parse('https://m.youtube.com'),
      );
      if (_loginHandled || !mounted) return;

      String sapisid = '';
      final StringBuffer cookieBuffer = StringBuffer();

      for (final c in cookies) {
        cookieBuffer.write('${c.name}=${c.value}; ');
        if (c.name == 'SAPISID' || c.name == '__Secure-3PAPISID') {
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
                userName: 'Google User',
              );
          if (mounted) {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop(true);
            }
          }
        } catch (_) {
          _loginHandled = false;
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
    );
  }
}
