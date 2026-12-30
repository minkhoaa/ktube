import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/watch_next_response.dart';
import '../../../../core/player/system_player.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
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
  final bool isSavedWatchLater;
  final bool isDownloaded;
  final int? likeCount;
  final VoidCallback onLike;
  final VoidCallback? onDislike;
  final VoidCallback onShare;
  final VoidCallback? onWatchLater;
  final VoidCallback onSavePlaylist;
  final VoidCallback? onSubscribe;
  final VoidCallback? onBackgroundPlay;
  final bool audioOnly;
  final VoidCallback onPiP;
  final VoidCallback? onDownload;
  final VoidCallback? onChannelTap;
  final VoidCallback? onSearch;
  final ValueChanged<Duration>? onTimestampTap;
  final ValueChanged<String>? onHashtagTap;
  final VoidCallback? onSetSleepTimer;
  final VoidCallback? onTranscript;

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
    this.isSavedWatchLater = false,
    this.isDownloaded = false,
    this.likeCount,
    required this.onLike,
    this.onDislike,
    required this.onShare,
    this.onWatchLater,
    required this.onSavePlaylist,
    required this.onSubscribe,
    required this.onBackgroundPlay,
    this.audioOnly = false,
    required this.onPiP,
    this.onDownload,
    this.onChannelTap,
    this.onSearch,
    this.onTimestampTap,
    this.onHashtagTap,
    this.onSetSleepTimer,
    this.onTranscript,
  });

  static TextStyle _titleStyle(KtuberPalette p) => TextStyle(
    color: p.inkPrimary,
    fontSize: 18,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    height: 1.25,
  );
  static TextStyle _metadataStyle(KtuberPalette p) => TextStyle(
    color: p.inkSecondary,
    fontSize: 12,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  void _openDescription(BuildContext context, String details) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) {
        final p = sheet.palette;
        return PlayerSheet(
          title: 'Nội dung mô tả',
          children: [
            if (onTranscript != null)
              PlayerOption(
                label: 'Bản chép lời',
                icon: KtuberIcons.captions,
                showArrow: true,
                onTap: () {
                  Navigator.pop(sheet);
                  onTranscript!();
                },
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: _titleStyle(p)),
                  if (details.isNotEmpty)
                    Text(details, style: _metadataStyle(p)),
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
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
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
                        style: _titleStyle(p),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (onSearch != null)
                      IconButton(
                        tooltip: 'Tìm kiếm',
                        onPressed: onSearch,
                        icon: Icon(KtuberIcons.search, color: p.inkPrimary),
                      ),
                  ],
                ),
                if (isOffline)
                  Chip(
                    avatar: Icon(
                      KtuberIcons.offlinePin,
                      size: 16,
                      color: p.actionTonalFg,
                    ),
                    backgroundColor: p.actionTonalBg,
                    side: BorderSide.none,
                    label: Text(
                      'Đang phát ngoại tuyến',
                      style: TextStyle(color: p.actionTonalFg),
                    ),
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
                            style: _metadataStyle(p),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        '...thêm',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.inkPrimary,
                          fontWeight: FontWeight.w700,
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
                            backgroundColor: p.surfaceTonal,
                            foregroundImage: avatarUrl.isNotEmpty
                                ? CachedNetworkImageProvider(avatarUrl)
                                : null,
                            onForegroundImageError: avatarUrl.isEmpty
                                ? null
                                : (_, _) {},
                            child: Icon(
                              KtuberIcons.person,
                              color: p.inkPrimary,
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
                                  style: TextStyle(
                                    color: p.inkPrimary,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (subscriberCountText?.isNotEmpty == true)
                                  Text(
                                    subscriberCountText!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _metadataStyle(p),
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
                            ? p.surfaceTonal
                            : p.actionBg,
                        foregroundColor: isSubscribed
                            ? p.inkPrimary
                            : p.actionFg,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        minimumSize: const Size(48, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          if (isSubscribed)
                            const Icon(KtuberIcons.bell, size: 17),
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
          isSavedWatchLater: isSavedWatchLater,
          isDownloaded: isDownloaded,
          likeCount: likeCount,
          onLike: onLike,
          onDislike: onDislike,
          onShare: onShare,
          onWatchLater: onWatchLater,
          onSavePlaylist: onSavePlaylist,
          onBackgroundPlay: onBackgroundPlay,
          audioOnly: audioOnly,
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
  late final _segments = _parseDescriptionSegments();

  List<({String text, TapGestureRecognizer? tap})> _parseDescriptionSegments() {
    final segments = <({String text, TapGestureRecognizer? tap})>[];
    widget.text.splitMapJoin(
      _links,
      onMatch: (match) {
        final link = match[0]!;
        final tap = TapGestureRecognizer()..onTap = () => widget.onTap(link);
        _taps.add(tap);
        segments.add((text: link, tap: tap));
        return '';
      },
      onNonMatch: (text) {
        segments.add((text: text, tap: null));
        return '';
      },
    );
    return segments;
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final linkStyle = TextStyle(color: p.link);
    return SelectionArea(
      child: Text.rich(
        TextSpan(
          children: [
            for (final seg in _segments)
              if (seg.tap != null)
                TextSpan(text: seg.text, style: linkStyle, recognizer: seg.tap)
              else
                TextSpan(text: seg.text),
          ],
        ),
        style: TextStyle(color: p.inkPrimary, height: 1.45, fontSize: 14),
      ),
    );
  }
}
