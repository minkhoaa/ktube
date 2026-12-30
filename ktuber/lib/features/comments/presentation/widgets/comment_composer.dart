import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../providers/comments_provider.dart';

class CommentComposer extends StatefulWidget {
  final bool loggedIn;
  final bool compact;
  final String? replyTo;
  final String? userAvatar;
  final Future<String?> Function(String) submit;
  const CommentComposer({
    super.key,
    required this.loggedIn,
    required this.submit,
    this.compact = false,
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

  Future<void> _submitComment() async {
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
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    if (!widget.loggedIn) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          CommentsNotifier.signIn,
          style: TextStyle(color: p.inkSecondary),
        ),
      );
    }
    final hasAvatar = widget.userAvatar?.isNotEmpty == true;
    return Padding(
      padding: widget.compact
          ? const EdgeInsets.only(left: 8)
          : const EdgeInsets.fromLTRB(16, 6, 8, 8),
      child: Row(
        children: [
          if (!widget.compact) ...[
            CircleAvatar(
              radius: 16,
              backgroundColor: p.surfaceTonal,
              foregroundImage: hasAvatar
                  ? CachedNetworkImageProvider(widget.userAvatar!)
                  : null,
              onForegroundImageError: hasAvatar ? (_, _) {} : null,
              child: Icon(KtuberIcons.person, size: 18, color: p.inkSecondary),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: TextField(
              controller: _text,
              enabled: !_busy,
              cursorColor: p.actionBg,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitComment(),
              style: TextStyle(color: p.inkPrimary, fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: p.chipBackground(brightness),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                errorText: _error,
                errorMaxLines: 2,
                hintStyle: TextStyle(color: p.inkSecondary, fontSize: 14),
                hintText: widget.replyTo == null
                    ? 'Thêm bình luận…'
                    : 'Phản hồi ${widget.replyTo}…',
              ),
            ),
          ),
          IconButton(
            tooltip: 'Gửi',
            onPressed: _busy ? null : _submitComment,
            icon: Icon(
              KtuberIcons.send,
              color: _busy ? p.inkDisabled : p.inkPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
