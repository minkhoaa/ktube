import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'action_buttons_bar.dart';

class VideoMetadataSection extends StatefulWidget {
  final String title;
  final String? viewCountText;
  final String? publishDateText;
  final String description;
  final String channelTitle;
  final String? channelAvatarUrl;
  final String? subscriberCountText;
  final bool isSubscribed;
  final bool isLiked;
  final int likeCount;
  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onShare;
  final VoidCallback onSavePlaylist;
  final VoidCallback onSubscribe;
  final VoidCallback onBackgroundPlay;
  final VoidCallback onPiP;
  final VoidCallback? onDownload;
  final VoidCallback? onChannelTap;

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
    required this.likeCount,
    required this.onLike,
    required this.onDislike,
    required this.onShare,
    required this.onSavePlaylist,
    required this.onSubscribe,
    required this.onBackgroundPlay,
    required this.onPiP,
    this.onDownload,
    this.onChannelTap,
  });

  @override
  State<VideoMetadataSection> createState() => _VideoMetadataSectionState();
}

class _VideoMetadataSectionState extends State<VideoMetadataSection> {
  bool _isDescriptionExpanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Video Title
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Text(
            widget.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ),

        // Views and Date summary
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Row(
            children: [
              if (widget.viewCountText != null)
                Text(
                  widget.viewCountText!,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              if (widget.viewCountText != null && widget.publishDateText != null)
                const Text(
                  ' • ',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              if (widget.publishDateText != null)
                Text(
                  widget.publishDateText!,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
            ],
          ),
        ),

        // Channel Info Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              // Channel Avatar
              InkWell(
                onTap: widget.onChannelTap,
                customBorder: const CircleBorder(),
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: Colors.white12,
                  backgroundImage: widget.channelAvatarUrl != null
                      ? CachedNetworkImageProvider(widget.channelAvatarUrl!)
                      : null,
                  child: widget.channelAvatarUrl == null
                      ? const Icon(Icons.person, color: Colors.white70, size: 20)
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              // Channel Names & Subs
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      onTap: widget.onChannelTap,
                      child: Text(
                        widget.channelTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.subscriberCountText != null)
                      Text(
                        widget.subscriberCountText!,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
              // Subscribe Button
              ElevatedButton(
                onPressed: widget.onSubscribe,
                style: ElevatedButton.styleFrom(
                  backgroundColor: widget.isSubscribed ? Colors.white12 : Colors.white,
                  foregroundColor: widget.isSubscribed ? Colors.white : Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  minimumSize: const Size(0, 36),
                ),
                child: Text(
                  widget.isSubscribed ? 'Đã đăng ký' : 'Đăng ký',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),

        // Action Buttons Bar (Like, Share, PiP, Background...)
        ActionButtonsBar(
          isLiked: widget.isLiked,
          likeCount: widget.likeCount,
          onLike: widget.onLike,
          onDislike: widget.onDislike,
          onShare: widget.onShare,
          onSavePlaylist: widget.onSavePlaylist,
          onBackgroundPlay: widget.onBackgroundPlay,
          onPiP: widget.onPiP,
          onDownload: widget.onDownload,
        ),

        // Collapsible Description Box
        if (widget.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                setState(() {
                  _isDescriptionExpanded = !_isDescriptionExpanded;
                });
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.description,
                      maxLines: _isDescriptionExpanded ? null : 3,
                      overflow: _isDescriptionExpanded ? null : TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _isDescriptionExpanded ? 'Thu gọn' : '...thêm',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
