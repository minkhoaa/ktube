enum SearchContentType {
  all,
  video,
  channel,
  playlist,
}

enum SearchUploadDate {
  all,
  lastHour,
  today,
  thisWeek,
  thisMonth,
  thisYear,
}

enum SearchSortBy {
  relevance,
  uploadDate,
  viewCount,
  rating,
}

enum SearchDuration {
  any,
  short,   // < 4 mins
  medium,  // 4 - 20 mins
  long,    // > 20 mins
}

class SearchFilter {
  final SearchContentType type;
  final SearchUploadDate uploadDate;
  final SearchSortBy sortBy;
  final SearchDuration duration;

  const SearchFilter({
    this.type = SearchContentType.all,
    this.uploadDate = SearchUploadDate.all,
    this.sortBy = SearchSortBy.relevance,
    this.duration = SearchDuration.any,
  });

  bool get hasActiveFilters =>
      type != SearchContentType.all ||
      uploadDate != SearchUploadDate.all ||
      sortBy != SearchSortBy.relevance ||
      duration != SearchDuration.any;

  SearchFilter copyWith({
    SearchContentType? type,
    SearchUploadDate? uploadDate,
    SearchSortBy? sortBy,
    SearchDuration? duration,
  }) {
    return SearchFilter(
      type: type ?? this.type,
      uploadDate: uploadDate ?? this.uploadDate,
      sortBy: sortBy ?? this.sortBy,
      duration: duration ?? this.duration,
    );
  }

  /// Encodes filter into InnerTube protobuf param string or search token
  String toParamString() {
    if (!hasActiveFilters) return '';
    final buffer = StringBuffer();
    // InnerTube standard param mapping
    if (sortBy == SearchSortBy.uploadDate) {
      buffer.write('CAI%253D');
    } else if (sortBy == SearchSortBy.viewCount) {
      buffer.write('CAM%253D');
    } else if (sortBy == SearchSortBy.rating) {
      buffer.write('CAE%253D');
    } else if (type == SearchContentType.video) {
      buffer.write('EgIQAQ%253D%253D');
    } else if (type == SearchContentType.channel) {
      buffer.write('EgIQAg%253D%253D');
    } else if (type == SearchContentType.playlist) {
      buffer.write('EgIQAw%253D%253D');
    } else {
      buffer.write('CAASAhAB');
    }
    return buffer.toString();
  }
}
