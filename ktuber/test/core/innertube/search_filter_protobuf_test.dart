import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';

void main() {
  test('sp encodes independent sort and nested filters deterministically', () {
    expect(const SearchFilter().toParamString(), '');
    expect(
      const SearchFilter(sortBy: SearchSortBy.uploadDate).toParamString(),
      'CAI=',
    );
    expect(
      const SearchFilter(type: SearchContentType.shorts).toParamString(),
      'EgIQCQ==',
    );
    const all = SearchFilter(
      type: SearchContentType.shorts,
      sortBy: SearchSortBy.viewCount,
      uploadDate: SearchUploadDate.today,
      duration: SearchDuration.medium,
    );
    expect(all.toParamString(), 'CAMSBggCEAkYAw==');
    expect(all.copyWith().toParamString(), all.toParamString());
  });

  test('every filter combination uses its correct wire value and length', () {
    for (final sort in SearchSortBy.values) {
      for (final type in SearchContentType.values) {
        for (final date in SearchUploadDate.values) {
          for (final duration in SearchDuration.values) {
            final sp = SearchFilter(
              type: type,
              sortBy: sort,
              uploadDate: date,
              duration: duration,
            ).toParamString();
            final nested = [
              if (date != SearchUploadDate.all) ...[8, date.index],
              if (type != SearchContentType.all) ...[
                16,
                [0, 1, 2, 3, 9][type.index],
              ],
              if (duration != SearchDuration.any) ...[
                24,
                [0, 1, 3, 2][duration.index],
              ],
            ];
            expect(base64Decode(sp), [
              if (sort != SearchSortBy.relevance) ...[
                8,
                [0, 2, 3, 1][sort.index],
              ],
              if (nested.isNotEmpty) ...[18, nested.length, ...nested],
            ]);
          }
        }
      }
    }
  });
}
