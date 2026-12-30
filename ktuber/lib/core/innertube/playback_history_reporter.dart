import 'dart:async';
import 'dart:math';

import 'innertube_client.dart';

class PlaybackTrackingInfo {
  final String videoId;
  final String cpn;
  final String? playbackUrl;
  final String? watchtimeUrl;
  final double? lengthSeconds;

  const PlaybackTrackingInfo({
    required this.videoId,
    required this.cpn,
    this.playbackUrl,
    this.watchtimeUrl,
    this.lengthSeconds,
  });

  bool get hasTrackingUrls =>
      (playbackUrl != null && playbackUrl!.isNotEmpty) ||
      (watchtimeUrl != null && watchtimeUrl!.isNotEmpty);
}

class PlaybackHistoryReporter {
  static const String _cpnAlphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  static const int _minReportIntervalSeconds = 20;

  final InnertubeClient _client;
  final bool Function() _isHistoryPaused;
  final Random _random;

  _HistorySession? _session;

  PlaybackHistoryReporter({
    required InnertubeClient client,
    required bool Function() isHistoryPaused,
    Random? random,
  }) : _client = client,
       _isHistoryPaused = isHistoryPaused,
       _random = random ?? Random();

  static String generateCpn([Random? random]) {
    final r = random ?? Random();
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_cpnAlphabet[r.nextInt(_cpnAlphabet.length)]);
    }
    return buffer.toString();
  }

  int? get _identity {
    try {
      return _client.identityEpoch;
    } catch (_) {
      return null;
    }
  }

  bool get _canReport {
    try {
      return _client.isAuthenticated && !_isHistoryPaused();
    } catch (_) {
      return false;
    }
  }

  void onPlaybackStarted(
    String videoId, {
    int positionMs = 0,
    int durationMs = 0,
  }) {
    final id = videoId.trim();
    if (id.isEmpty) return;
    reset(flush: _session?.videoId != id);
    if (!_canReport) return;
    final session = _HistorySession(
      this,
      id,
      _identity,
      positionMs > 0 ? positionMs / 1000 : 0,
      durationMs > 0 ? durationMs / 1000 : null,
    );
    _session = session;
    unawaited(session.initialize(generateCpn(_random)));
  }

  void onProgress(
    String videoId, {
    required int positionMs,
    required int durationMs,
    bool isPlaying = true,
  }) {
    final session = _session;
    if (session == null || !session.update(videoId, positionMs, durationMs)) {
      return;
    }
    final delta = session.position - session._lastReportedSec;
    if (delta >= -5 && delta < _minReportIntervalSeconds) return;
    session.heartbeat(isPlaying, jump: delta < -5 || delta > 45);
  }

  void onPausedOrCompleted(
    String videoId, {
    required int positionMs,
    required int durationMs,
    bool completed = false,
  }) {
    final session = _session;
    if (session == null || !session.update(videoId, positionMs, durationMs)) {
      return;
    }
    session.flush(completed ? 'ended' : 'paused', isFinal: completed);
  }

  void reset({bool flush = false}) {
    final session = _session;
    if (flush && session != null && session._readyForWatchtime) {
      session.flush('paused', isFinal: true, detaching: true);
    }
    _session = null;
  }
}

class _HistorySession {
  final PlaybackHistoryReporter owner;
  final String videoId;
  final int? identity;
  double position;
  double? length;
  double _lastReportedSec;
  PlaybackTrackingInfo? _tracking;
  bool _playbackReported = false;
  bool get _readyForWatchtime =>
      _playbackReported ||
      (_tracking != null && (_tracking!.playbackUrl?.isEmpty ?? true));
  bool _finalReported = false;
  bool _sending = false;
  bool _sendingFinal = false;
  ({String state, bool isFinal})? _pendingFlush;

  _HistorySession(
    this.owner,
    this.videoId,
    this.identity,
    this.position,
    this.length,
  ) : _lastReportedSec = position;

  bool get _current =>
      identical(owner._session, this) &&
      owner._identity == identity &&
      owner._canReport;

  bool update(String id, int positionMs, int durationMs) {
    if (id != videoId ||
        !_current ||
        _finalReported ||
        _sendingFinal ||
        _pendingFlush?.isFinal == true) {
      return false;
    }
    position = positionMs / 1000;
    if (durationMs > 0) length = durationMs / 1000;
    return true;
  }

  Future<bool> _deliverWithRetry(Future<void> Function() send) async {
    for (var attempt = 0; attempt < 2 && _current; attempt++) {
      try {
        await send();
        return _current;
      } on TrackingDeliveryFailure catch (error) {
        if (!error.retryable) return false;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  Future<void> initialize(String cpn) async {
    final start = position;
    try {
      final info = await owner._client.fetchPlaybackTracking(videoId, cpn: cpn);
      if (!_current || info == null || !info.hasTrackingUrls) return;
      _tracking = info;
      final url = info.playbackUrl;
      final duration = info.lengthSeconds ?? length;
      if (url != null && url.isNotEmpty) {
        final delivered = await _deliverWithRetry(
          () => owner._client.reportPlaybackStart(
            playbackUrl: url,
            cpn: info.cpn,
            videoId: videoId,
            lengthSeconds: duration,
            currentTimeSeconds: start,
          ),
        );
        if (!delivered || !_current) return;
        _playbackReported = true;
      }
      final pending = _pendingFlush;
      _pendingFlush = null;
      flush(pending?.state ?? 'playing', isFinal: pending?.isFinal ?? false);
    } catch (_) {
    }
  }

  void heartbeat(bool playing, {required bool jump}) {
    if (!_readyForWatchtime || _sending) return;
    flush(playing ? 'playing' : 'paused', isFinal: false, jump: jump);
  }

  void flush(
    String state, {
    required bool isFinal,
    bool jump = false,
    bool detaching = false,
  }) {
    if (!_current || _finalReported || _sendingFinal) return;
    if (!_readyForWatchtime || (_sending && !detaching)) {
      if (_pendingFlush?.isFinal != true) {
        _pendingFlush = (state: state, isFinal: isFinal);
      }
      return;
    }
    final info = _tracking;
    final url = info?.watchtimeUrl;
    if (info == null || url == null || url.isEmpty) return;
    final end = position;
    final start = jump || end < _lastReportedSec ? end : _lastReportedSec;
    final duration = info.lengthSeconds ?? length;
    _sending = true;
    _sendingFinal = isFinal;
    unawaited(
      _deliverWithRetry(
        () => owner._client.reportWatchtime(
          watchtimeUrl: url,
          cpn: info.cpn,
          videoId: videoId,
          startSeconds: start,
          endSeconds: end,
          lengthSeconds: duration,
          state: state,
          isFinal: isFinal,
        ),
      ).then((delivered) {
        _sending = _sendingFinal = false;
        if (delivered && _current) {
          _lastReportedSec = end;
          _finalReported = isFinal;
        }
        final pending = _pendingFlush;
        _pendingFlush = null;
        if (pending != null) flush(pending.state, isFinal: pending.isFinal);
      }),
    );
  }
}
