import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/innertube/models/live_chat_item.dart';

class LiveChatOverlay extends StatefulWidget {
  final String? continuation;
  final Future<LiveChatResponse> Function(String)? fetch;
  final List<LiveChatItem> messages;
  final VoidCallback onClose;

  const LiveChatOverlay({
    super.key,
    this.messages = const [],
    this.continuation,
    this.fetch,
    required this.onClose,
  });

  @override
  State<LiveChatOverlay> createState() => _LiveChatOverlayState();
}

class _LiveChatOverlayState extends State<LiveChatOverlay> {
  Timer? _timer;
  final _items = <LiveChatItem>[];
  String _notice = 'Đang kết nối khung trò chuyện...';

  @override
  void initState() {
    super.initState();
    final token = widget.continuation;
    if (token != null && token.isNotEmpty) {
      _poll(token);
    } else if (widget.fetch != null) {
      _notice = 'Không có trò chuyện trực tiếp';
    }
  }

  Future<void> _poll(String token) async {
    final fetch = widget.fetch;
    if (fetch == null) return;
    try {
      final page = await fetch(token);
      if (!mounted) return;
      final next = page.continuationToken;
      setState(() {
        _items.addAll(page.messages);
        if (_items.length > 200) _items.removeRange(0, _items.length - 200);
        _notice = next == null ? 'Trò chuyện đã kết thúc' : 'Chưa có tin nhắn';
      });
      if (next == null || next.isEmpty) return;
      _timer = Timer(const Duration(seconds: 5), () => _poll(next));
    } catch (_) {
      if (!mounted) return;
      setState(() => _notice = 'Đang kết nối lại...');
      _timer = Timer(const Duration(seconds: 10), () => _poll(token));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.fetch == null ? widget.messages : _items;
    return Container(
      width: double.infinity,
      height: 240,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      ),
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Icon(
                  Icons.chat_bubble_outline,
                  color: Color(0xFFFF0033),
                  size: 17,
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Trò chuyện trực tiếp',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFFF1F1F1),
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Đóng trò chuyện',
                  icon: const Icon(Icons.close, color: Colors.white, size: 20),
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),

          // Messages list
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Text(
                      _notice,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 12,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final msg = messages[messages.length - 1 - index];
                      return _buildMessageRow(msg);
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageRow(LiveChatItem msg) {
    if (msg.isSuperChat) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF1E88E5).withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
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
                  child: Text(
                    msg.superChatAmount!,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              msg.messageText,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (msg.isModerator) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.blueAccent,
                borderRadius: BorderRadius.circular(3),
              ),
              child: const Text(
                'MOD',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            flex: 2,
            child: Text(
              '${msg.authorName}: ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Flexible(
            flex: 3,
            child: Text(
              msg.messageText,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
