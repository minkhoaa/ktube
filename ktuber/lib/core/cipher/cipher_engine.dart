import 'quickjs_runtime.dart';
import 'base_js_cache.dart';

class CipherEngine {
  final QuickJsRuntime _runtime;
  final BaseJsCache _cache;
  bool _ready = false;

  CipherEngine({QuickJsRuntime? runtime, BaseJsCache? cache})
      : _runtime = runtime ?? QuickJsRuntime(),
        _cache = cache ?? BaseJsCache();

  bool get isReady => _ready;

  Future<void> initialize({String? mockBaseJsContent, String? baseJsUrl}) async {
    String jsContent = '';
    if (mockBaseJsContent != null && mockBaseJsContent.isNotEmpty) {
      jsContent = mockBaseJsContent;
      _cache.setCachedJs(mockBaseJsContent);
    } else if (baseJsUrl != null && baseJsUrl.isNotEmpty) {
      jsContent = await _cache.fetchBaseJs(baseJsUrl);
    }

    if (jsContent.isNotEmpty) {
      await _runtime.init(jsContent);
      _ready = true;
    }
  }

  String decipherSignature(String cipherSignature) {
    if (!_ready) {
      return cipherSignature;
    }
    try {
      // Escape special characters in signature
      final escaped = cipherSignature.replaceAll("'", "\\'");
      return _runtime.evalString("decipher('$escaped')");
    } catch (_) {
      return cipherSignature;
    }
  }

  String deThrottleNParam(String nParam) {
    if (!_ready) {
      return nParam;
    }
    try {
      final escaped = nParam.replaceAll("'", "\\'");
      return _runtime.evalString("deThrottle('$escaped')");
    } catch (_) {
      return nParam;
    }
  }

  Future<String> resolveStreamUrl(String rawUrl) async {
    final uri = Uri.parse(rawUrl);
    final queryParams = Map<String, String>.from(uri.queryParameters);

    // Resolve signature if present in query parameter 's'
    if (queryParams.containsKey('s')) {
      final signature = queryParams['s']!;
      final signatureParamName = queryParams['sp'] ?? 'sig';
      final decrypted = decipherSignature(signature);
      queryParams.remove('s');
      queryParams[signatureParamName] = decrypted;
    }

    // Resolve throttled n-param if present
    if (queryParams.containsKey('n')) {
      final nVal = queryParams['n']!;
      final deThrottled = deThrottleNParam(nVal);
      queryParams['n'] = deThrottled;
    }

    return uri.replace(queryParameters: queryParams).toString();
  }

  void dispose() {
    _runtime.dispose();
    _ready = false;
  }
}
