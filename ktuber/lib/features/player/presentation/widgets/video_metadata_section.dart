import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/watch_next_response.dart';
import '../../../../core/player/system_player.dart';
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
  final bool isOffline;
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
  final ValueChanged<Duration>? onTimestampTap;
  final ValueChanged<String>? onHashtagTap;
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
    this.isOffline = false,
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
    this.onTimestampTap,
    this.onHashtagTap,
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
      builder: (sheet) => PlayerSheet(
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
                  _Description(
                    text: description,
                    onTap: (link) async {
                      if (link.startsWith('http')) {
                        final opened = await systemPlayer<bool>(
                          'openUrl',
                          link,
                        );
                        if (opened != true && sheet.mounted) {
                          ScaffoldMessenger.of(sheet).showSnackBar(
                            const SnackBar(
                              content: Text('Không thể mở liên kết'),
                            ),
                          );
                        }
                      } else {
                        Navigator.pop(sheet);
                        if (link.startsWith('#')) {
                          onHashtagTap?.call(link);
                        } else {
                          onTimestampTap?.call(VideoChapter.parseTime(link));
                        }
                      }
                    },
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
          onTap: isOffline ? null : () => _openDescription(context, details),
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
                if (isOffline)
                  const Chip(
                    avatar: Icon(Icons.offline_pin_outlined, size: 16),
                    label: Text('Đang phát ngoại tuyến'),
                    visualDensity: VisualDensity.compact,
                  )
                else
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
                if (!isOffline && onSubscribe != null)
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
          isOffline: isOffline,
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

class _Description extends StatefulWidget {
  final String text;
  final ValueChanged<String> onTap;
  const _Description({required this.text, required this.onTap});

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  static final _links = RegExp(
    r'https?://[^\s<>]+(?<![.,;:!?)])|#[\p{L}\p{N}\p{M}_]+|\b' +
        VideoChapter.timestampPattern +
        r'\b',
    unicode: true,
  );
  final _taps = <TapGestureRecognizer>[];
  late final _spans = _parse();

  List<TextSpan> _parse() {
    final spans = <TextSpan>[];
    widget.text.splitMapJoin(
      _links,
      onMatch: (match) {
        final link = match[0]!;
        final tap = TapGestureRecognizer()..onTap = () => widget.onTap(link);
        _taps.add(tap);
        spans.add(
          TextSpan(
            text: link,
            style: const TextStyle(color: Colors.lightBlueAccent),
            recognizer: tap,
          ),
        );
        return '';
      },
      onNonMatch: (text) {
        spans.add(TextSpan(text: text));
        return '';
      },
    );
    return spans;
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: Text.rich(
      TextSpan(children: _spans),
      style: const TextStyle(
        color: Color(0xfff1f1f1),
        height: 1.45,
        fontSize: 14,
      ),
    ),
  );
}
