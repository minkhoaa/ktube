import 'package:flutter/material.dart';
import '../../../../core/innertube/models/search_filter.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';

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
  late SearchFilter _filter = widget.currentFilter;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return KtuberBottomSheetFrame(
      title: 'Bộ lọc tìm kiếm',
      showClose: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 6),
                  _buildFilterChoiceGroup(
                    'Loại nội dung',
                    _filter.type,
                    const {
                      SearchContentType.all: 'Tất cả',
                      SearchContentType.video: 'Video',
                      SearchContentType.channel: 'Kênh',
                      SearchContentType.playlist: 'Danh sách phát',
                      SearchContentType.shorts: 'Shorts',
                    },
                    (value) => _filter = _filter.copyWith(type: value),
                  ),
                  _buildFilterChoiceGroup(
                    'Sắp xếp theo',
                    _filter.sortBy,
                    const {
                      SearchSortBy.relevance: 'Mức độ liên quan',
                      SearchSortBy.uploadDate: 'Ngày tải lên',
                      SearchSortBy.viewCount: 'Số lượt xem',
                      SearchSortBy.rating: 'Điểm đánh giá',
                    },
                    (value) => _filter = _filter.copyWith(sortBy: value),
                  ),
                  _buildFilterChoiceGroup(
                    'Thời gian đăng',
                    _filter.uploadDate,
                    const {
                      SearchUploadDate.all: 'Mọi lúc',
                      SearchUploadDate.lastHour: 'Giờ qua',
                      SearchUploadDate.today: 'Hôm nay',
                      SearchUploadDate.thisWeek: 'Tuần này',
                      SearchUploadDate.thisMonth: 'Tháng này',
                      SearchUploadDate.thisYear: 'Năm nay',
                    },
                    (value) => _filter = _filter.copyWith(uploadDate: value),
                  ),
                  _buildFilterChoiceGroup(
                    'Thời lượng',
                    _filter.duration,
                    const {
                      SearchDuration.any: 'Bất kỳ',
                      SearchDuration.short: 'Dưới 4 phút',
                      SearchDuration.medium: '4–20 phút',
                      SearchDuration.long: 'Trên 20 phút',
                    },
                    (value) => _filter = _filter.copyWith(duration: value),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: p.hairline),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: KtuberPillButton(
                    label: 'Đặt lại',
                    variant: KtuberPillStyle.tonal,
                    minHeight: 48,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    onPressed: () =>
                        setState(() => _filter = const SearchFilter()),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KtuberPillButton(
                    label: 'Áp dụng',
                    variant: KtuberPillStyle.primary,
                    minHeight: 48,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    onPressed: () {
                      widget.onFilterApplied(_filter);
                      Navigator.of(context).pop();
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChoiceGroup<T>(
    String label,
    T current,
    Map<T, String> labels,
    ValueChanged<T> choose,
  ) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: p.inkSecondary,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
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
                backgroundColor: p.surfaceTonal,
                selectedColor: p.selectBg,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                labelStyle: TextStyle(
                  color: entry.key == current ? p.selectFg : p.inkPrimary,
                  fontWeight: entry.key == current
                      ? FontWeight.w600
                      : FontWeight.w500,
                  fontSize: 13.5,
                ),
                onSelected: (_) => setState(() => choose(entry.key)),
              ),
          ],
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}
