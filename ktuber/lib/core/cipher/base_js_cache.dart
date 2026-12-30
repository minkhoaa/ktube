import 'dart:collection';
import 'package:http/http.dart' as http;

class BaseJsCacheKey {
  final String resourceId;
  final String version;

  const BaseJsCacheKey({required this.resourceId, required this.version});

  factory BaseJsCacheKey.fromUrl(
    String url, {
    String? resourceId,
    String? version,
  }) {
    final uri = Uri.tryParse(url);
    final segments = uri?.pathSegments ?? const <String>[];
    String derivedVersion = version?.trim() ?? '';
    String derivedResource = resourceId?.trim() ?? '';

    final playerIdx = segments.indexOf('player');
    if (derivedVersion.isEmpty &&
        playerIdx >= 0 &&
        playerIdx + 1 < segments.length) {
      derivedVersion = segments[playerIdx + 1];
    }
    if (derivedVersion.isEmpty && uri != null) {
      derivedVersion = uri.queryParameters['v'] ?? '';
    }
    if (derivedVersion.isEmpty) {
      derivedVersion = url;
    }

    if (derivedResource.isEmpty) {
      if (uri != null && uri.host.isNotEmpty) {
        final fileName = segments.isNotEmpty ? segments.last : uri.path;
        derivedResource = '${uri.host}/$fileName';
      } else {
        derivedResource = url;
      }
    }

    return BaseJsCacheKey(resourceId: derivedResource, version: derivedVersion);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BaseJsCacheKey &&
          resourceId == other.resourceId &&
          version == other.version;

  @override
  int get hashCode => Object.hash(resourceId, version);

  @override
  String toString() => 'BaseJsCacheKey($resourceId@$version)';
}

class _CachedJsEntry {
  final String content;
  final DateTime fetchedAt;

  const _CachedJsEntry({required this.content, required this.fetchedAt});
}

class BaseJsCache {
  final LinkedHashMap<BaseJsCacheKey, _CachedJsEntry> _entries =
      LinkedHashMap<BaseJsCacheKey, _CachedJsEntry>();
  final Duration cacheTtl;
  final int maxEntries;
  final DateTime Function() _clock;
  BaseJsCacheKey? _lastKey;

  BaseJsCache({
    this.cacheTtl = const Duration(hours: 24),
    this.maxEntries = 8,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  int get length => _entries.length;

  String? get cachedJs {
    final key = _lastKey;
    if (key == null) return null;
    return getCached(resourceId: key.resourceId, version: key.version);
  }

  String? getCached({required String resourceId, required String version}) {
    final key = BaseJsCacheKey(resourceId: resourceId, version: version);
    return _getEntry(key);
  }

  String? _getEntry(BaseJsCacheKey key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (_clock().difference(entry.fetchedAt) > cacheTtl) {
      _entries.remove(key);
      if (_lastKey == key) {
        _lastKey = _entries.isNotEmpty ? _entries.keys.last : null;
      }
      return null;
    }
    _entries.remove(key);
    _entries[key] = entry;
    _lastKey = key;
    return entry.content;
  }

  void setCachedJs(
    String content, {
    String? resourceId,
    String? version,
    String? baseJsUrl,
  }) {
    final key = (baseJsUrl != null && baseJsUrl.isNotEmpty)
        ? BaseJsCacheKey.fromUrl(
            baseJsUrl,
            resourceId: resourceId,
            version: version,
          )
        : BaseJsCacheKey(
            resourceId: resourceId?.trim().isNotEmpty == true
                ? resourceId!.trim()
                : 'default',
            version: version?.trim().isNotEmpty == true
                ? version!.trim()
                : 'default',
          );
    _putEntry(key, content);
  }

  void _putEntry(BaseJsCacheKey key, String content) {
    _entries.remove(key);
    _entries[key] = _CachedJsEntry(content: content, fetchedAt: _clock());
    _lastKey = key;
    final limit = maxEntries > 0 ? maxEntries : 1;
    while (_entries.length > limit) {
      final oldest = _entries.keys.first;
      _entries.remove(oldest);
      if (_lastKey == oldest) {
        _lastKey = _entries.isNotEmpty ? _entries.keys.last : null;
      }
    }
  }

  bool isEntryExpired({
    required String resourceId,
    required String version,
  }) => getCached(resourceId: resourceId, version: version) == null;

  bool get isExpired => cachedJs == null;

  void clear() {
    _entries.clear();
    _lastKey = null;
  }

  Future<String> fetchBaseJs(
    String baseJsUrl, {
    http.Client? client,
    String? resourceId,
    String? version,
  }) async {
    final key = BaseJsCacheKey.fromUrl(
      baseJsUrl,
      resourceId: resourceId,
      version: version,
    );
    final cached = _getEntry(key);
    if (cached != null) {
      return cached;
    }
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient.get(
        Uri.parse(baseJsUrl),
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
        },
      );
      if (response.statusCode == 200) {
        _putEntry(key, response.body);
        return response.body;
      } else {
        throw Exception('Failed to fetch base.js: HTTP ${response.statusCode}');
      }
    } finally {
      if (client == null) httpClient.close();
    }
  }
}
