import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

class SponsorSegment {
  const SponsorSegment({
    required this.uuid,
    required this.category,
    required this.start,
    required this.end,
  });

  final String uuid;
  final String category;
  final Duration start;
  final Duration end;

  static const categories = <String, (String, Color)>{
    'sponsor': ('đoạn tài trợ', Color(0xff32c959)),
    'selfpromo': ('đoạn tự quảng bá', Color(0xffffcb32)),
    'interaction': ('lời kêu gọi tương tác', Color(0xffdf55dd)),
    'intro': ('đoạn mở đầu', Color(0xff44cee4)),
    'outro': ('đoạn kết', Color(0xff718afe)),
    'preview': ('đoạn xem trước', Color(0xff4fb2ac)),
    'filler': ('đoạn ngoài lề', Color(0xff9fa9b8)),
    'music_offtopic': ('đoạn ngoài phần nhạc', Color(0xffff9c42)),
  };

  String get label => categories[category]?.$1 ?? 'đoạn này';
  Color get color => categories[category]?.$2 ?? Colors.grey;
  bool contains(Duration position) => start <= position && position < end;

  static SponsorSegment? parse(Object? json) {
    if (json
        case {
          'UUID': String uuid,
          'category': String category,
          'segment': [num start, num end],
        }
        when uuid.isNotEmpty &&
            categories.containsKey(category) &&
            start.isFinite &&
            end.isFinite &&
            start >= 0 &&
            end > start &&
            end <= 1e9) {
      final from = Duration(milliseconds: (start * 1000).round());
      final to = Duration(milliseconds: (end * 1000).round());
      if (to > from) {
        return SponsorSegment(
          uuid: uuid,
          category: category,
          start: from,
          end: to,
        );
      }
    }
    return null;
  }
}

class SponsorBlockService {
  SponsorBlockService(this._client);
  final http.Client _client;

  final _cache = <String, Future<List<SponsorSegment>>>{};

  Future<List<SponsorSegment>> fetchSegments(String videoId) =>
      _cache.putIfAbsent(videoId, () => _fetch(videoId));

  Future<List<SponsorSegment>> _fetch(String videoId) async {
    try {
      final prefix = sha256
          .convert(utf8.encode(videoId))
          .toString()
          .substring(0, 4);
      final uri = Uri.https('sponsor.ajay.app', '/api/skipSegments/$prefix', {
        'categories': jsonEncode(SponsorSegment.categories.keys.toList()),
      });
      final response = await _client
          .get(uri)
          .timeout(const Duration(seconds: 4));
      if (_cache.length > 128) _cache.remove(_cache.keys.first);
      if (response.statusCode == 404) return const [];
      final payload = response.statusCode == 200
          ? jsonDecode(utf8.decode(response.bodyBytes))
          : null;
      if (payload case List rows) {
        final segments = <SponsorSegment>[
          for (final row in rows)
            if (row case {
              'videoID': String id,
              'segments': List items,
            } when id == videoId)
              for (final item in items) ?SponsorSegment.parse(item),
        ]..sort((a, b) => a.start.compareTo(b.start));
        return List.unmodifiable(segments);
      }
    } catch (_) {
    }
    _cache.remove(videoId);
    return const [];
  }
}

final sponsorBlockServiceProvider = Provider<SponsorBlockService>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return SponsorBlockService(client);
});
