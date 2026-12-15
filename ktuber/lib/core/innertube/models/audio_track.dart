class AudioTrack {
  final String id;
  final String displayName;
  final bool isDefault;
  final String? languageCode;
  final bool isAutoDubbed;

  const AudioTrack({
    required this.id,
    required this.displayName,
    this.isDefault = false,
    this.languageCode,
    this.isAutoDubbed = false,
  });

  bool get isVietnamese {
    final lowerId = id.toLowerCase();
    final lowerLang = languageCode?.toLowerCase();
    final lowerName = displayName.toLowerCase();
    return lowerId == 'vi' ||
        lowerId.startsWith('vi.') ||
        lowerId.startsWith('vi-') ||
        lowerId.startsWith('vi_') ||
        (lowerLang != null &&
            (lowerLang == 'vi' ||
                lowerLang.startsWith('vi-') ||
                lowerLang.startsWith('vi_'))) ||
        lowerName.contains('vietnam') ||
        lowerName.contains('tiếng việt') ||
        lowerName.contains('tieng viet');
  }

  String? get effectiveLanguageCode {
    if (languageCode != null && languageCode!.isNotEmpty) {
      return languageCode;
    }
    return _inferLanguageCode(id);
  }

  static String? _inferLanguageCode(String trackId) {
    if (trackId.isEmpty) return null;
    final primary = trackId.split('.').first.split('-').first.split('_').first;
    if (primary.length >= 2 &&
        primary.length <= 3 &&
        RegExp(r'^[a-zA-Z]+$').hasMatch(primary)) {
      return primary.toLowerCase();
    }
    return null;
  }

  factory AudioTrack.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String? ?? '';
    final displayName = json['displayName'] as String? ?? '';
    final isDefault =
        (json['audioIsDefault'] as bool?) ??
        (json['isDefault'] as bool?) ??
        false;
    final explicitLang = json['languageCode'] as String?;
    final languageCode =
        (explicitLang != null && explicitLang.isNotEmpty)
            ? explicitLang
            : _inferLanguageCode(id);

    final lowerName = displayName.toLowerCase();
    final explicitAutoDubbed = json['isAutoDubbed'] as bool?;
    final isAutoDubbed =
        explicitAutoDubbed ??
        (lowerName.contains('auto-dubbed') ||
            lowerName.contains('auto dubbed') ||
            lowerName.contains('tự động lồng tiếng'));

    return AudioTrack(
      id: id,
      displayName: displayName,
      isDefault: isDefault,
      languageCode: languageCode,
      isAutoDubbed: isAutoDubbed,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'displayName': displayName,
    'isDefault': isDefault,
    'languageCode': languageCode,
    'isAutoDubbed': isAutoDubbed,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AudioTrack &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          displayName == other.displayName &&
          isDefault == other.isDefault &&
          languageCode == other.languageCode &&
          isAutoDubbed == other.isAutoDubbed;

  @override
  int get hashCode =>
      Object.hash(id, displayName, isDefault, languageCode, isAutoDubbed);

  @override
  String toString() =>
      'AudioTrack(id: $id, displayName: $displayName, languageCode: $languageCode, isDefault: $isDefault, isAutoDubbed: $isAutoDubbed)';
}
