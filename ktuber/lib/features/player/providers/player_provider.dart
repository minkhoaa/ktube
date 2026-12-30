import 'dart:async';
import '../../../core/navigation/offline_provider.dart';
import '../../../core/navigation/network_recovery.dart' show RecoverySlot;
import '../../auth/providers/incognito_mode_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/innertube_client.dart';
import '../../../core/innertube/models/audio_track.dart';
import '../../../core/innertube/models/caption_track.dart';
import '../../../core/player/sponsor_block_service.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/innertube/models/paged_result.dart';
import '../../../core/innertube/models/watch_next_response.dart';
import '../../../core/player/ktuber_player_service.dart';
import '../../../core/player/playback_recovery.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/player/playback_queue.dart';
import '../../../core/player/player_state.dart';
import '../../../core/innertube/playback_history_reporter.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/personalization_sync_provider.dart';
import '../../history/providers/history_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../playlist/providers/playlist_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import 'video_rating_provider.dart';

export '../../../core/player/pip_controller.dart'
    show PlaybackOwner, playbackOwnerProvider;

final playerFeedbackProvider = StateProvider<({int id, String message})?>(
  (ref) => null,
);

final innertubeClientProvider = Provider<InnertubeClient>((ref) {
  final client = InnertubeClient(
    homeDiscoveryPolicy: HomeDiscoveryPolicy.personalizedWhenAuthenticated,
    networkEvidence: () => ref.exists(connectivityControllerProvider)
        ? ref
              .read(connectivityControllerProvider.notifier)
              .captureNetworkSuccess()
        : null,
  );
  ref.onDispose(() => client.dispose());
  return client;
});

final watchStandbyTextureProvider =
    StateProvider<({String videoId, int textureId})?>((ref) => null);

final watchStandbyCandidatesProvider =
    StateProvider<({Set<String> ids, DateTime expires})?>((ref) => null);

