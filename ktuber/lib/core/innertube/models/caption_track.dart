class CaptionTrack {
  final String languageCode;
  final String name;
  final String url;
  final bool isDefault;

  const CaptionTrack({
    required this.languageCode,
    required this.name,
    required this.url,
    this.isDefault = false,
  });

  factory CaptionTrack.fromJson(Map<String, dynamic> json) => CaptionTrack(
    languageCode: json['languageCode'] as String? ?? json['languageCodeId'] as String? ?? '',
    name: (json['name'] is Map
        ? (json['name']['simpleText'] as String? ?? '')
        : json['name'] as String? ?? ''),
    url: json['baseUrl'] as String? ?? json['url'] as String? ?? '',
    isDefault: json['isDefault'] == true,
  );
}

class CaptionLine {
  final Duration start;
  final Duration duration;
  final String text;

  const CaptionLine({
    required this.start,
    required this.duration,
    required this.text,
  });

  static List<CaptionLine> parse(String source) {
    final lines = <CaptionLine>[];
    for (final block in source.split(RegExp(r'\n\s*\n'))) {
      final parts = block.split('\n');
      final index = parts.indexWhere((line) => line.contains('-->'));
      if (index < 0) continue;
      final times = parts[index].split('-->');
      try {
        final start = _parseTimestamp(times[0].trim());
        final end = _parseTimestamp(
          times[1].trim().split(RegExp(r'\s+')).first,
        );
        final text = parts.skip(index + 1).join('\n').trim();
        if (text.isNotEmpty && end >= start) {
          lines.add(
            CaptionLine(
              start: start,
              duration: end - start,
              text: _clean(text),
            ),
          );
        }
      } on FormatException {
        continue;
      }
    }
    if (lines.isNotEmpty) return lines;
    final xml = RegExp(
      r'<text\b([^>]*)>([\s\S]*?)</text>',
      caseSensitive: false,
    );
    for (final m in xml.allMatches(source)) {
      final attrs = m.group(1)!;
      final start = double.tryParse(
        RegExp(r'\bstart="([^"]+)"').firstMatch(attrs)?.group(1) ?? '',
      );
      final dur = double.tryParse(
        RegExp(r'\bdur="([^"]+)"').firstMatch(attrs)?.group(1) ?? '',
      );
      if (start == null || dur == null) continue;
      lines.add(
        CaptionLine(
          start: Duration(milliseconds: (start * 1000).round()),
          duration: Duration(milliseconds: (dur * 1000).round()),
          text: _clean(m.group(2)!),
        ),
      );
    }
    return lines;
  }

  static Duration _parseTimestamp(String value) {
    final parts = value.replaceAll(',', '.').split(':');
    final seconds = double.parse(parts.removeLast());
    final minutes = int.parse(parts.removeLast());
    final hours = parts.isNotEmpty ? int.parse(parts.removeLast()) : 0;
    return Duration(
      milliseconds: ((hours * 3600 + minutes * 60 + seconds) * 1000).round(),
    );
  }

  static String _clean(String text) => text
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"');
}
