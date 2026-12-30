enum InnertubeClientType { web, visionOs, iosProducer, ios, android, androidVr }

class InnertubeContext {
  static const String baseUrl = 'https://www.youtube.com/youtubei/v1';

  static const int defaultProfileRevision = 1;

  static const String defaultWebClientVersion = '2.20260312.01.00';
  static const String webClientNameId = '1';
  static const String defaultWebUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

  static const String defaultVisionOsClientVersion = '1.02';
  static const String visionOsClientNameId = '101';
  static const String defaultVisionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String defaultIosProducerClientVersion = '0.147.945';
  static const String iosProducerClientNameId = '92';
  static const String defaultIosProducerUserAgent =
      'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

  static const String defaultIosClientVersion = '20.10.4';
  static const String iosClientNameId = '5';
  static const String defaultIosUserAgent =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X; vi_VN)';

  static const String defaultAndroidClientVersion = '20.10.38';
  static const String androidClientNameId = '3';
  static const String defaultAndroidUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 15; vi_VN; Pixel 9 Pro) gzip';

  static const String defaultAndroidVrClientVersion = '1.65.10';
  static const String androidVrClientNameId = '28';
  static const String defaultAndroidVrUserAgent =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 '
      '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const int _maxClientVersionLength = 64;
  static const int _maxUserAgentLength = 512;

  static const Map<String, ({String version, String userAgent})>
      _defaultClientSpecs = {
    'WEB': (
      version: defaultWebClientVersion,
      userAgent: defaultWebUserAgent,
    ),
    'VISIONOS': (
      version: defaultVisionOsClientVersion,
      userAgent: defaultVisionOsUserAgent,
    ),
    'IOS_PRODUCER': (
      version: defaultIosProducerClientVersion,
      userAgent: defaultIosProducerUserAgent,
    ),
    'IOS': (
      version: defaultIosClientVersion,
      userAgent: defaultIosUserAgent,
    ),
    'ANDROID': (
      version: defaultAndroidClientVersion,
      userAgent: defaultAndroidUserAgent,
    ),
    'ANDROID_VR': (
      version: defaultAndroidVrClientVersion,
      userAgent: defaultAndroidVrUserAgent,
    ),
  };

  static final Map<String, String> _versionOverrides = <String, String>{};
  static final Map<String, String> _userAgentOverrides = <String, String>{};
  static int _overrideRevision = 0;

  static int get overrideRevision => _overrideRevision;

  static String get webClientVersion =>
      _versionOverrides['WEB'] ?? defaultWebClientVersion;
  static String get webUserAgent =>
      _userAgentOverrides['WEB'] ?? defaultWebUserAgent;

  static String get visionOsClientVersion =>
      _versionOverrides['VISIONOS'] ?? defaultVisionOsClientVersion;
  static String get visionOsUserAgent =>
      _userAgentOverrides['VISIONOS'] ?? defaultVisionOsUserAgent;

  static String get iosProducerClientVersion =>
      _versionOverrides['IOS_PRODUCER'] ?? defaultIosProducerClientVersion;
  static String get iosProducerUserAgent =>
      _userAgentOverrides['IOS_PRODUCER'] ?? defaultIosProducerUserAgent;

  static String get iosClientVersion =>
      _versionOverrides['IOS'] ?? defaultIosClientVersion;
  static String get iosUserAgent =>
      _userAgentOverrides['IOS'] ?? defaultIosUserAgent;

  static String get androidClientVersion =>
      _versionOverrides['ANDROID'] ?? defaultAndroidClientVersion;
  static String get androidUserAgent =>
      _userAgentOverrides['ANDROID'] ?? defaultAndroidUserAgent;

  static String get androidVrClientVersion =>
      _versionOverrides['ANDROID_VR'] ?? defaultAndroidVrClientVersion;
  static String get androidVrUserAgent =>
      _userAgentOverrides['ANDROID_VR'] ?? defaultAndroidVrUserAgent;

  static final RegExp _invalidVersionPattern = RegExp(r'[\s\x00-\x1F\x7F]');
  static final RegExp _invalidUserAgentPattern = RegExp(r'[\x00-\x1F\x7F]');

  static bool _isValidClientVersion(String value) {
    return value.isNotEmpty &&
        value.length <= _maxClientVersionLength &&
        !_invalidVersionPattern.hasMatch(value);
  }

  static bool _isValidUserAgent(String value) {
    return value.isNotEmpty &&
        value.length <= _maxUserAgentLength &&
        !_invalidUserAgentPattern.hasMatch(value);
  }

  static bool applyRemoteConfig(
    Map<String, dynamic> config, {
    bool replace = false,
  }) {
    final prevVersions = Map<String, String>.from(_versionOverrides);
    final prevUserAgents = Map<String, String>.from(_userAgentOverrides);
    if (replace) {
      _versionOverrides.clear();
      _userAgentOverrides.clear();
    }
    var applied = false;
    for (final entry in _defaultClientSpecs.entries) {
      final clientKey = entry.key;
      final defaults = entry.value;
      final rawClient = config[clientKey];
      if (rawClient is! Map) continue;
      final rawVersion = rawClient['clientVersion'];
      if (rawVersion is! String) continue;
      final cleanVersion = rawVersion.trim();
      if (!_isValidClientVersion(cleanVersion)) continue;
      final rawUa = rawClient['userAgent'];
      String nextUa;
      if (rawUa == null || (rawUa is String && rawUa.trim().isEmpty)) {
        nextUa = defaults.userAgent.replaceFirst(defaults.version, cleanVersion);
      } else if (rawUa is String && _isValidUserAgent(rawUa)) {
        nextUa = rawUa;
      } else {
        continue;
      }
      _versionOverrides[clientKey] = cleanVersion;
      _userAgentOverrides[clientKey] = nextUa;
      applied = true;
    }
    final changed =
        prevVersions.length != _versionOverrides.length ||
        prevUserAgents.length != _userAgentOverrides.length ||
        _versionOverrides.entries.any((e) => prevVersions[e.key] != e.value) ||
        _userAgentOverrides.entries.any(
          (e) => prevUserAgents[e.key] != e.value,
        );
    if (changed) {
      _overrideRevision++;
    }
    return applied || replace;
  }

  static void resetRemoteConfig() {
    if (_versionOverrides.isEmpty && _userAgentOverrides.isEmpty) return;
    _versionOverrides.clear();
    _userAgentOverrides.clear();
    _overrideRevision++;
  }

  static Uri endpointUri(String path) {
    final normalized = path.startsWith('/') ? path.substring(1) : path;
    return Uri.parse('$baseUrl/$normalized?prettyPrint=false');
  }

  static Map<String, dynamic> webContext({
    String gl = 'VN',
    String hl = 'vi',
    String? visitorData,
    String? onBehalfOfUser,
  }) => {
    'client': {
      'clientName': 'WEB',
      'clientVersion': webClientVersion,
      'platform': 'DESKTOP',
      'hl': hl,
      'gl': gl,
      'utcOffsetMinutes': 420,
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
    },
    if (onBehalfOfUser != null && onBehalfOfUser.isNotEmpty)
      'user': {'onBehalfOfUser': onBehalfOfUser},
  };

  static Map<String, dynamic> buildWebPayload({
    String gl = 'VN',
    String hl = 'vi',
    Map<String, dynamic>? additional,
    String? visitorData,
    String? onBehalfOfUser,
  }) {
    final payload = <String, dynamic>{
      'context': webContext(
        gl: gl,
        hl: hl,
        visitorData: visitorData,
        onBehalfOfUser: onBehalfOfUser,
      ),
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildVisionOsPayload({
    String gl = 'VN',
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    final client = <String, dynamic>{
      'clientName': 'VISIONOS',
      'clientVersion': visionOsClientVersion,
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
      'hl': 'vi',
      'gl': gl,
      'utcOffsetMinutes': 420,
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
    };
    final payload = <String, dynamic>{
      'context': {'client': client},
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildIosProducerPayload({
    String gl = 'VN',
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    final client = <String, dynamic>{
      'clientName': 'IOS_PRODUCER',
      'clientVersion': iosProducerClientVersion,
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
      'osName': 'iPhone',
      'osVersion': '18.3.2.22D82',
      'hl': 'vi',
      'gl': gl,
      'utcOffsetMinutes': 420,
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
    };
    final payload = <String, dynamic>{
      'context': {'client': client},
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildIosPayload({
    String gl = 'VN',
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    final client = <String, dynamic>{
      'clientName': 'IOS',
      'clientVersion': iosClientVersion,
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
      'osName': 'iPhone',
      'osVersion': '18.3.2.22D82',
      'hl': 'vi',
      'gl': gl,
      'utcOffsetMinutes': 420,
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
    };
    final payload = <String, dynamic>{
      'context': {'client': client},
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildAndroidPayload({
    String gl = 'VN',
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    final client = <String, dynamic>{
      'clientName': 'ANDROID',
      'clientVersion': androidClientVersion,
      'androidSdkVersion': 35,
      'osName': 'Android',
      'osVersion': '15',
      'hl': 'vi',
      'gl': gl,
      'utcOffsetMinutes': 420,
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
    };
    final payload = <String, dynamic>{
      'context': {'client': client},
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildAndroidVrPayload({
    String gl = 'VN',
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    final client = <String, dynamic>{
      'clientName': 'ANDROID_VR',
      'clientVersion': androidVrClientVersion,
      'androidSdkVersion': 32,
      'deviceMake': 'Oculus',
      'deviceModel': 'Quest 3',
      'osName': 'Android',
      'osVersion': '12L',
      'hl': 'vi',
      'gl': gl,
      'utcOffsetMinutes': 420,
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
    };
    final payload = <String, dynamic>{
      'context': {'client': client},
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildPayloadFor(
    InnertubeClientType clientType, {
    String gl = 'VN',
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    switch (clientType) {
      case InnertubeClientType.web:
        return buildWebPayload(
          gl: gl,
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.visionOs:
        return buildVisionOsPayload(
          gl: gl,
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.iosProducer:
        return buildIosProducerPayload(
          gl: gl,
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.ios:
        return buildIosPayload(
          gl: gl,
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.android:
        return buildAndroidPayload(
          gl: gl,
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.androidVr:
        return buildAndroidVrPayload(
          gl: gl,
          additional: additional,
          visitorData: visitorData,
        );
    }
  }

  static Map<String, String> buildWebHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
    String? pageId,
  }) {
    return _applyCommonHeaders(
      {
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        'User-Agent': webUserAgent,
        'X-YouTube-Client-Name': webClientNameId,
        'X-YouTube-Client-Version': webClientVersion,
        'Origin': 'https://www.youtube.com',
        'Referer': 'https://www.youtube.com/',
      },
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
      pageId: pageId,
    );
  }

  static Map<String, String> buildVisionOsHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
  }) {
    return _applyCommonHeaders(
      {
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        'User-Agent': visionOsUserAgent,
        'X-YouTube-Client-Name': visionOsClientNameId,
        'X-YouTube-Client-Version': visionOsClientVersion,
      },
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
    );
  }

  static Map<String, String> buildIosProducerHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
  }) {
    return _applyCommonHeaders(
      {
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        'User-Agent': iosProducerUserAgent,
        'X-YouTube-Client-Name': iosProducerClientNameId,
        'X-YouTube-Client-Version': iosProducerClientVersion,
      },
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
    );
  }

  static Map<String, String> buildIosHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
  }) {
    return _applyCommonHeaders(
      {
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        'User-Agent': iosUserAgent,
        'X-YouTube-Client-Name': iosClientNameId,
        'X-YouTube-Client-Version': iosClientVersion,
      },
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
    );
  }

  static Map<String, String> buildAndroidHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
  }) {
    return _applyCommonHeaders(
      {
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        'User-Agent': androidUserAgent,
        'X-YouTube-Client-Name': androidClientNameId,
        'X-YouTube-Client-Version': androidClientVersion,
      },
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
    );
  }

  static Map<String, String> buildAndroidVrHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
  }) {
    return _applyCommonHeaders(
      {
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        'User-Agent': androidVrUserAgent,
        'X-YouTube-Client-Name': androidVrClientNameId,
        'X-YouTube-Client-Version': androidVrClientVersion,
      },
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
    );
  }

  static Map<String, String> buildHeadersFor(
    InnertubeClientType clientType, {
    String? cookie,
    String? authorization,
    String? visitorData,
    String? pageId,
  }) {
    switch (clientType) {
      case InnertubeClientType.web:
        return buildWebHeaders(
          cookie: cookie,
          authorization: authorization,
          visitorData: visitorData,
          pageId: pageId,
        );
      case InnertubeClientType.visionOs:
        return buildVisionOsHeaders(
          cookie: cookie,
          authorization: authorization,
          visitorData: visitorData,
        );
      case InnertubeClientType.iosProducer:
        return buildIosProducerHeaders(
          cookie: cookie,
          authorization: authorization,
          visitorData: visitorData,
        );
      case InnertubeClientType.ios:
        return buildIosHeaders(
          cookie: cookie,
          authorization: authorization,
          visitorData: visitorData,
        );
      case InnertubeClientType.android:
        return buildAndroidHeaders(
          cookie: cookie,
          authorization: authorization,
          visitorData: visitorData,
        );
      case InnertubeClientType.androidVr:
        return buildAndroidVrHeaders(
          cookie: cookie,
          authorization: authorization,
          visitorData: visitorData,
        );
    }
  }

  static Map<String, String> buildHeaders({
    String? cookie,
    String? authorization,
    String? visitorData,
    InnertubeClientType clientType = InnertubeClientType.web,
  }) {
    return buildHeadersFor(
      clientType,
      cookie: cookie,
      authorization: authorization,
      visitorData: visitorData,
    );
  }

  static String clientLabel(InnertubeClientType clientType) {
    switch (clientType) {
      case InnertubeClientType.web:
        return 'WEB_$webClientVersion';
      case InnertubeClientType.visionOs:
        return 'VISIONOS_${visionOsClientVersion.replaceAll('.', '_')}';
      case InnertubeClientType.iosProducer:
        return 'IOS_PRODUCER_${iosProducerClientVersion.replaceAll('.', '_')}';
      case InnertubeClientType.ios:
        return 'IOS_${iosClientVersion.replaceAll('.', '_')}';
      case InnertubeClientType.android:
        return 'ANDROID_${androidClientVersion.replaceAll('.', '_')}';
      case InnertubeClientType.androidVr:
        return 'ANDROID_VR_${androidVrClientVersion.replaceAll('.', '_')}';
    }
  }

  static String profileKey(
    InnertubeClientType clientType, {
    int profileRevision = defaultProfileRevision,
    String gl = 'VN',
    String hl = 'vi',
  }) => '${clientLabel(clientType)}:$gl:$hl:r$profileRevision';

  static Map<String, String> _applyCommonHeaders(
    Map<String, String> headers, {
    String? cookie,
    String? authorization,
    String? visitorData,
    String? pageId,
  }) {
    if (cookie != null && cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    if (authorization != null && authorization.isNotEmpty) {
      headers['Authorization'] = authorization;
    }
    if (visitorData != null && visitorData.isNotEmpty) {
      headers['X-Goog-Visitor-Id'] = visitorData;
    }
    if (pageId != null && pageId.isNotEmpty) {
      headers['X-Goog-PageId'] = pageId;
    }
    return headers;
  }
}
