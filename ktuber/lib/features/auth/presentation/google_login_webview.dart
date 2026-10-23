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
            setState(() => _isLoading = true);
            _checkCookies(url);
          },
          onPageFinished: (url) {
            setState(() => _isLoading = false);
            _checkCookies(url);
          },
        ),
      )
      ..loadRequest(Uri.parse('https://m.youtube.com/signin'));
  }

  Future<void> _checkCookies(String url) async {
    try {
      final cookieManager = WebViewCookieManager();
      // On m.youtube.com domains
      final cookies = await cookieManager.getCookies(domain: Uri.parse('https://m.youtube.com'));
      String sapisid = '';
      final StringBuffer cookieBuffer = StringBuffer();

      for (final c in cookies) {
        cookieBuffer.write('${c.name}=${c.value}; ');
        if (c.name == 'SAPISID' || c.name == '__Secure-3PAPISID') {
          sapisid = c.value;
        }
      }

      if (sapisid.isNotEmpty) {
        await ref.read(authProvider.notifier).saveLoginSession(
              sapisid: sapisid,
              cookieString: cookieBuffer.toString(),
              userName: 'Google User',
            );
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF212121),
        title: const Text('Đăng nhập tài khoản Google', style: TextStyle(fontSize: 16)),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ),
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_isLoading)
            const Center(
              child: CircularProgressIndicator(color: Colors.red),
            ),
        ],
      ),
    );
  }
}
