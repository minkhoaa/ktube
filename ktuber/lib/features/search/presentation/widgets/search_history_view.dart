import 'package:flutter/material.dart';

const _primary = Color(0xFFF1F1F1);
const _secondary = Color(0xFFAAAAAA);

class SearchHistoryView extends StatelessWidget {
  final List<String> history;
  final ValueChanged<String> onSelectQuery;
  final ValueChanged<String>? onInsertQuery;
  final ValueChanged<String> onDeleteQuery;
  final VoidCallback onClearAll;

  const SearchHistoryView({
    super.key,
    required this.history,
    required this.onSelectQuery,
    this.onInsertQuery,
    required this.onDeleteQuery,
    required this.onClearAll,
  });

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) {
      return const Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history, size: 56, color: _secondary),
              SizedBox(height: 12),
              Text(
                'Chưa có lịch sử tìm kiếm',
                textAlign: TextAlign.center,
                style: TextStyle(color: _secondary, fontSize: 16),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: history.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Lịch sử tìm kiếm',
                  style: TextStyle(
                    color: _secondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextButton(
                  onPressed: onClearAll,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF3EA6FF),
                    minimumSize: const Size(48, 48),
                  ),
                  child: const Text(
                    'Xóa tất cả',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          );
        }
        final query = history[index - 1];
        return SearchSuggestionTile(
          text: query,
          query: '',
          onTap: () => onSelectQuery(query),
          onInsert: onInsertQuery == null ? null : () => onInsertQuery!(query),
          onDelete: () => onDeleteQuery(query),
        );
      },
    );
  }
}

class SearchSuggestionTile extends StatelessWidget {
  const SearchSuggestionTile({
    super.key,
    required this.text,
    required this.query,
    required this.onTap,
    this.onInsert,
    this.onDelete,
  });
  final String text;
  final String query;
  final VoidCallback onTap;
  final VoidCallback? onInsert;
  final VoidCallback? onDelete;

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: const Color(0xFF212121),
        title: const Text(
          'Xóa khỏi lịch sử?',
          style: TextStyle(color: _primary, fontSize: 18),
        ),
        content: Text(
          text,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _secondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy', style: TextStyle(color: _primary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Xóa',
              style: TextStyle(color: Color(0xFF3EA6FF)),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) onDelete?.call();
  }

  TextSpan _label() {
    final typed = query.trim();
    if (typed.isEmpty) return TextSpan(text: text);
    final match = RegExp(
      RegExp.escape(typed),
      caseSensitive: false,
      unicode: true,
    ).firstMatch(text);
    const emphasis = TextStyle(fontWeight: FontWeight.w700);
    if (match == null) return TextSpan(text: text, style: emphasis);
    return TextSpan(
      children: [
        if (match.start > 0)
          TextSpan(text: text.substring(0, match.start), style: emphasis),
        TextSpan(text: match.group(0)),
        if (match.end < text.length)
          TextSpan(text: text.substring(match.end), style: emphasis),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final history = onDelete != null;
    return ListTile(
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      minTileHeight: 48,
      minLeadingWidth: 20,
      horizontalTitleGap: 12,
      minVerticalPadding: 0,
      titleAlignment: ListTileTitleAlignment.center,
      leading: Icon(
        history ? Icons.history : Icons.search,
        color: _secondary,
        size: 20,
      ),
      title: Text.rich(
        _label(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, color: _primary),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (history && query.trim().isEmpty)
            SizedBox.square(
              dimension: 48,
              child: IconButton(
                tooltip: 'Xóa khỏi lịch sử',
                onPressed: () => _confirmDelete(context),
                icon: const Icon(Icons.close, color: _secondary, size: 18),
              ),
            ),
          if (onInsert != null)
            SizedBox.square(
              dimension: 48,
              child: IconButton(
                icon: const Icon(Icons.north_west, color: _secondary, size: 20),
                tooltip: 'Điền vào ô tìm kiếm',
                onPressed: onInsert,
              ),
            ),
        ],
      ),
      onTap: onTap,
      onLongPress: history ? () => _confirmDelete(context) : null,
    );
  }
}
