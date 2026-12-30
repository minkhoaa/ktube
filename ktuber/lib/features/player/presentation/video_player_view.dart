import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/video_rating_provider.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/innertube/models/watch_next_response.dart';
import '../../feed/presentation/widgets/pagination.dart';
import '../../../../core/player/pip_controller.dart';
import '../../../../core/player/system_player.dart';
import '../../../../core/innertube/models/caption_track.dart';
import 'widgets/live_chat_overlay.dart';
import '../../../../core/player/player_state.dart';
import '../../../../core/player/viewport_idle_prefetcher.dart';
import '../../../../core/player/playback_queue.dart';
import '../../../../core/player/storyboard_spec.dart';
import '../../../../core/theme/ktuber_icons.dart';
import 'widgets/autoplay_countdown_overlay.dart';
import 'widgets/queue_bottom_sheet.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../comments/presentation/comments_bottom_sheet.dart';
import '../../comments/providers/comments_provider.dart';
import '../../history/providers/history_provider.dart';
import '../../library/providers/downloads_provider.dart';
import '../../playlist/presentation/playlist_screen.dart';
import '../../playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../search/presentation/search_screen.dart';
import '../../settings/providers/settings_provider.dart';
import '../../sound_effects/presentation/equalizer_screen.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import '../providers/player_provider.dart';
import 'watch_raster_timing.dart';
import '../../../core/theme/dock_snackbar.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import 'widgets/audio_track_selector_sheet.dart';
import 'widgets/caption_overlay.dart';
import 'widgets/caption_selector_sheet.dart';
import 'widgets/download_quality_dialog.dart';
import 'widgets/player_controls_overlay.dart';
import 'widgets/player_more_options_sheet.dart';
import 'widgets/player_seek_bar.dart';
import 'widgets/quality_selector_sheet.dart';
import 'widgets/related_videos_list.dart';
import 'widgets/sleep_timer_sheet.dart';
import 'widgets/video_metadata_section.dart';
import 'widgets/transcript_bottom_sheet.dart';

final _zoomedProvider = StateProvider.autoDispose<bool>((_) => false);

Future<void> _enterPip(BuildContext context, WidgetRef ref) async {
  final pip = ref.read(pipControllerProvider);
  final state = ref.read(playerProvider);
  final hasSize = state.videoWidth > 0 && state.videoHeight > 0;
  final entered = await pip.enterPipMode(
    aspectRatioWidth: hasSize ? state.videoWidth : 16,
    aspectRatioHeight: hasSize ? state.videoHeight : 9,
  );
  if (!entered && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Thiết bị không hỗ trợ PiP')));
  }
}

class VideoPlayerView extends ConsumerStatefulWidget {
  static const pipSurface = SizedBox.expand(
    key: ValueKey('pip_full_bleed_surface'),
    child: _VideoTextureSurface(isVisible: true),
  );

  final VoidCallback onCollapse;

  final ValueChanged<Widget>? onBrowse;

  final ValueChanged<double?>? onDrag;

  final bool isVisible;

  const VideoPlayerView({
    super.key,
    required this.onCollapse,
    this.onBrowse,
    this.onDrag,
    this.isVisible = true,
  });

