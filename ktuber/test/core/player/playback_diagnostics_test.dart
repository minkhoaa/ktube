import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/playback_diagnostics.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'dart:async';

class _DiagnosticsFakeBackend extends KtuberPlayerBackend {
  final _events = StreamController<BackendPlayerEvent>.broadcast();

  void emit(BackendPlayerEvent event) => _events.add(event);

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;

  @override
  Future<BackendInitResult> initialize(String slot) async =>
      const BackendInitResult(textureId: 1);

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async => true;

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    Map<String, String>? standbyMetadata,
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async => true;

  @override
  Future<bool> preloadShorts(
    List<String> videoIds, {
    bool preferVietnameseAudio = true,
  }) async => true;

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async => null;

  @override
  Future<BackendPlayResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
    bool forceRefresh = false,
  }) async => null;

  @override
  Future<BackendPlayResult?> playVideo({
    required String slot,
    required String videoId,
    String role = 'watch',
    String? title,
    String? author,
    String? thumbnailUrl,
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    bool autoPlay = true,
    bool loop = false,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
  }) async => BackendPlayResult(
    playGeneration: 7,
    videoId: videoId,
    durationMs: 120000,
    textureId: 1,
    sourceAttemptId: 1,
  );

  @override
  Future<bool> pause(String slot) async => true;
  @override
  Future<bool> resume(String slot) async => true;
  @override
  Future<bool> stop(String slot) async => true;
  @override
  Future<bool> seekTo(String slot, int positionMs) async => true;
  @override
  Future<bool> setPlaybackRate(String slot, double rate) async => true;
  @override
  Future<bool> setLooping(String slot, bool looping) async => true;
  @override
  Future<bool> setVolume(String slot, double volume) async => true;
  @override
  Future<bool> setAudioOnlyMode(String slot, bool enabled) async => true;
  @override
  Future<bool> setQuality(
    String slot,
    int maxHeight, {
    bool fixedMode = false,
  }) async => true;
  @override
  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  }) async => true;
  @override
  Future<Map<String, dynamic>> setEqualizer(
    String slot,
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
  }) async => const {};
  @override
  Future<Map<String, dynamic>> getTelemetry(String slot) async => const {};
  @override
  Future<bool> disposeSlot(String slot) async => true;
  @override
  Future<void> dispose() async => _events.close();
}

