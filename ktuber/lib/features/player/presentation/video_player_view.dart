import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/download/ktuber_downloader_service.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../feed/presentation/widgets/pagination.dart';
import '../../../../core/player/pip_controller.dart';
import '../../../../core/player/system_player.dart';
import '../../../../core/innertube/models/caption_track.dart';
import 'widgets/live_chat_overlay.dart';
import '../../../../core/player/player_state.dart';
import '../../../../core/player/playback_queue.dart';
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
import '../../subscriptions/providers/subscriptions_provider.dart';
import '../providers/player_provider.dart';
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

  /// Pushes a browsing page into the selected tab, not the root Navigator.
  final ValueChanged<Widget>? onBrowse;

  /// Downward travel in pixels, or null to spring back.
  final ValueChanged<double?>? onDrag;

  /// When false (kept mounted offstage inside PersistentShell while collapsed
  /// to Miniplayer), high-frequency seekbar/caption listeners are suspended AND
  /// the [Texture] widget is unmounted so at most ONE [Texture] per `textureId`
  /// is ever mounted in the widget tree (prevents Impeller dual-Texture issues).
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
  final _pendingRatings = <String>{};
  final _disliked = <String>{};

  Future<void> _rate(VideoItem video, {required bool dislike}) async {
    if (!_pendingRatings.add(video.id)) return;
    try {
      final playlists = ref.read(userPlaylistsProvider.notifier);
      if (dislike) {
        await playlists.removeVideoFromPlaylist('liked_videos', video.id);
      } else {
        await playlists.toggleVideoInPlaylist(
          'liked_videos',
          video.id,
          video: video,
        );
      }
      if (!mounted) return;
      setState(() {
        if (dislike && !_disliked.contains(video.id)) {
          _disliked.add(video.id);
        } else {
          _disliked.remove(video.id);
        }
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể lưu đánh giá.')),
        );
      }
    } finally {
      _pendingRatings.remove(video.id);
    }
  }

  double _drag = 0;
  String? _lastVideoId;
  bool _landscape = false;
  bool _chatOpen = false;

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
    SystemChrome.setPreferredOrientations(
      fullscreen
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [DeviceOrientation.portraitUp],
    );
    SystemChrome.setEnabledSystemUIMode(
      fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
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

  void _browse(Widget page) {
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

  Future<void> _share(VideoItem video) async {
    final seconds = ref.read(playerProvider).position.inSeconds;
    final link = 'https://youtu.be/${Uri.encodeComponent(video.id)}';
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => PlayerSheet(
        title: 'Chia sẻ',
        children: [
          PlayerOption(
            icon: Icons.share_outlined,
            label: 'Chia sẻ liên kết',
            onTap: () => Navigator.pop(ctx, 'share'),
          ),
          if (!video.isLive)
            PlayerOption(
              icon: Icons.schedule,
              label:
                  'Chia sẻ từ ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
              onTap: () => Navigator.pop(ctx, 'timestamp'),
            ),
          PlayerOption(
            icon: Icons.copy_outlined,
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
      } else if (await shareText(
        choice == 'timestamp' ? '$link?t=$seconds' : link,
        subject: video.title,
      )) {
        return;
      }
      notice = 'Đã sao chép liên kết video';
    } catch (_) {
      notice = 'Không thể sao chép liên kết.';
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice)));
    }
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

          return PlayerMoreOptionsSheet(
            currentQuality: selectedQuality,
            currentAudioTrack: selectedAudioTrack,
            currentSpeed: playbackRate,
            isLooping: isLooping,
            sleepTimerRemainingText: sheetRef.watch(sleepTimerLabelProvider),
            onSelectQuality: () {
              Navigator.pop(ctx);
              _showQualityPicker(context);
            },
            onSelectAudioTrack: () {
              Navigator.pop(ctx);
              _showAudioTrackPicker(context);
            },
            captionLabel:
                selectedCaptionTrack?.name ??
                (captionTracks.isEmpty ? 'Không có' : 'Tắt'),
            onSelectCaptions: () {
              Navigator.pop(ctx);
              showModalBottomSheet<void>(
                context: context,
                backgroundColor: Colors.transparent,
                builder: (_) => Consumer(
                  builder: (_, ref, _) {
                    final (id, tracks, selected) = ref.watch(
                      playerProvider.select(
                        (s) => (
                          s.currentVideo?.id,
                          s.captionTracks,
                          s.selectedCaptionTrack,
                        ),
                      ),
                    );
                    return CaptionSelectorSheet(
                      key: ValueKey((id, tracks)),
                      tracks: tracks,
                      selectedTrack: selected,
                      captionFontScale: ref.watch(
                        settingsProvider.select((s) => s.captionFontScale),
                      ),
                      onFontScale: ref
                          .read(settingsProvider.notifier)
                          .setCaptionFontScale,
                      onSelected: (track) {
                        final current = ref.read(playerProvider);
                        if (id == null ||
                            current.currentVideo?.id != id ||
                            (track != null &&
                                !current.captionTracks.contains(track))) {
                          return;
                        }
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
            if (extractMs != null) ('Extract Latency', '$extractMs ms'),
            if (selectedAudioTrack != null)
              ('Âm thanh', selectedAudioTrack.displayName),
            if (textureId != null) ('Texture ID', '$textureId'),
          ];

          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFF212121),
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.analytics_outlined,
                            color: Colors.redAccent,
                            size: 20,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Thống kê tốc độ phát (TTFF)',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(color: Colors.white12, height: 1),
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
                                  style: const TextStyle(
                                    color: Colors.white60,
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
                                  style: const TextStyle(
                                    color: Colors.white,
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
            // Cancel a held selection if autoplay or a track update replaces
            // the rows. Recheck on release in case the frame is still queued.
            key: ValueKey((id, options)),
            availableQualities: options.isEmpty ? const ['Auto'] : options,
            selectedQuality: selected ?? 'Auto',
            onQualitySelected: (quality) {
              final current = ref.read(playerProvider);
              if (id == null ||
                  current.currentVideo?.id != id ||
                  (quality != 'Auto' &&
                      !current.availableQualities.contains(quality))) {
                return;
              }
              ref.read(playerProvider.notifier).setQuality(quality);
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
              ref.read(playerProvider.notifier).setAudioTrack(track);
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

  void _showDownloadDialog(BuildContext context, VideoItem video) async {
    final client = ref.read(innertubeClientProvider);
    try {
      final manifest = await client.getPlayerManifest(video.id);
      if (!context.mounted) return;
      showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => DownloadQualityDialog(
          manifest: manifest,
          videoTitle: video.title,
          onSelectFormat: (format, isAudio) async {
            if (!context.mounted) return;
            try {
              await ref
                  .read(downloadsProvider.notifier)
                  .startDownload(
                    video: video,
                    format: format,
                    isAudioOnly: isAudio,
                  );
            } catch (_) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Không thể bắt đầu tải xuống. Vui lòng thử lại.',
                  ),
                ),
              );
              return;
            }
            if (!context.mounted) return;
            final label =
                format.qualityLabel ??
                '.${KtuberDownloaderService.resolveFileExtension(format, isAudioOnly: isAudio)}';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Bắt đầu tải ${video.title} ($label)'),
                backgroundColor: const Color(0xFF212121),
              ),
            );
          },
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không thể lấy danh sách tải: $e')),
        );
      }
    }
  }

  void _showCommentsSheet(
    BuildContext context,
    String? commentToken,
    int? count,
    bool disabled,
  ) {
    if (!disabled && commentToken != null && commentToken.isNotEmpty) {
      // Join a pending page for this video only. CommentsNotifier resets
      // rows on a new token and drops late results from older generations.
      final pending = ref.read(commentsProvider);
      if (!pending.isLoading || pending.continuationToken != commentToken) {
        final notifier = ref.read(commentsProvider.notifier);
        if (pending.errorMessage != null &&
            pending.continuationToken == commentToken) {
          notifier.loadInitialComments(null);
        }
        notifier.loadInitialComments(commentToken);
      }
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Consumer(
          builder: (context, ref, _) {
            final loaded = ref.watch(commentsProvider);
            final commentsState =
                !disabled &&
                    commentToken?.isNotEmpty == true &&
                    loaded.continuationToken == commentToken
                ? loaded
                : const CommentsState();
            return CommentsBottomSheet(
              commentCountText: count != null ? '$count' : '',
              commentsDisabled: disabled,
              comments: commentsState.comments,
              isLoading: commentsState.isLoading,
              onSortChanged: null,
              onLoadReplies: (token) =>
                  ref.read(innertubeClientProvider).fetchComments(token),
              onLoadMore: () {
                if (commentsState.continuationToken != null) {
                  ref.read(commentsProvider.notifier).loadMore();
                }
              },
              onTimestampTap: (d) {
                ref.read(playerProvider.notifier).seek(d);
                Navigator.pop(ctx);
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watch ONLY low-frequency structural fields here. High-frequency position /
    // buffer ticks are completely isolated inside _LivePlayerSeekBar & _LiveCaptionOverlay.
    final isFullscreen = ref.watch(playerFullscreenProvider);
    if (ref.watch(isInPipModeProvider)) {
      return widget.isVisible
          ? VideoPlayerView.pipSurface
          : const SizedBox.shrink();
    }

    final video = ref.watch(playerProvider.select((s) => s.currentVideo));
    final watchNext = ref.watch(playerProvider.select((s) => s.watchNextData));

    if (video != null && _lastVideoId != video.id) {
      final previousId = _lastVideoId;
      _lastVideoId = video.id;
      _chatOpen = false;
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

    final isLiked =
        video != null &&
        ref.watch(
          userPlaylistsProvider.select(
            (lists) => lists.any(
              (list) =>
                  list.id == 'liked_videos' && list.videoIds.contains(video.id),
            ),
          ),
        );

    final resolvedChannelId = watchNext?.channelId.isNotEmpty == true
        ? watchNext!.channelId
        : video?.channelId;

    // Reads ONLY local subscribed IDs — never triggers subscriptionsProvider / getHomeFeed()!
    final isChannelSubscribed =
        resolvedChannelId != null &&
        resolvedChannelId.isNotEmpty &&
        ref.watch(
          localSubscribedIdsProvider.select(
            (ids) => ids.contains(resolvedChannelId),
          ),
        );

    final videoSurface = _VideoPlayerViewport(
      key: _viewportKey,
      isFullscreen: isFullscreen,
      isVisible: widget.isVisible,
      onToggleFullscreen: _toggleFullscreen,
      onCollapse: _handleCollapse,
      onOptionsTap: () => _showMoreOptions(context),
      onNext: () => ref.read(playerProvider.notifier).skipNext(),
      onPrevious: () => ref.read(playerProvider.notifier).skipPrevious(),
    );

    if (isFullscreen) {
      return Container(color: Colors.black, child: videoSurface);
    }

    return Container(
      color: const Color(0xFF0F0F0F),
      child: SafeArea(
        child: _WatchBody(
          viewport: Listener(
            onPointerCancel: (_) => _drag = 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: (_) => _drag = 0,
              onVerticalDragUpdate: (details) {
                _drag = (_drag + details.delta.dy).clamp(0.0, double.infinity);
                widget.onDrag?.call(_drag);
              },
              onVerticalDragCancel: () => widget.onDrag?.call(null),
              onVerticalDragEnd: (details) {
                if (_drag >= 100 || (details.primaryVelocity ?? 0) > 600) {
                  _handleCollapse();
                } else {
                  widget.onDrag?.call(null);
                }
              },
              child: videoSurface,
            ),
          ),
          children: [
            if (video != null)
              Expanded(
                child: PageScroll(onMore: watchNext?.relatedContinuationToken != null && watchNext?.relatedError == null
                    ? () => ref.read(playerProvider.notifier).loadMoreRelated() : null,
                  child: CustomScrollView(
                  key: PageStorageKey('watch-${video.id}'),
                  controller: _scrollController,
                  slivers: [
                    // Video Metadata & Action Buttons
                    SliverToBoxAdapter(
                      child: VideoMetadataSection(
                        onSearch: () => _browse(SearchScreen.session()),
                        onHashtagTap: (query) {
                          if (mounted) {
                            _browse(SearchScreen.session(initialQuery: query));
                          }
                        },
                        onTimestampTap: (time) {
                          if (mounted &&
                              ref.read(playerProvider).currentVideo?.id ==
                                  video.id) {
                            ref.read(playerProvider.notifier).seek(time);
                          }
                        },
                        onChannelTap: () {
                          final channelId = resolvedChannelId;
                          if (channelId == null || channelId.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Không tìm thấy thông tin kênh'),
                              ),
                            );
                            return;
                          }
                          _browse(ChannelScreen(channelId: channelId));
                        },
                        title: watchNext?.title.isNotEmpty == true
                            ? watchNext!.title
                            : video.title,
                        viewCountText: watchNext?.viewCount != null
                            ? '${watchNext!.viewCount} lượt xem'
                            : video.viewCount,
                        publishDateText: watchNext?.publishDateText,
                        description: watchNext?.description ?? '',
                        channelTitle: watchNext?.channelTitle.isNotEmpty == true
                            ? watchNext!.channelTitle
                            : video.author,
                        channelAvatarUrl: watchNext?.channelAvatarUrl,
                        subscriberCountText: watchNext?.subscriberCountText,
                        isSubscribed: isChannelSubscribed,
                        isLiked: isLiked,
                        isDisliked: !isLiked && _disliked.contains(video.id),
                        onLike: () => _rate(video, dislike: false),
                        onDislike: () => _rate(video, dislike: true),
                        onShare: () => _share(video),
                        onSavePlaylist: () {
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
                                _browse(
                                  PlaylistScreen.local(list, {
                                    for (final item in history)
                                      item.video.id: item.video,
                                  }),
                                );
                              },
                            ),
                          );
                        },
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
                            await ref.read(localSubscribedIdsProvider.notifier).toggleSubscribe(
                                SubscribedChannel(
                                  channelId: resolvedChannelId,
                                  title: channelTitle,
                                  avatarUrl: watchNext?.channelAvatarUrl,
                                ),
                              );
                          } catch (e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is SubscriptionSyncException ? e.toString() : 'Không thể cập nhật đăng ký.')));
                          }
                        },
                        onBackgroundPlay: () async {
                          final player = ref.read(playerProvider.notifier);
                          final enabled = await player.setAudioOnlyMode(true);
                          if (!context.mounted) return;
                          if (!enabled) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Không thể bật chế độ chỉ âm thanh')),
                            );
                            return;
                          }
                          if (!ref.read(playerProvider).isPlaying) await player.resume();
                          if (mounted) _handleCollapse();
                        },
                        onPiP: () => _enterPip(context, ref),
                        onSetSleepTimer: () => _showSleepTimerPicker(context),
                        onDownload: () => _showDownloadDialog(context, video),
                      ),
                    ),

                    if (video.isLive || watchNext?.liveChatContinuation != null)
                      SliverToBoxAdapter(
                        child: _chatOpen && widget.isVisible
                            ? LiveChatOverlay(
                                key: ValueKey((
                                  video.id,
                                  watchNext?.liveChatContinuation,
                                )),
                                continuation: watchNext?.liveChatContinuation,
                                fetch: ref
                                    .read(innertubeClientProvider)
                                    .fetchLiveChat,
                                onClose: () =>
                                    setState(() => _chatOpen = false),
                              )
                            : TextButton.icon(
                                icon: const Icon(Icons.chat_bubble_outline),
                                label: const Text('Trò chuyện trực tiếp'),
                                onPressed: () =>
                                    setState(() => _chatOpen = true),
                              ),
                      ),
                    // Comments Preview Card
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16.0,
                          vertical: 8.0,
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _showCommentsSheet(
                            context,
                            watchNext?.commentContinuationToken,
                            watchNext?.commentCount,
                            watchNext?.commentsDisabled == true,
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF212121),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    const Flexible(
                                      flex: 2,
                                      child: Text(
                                        'Bình luận',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Color(0xFFF1F1F1),
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        watchNext?.commentCount?.toString() ??
                                            '',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFAAAAAA),
                                          fontSize: 13,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      color: Color(0xFFAAAAAA),
                                      size: 22,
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
                                    token: watchNext.commentContinuationToken!,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SliverToBoxAdapter(child: QueueBar()),
                    // Related Videos (virtualized SliverList, zero shrinkWrap!)
                    if (watchNext != null &&
                        watchNext.relatedVideos.isNotEmpty) ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            'Video đề xuất tiếp theo',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      RelatedVideosSliverList(
                        videos: watchNext.relatedVideos,
                        onVideoPointerDown: (rel) {
                          ref
                              .read(playerProvider.notifier)
                              .prefetchPointerDown(rel.id);
                        },
                        onVideoTap: (rel) {
                          ref.read(playerProvider.notifier).playVideo(rel);
                        },
                      ),
                    ],
                    if (watchNext != null && (watchNext.relatedContinuationToken != null || watchNext.loadingRelated || watchNext.relatedError != null))
                      SliverToBoxAdapter(child: PageFooter(loading: watchNext.loadingRelated,
                        error: watchNext.relatedError, onMore: () => ref.read(playerProvider.notifier).loadMoreRelated())),
                  ],
                )),
              ),
          ],
        ),
      ),
    );
  }
}

