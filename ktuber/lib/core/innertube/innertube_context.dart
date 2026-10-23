class InnertubeContext {
  static Map<String, dynamic> buildAndroidPayload({Map<String, dynamic>? additional}) {
    final Map<String, dynamic> payload = {
      'context': {
        'client': {
          'clientName': 'ANDROID',
          'clientVersion': '19.09.37',
          'androidSdkVersion': 34,
          'hl': 'vi',
          'gl': 'VN',
          'utcOffsetMinutes': 420,
        },
      },
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildWebPayload({Map<String, dynamic>? additional}) {
    final Map<String, dynamic> payload = {
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': '2.20240313.01.00',
          'hl': 'vi',
          'gl': 'VN',
          'utcOffsetMinutes': 420,
        },
      },
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, dynamic> buildTvPayload({Map<String, dynamic>? additional}) {
    final Map<String, dynamic> payload = {
      'context': {
        'client': {
          'clientName': 'TVHTML5',
          'clientVersion': '7.20240313.08.00',
          'hl': 'vi',
          'gl': 'VN',
        },
      },
    };
    if (additional != null) {
      payload.addAll(additional);
    }
    return payload;
  }

  static Map<String, String> buildHeaders({
    String? cookie,
    String? authorization,
  }) {
    final headers = {
      'Content-Type': 'application/json',
      'User-Agent':
          'com.google.android.youtube/19.09.37 (Linux; U; Android 14; vi_VN; Pixel 7)',
      'X-YouTube-Client-Name': '3',
      'X-YouTube-Client-Version': '19.09.37',
    };
    if (cookie != null && cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    if (authorization != null && authorization.isNotEmpty) {
      headers['Authorization'] = authorization;
    }
    return headers;
  }
}