  @override
  ConsumerState<VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends ConsumerState<VideoPlayerView> {
  final GlobalKey _viewportKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();
  Future<void> _rateVideo(VideoItem video, {required bool dislike}) async {
    final message = await ref
        .read(videoRatingProvider.notifier)
        .rate(video, dislike: dislike);
    if (mounted && message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  double _drag = 0;
  String? _lastVideoId;
  bool _showDetails = true;
  Timer? _detailsFallback;
  bool _landscape = false;
  bool _chatOpen = false;
  bool _commentsPanelOpen = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(playerFullscreenProvider, (_, fullscreen) {
      _applyFullscreen(fullscreen);
    }, fireImmediately: true);
  }

  void _applyFullscreen(bool fullscreen) {
    if (_landscape == fullscreen) return;
    _landscape = fullscreen;
    if (!fullscreen && _commentsPanelOpen && mounted) {
      setState(() => _commentsPanelOpen = false);
    }
    final playback = fullscreen ? ref.read(playerProvider) : null;
    final portrait =
        playback != null &&
        playback.videoWidth > 0 &&
        playback.videoHeight > playback.videoWidth;
    SystemChrome.setPreferredOrientations(
      fullscreen && !portrait
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [DeviceOrientation.portraitUp],
    );
    SystemChrome.setEnabledSystemUIMode(
      fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  void _revealDetails(String id) {
    if (!mounted || _lastVideoId != id || _showDetails) return;
    _detailsFallback?.cancel();
    _detailsFallback = null;
    setState(() => _showDetails = true);
  }

  @override
  void dispose() {
    _detailsFallback?.cancel();
    _scrollController.dispose();
    _applyFullscreen(false);
    super.dispose();
  }

  void _toggleFullscreen() =>
      ref.read(playerFullscreenProvider.notifier).update((value) => !value);

  void _handleCollapse() {
    if (ref.read(playerFullscreenProvider)) {
      ref.read(playerFullscreenProvider.notifier).state = false;
      return;
    }
    widget.onCollapse();
  }

  void _collapseAndNavigateToPage(Widget page) {
    _handleCollapse();
    if (widget.onBrowse != null) {
      widget.onBrowse!(page);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }
  }

  String? _formatTelemetrySummary(Map<String, dynamic>? telemetry) {
    if (telemetry == null || telemetry.isEmpty) return null;
    final ttff = telemetry['ttffMs'] ?? telemetry['ttff_ms'];
    final protocol = telemetry['protocol'] ?? telemetry['transport'];
    final codec =
        telemetry['codec'] ?? telemetry['videoCodec'] ?? telemetry['codecs'];
    final parts = <String>[];
    if (ttff != null) parts.add('${ttff}ms');
    if (protocol != null && '$protocol'.isNotEmpty) parts.add('$protocol');
    if (codec != null && '$codec'.isNotEmpty) parts.add('$codec');
    return parts.isEmpty ? null : parts.join(' • ');
  }

  Future<void> _toggleWatchLater(
    BuildContext context,
    VideoItem video,
    bool currentlySaved,
  ) async {
    final notifier = ref.read(userPlaylistsProvider.notifier);
    String message;
    try {
      if (currentlySaved) {
        await notifier.removeVideoFromPlaylist('watch_later', video.id);
        message = 'Đã xóa khỏi Xem sau';
      } else {
        await notifier.addVideoToPlaylist(
          'watch_later',
          video.id,
          video: video,
        );
        message = 'Đã lưu vào Xem sau';
      }
    } catch (_) {
      message = 'Không thể cập nhật Xem sau. Vui lòng thử lại.';
    }
    if (context.mounted) {
      showDockAwareSnackBar(context, Text(message));
    }
  }

  Future<void> _shareVideo(VideoItem video) async {
    final seconds = ref.read(playerProvider).position.inSeconds;
    final link = 'https://youtu.be/${Uri.encodeComponent(video.id)}';
    final timeText =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final isLive = ref.read(playerProvider).showsLiveBadge;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => PlayerSheet(
        title: 'Chia sẻ',
        children: [
          PlayerOption(
            icon: KtuberIcons.share,
            label: 'Chia sẻ liên kết',
            onTap: () => Navigator.pop(ctx, 'share'),
          ),
          if (!isLive)
            PlayerOption(
              icon: KtuberIcons.watchLater,
              label: 'Chia sẻ từ $timeText',
              onTap: () => Navigator.pop(ctx, 'timestamp'),
            ),
          if (!isLive)
            PlayerOption(
              icon: KtuberIcons.copy,
              label: 'Sao chép liên kết tại $timeText',
              onTap: () => Navigator.pop(ctx, 'copy_timestamp'),
            ),
          PlayerOption(
            icon: KtuberIcons.copy,
            label: 'Sao chép liên kết',
            onTap: () => Navigator.pop(ctx, 'copy'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    String notice;
    try {
      if (choice == 'copy') {
        await Clipboard.setData(ClipboardData(text: link));
        notice = 'Đã sao chép liên kết video';
      } else if (choice == 'copy_timestamp') {
        await Clipboard.setData(ClipboardData(text: '$link?t=$seconds'));
        notice = 'Đã sao chép liên kết tại $timeText';
      } else if (await shareText(
        choice == 'timestamp' ? '$link?t=$seconds' : link,
        subject: video.title,
      )) {
        return;
      } else {
        notice = 'Đã sao chép liên kết video';
      }
    } catch (_) {
      notice = 'Không thể sao chép liên kết.';
    }
    if (mounted) {
      showDockAwareSnackBar(context, Text(notice));
    }
  }

  static String _formatCompactCount(int count) {
    for (final (unit, label) in const [
      (1000000000, 'Tỷ'),
      (1000000, 'Tr'),
      (1000, 'N'),
    ]) {
      if (count >= unit) {
        final n = (count / unit)
            .toStringAsFixed(1)
            .replaceFirst(RegExp(r'\.0$'), '')
            .replaceFirst('.', ',');
        return '$n $label';
      }
    }
    return count.toString();
  }

  static String _formatGroupedInteger(int value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  void _openSaveToPlaylist(BuildContext context, VideoItem video) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => SaveToPlaylistBottomSheet(
        videoId: video.id,
        video: video,
        onOpenPlaylist: (list) {
          if (!mounted) return;
          final history = ref.read(historyProvider).items;
          _collapseAndNavigateToPage(
            PlaylistScreen.local(list, {
              for (final item in history) item.video.id: item.video,
            }),
          );
        },
      ),
    );
  }

  void _openComments(BuildContext context, VideoItem video) {
    final watchNext = ref.read(playerProvider).watchNextData;
    showVideoComments(
      context,
      ref,
      videoId: video.id,
      token: watchNext?.commentContinuationToken,
      count: watchNext?.commentCount,
      disabled: watchNext?.commentsDisabled == true,
      activeVideoId: () =>
          mounted ? ref.read(playerProvider).currentVideo?.id : null,
      seek: ref.read(playerProvider.notifier).seek,
      waitForWatchNext: true,
    );
  }

  void _showSpeedPicker(BuildContext context) {
    final speed = ref.read(playerProvider).playbackRate;
    PlayerMoreOptionsSheet.showSpeedPickerSheet(
      context,
      currentSpeed: speed,
      onSelectSpeed: (s) => ref.read(playerProvider.notifier).setSpeed(s),
    );
  }

  Future<bool> _switchAudioOnly(BuildContext context, bool enabled) async {
    final changed = await ref
        .read(playerProvider.notifier)
        .setAudioOnlyMode(enabled);
    if (!context.mounted) return false;
    if (!changed) {
      showDockAwareSnackBar(
        context,
        Text(
          enabled
              ? 'Không thể bật chế độ chỉ âm thanh'
              : 'Không thể bật lại video',
        ),
        replace: true,
      );
    } else if (enabled &&
        ref.read(settingsProvider).backgroundPlayMode == 'off') {
      showDockAwareSnackBar(
        context,
        const Text('Phát nền khi rời ứng dụng đang tắt trong Cài đặt.'),
        replace: true,
      );
    }
    return changed;
  }

  void _showMoreOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Consumer(
        builder: (sheetContext, sheetRef, _) {
          final selectedQuality = sheetRef.watch(
            playerProvider.select((s) => s.selectedQuality),
          );
          final selectedAudioTrack = sheetRef.watch(
            playerProvider.select((s) => s.selectedAudioTrack),
          );
          final playbackRate = sheetRef.watch(
            playerProvider.select((s) => s.playbackRate),
          );
          final isLooping = sheetRef.watch(
            playerProvider.select((s) => s.isLooping),
          );
          final selectedCaptionTrack = sheetRef.watch(
            playerProvider.select((s) => s.selectedCaptionTrack),
          );
          final captionTracks = sheetRef.watch(
            playerProvider.select((s) => s.captionTracks),
          );
          final lastTelemetry = sheetRef.watch(
            playerProvider.select((s) => s.lastTelemetry),
          );

          final (offline, audioOnly, isLive, canJumpLive) = sheetRef.watch(
            playerProvider.select(
              (s) => (
                s.isOffline,
                s.isAudioOnlyMode,
                !s.isOffline && s.showsLiveBadge,
                !s.isOffline &&
                    s.showsLiveBadge &&
                    s.liveTimeline.canJumpToLive,
              ),
            ),
          );
          final (id, a, b, canSeek) = sheetRef.watch(
            playerProvider.select(
              (s) => (
                s.currentVideo?.id,
                s.abLoopStart,
                s.abLoopEnd,
                s.isSeekable && s.durationKnown && s.duration > Duration.zero,
              ),
            ),
          );
          final player = sheetRef.read(playerProvider.notifier);
          return PlayerMoreOptionsSheet(
            onTranscript: id == null || offline
                ? null
                : () {
                    Navigator.pop(ctx);
                    TranscriptBottomSheet.show(context, id);
                  },
            abLoopStart: a,
            abLoopEnd: b,
            onSetAbStart: canSeek ? player.setAbLoopStart : null,
            onSetAbEnd: player.setAbLoopEnd,
            onClearAb: player.clearAbLoop,
            audioOnly: audioOnly,
            isLive: isLive,
            onSeekToLiveEdge: canJumpLive
                ? () => ref.read(playerProvider.notifier).seekToLiveEdge()
                : null,
            onAudioOnly: offline
                ? null
                : (enabled) {
                    Navigator.pop(ctx);
                    _switchAudioOnly(context, enabled);
                  },
            onEqualizer: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const EqualizerScreen(),
                ),
              );
            },
            currentQuality: QualitySelectorSheet.qualityLabel(
              selectedQuality ?? 'Auto',
              sheetRef.watch(playerProvider.select((s) => s.videoHeight)),
              selected: true,
            ),
            currentAudioTrack: selectedAudioTrack,
            currentSpeed: playbackRate,
            isLooping: isLooping,
            skipSilence: sheetRef.watch(
              settingsProvider.select((s) => s.skipSilence),
            ),
            onToggleSkipSilence: (enabled) => sheetRef
                .read(settingsProvider.notifier)
                .setSkipSilence(enabled),
            sleepTimerRemainingText: sheetRef.watch(sleepTimerLabelProvider),
            onSelectQuality: offline
                ? null
                : () {
                    Navigator.pop(ctx);
                    _showQualityPicker(context);
                  },
            onSelectAudioTrack: offline
                ? null
                : () {
                    Navigator.pop(ctx);
                    _showAudioTrackPicker(context);
                  },
            captionLabel:
                selectedCaptionTrack?.name ??
                (captionTracks.isEmpty ? 'Không có' : 'Tắt'),
            onSelectCaptions: offline
                ? null
                : () {
                    Navigator.pop(ctx);
                    showModalBottomSheet<void>(
                      context: context,
                      backgroundColor: Colors.transparent,
                      builder: (_) => Consumer(
                        builder: (sheetContext, ref, _) {
                          final (id, attempt, tracks, selected) = ref.watch(
                            playerProvider.select(
                              (s) => (
                                s.currentVideo?.id,
                                s.sourceAttemptId,
                                s.captionTracks,
                                s.selectedCaptionTrack,
                              ),
                            ),
                          );
                          bool validSelection(CaptionTrack? track) {
                            if (!sheetContext.mounted || id == null) {
                              return false;
                            }
                            final current = ref.read(playerProvider);
                            return current.currentVideo?.id == id &&
                                current.sourceAttemptId == attempt &&
                                (track == null ||
                                    track.isAvailableIn(current.captionTracks));
                          }

                          return CaptionSelectorSheet(
                            key: ValueKey((id, attempt, tracks)),
                            tracks: tracks,
                            selectedTrack: selected,
                            secondaryTrack: ref.watch(
                              playerProvider.select(
                                (s) => s.secondaryCaptionTrack,
                              ),
                            ),
                            secondaryLoading: ref.watch(
                              playerProvider.select(
                                (s) => s.secondaryCaptionLoading,
                              ),
                            ),
                            secondaryError: ref.watch(
                              playerProvider.select(
                                (s) => s.secondaryCaptionError,
                              ),
                            ),
                            onSecondarySelected: (track) {
                              if (validSelection(track)) {
                                ref
                                    .read(playerProvider.notifier)
                                    .selectSecondaryCaption(track);
                              }
                            },
                            captionBgOpacity: ref.watch(
                              settingsProvider.select(
                                (s) => s.captionBgOpacity,
                              ),
                            ),
                            onBgOpacity: ref
                                .read(settingsProvider.notifier)
                                .setCaptionBgOpacity,
                            captionFontScale: ref.watch(
                              settingsProvider.select(
                                (s) => s.captionFontScale,
                              ),
                            ),
                            onFontScale: ref
                                .read(settingsProvider.notifier)
                                .setCaptionFontScale,
                            onSelected: (track) {
                              if (!validSelection(track)) return;
                              ref
                                  .read(playerProvider.notifier)
                                  .selectCaptionTrack(track);
                            },
                          );
                        },
                      ),
                    );
                  },
            onSelectSpeed: (speed) {
              ref.read(playerProvider.notifier).setSpeed(speed);
            },
            onToggleLoop: (loop) {
              ref.read(playerProvider.notifier).toggleLoop(loop);
            },
            onSetSleepTimer: () {
              Navigator.pop(ctx);
              _showSleepTimerPicker(context);
            },
            telemetrySummary: _formatTelemetrySummary(lastTelemetry),
            onShowTelemetry: () {
              Navigator.pop(ctx);
              _showTelemetrySheet(context);
            },
          );
        },
      ),
    );
  }

  void _showTelemetrySheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Consumer(
        builder: (context, ref, _) {
          final telemetry =
              ref.watch(playerProvider.select((s) => s.lastTelemetry)) ??
              const <String, dynamic>{};
          final videoWidth = ref.watch(
            playerProvider.select((s) => s.videoWidth),
          );
          final videoHeight = ref.watch(
            playerProvider.select((s) => s.videoHeight),
          );
          final selectedQuality = ref.watch(
            playerProvider.select((s) => s.selectedQuality),
          );
          final selectedAudioTrack = ref.watch(
            playerProvider.select((s) => s.selectedAudioTrack),
          );
          final textureId = ref.watch(
            playerProvider.select((s) => s.textureId),
          );

          final ttff = telemetry['ttffMs'] ?? telemetry['ttff_ms'];
          final ttffFromPointer = telemetry['ttffFromPointerDownMs'];
          final protocol = telemetry['protocol'] ?? telemetry['transport'];
          final transport = telemetry['transport'];
          final codec =
              telemetry['codec'] ??
              telemetry['videoCodec'] ??
              telemetry['codecs'];
          final clientUsed = telemetry['clientUsed'] ?? telemetry['client'];
          final extractMs =
              telemetry['extractLatencyMs'] ?? telemetry['extractMs'];
          final visitorWait = telemetry['visitorDataWaitMs'];
          final decoderInit = telemetry['decoderInitDurationMs'];
          final attemptedClients = telemetry['attemptedClients'];
          final retryCount = telemetry['retryCount'];
          final sourceProvider = telemetry['sourceProvider'];
          final resolution = (videoWidth > 0 && videoHeight > 0)
              ? '${videoWidth}x$videoHeight'
              : (selectedQuality ?? 'Auto');

          final rows = <(String, String)>[
            ('TTFF', ttff != null ? '$ttff ms' : 'Đang đo...'),
            if (ttffFromPointer != null)
              ('TTFF (PointerDown)', '$ttffFromPointer ms'),
            ('Protocol', protocol != null ? '$protocol' : 'N/A'),
            if (transport != null && '$transport' != '$protocol')
              ('Transport', '$transport'),
            ('Codec', codec != null ? '$codec' : 'N/A'),
            ('Độ phân giải', resolution),
            if (sourceProvider != null) ('Nguồn phát', '$sourceProvider'),
            if (clientUsed != null) ('InnerTube Client', '$clientUsed'),
            if (attemptedClients != null)
              (
                'Các client đã thử',
                attemptedClients is List
                    ? attemptedClients.join(', ')
                    : '$attemptedClients',
              ),
            if (extractMs != null) ('Extract Latency', '$extractMs ms'),
            if (visitorWait is num && visitorWait > 0)
              ('Chờ Visitor Data', '$visitorWait ms'),
            if (decoderInit != null) ('Khởi tạo bộ giải mã', '$decoderInit ms'),
            if (telemetry['preDecodedHit'] == true)
              ('Standby Hit', 'Pre-decoded')
            else if (telemetry['standbyBufferingHit'] == true)
              ('Standby Hit', 'Standby Buffering'),
            if (retryCount is num && retryCount > 0)
              ('Số lần thử lại', '$retryCount'),
            if (telemetry['recovered403'] == true) ('Khôi phục lỗi 403', 'Có'),
            if (selectedAudioTrack != null)
              ('Âm thanh', selectedAudioTrack.displayName),
            if (textureId != null) ('Texture ID', '$textureId'),
          ];

          final p = context.palette;
          return KtuberBottomSheetFrame(
            title: 'Thống kê tốc độ phát (TTFF)',
            showClose: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Divider(color: p.hairline, height: 1),
                  const SizedBox(height: 8),
                  for (final row in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              row.$1,
                              style: TextStyle(
                                color: p.inkSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              row.$2,
                              textAlign: TextAlign.end,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.inkPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showQualityPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Consumer(
        builder: (_, ref, _) {
          final (id, options, selected) = ref.watch(
            playerProvider.select(
              (s) =>
                  (s.currentVideo?.id, s.availableQualities, s.selectedQuality),
            ),
          );
          return QualitySelectorSheet(
            key: ValueKey((id, options)),
            availableQualities: options.isEmpty ? const ['Auto'] : options,
            selectedQuality: selected ?? 'Auto',
            activeVideoHeight: ref.watch(
              playerProvider.select((s) => s.videoHeight),
            ),
            onQualitySelected: (quality) {
              final current = ref.read(playerProvider);
              if (id == null ||
                  current.currentVideo?.id != id ||
                  (quality != 'Auto' &&
                      !current.availableQualities.contains(quality))) {
                return;
              }
              unawaited(
                ref.read(playerProvider.notifier).setQuality(quality).then((
                  accepted,
                ) {
                  if (!accepted &&
                      context.mounted &&
                      ref.read(playerProvider).currentVideo?.id == id) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            'Chất lượng $quality không được hỗ trợ cho video này.',
                          ),
                        ),
                      );
                  }
                }),
              );
            },
          );
        },
      ),
    );
  }

  void _showAudioTrackPicker(BuildContext context) {
    if (ref.read(playerProvider).availableAudioTracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không có bản âm thanh khác')),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Consumer(
        builder: (_, ref, _) {
          final (id, tracks, selected) = ref.watch(
            playerProvider.select(
              (s) => (
                s.currentVideo?.id,
                s.availableAudioTracks,
                s.selectedAudioTrack?.id,
              ),
            ),
          );
          return AudioTrackSelectorSheet(
            key: ValueKey((id, tracks)),
            availableTracks: tracks,
            selectedTrackId: selected,
            onTrackSelected: (track) {
              final current = ref.read(playerProvider);
              if (id == null ||
                  current.currentVideo?.id != id ||
                  !current.availableAudioTracks.contains(track)) {
                return;
              }
              unawaited(
                ref.read(playerProvider.notifier).setAudioTrack(track).then((
                  accepted,
                ) {
                  if (!accepted &&
                      context.mounted &&
                      ref.read(playerProvider).currentVideo?.id == id) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            'Bản âm thanh ${track.displayName} không được hỗ trợ cho video này.',
                          ),
                        ),
                      );
                  }
                }),
              );
            },
          );
        },
      ),
    );
  }

  void _showSleepTimerPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Consumer(
        builder: (_, ref, _) => SleepTimerSheet(
          currentTimerDuration: ref.watch(sleepTimerProvider)?.preset,
          remaining: ref.watch(sleepTimerLabelProvider),
          isLive: ref.watch(playerProvider.select((s) => s.showsLiveBadge)),
          endOfVideo: ref.watch(sleepTimerProvider) == sleepAtVideoEnd,
          onEndOfVideo: () =>
              ref.read(playerProvider.notifier).sleepAtEndOfVideo(),
          onTimerSelected: (d) {
            ref.read(playerProvider.notifier).setSleepTimer(d);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isFullscreen = ref.watch(playerFullscreenProvider);
    if (ref.watch(isInPipModeProvider)) {
      return widget.isVisible
          ? VideoPlayerView.pipSurface
          : const SizedBox.shrink();
    }

    final video = ref.watch(playerProvider.select((s) => s.currentVideo));
    final (offline, audioOnly) = ref.watch(
      playerProvider.select((s) => (s.isOffline, s.isAudioOnlyMode)),
    );
    final canSwitchAudioOnly =
        !offline ||
        !ref.watch(
          playbackQueueProvider.select((q) => q.current?.isAudioOnly ?? false),
        );
    final (hideComments, hideRelated) = ref.watch(
      settingsProvider.select((s) => (s.hideComments, s.hideRelatedVideos)),
    );
    final watchNext = offline
        ? null
        : ref.watch(playerProvider.select((s) => s.watchNextData));

    if (video != null && _lastVideoId != video.id) {
      final previousId = _lastVideoId;
      _lastVideoId = video.id;
      _chatOpen = false;
      _commentsPanelOpen = false;
      _detailsFallback?.cancel();
      final player = ref.read(playerProvider);
      _showDetails =
          offline ||
          !widget.isVisible ||
          player.isAudioOnlyMode ||
          (!player.isLoading && player.lastTelemetry?['preDecodedHit'] != true);
      if (!_showDetails) {
        _detailsFallback = Timer(
          const Duration(milliseconds: 120),
          () => _revealDetails(video.id),
        );
      }
      if (previousId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _scrollController.hasClients &&
              _scrollController.offset > 0) {
            _scrollController.jumpTo(0);
          }
        });
      }
    }

    var showControls = true;
    if (!_showDetails && video != null) {
      final (ready, standby, playing, failed) = ref.watch(
        playerProvider.select(
          (s) => (
            s.isFirstFrameRendered && s.textureId != null,
            s.lastTelemetry?['preDecodedHit'] == true ||
                s.lastTelemetry?['standbyBufferingHit'] == true,
            s.isPlaying,
            s.status == PlaybackStatus.error,
          ),
        ),
      );
      if ((ready && (!standby || playing)) || failed) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _revealDetails(video.id),
        );
      }
      final candidates = ref.read(watchStandbyCandidatesProvider);
      final hinted =
          ref.read(watchStandbyTextureProvider)?.videoId == video.id ||
          (candidates != null &&
              candidates.ids.contains(video.id) &&
              candidates.expires.isAfter(DateTime.now()));
      showControls = failed || (ready ? !standby : !hinted);
    }
    final isLiked =
        !offline &&
        video != null &&
        ref.watch(
          userPlaylistsProvider.select(
            (lists) => lists.any(
              (list) =>
                  list.id == 'liked_videos' && list.videoIds.contains(video.id),
            ),
          ),
        );
    final isDisliked =
        !offline &&
        video != null &&
        !isLiked &&
        ref.watch(videoRatingProvider.select((ids) => ids.contains(video.id)));
    final isSavedWatchLater =
        video != null &&
        ref.watch(
          userPlaylistsProvider.select(
            (lists) => lists.any(
              (list) =>
                  list.id == 'watch_later' && list.videoIds.contains(video.id),
            ),
          ),
        );
    final isDownloaded =
        !offline &&
        video != null &&
        ref.watch(
          downloadsProvider.select(
            (s) => s.tasks.any((t) => t.videoId == video.id && t.isCompleted),
          ),
        );
    final isLivePlayback = ref.watch(
      playerProvider.select((s) => !s.isOffline && s.showsLiveBadge),
    );
    final hasLiveChat =
        !offline &&
        video != null &&
        (isLivePlayback ||
            video.isLive ||
            watchNext?.liveChatContinuation != null);
    final compactViewerText =
        isLivePlayback &&
            watchNext?.viewCount != null &&
            watchNext!.viewCount! > 0
        ? '${_formatCompactCount(watchNext.viewCount!)} đang xem'
        : null;

    final resolvedChannelId = watchNext?.channelId.isNotEmpty == true
        ? watchNext!.channelId
        : video?.channelId;

    ref.watch(localSubscribedIdsProvider);
    final isChannelSubscribed =
        _showDetails &&
        !offline &&
        resolvedChannelId != null &&
        resolvedChannelId.isNotEmpty &&
        ref
            .read(localSubscribedIdsProvider.notifier)
            .isChannelSubscribed(
              resolvedChannelId,
              remoteHint: watchNext?.isSubscribed ?? false,
            );

    final videoSurface = _VideoPlayerViewport(
      key: _viewportKey,
      showControls: showControls,
      isFullscreen: isFullscreen,
      isVisible: widget.isVisible,
      onToggleFullscreen: _toggleFullscreen,
      onCollapse: _handleCollapse,
      onOptionsTap: () => _showMoreOptions(context),
      onSelectQuality: offline ? null : () => _showQualityPicker(context),
      onSelectSpeed: () => _showSpeedPicker(context),
      onNext: () => ref.read(playerProvider.notifier).skipNext(),
      onPrevious: () => ref.read(playerProvider.notifier).skipPrevious(),
      liveChatOpen: _chatOpen,
      onToggleLiveChat: hasLiveChat
          ? () => setState(() {
              _chatOpen = !_chatOpen;
              if (_chatOpen) _commentsPanelOpen = false;
            })
          : null,
      viewerCountText: compactViewerText,
      isLiked: isLiked,
      isDisliked: isDisliked,
      likeCountLabel: watchNext?.likeCount != null
          ? _formatCompactCount(watchNext!.likeCount!)
          : null,
      commentCountLabel: watchNext?.commentCount != null
          ? _formatCompactCount(watchNext!.commentCount!)
          : null,
      onLike: !offline && video != null
          ? () => _rateVideo(video, dislike: false)
          : null,
      onDislike: !offline && video != null
          ? () => _rateVideo(video, dislike: true)
          : null,
      onComments: !offline && video != null && !hideComments
          ? () {
              final size = MediaQuery.sizeOf(context);
              if (isFullscreen && size.width > size.height) {
                setState(() {
                  _commentsPanelOpen = !_commentsPanelOpen;
                  if (_commentsPanelOpen) _chatOpen = false;
                });
              } else {
                _openComments(context, video);
              }
            }
          : null,
      onSavePlaylist: video != null
          ? () => _openSaveToPlaylist(context, video)
          : null,
      onShare: !offline && video != null ? () => _shareVideo(video) : null,
    );

    if (isFullscreen) {
      final size = MediaQuery.sizeOf(context);
      final isLandscapeLayout = size.width > size.height;
      final showFullscreenChat = hasLiveChat && _chatOpen && widget.isVisible;
      final showFullscreenComments =
          !showFullscreenChat &&
          !offline &&
          !hideComments &&
          video != null &&
          isLandscapeLayout &&
          _commentsPanelOpen &&
          widget.isVisible;
      final panelWidth = (size.width * 0.36).clamp(260.0, 380.0);
      return Container(
        color: Colors.black,
        child: showFullscreenChat
            ? Row(
                children: [
                  Expanded(child: videoSurface),
                  SizedBox(
                    key: const ValueKey('fullscreen_live_chat_panel'),
                    width: (size.width * 0.34).clamp(240.0, 340.0),
                    child: SafeArea(
                      left: false,
                      child: LiveChatOverlay(
                        key: ValueKey(video.id),
                        videoId: video.id,
                        isFullscreenPanel: true,
                        viewerCountText: compactViewerText,
                        continuation: watchNext?.liveChatContinuation,
                        fetch: ref.read(innertubeClientProvider).fetchLiveChat,
                        onClose: () => setState(() => _chatOpen = false),
                      ),
                    ),
                  ),
                ],
              )
            : showFullscreenComments
            ? Row(
                children: [
                  Expanded(child: videoSurface),
                  SizedBox(
                    key: const ValueKey('fullscreen_comments_panel'),
                    width: panelWidth,
                    child: SafeArea(
                      left: false,
                      child: FullscreenCommentsPanel(
                        key: ValueKey('fs-comments-${video.id}'),
                        videoId: video.id,
                        token: watchNext?.commentContinuationToken,
                        count: watchNext?.commentCount,
                        disabled: watchNext?.commentsDisabled == true,
                        waitForWatchNext: true,
                        activeVideoId: () =>
                            ref.read(playerProvider).currentVideo?.id,
                        seek: (time) =>
                            ref.read(playerProvider.notifier).seek(time),
                        onClose: () =>
                            setState(() => _commentsPanelOpen = false),
                      ),
                    ),
                  ),
                ],
              )
            : videoSurface,
      );
    }

    final p = context.palette;
    final canPrefetchRelated =
        !offline &&
        ref.watch(
          playerProvider.select(
            (s) =>
                s.isFirstFrameRendered &&
                !s.isAudioOnlyMode &&
                !s.isOffline &&
                s.status != PlaybackStatus.error &&
                s.status != PlaybackStatus.idle,
          ),
        );

    return Container(
      color: p.canvas,
      child: SafeArea(
        child: _WatchBody(
          viewport: Listener(
            onPointerCancel: (_) => _drag = 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: (_) => _drag = 0,
              onVerticalDragUpdate: (details) {
                _drag += details.delta.dy;
                if (_drag > 0) {
                  widget.onDrag?.call(_drag);
                } else {
                  widget.onDrag?.call(null);
                }
              },
              onVerticalDragCancel: () {
                _drag = 0;
                widget.onDrag?.call(null);
              },
              onVerticalDragEnd: (details) {
                final v = details.primaryVelocity ?? 0;
                if (_drag >= 100 || v > 600) {
                  _handleCollapse();
                } else if (_drag <= -56 || v < -550) {
                  widget.onDrag?.call(null);
                  HapticFeedback.lightImpact();
                  _toggleFullscreen();
                } else {
                  widget.onDrag?.call(null);
                }
                _drag = 0;
              },
              child: videoSurface,
            ),
          ),
          children: [
            if (_showDetails && video != null)
              Expanded(
                child: ViewportPrefetch(
                  onlyWhenExpanded: true,
                  canPrefetch: () => canPrefetchRelated,
                  prefetch: (videos) => ref
                      .read(playerProvider.notifier)
                      .prefetchRelatedCandidates(videos),
                  child: PageScroll(
                    onMore:
                        watchNext?.relatedContinuationToken != null &&
                            watchNext?.relatedError == null
                        ? () => ref
                              .read(playerProvider.notifier)
                              .loadMoreRelated()
                        : null,
                    child: CustomScrollView(
                    key: PageStorageKey('watch-${video.id}'),
                    controller: _scrollController,
                    slivers: [
                      SliverToBoxAdapter(
                        child: VideoMetadataSection(
                          isOffline: offline,
                          onTranscript: offline
                              ? null
                              : () => TranscriptBottomSheet.show(
                                  context,
                                  video.id,
                                ),
                          audioOnly: audioOnly,
                          onSearch: offline
                              ? null
                              : () => _collapseAndNavigateToPage(
                                  SearchScreen.session(),
                                ),
                          onHashtagTap: (query) {
                            if (mounted) {
                              _collapseAndNavigateToPage(
                                SearchScreen.session(initialQuery: query),
                              );
                            }
                          },
                          onTimestampTap: (time) {
                            if (mounted &&
                                ref.read(playerProvider).currentVideo?.id ==
                                    video.id) {
                              ref.read(playerProvider.notifier).seek(time);
                            }
                          },
                          onChannelTap: offline
                              ? null
                              : () {
                                  final channelId = resolvedChannelId;
                                  if (channelId == null || channelId.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Không tìm thấy thông tin kênh',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  _collapseAndNavigateToPage(
                                    ChannelScreen(channelId: channelId),
                                  );
                                },
                          title: watchNext?.title.isNotEmpty == true
                              ? watchNext!.title
                              : video.title,
                          viewCountText: watchNext?.viewCount != null
                              ? '${_formatGroupedInteger(watchNext!.viewCount!)} ${isLivePlayback ? 'đang xem' : 'lượt xem'}'
                              : video.viewCount,
                          publishDateText: watchNext?.publishDateText,
                          description: watchNext?.description ?? '',
                          channelTitle:
                              watchNext?.channelTitle.isNotEmpty == true
                              ? watchNext!.channelTitle
                              : video.author,
                          channelAvatarUrl: watchNext?.channelAvatarUrl,
                          subscriberCountText: watchNext?.subscriberCountText,
                          isSubscribed: isChannelSubscribed,
                          isLiked: isLiked,
                          isSavedWatchLater: isSavedWatchLater,
                          isDownloaded: isDownloaded,
                          likeCount: watchNext?.likeCount,
                          isDisliked: isDisliked,
                          onLike: () => _rateVideo(video, dislike: false),
                          onDislike: () => _rateVideo(video, dislike: true),
                          onShare: () => _shareVideo(video),
                          onWatchLater: () => _toggleWatchLater(
                            context,
                            video,
                            isSavedWatchLater,
                          ),
                          onSavePlaylist: () =>
                              _openSaveToPlaylist(context, video),
                          onSubscribe: () async {
                            if (resolvedChannelId == null ||
                                resolvedChannelId.isEmpty) {
                              return;
                            }
                            final channelTitle =
                                watchNext?.channelTitle.isNotEmpty == true
                                ? watchNext!.channelTitle
                                : (video.author.isNotEmpty
                                      ? video.author
                                      : 'Kênh YouTube');
                            try {
                              await ref
                                  .read(localSubscribedIdsProvider.notifier)
                                  .toggleSubscribe(
                                    SubscribedChannel(
                                      channelId: resolvedChannelId,
                                      title: channelTitle,
                                      avatarUrl: watchNext?.channelAvatarUrl,
                                    ),
                                  );
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      e is SubscriptionSyncException
                                          ? e.toString()
                                          : 'Không thể cập nhật đăng ký.',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                          onBackgroundPlay: !canSwitchAudioOnly
                              ? null
                              : () async {
                                  if (!await _switchAudioOnly(
                                        context,
                                        !audioOnly,
                                      ) ||
                                      !mounted ||
                                      audioOnly) {
                                    return;
                                  }
                                  if (!ref.read(playerProvider).intendsToPlay) {
                                    await ref
                                        .read(playerProvider.notifier)
                                        .resume();
                                  }
                                  if (mounted) _handleCollapse();
                                },
                          onPiP: () => _enterPip(context, ref),
                          onSetSleepTimer: () => _showSleepTimerPicker(context),
                          onDownload: offline
                              ? null
                              : () => showDownloadDialog(context, video),
                        ),
                      ),

                      if (hasLiveChat)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                            child: _chatOpen && widget.isVisible
                                ? LiveChatOverlay(
                                    key: ValueKey(video.id),
                                    videoId: video.id,
                                    viewerCountText: compactViewerText,
                                    continuation:
                                        watchNext?.liveChatContinuation,
                                    fetch: ref
                                        .read(innertubeClientProvider)
                                        .fetchLiveChat,
                                    onClose: () =>
                                        setState(() => _chatOpen = false),
                                  )
                                : InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () =>
                                        setState(() => _chatOpen = true),
                                    child: Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: p.surface,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 8,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: p.live,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Trò chuyện trực tiếp',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: p.inkPrimary,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  compactViewerText ??
                                                      'Nhấn để mở trò chuyện theo thời gian thực',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: p.inkSecondary,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Icon(
                                            KtuberIcons.liveChat,
                                            color: p.inkSecondary,
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      if (!offline &&
                          !isLivePlayback &&
                          watchNext != null &&
                          watchNext.chapters.isNotEmpty)
                        SliverToBoxAdapter(
                          child: _ChaptersStrip(
                            chapters: watchNext.chapters,
                            onSeek: (start) {
                              HapticFeedback.selectionClick();
                              ref.read(playerProvider.notifier).seek(start);
                            },
                            onOpenAll: () => PlayerSeekBar.showChaptersSheet(
                              context,
                              chapters: watchNext.chapters,
                              currentPosition: ref
                                  .read(playerProvider)
                                  .position,
                              onSelect: (start) {
                                if (!mounted ||
                                    ref.read(playerProvider).currentVideo?.id !=
                                        video.id) {
                                  return;
                                }
                                HapticFeedback.selectionClick();
                                ref.read(playerProvider.notifier).seek(start);
                              },
                            ),
                          ),
                        ),
                      if (!offline && !hideComments)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                              vertical: 8.0,
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => _openComments(context, video),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: p.surface,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  'Bình luận',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: p.inkPrimary,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                              if (watchNext?.commentCount !=
                                                  null) ...[
                                                const SizedBox(width: 8),
                                                Text(
                                                  _formatCompactCount(
                                                    watchNext!.commentCount!,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: p.inkSecondary,
                                                    fontSize: 13,
                                                    fontFeatures: const [
                                                      FontFeature.tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          KtuberIcons.chevronDown,
                                          color: p.inkSecondary,
                                          size: 20,
                                        ),
                                      ],
                                    ),
                                    if (watchNext != null &&
                                        watchNext.videoId == video.id &&
                                        !watchNext.commentsDisabled &&
                                        watchNext
                                                .commentContinuationToken
                                                ?.isNotEmpty ==
                                            true)
                                      _CommentPreview(
                                        token:
                                            watchNext.commentContinuationToken!,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      const SliverToBoxAdapter(child: QueueBar()),
                      if (!hideRelated &&
                          watchNext != null &&
                          watchNext.relatedVideos.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: Text(
                              'Video đề xuất tiếp theo',
                              style: TextStyle(
                                color: p.inkPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        RelatedVideosSliverList(
                          videos: watchNext.relatedVideos,
                          prefetchVisible: !offline,
                          onVideoPointerDown: (rel) {
                            ref
                                .read(playerProvider.notifier)
                                .prefetchPointerDown(rel);
                          },
                          onVideoTap: (rel) {
                            ref
                                .read(playerProvider.notifier)
                                .playRelatedVideo(rel);
                          },
                        ),
                      ],
                      if (!hideRelated &&
                          watchNext != null &&
                          (watchNext.relatedContinuationToken != null ||
                              watchNext.loadingRelated ||
                              watchNext.relatedError != null))
                        SliverToBoxAdapter(
                          child: PageFooter(
                            loading: watchNext.loadingRelated,
                            error: watchNext.relatedError,
                            onMore: () => ref
                                .read(playerProvider.notifier)
                                .loadMoreRelated(),
                          ),
                        ),
                    ],
                  ),
                ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WatchBody extends StatelessWidget {
  const _WatchBody({required this.viewport, required this.children});
  final Widget viewport;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, bounds) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: bounds.maxHeight),
          child: viewport,
        ),
        ...children,
      ],
    ),
  );
}

class _CommentPreview extends ConsumerWidget {
  final String token;
  const _CommentPreview({required this.token});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(
      commentsProvider.select((state) {
        if (state.continuationToken != token ||
            state.isLoading ||
            state.errorMessage != null ||
            state.comments.isEmpty) {
          return null;
        }
        return state.comments.first;
      }),
    );
    if (preview == null) return const SizedBox.shrink();
    final p = context.palette;
    final avatar = preview.authorAvatarUrl;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: p.surfaceTonal,
            foregroundImage: avatar != null && avatar.isNotEmpty
                ? CachedNetworkImageProvider(avatar)
                : null,
            child: Icon(KtuberIcons.person, size: 16, color: p.inkSecondary),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              preview.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.inkPrimary, fontSize: 13, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoPlayerViewport extends ConsumerWidget {
  final bool showControls;
  final bool isFullscreen;
  final bool isVisible;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onCollapse;
  final VoidCallback onOptionsTap;
  final VoidCallback? onSelectQuality;
  final VoidCallback? onSelectSpeed;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final bool liveChatOpen;
  final VoidCallback? onToggleLiveChat;
  final String? viewerCountText;
  final bool isLiked;
  final bool isDisliked;
  final String? likeCountLabel;
  final String? commentCountLabel;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;
  final VoidCallback? onComments;
  final VoidCallback? onSavePlaylist;
  final VoidCallback? onShare;

  const _VideoPlayerViewport({
    super.key,
    required this.showControls,
    required this.isFullscreen,
    required this.isVisible,
    required this.onToggleFullscreen,
    required this.onCollapse,
    required this.onOptionsTap,
    this.onSelectQuality,
    this.onSelectSpeed,
    required this.onNext,
    required this.onPrevious,
    this.liveChatOpen = false,
    this.onToggleLiveChat,
    this.viewerCountText,
    this.isLiked = false,
    this.isDisliked = false,
    this.likeCountLabel,
    this.commentCountLabel,
    this.onLike,
    this.onDislike,
    this.onComments,
    this.onSavePlaylist,
    this.onShare,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        _VideoTextureSurface(
          isVisible: isVisible,
          zoomed: isFullscreen && ref.watch(_zoomedProvider),
        ),
        if (showControls && isVisible)
          _ConnectedPlayerControlsOverlay(
            isFullscreen: isFullscreen,
            isVisible: isVisible,
            onToggleFullscreen: onToggleFullscreen,
            onCollapse: onCollapse,
            onOptionsTap: onOptionsTap,
            onSelectQuality: onSelectQuality,
            onSelectSpeed: onSelectSpeed,
            onNext: onNext,
            onPrevious: onPrevious,
            liveChatOpen: liveChatOpen,
            onToggleLiveChat: onToggleLiveChat,
            viewerCountText: viewerCountText,
            isLiked: isLiked,
            isDisliked: isDisliked,
            likeCountLabel: likeCountLabel,
            commentCountLabel: commentCountLabel,
            onLike: onLike,
            onDislike: onDislike,
            onComments: onComments,
            onSavePlaylist: onSavePlaylist,
            onShare: onShare,
          ),
        if (isVisible)
          const Align(
            alignment: Alignment.topCenter,
            child: _PowerPlaybackPills(),
          ),
      ],
    );

    if (isFullscreen) {
      return SizedBox.expand(child: stack);
    }

    final maxPortraitHeight = MediaQuery.sizeOf(context).height * 0.65;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxPortraitHeight),
      child: AspectRatio(aspectRatio: 16 / 9, child: stack),
    );
  }
}

class _PowerPlaybackPills extends ConsumerWidget {
  const _PowerPlaybackPills();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (a, b, offer, undo) = ref.watch(
      playerProvider.select(
        (s) => (s.abLoopStart, s.abLoopEnd, s.sponsorSkipOffer, s.sponsorUndo),
      ),
    );
    if ((a == null || b == null) && offer == null && undo == null) {
      return const SizedBox.shrink();
    }
    final player = ref.read(playerProvider.notifier);
    Widget pill(Widget child) => Material(
      color: Colors.black.withValues(alpha: .8),
      shape: const StadiumBorder(),
      child: child,
    );
    final compact = TextButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    );
    return SafeArea(
      bottom: false,
      minimum: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (a != null && b != null)
              pill(
                Tooltip(
                  message: 'Xóa đoạn lặp A–B',
                  child: TextButton(
                    style: compact,
                    onPressed: player.clearAbLoop,
                    child: Text(
                      'A ${formatPlayerTime(a)} – B ${formatPlayerTime(b)} ×',
                    ),
                  ),
                ),
              ),
            if (undo != null)
              pill(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(left: 10),
                      child: Text(
                        'Đã bỏ qua đoạn tài trợ',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      style: compact,
                      onPressed: player.undoSponsorSkip,
                      child: const Text('Hoàn tác'),
                    ),
                  ],
                ),
              )
            else if (offer != null)
              pill(
                TextButton(
                  style: compact,
                  onPressed: () => player.skipSponsor(offer),
                  child: Text('Bỏ qua ${offer.label}'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _VideoTextureSurface extends ConsumerWidget {
  final bool isVisible;
  final bool zoomed;
  const _VideoTextureSurface({required this.isVisible, this.zoomed = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isVisible) return const SizedBox.shrink();
    final audioOnly = ref.watch(
      playerProvider.select((s) => s.isAudioOnlyMode),
    );
    if (audioOnly) return const _AudioArtwork();
    final videoWidth = ref.watch(playerProvider.select((s) => s.videoWidth));
    final videoHeight = ref.watch(playerProvider.select((s) => s.videoHeight));
    final videoAspect = (videoWidth > 0 && videoHeight > 0)
        ? (videoWidth / videoHeight).clamp(0.25, 4.0)
        : 16 / 9;
    final textureId = ref.watch(playerProvider.select((s) => s.textureId));
    final isFirstFrameRendered = ref.watch(
      playerProvider.select((s) => s.isFirstFrameRendered),
    );
    final (videoId, thumbnailUrl) = ref.watch(
      playerProvider.select(
        (s) => (s.currentVideo?.id, s.currentVideo?.thumbnailUrl ?? ''),
      ),
    );
    final ready = textureId != null && isFirstFrameRendered;
    if (ready) {
      final (telemetry, playing) = ref.watch(
        playerProvider.select((s) => (s.lastTelemetry, s.isPlaying)),
      );
      if (telemetry != null && telemetry['videoId'] == videoId) {
        ref
            .read(watchRasterTimingProvider)
            .observe(telemetry, textureId: textureId, playing: playing);
      }
    }

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (textureId != null)
            FittedBox(
              fit: zoomed ? BoxFit.cover : BoxFit.contain,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: videoWidth > 0 ? videoWidth.toDouble() : 1920,
                height: (videoWidth > 0 ? videoWidth : 1920) / videoAspect,
                child: Texture(textureId: textureId, freeze: !ready),
              ),
            ),
          if (!ready) _VideoPoster(key: ValueKey(videoId), url: thumbnailUrl),
        ],
      ),
    );
  }
}

class _VideoPoster extends StatelessWidget {
  const _VideoPoster({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    key: const ValueKey('video_poster_overlay'),
    child: ColoredBox(
      color: Colors.black,
      child: url.isEmpty
          ? null
          : LayoutBuilder(
              builder: (context, bounds) => CachedNetworkImage(
                imageUrl: url,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                memCacheWidth:
                    (bounds.maxWidth * MediaQuery.devicePixelRatioOf(context))
                        .round()
                        .clamp(160, 1280),
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
    ),
  );
}

class _AudioArtwork extends ConsumerWidget {
  const _AudioArtwork();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (url, localUri) = ref.watch(
      playerProvider.select(
        (s) => (s.currentVideo?.thumbnailUrl ?? '', s.localUri),
      ),
    );
    final uri = localUri == null ? null : Uri.tryParse(localUri);
    final local = uri?.scheme == 'file'
        ? File('${uri!.toFilePath()}.artwork')
        : null;
    final saved = local?.existsSync() == true ? local : null;
    Widget artwork({required bool backdrop, required double width}) {
      final fallback = backdrop
          ? const SizedBox.expand()
          : const Center(
              child: Icon(KtuberIcons.music, color: Colors.white70, size: 44),
            );
      if (saved != null) {
        return Image.file(
          saved,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        );
      }
      return url.isEmpty
          ? fallback
          : CachedNetworkImage(
              imageUrl: url,
              memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                  .round()
                  .clamp(160, 1280),
              fit: BoxFit.cover,
              errorWidget: (_, _, _) => fallback,
              placeholder: (_, _) => fallback,
            );
    }

    return LayoutBuilder(
      key: const ValueKey('audio_player_artwork'),
      builder: (context, bounds) => ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xff222228), Color(0xff161619)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
            ),
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: artwork(backdrop: true, width: bounds.maxWidth),
            ),
            const ColoredBox(color: Color(0x88161619)),
            Align(
              alignment: const Alignment(0, -.15),
              child: FractionallySizedBox(
                widthFactor: .46,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: bounds.maxHeight * .64,
                  ),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: ColoredBox(
                        color: const Color(0xff28282f),
                        child: artwork(
                          backdrop: false,
                          width: bounds.maxWidth * .46,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const Positioned(
              top: 12,
              left: 12,
              child: Tooltip(
                message: 'Chỉ âm thanh',
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: Color(0xaa161619),
                  foregroundColor: Colors.white,
                  child: Icon(KtuberIcons.headphones, size: 17),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveCaptionOverlay extends ConsumerWidget {
  final bool isVisible;

  final bool controlsVisible;

  const _LiveCaptionOverlay({
    required this.isVisible,
    required this.controlsVisible,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isVisible) return const SizedBox.shrink();
    final error = ref.watch(playerProvider.select((s) => s.captionError));
    if (error != null && controlsVisible) {
      return Align(
        alignment: Alignment.topCenter,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.black87,
            ),
            onPressed: () => ref
                .read(playerProvider.notifier)
                .selectCaptionTrack(error.track),
            child: Text('${error.message} · Thử lại'),
          ),
        ),
      );
    }
    final lines = ref.watch(playerProvider.select((s) => s.captionLines));
    if (lines.isEmpty) return const SizedBox.shrink();

    final position = ref.watch(playerProvider.select((s) => s.position));
    return CaptionOverlay(
      position: position,
      lines: lines,
      secondaryLines: ref.watch(
        playerProvider.select((s) => s.secondaryCaptionLines),
      ),
      captionBgOpacity: ref.watch(
        settingsProvider.select((s) => s.captionBgOpacity),
      ),
      captionFontScale: ref.watch(
        settingsProvider.select((s) => s.captionFontScale),
      ),
      controlsVisible: controlsVisible,
    );
  }
}

final _storyboardProvider = Provider.autoDispose<StoryboardSpec?>((ref) {
  final raw = ref.watch(playerProvider.select((s) => s.storyboardSpec));
  return StoryboardSpec.tryParse(raw);
});

class _LivePlayerSeekBar extends ConsumerWidget {
  final bool isVisible;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration?>? onSeekPreview;
  final VoidCallback onSeekToLiveEdge;
  final String? viewerCountText;
  final Widget? trailing;

  const _LivePlayerSeekBar({
    required this.isVisible,
    required this.onSeek,
    required this.onSeekPreview,
    required this.onSeekToLiveEdge,
    this.viewerCountText,
    this.trailing,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isVisible) return const SizedBox.shrink();

    final position = ref.watch(playerProvider.select((s) => s.position));
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final bufferPosition = ref.watch(
      playerProvider.select((s) => s.bufferPosition),
    );
    final defaultPositionMs = ref.watch(
      playerProvider.select((s) => s.defaultPositionMs),
    );
    final liveOffsetMs = ref.watch(
      playerProvider.select((s) => s.liveOffsetMs),
    );
    final isLiveDvrEnabled = ref.watch(
      playerProvider.select((s) => s.isLiveDvrEnabled),
    );

    return PlayerSeekBar(
      sponsorSegments: ref.watch(
        playerProvider.select((s) => s.sponsorSegments),
      ),
      abLoopStart: ref.watch(playerProvider.select((s) => s.abLoopStart)),
      abLoopEnd: ref.watch(playerProvider.select((s) => s.abLoopEnd)),
      chapters:
          ref.watch(playerProvider.select((s) => s.watchNextData?.chapters)) ??
          const [],
      storyboard: ref.watch(_storyboardProvider),
      isLive: ref.watch(
        playerProvider.select((s) => !s.isOffline && s.showsLiveBadge),
      ),
      isSeekable: ref.watch(playerProvider.select((s) => s.isSeekable)),
      durationKnown: ref.watch(playerProvider.select((s) => s.durationKnown)),
      isLiveDvrEnabled: isLiveDvrEnabled,
      defaultPositionMs: defaultPositionMs,
      liveOffsetMs: liveOffsetMs,
      viewerCountText: viewerCountText,
      trailing: trailing,
      position: position,
      duration: duration,
      bufferPosition: bufferPosition,
      onSeek: onSeek,
      onSeekPreview: onSeekPreview,
      onSeekToLiveEdge: onSeekToLiveEdge,
    );
  }
}

class _ConnectedPlayerControlsOverlay extends ConsumerWidget {
  final bool isFullscreen;
  final bool isVisible;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onCollapse;
  final VoidCallback onOptionsTap;
  final VoidCallback? onSelectQuality;
  final VoidCallback? onSelectSpeed;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final bool liveChatOpen;
  final VoidCallback? onToggleLiveChat;
  final String? viewerCountText;
  final bool isLiked;
  final bool isDisliked;
  final String? likeCountLabel;
  final String? commentCountLabel;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;
  final VoidCallback? onComments;
  final VoidCallback? onSavePlaylist;
  final VoidCallback? onShare;

  const _ConnectedPlayerControlsOverlay({
    required this.isFullscreen,
    required this.isVisible,
    required this.onToggleFullscreen,
    required this.onCollapse,
    required this.onOptionsTap,
    this.onSelectQuality,
    this.onSelectSpeed,
    required this.onNext,
    required this.onPrevious,
    this.liveChatOpen = false,
    this.onToggleLiveChat,
    this.viewerCountText,
    this.isLiked = false,
    this.isDisliked = false,
    this.likeCountLabel,
    this.commentCountLabel,
    this.onLike,
    this.onDislike,
    this.onComments,
    this.onSavePlaylist,
    this.onShare,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    final isCompleted = ref.watch(
      playerProvider.select((s) => s.status == PlaybackStatus.completed),
    );
    final isLive = ref.watch(
      playerProvider.select((s) => !s.isOffline && s.showsLiveBadge),
    );
    final (isBuffering, playWhenReady) = ref.watch(
      playerProvider.select((s) => (s.isLoading, s.playWhenReady)),
    );
    final hasError = ref.watch(
      playerProvider.select((s) => s.status == PlaybackStatus.error),
    );
    final errorMessage = ref.watch(
      playerProvider.select((s) => s.errorMessage),
    );
    final errorDiagnostic = ref.watch(
      playerProvider.select((s) => s.lastDiagnostic),
    );

    final (offline, audioOnly) = ref.watch(
      playerProvider.select((s) => (s.isOffline, s.isAudioOnlyMode)),
    );
    final videoId = ref.watch(playerProvider.select((s) => s.currentVideo?.id));
    final title = ref.watch(
      playerProvider.select((s) {
        final wn = s.watchNextData?.title;
        return (wn != null && wn.isNotEmpty) ? wn : s.currentVideo?.title;
      }),
    );
    final channelTitle = ref.watch(
      playerProvider.select((s) {
        final wn = s.watchNextData?.channelTitle;
        return (wn != null && wn.isNotEmpty) ? wn : s.currentVideo?.author;
      }),
    );
    final selectedQuality = ref.watch(
      playerProvider.select((s) => s.selectedQuality),
    );
    final captionsEnabled = ref.watch(
      playerProvider.select((s) => s.selectedCaptionTrack != null),
    );
    final captionsAvailable = ref.watch(
      playerProvider.select((s) => s.captionTracks.isNotEmpty),
    );
    final hasNext = ref.watch(canSkipNextProvider);
    final autoplay = ref.watch(
      settingsProvider.select((s) => s.autoplayEnabled),
    );
    final isLooping = ref.watch(playerProvider.select((s) => s.isLooping));
    final chapters =
        ref.watch(playerProvider.select((s) => s.watchNextData?.chapters)) ??
        const <VideoChapter>[];

    final service = ref.read(playerServiceProvider);
    final ValueChanged<Duration?>? preview =
        videoId == null || offline || audioOnly || isLive || !isVisible
        ? null
        : (target) => service.previewSeek(videoId, target);

    return PlayerControlsOverlay(
      key: ValueKey((videoId, isVisible)),
      onSeekPreview: preview,
      autoplayOverlay: isVisible ? const AutoplayCountdownOverlay() : null,
      playbackRate: ref.watch(playerProvider.select((s) => s.playbackRate)),
      onSpeed: ref.read(playerProvider.notifier).setSpeed,
      isLooping: isLooping,
      onToggleLoop: isLive
          ? null
          : () => ref.read(playerProvider.notifier).toggleLoop(!isLooping),
      chapters: chapters,
      onOpenChapters: !isLive && chapters.isNotEmpty
          ? () => PlayerSeekBar.showChaptersSheet(
              context,
              chapters: chapters,
              currentPosition: ref.read(playerProvider).position,
              onSelect: (start) {
                if (videoId == null ||
                    ref.read(playerProvider).currentVideo?.id != videoId) {
                  return;
                }
                HapticFeedback.selectionClick();
                ref.read(playerProvider.notifier).seek(start);
              },
            )
          : null,
      ambientProgress: isVisible && !isFullscreen && !audioOnly
          ? const _AmbientBottomProgressBar()
          : null,
      zoomed: isFullscreen && ref.watch(_zoomedProvider),
      onToggleZoom: audioOnly
          ? null
          : () => ref.read(_zoomedProvider.notifier).update((v) => !v),
      captionsBuilder: (visible) =>
          _LiveCaptionOverlay(isVisible: isVisible, controlsVisible: visible),
      captionsEnabled: captionsEnabled,
      onCaptions: !captionsAvailable && !captionsEnabled
          ? null
          : () {
              final state = ref.read(playerProvider);
              final tracks = state.captionTracks;
              final selected = state.selectedCaptionTrack;
              if (selected == null && tracks.isEmpty) return;
              final target = selected == null
                  ? CaptionTrack.preferred(
                      tracks,
                      ref.read(settingsProvider).captionLanguageCode,
                    )
                  : null;
              ref.read(playerProvider.notifier).selectCaptionTrack(target);
            },
      onPip: () => _enterPip(context, ref),
      autoplayEnabled: autoplay,
      onToggleAutoplay: offline || isLive
          ? null
          : () {
              ref.read(settingsProvider.notifier).setAutoplayEnabled(!autoplay);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    autoplay ? 'Đã tắt tự động phát' : 'Đã bật tự động phát',
                  ),
                ),
              );
            },
      isPlaying: isPlaying,
      playWhenReady: playWhenReady,
      isCompleted: isCompleted,
      isLive: isLive,
      isBuffering: isBuffering,
      hasError: hasError,
      errorMessage: errorMessage,
      errorDiagnostic: errorDiagnostic,
      onRetry: () {
        ref.read(playerProvider.notifier).retryCurrentVideo();
      },
      onOpenYouTube: offline || videoId == null
          ? null
          : () async {
              if (ref.read(playerProvider).currentVideo?.id != videoId) return;
              final opened = await systemPlayer<bool>(
                'openYouTubeVideo',
                videoId,
              );
              if (opened != true && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Không thể mở YouTube.')),
                );
              }
            },
      position: Duration.zero,
      duration: Duration.zero,
      bufferPosition: Duration.zero,
      isFullscreen: isFullscreen,
      gesturesEnabled: ref.watch(
        settingsProvider.select((s) => s.gesturesEnabled),
      ),
      doubleTapSeekSeconds: ref.watch(
        settingsProvider.select((s) => s.doubleTapSeekSeconds),
      ),
      readPosition: () => ref.read(playerProvider).position,
      readDuration: () => ref.read(playerProvider).duration,
      readIsSeekable: () {
        final s = ref.read(playerProvider);
        return s.isSeekable && s.durationKnown;
      },
      readLiveTimeline: () => ref.read(playerProvider).liveTimeline,
      isSeekable: ref.watch(playerProvider.select((s) => s.isSeekable)),
      durationKnown: ref.watch(playerProvider.select((s) => s.durationKnown)),
      seekBarBuilder: (trailing) => _LivePlayerSeekBar(
        isVisible: isVisible,
        viewerCountText: viewerCountText,
        trailing: trailing,
        onSeek: (pos) => ref.read(playerProvider.notifier).seek(pos),
        onSeekPreview: preview,
        onSeekToLiveEdge: () =>
            ref.read(playerProvider.notifier).seekToLiveEdge(),
      ),
      onPlayPause: () {
        if (ref.read(playerProvider).intendsToPlay) {
          ref.read(playerProvider.notifier).pause();
        } else {
          ref.read(playerProvider.notifier).resume();
        }
      },
      onSeek: (pos) {
        ref.read(playerProvider.notifier).seek(pos);
      },
      onSeekToLiveEdge: () =>
          ref.read(playerProvider.notifier).seekToLiveEdge(),
      onToggleFullscreen: onToggleFullscreen,
      onCollapse: onCollapse,
      onOptionsTap: onOptionsTap,
      onNext: hasNext ? onNext : null,
      onPrevious: onPrevious,
      title: title,
      channelTitle: channelTitle,
      selectedQuality: selectedQuality,
      onSelectQuality: onSelectQuality,
      onSelectSpeed: onSelectSpeed,
      liveChatOpen: liveChatOpen,
      onToggleLiveChat: onToggleLiveChat,
      isLiked: isLiked,
      isDisliked: isDisliked,
      likeCountLabel: likeCountLabel,
      commentCountLabel: commentCountLabel,
      onLike: onLike,
      onDislike: onDislike,
      onComments: onComments,
      onSavePlaylist: onSavePlaylist,
      onShare: onShare,
      onControlsShown: () => ref
          .read(playerProvider.notifier)
          .warmUpNextStandby(fromControls: true),
    );
  }
}

class _AmbientBottomProgressBar extends ConsumerWidget {
  const _AmbientBottomProgressBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = ref.watch(
      playerProvider.select((s) => (s.progress * 200).round().clamp(0, 200)),
    );
    final isLive = ref.watch(
      playerProvider.select((s) => !s.isOffline && s.showsLiveBadge),
    );
    final fraction = step / 200.0;
    return SizedBox(
      key: const ValueKey('ambient_bottom_progress'),
      height: 2.5,
      child: ColoredBox(
        color: const Color(0x33FFFFFF),
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: fraction,
          child: ColoredBox(
            color: isLive
                ? KtuberPalette.dark.live
                : KtuberPalette.dark.actionBg,
          ),
        ),
      ),
    );
  }
}

class _ChaptersStrip extends ConsumerWidget {
  final List<VideoChapter> chapters;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onOpenAll;

  const _ChaptersStrip({
    required this.chapters,
    required this.onSeek,
    required this.onOpenAll,
  });

  static String _formatChapterTimestamp(Duration d) {
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h == 0 ? '$m:$s' : '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final activeIndex = ref.watch(
      playerProvider.select(
        (s) => chapters.lastIndexWhere((c) => c.start <= s.position),
      ),
    );
    return Padding(
      key: const ValueKey('watch_chapters_strip'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'Các chương (${chapters.length})',
                style: TextStyle(
                  color: p.inkPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: onOpenAll,
                style: TextButton.styleFrom(
                  foregroundColor: p.inkSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Xem tất cả', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: chapters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final chapter = chapters[index];
                final selected = index == activeIndex;
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onSeek(chapter.start),
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 112,
                      maxWidth: 176,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: selected ? p.selectBg : p.surfaceTonal,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _formatChapterTimestamp(chapter.start),
                          style: TextStyle(
                            color: selected ? p.selectFg : p.inkSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          chapter.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected ? p.selectFg : p.inkPrimary,
                            fontSize: 12,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
