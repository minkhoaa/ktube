import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../../core/innertube/models/audio_track.dart';

import '../../channel/presentation/channel_screen.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import '../../../../core/innertube/models/subscribed_channel.dart';
import '../../comments/presentation/comments_bottom_sheet.dart';
import '../../comments/providers/comments_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import '../../library/providers/downloads_provider.dart';
import '../../../../core/player/pip_controller.dart';
import '../providers/player_provider.dart';
import 'widgets/download_quality_dialog.dart';
import 'widgets/player_controls_overlay.dart';
import 'widgets/player_more_options_sheet.dart';
import 'widgets/quality_selector_sheet.dart';
import 'widgets/audio_track_selector_sheet.dart';
import 'widgets/sleep_timer_sheet.dart';
import 'widgets/caption_overlay.dart';
import 'widgets/caption_selector_sheet.dart';
import 'widgets/video_metadata_section.dart';
import 'widgets/related_videos_list.dart';

class VideoPlayerView extends ConsumerStatefulWidget {
  final VoidCallback onCollapse;

  const VideoPlayerView({super.key, required this.onCollapse});

  @override
  ConsumerState<VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends ConsumerState<VideoPlayerView> {
  VideoController? _videoController;
  bool _isFullscreen = false;
  bool _isLiked = false;

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _toggleFullscreen() {
    setState(() {
      _isFullscreen = !_isFullscreen;
      if (_isFullscreen) {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    });
  }

  void _showMoreOptions(BuildContext context) {
    final playerState = ref.read(playerProvider);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => PlayerMoreOptionsSheet(
        currentQuality: playerState.selectedQuality,
        currentAudioTrack: playerState.selectedAudioTrack,
        currentSpeed: playerState.playbackRate,
        isLooping: playerState.isLooping,
        sleepTimerRemainingText: null,
        onSelectQuality: () {
          Navigator.pop(ctx);
          _showQualityPicker(context);
        },
        onSelectAudioTrack: () {
          Navigator.pop(ctx);
          _showAudioTrackPicker(context);
        },
        captionLabel:
            playerState.selectedCaptionTrack?.name ??
            (playerState.captionTracks.isEmpty ? 'Không có' : 'Tắt'),
        onSelectCaptions: () {
          Navigator.pop(ctx);
          showModalBottomSheet<void>(
            context: context,
            backgroundColor: Colors.transparent,
            builder: (_) => CaptionSelectorSheet(
              tracks: playerState.captionTracks,
              selectedTrack: playerState.selectedCaptionTrack,
              onSelected: (track) =>
                  ref.read(playerProvider.notifier).selectCaptionTrack(track),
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
      ),
    );
  }

  void _showQualityPicker(BuildContext context) {
    const qualities = ['1080p', '720p', '480p', '360p', 'Auto'];
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => QualitySelectorSheet(
        availableQualities: qualities,
        selectedQuality: ref.read(playerProvider).selectedQuality ?? 'Auto',
        onQualitySelected: (q) {
          ref.read(playerProvider.notifier).setQuality(q);
        },
      ),
    );
  }

  void _showAudioTrackPicker(BuildContext context) {
    final playerState = ref.read(playerProvider);
    final tracks = playerState.availableAudioTracks.isNotEmpty
        ? playerState.availableAudioTracks
        : [
            const AudioTrack(
              id: 'vi.1',
              languageCode: 'vi',
              displayName: 'Tiếng Việt [Lồng tiếng gốc]',
              isDefault: true,
            ),
            const AudioTrack(
              id: 'en.1',
              languageCode: 'en',
              displayName: 'English [Original]',
              isDefault: false,
            ),
          ];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => AudioTrackSelectorSheet(
        availableTracks: tracks,
        selectedTrackId: playerState.selectedAudioTrack?.id,
        onTrackSelected: (t) {
          ref.read(playerProvider.notifier).setAudioTrack(t);
        },
      ),
    );
  }

  void _showSleepTimerPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SleepTimerSheet(
        onTimerSelected: (d) {
          ref.read(playerProvider.notifier).setSleepTimer(d);
        },
      ),
    );
  }

