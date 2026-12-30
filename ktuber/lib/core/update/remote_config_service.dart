import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../innertube/innertube_context.dart';
import '../storage/atomic_json_store.dart';

class RemoteEngineConfig {
  static const int supportedSchemaVersion = 1;
  static const int maxClientVersionLength = 64;
  static const int maxUserAgentLength = 512;

  static const Set<String> knownClients = {
    'WEB',
    'VISIONOS',
    'IOS_PRODUCER',
    'IOS',
    'ANDROID',
    'ANDROID_VR',
    'MWEB',
    'TVHTML5',
  };

  static const Set<String> knownRoles = {'WATCH', 'SHORTS', 'LIVE'};

  static final RegExp _invalidVersionPattern = RegExp(r'[\s\x00-\x1F\x7F]');
  static final RegExp _invalidUserAgentPattern = RegExp(r'[\x00-\x1F\x7F]');

  final int schemaVersion;
  final int? revision;
  final int? minAppVersionCode;
  final int? maxAppVersionCode;
  final bool? sabrEnabled;
  final Map<String, List<String>>? roleOrder;
  final Map<String, Map<String, Object?>> clients;

  const RemoteEngineConfig({
    required this.schemaVersion,
    this.revision,
    this.minAppVersionCode,
    this.maxAppVersionCode,
    this.sabrEnabled,
    this.roleOrder,
    this.clients = const {},
  });

  bool isCompatibleWith(int versionCode) {
    final minCode = minAppVersionCode;
    if (minCode != null && versionCode < minCode) return false;
    final maxCode = maxAppVersionCode;
    if (maxCode != null && versionCode > maxCode) return false;
    return true;
  }

  static bool _isValidClientVersion(String value) {
    return value.isNotEmpty &&
        value.length <= maxClientVersionLength &&
        !_invalidVersionPattern.hasMatch(value);
  }

  static bool _isValidUserAgent(String value) {
    return value.isNotEmpty &&
        value.length <= maxUserAgentLength &&
        !_invalidUserAgentPattern.hasMatch(value);
  }

  static RemoteEngineConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final schemaVersion = raw['schemaVersion'];
    if (schemaVersion is! int || schemaVersion != supportedSchemaVersion) {
      return null;
    }
    final rawRevision = raw['revision'];
    if (rawRevision != null && (rawRevision is! int || rawRevision < 0)) {
      return null;
    }
    final rawMin = raw['minAppVersionCode'];
    if (rawMin != null && (rawMin is! int || rawMin < 0)) {
      return null;
    }
    final rawMax = raw['maxAppVersionCode'];
    if (rawMax != null && (rawMax is! int || rawMax < 0)) {
      return null;
    }
    final minAppVersionCode = rawMin as int?;
    final maxAppVersionCode = rawMax as int?;
    if (minAppVersionCode != null &&
        maxAppVersionCode != null &&
        minAppVersionCode > maxAppVersionCode) {
      return null;
    }
    final rawSabrEnabled = raw['sabrEnabled'];
    if (rawSabrEnabled != null && rawSabrEnabled is! bool) {
      return null;
    }

    Map<String, List<String>>? roleOrder;
    final rawRoleOrder = raw['roleOrder'];
    if (rawRoleOrder is Map) {
      final parsedOrder = <String, List<String>>{};
      for (final entry in rawRoleOrder.entries) {
        final roleKey = entry.key.toString().trim().toUpperCase();
        if (!knownRoles.contains(roleKey)) continue;
        final rawList = entry.value;
        if (rawList is! List) continue;
        final seen = <String>{};
        final cleaned = <String>[];
        for (final item in rawList) {
          if (item is! String) continue;
          final clientName = item.trim().toUpperCase();
          if (knownClients.contains(clientName) && seen.add(clientName)) {
            cleaned.add(clientName);
          }
        }
        if (cleaned.isNotEmpty) {
          parsedOrder[roleKey] = cleaned;
        }
      }
      if (parsedOrder.isNotEmpty) {
        roleOrder = parsedOrder;
      }
    }

