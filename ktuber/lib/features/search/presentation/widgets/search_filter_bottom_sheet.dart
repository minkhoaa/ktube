import 'package:flutter/material.dart';
import '../../../../core/innertube/models/search_filter.dart';

class SearchFilterBottomSheet extends StatefulWidget {
  final SearchFilter currentFilter;
  final ValueChanged<SearchFilter> onFilterApplied;

  const SearchFilterBottomSheet({
    super.key,
    required this.currentFilter,
    required this.onFilterApplied,
  });

  @override
  State<SearchFilterBottomSheet> createState() =>
      _SearchFilterBottomSheetState();
}

class _SearchFilterBottomSheetState extends State<SearchFilterBottomSheet> {
  static const _primary = Color(0xFFF1F1F1);
  static const _secondary = Color(0xFFAAAAAA);
  late SearchFilter _filter = widget.currentFilter;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF212121),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFF555555),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Bộ lọc tìm kiếm',
                        style: TextStyle(
                          color: _primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 16),
                      _choices(
                        'Loại nội dung',
                        _filter.type,
                        const {
                          SearchContentType.all: 'Tất cả',
                          SearchContentType.video: 'Video',
                          SearchContentType.channel: 'Kênh',
                          SearchContentType.playlist: 'Danh sách phát',
                        },
                        (value) => _filter = _filter.copyWith(
                          type: value,
                          sortBy: value == SearchContentType.all
                              ? null
                              : SearchSortBy.relevance,
                        ),
                      ),
                      _choices(
                        'Sắp xếp theo',
                        _filter.sortBy,
                        const {
                          SearchSortBy.relevance: 'Mức độ liên quan',
                          SearchSortBy.uploadDate: 'Ngày tải lên',
                          SearchSortBy.viewCount: 'Số lượt xem',
                          SearchSortBy.rating: 'Điểm đánh giá',
                        },
                        (value) => _filter = _filter.copyWith(
                          sortBy: value,
                          type: value == SearchSortBy.relevance
                              ? null
                              : SearchContentType.all,
                        ),
                      ),
                      // The existing encoder only emits sort OR type, never date or duration.
                      const Text(
                        'Chỉ có thể chọn loại nội dung hoặc cách sắp xếp.',
                        style: TextStyle(color: _secondary, fontSize: 13),
                      ),
                      const Divider(color: Color(0x14FFFFFF), height: 24),
                      const Wrap(
                        spacing: 16,
                        runSpacing: 8,
                        children: [
                          Text(
                            'Thời gian đăng',
                            style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Thời lượng',
                            style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Tìm kiếm chưa hỗ trợ lọc theo ngày hoặc độ dài video.',
                        style: TextStyle(color: _secondary, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1, color: Color(0x14FFFFFF)),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: _primary,
                          minimumSize: const Size(44, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                        ),
                        onPressed: () =>
                            setState(() => _filter = const SearchFilter()),
                        child: const Text(
                          'Đặt lại',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: _primary,
                          foregroundColor: const Color(0xFF0F0F0F),
                          minimumSize: const Size(44, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                        ),
                        onPressed: () {
                          widget.onFilterApplied(_filter);
                          Navigator.of(context).pop();
                        },
                        child: const Text(
                          'Áp dụng',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choices<T>(
    String label,
    T current,
    Map<T, String> labels,
    ValueChanged<T> choose,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: _primary, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          children: [
            for (final entry in labels.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: entry.key == current,
                showCheckmark: false,
                side: BorderSide.none,
                backgroundColor: const Color(0xFF303030),
                selectedColor: _primary,
                labelStyle: TextStyle(
                  color: entry.key == current
                      ? const Color(0xFF0F0F0F)
                      : _primary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                onSelected: (_) => setState(() => choose(entry.key)),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
