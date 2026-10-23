import 'dart:convert';
import 'package:http/http.dart' as http;

class BaseJsCache {
  String? _cachedJs;
  DateTime? _lastFetched;
  final Duration cacheTtl;

  BaseJsCache({this.cacheTtl = const Duration(hours: 24)});

  String? get cachedJs => _cachedJs;

  void setCachedJs(String content) {
    _cachedJs = content;
    _lastFetched = DateTime.now();
  }

  bool get isExpired {
    if (_cachedJs == null || _lastFetched == null) return true;
    return DateTime.now().difference(_lastFetched!) > cacheTtl;
  }

  Future<String> fetchBaseJs(String baseJsUrl, {http.Client? client}) async {
    if (!isExpired && _cachedJs != null) {
      return _cachedJs!;
    }
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient.get(Uri.parse(baseJsUrl), headers: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      });
      if (response.statusCode == 200) {
        _cachedJs = response.body;
        _lastFetched = DateTime.now();
        return _cachedJs!;
      } else {
        throw Exception('Failed to fetch base.js: HTTP ${response.statusCode}');
      }
    } finally {
      if (client == null) httpClient.close();
    }
  }
}
