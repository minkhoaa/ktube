import 'package:flutter/material.dart';

class SearchHistoryView extends StatelessWidget {
  final List<String> history;
  final ValueChanged<String> onSelectQuery;
  final ValueChanged<String> onDeleteQuery;
  final VoidCallback onClearAll;

  const SearchHistoryView({
    super.key,
    required this.history,
    required this.onSelectQuery,
    required this.onDeleteQuery,
    required this.onClearAll,
  });

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.history, size: 64, color: Colors.white24),
            SizedBox(height: 12),
            Text(
              'Chưa có lịch sử tìm kiếm',
              style: TextStyle(color: Colors.white54, fontSize: 16),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Lịch sử tìm kiếm',
                style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.bold),
              ),
              GestureDetector(
                onTap: onClearAll,
                child: const Text(
                  'Xóa tất cả',
                  style: TextStyle(color: Colors.blueAccent, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: history.length,
            itemBuilder: (context, index) {
              final query = history[index];
              return ListTile(
                leading: const Icon(Icons.history, color: Colors.white54),
                title: Text(
                  query,
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white38, size: 18),
                  onPressed: () => onDeleteQuery(query),
                ),
                onTap: () => onSelectQuery(query),
              );
            },
          ),
        ),
      ],
    );
  }
}