  void _showDownloadDialog(BuildContext context, dynamic video) async {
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
          onSelectFormat: (format, isAudio) {
            ref
                .read(downloadsProvider.notifier)
                .startDownload(
                  video: video,
                  format: format,
                  isAudioOnly: isAudio,
                );
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Bắt đầu tải ${video.title} (${format.qualityLabel ?? ""})',
                ),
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
  ) {
    if (commentToken != null) {
      ref.read(commentsProvider.notifier).loadInitialComments(commentToken);
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Consumer(
          builder: (context, ref, _) {
            final commentsState = ref.watch(commentsProvider);
            return CommentsBottomSheet(
              commentCountText: count != null ? '$count' : '0',
              comments: commentsState.comments,
              isLoading: commentsState.isLoading,
              onSortChanged: (_) {},
              onLoadMore: () {
                ref.read(commentsProvider.notifier).loadMore();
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
    final playerService = ref.watch(playerServiceProvider);
    final playerState = ref.watch(playerProvider);
    final video = playerState.currentVideo;
    final watchNext = playerState.watchNextData;
    final videoController = playerService.videoController ?? _videoController;
    final subscriptions = ref.watch(subscriptionsProvider);
    final resolvedChannelId = watchNext?.channelId.isNotEmpty == true
        ? watchNext!.channelId
        : video?.channelId;
    final isChannelSubscribed =
        resolvedChannelId != null &&
        subscriptions.channels.any((c) => c.channelId == resolvedChannelId);

    if (playerService.player != null &&
        _videoController == null &&
        playerService.videoController == null) {
      try {
        _videoController = VideoController(playerService.player!);
      } catch (_) {}
    }

    final videoSurface = AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (videoController != null)
            Video(controller: videoController)
          else
            Container(color: Colors.black),
          CaptionOverlay(
            position: playerState.position,
            lines: playerState.captionLines,
          ),
          PlayerControlsOverlay(
            isPlaying: playerState.isPlaying,
            isBuffering: playerState.isLoading,
            position: playerState.position,
            duration: playerState.duration,
            bufferPosition: playerState.bufferPosition,
            isFullscreen: _isFullscreen,
            onPlayPause: () {
              if (playerState.isPlaying) {
                ref.read(playerProvider.notifier).pause();
              } else {
                ref.read(playerProvider.notifier).resume();
              }
            },
            onSeek: (pos) {
              ref.read(playerProvider.notifier).seek(pos);
            },
            onToggleFullscreen: _toggleFullscreen,
            onCollapse: widget.onCollapse,
            onOptionsTap: () => _showMoreOptions(context),
            onNext: () {
              if (watchNext != null && watchNext.relatedVideos.isNotEmpty) {
                ref
                    .read(playerProvider.notifier)
                    .playVideo(watchNext.relatedVideos.first);
              }
            },
            onPrevious: () {
              ref.read(playerProvider.notifier).seek(Duration.zero);
            },
          ),
        ],
      ),
    );

    if (_isFullscreen) {
      return Container(
        color: Colors.black,
        child: Center(child: videoSurface),
      );
    }

    return Container(
      color: const Color(0xFF0F0F0F),
      child: SafeArea(
        child: Column(
          children: [
            videoSurface,
            if (video != null)
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    // Video Metadata & Action Buttons
                    VideoMetadataSection(
                      onChannelTap: () {
                        final channelId =
                            watchNext?.channelId.isNotEmpty == true
                            ? watchNext!.channelId
                            : video.channelId;
                        if (channelId == null || channelId.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Không tìm thấy thông tin kênh'),
                            ),
                          );
                          return;
                        }
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ChannelScreen(channelId: channelId),
                          ),
                        );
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
                      isLiked: _isLiked,
                      likeCount: 25000,
                      onLike: () {
                        setState(() => _isLiked = !_isLiked);
                        ref
                            .read(userPlaylistsProvider.notifier)
                            .toggleVideoInPlaylist('liked_videos', video.id);
                      },
                      onDislike: () {},
                      onShare: () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: 'https://youtu.be/${video.id}'),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Đã sao chép liên kết video'),
                              ),
                            );
                          }
                        } catch (_) {}
                      },
                      onSavePlaylist: () {
                        showModalBottomSheet<void>(
                          context: context,
                          backgroundColor: Colors.transparent,
                          isScrollControlled: true,
                          builder: (_) =>
                              SaveToPlaylistBottomSheet(videoId: video.id),
                        );
                      },
                      onSubscribe: () {
                        if (resolvedChannelId == null ||
                            resolvedChannelId.isEmpty)
                          return;
                        final channelTitle =
                            watchNext?.channelTitle.isNotEmpty == true
                            ? watchNext!.channelTitle
                            : (video.author.isNotEmpty
                                  ? video.author
                                  : 'Kênh YouTube');
                        ref
                            .read(subscriptionsProvider.notifier)
                            .toggleSubscribe(
                              SubscribedChannel(
                                channelId: resolvedChannelId,
                                title: channelTitle,
                                avatarUrl: watchNext?.channelAvatarUrl,
                              ),
                            );
                      },
                      onBackgroundPlay: () {
                        widget.onCollapse();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Đang phát âm thanh dưới nền'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                      onPiP: () async {
                        final pip = ref.read(pipControllerProvider);
                        final entered = await pip.enterPipMode();
                        if (!entered && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Thiết bị không hỗ trợ PiP'),
                            ),
                          );
                        }
                      },
                      onDownload: () => _showDownloadDialog(context, video),
                    ),

                    // Comments Preview Card
                    Padding(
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
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white10,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.comment_outlined,
                                color: Colors.white70,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                watchNext?.commentCount != null
                                    ? 'Bình luận • ${watchNext!.commentCount}'
                                    : 'Bình luận',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Spacer(),
                              const Icon(
                                Icons.chevron_right_rounded,
                                color: Colors.white54,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Related Videos
                    if (watchNext != null &&
                        watchNext.relatedVideos.isNotEmpty) ...[
                      const Padding(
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
                      RelatedVideosList(
                        videos: watchNext.relatedVideos,
                        onVideoTap: (rel) {
                          ref.read(playerProvider.notifier).playVideo(rel);
                        },
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
