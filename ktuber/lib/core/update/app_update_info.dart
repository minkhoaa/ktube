class AppVersionInfo {
  final String versionName;
  final int versionCode;
  final List<String> supportedAbis;

  const AppVersionInfo({
    required this.versionName,
    required this.versionCode,
    this.supportedAbis = const ['arm64-v8a'],
  });

  String get displayLabel => 'v$versionName (build $versionCode)';

  String get primaryAbi =>
      supportedAbis.isNotEmpty ? supportedAbis.first : 'arm64-v8a';
}

class RemoteApkAsset {
  final String abi;
  final String file;
  final String url;
  final String? sha256;
  final int? sizeBytes;

  const RemoteApkAsset({
    required this.abi,
    required this.file,
    required this.url,
    this.sha256,
    this.sizeBytes,
  });

  static String requireSha256(Object? value) {
    if (value is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
      throw const FormatException('Mã SHA-256 của APK không hợp lệ.');
    }
    return value.toLowerCase();
  }

  static int requireSize(Object? value) {
    final bytes = value is int
        ? value
        : value is String && RegExp(r'^[0-9]+$').hasMatch(value)
        ? int.tryParse(value)
        : null;
    if (bytes == null || bytes <= 0) {
      throw const FormatException('Kích thước APK không hợp lệ.');
    }
    return bytes;
  }

  String? get formattedSize {
    final bytes = sizeBytes;
    if (bytes == null || bytes <= 0) return null;
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class AppUpdateManifest {
  final String versionName;
  final int versionCode;
  final String version;
  final String? builtAt;
  final String? changelog;
  final int? minSupportedVersionCode;
  final String? remoteConfigUrl;
  final Map<String, RemoteApkAsset> apks;

  const AppUpdateManifest({
    required this.versionName,
    required this.versionCode,
    required this.version,
    this.builtAt,
    this.changelog,
    this.minSupportedVersionCode,
    this.remoteConfigUrl,
    required this.apks,
  });

  static Uri requireHttpsUri(String value, {required String message}) {
    final parsed = Uri.tryParse(value.trim());
    if (parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty) {
      throw FormatException(message);
    }
    return parsed;
  }

  bool isNewerThan(int currentVersionCode) => versionCode > currentVersionCode;

  bool isForcedFor(int currentVersionCode) =>
      minSupportedVersionCode != null &&
      currentVersionCode < minSupportedVersionCode!;

  RemoteApkAsset? selectApkForAbis(List<String> supportedAbis) {
    for (final abi in supportedAbis) {
      final match = apks[abi];
      if (match != null && match.url.isNotEmpty) return match;
    }
    final universal = apks['universal'];
    if (universal != null && universal.url.isNotEmpty) return universal;
    return null;
  }

  factory AppUpdateManifest.fromJson(
    Map<String, dynamic> json, {
    required Uri manifestUri,
  }) {
    if (manifestUri.scheme != 'https' || manifestUri.host.isEmpty) {
      throw const FormatException('URL nguồn cập nhật phải sử dụng HTTPS.');
    }
    final versionName = (json['versionName'] as String? ?? '').trim();
    final rawCode = json['versionCode'];
    final versionCode = rawCode is int
        ? rawCode
        : int.tryParse(rawCode?.toString() ?? '') ?? 0;
    if (versionName.isEmpty || versionCode <= 0) {
      throw const FormatException('Manifest thiếu versionName hoặc versionCode');
    }
    final version =
        (json['version'] as String?)?.trim().isNotEmpty == true
            ? (json['version'] as String).trim()
            : '$versionName+$versionCode';
    final minCodeRaw = json['minSupportedVersionCode'];
    final minCode = minCodeRaw is int
        ? minCodeRaw
        : int.tryParse(minCodeRaw?.toString() ?? '');
    final baseDownloadUrl = (json['baseDownloadUrl'] as String?)?.trim();
    final baseUri = (baseDownloadUrl != null && baseDownloadUrl.isNotEmpty)
        ? requireHttpsUri(
            baseDownloadUrl.endsWith('/')
                ? baseDownloadUrl
                : '$baseDownloadUrl/',
            message: 'baseDownloadUrl phải sử dụng HTTPS hợp lệ.',
          )
        : null;
    final remoteConfigUrl = _resolveOptionalHttpsUrl(
      json['remoteConfigUrl'],
      manifestUri: manifestUri,
      invalidMessage: 'URL cấu hình từ xa phải sử dụng HTTPS hợp lệ.',
    );

    final rawApks = json['apks'];
    final apks = <String, RemoteApkAsset>{};
    if (rawApks is Map) {
      for (final entry in rawApks.entries) {
        final abi = entry.key.toString().trim();
        final value = entry.value;
        if (abi.isEmpty || value is! Map) continue;
        final sizeBytes = value.containsKey('sizeBytes')
            ? RemoteApkAsset.requireSize(value['sizeBytes'])
            : null;
        final file = (value['file'] as String? ?? '').trim();
        final explicitUrl = (value['url'] as String? ?? '').trim();
        final resolvedUrl = _resolveUrl(
          explicitUrl: explicitUrl,
          file: file,
          baseUri: baseUri,
          manifestUri: manifestUri,
        );
        if (resolvedUrl.isEmpty) continue;
        apks[abi] = RemoteApkAsset(
          abi: abi,
          file: file.isNotEmpty
              ? file
              : Uri.parse(resolvedUrl).pathSegments.lastOrNull ?? 'update.apk',
          url: resolvedUrl,
          sha256: RemoteApkAsset.requireSha256(value['sha256']),
          sizeBytes: sizeBytes,
        );
      }
    }

    return AppUpdateManifest(
      versionName: versionName,
      versionCode: versionCode,
      version: version,
      builtAt: (json['builtAt'] as String?)?.trim(),
      changelog: (json['changelog'] as String?)?.trim(),
      minSupportedVersionCode: minCode,
      remoteConfigUrl: remoteConfigUrl,
      apks: Map.unmodifiable(apks),
    );
  }

  static String? _resolveOptionalHttpsUrl(
    Object? rawValue, {
    required Uri manifestUri,
    required String invalidMessage,
  }) {
    if (rawValue == null) return null;
    if (rawValue is! String) throw FormatException(invalidMessage);
    final trimmed = rawValue.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) throw FormatException(invalidMessage);
    final resolved = parsed.hasScheme ? parsed : manifestUri.resolveUri(parsed);
    if (resolved.scheme != 'https' || resolved.host.isEmpty) {
      throw FormatException(invalidMessage);
    }
    return resolved.toString();
  }

  static String _resolveUrl({
    required String explicitUrl,
    required String file,
    required Uri? baseUri,
    required Uri manifestUri,
  }) {
    if (explicitUrl.isNotEmpty) {
      return requireHttpsUri(
        explicitUrl,
        message: 'Liên kết tải APK phải sử dụng HTTPS hợp lệ.',
      ).toString();
    }
    if (file.isEmpty) return '';
    final anchor = baseUri ?? manifestUri;
    final resolved = anchor.resolve(file);
    return requireHttpsUri(
      resolved.toString(),
      message: 'Liên kết tải APK phải sử dụng HTTPS hợp lệ.',
    ).toString();
  }
}