// Scaffold already deducts the keyboard. The media size alone would let a
// non-flex viewport overflow this column when the landscape IME is visible.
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

/// Only use already loaded data for this video's token. Do not fetch a
/// comments page or surface a previous video's preview on player startup.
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
    final avatar = preview.authorAvatarUrl;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: const Color(0xFF393939),
            foregroundImage: avatar != null && avatar.isNotEmpty
                ? CachedNetworkImageProvider(avatar)
                : null,
            child: const Icon(
              Icons.person_outline,
              size: 16,
              color: Colors.white70,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              preview.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFF1F1F1),
                fontSize: 13,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoPlayerViewport extends ConsumerWidget {
  final bool isFullscreen;
  final bool isVisible;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onCollapse;
  final VoidCallback onOptionsTap;
  final VoidCallback onNext;
  final VoidCallback onPrevious;

  const _VideoPlayerViewport({
    super.key,
    required this.isFullscreen,
    required this.isVisible,
    required this.onToggleFullscreen,
    required this.onCollapse,
    required this.onOptionsTap,
    required this.onNext,
    required this.onPrevious,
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
        _ConnectedPlayerControlsOverlay(
          isFullscreen: isFullscreen,
          isVisible: isVisible,
          onToggleFullscreen: onToggleFullscreen,
          onCollapse: onCollapse,
          onOptionsTap: onOptionsTap,
          onNext: onNext,
          onPrevious: onPrevious,
        ),
      ],
    );

    if (isFullscreen) {
      // Fill the full viewport so controls never overflow on vertical/narrow videos,
      // while _VideoTextureSurface centers AspectRatio(videoAspect) internally.
      return SizedBox.expand(child: stack);
    }

    final maxPortraitHeight = MediaQuery.sizeOf(context).height * 0.65;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxPortraitHeight),
      child: AspectRatio(aspectRatio: 16 / 9, child: stack),
    );
  }
}