    final clients = <String, Map<String, Object?>>{};
    for (final clientKey in knownClients) {
      final rawClient = raw[clientKey];
      if (rawClient is! Map) continue;
      final sanitized = <String, Object?>{};
      final rawVersion = rawClient['clientVersion'];
      final rawUa = rawClient['userAgent'];
      final rawSupportsSabr = rawClient['supportsSabr'];
      if (rawVersion is String) {
        final trimmed = rawVersion.trim();
        final uaAllowed =
            rawUa == null ||
            (rawUa is String &&
                (rawUa.trim().isEmpty || _isValidUserAgent(rawUa)));
        if (_isValidClientVersion(trimmed) && uaAllowed) {
          sanitized['clientVersion'] = trimmed;
          if (rawUa is String && rawUa.trim().isNotEmpty) {
            sanitized['userAgent'] = rawUa;
          }
        }
      }
      if (rawSupportsSabr is bool) {
        sanitized['supportsSabr'] = rawSupportsSabr;
      }
      if (sanitized.isNotEmpty) {
        clients[clientKey] = sanitized;
      }
    }

    return RemoteEngineConfig(
      schemaVersion: schemaVersion,
      revision: rawRevision as int?,
      minAppVersionCode: minAppVersionCode,
      maxAppVersionCode: maxAppVersionCode,
      sabrEnabled: rawSabrEnabled as bool?,
      roleOrder: roleOrder,
      clients: clients,
    );
  }

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    if (revision != null) 'revision': revision,
    if (minAppVersionCode != null) 'minAppVersionCode': minAppVersionCode,
    if (maxAppVersionCode != null) 'maxAppVersionCode': maxAppVersionCode,
    if (sabrEnabled != null) 'sabrEnabled': sabrEnabled,
    if (roleOrder != null && roleOrder!.isNotEmpty)
      'roleOrder': {
        for (final entry in roleOrder!.entries)
          entry.key: List<String>.from(entry.value),
      },
    for (final entry in clients.entries)
      entry.key: Map<String, Object?>.from(entry.value),
  };

  String toNativeJson() => jsonEncode(toJson());
}

class RemoteConfigService {
  static const String storeFileName = 'ktuber_remote_config.json';
  static const Duration refreshInterval = Duration(hours: 6);
  static const Duration requestTimeout = Duration(seconds: 10);
  static const int maxResponseBytes = 65536;
  static const int maxConsecutiveFailures = 2;

  final AtomicJsonStore<Map<String, Object?>> _store;
  final http.Client? _httpClient;
  final Future<bool> Function(String rawJson)? _applyNativeConfig;
  final Future<bool> Function()? _resetNativeConfig;
  final DateTime Function() _clock;

  RemoteConfigService({
    DirectoryProvider? directoryProvider,
    http.Client? httpClient,
    Future<bool> Function(String rawJson)? applyNativeConfig,
    Future<bool> Function()? resetNativeConfig,
    DateTime Function()? clock,
  }) : _httpClient = httpClient,
       _applyNativeConfig = applyNativeConfig,
       _resetNativeConfig = resetNativeConfig,
       _clock = clock ?? DateTime.now,
       _store = AtomicJsonStore<Map<String, Object?>>(
         storeFileName,
         defaults: () => <String, Object?>{},
         decode: _decodeStoreMap,
         encode: (value) => value,
         directoryProvider: directoryProvider,
       );

  static Map<String, Object?> _decodeStoreMap(dynamic raw) {
    if (raw is! Map) return <String, Object?>{};
    final result = <String, Object?>{};
    raw.forEach((key, value) {
      result[key.toString()] = value;
    });
    return result;
  }

