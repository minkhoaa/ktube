import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'action_buttons_bar.dart';
import 'player_more_options_sheet.dart';

class VideoMetadataSection extends StatelessWidget {
  final String title;
  final String? viewCountText;
  final String? publishDateText;
  final String description;
  final String channelTitle;
  final String? channelAvatarUrl;
  final String? subscriberCountText;
  final bool isSubscribed;
  final bool isLiked;
  final bool isDisliked;
  final int? likeCount;
  final VoidCallback onLike;
  final VoidCallback? onDislike;
  final VoidCallback onShare;
  final VoidCallback onSavePlaylist;
  final VoidCallback? onSubscribe;
  final VoidCallback onBackgroundPlay;
  final VoidCallback onPiP;
  final VoidCallback? onDownload;
  final VoidCallback? onChannelTap;
  final VoidCallback? onSearch;
  final VoidCallback? onSetSleepTimer;

  const VideoMetadataSection({
    super.key,
    required this.title,
    this.viewCountText,
    this.publishDateText,
    required this.description,
    required this.channelTitle,
    this.channelAvatarUrl,
    this.subscriberCountText,
    required this.isSubscribed,
    required this.isLiked,
    this.isDisliked = false,
    this.likeCount,
    required this.onLike,
    this.onDislike,
    required this.onShare,
    required this.onSavePlaylist,
    required this.onSubscribe,
    required this.onBackgroundPlay,
    required this.onPiP,
    this.onDownload,
    this.onChannelTap,
    this.onSearch,
    this.onSetSleepTimer,
  });

  static const _primary = Color(0xfff1f1f1);
  static const _titleStyle = TextStyle(
    color: _primary,
    fontSize: 18,
    fontWeight: FontWeight.bold,
    height: 1.25,
  );
  static const _metadata = TextStyle(
    color: Color(0xffaaaaaa),
    fontSize: 12,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  void _openDescription(BuildContext context, String details) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PlayerSheet(
        title: 'Nội dung mô tả',
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: _titleStyle),
                if (details.isNotEmpty) Text(details, style: _metadata),
                if (description.isNotEmpty)
                  SelectableText(
                    description,
                    style: const TextStyle(
                      color: _primary,
                      height: 1.45,
                      fontSize: 14,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final details = [
      viewCountText,
      publishDateText,
    ].whereType<String>().where((e) => e.trim().isNotEmpty).join(' · ');
    final avatarUrl = channelAvatarUrl?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => _openDescription(context, details),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: _titleStyle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (onSearch != null)
                      IconButton(
                        tooltip: 'Tìm kiếm',
                        onPressed: onSearch,
                        icon: const Icon(Icons.search, color: _primary),
                      ),
                  ],
                ),
                Row(
                  children: [
                    if (details.isNotEmpty) ...[
                      Flexible(
                        child: Text(
                          details,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _metadata,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    const Text(
                      '...thêm',
                      style: TextStyle(
                        fontSize: 12,
                        color: _primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              spacing: 8,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onChannelTap,
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        spacing: 10,
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: const Color(0xff272727),
                            foregroundImage: avatarUrl.isNotEmpty
                                ? CachedNetworkImageProvider(avatarUrl)
                                : null,
                            onForegroundImageError: avatarUrl.isEmpty
                                ? null
                                : (_, _) {},
                            child: const Icon(
                              Icons.person_outline,
                              color: _primary,
                              size: 20,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  channelTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _primary,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (subscriberCountText?.isNotEmpty == true)
                                  Text(
                                    subscriberCountText!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _metadata,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * .5,
                  ),
                  child: FilledButton(
                    onPressed: onSubscribe,
                    style: FilledButton.styleFrom(
                      backgroundColor: isSubscribed
                          ? const Color(0xff272727)
                          : _primary,
                      foregroundColor: isSubscribed
                          ? _primary
                          : const Color(0xff0f0f0f),
                      shape: const StadiumBorder(),
                      minimumSize: const Size(44, 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        if (isSubscribed)
                          const Icon(
                            Icons.notifications_none_rounded,
                            size: 18,
                          ),
                        Flexible(
                          child: Text(
                            isSubscribed ? 'Đã đăng ký' : 'Đăng ký',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ActionButtonsBar(
          isLiked: isLiked,
          isDisliked: isDisliked,
          likeCount: likeCount,
          onLike: onLike,
          onDislike: onDislike,
          onShare: onShare,
          onSavePlaylist: onSavePlaylist,
          onBackgroundPlay: onBackgroundPlay,
          onPiP: onPiP,
          onDownload: onDownload,
          onSetSleepTimer: onSetSleepTimer,
        ),
      ],
    );
  }
}
