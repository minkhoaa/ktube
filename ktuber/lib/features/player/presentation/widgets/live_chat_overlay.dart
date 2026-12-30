import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/live_chat_provider.dart';
import '../../../../core/innertube/models/live_chat_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';

class LiveChatOverlay extends StatefulWidget {
  final String? videoId;
  final String? continuation;
  final Future<LiveChatResponse> Function(String)? fetch;
  final List<LiveChatItem> messages;
  final VoidCallback onClose;

  final bool isFullscreenPanel;
  final String? viewerCountText;

  const LiveChatOverlay({
    super.key,
    this.messages = const [],
    this.videoId,
    this.continuation,
    this.fetch,
    required this.onClose,
    this.isFullscreenPanel = false,
    this.viewerCountText,
  });

  @override
  State<LiveChatOverlay> createState() => _LiveChatOverlayState();
}

class _LiveChatOverlayState extends State<LiveChatOverlay> {
  final _scrollController = ScrollController();
  final _standalone = LiveChatSession();
  LiveChatSession? _session;
  LiveChatSession? _attached;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      _session?.setAway(_scrollController.offset > 48);
    }
  }

  void _jumpToLatest() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    _session?.setAway(false);
  }

  @override
  void dispose() {
    _attached?.detach();
    _scrollController.dispose();
    _standalone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.videoId;
    if (id != null) {
      return Consumer(
        builder: (context, ref, _) {
          final session = ref.watch(liveChatProvider(id));
          return _attachSessionAndBuildChat(context, session);
        },
      );
    }
    return ListenableBuilder(
      listenable: _standalone,
      builder: (context, _) => _attachSessionAndBuildChat(context, _standalone),
    );
  }

  Widget _attachSessionAndBuildChat(
    BuildContext context,
    LiveChatSession session,
  ) {
    _session = session;
    final fetch = widget.fetch;
    if (fetch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_session, session)) {
          if (!identical(_attached, session)) {
            _attached?.detach();
            _attached = session;
            session.attach();
          }
          session.start(widget.continuation, fetch);
        }
      });
    }
    return _buildChat(context, session);
  }

  Widget _buildChat(BuildContext context, LiveChatSession session) {
    final p = context.palette;
    const dark = KtuberPalette.dark;
    final isOverlay = widget.isFullscreenPanel;
    final bg = isOverlay ? dark.sheet : p.surface;
    final inkPrimary = isOverlay ? dark.inkPrimary : p.inkPrimary;
    final inkSecondary = isOverlay ? dark.inkSecondary : p.inkSecondary;
    final hairline = isOverlay ? dark.hairline : p.hairline;
    final tonalBg = isOverlay ? dark.surfaceTonal : p.surfaceTonal;
    final liveDot = isOverlay ? dark.live : p.live;
    final linkColor = isOverlay ? dark.link : p.link;

    final messages = widget.fetch == null ? widget.messages : session.messages;
    final notice = switch (session.status) {
      LiveChatStatus.connecting => 'Đang kết nối khung trò chuyện...',
      LiveChatStatus.unavailable => 'Không có trò chuyện trực tiếp',
      LiveChatStatus.connected => 'Chưa có tin nhắn',
      LiveChatStatus.reconnecting => 'Đang kết nối lại...',
      LiveChatStatus.ended => 'Trò chuyện đã kết thúc',
    };
    final viewers = widget.viewerCountText?.trim();
    return Container(
      width: double.infinity,
      height: isOverlay ? double.infinity : 288,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: isOverlay
            ? BorderRadius.zero
            : const BorderRadius.all(Radius.circular(20)),
        border: isOverlay
            ? Border(left: BorderSide(color: hairline, width: 0.5))
            : null,
        boxShadow: isOverlay
            ? null
            : [
                BoxShadow(
                  color: p.ambientShadow,
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: liveDot,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Trò chuyện trực tiếp',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: inkPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (viewers != null && viewers.isNotEmpty)
                        Text(
                          viewers,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: inkSecondary,
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Đóng trò chuyện',
                  icon: Icon(KtuberIcons.close, color: inkPrimary, size: 20),
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          Divider(color: hairline, height: 1),
          if (messages.isNotEmpty &&
              (session.isEnded ||
                  session.status == LiveChatStatus.reconnecting))
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                child: Text(
                  notice,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: inkSecondary, fontSize: 11),
                ),
              ),
            ),

          Expanded(
            child: Stack(
              children: [
                messages.isEmpty
                    ? Center(
                        child: Text(
                          notice,
                          style: TextStyle(color: inkSecondary, fontSize: 12),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        reverse: true,
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final msg = messages[messages.length - 1 - index];
                          return _buildMessageRow(
                            msg,
                            inkPrimary: inkPrimary,
                            inkSecondary: inkSecondary,
                            tonalBg: tonalBg,
                            linkColor: linkColor,
                          );
                        },
                      ),
                if (session.isAway)
                  Positioned(
                    bottom: 10,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Material(
                        color: tonalBg,
                        elevation: 4,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: _jumpToLatest,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  KtuberIcons.arrowDown,
                                  color: inkPrimary,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  session.unseen > 0
                                      ? '${session.unseen} tin nhắn mới'
                                      : 'Về tin nhắn mới nhất',
                                  style: TextStyle(
                                    color: inkPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthorAvatar(
    LiveChatItem msg, {
    required Color tonalBg,
    required Color inkSecondary,
  }) {
    final photo = msg.authorPhoto?.trim() ?? '';
    return CircleAvatar(
      radius: 10,
      backgroundColor: tonalBg,
      foregroundImage: photo.isNotEmpty
          ? CachedNetworkImageProvider(photo)
          : null,
      onForegroundImageError: photo.isEmpty ? null : (_, _) {},
      child: Text(
        msg.authorName.isNotEmpty
            ? msg.authorName.substring(0, 1).toUpperCase()
            : '?',
        style: TextStyle(
          color: inkSecondary,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildMessageRow(
    LiveChatItem msg, {
    required Color inkPrimary,
    required Color inkSecondary,
    required Color tonalBg,
    required Color linkColor,
  }) {
    if (msg.isSuperChat) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF2A311B), Color(0xFF1F2415)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildAuthorAvatar(
                  msg,
                  tonalBg: KtuberPalette.dark.surfaceTonal,
                  inkSecondary: KtuberPalette.dark.inkSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    msg.authorName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black26,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      msg.superChatAmount!,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: KtuberPalette.dark.actionBg,
                        fontWeight: FontWeight.bold,
                        fontSize: 11.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (msg.messageText.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                msg.messageText,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  height: 1.3,
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: _buildAuthorAvatar(
              msg,
              tonalBg: tonalBg,
              inkSecondary: inkSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  if (msg.isOwner) ...[
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: KtuberPalette.dark.actionBg,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          msg.authorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: KtuberPalette.dark.actionFg,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    if (msg.isModerator)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          margin: const EdgeInsets.only(right: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: linkColor.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'MOD',
                            style: TextStyle(
                              color: linkColor,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    TextSpan(
                      text: '${msg.authorName}  ',
                      style: TextStyle(
                        color: msg.isModerator ? linkColor : inkSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  TextSpan(
                    text: msg.messageText,
                    style: TextStyle(
                      color: inkPrimary,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