void main() {
  group('PlaybackDiagnostic classification and sanitization (W3.7)', () {
    test('classifies every actionable category and retry eligibility', () {
      final cases = <(String, PlaybackErrorCategory, bool)>[
        ('UPCOMING', PlaybackErrorCategory.liveNotStarted, false),
        ('LIVE_STREAM_OFFLINE', PlaybackErrorCategory.liveOffline, false),
        (
          'ERROR_CODE_BEHIND_LIVE_WINDOW',
          PlaybackErrorCategory.liveWindowLost,
          true,
        ),
        (
          'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED',
          PlaybackErrorCategory.networkUnavailable,
          true,
        ),
        ('STARTUP_STALLED', PlaybackErrorCategory.requestTimeout, true),
        ('HTTP_403', PlaybackErrorCategory.mediaAccessDenied, true),
        ('VERIFICATION_REQUIRED', PlaybackErrorCategory.verificationRequired, true),
        ('LOGIN_REQUIRED', PlaybackErrorCategory.loginRequired, true),
        ('HTTP_429', PlaybackErrorCategory.rateLimited, true),
        (
          'ERROR_CODE_PARSING_MANIFEST_MALFORMED',
          PlaybackErrorCategory.manifestInvalid,
          true,
        ),
        ('NO_DIRECT_STREAMS', PlaybackErrorCategory.unsupportedPresentation, true),
        (
          'ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE',
          PlaybackErrorCategory.mediaRangeInvalid,
          true,
        ),
        (
          'ERROR_CODE_DECODER_INIT_FAILED',
          PlaybackErrorCategory.decoderUnavailable,
          true,
        ),
        ('NO_TEXTURE_REGISTRY', PlaybackErrorCategory.outputSurfaceLost, true),
        (
          'MISSING_PLUGIN',
          PlaybackErrorCategory.playbackChannelUnavailable,
          true,
        ),
        ('SOMETHING_ELSE', PlaybackErrorCategory.unknownPlaybackFailure, true),
      ];

      for (final (code, expectedCategory, expectedRetry) in cases) {
        final diag = PlaybackDiagnostic.fromError(errorCode: code);
        expect(diag.category, expectedCategory, reason: 'code=$code');
        expect(diag.retryEligible, expectedRetry, reason: 'code=$code');
        expect(diag.title, isNotEmpty);
        expect(diag.summary, isNotEmpty);
      }
    });

    test('distinguishes recovery timeout or network error from initial HTTP 403', () {
      for (final (kind, expected) in [
        ('TIMEOUT', PlaybackErrorCategory.requestTimeout),
        ('NETWORK', PlaybackErrorCategory.networkUnavailable),
      ]) {
        final diagnostic = PlaybackDiagnostic.fromError(
          errorCode: 'ERROR_CODE_IO_BAD_HTTP_STATUS',
          errorMessage: 'HTTP 403',
          diagnosticData: {
            'stage': 'refresh',
            'httpStatus': 403,
            'initialFailureHttpStatus': 403,
            'terminalHttpStatus': null,
            'terminalFailureKind': kind,
          },
          telemetry: {'lastLoadErrorHttpStatus': 403},
        );
        expect(diagnostic.category, expected);
        expect(diagnostic.technicalDetails['httpStatus'], isNull);
        expect(diagnostic.technicalDetails['initialFailureHttpStatus'], '403');
        expect(diagnostic.technicalDetails['terminalFailureKind'], kind);
      }
      final denied = PlaybackDiagnostic.fromError(
        errorCode: 'ERROR_CODE_IO_BAD_HTTP_STATUS',
        diagnosticData: {
          'initialFailureHttpStatus': 403,
          'terminalHttpStatus': 403,
        },
      );
      expect(denied.category, PlaybackErrorCategory.mediaAccessDenied);
      expect(denied.technicalDetails['httpStatus'], '403');
    });

    test('strips signed URLs, auth secrets, and raw server payloads', () {
      final leaked =
          'Failed loading https://rr2.googlevideo.com/videoplayback?sig=SECRET1&n=SECRET2&pot=SECRET3 '
          'Cookie: SAPISID=COOKIEVAL Authorization: Bearer AUTHVAL '
          '{"rawPayload":"should not leak into ordinary user messages at all 1234567890"}';

      final sanitized = PlaybackDiagnostic.sanitizeUserMessage(leaked);
      expect(sanitized, isNotNull);
      expect(sanitized, isNot(contains('SECRET1')));
      expect(sanitized, isNot(contains('SECRET2')));
      expect(sanitized, isNot(contains('SECRET3')));
      expect(sanitized, isNot(contains('COOKIEVAL')));
      expect(sanitized, isNot(contains('AUTHVAL')));
      expect(sanitized, isNot(contains('googlevideo.com')));
      expect(sanitized, isNot(contains('rawPayload')));

      final diag = PlaybackDiagnostic.fromError(
        errorCode: 'ERROR_CODE_IO_BAD_HTTP_STATUS',
        errorMessage: leaked,
        diagnosticData: {
          'playGeneration': 42,
          'sourceAttemptId': 2,
          'httpStatus': 403,
          'stage': 'load',
          'resourceType': 'manifest',
          'presentationType': 'LIVE_HLS',
          'clientUsed': 'ANDROID',
          'cacheRoute': 'BYPASS',
          'recoveryAttempted': true,
          'recoveryConfirmed': false,
        },
      );
      expect(diag.category, PlaybackErrorCategory.mediaAccessDenied);
      expect(diag.diagnosticReference, 'G42-A2-HTTP403');
      expect(diag.recoveryStatus, 'failed');
      final allValues = diag.technicalDetails.values.join(' ');
      expect(allValues, isNot(contains('SECRET1')));
      expect(allValues, isNot(contains('COOKIEVAL')));
      expect(diag.technicalDetails['cacheRoute'], 'BYPASS');
      expect(diag.technicalDetails['presentation'], 'LIVE_HLS');
    });

    test('KtuberPlayerService populates and clears lastDiagnostic across error and recovery', () async {
      final backend = _DiagnosticsFakeBackend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);

      const video = VideoItem(
        id: 'liveDiag1',
        title: 'Live Stream',
        author: 'Channel',
        duration: 'LIVE',
        thumbnailUrl: '',
      );
      await service.playVideoById(video);

      backend.emit(
        const BackendPlayerEvent(
          slot: 'main',
          type: 'state',
          data: {
            'videoId': 'liveDiag1',
            'playGeneration': 7,
            'status': 'error',
            'errorCode': 'ERROR_CODE_BEHIND_LIVE_WINDOW',
            'errorMessage': 'ERROR_CODE_BEHIND_LIVE_WINDOW',
            'diagnostic': {
              'playGeneration': 7,
              'sourceAttemptId': 2,
              'stage': 'behind_live_window',
              'resolvedLifecycle': 'LIVE_ACTIVE',
              'presentationType': 'LIVE_HLS',
              'cacheRoute': 'BYPASS',
              'recoveryAttempted': true,
              'recoveryConfirmed': false,
            },
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(service.state.status, PlaybackStatus.error);
      final diag = service.state.lastDiagnostic;
      expect(diag, isNotNull);
      expect(diag!.category, PlaybackErrorCategory.liveWindowLost);
      expect(diag.recoveryStatus, 'failed');
      expect(diag.diagnosticReference, contains('G7-A2'));

      await service.playVideoById(video);
      backend.emit(
        const BackendPlayerEvent(
          slot: 'main',
          type: 'state',
          data: {
            'videoId': 'liveDiag1',
            'playGeneration': 7,
            'status': 'playing',
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(service.state.status, PlaybackStatus.playing);
      expect(service.state.lastDiagnostic, isNull);
    });
  });

  group('PlayerControlsOverlay structured diagnostics UI (W3.7)', () {
    testWidgets('verification offers YouTube separately from retry', (tester) async {
      final diagnostic = PlaybackDiagnostic.fromError(
        errorCode: 'VERIFICATION_REQUIRED',
        errorMessage: 'InnerTube extraction failed: LOGIN_REQUIRED',
        diagnosticData: {
          'playabilityStatus': 'LOGIN_REQUIRED',
          'retryAtMs': DateTime.now().millisecondsSinceEpoch + 5000,
        },
      );
      var opened = 0;
      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerControlsOverlay(
              isPlaying: false,
              isBuffering: false,
              hasError: true,
              errorDiagnostic: diagnostic,
              onOpenYouTube: () => opened++,
              onRetry: () => retried++,
              position: Duration.zero,
              duration: Duration.zero,
              bufferPosition: Duration.zero,
              isFullscreen: false,
              onPlayPause: () {},
              onSeek: (_) {},
              onToggleFullscreen: () {},
            ),
          ),
        ),
      );
      expect(find.text('YouTube yêu cầu xác minh'), findsOneWidget);
      expect(find.textContaining('InnerTube'), findsNothing);
      await tester.tap(find.text('Mở YouTube'));
      expect(opened, 1);
      expect(retried, 0);
      expect(find.textContaining('Thử lại ('), findsOneWidget);
      await tester.tap(find.textContaining('Thử lại ('));
      expect(retried, 0);
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Thử lại'));
      expect(retried, 1);
    });

    testWidgets('renders category title, expandable technical details, and respects retry eligibility', (tester) async {
      final accessDenied = PlaybackDiagnostic.fromError(
        errorCode: 'ERROR_CODE_IO_BAD_HTTP_STATUS',
        diagnosticData: {
          'playGeneration': 9,
          'sourceAttemptId': 2,
          'httpStatus': 403,
          'stage': 'load',
          'resourceType': 'manifest',
          'presentationType': 'LIVE_HLS',
          'recoveryAttempted': true,
          'recoveryConfirmed': false,
        },
      );

      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 260,
              child: PlayerControlsOverlay(
                isPlaying: false,
                isBuffering: false,
                hasError: true,
                errorDiagnostic: accessDenied,
                onRetry: () => retried++,
                position: Duration.zero,
                duration: Duration.zero,
                bufferPosition: Duration.zero,
                isFullscreen: false,
                onPlayPause: () {},
                onSeek: (_) {},
                onToggleFullscreen: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Nguồn phát bị từ chối'), findsOneWidget);
      expect(find.textContaining('G9-A2-HTTP403'), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.byKey(const ValueKey('player_error_details_panel')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('player_error_details_toggle')));
      await tester.pump();
      expect(find.byKey(const ValueKey('player_error_details_panel')), findsOneWidget);
      expect(find.textContaining('LIVE_HLS'), findsOneWidget);

      await tester.tap(find.text('Thử lại'));
      expect(retried, 1);

      final upcoming = PlaybackDiagnostic.fromError(
        errorCode: 'UPCOMING',
        resolvedLifecycle: 'UPCOMING',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 260,
              child: PlayerControlsOverlay(
                isPlaying: false,
                isBuffering: false,
                hasError: true,
                errorDiagnostic: upcoming,
                onRetry: () => retried++,
                position: Duration.zero,
                duration: Duration.zero,
                bufferPosition: Duration.zero,
                isFullscreen: false,
                onPlayPause: () {},
                onSeek: (_) {},
                onToggleFullscreen: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Buổi phát trực tiếp chưa bắt đầu'), findsOneWidget);
      expect(find.text('Thử lại'), findsNothing);
    });
  });
}