/// Renders Flutter [Texture] directly over Media3's SurfaceProducer, with a
/// thumbnail poster that smoothly fades out (~100 ms) ONLY once
/// [isFirstFrameRendered] becomes true (eliminates startup black flash).
class _VideoTextureSurface extends ConsumerWidget {
  final bool isVisible;

  final bool zoomed;
  const _VideoTextureSurface({required this.isVisible, this.zoomed = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final videoWidth = ref.watch(playerProvider.select((s) => s.videoWidth));
    final videoHeight = ref.watch(playerProvider.select((s) => s.videoHeight));
    final videoAspect = (videoWidth > 0 && videoHeight > 0)
        ? (videoWidth / videoHeight).clamp(0.25, 4.0)
        : 16 / 9;
    final textureId = ref.watch(playerProvider.select((s) => s.textureId));
    final isFirstFrameRendered = ref.watch(
      playerProvider.select((s) => s.isFirstFrameRendered),
    );
    final thumbnailUrl = ref.watch(
      playerProvider.select((s) => s.currentVideo?.thumbnailUrl ?? ''),
    );
    final showTexture = isVisible && textureId != null;
    final ready = textureId != null && isFirstFrameRendered;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showTexture)
            FittedBox(
              fit: zoomed ? BoxFit.cover : BoxFit.contain,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: videoWidth > 0 ? videoWidth.toDouble() : 1920,
                height: (videoWidth > 0 ? videoWidth : 1920) / videoAspect,
                child: Texture(textureId: textureId),
              ),
            ),
          IgnorePointer(
            child: AnimatedOpacity(
              key: const ValueKey('video_poster_overlay'),
              // The texture is reused across videos. Cover it immediately,
              // even while the thumbnail is loading; only fade on reveal.
              opacity: ready ? 0.0 : 1.0,
              duration: ready
                  ? const Duration(milliseconds: 100)
                  : Duration.zero,
              child: ColoredBox(
                color: Colors.black,
                child: thumbnailUrl.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: thumbnailUrl,
                        fit: BoxFit.cover,
                        errorWidget: (context, url, error) =>
                            const SizedBox.shrink(),
                      )
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Isolates caption rendering so position ticks rebuild captions ONLY when
/// visible AND caption lines are actually loaded.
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
      captionFontScale: ref.watch(
        settingsProvider.select((s) => s.captionFontScale),
      ),
      controlsVisible: controlsVisible,
    );
  }
}