final ktuberPlayerServiceProvider = Provider<KtuberPlayerService>((ref) {
  final service = KtuberPlayerService(
    onStandbyTexture: (id, texture) {
      ref.read(watchStandbyTextureProvider.notifier).state = (
        videoId: id,
        textureId: texture,
      );
    },
  );
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

final playerServiceProvider = ktuberPlayerServiceProvider;

final requestCountryProvider =
    StateNotifierProvider<StateController<String>, String>((ref) {
      final client = ref.watch(innertubeClientProvider);
      final country = StateController(
        ref.read(settingsProvider).contentCountry,
      );
      ref.listen(settingsProvider.select((s) => s.contentCountry), (_, code) {
        try {
          client.setDefaultGl(code);
          unawaited(ref.read(playerServiceProvider).setContentCountry(code));
        } catch (_) {}
        country.state = code;
      }, fireImmediately: true);
      return country;
    });

final activeTabIndexProvider = StateProvider<int>((ref) => 0);

final playerExpandedProvider = StateProvider<bool>((ref) => false);

final playerFullscreenProvider = StateProvider<bool>((ref) => false);

class _Lifecycle extends StateNotifier<AppLifecycleState>
    with WidgetsBindingObserver {
  _Lifecycle()
    : super(
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
      ) {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState next) => state = next;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

final appLifecycleStateProvider =
    StateNotifierProvider<_Lifecycle, AppLifecycleState>((ref) => _Lifecycle());

class PlaybackScreen {
  PlaybackScreen(this._controller);
  final PipController _controller;
  final _requests = <PlaybackOwner>{};
  bool _foreground = false;
  bool _enabled = false;

  void request(PlaybackOwner slot, bool active) {
    final changed = active ? _requests.add(slot) : _requests.remove(slot);
    if (changed) _syncKeepScreenOn();
  }

  void _syncKeepScreenOn() {
    final enabled = _foreground && _requests.isNotEmpty;
    if (enabled == _enabled) return;
    _enabled = enabled;
    unawaited(_controller.setKeepScreenOn(enabled));
  }
}

final playbackScreenProvider = Provider<PlaybackScreen>((ref) {
  final screen = PlaybackScreen(ref.watch(pipControllerProvider));
  ref.listen(appLifecycleStateProvider, (_, next) {
    screen._foreground = next == AppLifecycleState.resumed;
    screen._syncKeepScreenOn();
  }, fireImmediately: true);
  ref.onDispose(() {
    screen._requests.clear();
    screen._syncKeepScreenOn();
  });
  return screen;
});

final isShortsActiveProvider = Provider<bool>((ref) {
  final activeTab = ref.watch(activeTabIndexProvider);
  final isExpanded = ref.watch(playerExpandedProvider);
  final isInPipMode = ref.watch(isInPipModeProvider);
  final foreground =
      ref.watch(appLifecycleStateProvider) == AppLifecycleState.resumed;
  return foreground && activeTab == 1 && !isExpanded && !isInPipMode;
});

const sleepAtVideoEnd = (preset: null, sleepTimerEndsAt: null);
typedef SleepTimer = ({Duration? preset, DateTime? sleepTimerEndsAt});

final sleepTimerProvider = StateProvider<SleepTimer?>((ref) {
  ref.watch(playerServiceProvider);
  return null;
});

final sleepTimerLabelProvider = StateProvider.autoDispose<String?>((ref) {
  final timer = ref.watch(sleepTimerProvider);
  if (timer == null) return null;
  final end = timer.sleepTimerEndsAt;
  if (end == null) return 'Hết video hiện tại';
  int secondsLeft() => (end.difference(DateTime.now()).inMilliseconds / 1000)
      .ceil()
      .clamp(0, timer.preset!.inSeconds);
  String label(int seconds) =>
      'Còn ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  final initial = secondsLeft();
  final ticker = Timer.periodic(const Duration(seconds: 1), (t) {
    ref.controller.state = label((initial - t.tick).clamp(0, secondsLeft()));
  });
  ref.onDispose(ticker.cancel);
  return label(initial);
});

class UpNextCountdownState {
  final VideoItem nextVideo;
  final int secondsRemaining;
  const UpNextCountdownState(this.nextVideo, this.secondsRemaining);
}

final autoplayCountdownProvider = StateProvider<UpNextCountdownState?>((ref) {
  ref.watch(playerServiceProvider);
  return null;
});

sealed class _NextCandidate {
  const _NextCandidate();
}

class _LinkedPage extends _NextCandidate {
  const _LinkedPage();
}

class _QueuedNext extends _NextCandidate {
  final QueueEntry entry;
  const _QueuedNext(this.entry);
}

class _Recommendation extends _NextCandidate {
  final VideoItem video;
  const _Recommendation(this.video);
}

typedef _MetadataOwner = ({
  int metadataEpoch,
  String? currentVideoId,
  (int, String?)? authOwnerKey,
  int privacyRevision,
  int countryRevision,
});

typedef _CountdownOwner = ({_MetadataOwner metadata, String candidateId});

class _PendingPause {
  final int generation;
  bool consumed = false;

  _PendingPause(this.generation);
}

class PlayerNotifier extends StateNotifier<KtuberPlayerState> {
  final KtuberPlayerService _playerService;
  final InnertubeClient _innertubeClient;
  final PipController _pipController;
  final Ref _ref;
  final RecoverySlot _metadataRecovery;

  StreamSubscription<KtuberPlayerState>? _stateSub;
  StreamSubscription<bool>? _pipModeSub;
  bool _wasInPipMode = false;
  Timer? _sleepTimer;
  Timer? _countdown;
  _CountdownOwner? _countdownOwner;
  Duration _lastSaved = Duration.zero;
  Duration _lastSavedDuration = Duration.zero;
  late final StreamSubscription<String> _actions;
  PlaybackQueueNotifier get _queue => _ref.read(playbackQueueProvider.notifier);
  PlaybackQueueState get _order => _ref.read(playbackQueueProvider);
  HistoryNotifier get _history => _ref.read(historyProvider.notifier);
  late final PlaybackHistoryReporter _historyReporter;
  late PlaybackRecovery _networkPlayback;
  bool _intendedPlaybackBeforeFailure = false;
  bool _recoveryRevoked = false;
  QueueEntry? _failedEntry;
  int? _failedAttempt;
  Timer? _stallGrace;
  bool _fixedQuality = false;
  int? _startupQuality;
  bool _preferVietnamese = true;

  bool get privatePlayback => _privatePlayback;

  void _cancelNetworkRecovery() {
    _networkPlayback.cancel();
    _stallGrace?.cancel();
    _intendedPlaybackBeforeFailure = false;
    _failedAttempt = null;
    _recoveryRevoked = true;
  }

  bool get _mayRecover {
    if (!mounted ||
        _recoveryRevoked ||
        _userPauseIntent ||
        state.isOffline ||
        _resolvingSelection ||
        _localErrorActive ||
        _ref.read(playbackOwnerProvider) != PlaybackOwner.watch ||
        _playerService.watchRecoveryCancelled ||
        _playerService.shortsState.intendsToPlay) {
      return false;
    }
    final lifecycle = _ref.read(appLifecycleStateProvider);
    if (lifecycle == AppLifecycleState.detached) return false;
    return lifecycle == AppLifecycleState.resumed ||
        _pipController.isInPipMode ||
        _ref.read(settingsProvider).backgroundPlayMode == 'always';
  }

  void _observeNetworkPlayback(KtuberPlayerState next) {
    if (!next.isLoading ||
        !next.intendsToPlay ||
        next.sourceAttemptId != state.sourceAttemptId ||
        next.surfaceEpoch != state.surfaceEpoch ||
        next.position != state.position ||
        next.bufferPosition != state.bufferPosition ||
        next.isFirstFrameRendered != state.isFirstFrameRendered) {
      _stallGrace?.cancel();
    }
    if (next.isPlaying) {
      _networkPlayback.progress(_confirmedProgressForCurrentVideo?.position);
    }
    if (next.status != PlaybackStatus.error) {
      _intendedPlaybackBeforeFailure = false;
      _failedAttempt = null;
      return;
    }
    if (state.status == PlaybackStatus.error) return;
    _intendedPlaybackBeforeFailure =
        state.intendsToPlay &&
        !_recoveryRevoked &&
        next.lastDiagnostic?.intendedPlayback != false &&
        next.lastDiagnostic?.isAutoRecoverableNetworkFailure == true;
    _failedEntry = _order.current;
    _failedAttempt = _playGeneration;
    final event = _ref.read(networkRecoveryProvider);
    if (_intendedPlaybackBeforeFailure &&
        event != null &&
        _networkPlayback.canCatchUp(event)) {
      scheduleMicrotask(() {
        if (mounted && state.status == PlaybackStatus.error) {
          _onNetworkRecovery(event);
        }
      });
    }
  }

  bool get _verifiedBuffering =>
      _mayRecover &&
      !_awaitingPlayResult &&
      state.isLoading &&
      state.intendsToPlay &&
      !state.showsLiveBadge &&
      (state.isFirstFrameRendered || state.isAudioOnlyMode) &&
      _playerService.canVerifyWatchStall &&
      _playerService.state.isLoading &&
      _playerService.state.intendsToPlay;

  void _onNetworkRecovery(RecoveryEvent event) {
    if (!_mayRecover) return;
    final occurrence = _networkPlayback;
    final attempt = _playGeneration;
    final entry = _order.current;
    final id = state.currentVideo?.id;
    if (id == null ||
        entry == null ||
        entry.video.id != id ||
        entry.localPath != null) {
      return;
    }
    bool current() =>
        mounted &&
        occurrence == _networkPlayback &&
        attempt == _playGeneration &&
        _mayRecover &&
        identical(_order.current, entry) &&
        state.currentVideo?.id == id &&
        _playerService.state.currentVideo?.id == id;
    if (state.status == PlaybackStatus.error) {
      occurrence.schedule(
        event,
        eligible: () =>
            current() &&
            _failedAttempt == attempt &&
            identical(entry, _failedEntry) &&
            _intendedPlaybackBeforeFailure &&
            state.status == PlaybackStatus.error &&
            _playerService.state.status == PlaybackStatus.error &&
            identical(
              state.lastDiagnostic,
              _playerService.state.lastDiagnostic,
            ),
        retry: _attemptAutomaticNetworkRecovery,
      );
      return;
    }
    if (!_verifiedBuffering ||
        !const {
          RecoveryReason.online,
          RecoveryReason.replacement,
          RecoveryReason.reachable,
        }.contains(event.reason)) {
      return;
    }
    final sample = _playerService.confirmedPosition;
    final command = occurrence.command;
    _stallGrace?.cancel();
    _stallGrace = Timer(const Duration(seconds: 8), () {
      occurrence.schedule(
        event,
        stall: true,
        eligible: () =>
            current() &&
            command == occurrence.command &&
            _verifiedBuffering &&
            sample == _playerService.confirmedPosition,
        retry: _attemptAutomaticNetworkRecovery,
      );
    });
  }

  Future<void> _attemptAutomaticNetworkRecovery() async {
    final video = state.currentVideo!;
    final live = state.showsLiveBadge;
    final target =
        _playerService.pendingSeekTarget ??
        _confirmedProgressForCurrentVideo?.position ??
        state.position;
    _requestedStartPositionMs = live ? 0 : target.inMilliseconds;
    final quality = _explicitQualityLabel ?? state.selectedQuality;
    final language =
        _explicitAudioLanguageCode ??
        state.selectedAudioTrack?.effectiveLanguageCode ??
        _pendingRetryAudioLanguageCode;
    _pendingRetryQualityLabel = _parseQualityHeight(quality) == null
        ? null
        : quality;
    _pendingRetryAudioLanguageCode = language;
    final previous = _playGeneration;
    final generation = ++_playGeneration;
    if (_historyRecordedGeneration == previous) {
      _historyRecordedGeneration = generation;
    }
    if (_autoplayCancelledGen == previous) _autoplayCancelledGen = generation;
    _intendedPlaybackBeforeFailure = false;
    _failedAttempt = null;
    _stallGrace?.cancel();
    final startupPending = _startupWorkTimer != null;
    _cancelStartupWork();
    _invalidateAutoNextPrefetch();
    _awaitingPlayResult = true;
    state = state.copyWith(
      status: PlaybackStatus.loading,
      playWhenReady: true,
      position: Duration(milliseconds: _requestedStartPositionMs),
      isFirstFrameRendered: false,
      surfaceEpoch: 0,
      sourceAttemptId: 0,
      clearErrorMessage: true,
      clearLastDiagnostic: true,
      clearLastErrorCode: true,
      availableQualities: const [],
      availableAudioTracks: const [],
    );
    if (!mounted || generation != _playGeneration || !_mayRecover) return;
    if (startupPending && state.watchNextData == null) {
      _startupWorkTimer = Timer(
        const Duration(milliseconds: 300),
        () => _runStartupWork(video.id, generation),
      );
    }
    _playerService.nextWatchAttempt = (
      privatePlayback: _privatePlayback,
      networkRetries: _networkPlayback.attempts,
      audioLanguage: language,
      fixedQuality: _fixedQuality,
    );
    try {
      _networkPlayback.markDispatched();
      await _playerService.playVideoById(
        video,
        forceRefresh: true,
        role: live
            ? 'live'
            : video.isLive
            ? 'watch'
            : null,
        startPositionMs: _requestedStartPositionMs,
        preferredQualityHeight: _parseQualityHeight(quality) ?? _startupQuality,
        preferVietnameseAudio: _preferVietnamese,
        isAudioOnly: state.isAudioOnlyMode,
      );
      if (!mounted || generation != _playGeneration) return;
      _awaitingPlayResult = false;
      _syncFromServiceState(_playerService.state);
    } catch (_) {
      if (!mounted || generation != _playGeneration) return;
      _awaitingPlayResult = false;
      state = state.copyWith(status: PlaybackStatus.error);
    }
  }

  int _playGeneration = 0;
  int _prefetchGeneration = 0;
  int _captionRequest = 0;
  int _secondaryCaptionRequest = 0;
  int _sponsorRequest = 0;
  bool _sponsorRequested = false;
  List<SponsorSegment> _allSponsorSegments = const [];
  final _skippedSponsors = <String>{};
  final _undoneSponsors = <String>{};
  Object? _sponsorSeek;
  Object? _abSeek;
  Timer? _sponsorUndoTimer;
  final _captions = <(String?, int, String), Future<List<CaptionLine>>>{};
  final List<_PendingPause> _pendingPauses = <_PendingPause>[];

  bool _awaitingPlayResult = false;
  Timer? _startupWorkTimer;
  bool _resolvingSelection = false;
  bool _localErrorActive = false;
  bool _lastAutoPipEnabled = false;
  late final PlaybackScreen _screen;
  (int, int, bool, bool, bool)? _lastPipActions;
  Future<void> _speedChange = Future.value();
  bool _privatePlayback = false;
  int? _watchNextErrorEpoch;
  int _metadataEpoch = 0;
  int _countryRevision = 0;
  int _privacyRevision = 0;
  bool _userPauseIntent = false;
  bool _retryInFlight = false;
  int? _retryInFlightGeneration;
  int _feedbackSeq = 0;
  int _requestedStartPositionMs = 0;
  int? _historyRecordedGeneration;
  bool _hasConfirmedPresentation = false;
  int? _autoplayCancelledGen;
  int _linkedAutoAdvanceGeneration = 0;
  String? _explicitQualityLabel;
  String? _explicitAudioLanguageCode;
  String? _pendingRetryQualityLabel;
  String? _pendingRetryAudioLanguageCode;
  (CaptionTrack, CaptionTrack?)? _pendingCaptionSelection;
  int _lastSeenCaptionAttemptId = -1;
  List<CaptionTrack> _lastSeenCaptionTracks = const [];
  List<CaptionTrack> _staleCaptionTracks = const [];
  List<String> _staleAvailableQualities = const [];
  List<AudioTrack> _staleAvailableAudioTracks = const [];
  AudioTrack? _staleSelectedAudioTrack;
  String? _staleSelectedQuality;

  (String, String, bool, int?)? _lastPointerPrefetch;
  DateTime? _lastPrefetchAt;

  int _autoNextRevision = 0;
  bool _autoNextPrefetched = false;
  bool _autoNextInFlight = false;
  ({Set<String> ids, DateTime expires})? _autoNextHint;
  ({Set<String> ids, DateTime expires})? _relatedStandbyHint;
  int _autoNextRejectionRetries = 0;
  Timer? _autoNextRetryTimer;
  DateTime? _lastControlsWarmAt;
  (int, String)? _endWindowWarmAttempted;

  static const Duration _prefetchDedupeWindow = Duration(seconds: 3);
  static const Duration _watchStandbyTtl = Duration(seconds: 120);
  static const Duration _controlsWarmThrottle = Duration(seconds: 5);

  static KtuberPlayerState _initialStateFrom(
    KtuberPlayerService playerService,
  ) {
    final svc = playerService.state;
    if (svc.currentVideo != null && svc.status != PlaybackStatus.idle) {
      return svc;
    }
    return KtuberPlayerState(
      status: PlaybackStatus.idle,
      textureId: playerService.textureId,
    );
  }

  PlayerNotifier({
    required KtuberPlayerService playerService,
    required InnertubeClient innertubeClient,
    required Ref ref,
    PipController? pipController,
  }) : _playerService = playerService,
       _innertubeClient = innertubeClient,
       _ref = ref,
       _metadataRecovery = RecoverySlot(ref),
       _pipController = pipController ?? ref.read(pipControllerProvider),
       super(_initialStateFrom(playerService)) {
    _networkPlayback = PlaybackRecovery(_ref);
    _ref.listen(networkRecoveryProvider, (_, event) {
      if (event != null) _onNetworkRecovery(event);
    });
    _screen = _ref.read(playbackScreenProvider);
    _ref.listen(playbackOwnerProvider, (_, owner) {
      if (owner == PlaybackOwner.shorts) {
        _cancelNetworkRecovery();
        _linkedAutoAdvanceGeneration++;
        _revokeRecommendations();
      }
    });
    _historyReporter = _ref.read(playbackHistoryReporterProvider);
    _privatePlayback =
        _ref.read(incognitoModeProvider) ||
        _playerService.restoredPrivatePlayback;
    _ref.listen(requestCountryProvider, (_, _) {
      _countryRevision++;
      _invalidateWatchMetadata();
      _reloadWatchMetadata();
    });
    _ref.listen(incognitoModeProvider, (_, enabled) {
      final video = state.currentVideo;
      if (enabled && video != null) {
        _privatePlayback = true;
        try {
          unawaited(_playerService.markWatchPrivate(video.id));
        } catch (_) {}
      }
      _privacyRevision++;
      _invalidateWatchMetadata();
      _reloadWatchMetadata();
    });
    _stateSub = _playerService.stateStream.listen(_syncFromServiceState);
    _ref.read(settingsProvider.notifier).ready.then((_) {
      if (mounted) {
        final settings = _ref.read(settingsProvider);
        if (settings.skipSilence) {
          unawaited(_playerService.setSkipSilence(true));
        }
        _restoreCaptions();
        _refreshSponsors();
      }
    });
    _ref.listen(settingsProvider.select((s) => s.skipSilence), (_, enabled) {
      unawaited(_playerService.setSkipSilence(enabled));
    });
    _ref.listen(settingsProvider.select((s) => s.sponsorBlockEnabled), (
      _,
      enabled,
    ) {
      if (!enabled) _resetSponsors();
      _refreshSponsors();
    });
    _ref.listen(settingsProvider.select((s) => s.sponsorBlockCategories), (
      _,
      categories,
    ) {
      if (!_sponsorEligible ||
          !_ref.read(settingsProvider).sponsorBlockEnabled) {
        return;
      }
      final filtered = _filterSponsorSegments(_allSponsorSegments, categories);
      state = state.copyWith(
        sponsorSegments: filtered,
        clearSponsorOffer:
            state.sponsorSkipOffer != null &&
            !filtered.contains(state.sponsorSkipOffer),
      );
      _updateSponsorPlayback();
    });
    _ref.listen(settingsProvider.select((s) => s.sponsorBlockAutoSkip), (_, _) {
      _updateSponsorPlayback();
    });
    _ref.listen(settingsProvider.select((s) => s.captionsEnabled), (
      _,
      enabled,
    ) {
      if (enabled) {
        _restoreCaptions();
      } else if (_pendingCaptionSelection != null ||
          state.selectedCaptionTrack != null ||
          state.captionError != null) {
        unawaited(_loadCaptions(null));
      }
    });
    _ref.read(historyProvider.notifier);
    _actions = _playerService.mediaActions.listen((action) {
      if (!mounted || state.currentVideo == null) return;
      if (action == 'next') unawaited(skipNext());
      if (action == 'previous') unawaited(skipPrevious());
    });
    _pipController.onAction = (action) {
      if (!mounted || state.currentVideo == null) return;
      switch (action) {
        case 'previous':
          unawaited(skipPrevious());
        case 'toggle':
          unawaited(state.intendsToPlay ? pause() : resume());
        case 'next':
          unawaited(skipNext());
      }
    };
    _ref.listen(settingsProvider.select((s) => s.autoplayEnabled), (
      _,
      enabled,
    ) {
      if (!enabled) cancelAutoplay();
    });
    _ref.listen(playbackQueueProvider, (old, order) {
      if (old?.repeatMode != order.repeatMode) {
        final loop = order.repeatMode == QueueRepeatMode.one;
        if (loop && _sleepAtEnd) {
          setSleepTimer(null);
          _emitFeedback('Đã tắt hẹn giờ hết video vì đang lặp lại video.');
        }
        if (loop != state.isLooping) {
          state = state.copyWith(isLooping: loop);
          unawaited(_playerService.setLooping(loop));
        }
      }
      _revokeRecommendations();
      _syncAutoPip();
      if (order.current?.video.id == state.currentVideo?.id) {
        _maybePrefetchAutoNext();
      }
    });
    _ref.listen(settingsProvider.select((s) => s.autoPipEnabled), (_, _) {
      _pipController.bumpSettingsRevision();
      _syncAutoPip();
    });
    _ref.listen(settingsProvider.select((s) => s.backgroundPlayMode), (
      _,
      mode,
    ) {
      _pipController.bumpSettingsRevision();
      unawaited(
        _pipController.setBackgroundPlaybackEnabled(
          mode != 'off',
          detachedRecovery: mode == 'always',
        ),
      );
    }, fireImmediately: true);
    _ref.listen(authProvider.select((a) => a.ownerKey), (previous, next) {
      if (previous == next) return;
      _cancelNetworkRecovery();
      _invalidateWatchMetadata();
      if (_queue.retainOwner(next)) {
        _privatePlayback = true;
        _historyReporter.reset(flush: false);
        unawaited(_stopPlayback(preserveQueue: true));
        return;
      }
      _reloadWatchMetadata();
    });
    _ref.listen(appLifecycleStateProvider, (_, next) {
      _pipController.bumpLifecycleRevision();
      if (next == AppLifecycleState.resumed) {
        _pipController.refreshMeteredNetwork();
      }
      if (next == AppLifecycleState.paused) {
        if (!_pipController.isInPipMode &&
            _ref.read(settingsProvider).backgroundPlayMode == 'off') {
          _cancelNetworkRecovery();
        }
        unawaited(_checkBackgroundPlay());
      }
    });
    final pipSub = _pipController.pipModeStream.listen((inPip) {
      if (!inPip &&
          _wasInPipMode &&
          _ref.read(appLifecycleStateProvider) != AppLifecycleState.resumed) {
        _pipController.bumpLifecycleRevision();
        unawaited(_checkBackgroundPlay());
      }
      _wasInPipMode = inPip;
    });
    _pipModeSub = pipSub;
    _syncKeepScreenOnRequest();
    _ref.listen<bool>(playerExpandedProvider, (_, expanded) {
      if (!expanded) _ref.read(playerFullscreenProvider.notifier).state = false;
      _syncAutoPip();
      if (expanded) warmUpNextStandby();
    });
    if (!state.isOffline &&
        state.currentVideo != null &&
        state.status != PlaybackStatus.idle &&
        state.watchNextData == null) {
      unawaited(
        _loadWatchNextInBackground(state.currentVideo!.id, _playGeneration),
      );
    }
    _syncAutoPip();
    unawaited(_pipController.isMeteredNetwork());
    unawaited(_initializePlayerService());
  }

  @override
  set state(KtuberPlayerState value) {
    super.state = value;
    _syncKeepScreenOnRequest();
    _syncAutoPip();
  }

  void _syncKeepScreenOnRequest() => _screen.request(
    PlaybackOwner.watch,
    state.isPlaying && !state.isAudioOnlyMode,
  );

  bool _matchesLifecycleDecision(PlaybackDecisionSnapshot snapshot) {
    if (!mounted) return false;
    return snapshot.matches(
      owner: _ref.read(playbackOwnerProvider),
      playGeneration: _playGeneration,
      lifecycleRevision: _pipController.lifecycleRevision,
      settingsRevision: _pipController.settingsRevision,
      isInPipMode: _pipController.isInPipMode,
      userPauseIntent: _userPauseIntent,
    );
  }

  Future<void> _checkBackgroundPlay() async {
    if (!state.isPlaying && !state.isLoading) return;
    final snapshot = PlaybackDecisionSnapshot(
      owner: _ref.read(playbackOwnerProvider),
      playGeneration: _playGeneration,
      lifecycleRevision: _pipController.lifecycleRevision,
      settingsRevision: _pipController.settingsRevision,
      isInPipMode: _pipController.isInPipMode,
      userPauseIntent: _userPauseIntent,
    );
    if (snapshot.owner == PlaybackOwner.shorts && !state.isPlaying) return;
    final mode = _ref.read(settingsProvider).backgroundPlayMode;
    if (mode == 'always' || snapshot.isInPipMode) return;
    final inNativePip = await _pipController.inNativePip();
    if (!_matchesLifecycleDecision(snapshot) || inNativePip) return;
    if (mode == 'headphones') {
      final hasHeadphones = await _pipController.hasExternalAudio();
      if (!_matchesLifecycleDecision(snapshot) || hasHeadphones) return;
    }
    if (_ref.read(appLifecycleStateProvider) != AppLifecycleState.paused ||
        _pipController.isInPipMode) {
      return;
    }
    await _pauseInternal(userInitiated: false);
  }

  void _syncAutoPip() {
    if (!mounted) return;
    final isExpanded = _ref.read(playerExpandedProvider);
    final shouldEnable =
        state.isPlaying &&
        !state.isAudioOnlyMode &&
        isExpanded &&
        _ref.read(settingsProvider).autoPipEnabled;
    final hasDims = state.videoWidth > 0 && state.videoHeight > 0;
    final width = hasDims ? state.videoWidth : 16;
    final height = hasDims ? state.videoHeight : 9;

    final hasVideo = state.currentVideo != null;
    final order = _order;
    final previous =
        order.currentIndex > 0 ||
        (order.repeatMode == QueueRepeatMode.all && order.items.length > 1) ||
        (order.sourceType != QueueSourceType.playlist &&
            order.items.length <= 1 &&
            order.watchedHistoryStack.isNotEmpty) ||
        (state.isSeekable && state.position > const Duration(seconds: 3));
    final actions = hasVideo
        ? (width, height, previous, state.intendsToPlay, canSkipNext)
        : null;
    if (shouldEnable == _lastAutoPipEnabled && actions == _lastPipActions) {
      return;
    }

    _lastAutoPipEnabled = shouldEnable;
    _lastPipActions = actions;

    unawaited(
      _pipController
          .setAutoPipEnabled(
            enabled: shouldEnable,
            width: shouldEnable ? width : null,
            height: shouldEnable ? height : null,
            actions: actions == null
                ? (previous: false, playing: false, next: false)
                : (previous: actions.$3, playing: actions.$4, next: actions.$5),
          )
          .catchError((_) => false),
    );
  }

  void _restoreFromServiceState(KtuberPlayerState serviceState) {
    final restoredVideo = serviceState.currentVideo;
    if (restoredVideo == null || serviceState.status == PlaybackStatus.idle) {
      return;
    }
    _hasConfirmedPresentation =
        serviceState.isFirstFrameRendered ||
        serviceState.isPlaying ||
        serviceState.status == PlaybackStatus.paused;
    state = state.copyWith(
      status: serviceState.status,
      playWhenReady: serviceState.playWhenReady,
      currentVideo: restoredVideo,
      isAudioOnlyMode: serviceState.isAudioOnlyMode,
      isOffline: serviceState.isOffline,
      localUri: serviceState.localUri,
      position: serviceState.position,
      duration: serviceState.duration,
      bufferPosition: serviceState.bufferPosition,
      playbackRate: serviceState.playbackRate,
      isLooping: serviceState.isLooping,
      requestedRole: serviceState.requestedRole,
      resolvedLifecycle: serviceState.resolvedLifecycle,
      isLive: serviceState.isLive,
      isDynamic: serviceState.isDynamic,
      isSeekable: serviceState.isSeekable,
      isLiveDvrEnabled: serviceState.isLiveDvrEnabled,
      durationKnown: serviceState.durationKnown,
      liveOffsetMs: serviceState.liveOffsetMs,
      clearLiveOffsetMs: serviceState.liveOffsetMs == null,
      defaultPositionMs: serviceState.defaultPositionMs,
      clearDefaultPositionMs: serviceState.defaultPositionMs == null,
      windowRevision: serviceState.windowRevision,
      sourceAttemptId: serviceState.sourceAttemptId,
      surfaceEpoch: serviceState.surfaceEpoch,
      lastErrorCode: serviceState.lastErrorCode,
      clearLastErrorCode: serviceState.lastErrorCode == null,
      errorMessage: serviceState.errorMessage,
      clearErrorMessage: serviceState.status != PlaybackStatus.error,
      lastDiagnostic: serviceState.lastDiagnostic,
      clearLastDiagnostic:
          serviceState.status != PlaybackStatus.error ||
          serviceState.lastDiagnostic == null,
      selectedQuality: serviceState.selectedQuality,
      selectedAudioTrack: serviceState.selectedAudioTrack,
      availableQualities: serviceState.availableQualities,
      availableAudioTracks: serviceState.availableAudioTracks,
      captionTracks: serviceState.captionTracks,
      storyboardSpec: serviceState.storyboardSpec,
      textureId:
          serviceState.textureId ?? _playerService.textureId ?? state.textureId,
      isFirstFrameRendered: serviceState.isFirstFrameRendered,
      videoWidth: serviceState.videoWidth,
      videoHeight: serviceState.videoHeight,
      lastTelemetry: serviceState.lastTelemetry,
    );
    _restoreCaptions();
    _refreshSponsors();
    if (!state.isOffline &&
        state.watchNextData == null &&
        restoredVideo.id.isNotEmpty) {
      unawaited(_loadWatchNextInBackground(restoredVideo.id, _playGeneration));
    } else {
      _maybePrefetchAutoNext();
      if (state.isPlaying &&
          !state.isOffline &&
          !state.showsLiveBadge &&
          state.durationKnown &&
          state.duration > const Duration(seconds: 25)) {
        final remaining = state.duration - state.position;
        if (remaining >= Duration.zero &&
            remaining <= const Duration(seconds: 20)) {
          warmUpNextStandby(fromEndWindow: true);
        }
      }
    }
  }

  Future<void> _initializePlayerService() async {
    try {
      await _playerService.initialize();
      if (!mounted) return;
      final serviceState = _playerService.state;
      if (_playGeneration == 0 &&
          serviceState.currentVideo != null &&
          _order.current == null) {
        _privatePlayback |= _playerService.restoredPrivatePlayback;
        _networkPlayback = PlaybackRecovery(
          _ref,
          attempts: _playerService.restoredNetworkRetries,
        );
        final retainedError =
            serviceState.status == PlaybackStatus.error &&
            _playerService.restoredRecoveryIntent &&
            serviceState.lastDiagnostic?.isAutoRecoverableNetworkFailure ==
                true;
        if (_ref.read(playbackOwnerProvider) == PlaybackOwner.none &&
            (serviceState.intendsToPlay || retainedError)) {
          _ref.read(playbackOwnerProvider.notifier).state = PlaybackOwner.watch;
        }
        _queue.playSingle(
          serviceState.currentVideo!,
          localPath: serviceState.localUri,
          isAudioOnly: serviceState.isAudioOnlyMode,
        );
        if (serviceState.isLooping) _queue.setRepeatMode(QueueRepeatMode.one);
        if (retainedError) {
          _intendedPlaybackBeforeFailure = true;
          _failedAttempt = _playGeneration;
          _failedEntry = _order.current;
        }
      }
      if (state.currentVideo == null &&
          state.status == PlaybackStatus.idle &&
          !_localErrorActive &&
          _playGeneration == 0 &&
          serviceState.currentVideo != null &&
          serviceState.status != PlaybackStatus.idle) {
        _restoreFromServiceState(serviceState);
        return;
      }
      final texId = _playerService.textureId;
      if (texId != null && state.textureId != texId) {
        state = state.copyWith(textureId: texId);
      }
    } catch (_) {}
  }

  void _releaseShortsForWatch() {
    if (_playerService.shortsState.status != PlaybackStatus.idle ||
        _playerService.preparedShortVideoId != null) {
      unawaited(_playerService.stopShorts().catchError((_) {}));
    } else {
      unawaited(_playerService.pauseShorts().catchError((_) {}));
    }
  }

  void _resetForNewVideo(
    VideoItem video, {
    bool isOffline = false,
    bool isAudioOnly = false,
    String? localUri,
    int startPositionMs = 0,
  }) {
    _resetSponsors(clearState: false);
    _abSeek = null;
    _pendingCaptionSelection = null;
    final prevService = _playerService.state;
    if (prevService.currentVideo != null) {
      _staleCaptionTracks = prevService.captionTracks;
      _staleAvailableQualities = prevService.availableQualities;
      _staleAvailableAudioTracks = prevService.availableAudioTracks;
      _staleSelectedAudioTrack = prevService.selectedAudioTrack;
      _staleSelectedQuality = prevService.selectedQuality;
    } else {
      _clearStaleTrackReferences();
    }

    _awaitingPlayResult = true;
    _localErrorActive = false;
    _invalidateAutoNextPrefetch();
    _resolvingSelection = true;
    _playerService.supersedeWatch();

    state = KtuberPlayerState(
      status: PlaybackStatus.loading,
      currentVideo: video,
      isOffline: isOffline,
      isAudioOnlyMode: isOffline
          ? isAudioOnly
          : !state.isOffline && state.isAudioOnlyMode,
      localUri: localUri,
      position: Duration(milliseconds: startPositionMs),
      playbackRate: state.playbackRate,
      isLooping: state.isLooping,
      textureId: _playerService.textureId ?? state.textureId,
    );
  }

  void _clearStaleTrackReferences() {
    _staleCaptionTracks = const [];
    _staleAvailableQualities = const [];
    _staleAvailableAudioTracks = const [];
    _staleSelectedAudioTrack = null;
    _staleSelectedQuality = null;
  }

  void _syncFromServiceState(KtuberPlayerState serviceState) {
    if (!mounted || _resolvingSelection) return;

    final resolvedTextureId =
        serviceState.textureId ?? _playerService.textureId ?? state.textureId;

    if (_localErrorActive) {
      if (resolvedTextureId != state.textureId) {
        state = state.copyWith(textureId: resolvedTextureId);
      }
      return;
    }

    final currentId = state.currentVideo?.id;
    if (currentId == null ||
        (_awaitingPlayResult &&
            serviceState.currentVideo == null &&
            serviceState.status == PlaybackStatus.idle)) {
      if (resolvedTextureId != state.textureId) {
        state = state.copyWith(textureId: resolvedTextureId);
      }
      return;
    }

    final incomingId = serviceState.currentVideo?.id;
    if (incomingId != null && incomingId != currentId) {
      return;
    }

    if (serviceState.status == PlaybackStatus.paused &&
        !_pendingPauses.any((p) => p.generation == _playGeneration)) {
      final staleIdx = _pendingPauses.indexWhere(
        (p) => p.generation != _playGeneration && !p.consumed,
      );
      if (staleIdx != -1) {
        final token = _pendingPauses.removeAt(staleIdx);
        token.consumed = true;
        return;
      }
    }

    _observeNetworkPlayback(serviceState);
    final previousStatus = state.status;

    final hadNoTracks = state.captionTracks.isEmpty;
    final previousAttemptId = state.sourceAttemptId;
    final attemptAdvanced = serviceState.sourceAttemptId > previousAttemptId;
    final isStaleCaptions =
        _staleCaptionTracks.isNotEmpty &&
        identical(serviceState.captionTracks, _staleCaptionTracks);
    final hasCaptionMetadata =
        serviceState.hasCaptionMetadata || attemptAdvanced;
    final resolvedCaptionTracks = isStaleCaptions || !hasCaptionMetadata
        ? state.captionTracks
        : serviceState.captionTracks;
    if (resolvedCaptionTracks.isNotEmpty) _staleCaptionTracks = const [];
    final clearCaptions =
        hasCaptionMetadata &&
        resolvedCaptionTracks.isEmpty &&
        (!hadNoTracks || attemptAdvanced || state.selectedCaptionTrack != null);
    if (clearCaptions) {
      final primary = state.selectedCaptionTrack;
      if (serviceState.awaitingCaptionTracks && primary != null) {
        _pendingCaptionSelection = (primary, state.secondaryCaptionTrack);
      }
      _captionRequest++;
      _secondaryCaptionRequest++;
    }
    if (resolvedCaptionTracks.isEmpty && !serviceState.awaitingCaptionTracks) {
      _pendingCaptionSelection = null;
    }

    List<String> resolvedQualities = state.availableQualities;
    if (serviceState.availableQualities.isNotEmpty) {
      final isStaleQualities =
          _staleAvailableQualities.isNotEmpty &&
          identical(serviceState.availableQualities, _staleAvailableQualities);
      if (!isStaleQualities) {
        resolvedQualities = serviceState.availableQualities;
        _staleAvailableQualities = const [];
      }
    }

    List<AudioTrack> resolvedAudioTracks = state.availableAudioTracks;
    final isStaleAudioList =
        _staleAvailableAudioTracks.isNotEmpty &&
        identical(
          serviceState.availableAudioTracks,
          _staleAvailableAudioTracks,
        );
    if (!isStaleAudioList) {
      if (serviceState.availableAudioTracks.isNotEmpty ||
          !_awaitingPlayResult) {
        resolvedAudioTracks = serviceState.availableAudioTracks;
        _staleAvailableAudioTracks = const [];
      }
    }

    AudioTrack? resolvedAudioTrack = state.selectedAudioTrack;
    var clearSelectedAudio = false;
    if (serviceState.selectedAudioTrack != null) {
      final isStaleAudio =
          _staleSelectedAudioTrack != null &&
          identical(
            serviceState.selectedAudioTrack,
            _staleSelectedAudioTrack,
          ) &&
          (_awaitingPlayResult || resolvedAudioTracks.isEmpty);
      if (!isStaleAudio) {
        resolvedAudioTrack = serviceState.selectedAudioTrack;
        _staleSelectedAudioTrack = null;
      } else if (!_awaitingPlayResult && resolvedAudioTracks.isEmpty) {
        resolvedAudioTrack = null;
        clearSelectedAudio = true;
      }
    } else if (!_awaitingPlayResult && resolvedAudioTracks.isEmpty) {
      resolvedAudioTrack = null;
      clearSelectedAudio = true;
    }

    String? resolvedQuality = state.selectedQuality;
    if (serviceState.selectedQuality != null) {
      final qualitiesStillStale =
          _staleAvailableQualities.isNotEmpty &&
          identical(serviceState.availableQualities, _staleAvailableQualities);
      final isStaleQuality =
          _staleSelectedQuality != null &&
          serviceState.selectedQuality == _staleSelectedQuality &&
          (_awaitingPlayResult || qualitiesStillStale);
      if (!isStaleQuality) {
        resolvedQuality = serviceState.selectedQuality;
        _staleSelectedQuality = null;
      }
    }

    final surfaceChanged = serviceState.surfaceEpoch > state.surfaceEpoch;

    state = state.copyWith(
      status: serviceState.status,
      playWhenReady: serviceState.playWhenReady,
      isAudioOnlyMode: serviceState.isAudioOnlyMode,
      position: serviceState.position,
      duration: !serviceState.durationKnown
          ? Duration.zero
          : (serviceState.duration > Duration.zero
                ? serviceState.duration
                : state.duration),
      bufferPosition: serviceState.bufferPosition,
      playbackRate: serviceState.playbackRate,
      isLooping: serviceState.isLooping,
      requestedRole: serviceState.requestedRole,
      resolvedLifecycle: serviceState.resolvedLifecycle,
      isLive: serviceState.isLive,
      clearAbLoop: !state.isOffline && serviceState.showsLiveBadge,
      isDynamic: serviceState.isDynamic,
      isSeekable: serviceState.isSeekable,
      isLiveDvrEnabled: serviceState.isLiveDvrEnabled,
      durationKnown: serviceState.durationKnown,
      liveOffsetMs: serviceState.liveOffsetMs,
      clearLiveOffsetMs: serviceState.liveOffsetMs == null,
      defaultPositionMs: serviceState.defaultPositionMs,
      clearDefaultPositionMs: serviceState.defaultPositionMs == null,
      windowRevision: serviceState.windowRevision,
      sourceAttemptId: serviceState.sourceAttemptId,
      surfaceEpoch: serviceState.surfaceEpoch,
      lastErrorCode: serviceState.lastErrorCode,
      clearLastErrorCode: serviceState.lastErrorCode == null,
      errorMessage: serviceState.errorMessage,
      clearErrorMessage:
          serviceState.errorMessage == null &&
          serviceState.status != PlaybackStatus.error,
      lastDiagnostic: serviceState.lastDiagnostic,
      clearLastDiagnostic:
          serviceState.status != PlaybackStatus.error ||
          serviceState.lastDiagnostic == null,
      selectedQuality: resolvedQuality,
      selectedAudioTrack: resolvedAudioTrack,
      clearSelectedAudioTrack: clearSelectedAudio,
      availableAudioTracks: resolvedAudioTracks,
      availableQualities: resolvedQualities,
      captionTracks: resolvedCaptionTracks,
      awaitingCaptionTracks: serviceState.awaitingCaptionTracks,
      clearSelectedCaptionTrack: clearCaptions,
      captionLines: clearCaptions ? const [] : null,
      storyboardSpec: serviceState.storyboardSpec,
      clearStoryboardSpec:
          serviceState.storyboardRevoked ||
          (attemptAdvanced && serviceState.storyboardSpec == null),
      textureId: resolvedTextureId,
      isFirstFrameRendered: surfaceChanged
          ? serviceState.isFirstFrameRendered
          : (serviceState.isFirstFrameRendered ||
                (!serviceState.isLoading && state.isFirstFrameRendered)),
      videoWidth: serviceState.videoWidth > 0
          ? serviceState.videoWidth
          : state.videoWidth,
      videoHeight: serviceState.videoHeight > 0
          ? serviceState.videoHeight
          : state.videoHeight,
      lastTelemetry: serviceState.lastTelemetry ?? state.lastTelemetry,
    );

    final captionTracksChanged =
        resolvedCaptionTracks.isNotEmpty &&
        (!_sameCaptionTracks(resolvedCaptionTracks, _lastSeenCaptionTracks) ||
            serviceState.sourceAttemptId != _lastSeenCaptionAttemptId);
    if (clearCaptions) {
      _lastSeenCaptionAttemptId = serviceState.sourceAttemptId;
      _lastSeenCaptionTracks = const [];
    } else if (resolvedCaptionTracks.isNotEmpty &&
        (hadNoTracks || captionTracksChanged)) {
      _onCaptionTracksUpdated(
        resolvedCaptionTracks,
        serviceState.sourceAttemptId,
        previousAttemptId: previousAttemptId,
      );
    }

    if (state.status != PlaybackStatus.error) _applyPendingRetryPreferences();

    if (_countdown != null && state.status != PlaybackStatus.completed) {
      _revokeRecommendations();
    }

    if (state.isFirstFrameRendered) {
      final promoted =
          state.lastTelemetry?['preDecodedHit'] == true ||
          state.lastTelemetry?['standbyBufferingHit'] == true;
      if (promoted && _startupWorkTimer != null) {
        final generation = _playGeneration;
        if (_queuedStartupGeneration != generation) {
          _queuedStartupGeneration = generation;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _runStartupWork(currentId, generation);
          });
        }
      } else {
        _runStartupWork(currentId, _playGeneration);
      }
      _maybePrefetchAutoNext();
      if (state.isPlaying &&
          !state.isOffline &&
          !state.showsLiveBadge &&
          state.durationKnown &&
          state.duration > const Duration(seconds: 25)) {
        final remaining = state.duration - state.position;
        if (remaining >= Duration.zero &&
            remaining <= const Duration(seconds: 20)) {
          warmUpNextStandby(fromEndWindow: true);
        }
      }
    }

    _maybeRecordHistory();

    final confirmed = _confirmedProgressForCurrentVideo;
    final due =
        confirmed != null &&
        ((confirmed.position - _lastSaved).abs() >=
                const Duration(seconds: 20) ||
            confirmed.duration != _lastSavedDuration);
    final paused =
        state.status == PlaybackStatus.paused &&
        previousStatus != PlaybackStatus.paused;
    if ((state.isPlaying && due) || paused) {
      _saveProgress();
    }

    _refreshSponsors();
    if (state.status == PlaybackStatus.paused ||
        (state.isPlaying && !_maybeSeekToAbLoopStart())) {
      _updateSponsorPlayback();
    }
    if (!state.isPlaying &&
        state.status != PlaybackStatus.paused &&
        state.sponsorSkipOffer != null) {
      state = state.copyWith(clearSponsorOffer: true);
    }
    if (serviceState.status == PlaybackStatus.completed &&
        previousStatus != PlaybackStatus.completed) {
      handlePlaybackCompleted();
    }
  }

  static int? _parseQualityHeight(String? label) {
    if (label == null) return null;
    final parsed = KtuberPlayerService.parseMaxHeight(label);
    return parsed > 0 ? parsed : null;
  }

  Future<({bool preferVietnameseAudio, int? preferredQualityHeight})?>
  _resolvePlaybackDefaults({bool offline = false}) async {
    if (!_ref.read(settingsProvider.notifier).isReady) {
      await _ref.read(settingsProvider.notifier).ready;
    }
    if (!mounted) return null;
    bool metered = false;
    if (!offline) {
      final cached = _pipController.cachedMeteredNetwork;
      if (cached != null) {
        metered = cached;
      } else {
        for (var attempt = 0; attempt < 2; attempt++) {
          final revBefore = _pipController.connectivityRevision;
          final result = await _pipController.isMeteredNetworkWithRevision();
          if (!mounted) return null;
          metered = result.metered;
          if (result.revision == _pipController.connectivityRevision &&
              revBefore == _pipController.connectivityRevision) {
            break;
          }
        }
      }
    }
    final settings = _ref.read(settingsProvider);
    return (
      preferVietnameseAudio: settings.prioritizeVietnameseDub,
      preferredQualityHeight: offline
          ? null
          : _parseQualityHeight(
              metered
                  ? settings.defaultCellularQuality
                  : settings.defaultWifiQuality,
            ),
    );
  }

  Future<void> prefetchPointerDown(VideoItem video) async {
    final id = video.id.trim();
    if (!mounted || id.isEmpty) return;
    final generation = ++_prefetchGeneration;
    if (state.currentVideo?.id == id) return;

    try {
      final defaults = await _resolvePlaybackDefaults();
      if (!mounted || defaults == null || generation != _prefetchGeneration) {
        return;
      }
      final role = KtuberPlayerService.resolvePlaybackRole(video);
      final key = (
        id,
        role,
        defaults.preferVietnameseAudio,
        defaults.preferredQualityHeight,
      );
      final now = DateTime.now();
      if (_lastPointerPrefetch == key &&
          now.difference(_lastPrefetchAt!) < _prefetchDedupeWindow) {
        return;
      }
      _lastPointerPrefetch = key;
      _lastPrefetchAt = now;
      await _playerService.prefetchPointerDown(
        id,
        role: role,
        preferVietnameseAudio: defaults.preferVietnameseAudio,
        preferredQualityHeight: defaults.preferredQualityHeight,
      );
    } catch (_) {}
  }

  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) => _prefetchWatch(
    videos,
    precacheFirst: precacheFirst,
    deduplicate: deduplicate,
    visible: true,
  );

  Future<bool> prefetchRelatedCandidates(List<VideoItem> videos) {
    if (!mounted ||
        state.currentVideo == null ||
        !state.isFirstFrameRendered ||
        state.isOffline ||
        state.isAudioOnlyMode ||
        state.status == PlaybackStatus.error ||
        state.status == PlaybackStatus.idle ||
        _ref.read(playbackOwnerProvider) == PlaybackOwner.shorts ||
        !_ref.read(playerExpandedProvider)) {
      return Future.value(false);
    }
    final currentId = state.currentVideo?.id.trim();
    final filtered = <String, VideoItem>{};
    for (final video in videos) {
      final id = video.id.trim();
      if (id.isEmpty || id == currentId) continue;
      filtered.putIfAbsent(id, () => video);
      if (filtered.length == 2) break;
    }
    if (filtered.isEmpty) return Future.value(false);
    final ordered = filtered.values.toList();
    final hint = _autoNextHint;
    if (hint != null && hint.expires.isAfter(DateTime.now())) {
      final autoIdx = ordered.indexWhere((v) => hint.ids.contains(v.id.trim()));
      if (autoIdx > 0) {
        final autoVideo = ordered.removeAt(autoIdx);
        ordered.insert(0, autoVideo);
      }
    }
    final firstId = ordered.first.id.trim();
    final autoNextFresh = _isStandbyFreshFor(firstId);
    final relatedHint = _relatedStandbyHint;
    final orderedIds = ordered.map((v) => v.id.trim()).toSet();
    final relatedFresh =
        relatedHint != null &&
        identical(_ref.read(watchStandbyCandidatesProvider), relatedHint) &&
        relatedHint.expires.isAfter(DateTime.now()) &&
        relatedHint.ids.length == orderedIds.length &&
        relatedHint.ids.containsAll(orderedIds);
    if (relatedFresh) return Future.value(true);
    if (autoNextFresh &&
        _history.isReady &&
        _history.getResumePosition(firstId) > Duration.zero) {
      return Future.value(true);
    }
    return _prefetchWatch(
      ordered,
      precacheFirst: true,
      deduplicate: autoNextFresh,
      visible: true,
      allowWhenExpanded: true,
    );
  }

  Future<bool> _prefetchWatch(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
    required bool visible,
    bool allowWhenExpanded = false,
  }) async {
    if (!mounted) return false;
    final generation = _prefetchGeneration;
    final revision = _autoNextRevision;
    final playGeneration = _playGeneration;
    final metadataEpoch = _metadataEpoch;
    final privacyRevision = _privacyRevision;
    final countryRevision = _countryRevision;
    bool relatedAllowed() =>
        playGeneration == _playGeneration &&
        metadataEpoch == _metadataEpoch &&
        privacyRevision == _privacyRevision &&
        countryRevision == _countryRevision &&
        state.isFirstFrameRendered &&
        !state.isOffline &&
        !state.isAudioOnlyMode &&
        state.status != PlaybackStatus.error &&
        state.status != PlaybackStatus.idle &&
        _ref.read(playerExpandedProvider) &&
        _ref.read(playbackOwnerProvider) != PlaybackOwner.shorts;
    bool stillCurrent() =>
        mounted &&
        generation == _prefetchGeneration &&
        (visible || revision == _autoNextRevision) &&
        (!allowWhenExpanded || relatedAllowed());
    final roles = <String, String>{};
    for (final video in videos) {
      final id = video.id.trim();
      if (id.isEmpty) continue;
      roles.putIfAbsent(
        id,
        () => KtuberPlayerService.resolvePlaybackRole(video),
      );
      if (roles.length == 2) break;
    }
    if (roles.isEmpty) return false;

    try {
      final defaults = await _resolvePlaybackDefaults();
      if (defaults == null || !stillCurrent()) return false;
      if (precacheFirst && !_history.isReady) await _history.ready;
      if (!stillCurrent()) return false;
      if (visible && roles.length > 1) roles.remove(state.currentVideo?.id);
      final firstId = roles.keys.first;
      final first = videos.firstWhere((item) => item.id.trim() == firstId);
      final expanded = _ref.read(playerExpandedProvider);
      final prepareVisible =
          visible &&
          precacheFirst &&
          roles[firstId] == 'watch' &&
          state.currentVideo?.id != firstId &&
          !state.isAudioOnlyMode &&
          (!expanded || allowWhenExpanded);
      final prepareAutoNext =
          !visible &&
          precacheFirst &&
          roles[firstId] == 'watch' &&
          state.currentVideo?.id != firstId &&
          !state.isAudioOnlyMode &&
          !state.isOffline &&
          state.isFirstFrameRendered &&
          _ref.read(playerExpandedProvider) &&
          _ref.read(playbackOwnerProvider) != PlaybackOwner.shorts;
      final prepare = prepareVisible || prepareAutoNext;
      final resumeMs = (prepareVisible || (prepareAutoNext && _history.isReady))
          ? _history.getResumePosition(firstId).inMilliseconds
          : 0;
      final secondId = roles.length == 2 ? roles.keys.last : null;
      final second =
          prepareVisible &&
              state.currentVideo == null &&
              secondId != null &&
              roles[secondId] == 'watch' &&
              _history.getResumePosition(secondId) == Duration.zero
          ? videos.firstWhere((item) => item.id.trim() == secondId)
          : null;
      final accepted = await _playerService.prefetchWatchCandidates(
        roles.keys.toList(),
        roles: roles,
        standbyMetadata: prepare
            ? {
                'videoId': firstId,
                if (resumeMs > 0) 'startPositionMs': '$resumeMs',
                'title': first.title,
                'author': first.author,
                'thumbnailUrl': first.thumbnailUrl,
                if (second != null) ...{
                  'secondaryVideoId': second.id.trim(),
                  'secondaryTitle': second.title,
                  'secondaryAuthor': second.author,
                  'secondaryThumbnailUrl': second.thumbnailUrl,
                },
              }
            : null,
        preferVietnameseAudio: defaults.preferVietnameseAudio,
        preferredQualityHeight: defaults.preferredQualityHeight,
        precacheFirst: precacheFirst,
        deduplicate: deduplicate,
      );
      if (!accepted || !stillCurrent()) return false;
      if (visible) {
        final hint = prepare
            ? (
                ids: {firstId, if (second != null) second.id.trim()},
                expires: DateTime.now().add(_watchStandbyTtl),
              )
            : null;
        if (allowWhenExpanded) _relatedStandbyHint = hint;
        _ref.read(watchStandbyCandidatesProvider.notifier).state = hint;
      } else if (prepareAutoNext) {
        _autoNextHint = (
          ids: {firstId},
          expires: DateTime.now().add(_watchStandbyTtl),
        );
        _ref.read(watchStandbyCandidatesProvider.notifier).state =
            _autoNextHint;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  void _invalidateAutoNextPrefetch({
    bool keepDedupe = false,
    bool clearAllHints = false,
  }) {
    _autoNextRevision++;
    _autoNextInFlight = false;
    _autoNextRetryTimer?.cancel();
    _autoNextRetryTimer = null;
    if (!keepDedupe) _autoNextPrefetched = false;
    _autoNextRejectionRetries = 0;
    _endWindowWarmAttempted = null;
    final currentHint = _ref.read(watchStandbyCandidatesProvider);
    if (clearAllHints ||
        (_autoNextHint != null && identical(currentHint, _autoNextHint)) ||
        (_relatedStandbyHint != null &&
            identical(currentHint, _relatedStandbyHint))) {
      _ref.read(watchStandbyCandidatesProvider.notifier).state = null;
    }
    _autoNextHint = null;
    _relatedStandbyHint = null;
  }

  bool _isStandbyFreshFor(String candidateId) {
    final hint = _autoNextHint;
    final current = _ref.read(watchStandbyCandidatesProvider);
    return hint != null &&
        identical(current, hint) &&
        hint.ids.contains(candidateId) &&
        hint.expires.isAfter(DateTime.now());
  }

  List<VideoItem> _collectAutoNextCandidates() {
    final currentId = state.currentVideo?.id.trim();
    if (currentId == null || currentId.isEmpty) return const [];
    final candidates = <String, VideoItem>{};
    for (final candidate in _nextCandidates(state, _order)) {
      final video = switch (candidate) {
        _LinkedPage() => null,
        _QueuedNext(:final entry) =>
          entry.localPath == null && !entry.isAudioOnly ? entry.video : null,
        _Recommendation(:final video) =>
          _autoplayCancelledGen == _playGeneration ? null : video,
      };
      if (video == null) continue;
      final id = video.id.trim();
      if (id.isEmpty || id == currentId) continue;
      candidates.putIfAbsent(id, () => video);
      if (candidates.length == 2) break;
    }
    return candidates.values.toList();
  }

  void _maybePrefetchAutoNext({bool deduplicate = true}) {
    if (!mounted ||
        state.isOffline ||
        state.isAudioOnlyMode ||
        !_canAutoAdvance ||
        _autoNextPrefetched ||
        _autoNextRetryTimer != null ||
        !state.isFirstFrameRendered ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    final candidates = _collectAutoNextCandidates();
    if (candidates.isEmpty) return;

    _autoNextPrefetched = true;
    unawaited(
      _dispatchAutoNextPrefetch(
        candidates: candidates,
        generation: _playGeneration,
        statusAtDispatch: state.status,
        deduplicate: deduplicate,
      ),
    );
  }

  void warmUpNextStandby({
    bool fromControls = false,
    bool fromEndWindow = false,
  }) {
    if (!mounted ||
        state.isOffline ||
        state.isAudioOnlyMode ||
        !_canAutoAdvance ||
        !state.isFirstFrameRendered ||
        !_ref.read(playerExpandedProvider) ||
        _autoNextInFlight ||
        _autoNextRetryTimer != null) {
      return;
    }
    if (state.status != PlaybackStatus.playing &&
        state.status != PlaybackStatus.completed) {
      return;
    }
    final now = DateTime.now();
    if (fromControls &&
        _lastControlsWarmAt != null &&
        now.difference(_lastControlsWarmAt!) < _controlsWarmThrottle) {
      return;
    }
    if (fromEndWindow) {
      final currentHint = _ref.read(watchStandbyCandidatesProvider);
      if (currentHint != null &&
          !identical(currentHint, _autoNextHint) &&
          currentHint.expires.isAfter(now)) {
        return;
      }
    }
    final candidates = _collectAutoNextCandidates();
    if (candidates.isEmpty) return;
    final first = candidates.first;
    if (KtuberPlayerService.resolvePlaybackRole(first) != 'watch') return;
    final firstId = first.id.trim();
    if (_isStandbyFreshFor(firstId)) return;
    if (fromEndWindow) {
      final attemptKey = (_playGeneration, firstId);
      if (_endWindowWarmAttempted == attemptKey) return;
      _endWindowWarmAttempted = attemptKey;
    }
    if (!fromControls && _autoNextRejectionRetries >= 2) return;

    if (fromControls) {
      _lastControlsWarmAt = now;
      _autoNextRejectionRetries = 0;
    }
    _autoNextRevision++;
    _autoNextPrefetched = true;
    unawaited(
      _dispatchAutoNextPrefetch(
        candidates: candidates,
        generation: _playGeneration,
        statusAtDispatch: state.status,
        deduplicate: false,
      ),
    );
  }

  Future<void> _dispatchAutoNextPrefetch({
    required List<VideoItem> candidates,
    required int generation,
    required PlaybackStatus statusAtDispatch,
    bool deduplicate = true,
  }) async {
    final prefetchGeneration = _prefetchGeneration;
    final revision = _autoNextRevision;
    _autoNextInFlight = true;
    bool accepted = false;
    try {
      accepted = await _prefetchWatch(
        candidates,
        visible: false,
        deduplicate: deduplicate,
      );
    } finally {
      if (revision == _autoNextRevision) _autoNextInFlight = false;
    }
    if (!mounted ||
        generation != _playGeneration ||
        revision != _autoNextRevision ||
        prefetchGeneration != _prefetchGeneration) {
      return;
    }
    if (!accepted &&
        (statusAtDispatch == PlaybackStatus.loading ||
            state.status == PlaybackStatus.loading ||
            state.status == PlaybackStatus.playing) &&
        _autoNextRejectionRetries < 2) {
      _autoNextRejectionRetries++;
      _autoNextPrefetched = false;
      if (state.status == PlaybackStatus.playing &&
          state.isFirstFrameRendered) {
        if (statusAtDispatch == PlaybackStatus.loading &&
            _autoNextRejectionRetries == 1) {
          _maybePrefetchAutoNext(deduplicate: deduplicate);
        } else {
          _autoNextRetryTimer?.cancel();
          _autoNextRetryTimer = Timer(const Duration(seconds: 2), () {
            _autoNextRetryTimer = null;
            if (mounted &&
                generation == _playGeneration &&
                revision == _autoNextRevision &&
                !_autoNextPrefetched &&
                state.status == PlaybackStatus.playing &&
                state.isFirstFrameRendered) {
              _maybePrefetchAutoNext(deduplicate: deduplicate);
            }
          });
        }
      }
    }
  }

  static final RegExp _uriSchemeRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  static String? _normalizeOfflineLocalUri(String rawLocal) {
    final lower = rawLocal.toLowerCase();
    if (lower.startsWith('file:/')) {
      return rawLocal;
    }
    if (lower.startsWith('content://')) {
      final parsed = Uri.tryParse(rawLocal);
      if (parsed == null || parsed.authority.isEmpty) {
        return null;
      }
      return rawLocal;
    }
    if (_uriSchemeRegex.hasMatch(rawLocal)) {
      return null;
    }
    return Uri.file(rawLocal).toString();
  }

  Future<void> playOfflineVideo({
    required VideoItem video,
    bool isAudioOnly = false,
    String? localPath,
    String? localUri,
    int? startPositionMs,
  }) {
    final path = localUri?.trim().isNotEmpty == true
        ? localUri
        : localPath ?? '';
    if (startPositionMs == null) _playerService.markWatchTap(video.id);
    _queue.playSingle(video, localPath: path, isAudioOnly: isAudioOnly);
    return _playEntry(_order.current!, startPositionMs: startPositionMs);
  }

  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) {
    if (localUri == null && startPositionMs == null) {
      _playerService.markWatchTap(video.id);
    }
    _queue.playSingle(
      video,
      localPath: localUri?.trim().isNotEmpty == true ? localUri : null,
    );
    return _playEntry(_order.current!, startPositionMs: startPositionMs);
  }

  Future<void> playRelatedVideo(VideoItem video) {
    final order = _order;
    if (order.hasNext ||
        (order.items.length > 1 &&
            (order.sourceType == QueueSourceType.custom ||
                order.sourceType == QueueSourceType.playlist))) {
      final entry = _queue.playNowPreservingQueue(video);
      return identical(entry, order.current)
          ? Future.value()
          : _selectQueueEntry(entry);
    }
    return playVideo(video);
  }

  (int, String?)? get _playlistFetchOwner {
    if (_ref.read(incognitoModeProvider)) return null;
    try {
      return _innertubeClient.isAuthenticated
          ? _ref.read(authProvider).ownerKey
          : null;
    } catch (_) {
      return null;
    }
  }

  (int, String?)? _playlistOwner(String? id) {
    if (id == null) return null;
    final owner = _ref.read(authProvider).ownerKey;
    if (owner == null) return null;
    if (id == 'watch_later' || id == 'liked_videos') return owner;
    final cached = _ref
        .read(userPlaylistsProvider)
        .where((list) => list.id == id)
        .firstOrNull;
    if (cached == null) return _playlistFetchOwner;
    return cached.isRemote || cached.remoteVideoIds.isNotEmpty ? owner : null;
  }

  Future<void> playPlaylist(
    List<VideoItem> videos, {
    int startIndex = 0,
    bool shuffle = false,
    String? title,
    String? playlistId,
  }) {
    final owner = _playlistOwner(playlistId);
    return playQueue(
      [
        for (final video in videos)
          QueueEntry(video: video, playlistTitle: title, ownerKey: owner),
      ],
      startIndex: startIndex,
      shuffle: shuffle,
      title: title,
      source: QueueSourceType.playlist,
    );
  }

  Future<void> playQueue(
    List<QueueEntry> items, {
    required QueueSourceType source,
    int startIndex = 0,
    bool shuffle = false,
    String? title,
  }) {
    if (items.isEmpty) return Future.value();
    _queue.playList(
      items,
      startIndex: startIndex,
      shuffle: shuffle,
      sourceTitle: title,
      sourceType: source,
    );
    return _selectQueueEntry(_order.current!);
  }

  Future<void> _selectQueueEntry(QueueEntry entry) {
    _playerService.markWatchTap(entry.video.id);
    return _playEntry(entry);
  }

  Future<void> playLinkedVideo(
    String id,
    Duration start, {
    bool liveHint = false,
    String? playlistId,
    int? playlistIndex,
  }) {
    final owner = playlistId == null ? null : _playlistFetchOwner;
    final entry = QueueEntry(
      ownerKey: owner,
      video: VideoItem(
        id: id,
        title: 'Video · $id',
        author: '',
        duration: liveHint ? 'LIVE' : '',
        thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      ),
    );
    _queue.playList([entry], sourceType: QueueSourceType.single);
    final playback = _playEntry(entry, startPositionMs: start.inMilliseconds);
    if (playlistId != null) {
      unawaited(_attachLinkedPlaylist(playlistId, playlistIndex, id, owner));
    }
    return playback;
  }

  Future<void> _attachLinkedPlaylist(
    String playlistId,
    int? index,
    String videoId,
    (int, String?)? owner,
  ) async {
    final generation = _playGeneration;
    final initialQueue = _order;
    final epoch = _metadataEpoch;
    final country = _ref.read(requestCountryProvider);
    bool ownsPlayback() =>
        mounted &&
        generation == _playGeneration &&
        epoch == _metadataEpoch &&
        identical(_order, initialQueue) &&
        (owner == null || _ref.read(authProvider).ownerKey == owner) &&
        state.currentVideo?.id == videoId &&
        _ref.read(playbackOwnerProvider) == PlaybackOwner.watch;

    final source = _ref.read(playlistProvider(playlistId).notifier);
    final list = await source.resolveLink(
      index: index,
      videoId: videoId,
      stillCurrent: ownsPlayback,
    );
    if (list == null || !ownsPlayback()) return;
    final anchor = list.linkedIndex(index, videoId);
    if (anchor == null) return;
    _queue.playList(
      [
        for (final video in list.videos)
          QueueEntry(video: video, playlistTitle: list.title, ownerKey: owner),
      ],
      startIndex: anchor,
      sourceTitle: list.title,
      linkedPlaylist: source.cursorFor(list, country),
    );
  }

  Future<void> _playEntry(
    QueueEntry entry, {
    int? startPositionMs,
    bool forceRefresh = false,
    bool preserveTrackPrefs = false,
  }) async {
    _linkedAutoAdvanceGeneration++;
    _clearAutoplayTimer();
    _autoplayCancelledGen = null;
    if (_sleepAtEnd && entry.video.id != state.currentVideo?.id) {
      setSleepTimer(null);
    }
    _saveProgress();
    _cancelNetworkRecovery();
    if (!preserveTrackPrefs) {
      _networkPlayback = PlaybackRecovery(_ref);
      _privatePlayback = _ref.read(incognitoModeProvider);
      _fixedQuality = false;
    }
    _recoveryRevoked = false;
    _cancelStartupWork();
    _prefetchGeneration++;
    _metadataEpoch++;
    final generation = ++_playGeneration;
    _userPauseIntent = false;
    _historyRecordedGeneration = null;
    _hasConfirmedPresentation = false;
    _lastSeenCaptionAttemptId = -1;
    _lastSeenCaptionTracks = const [];
    if (!preserveTrackPrefs) {
      _explicitQualityLabel = null;
      _explicitAudioLanguageCode = null;
      _pendingRetryQualityLabel = null;
      _pendingRetryAudioLanguageCode = null;
    }
    _ref.read(playbackOwnerProvider.notifier).state = PlaybackOwner.watch;
    _pipController.bumpLifecycleRevision();
    _releaseShortsForWatch();
    final video = entry.video;
    final localUri = entry.localPath;
    final offline = localUri != null;
    final live = !offline && video.isLive;
    final rawLocal = localUri?.trim() ?? '';
    final resolvedLocalUri = rawLocal.isEmpty
        ? null
        : _normalizeOfflineLocalUri(rawLocal);
    _requestedStartPositionMs = live ? 0 : (startPositionMs ?? 0);
    _resetForNewVideo(
      video,
      isOffline: offline,
      isAudioOnly: entry.isAudioOnly,
      localUri: resolvedLocalUri,
      startPositionMs: _requestedStartPositionMs,
    );
    _lastSaved = Duration.zero;
    _lastSavedDuration = Duration.zero;
    if (offline && resolvedLocalUri == null) {
      _awaitingPlayResult = false;
      _resolvingSelection = false;
      _localErrorActive = true;
      await _playerService.stop().catchError((_) => false);
      if (!mounted || generation != _playGeneration) return;
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Đường dẫn tệp ngoại tuyến không hợp lệ',
      );
      return;
    }

    final defaultsFuture = _resolvePlaybackDefaults(offline: offline);
    final initFuture = _playerService.initialize();
    final historyFuture =
        (startPositionMs == null && !live && !_history.isReady)
        ? _history.ready
        : null;
    await Future.wait([initFuture, ?historyFuture, defaultsFuture]);
    if (!mounted || generation != _playGeneration) return;
    if (startPositionMs == null && !live) {
      startPositionMs = _history.getResumePosition(video.id).inMilliseconds;
      _requestedStartPositionMs = startPositionMs;
    }
    try {
      final defaults = await defaultsFuture;
      if (defaults == null || generation != _playGeneration) return;

      if (!offline) {
        _startupWorkTimer = Timer(
          const Duration(milliseconds: 300),
          () => _runStartupWork(video.id, generation),
        );
      }
      _resolvingSelection = false;
      final shouldAutoPlay =
          !_userPauseIntent &&
          _ref.read(playbackOwnerProvider) != PlaybackOwner.shorts;
      _startupQuality = defaults.preferredQualityHeight;
      _preferVietnamese = defaults.preferVietnameseAudio;
      _playerService.nextWatchAttempt = (
        privatePlayback: _privatePlayback,
        networkRetries: 0,
        audioLanguage: null,
        fixedQuality: false,
      );
      _networkPlayback.markDispatched();
      await _playerService.playVideoById(
        video,
        preferredQualityHeight: defaults.preferredQualityHeight,
        localUri: resolvedLocalUri,
        isAudioOnly: entry.isAudioOnly,
        autoPlay: shouldAutoPlay,
        forceRefresh: offline ? false : forceRefresh,
        startPositionMs: live ? 0 : startPositionMs ?? 0,
        preferVietnameseAudio: defaults.preferVietnameseAudio,
      );

      if (!mounted || generation != _playGeneration) return;
      _awaitingPlayResult = false;
      final playback = _playerService.state;
      final speed = _ref.read(settingsProvider).defaultPlaybackSpeed;
      final lifecycle = playback.resolvedLifecycle;
      final vod =
          offline ||
          lifecycle == 'VOD' ||
          lifecycle == 'LIVE_ARCHIVED' ||
          (!live && lifecycle == 'UNKNOWN' && !playback.isLive);
      if (vod &&
          playback.status != PlaybackStatus.error &&
          playback.playbackRate != speed) {
        unawaited(setSpeed(speed));
      }

      if (offline && _playerService.state.status != PlaybackStatus.error) {
        state = state.copyWith(selectedQuality: 'Offline');
      }
      _syncFromServiceState(_playerService.state);
      if (_ref.read(appLifecycleStateProvider) == AppLifecycleState.paused) {
        await _checkBackgroundPlay();
      }
    } catch (e) {
      if (!mounted || generation != _playGeneration) return;
      _awaitingPlayResult = false;
      _resolvingSelection = false;
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  int? _queuedStartupGeneration;

  void _cancelStartupWork() {
    _startupWorkTimer?.cancel();
    _startupWorkTimer = null;
  }

  void _runStartupWork(String videoId, int generation) {
    if (!mounted ||
        generation != _playGeneration ||
        _startupWorkTimer == null ||
        state.currentVideo?.id != videoId) {
      return;
    }
    _cancelStartupWork();
    unawaited(_loadWatchNextInBackground(videoId, generation));
    _maybeRecordHistory();
  }

  void _maybeRecordHistory() {
    final video = state.currentVideo;
    if (!mounted ||
        video == null ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    final confirmedPosition = _confirmedProgressForCurrentVideo?.position;
    final progressedPastStart =
        confirmedPosition != null &&
        confirmedPosition.inMilliseconds > _requestedStartPositionMs;
    final confirmedVideo = state.isFirstFrameRendered || progressedPastStart;
    final confirmedAudio =
        state.isAudioOnlyMode && (state.isPlaying || progressedPastStart);
    if (!confirmedVideo && !confirmedAudio) return;
    _hasConfirmedPresentation = true;
    if (_historyRecordedGeneration == _playGeneration) return;
    _historyRecordedGeneration = _playGeneration;
    if (_privatePlayback) return;
    _history.recordHistory(video);
    if (!state.isOffline) {
      _historyReporter.onPlaybackStarted(
        video.id,
        positionMs:
            confirmedPosition?.inMilliseconds ?? _requestedStartPositionMs,
        durationMs: state.duration.inMilliseconds,
      );
    }
    if (state.status == PlaybackStatus.paused ||
        progressedPastStart ||
        (confirmedPosition != null &&
            confirmedPosition >= const Duration(seconds: 5))) {
      _saveProgress();
    }
  }

  void _applyPendingRetryPreferences() {
    final pendingQuality = _pendingRetryQualityLabel;
    if (pendingQuality != null && state.availableQualities.isNotEmpty) {
      _pendingRetryQualityLabel = null;
      if (state.availableQualities.contains(pendingQuality)) {
        if (state.selectedQuality != pendingQuality || _fixedQuality) {
          unawaited(setQuality(pendingQuality, fixedMode: _fixedQuality));
        }
      } else {
        _explicitQualityLabel = null;
      }
    }

    final pendingAudioLang = _pendingRetryAudioLanguageCode?.toLowerCase();
    if (pendingAudioLang != null && state.availableAudioTracks.isNotEmpty) {
      _pendingRetryAudioLanguageCode = null;
      final match = state.availableAudioTracks
          .where(
            (t) => t.effectiveLanguageCode?.toLowerCase() == pendingAudioLang,
          )
          .firstOrNull;
      if (match != null) {
        if (state.selectedAudioTrack?.id != match.id) {
          unawaited(setAudioTrack(match));
        }
      } else {
        _explicitAudioLanguageCode = null;
        if (state.selectedAudioTrack?.effectiveLanguageCode?.toLowerCase() ==
            pendingAudioLang) {
          state = state.copyWith(clearSelectedAudioTrack: true);
        }
      }
    }
  }

  static bool _sameCaptionTracks(List<CaptionTrack> a, List<CaptionTrack> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _onCaptionTracksUpdated(
    List<CaptionTrack> tracks,
    int attemptId, {
    required int previousAttemptId,
  }) {
    _lastSeenCaptionAttemptId = attemptId;
    _lastSeenCaptionTracks = tracks;
    final pending = _pendingCaptionSelection;
    _pendingCaptionSelection = null;
    final currentTrack = state.selectedCaptionTrack ?? pending?.$1;
    final secondary = state.secondaryCaptionTrack ?? pending?.$2;
    if (currentTrack != null) {
      final compatible = currentTrack.refreshedFrom(tracks);
      final reload = pending != null || attemptId != previousAttemptId;
      if (reload || compatible != currentTrack) {
        unawaited(_loadCaptions(compatible));
      }
      if (compatible != null && secondary != null) {
        final updated = secondary.refreshedFrom(tracks);
        if (reload || updated != secondary) {
          unawaited(selectSecondaryCaption(updated));
        }
      }
      return;
    }
    final settings = _ref.read(settingsProvider);
    if (settings.captionsEnabled && state.captionError == null) {
      unawaited(
        _loadCaptions(
          CaptionTrack.preferred(tracks, settings.captionLanguageCode),
        ),
      );
    }
  }

  bool get watchNextFailed => _watchNextErrorEpoch == _metadataEpoch;

  Future<void> retryWatchNext() async {
    final id = state.currentVideo?.id;
    if (id == null || !watchNextFailed) return;
    _watchNextErrorEpoch = null;
    state = state.copyWith(clearWatchNextData: true);
    await _loadWatchNextInBackground(id, _playGeneration);
  }

  _MetadataOwner get _metadataOwner => (
    metadataEpoch: _metadataEpoch,
    currentVideoId: state.currentVideo?.id,
    authOwnerKey: _ref.read(authProvider).ownerKey,
    privacyRevision: _privacyRevision,
    countryRevision: _countryRevision,
  );

  void _invalidateWatchMetadata() {
    _metadataEpoch++;
    _revokeRecommendations();
    _watchNextErrorEpoch = null;
    if (state.watchNextData != null) {
      state = state.copyWith(clearWatchNextData: true);
    }
    _queue.clearLinkedPlaylist();
  }

  void _reloadWatchMetadata() {
    final video = state.currentVideo;
    if (video != null && !state.isOffline) {
      unawaited(_loadWatchNextInBackground(video.id, _playGeneration));
    }
  }

  void _recommendationsUpdated(_MetadataOwner owner) {
    if (!mounted || owner != _metadataOwner) return;
    if (_countdown != null && _ownedRecommendation() == null) {
      _revokeRecommendations();
    }
    _maybePrefetchAutoNext();
    if (_countdown == null && _canCountDown && owner == _metadataOwner) {
      final next = _automaticNext;
      if (next is _Recommendation) _startCountdown(next.video);
    }
  }

  InnertubeClient get _watchClient {
    if (_privatePlayback && !_ref.read(incognitoModeProvider)) {
      return _innertubeClient.anonymousSession();
    }
    return _innertubeClient;
  }

  Future<void> _loadWatchNextInBackground(
    String videoId,
    int generation,
  ) async {
    final owner = _metadataOwner;
    if (generation != _playGeneration || videoId != owner.currentVideoId) {
      return;
    }
    final attempt = _metadataRecovery.begin();
    try {
      final watchNext = await _watchClient.fetchWatchNext(videoId);
      if (!mounted || owner != _metadataOwner) return;
      _watchNextErrorEpoch = null;
      state = state.copyWith(watchNextData: watchNext);
      if (!_privatePlayback && watchNext.likeStatus != null) {
        _ref
            .read(videoRatingProvider.notifier)
            .syncFromWatchNext(
              videoId,
              watchNext.likeStatus,
              video: state.currentVideo,
            );
      }
      if (!_privatePlayback &&
          watchNext.isSubscribed == true &&
          watchNext.channelId.isNotEmpty) {
        _ref.read(localSubscribedIdsProvider.notifier).syncKnownSubscribedIds({
          watchNext.channelId,
        });
      }
      _recommendationsUpdated(owner);
    } catch (e) {
      if (!mounted || owner != _metadataOwner) return;
      attempt.failed(
        e,
        retryWatchNext,
        when: () => mounted && owner == _metadataOwner && watchNextFailed,
      );
      _watchNextErrorEpoch = owner.metadataEpoch;
      state = state.copyWith(
        watchNextData: WatchNextResponse(
          videoId: videoId,
          title: '',
          description: '',
          channelId: '',
          channelTitle: '',
          relatedError: e.toString(),
        ),
      );
    }
  }

  Future<void> loadMoreRelated() async {
    final owner = _metadataOwner;
    final current = state.watchNextData;
    if (current == null ||
        current.loadingRelated ||
        state.currentVideo?.id != current.videoId) {
      return;
    }
    final token = current.relatedContinuationToken;
    if (token == null && current.relatedError == null) return;
    final generation = _playGeneration;
    state = state.copyWith(watchNextData: current.withRelated(loading: true));
    if (token == null) {
      return _loadWatchNextInBackground(current.videoId, generation);
    }
    final attempt = _metadataRecovery.begin();
    try {
      final next = await _watchClient.getRelatedVideosPage(
        current.videoId,
        continuation: token,
      );
      if (!mounted || owner != _metadataOwner) return;
      final page = PagedResult(
        items: current.relatedVideos,
        continuationToken: token,
      ).append(next, (v) => v.id);
      state = state.copyWith(watchNextData: current.withRelated(page: page));
      _recommendationsUpdated(owner);
    } catch (e) {
      if (mounted && owner == _metadataOwner) {
        attempt.failed(
          e,
          loadMoreRelated,
          when: () =>
              mounted &&
              owner == _metadataOwner &&
              state.watchNextData?.relatedContinuationToken == token,
        );
        state = state.copyWith(
          watchNextData: current.withRelated(error: e.toString()),
        );
      }
    }
  }

  void _restoreCaptions() {
    if (state.captionTracks.isEmpty ||
        state.selectedCaptionTrack != null ||
        state.captionError != null ||
        state.currentVideo == null) {
      return;
    }
    final settings = _ref.read(settingsProvider);
    if (settings.captionsEnabled) {
      unawaited(
        _loadCaptions(
          CaptionTrack.preferred(
            state.captionTracks,
            settings.captionLanguageCode,
          ),
        ),
      );
    }
  }

  Future<void> selectCaptionTrack(CaptionTrack? track) {
    final pending = _loadCaptions(track);
    _ref
        .read(settingsProvider.notifier)
        .setCaptions(track != null, languageCode: track?.languageCode);
    return pending;
  }

  Future<List<CaptionLine>> loadTranscript(CaptionTrack track) =>
      _loadCachedCaptionLines(
        state.currentVideo?.id,
        state.sourceAttemptId,
        track,
      );

  Future<List<CaptionLine>> _loadCachedCaptionLines(
    String? id,
    int attempt,
    CaptionTrack track,
  ) {
    final key = (id, attempt, track.url);
    final pending =
        _captions.remove(key) ??
        Future.sync(() => _innertubeClient.fetchCaptionLines(track.url));
    _captions[key] = pending;
    if (_captions.length > 12) _captions.remove(_captions.keys.first);
    return pending.then(
      (lines) {
        if (lines.isEmpty && identical(_captions[key], pending)) {
          _captions.remove(key);
        }
        return lines;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_captions[key], pending)) _captions.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  Future<void> selectSecondaryCaption(CaptionTrack? track) async {
    final primary = state.selectedCaptionTrack;
    if (track != null &&
        (primary == null ||
            primary.url == track.url ||
            !track.isAvailableIn(state.captionTracks))) {
      return;
    }
    final request = ++_secondaryCaptionRequest;
    final generation = _playGeneration;
    final attempt = state.sourceAttemptId;
    final id = state.currentVideo?.id;
    state = state.copyWith(
      secondaryCaptionTrack: track,
      secondaryCaptionLines: const [],
      secondaryCaptionLoading: track != null,
      secondaryCaptionError: false,
      clearSecondaryCaption: track == null,
    );
    if (track == null) return;
    List<CaptionLine> result;
    try {
      result = await _loadCachedCaptionLines(id, attempt, track);
    } catch (_) {
      result = const [];
    }
    if (!mounted ||
        generation != _playGeneration ||
        request != _secondaryCaptionRequest ||
        attempt != state.sourceAttemptId ||
        state.secondaryCaptionTrack != track) {
      return;
    }
    state = state.copyWith(
      secondaryCaptionLines: result,
      secondaryCaptionLoading: false,
      secondaryCaptionError: result.isEmpty,
    );
  }

  Future<void> _loadCaptions(CaptionTrack? track) async {
    _pendingCaptionSelection = null;
    final generation = _playGeneration;
    final request = ++_captionRequest;
    final videoId = state.currentVideo?.id;
    final attemptId = state.sourceAttemptId;

    state = state.copyWith(
      selectedCaptionTrack: track,
      clearSelectedCaptionTrack: track == null,
      clearSecondaryCaption: track?.url == state.secondaryCaptionTrack?.url,
      captionLines: const [],
    );
    if (track == null) return;

    bool isCurrent() =>
        mounted &&
        generation == _playGeneration &&
        request == _captionRequest &&
        state.currentVideo?.id == videoId &&
        state.sourceAttemptId == attemptId;
    String message;
    try {
      final lines = await _loadCachedCaptionLines(videoId, attemptId, track);
      if (lines.isNotEmpty) {
        if (isCurrent()) state = state.copyWith(captionLines: lines);
        return;
      }
      message = 'Phụ đề trống hoặc không hỗ trợ';
    } catch (_) {
      message = 'Không thể tải phụ đề';
    }
    if (isCurrent()) {
      state = state.copyWith(
        clearSelectedCaptionTrack: true,
        captionError: (track: track, message: message),
      );
    }
  }

  ConfirmedPlaybackProgress? get _confirmedProgressForCurrentVideo {
    final confirmed = _playerService.confirmedPlaybackProgress;
    return confirmed?.videoId == state.currentVideo?.id ? confirmed : null;
  }

  void _saveProgress() {
    if (!_hasConfirmedPresentation || _privatePlayback) return;
    final video = state.currentVideo;
    final lifecycle = state.resolvedLifecycle;
    final authoritativeLive =
        state.isLive ||
        lifecycle == 'LIVE_ACTIVE' ||
        lifecycle == 'LIVE_UPCOMING' ||
        lifecycle == 'LIVE_OFFLINE';
    final provisionalLive = lifecycle == 'UNKNOWN' && video?.isLive == true;
    if (video == null ||
        !state.durationKnown ||
        state.duration <= Duration.zero ||
        authoritativeLive ||
        provisionalLive) {
      return;
    }
    final confirmed = _confirmedProgressForCurrentVideo;
    if (confirmed == null || confirmed.duration <= Duration.zero) return;
    final confirmedLifecycle = confirmed.resolvedLifecycle;
    if (confirmed.isLive ||
        confirmedLifecycle == 'LIVE_ACTIVE' ||
        confirmedLifecycle == 'LIVE_UPCOMING' ||
        confirmedLifecycle == 'LIVE_OFFLINE' ||
        (confirmedLifecycle == 'UNKNOWN' && video.isLive)) {
      return;
    }
    final position =
        state.status == PlaybackStatus.completed &&
            _playerService.pendingSeekTarget == null
        ? confirmed.duration
        : confirmed.position;
    if (position == _lastSaved &&
        confirmed.duration == _lastSavedDuration &&
        position != Duration.zero) {
      return;
    }
    _lastSaved = position;
    _lastSavedDuration = confirmed.duration;
    _history.updateProgress(video.id, position, confirmed.duration);
    if (!state.isOffline) {
      if (state.status == PlaybackStatus.completed) {
        _historyReporter.onPausedOrCompleted(
          video.id,
          positionMs: position.inMilliseconds,
          durationMs: confirmed.duration.inMilliseconds,
          completed: true,
        );
      } else {
        _historyReporter.onProgress(
          video.id,
          positionMs: position.inMilliseconds,
          durationMs: confirmed.duration.inMilliseconds,
          isPlaying: state.isPlaying,
        );
      }
    }
  }

  static Iterable<_NextCandidate> _nextCandidates(
    KtuberPlayerState playback,
    PlaybackQueueState order, {
    bool automatic = false,
  }) sync* {
    if (automatic && order.repeatMode == QueueRepeatMode.one) return;
    if (order.needsLinkedPage) {
      yield const _LinkedPage();
      return;
    }
    final index = order.nextIndex;
    if (index != null) {
      yield _QueuedNext(order.items[index]);
      if (index + 1 < order.items.length) {
        yield _QueuedNext(order.items[index + 1]);
      } else if (order.linkedPlaylist != null) {
        return;
      } else if (order.repeatMode == QueueRepeatMode.all && index != 0) {
        yield _QueuedNext(order.items.first);
      }
    }
    if (automatic &&
        (order.sourceType != QueueSourceType.single ||
            order.items.length > 1)) {
      return;
    }

    final data = playback.watchNextData;
    final current = playback.currentVideo?.id;
    if (playback.isOffline ||
        current == null ||
        data == null ||
        data.videoId != current) {
      return;
    }
    bool eligible(String id) => WatchNextResponse.isWatchTarget(id, current);
    final id = data.autoplayVideoId;
    final card = data.autoplayVideo;
    final target = id != null && eligible(id) && card?.id != id
        ? WatchNextResponse.resolveTarget(id, data.relatedVideos)
        : card;
    if (target != null && !target.isShort && eligible(target.id)) {
      yield _Recommendation(target);
    }
    for (final video in data.relatedVideos) {
      if (!video.isShort && eligible(video.id)) yield _Recommendation(video);
    }
  }

  bool get canSkipNext => _nextCandidates(state, _order).isNotEmpty;

  _NextCandidate? get _automaticNext =>
      _nextCandidates(state, _order, automatic: true).firstOrNull;

  Future<void> _advanceLinkedPage({required bool automatic}) async {
    final order = _order;
    final cursor = order.linkedPlaylist!;
    final completion = ++_linkedAutoAdvanceGeneration;
    final generation = _playGeneration;
    bool stillCurrent() =>
        mounted &&
        generation == _playGeneration &&
        identical(order, _order) &&
        cursor.country == _ref.read(requestCountryProvider) &&
        _canAutoAdvance &&
        (!automatic ||
            (completion == _linkedAutoAdvanceGeneration && !_userPauseIntent));

    final source = _ref.read(playlistProvider(cursor.playlistId).notifier);
    if (!source.ownsCursor(cursor)) {
      _queue.clearLinkedPlaylist();
      return;
    }
    final list = await source.resolveLink(
      index: cursor.loadedCount,
      stillCurrent: stillCurrent,
      retryFailedPage: true,
    );
    if (!stillCurrent() || list == null || !source.ownsCursor(cursor)) return;
    _queue.appendLinkedPage(
      list.videos.sublist(cursor.loadedCount),
      source.cursorFor(list, cursor.country),
    );
    final next = _queue.nextEntry();
    if (next == null) return;
    return automatic ? _playEntry(next) : _selectQueueEntry(next);
  }

  Future<void> skipNext() async {
    if (state.status == PlaybackStatus.error) _cancelNetworkRecovery();
    switch (_nextCandidates(state, _order).firstOrNull) {
      case _LinkedPage():
        return _advanceLinkedPage(automatic: false);
      case _QueuedNext():
        final entry = _queue.nextEntry();
        if (entry != null) return _selectQueueEntry(entry);
      case _Recommendation(:final video):
        return playVideo(video);
      case null:
        return;
    }
  }

  Future<void> skipPrevious() async {
    if (state.status == PlaybackStatus.error) _cancelNetworkRecovery();
    if (state.position <= const Duration(seconds: 3)) {
      final previous = _queue.previousEntry();
      if (previous != null) return _selectQueueEntry(previous);
    }
    return seek(Duration.zero);
  }

  Future<void> jumpToQueueItem(int index) async {
    final entry = _queue.jumpTo(index);
    if (entry != null) return _selectQueueEntry(entry);
  }

  Future<void> removeQueueItem(int index) async {
    if (index < 0 || index >= _order.items.length) return;
    final wasCurrent = index == _order.currentIndex;
    _queue.removeAt(index);
    if (!wasCurrent) return;
    final entry = _order.current;
    if (entry == null) return stop();
    return _playEntry(entry);
  }

  void _revokeRecommendations() {
    _clearAutoplayTimer();
    _invalidateAutoNextPrefetch();
  }

  void _clearAutoplayTimer() {
    _countdown?.cancel();
    _countdown = null;
    _countdownOwner = null;
    if (_ref.read(autoplayCountdownProvider) != null) {
      _ref.read(autoplayCountdownProvider.notifier).state = null;
    }
  }

  void cancelAutoplay() {
    _linkedAutoAdvanceGeneration++;
    _autoplayCancelledGen = _playGeneration;
    _revokeRecommendations();
  }

  bool get _canAutoAdvance =>
      _ref.read(playbackOwnerProvider) != PlaybackOwner.shorts;

  bool get _canCountDown =>
      state.status == PlaybackStatus.completed &&
      _canAutoAdvance &&
      !_sleepAtEnd &&
      state.abLoopEnd == null &&
      !_userPauseIntent &&
      _autoplayCancelledGen != _playGeneration &&
      _ref.read(settingsProvider).autoplayEnabled;

  VideoItem? _ownedRecommendation() {
    final owner = _countdownOwner;
    if (owner == null ||
        owner.metadata != _metadataOwner ||
        !_canCountDown ||
        _ref.read(autoplayCountdownProvider)?.nextVideo.id !=
            owner.candidateId) {
      return null;
    }
    final next = _automaticNext;
    return next is _Recommendation && next.video.id == owner.candidateId
        ? next.video
        : null;
  }

  void playUpNext() {
    if (!mounted || _countdownOwner == null) return;
    final next = _ownedRecommendation();
    if (next == null) {
      _revokeRecommendations();
      return;
    }
    unawaited(playVideo(next));
  }

  void handlePlaybackCompleted() {
    if (!_canAutoAdvance) return;
    if (_sleepAtEnd) {
      setSleepTimer(null);
      cancelAutoplay();
      unawaited(pause());
      return;
    }
    if (_maybeSeekToAbLoopStart(completed: true)) return;
    if (_order.repeatMode == QueueRepeatMode.one) return;
    switch (_automaticNext) {
      case _LinkedPage():
        unawaited(_advanceLinkedPage(automatic: true));
      case _QueuedNext():
        final entry = _queue.nextEntry();
        if (entry != null) unawaited(_playEntry(entry));
      case _Recommendation(:final video):
        _saveProgress();
        _startCountdown(video);
      case null:
        _saveProgress();
    }
  }

  void _startCountdown(VideoItem video) {
    if (!_canCountDown) return;
    _clearAutoplayTimer();
    _countdownOwner = (metadata: _metadataOwner, candidateId: video.id);
    final countdown = _ref.read(autoplayCountdownProvider.notifier);
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || timer != _countdown) {
        timer.cancel();
        return;
      }
      if (timer.tick >= 5) {
        playUpNext();
      } else if (_ownedRecommendation() == null) {
        _revokeRecommendations();
      } else {
        countdown.state = UpNextCountdownState(video, 5 - timer.tick);
      }
    });
    countdown.state = UpNextCountdownState(video, 5);
    warmUpNextStandby();
  }

  Future<bool> setAudioOnlyMode(bool enabled) async {
    final generation = _playGeneration;
    try {
      if (!await _playerService.setAudioOnlyMode(enabled) ||
          !mounted ||
          generation != _playGeneration) {
        return false;
      }
      state = state.copyWith(isAudioOnlyMode: enabled);
      if (enabled) {
        _invalidateAutoNextPrefetch(clearAllHints: true);
      } else {
        warmUpNextStandby();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> pause() => _pauseInternal(userInitiated: true);

  Future<void> _pauseInternal({required bool userInitiated}) async {
    _cancelNetworkRecovery();
    _linkedAutoAdvanceGeneration++;
    if (userInitiated) {
      _userPauseIntent = true;
      _autoplayCancelledGen = _playGeneration;
      _clearAutoplayTimer();
      _invalidateAutoNextPrefetch(keepDedupe: true);
    }
    final generation = _playGeneration;
    if (state.currentVideo == null ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    if (_resolvingSelection) {
      state = state.copyWith(playWhenReady: false);
      return;
    }
    _saveProgress();
    if (!state.isOffline &&
        state.currentVideo != null &&
        _hasConfirmedPresentation &&
        !state.showsLiveBadge) {
      _historyReporter.onPausedOrCompleted(
        state.currentVideo!.id,
        positionMs: state.position.inMilliseconds,
        durationMs: state.duration.inMilliseconds,
      );
    }
    final token = _PendingPause(generation);
    _pendingPauses.add(token);
    bool accepted = false;
    try {
      accepted = await _playerService.pause();
    } finally {
      if (generation == _playGeneration || token.consumed) {
        _pendingPauses.remove(token);
      } else {
        unawaited(
          Future<void>.delayed(Duration.zero, () {
            _pendingPauses.remove(token);
          }),
        );
      }
    }
    if (!accepted || !mounted || generation != _playGeneration) return;
    if (state.status != PlaybackStatus.idle &&
        state.status != PlaybackStatus.error) {
      state = state.copyWith(
        status: state.isLoading ? null : PlaybackStatus.paused,
        playWhenReady: false,
      );
    }
  }

  Future<void> retryCurrentVideo() async {
    final video = state.currentVideo;
    if (video == null) return;
    if (_retryInFlight && _retryInFlightGeneration == _playGeneration) return;
    final retryGen = _playGeneration;
    final isLiveStream =
        !state.isOffline &&
        (video.isLive || state.isLive || state.showsLiveBadge);
    final position = _playerService.pendingSeekTarget ?? state.position;
    final canResume =
        !isLiveStream &&
        position > Duration.zero &&
        (state.duration <= Duration.zero || position < state.duration);
    final startMs = canResume ? position.inMilliseconds : 0;
    final currentQuality = state.selectedQuality;
    _pendingRetryQualityLabel =
        _explicitQualityLabel ??
        (currentQuality != null &&
                currentQuality != 'Auto' &&
                currentQuality != 'Offline'
            ? currentQuality
            : null);
    _pendingRetryAudioLanguageCode =
        _explicitAudioLanguageCode ??
        state.selectedAudioTrack?.effectiveLanguageCode;
    _retryInFlight = true;
    _retryInFlightGeneration = retryGen;
    try {
      await _playEntry(
        QueueEntry(
          video: isLiveStream && !video.isLive
              ? VideoItem(
                  id: video.id,
                  title: video.title,
                  author: video.author,
                  duration: 'LIVE',
                  thumbnailUrl: video.thumbnailUrl,
                  viewCount: video.viewCount,
                  publishedTime: video.publishedTime,
                  channelId: video.channelId,
                  channelAvatarUrl: video.channelAvatarUrl,
                  isShort: video.isShort,
                )
              : video,
          localPath: state.isOffline ? state.localUri ?? '' : null,
          isAudioOnly:
              state.isOffline &&
              (_order.current?.isAudioOnly ?? state.isAudioOnlyMode),
        ),
        forceRefresh: !state.isOffline,
        startPositionMs: startMs,
        preserveTrackPrefs: true,
      );
    } finally {
      if (_retryInFlightGeneration == retryGen) {
        _retryInFlight = false;
        _retryInFlightGeneration = null;
      }
    }
  }

  Future<void> resume() async {
    _cancelNetworkRecovery();
    _recoveryRevoked = false;
    _linkedAutoAdvanceGeneration++;
    _clearAutoplayTimer();
    _autoplayCancelledGen = null;
    _userPauseIntent = false;
    _ref.read(playbackOwnerProvider.notifier).state = PlaybackOwner.watch;
    _pipController.bumpLifecycleRevision();
    final generation = _playGeneration;
    if (state.currentVideo == null ||
        state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.error) {
      return;
    }
    if (_resolvingSelection) {
      state = state.copyWith(playWhenReady: true);
      return;
    }
    if (state.status == PlaybackStatus.completed) {
      await seek(Duration.zero);
      if (!mounted || generation != _playGeneration) return;
    }
    _releaseShortsForWatch();
    final accepted = await _playerService.resume();
    if (!accepted || !mounted || generation != _playGeneration) return;
    if (state.isLoading) {
      state = state.copyWith(playWhenReady: true);
    } else if (state.status == PlaybackStatus.paused ||
        state.status == PlaybackStatus.completed) {
      state = state.copyWith(status: PlaybackStatus.playing);
    }
  }

  bool get _canLoopAb =>
      state.currentVideo != null &&
      state.isSeekable &&
      (state.isOffline || !state.showsLiveBadge) &&
      state.durationKnown &&
      state.duration > Duration.zero &&
      !state.isIdle;

  Duration _boundLoopPoint(Duration point) => point.isNegative
      ? Duration.zero
      : (point > state.duration ? state.duration : point);

  void setAbLoopStart([Duration? pos]) {
    if (!_canLoopAb) return;
    final start = _boundLoopPoint(pos ?? state.position);
    final end = state.abLoopEnd;
    if (end != null && end - start < const Duration(seconds: 1)) return;
    state = state.copyWith(abLoopStart: start);
    _updateSponsorPlayback();
  }

  void setAbLoopEnd([Duration? pos]) {
    if (!_canLoopAb) return;
    final end = _boundLoopPoint(pos ?? state.position);
    final start = state.abLoopStart;
    if (start == null || end - start < const Duration(seconds: 1)) return;
    state = state.copyWith(
      abLoopEnd: end,
      clearSponsorOffer: (state.sponsorSkipOffer?.end ?? Duration.zero) >= end,
    );
    _updateSponsorPlayback();
  }

  void clearAbLoop() => state = state.copyWith(clearAbLoop: true);

  bool _maybeSeekToAbLoopStart({bool completed = false}) {
    final start = state.abLoopStart;
    final end = state.abLoopEnd;
    if (!_canLoopAb ||
        start == null ||
        end == null ||
        (!completed && state.position < end)) {
      return false;
    }
    if (_abSeek == null) unawaited(_seekToAbLoopStart(start, completed));
    return true;
  }

  Future<void> _seekToAbLoopStart(Duration start, bool completed) async {
    final operation = _abSeek = Object();
    final generation = _playGeneration;
    try {
      final accepted = await _playerService.seekTo(start);
      if (!mounted || generation != _playGeneration || !accepted) return;
      if (completed &&
          !_userPauseIntent &&
          state.abLoopStart == start &&
          state.abLoopEnd != null) {
        await _playerService.resume();
      }
      if (mounted && generation == _playGeneration) {
        _syncFromServiceState(_playerService.state);
      }
    } catch (_) {
    } finally {
      if (identical(_abSeek, operation)) _abSeek = null;
    }
  }

  bool get _sponsorEligible =>
      state.currentVideo != null &&
      !state.isOffline &&
      !state.showsLiveBadge &&
      !state.isDynamic &&
      !state.isIdle &&
      state.status != PlaybackStatus.error;

  void _resetSponsors({bool clearState = true}) {
    _sponsorRequest++;
    _sponsorRequested = false;
    _allSponsorSegments = const [];
    _sponsorUndoTimer?.cancel();
    _sponsorSeek = null;
    _skippedSponsors.clear();
    _undoneSponsors.clear();
    if (clearState &&
        (state.sponsorSegments.isNotEmpty ||
            state.sponsorSkipOffer != null ||
            state.sponsorUndo != null)) {
      state = state.copyWith(
        sponsorSegments: const [],
        clearSponsorOffer: true,
        clearSponsorUndo: true,
      );
    }
  }

  void _refreshSponsors() {
    if (!_sponsorEligible) {
      if (_sponsorRequested) _resetSponsors();
      return;
    }
    if (_sponsorRequested ||
        state.isLoading ||
        !_ref.read(settingsProvider).sponsorBlockEnabled) {
      return;
    }
    _sponsorRequested = true;
    unawaited(_loadSponsors(state.currentVideo!.id, ++_sponsorRequest));
  }

  List<SponsorSegment> _filterSponsorSegments(
    List<SponsorSegment> segments,
    List<String> enabledCategories,
  ) {
    final allowed = enabledCategories.toSet();
    return List<SponsorSegment>.unmodifiable(
      segments.where((s) => allowed.contains(s.category)),
    );
  }

  Future<void> _loadSponsors(String id, int request) async {
    try {
      final segments = await _ref
          .read(sponsorBlockServiceProvider)
          .fetchSegments(id);
      if (!mounted ||
          request != _sponsorRequest ||
          !_sponsorEligible ||
          state.currentVideo?.id != id) {
        return;
      }
      _allSponsorSegments = segments;
      final filtered = _filterSponsorSegments(
        segments,
        _ref.read(settingsProvider).sponsorBlockCategories,
      );
      state = state.copyWith(sponsorSegments: filtered);
      if (state.isPlaying && !_maybeSeekToAbLoopStart()) {
        _updateSponsorPlayback();
      }
    } catch (_) {}
  }

  void _updateSponsorPlayback() {
    if (state.sponsorSegments.isEmpty ||
        !_sponsorEligible ||
        _sponsorSeek != null) {
      return;
    }
    final position = state.position;
    for (final segment in state.sponsorSegments) {
      if (position < segment.start) _skippedSponsors.remove(segment.uuid);
    }
    final segment = state.sponsorSegments
        .where(
          (segment) =>
              segment.contains(position) &&
              !_skippedSponsors.contains(segment.uuid) &&
              !_undoneSponsors.contains(segment.uuid) &&
              (state.abLoopEnd == null || segment.end < state.abLoopEnd!),
        )
        .firstOrNull;
    final auto = _ref.read(settingsProvider).sponsorBlockAutoSkip;
    final offer = auto ? null : segment;
    if (offer != state.sponsorSkipOffer) {
      state = state.copyWith(
        sponsorSkipOffer: offer,
        clearSponsorOffer: offer == null,
      );
    }
    if (auto && segment != null && state.isPlaying) {
      unawaited(skipSponsor(segment));
    }
  }

  Future<void> skipSponsor(SponsorSegment segment) async {
    if (!_sponsorEligible ||
        _sponsorSeek != null ||
        (state.abLoopEnd != null && segment.end >= state.abLoopEnd!) ||
        !state.sponsorSegments.contains(segment) ||
        !segment.contains(state.position)) {
      return;
    }
    final operation = _sponsorSeek = Object();
    final request = _sponsorRequest;
    try {
      final target = state.durationKnown && state.duration > Duration.zero
          ? _boundLoopPoint(segment.end)
          : segment.end;
      final accepted = await _playerService.seekTo(target);
      if (!mounted || request != _sponsorRequest || !accepted) return;
      _skippedSponsors.add(segment.uuid);
      state = state.copyWith(sponsorUndo: segment, clearSponsorOffer: true);
      _sponsorUndoTimer?.cancel();
      _sponsorUndoTimer = Timer(const Duration(seconds: 6), () {
        if (mounted && request == _sponsorRequest) {
          state = state.copyWith(clearSponsorUndo: true);
        }
      });
      _syncFromServiceState(_playerService.state);
    } catch (_) {
    } finally {
      if (identical(_sponsorSeek, operation)) _sponsorSeek = null;
    }
  }

  Future<void> undoSponsorSkip() async {
    final segment = state.sponsorUndo;
    if (segment == null) return;
    _undoneSponsors.add(segment.uuid);
    _sponsorUndoTimer?.cancel();
    state = state.copyWith(clearSponsorUndo: true);
    await seek(segment.start);
  }

  Future<void> seek(Duration pos) async {
    _stallGrace?.cancel();
    _networkPlayback.cancel();
    if (state.status == PlaybackStatus.error) _cancelNetworkRecovery();
    _linkedAutoAdvanceGeneration++;
    if (state.status == PlaybackStatus.completed || _countdown != null) {
      cancelAutoplay();
    }
    final generation = _playGeneration;
    final clamped = pos < Duration.zero ? Duration.zero : pos;
    final accepted = await _playerService.seekTo(clamped);
    if (!accepted || !mounted || generation != _playGeneration) return;
    _syncFromServiceState(_playerService.state);
  }

  Future<void> seekToLiveEdge() async {
    _stallGrace?.cancel();
    _networkPlayback.cancel();
    if (state.status == PlaybackStatus.error) _cancelNetworkRecovery();
    final generation = _playGeneration;
    final accepted = await _playerService.seekToLiveEdge();
    if (!accepted || !mounted || generation != _playGeneration) return;
    _syncFromServiceState(_playerService.state);
  }

  Future<void> setSpeed(double speed) {
    final generation = _playGeneration;
    return _speedChange = _speedChange.then((_) async {
      if (!mounted || generation != _playGeneration) return;
      bool accepted;
      try {
        accepted = await _playerService.setPlaybackRate(speed);
      } catch (_) {
        accepted = false;
      }
      if (!mounted || generation != _playGeneration) return;
      state = state.copyWith(playbackRate: _playerService.state.playbackRate);
      if (!accepted) _emitFeedback('Không thể đổi tốc độ phát.');
    });
  }

  Future<void> toggleLoop(bool loop) async {
    _queue.setRepeatMode(loop ? QueueRepeatMode.one : QueueRepeatMode.off);
  }

  bool get _sleepAtEnd => _ref.read(sleepTimerProvider) == sleepAtVideoEnd;

  void sleepAtEndOfVideo() {
    if (state.showsLiveBadge) return;
    _sleepTimer?.cancel();
    cancelAutoplay();
    if (_order.repeatMode == QueueRepeatMode.one) unawaited(toggleLoop(false));
    _ref.read(sleepTimerProvider.notifier).state = sleepAtVideoEnd;
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _ref.read(sleepTimerProvider.notifier).state = duration == null
        ? null
        : (preset: duration, sleepTimerEndsAt: DateTime.now().add(duration));
    if (duration != null) {
      _sleepTimer = Timer(duration, () {
        setSleepTimer(null);
        cancelAutoplay();
        pause();
      });
    }
  }

  void _emitFeedback(String message) {
    if (!mounted) return;
    _ref.read(playerFeedbackProvider.notifier).state = (
      id: ++_feedbackSeq,
      message: message,
    );
  }

  Future<bool> setQuality(String quality, {bool fixedMode = false}) async {
    final generation = _playGeneration;
    _staleSelectedQuality = null;
    final accepted = await _playerService.setQuality(
      quality,
      fixedMode: fixedMode,
    );
    if (!mounted || generation != _playGeneration) return false;
    if (!accepted) {
      _emitFeedback('Chất lượng $quality không được hỗ trợ cho video này.');
      return false;
    }
    _fixedQuality = fixedMode;
    if (quality == 'Auto') _startupQuality = null;
    _explicitQualityLabel = (quality == 'Auto' || quality == 'Offline')
        ? null
        : quality;
    state = state.copyWith(selectedQuality: quality);
    return true;
  }

  Future<bool> setAudioTrack(AudioTrack track) async {
    final generation = _playGeneration;
    _staleSelectedAudioTrack = null;
    final accepted = await _playerService.setAudioTrack(track);
    if (!mounted || generation != _playGeneration) return false;
    if (!accepted) {
      _emitFeedback(
        'Bản âm thanh ${track.displayName} không được hỗ trợ cho video này.',
      );
      return false;
    }
    _explicitAudioLanguageCode = track.effectiveLanguageCode;
    state = state.copyWith(selectedAudioTrack: track);
    return true;
  }

  Future<void> stop() => _stopPlayback(preserveQueue: false);

  Future<void> _stopPlayback({required bool preserveQueue}) async {
    _cancelNetworkRecovery();
    _resetSponsors();
    clearAbLoop();
    _userPauseIntent = true;
    cancelAutoplay();
    _saveProgress();
    final wasResolvingSelection = _resolvingSelection;
    if (_resolvingSelection) {
      _playGeneration++;
      _resolvingSelection = false;
      _awaitingPlayResult = false;
    }
    final generation = _playGeneration;
    final accepted = await _playerService.stop();
    if (!mounted || generation != _playGeneration) return;
    if (!accepted) {
      if (wasResolvingSelection || state.status == PlaybackStatus.loading) {
        _playGeneration++;
        _awaitingPlayResult = false;
        _localErrorActive = false;
        _hasConfirmedPresentation = false;
        state = KtuberPlayerState(
          status: PlaybackStatus.idle,
          playbackRate: 1.0,
          isLooping: state.isLooping,
          textureId: _playerService.textureId ?? state.textureId,
        );
      }
      return;
    }

    _playGeneration++;
    if (_ref.read(playbackOwnerProvider) == PlaybackOwner.watch) {
      _ref.read(playbackOwnerProvider.notifier).state = PlaybackOwner.none;
    }
    _pipController.bumpLifecycleRevision();
    _cancelStartupWork();
    _prefetchGeneration++;
    _historyReporter.reset(flush: true);
    if (!preserveQueue) _queue.clear();
    _awaitingPlayResult = false;
    _localErrorActive = false;
    _hasConfirmedPresentation = false;
    _historyRecordedGeneration = null;
    _invalidateAutoNextPrefetch();
    _explicitQualityLabel = null;
    _explicitAudioLanguageCode = null;
    _pendingRetryQualityLabel = null;
    _pendingRetryAudioLanguageCode = null;
    _lastSeenCaptionAttemptId = -1;
    _lastSeenCaptionTracks = const [];
    _pendingCaptionSelection = null;
    _clearStaleTrackReferences();
    setSleepTimer(null);
    _ref.read(playerExpandedProvider.notifier).state = false;
    _ref.read(playerFullscreenProvider.notifier).state = false;
    state = KtuberPlayerState(
      status: PlaybackStatus.idle,
      playbackRate: 1.0,
      isLooping: state.isLooping,
      textureId: _playerService.textureId ?? state.textureId,
    );
  }

  @override
  void dispose() {
    _stallGrace?.cancel();
    _autoNextRetryTimer?.cancel();
    _resetSponsors(clearState: false);
    _playGeneration++;
    _historyReporter.reset(flush: true);
    _cancelStartupWork();
    _actions.cancel();
    _countdown?.cancel();
    _pipModeSub?.cancel();
    _stateSub?.cancel();
    _sleepTimer?.cancel();
    _screen.request(PlaybackOwner.watch, false);
    if (_lastAutoPipEnabled) {
      _lastAutoPipEnabled = false;
      unawaited(
        _pipController
            .setAutoPipEnabled(enabled: false)
            .catchError((_) => false),
      );
    }
    super.dispose();
  }
}

final canSkipNextProvider = Provider<bool>((ref) {
  final order = ref.watch(playbackQueueProvider);
  return ref.watch(
    playerProvider.select(
      (state) => PlayerNotifier._nextCandidates(state, order).isNotEmpty,
    ),
  );
});

final playerProvider = StateNotifierProvider<PlayerNotifier, KtuberPlayerState>(
  (ref) {
    final playerService = ref.watch(playerServiceProvider);
    final innertubeClient = ref.watch(innertubeClientProvider);
    final pipController = ref.watch(pipControllerProvider);
    return PlayerNotifier(
      playerService: playerService,
      innertubeClient: innertubeClient,
      pipController: pipController,
      ref: ref,
    );
  },
);
