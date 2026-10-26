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
  State<SearchFilterBottomSheet> createState() => _SearchFilterBottomSheetState();
}

class _SearchFilterBottomSheetState extends State<SearchFilterBottomSheet> {
  late SearchContentType _type;
  late SearchUploadDate _uploadDate;
  late SearchSortBy _sortBy;
  late SearchDuration _duration;

  @override
  void initState() {
    super.initState();
    _type = widget.currentFilter.type;
    _uploadDate = widget.currentFilter.uploadDate;
    _sortBy = widget.currentFilter.sortBy;
    _duration = widget.currentFilter.duration;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Bộ lọc tìm kiếm',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _type = SearchContentType.all;
                        _uploadDate = SearchUploadDate.all;
                        _sortBy = SearchSortBy.relevance;
                        _duration = SearchDuration.any;
                      });
                    },
                    child: const Text('Đặt lại', style: TextStyle(color: Colors.white70)),
                  ),
                ],
              ),
              const Divider(color: Colors.white12),
              const SizedBox(height: 12),

              // Loại nội dung
              const Text('Loại nội dung', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _buildChoiceChip('Tất cả', _type == SearchContentType.all, () => setState(() => _type = SearchContentType.all)),
                  _buildChoiceChip('Video', _type == SearchContentType.video, () => setState(() => _type = SearchContentType.video)),
                  _buildChoiceChip('Kênh', _type == SearchContentType.channel, () => setState(() => _type = SearchContentType.channel)),
                  _buildChoiceChip('Danh sách phát', _type == SearchContentType.playlist, () => setState(() => _type = SearchContentType.playlist)),
                ],
              ),
              const SizedBox(height: 16),

              // Thời gian đăng
              const Text('Thời gian đăng', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _buildChoiceChip('Mọi lúc', _uploadDate == SearchUploadDate.all, () => setState(() => _uploadDate = SearchUploadDate.all)),
                  _buildChoiceChip('1 giờ qua', _uploadDate == SearchUploadDate.lastHour, () => setState(() => _uploadDate = SearchUploadDate.lastHour)),
                  _buildChoiceChip('Hôm nay', _uploadDate == SearchUploadDate.today, () => setState(() => _uploadDate = SearchUploadDate.today)),
                  _buildChoiceChip('Tuần này', _uploadDate == SearchUploadDate.thisWeek, () => setState(() => _uploadDate = SearchUploadDate.thisWeek)),
                  _buildChoiceChip('Tháng này', _uploadDate == SearchUploadDate.thisMonth, () => setState(() => _uploadDate = SearchUploadDate.thisMonth)),
                ],
              ),
              const SizedBox(height: 16),

              // Sắp xếp theo
              const Text('Sắp xếp theo', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _buildChoiceChip('Mức độ liên quan', _sortBy == SearchSortBy.relevance, () => setState(() => _sortBy = SearchSortBy.relevance)),
                  _buildChoiceChip('Ngày tải lên', _sortBy == SearchSortBy.uploadDate, () => setState(() => _sortBy = SearchSortBy.uploadDate)),
                  _buildChoiceChip('Số lượt xem', _sortBy == SearchSortBy.viewCount, () => setState(() => _sortBy = SearchSortBy.viewCount)),
                  _buildChoiceChip('Điểm đánh giá', _sortBy == SearchSortBy.rating, () => setState(() => _sortBy = SearchSortBy.rating)),
                ],
              ),
              const SizedBox(height: 24),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () {
                    widget.onFilterApplied(
                      SearchFilter(
                        type: _type,
                        uploadDate: _uploadDate,
                        sortBy: _sortBy,
                        duration: _duration,
                      ),
                    );
                    Navigator.of(context).pop();
                  },
                  child: const Text('Áp dụng', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChoiceChip(String label, bool isSelected, VoidCallback onSelected) {
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => onSelected(),
      selectedColor: Colors.white,
      backgroundColor: const Color(0xFF2A2A2A),
      labelStyle: TextStyle(
        color: isSelected ? Colors.black : Colors.white70,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      ),
    );
  }
}
