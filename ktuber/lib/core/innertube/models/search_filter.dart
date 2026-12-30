import 'dart:convert';

enum SearchContentType { all, video, channel, playlist, shorts }

enum SearchUploadDate { all, lastHour, today, thisWeek, thisMonth, thisYear }

enum SearchSortBy { relevance, uploadDate, viewCount, rating }

enum SearchDuration {
  any,
  short,
  medium,
  long,
}

class SearchFilter {
  final SearchContentType type;
  final SearchUploadDate uploadDate;
  final SearchSortBy sortBy;
  final SearchDuration duration;
  final bool liveOnly;

  const SearchFilter({
    this.type = SearchContentType.all,
    this.uploadDate = SearchUploadDate.all,
    this.sortBy = SearchSortBy.relevance,
    this.duration = SearchDuration.any,
    this.liveOnly = false,
  });

  bool get hasActiveFilters =>
      type != SearchContentType.all ||
      uploadDate != SearchUploadDate.all ||
      sortBy != SearchSortBy.relevance ||
      duration != SearchDuration.any ||
      liveOnly;

  SearchFilter copyWith({
    SearchContentType? type,
    SearchUploadDate? uploadDate,
    SearchSortBy? sortBy,
    SearchDuration? duration,
    bool? liveOnly,
  }) {
    return SearchFilter(
      type: type ?? this.type,
      uploadDate: uploadDate ?? this.uploadDate,
      sortBy: sortBy ?? this.sortBy,
      duration: duration ?? this.duration,
      liveOnly: liveOnly ?? this.liveOnly,
    );
  }

  String toParamString() {
    final bytes = <int>[];
    final filters = <int>[];
    void varint(List<int> out, int value) {
      while (value >= 128) {
        out.add(128 | (value & 127));
        value >>= 7;
      }
      out.add(value);
    }

    void field(List<int> out, int number, int value) {
      if (value == 0) return;
      varint(out, number << 3);
      varint(out, value);
    }

    field(bytes, 1, switch (sortBy) {
      SearchSortBy.relevance => 0,
      SearchSortBy.rating => 1,
      SearchSortBy.uploadDate => 2,
      SearchSortBy.viewCount => 3,
    });
    field(filters, 1, uploadDate.index);
    field(filters, 2, type == SearchContentType.shorts ? 9 : type.index);
    field(filters, 3, switch (duration) {
      SearchDuration.any => 0,
      SearchDuration.short => 1,
      SearchDuration.long => 2,
      SearchDuration.medium => 3,
    });
    if (liveOnly) field(filters, 8, 1);
    if (filters.isNotEmpty) {
      varint(bytes, (2 << 3) | 2);
      varint(bytes, filters.length);
      bytes.addAll(filters);
    }
    return base64Encode(bytes);
  }
}
