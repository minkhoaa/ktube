class AudioTrack {
  final String id;
  final String displayName;
  final bool isDefault;
  final String? languageCode;

  const AudioTrack({
    required this.id,
    required this.displayName,
    this.isDefault = false,
    this.languageCode,
  });

  bool get isVietnamese =>
      id.startsWith('vi') ||
      (languageCode != null && languageCode!.toLowerCase().startsWith('vi')) ||
      displayName.toLowerCase().contains('vietnam') ||
      displayName.toLowerCase().contains('tiếng việt');

  factory AudioTrack.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String? ?? '';
    final displayName = json['displayName'] as String? ?? '';
    final isDefault = json['audioIsDefault'] as bool? ?? false;
    final languageCode = json['languageCode'] as String?;
    return AudioTrack(
      id: id,
      displayName: displayName,
      isDefault: isDefault,
      languageCode: languageCode,
    );
  }
}
