import 'base_js_cache.dart';

typedef CipherTransform = String Function(String input);

/// Lightweight pure-Dart cipher interface (no `flutter_js` / QuickJS dependency).
///
/// Modern mobile InnerTube clients (`IOS 20.10.4`, `ANDROID 20.10.38`,
/// `ANDROID_VR 1.65.10`) return direct URLs without JS signature ciphering.
/// Optional [signatureDecipherer] and [nParamSolver] callbacks can be plugged
/// in if a caller needs custom deciphering without bundling a JS engine.
class CipherEngine {
  final BaseJsCache _cache;
  CipherTransform? _signatureDecipherer;
  CipherTransform? _nParamSolver;
  bool _ready = false;

  CipherEngine({
    BaseJsCache? cache,
    CipherTransform? signatureDecipherer,
    CipherTransform? nParamSolver,
  }) : _cache = cache ?? BaseJsCache(),
       _signatureDecipherer = signatureDecipherer,
       _nParamSolver = nParamSolver,
       _ready = signatureDecipherer != null || nParamSolver != null;

  bool get isReady => _ready;

  BaseJsCache get cache => _cache;

  Future<void> initialize({
    String? baseJsUrl,
    CipherTransform? signatureDecipherer,
    CipherTransform? nParamSolver,
  }) async {
    if (signatureDecipherer != null) {
      _signatureDecipherer = signatureDecipherer;
    }
    if (nParamSolver != null) {
      _nParamSolver = nParamSolver;
    }
    if (baseJsUrl != null && baseJsUrl.isNotEmpty) {
      await _cache.fetchBaseJs(baseJsUrl);
    }
    _ready = _signatureDecipherer != null || _nParamSolver != null;
  }

  String decipherSignature(String cipherSignature) {
    final fn = _signatureDecipherer;
    if (!_ready || fn == null || cipherSignature.isEmpty) {
      return cipherSignature;
    }
    try {
      return fn(cipherSignature);
    } catch (_) {
      return cipherSignature;
    }
  }

  String deThrottleNParam(String nParam) {
    final fn = _nParamSolver;
    if (!_ready || fn == null || nParam.isEmpty) {
      return nParam;
    }
    try {
      return fn(nParam);
    } catch (_) {
      return nParam;
    }
  }

  /// Resolves either a direct URL (with optional `s`/`n` query params) or an
  /// encoded `signatureCipher` query string (`s=...&sp=sig&url=...`).
  /// Never corrupts URLs when no transform is registered.
  Future<String> resolveStreamUrl(String rawUrl) async {
    if (rawUrl.isEmpty) return rawUrl;

    Uri uri;
    Map<String, String> queryParams;

    if (!rawUrl.startsWith('http://') &&
        !rawUrl.startsWith('https://') &&
        rawUrl.contains('url=')) {
      final cipherParams = Uri.splitQueryString(rawUrl);
      final targetUrl = cipherParams['url'];
      if (targetUrl == null || targetUrl.isEmpty) return rawUrl;
      uri = Uri.parse(targetUrl);
      queryParams = Map<String, String>.from(uri.queryParameters);
      if (cipherParams.containsKey('s')) {
        queryParams['s'] = cipherParams['s']!;
      }
      if (cipherParams.containsKey('sp')) {
        queryParams['sp'] = cipherParams['sp']!;
      }
    } else {
      uri = Uri.parse(rawUrl);
      queryParams = Map<String, String>.from(uri.queryParameters);
    }

    bool changed = false;

    if (queryParams.containsKey('s') && _signatureDecipherer != null) {
      final signature = queryParams['s']!;
      final signatureParamName = queryParams['sp'] ?? 'sig';
      final decrypted = decipherSignature(signature);
      queryParams.remove('s');
      queryParams.remove('sp');
      queryParams[signatureParamName] = decrypted;
      changed = true;
    }

    if (queryParams.containsKey('n') && _nParamSolver != null) {
      final nVal = queryParams['n']!;
      final deThrottled = deThrottleNParam(nVal);
      if (deThrottled != nVal) {
        queryParams['n'] = deThrottled;
        changed = true;
      }
    }

    if (!changed && rawUrl.startsWith('http')) {
      return rawUrl;
    }

    return uri.replace(queryParameters: queryParams).toString();
  }

  void dispose() {
    _signatureDecipherer = null;
    _nParamSolver = null;
    _ready = false;
  }
}