  static Uri? _parseHttpsUri(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty) {
      return null;
    }
    return parsed;
  }

  static Uri? deriveConfigUri(
    String manifestUrl, {
    String? explicitRemoteConfigUrl,
  }) {
    if (explicitRemoteConfigUrl != null &&
        explicitRemoteConfigUrl.trim().isNotEmpty) {
      return _parseHttpsUri(explicitRemoteConfigUrl);
    }
    final manifestUri = _parseHttpsUri(manifestUrl);
    if (manifestUri == null) return null;
    final resolved = manifestUri.resolve('engine_config.json');
    if (resolved.scheme != 'https' || resolved.host.isEmpty) return null;
    return resolved;
  }

  Future<bool> hydrateCachedConfig({required int currentVersionCode}) async {
    Map<String, Object?> state;
    try {
      state = await _store.read();
    } catch (_) {
      return false;
    }

    final pendingVerification = state['pendingVerification'] == true;
    var consecutiveFailures = (state['consecutiveFailures'] as int?) ?? 0;
    if (consecutiveFailures < 0) consecutiveFailures = 0;

    if (pendingVerification) {
      consecutiveFailures++;
      if (consecutiveFailures >= maxConsecutiveFailures) {
        await _rollbackToDefaults(lastFetchedMs: state['lastFetchedMs']);
        return false;
      }
      await _safeUpdate(
        (current) => {
          ...current,
          'pendingVerification': true,
          'consecutiveFailures': consecutiveFailures,
        },
      );
    }

    final rawCachedConfig = state['config'];
    if (rawCachedConfig == null) {
      return false;
    }
    final config = RemoteEngineConfig.fromJson(rawCachedConfig);
    if (config == null || !config.isCompatibleWith(currentVersionCode)) {
      await _rollbackToDefaults(lastFetchedMs: null);
      return false;
    }

    await _safeUpdate(
      (current) => {
        ...current,
        'pendingVerification': true,
        'consecutiveFailures': consecutiveFailures,
      },
    );

    final payloadMap = config.toJson();
    InnertubeContext.applyRemoteConfig(payloadMap, replace: true);
    try {
      await _applyNativeConfig?.call(jsonEncode(payloadMap));
    } catch (_) {
      return true;
    }
    return true;
  }

  Future<void> markBootStable() async {
    Map<String, Object?> state;
    try {
      state = await _store.read();
    } catch (_) {
      return;
    }
    final pendingVerification = state['pendingVerification'] == true;
    final consecutiveFailures = (state['consecutiveFailures'] as int?) ?? 0;
    if (!pendingVerification && consecutiveFailures == 0) return;
    await _safeUpdate(
      (current) => {
        ...current,
        'pendingVerification': false,
        'consecutiveFailures': 0,
      },
    );
  }

  Future<bool> refreshIfDue({
    required Uri configUri,
    required int currentVersionCode,
    bool force = false,
  }) async {
    if (configUri.scheme != 'https' || configUri.host.isEmpty) {
      return false;
    }

    final nowMs = _clock().millisecondsSinceEpoch;
    Map<String, Object?> currentState;
    try {
      currentState = await _store.read();
    } catch (_) {
      currentState = <String, Object?>{};
    }

    if (!force) {
      final lastFetchedMs = currentState['lastFetchedMs'];
      if (lastFetchedMs is int) {
        final elapsedMs = nowMs - lastFetchedMs;
        if (elapsedMs >= 0 && elapsedMs < refreshInterval.inMilliseconds) {
          return false;
        }
      }
    }

    final bytes = await _fetchConfigBytes(configUri);
    if (bytes == null) return false;

    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      return false;
    }

    final config = RemoteEngineConfig.fromJson(decoded);
    if (config == null) return false;
    if (!config.isCompatibleWith(currentVersionCode)) {
      await _safeUpdate((current) => {...current, 'lastFetchedMs': nowMs});
      return false;
    }

    final payloadMap = config.toJson();
    final nativeJson = jsonEncode(payloadMap);
    await _safeUpdate(
      (current) => {
        ...current,
        'config': payloadMap,
        'lastFetchedMs': nowMs,
        'pendingVerification': true,
        'consecutiveFailures': 0,
      },
    );

    try {
      InnertubeContext.applyRemoteConfig(payloadMap, replace: true);
      await _applyNativeConfig?.call(nativeJson);
    } catch (_) {
      await _rollbackToDefaults(lastFetchedMs: nowMs);
      return false;
    }

    await _safeUpdate(
      (current) => {
        ...current,
        'pendingVerification': false,
        'consecutiveFailures': 0,
      },
    );
    return true;
  }

  Future<void> _rollbackToDefaults({Object? lastFetchedMs}) async {
    InnertubeContext.resetRemoteConfig();
    try {
      await _resetNativeConfig?.call();
    } catch (_) {}
    await _safeUpdate(
      (_) => {
        if (lastFetchedMs is int) 'lastFetchedMs': lastFetchedMs,
        'pendingVerification': false,
        'consecutiveFailures': 0,
      },
    );
  }

  Future<void> _safeUpdate(
    Map<String, Object?> Function(Map<String, Object?>) change,
  ) async {
    try {
      await _store.update(change);
    } catch (_) {}
  }

  Future<Uint8List?> _fetchConfigBytes(Uri configUri) async {
    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    try {
      final request = http.Request('GET', configUri);
      final response = await client.send(request).timeout(requestTimeout);
      if (response.statusCode != 200) return null;
      final declaredLength = response.contentLength;
      if (declaredLength != null && declaredLength > maxResponseBytes) {
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(requestTimeout)) {
        if (builder.length + chunk.length > maxResponseBytes) {
          return null;
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }
}