/// Isolates high-frequency position / bufferPosition updates exclusively to
/// [PlayerSeekBar], and suspends subscriptions when offstage.
class _LivePlayerSeekBar extends ConsumerWidget {
  final bool isVisible;
  final ValueChanged<Duration> onSeek;

  const _LivePlayerSeekBar({required this.isVisible, required this.onSeek});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isVisible) return const SizedBox.shrink();

    final position = ref.watch(playerProvider.select((s) => s.position));
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final bufferPosition = ref.watch(
      playerProvider.select((s) => s.bufferPosition),
    );

    return PlayerSeekBar(
      chapters:
          ref.watch(playerProvider.select((s) => s.watchNextData?.chapters)) ??
          const [],
      isLive: ref.watch(
        playerProvider.select((s) => s.currentVideo?.isLive == true),
      ),
      position: position,
      duration: duration,
      bufferPosition: bufferPosition,
      onSeek: onSeek,
    );
  }
}

/// Watches only low-frequency transport state, never rebuilding on
/// 250ms progress ticks.
class _ConnectedPlayerControlsOverlay extends ConsumerWidget {
  final bool isFullscreen;
  final bool isVisible;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onCollapse;
  final VoidCallback onOptionsTap;
  final VoidCallback onNext;
  final VoidCallback onPrevious;

