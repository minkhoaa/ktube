import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../providers/comments_provider.dart';

class CommentComposer extends StatefulWidget {
  final bool loggedIn;
  final String? replyTo;
  final String? userAvatar;
  final Future<String?> Function(String) submit;
  const CommentComposer({
    super.key,
    required this.loggedIn,
    required this.submit,
    this.replyTo,
    this.userAvatar,
  });

  @override
  State<CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<CommentComposer> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || _text.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final error = await widget.submit(_text.text);
    if (!mounted) return;
    if (error == null) _text.clear();
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.loggedIn) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          CommentsNotifier.signIn,
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    final hasAvatar = widget.userAvatar?.isNotEmpty == true;
    return Padding(
      padding: const EdgeInsets.only(left: 16, bottom: 4),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: const Color(0xff272727),
            foregroundImage: hasAvatar
                ? CachedNetworkImageProvider(widget.userAvatar!)
                : null,
            onForegroundImageError: hasAvatar ? (_, _) {} : null,
            child: const Icon(
              Icons.person_outline,
              size: 18,
              color: Colors.white70,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _text,
              enabled: !_busy,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                errorText: _error,
                errorMaxLines: 2,
                hintStyle: const TextStyle(color: Colors.white60),
                hintText: widget.replyTo == null
                    ? 'Thêm bình luận…'
                    : 'Phản hồi ${widget.replyTo}…',
              ),
            ),
          ),
          IconButton(
            tooltip: 'Gửi',
            onPressed: _busy ? null : _send,
            icon: const Icon(Icons.send_rounded, color: Colors.white),
          ),
        ],
      ),
    );
  }
}
