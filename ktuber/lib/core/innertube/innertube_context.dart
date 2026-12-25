enum InnertubeClientType { web, visionOs, iosProducer, ios, android, androidVr }

class InnertubeContext {
  static const String baseUrl = 'https://www.youtube.com/youtubei/v1';

  /// Baseline static client profile revision for cross-layer alignment (W3.6).
  static const int defaultProfileRevision = 1;

  // Verified 2026 client versions from cross-client InnerTube matrix
  static const String webClientVersion = '2.20260312.01.00';
  static const String webClientNameId = '1';
  static const String webUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

  static const String visionOsClientVersion = '1.02';
  static const String visionOsClientNameId = '101';
  static const String visionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String iosProducerClientVersion = '0.147.945';
  static const String iosProducerClientNameId = '92';
  static const String iosProducerUserAgent =
      'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

  static const String iosClientVersion = '20.10.4';
  static const String iosClientNameId = '5';
  static const String iosUserAgent =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X; vi_VN)';

  static const String androidClientVersion = '20.10.38';
  static const String androidClientNameId = '3';
  static const String androidUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 15; vi_VN; Pixel 9 Pro) gzip';

  static const String androidVrClientVersion = '1.65.10';
  static const String androidVrClientNameId = '28';
  static const String androidVrUserAgent =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 '
      '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  /// Builds an InnerTube endpoint URI with `?prettyPrint=false` (cuts raw JSON size ~22%).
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
      'gl': 'VN',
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
      'gl': 'VN',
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
      'gl': 'VN',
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
      'gl': 'VN',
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
      'gl': 'VN',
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
    Map<String, dynamic>? additional,
    String? visitorData,
  }) {
    switch (clientType) {
      case InnertubeClientType.web:
        return buildWebPayload(
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.visionOs:
        return buildVisionOsPayload(
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.iosProducer:
        return buildIosProducerPayload(
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.ios:
        return buildIosPayload(
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.android:
        return buildAndroidPayload(
          additional: additional,
          visitorData: visitorData,
        );
      case InnertubeClientType.androidVr:
        return buildAndroidVrPayload(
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

  /// Defaults to WEB headers (used for browse/next/search/channel/playlist).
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

  /// Stable key tying client metadata to an explicit profile revision (W3.6).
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