  const _ConnectedPlayerControlsOverlay({
    required this.isFullscreen,
    required this.isVisible,
    required this.onToggleFullscreen,
    required this.onCollapse,
    required this.onOptionsTap,
    required this.onNext,
    required this.onPrevious,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    final isBuffering = ref.watch(playerProvider.select((s) => s.isLoading));
    final hasError = ref.watch(
      playerProvider.select((s) => s.status == PlaybackStatus.error),
    );
    final errorMessage = ref.watch(
      playerProvider.select((s) => s.errorMessage),
    );

    final videoId = ref.watch(playerProvider.select((s) => s.currentVideo?.id));
    final captionsEnabled = ref.watch(
      playerProvider.select((s) => s.selectedCaptionTrack != null),
    );
    final captionsAvailable = ref.watch(
      playerProvider.select((s) => s.captionTracks.isNotEmpty),
    );
    final hasNext =
        ref.watch(playbackQueueProvider.select((q) => q.hasNext)) ||
        ref.watch(
          playerProvider.select(
            (s) => s.watchNextData?.relatedVideos.isNotEmpty == true,
          ),
        );
    final autoplay = ref.watch(
      settingsProvider.select((s) => s.autoplayEnabled),
    );

    return PlayerControlsOverlay(
      key: ValueKey((videoId, isVisible)),
      autoplayOverlay: isVisible ? const AutoplayCountdownOverlay() : null,
      playbackRate: ref.watch(playerProvider.select((s) => s.playbackRate)),
      onSpeed: ref.read(playerProvider.notifier).setSpeed,
      zoomed: isFullscreen && ref.watch(_zoomedProvider),
      onToggleZoom: () => ref.read(_zoomedProvider.notifier).update((v) => !v),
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
      onToggleAutoplay: () {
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
      isBuffering: isBuffering,
      hasError: hasError,
      errorMessage: errorMessage,
      onRetry: () {
        ref.read(playerProvider.notifier).retryCurrentVideo();
      },
      position: Duration.zero,
      duration: Duration.zero,
      bufferPosition: Duration.zero,
      isFullscreen: isFullscreen,
      doubleTapSeekSeconds: ref.watch(
        settingsProvider.select((s) => s.doubleTapSeekSeconds),
      ),
      readPosition: () => ref.read(playerProvider).position,
      readDuration: () => ref.read(playerProvider).duration,
      seekBar: _LivePlayerSeekBar(
        isVisible: isVisible,
        onSeek: (pos) => ref.read(playerProvider.notifier).seek(pos),
      ),
      onPlayPause: () {
        if (ref.read(playerProvider).isPlaying) {
          ref.read(playerProvider.notifier).pause();
        } else {
          ref.read(playerProvider.notifier).resume();
        }
      },
      onSeek: (pos) {
        ref.read(playerProvider.notifier).seek(pos);
      },
      onToggleFullscreen: onToggleFullscreen,
      onCollapse: onCollapse,
      onOptionsTap: onOptionsTap,
      onNext: hasNext ? onNext : null,
      onPrevious: onPrevious,
    );
  }
}
