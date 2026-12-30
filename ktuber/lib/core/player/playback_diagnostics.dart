enum PlaybackErrorCategory {
  liveNotStarted('LIVE_NOT_STARTED'),
  liveOffline('LIVE_OFFLINE'),
  liveWindowLost('LIVE_WINDOW_LOST'),
  networkUnavailable('NETWORK_UNAVAILABLE'),
  requestTimeout('REQUEST_TIMEOUT'),
  mediaAccessDenied('MEDIA_ACCESS_DENIED'),
  verificationRequired('VERIFICATION_REQUIRED'),
  loginRequired('LOGIN_REQUIRED'),
  rateLimited('HTTP_429'),
  manifestInvalid('MANIFEST_INVALID'),
  unsupportedPresentation('UNSUPPORTED_PRESENTATION'),
  mediaRangeInvalid('MEDIA_RANGE_INVALID'),
  decoderUnavailable('DECODER_UNAVAILABLE'),
  outputSurfaceLost('OUTPUT_SURFACE_LOST'),
  playbackChannelUnavailable('PLAYBACK_CHANNEL_UNAVAILABLE'),
  unknownPlaybackFailure('UNKNOWN_PLAYBACK_FAILURE');

  final String code;
  const PlaybackErrorCategory(this.code);
}

class PlaybackDiagnostic {
  final PlaybackErrorCategory category;
  final String title;
  final String summary;
  final bool retryEligible;
  final bool isAutoRecoverableNetworkFailure;
  final bool? intendedPlayback;
  final int? retryAtMs;
  final String recoveryStatus;
  final String? diagnosticReference;
  final Map<String, String> technicalDetails;

  const PlaybackDiagnostic({
    required this.category,
    required this.title,
    required this.summary,
    required this.retryEligible,
    this.isAutoRecoverableNetworkFailure = false,
    this.intendedPlayback,
    this.retryAtMs,
    required this.recoveryStatus,
    this.diagnosticReference,
    this.technicalDetails = const {},
  });

  bool get canOpenYouTube =>
      category == PlaybackErrorCategory.verificationRequired ||
      category == PlaybackErrorCategory.loginRequired ||
      category == PlaybackErrorCategory.rateLimited;

  static final RegExp _urlPattern = RegExp(
    r'https?://\S+',
    caseSensitive: false,
  );
  static final RegExp _authHeaderPattern = RegExp(
    r'(^|[\s,;])(authorization)(\s*:\s*)(?:(?:bearer|basic|sapisidhash)\s+)?([^&\s,;]+)',
    caseSensitive: false,
  );
  static final RegExp _sensitiveParamPattern = RegExp(
    r'(^|[?&;\s,])(sig|signature|lsig|pot|sparams|cookie|sapisid|sapisidhash|access_token|id_token|api_key|token|key|ip)(\s*[:=]\s*)([^&\s,;]+)',
    caseSensitive: false,
  );
  static final RegExp _sensitiveShortQueryPattern = RegExp(
    r'([?&])(s|n)(=)([^&\s]+)',
    caseSensitive: false,
  );
  static final RegExp _rawPayloadPattern = RegExp(
    r'(<html\b[\s\S]*|<!doctype\b[\s\S]*|\{[\s\S]{40,}\}|\[[\s\S]{40,}\])',
    caseSensitive: false,
  );
  static final RegExp _httpStatusPattern = RegExp(
    r'\bHTTP[\s_-]?(\d{3})\b',
    caseSensitive: false,
  );

  static String sanitize(String raw) {
    var cleaned = raw.replaceAll(_urlPattern, '<redacted-url>');
    cleaned = cleaned.replaceAllMapped(
      _authHeaderPattern,
      (m) => '${m[1]}${m[2]}${m[3]}<redacted>',
    );
    cleaned = cleaned.replaceAllMapped(
      _sensitiveParamPattern,
      (m) => '${m[1]}${m[2]}${m[3]}<redacted>',
    );
    cleaned = cleaned.replaceAllMapped(
      _sensitiveShortQueryPattern,
      (m) => '${m[1]}${m[2]}${m[3]}<redacted>',
    );
    return cleaned.trim();
  }

