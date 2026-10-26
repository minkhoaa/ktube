class LiveChatItem {
  final String id;
  final String authorName;
  final String? authorPhoto;
  final String messageText;
  final String? timestamp;
  final bool isModerator;
  final bool isOwner;
  final String? superChatAmount;

  const LiveChatItem({
    required this.id,
    required this.authorName,
    this.authorPhoto,
    required this.messageText,
    this.timestamp,
    this.isModerator = false,
    this.isOwner = false,
    this.superChatAmount,
  });

  bool get isSuperChat => superChatAmount != null && superChatAmount!.isNotEmpty;

  factory LiveChatItem.fromTextMessage(Map<String, dynamic> json) {
    final runs = (json['message']?['runs'] as List?) ?? [];
    final text = runs.map((r) => r['text'] ?? '').join('');

    final authorBadges = (json['authorBadges'] as List?) ?? [];
    bool mod = false;
    bool owner = false;
    for (final b in authorBadges) {
      final tooltip = b['liveChatAuthorBadgeRenderer']?['tooltip'] as String? ?? '';
      if (tooltip.toLowerCase().contains('mod')) mod = true;
      if (tooltip.toLowerCase().contains('owner') || tooltip.toLowerCase().contains('chủ sở hữu')) owner = true;
    }

    final thumbnails = json['authorPhoto']?['thumbnails'] as List?;
    final photo = thumbnails != null && thumbnails.isNotEmpty ? thumbnails.first['url'] as String? : null;

    return LiveChatItem(
      id: json['id'] as String? ?? '',
      authorName: json['authorName']?['simpleText'] as String? ?? 'Người dùng',
      authorPhoto: photo,
      messageText: text,
      timestamp: json['timestampUsec'] as String?,
      isModerator: mod,
      isOwner: owner,
    );
  }

  factory LiveChatItem.fromPaidMessage(Map<String, dynamic> json) {
    final runs = (json['message']?['runs'] as List?) ?? [];
    final text = runs.map((r) => r['text'] ?? '').join('');
    final amount = json['purchaseAmountText']?['simpleText'] as String? ?? '';

    return LiveChatItem(
      id: json['id'] as String? ?? '',
      authorName: json['authorName']?['simpleText'] as String? ?? 'Người dùng',
      messageText: text,
      superChatAmount: amount,
    );
  }
}

class LiveChatResponse {
  final List<LiveChatItem> messages;
  final String? continuationToken;

  const LiveChatResponse({
    required this.messages,
    this.continuationToken,
  });
}