  static String? sanitizeUserMessage(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    var cleaned = sanitize(trimmed);
    cleaned = cleaned.replaceAll(_rawPayloadPattern, '').trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.length > 220) {
      cleaned = '${cleaned.substring(0, 220).trimRight()}...';
    }
    return cleaned;
  }

  factory PlaybackDiagnostic.fromError({
    String? errorCode,
    String? errorMessage,
    Map<String, dynamic>? diagnosticData,
    Map<String, dynamic>? telemetry,
    int sourceAttemptId = 0,
    String? resolvedLifecycle,
    bool isOffline = false,
  }) {
    final diag = diagnosticData ?? const <String, dynamic>{};
    final tel = telemetry ?? const <String, dynamic>{};

    final structuredCategory = diag['errorCategory'] as String?;
    final rawCode =
        (structuredCategory ??
                errorCode ??
                diag['errorCode'] as String? ??
                diag['playabilityStatus'] as String? ??
                diag['media3ErrorCode'] as String? ??
                tel['lastTerminalErrorCode'] as String?)
            ?.trim();
    final playability = (diag['playabilityStatus'] as String?)?.trim();
    final media3Code = (diag['media3ErrorCode'] as String?)?.trim();
    final lifecycle =
        (diag['resolvedLifecycle'] as String? ??
                resolvedLifecycle ??
                tel['resolvedLifecycle'] as String?)
            ?.trim();
    final stage =
        (diag['stage'] as String? ??
                diag['failureStage'] as String? ??
                tel['initialFailureStage'] as String?)
            ?.trim();
    final resourceType =
        (diag['resourceType'] as String? ??
                tel['lastLoadErrorResourceType'] as String?)
            ?.trim();
    final clientUsed =
        (diag['clientUsed'] as String? ?? tel['clientUsed'] as String?)?.trim();
    final presentation =
        (diag['presentationType'] as String? ??
                tel['presentationType'] as String?)
            ?.trim();
    final transport =
        (diag['transport'] as String? ?? tel['transport'] as String?)?.trim();
    final cacheRoute =
        (diag['cacheRoute'] as String? ?? tel['cacheRoute'] as String?)?.trim();
    final attemptId =
        (diag['sourceAttemptId'] as num?)?.toInt() ??
        (tel['sourceAttemptId'] as num?)?.toInt() ??
        sourceAttemptId;
    final playGeneration =
        (diag['playGeneration'] as num?)?.toInt() ??
        (tel['playGeneration'] as num?)?.toInt() ??
        0;
    final networkEpoch = (diag['networkEpoch'] as num?)?.toInt();
    final loadFailures =
        (diag['loadFailureCount'] as num?)?.toInt() ??
        (tel['loadFailureCount'] as num?)?.toInt();
    final recoveryAttempted =
        diag['recoveryAttempted'] == true ||
        tel['recovered403'] == true ||
        ((tel['retryCount'] as num?)?.toInt() ?? 0) > 0;
    final recoveryConfirmed =
        diag['recoveryConfirmed'] == true || tel['recoveryConfirmed'] == true;

    final hasTerminalHttpStatus =
        diag.containsKey('terminalHttpStatus') ||
        tel.containsKey('terminalHttpStatus');
    final terminalFailureKind =
        (diag['terminalFailureKind'] as String?) ??
        (tel['terminalFailureKind'] as String?);
    final initialFailureHttpStatus =
        (diag['initialFailureHttpStatus'] as num?)?.toInt() ??
        (tel['initialFailureHttpStatus'] as num?)?.toInt();
    int? httpStatus = hasTerminalHttpStatus
        ? ((diag.containsKey('terminalHttpStatus')
                      ? diag['terminalHttpStatus']
                      : tel['terminalHttpStatus'])
                  as num?)
              ?.toInt()
        : ((diag['httpStatus'] as num?)?.toInt() ??
              (tel['lastLoadErrorHttpStatus'] as num?)?.toInt());
    if (!hasTerminalHttpStatus && httpStatus == null) {
      final candidate = '${rawCode ?? ''} ${errorMessage ?? ''}';
      final match = _httpStatusPattern.firstMatch(candidate);
      if (match != null) {
        httpStatus = int.tryParse(match.group(1)!);
      }
    }

    final category = _classifyErrorCategory(
      code: rawCode,
      playabilityStatus: playability,
      media3Code: media3Code,
      lifecycle: lifecycle,
      stage: stage,
      httpStatus: httpStatus,
      terminalFailureKind: terminalFailureKind,
      errorMessage: errorMessage,
    );

    final evidence = {
      errorCode,
      structuredCategory,
      diag['errorCode'],
      playability,
      media3Code,
    }..remove(null);
    const transportCodes = {
      'NETWORK_UNAVAILABLE',
      'UNKNOWN_HOST',
      'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED',
      'ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT',
      'IO_NETWORK_CONNECTION_FAILED',
      'IO_NETWORK_CONNECTION_TIMEOUT',
    };
    final kind = diag['terminalFailureKind'];
    final positive =
        kind == 'NETWORK' ||
        (kind == 'TIMEOUT' &&
            (diag['recoverableNetwork'] == true || stage != null)) ||
        evidence.any(transportCodes.contains) ||
        (diag['recoverableNetwork'] == true &&
            structuredCategory == 'REQUEST_TIMEOUT');
    final automatic =
        !isOffline &&
        httpStatus == null &&
        diag['recoverableNetwork'] != false &&
        (kind == null || kind == 'NETWORK' || kind == 'TIMEOUT') &&
        diag['httpStatus'] != 429 &&
        initialFailureHttpStatus != 429 &&
        !const {
          'UNAVAILABLE',
          'UPCOMING',
          'OFFLINE',
          'LIVE_OFFLINE',
          'LIVE_UPCOMING',
        }.contains(lifecycle) &&
        (stage == null ||
            const {
              'extraction',
              'source_prepare',
              'refresh',
              'playback',
              'transport',
            }.contains(stage.toLowerCase())) &&
        (category == PlaybackErrorCategory.networkUnavailable ||
            category == PlaybackErrorCategory.requestTimeout) &&
        positive &&
        evidence.every(
          (code) =>
              transportCodes.contains(code) ||
              const {
                'NETWORK_ERROR',
                'TIMEOUT',
                'REQUEST_TIMEOUT',
                'PLAY_VIDEO_ERROR',
                'ACTIVATE_SHORT_ERROR',
                'ERROR_CODE_IO_UNSPECIFIED',
                'ERROR_CODE_UNSPECIFIED',
                'extraction',
                'source_prepare',
                'playback',
                'refresh',
              }.contains(code) ||
              (code == 'ERROR_CODE_IO_BAD_HTTP_STATUS' &&
                  stage == 'refresh' &&
                  hasTerminalHttpStatus &&
                  initialFailureHttpStatus != 429),
        );

    final title = _titleForCategory(category);
    final sanitizedDetail = sanitizeUserMessage(errorMessage);
    final summary =
        (category == PlaybackErrorCategory.unknownPlaybackFailure &&
            sanitizedDetail != null)
        ? sanitizedDetail
        : _summaryForCategory(
            category,
            httpStatus: httpStatus,
            detail: sanitizedDetail,
            isOffline: isOffline,
          );

    final retryEligible =
        category != PlaybackErrorCategory.liveNotStarted &&
        category != PlaybackErrorCategory.liveOffline;

    final recoveryStatus = recoveryConfirmed
        ? 'confirmed'
        : (recoveryAttempted ? 'failed' : 'none');

    final refParts = <String>[
      if (playGeneration > 0) 'G$playGeneration',
      if (attemptId > 0) 'A$attemptId',
      if (httpStatus != null)
        'HTTP$httpStatus'
      else if (rawCode != null && rawCode.isNotEmpty)
        sanitize(rawCode).replaceAll(RegExp(r'\s+'), '_')
      else
        category.code,
    ];
    final reference =
        (playGeneration > 0 ||
            attemptId > 0 ||
            httpStatus != null ||
            (rawCode != null && rawCode.isNotEmpty))
        ? refParts.join('-')
        : null;

    final details = <String, String>{
      'category': category.code,
      if (rawCode != null && rawCode.isNotEmpty) 'errorCode': sanitize(rawCode),
      if (stage != null && stage.isNotEmpty) 'stage': sanitize(stage),
      if (httpStatus != null) 'httpStatus': '$httpStatus',
      if (initialFailureHttpStatus != null)
        'initialFailureHttpStatus': '$initialFailureHttpStatus',
      if (terminalFailureKind != null && terminalFailureKind.isNotEmpty)
        'terminalFailureKind': sanitize(terminalFailureKind),
      if (media3Code != null && media3Code.isNotEmpty)
        'media3Error': sanitize(media3Code),
      if (playability != null && playability.isNotEmpty)
        'playability': sanitize(playability),
      if (resourceType != null && resourceType.isNotEmpty)
        'resourceType': sanitize(resourceType),
      if (lifecycle != null && lifecycle.isNotEmpty && lifecycle != 'UNKNOWN')
        'lifecycle': sanitize(lifecycle),
      if (presentation != null && presentation.isNotEmpty)
        'presentation': sanitize(presentation),
      if (clientUsed != null && clientUsed.isNotEmpty)
        'client': sanitize(clientUsed),
      if (transport != null && transport.isNotEmpty)
        'transport': sanitize(transport),
      if (cacheRoute != null && cacheRoute.isNotEmpty)
        'cacheRoute': sanitize(cacheRoute),
      if (playGeneration > 0) 'playGeneration': '$playGeneration',
      if (attemptId > 0) 'sourceAttemptId': '$attemptId',
      if (networkEpoch != null && networkEpoch > 0)
        'networkEpoch': '$networkEpoch',
      if (loadFailures != null && loadFailures > 0)
        'loadFailures': '$loadFailures',
      'recoveryStatus': recoveryStatus,
      if (isOffline) 'mode': 'offline',
    };

    return PlaybackDiagnostic(
      category: category,
      title: title,
      summary: summary,
      retryEligible: retryEligible,
      isAutoRecoverableNetworkFailure: automatic,
      intendedPlayback: diag['intendedPlayback'] as bool?,
      retryAtMs: (diag['retryAtMs'] as num?)?.toInt(),
      recoveryStatus: recoveryStatus,
      diagnosticReference: reference,
      technicalDetails: details,
    );
  }

  static PlaybackErrorCategory _classifyErrorCategory({
    String? code,
    String? playabilityStatus,
    String? media3Code,
    String? lifecycle,
    String? stage,
    int? httpStatus,
    String? terminalFailureKind,
    String? errorMessage,
  }) {
    final c = (code ?? '').toUpperCase();
    final p = (playabilityStatus ?? '').toUpperCase();
    final m = (media3Code ?? '').toUpperCase();
    final l = (lifecycle ?? '').toUpperCase();
    final s = (stage ?? '').toUpperCase();
    final combined = '$c $p $m $s';
    if (httpStatus == null) {
      switch (terminalFailureKind?.toUpperCase()) {
        case 'TIMEOUT':
          return PlaybackErrorCategory.requestTimeout;
        case 'NETWORK':
          return PlaybackErrorCategory.networkUnavailable;
      }
    }

    if (c == 'VERIFICATION_REQUIRED' || p == 'VERIFICATION_REQUIRED') {
      return PlaybackErrorCategory.verificationRequired;
    }
    if (c == 'LOGIN_REQUIRED' || p == 'LOGIN_REQUIRED') {
      return PlaybackErrorCategory.loginRequired;
    }
    if (c == 'HTTP_429' || httpStatus == 429) {
      return PlaybackErrorCategory.rateLimited;
    }

    if (c == 'UPCOMING' ||
        c == 'LIVE_NOT_STARTED' ||
        p == 'UPCOMING' ||
        l == 'UPCOMING') {
      return PlaybackErrorCategory.liveNotStarted;
    }
    if (c == 'LIVE_STREAM_OFFLINE' ||
        c == 'LIVE_OFFLINE' ||
        c == 'OFFLINE' ||
        p == 'LIVE_STREAM_OFFLINE' ||
        l == 'OFFLINE') {
      return PlaybackErrorCategory.liveOffline;
    }
    if (combined.contains('BEHIND_LIVE_WINDOW') ||
        combined.contains('LIVE_WINDOW_LOST')) {
      return PlaybackErrorCategory.liveWindowLost;
    }
    if (c == 'MISSING_PLUGIN' ||
        c == 'DISCONNECTED' ||
        c == 'ENGINE_DETACHED' ||
        c == 'CHANNEL_FAILURE' ||
        c == 'NULL_REPLY' ||
        c == 'PLAYBACK_CHANNEL_UNAVAILABLE') {
      return PlaybackErrorCategory.playbackChannelUnavailable;
    }
    if (combined.contains('SURFACE') ||
        combined.contains('NO_TEXTURE_REGISTRY') ||
        c == 'OUTPUT_SURFACE_LOST') {
      return PlaybackErrorCategory.outputSurfaceLost;
    }
    if (combined.contains('DECODER') ||
        combined.contains('DECODING') ||
        combined.contains('CODEC')) {
      return PlaybackErrorCategory.decoderUnavailable;
    }
    if (httpStatus == 416 ||
        combined.contains('READ_POSITION_OUT_OF_RANGE') ||
        combined.contains('MEDIA_RANGE_INVALID')) {
      return PlaybackErrorCategory.mediaRangeInvalid;
    }
    if (httpStatus == 403 ||
        httpStatus == 410 ||
        httpStatus == 401 ||
        combined.contains('LOGIN_REQUIRED') ||
        combined.contains('AGE_CHECK') ||
        combined.contains('MEDIA_ACCESS_DENIED')) {
      return PlaybackErrorCategory.mediaAccessDenied;
    }
    if (combined.contains('TIMEOUT') ||
        combined.contains('TIMED_OUT') ||
        combined.contains('STARTUP_STALLED') ||
        combined.contains('STALL')) {
      return PlaybackErrorCategory.requestTimeout;
    }
    if (combined.contains('NETWORK_CONNECTION') ||
        combined.contains('IO_NETWORK') ||
        combined.contains('UNKNOWN_HOST') ||
        combined.contains('NETWORK_UNAVAILABLE')) {
      return PlaybackErrorCategory.networkUnavailable;
    }
    if (combined.contains('PARSING_MANIFEST') ||
        combined.contains('MANIFEST_INVALID') ||
        combined.contains('INVALID_HTTP_CONTENT_TYPE') ||
        combined.contains('PARSING_CONTAINER')) {
      return PlaybackErrorCategory.manifestInvalid;
    }
    if (combined.contains('NO_DIRECT_STREAMS') ||
        combined.contains('UNSUPPORTED') ||
        combined.contains('NO_PLAYABLE') ||
        combined.contains('UNSUPPORTED_PRESENTATION')) {
      return PlaybackErrorCategory.unsupportedPresentation;
    }
    if (errorMessage != null) {
      final msg = errorMessage.toUpperCase();
      if (msg.contains('BEHIND_LIVE_WINDOW')) {
        return PlaybackErrorCategory.liveWindowLost;
      }
      if (msg.contains('TIMED OUT') || msg.contains('STARTUP_STALLED')) {
        return PlaybackErrorCategory.requestTimeout;
      }
    }
    return PlaybackErrorCategory.unknownPlaybackFailure;
  }

  static String _titleForCategory(PlaybackErrorCategory category) => switch (category) {
    PlaybackErrorCategory.liveNotStarted => 'Buổi phát trực tiếp chưa bắt đầu',
    PlaybackErrorCategory.liveOffline => 'Buổi phát trực tiếp đã kết thúc',
    PlaybackErrorCategory.liveWindowLost => 'Đã tụt khỏi luồng trực tiếp',
    PlaybackErrorCategory.networkUnavailable => 'Không có kết nối mạng',
    PlaybackErrorCategory.requestTimeout => 'Hết thời gian chờ phát video',
    PlaybackErrorCategory.verificationRequired => 'YouTube yêu cầu xác minh',
    PlaybackErrorCategory.loginRequired => 'Video yêu cầu đăng nhập',
    PlaybackErrorCategory.rateLimited => 'YouTube tạm giới hạn lượt yêu cầu',
    PlaybackErrorCategory.mediaAccessDenied => 'Nguồn phát bị từ chối',
    PlaybackErrorCategory.manifestInvalid => 'Nguồn phát không hợp lệ',
    PlaybackErrorCategory.unsupportedPresentation =>
      'Định dạng phát không được hỗ trợ',
    PlaybackErrorCategory.mediaRangeInvalid => 'Lỗi phân đoạn dữ liệu phát',
    PlaybackErrorCategory.decoderUnavailable =>
      'Bộ giải mã video không khả dụng',
    PlaybackErrorCategory.outputSurfaceLost => 'Mất bề mặt hiển thị video',
    PlaybackErrorCategory.playbackChannelUnavailable =>
      'Trình phát gốc không phản hồi',
    PlaybackErrorCategory.unknownPlaybackFailure => 'Không thể phát video',
  };

  static String _summaryForCategory(
    PlaybackErrorCategory category, {
    int? httpStatus,
    String? detail,
    required bool isOffline,
  }) => switch (category) {
    PlaybackErrorCategory.liveNotStarted =>
      'Sự kiện trực tiếp này chưa phát sóng. Vui lòng quay lại sau.',
    PlaybackErrorCategory.liveOffline =>
      'Luồng trực tiếp hiện không còn hoạt động.',
    PlaybackErrorCategory.liveWindowLost =>
      'Vị trí phát đã nằm ngoài cửa sổ trực tiếp. Chạm Thử lại để quay về trực tiếp.',
    PlaybackErrorCategory.networkUnavailable =>
      'Kiểm tra Wi‑Fi hoặc dữ liệu di động rồi thử lại.',
    PlaybackErrorCategory.requestTimeout =>
      'Máy chủ hoặc mạng phản hồi quá chậm. Vui lòng thử lại.',
    PlaybackErrorCategory.verificationRequired =>
      'Mở video trên YouTube để xác minh hoặc thử lại sau.',
    PlaybackErrorCategory.loginRequired =>
      'Mở video trên YouTube bằng tài khoản có quyền xem.',
    PlaybackErrorCategory.rateLimited =>
      'Hãy đợi một lúc trước khi thử lại hoặc xem trên YouTube.',
    PlaybackErrorCategory.mediaAccessDenied =>
      httpStatus != null
          ? 'Máy chủ từ chối truy cập nguồn phát (HTTP $httpStatus).'
          : 'Không có quyền truy cập nguồn phát này.',
    PlaybackErrorCategory.manifestInvalid =>
      'Không thể đọc dữ liệu luồng phát từ máy chủ.',
    PlaybackErrorCategory.unsupportedPresentation =>
      'Không tìm thấy định dạng phát tương thích cho thiết bị.',
    PlaybackErrorCategory.mediaRangeInvalid =>
      'Phạm vi dữ liệu media không khớp. Chạm Thử lại để tải lại nguồn.',
    PlaybackErrorCategory.decoderUnavailable =>
      'Thiết bị không giải mã được luồng video hiện tại.',
    PlaybackErrorCategory.outputSurfaceLost =>
      'Bề mặt hiển thị video đã bị ngắt. Chạm Thử lại để khởi tạo lại.',
    PlaybackErrorCategory.playbackChannelUnavailable =>
      'Không thể giao tiếp với trình phát Media3 gốc.',
    PlaybackErrorCategory.unknownPlaybackFailure =>
      detail ??
          (isOffline
              ? 'Không thể mở tệp video ngoại tuyến.'
              : 'Đã xảy ra lỗi khi phát video.'),
  };
}
