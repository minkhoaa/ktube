import '../models/live_chat_item.dart';

class LiveChatEndpoint {
  static LiveChatResponse parse(Map<String, dynamic> json) {
    final List<LiveChatItem> messages = [];
    String? nextContinuation;

    try {
      final liveChatContinuation = json['continuationContents']?['liveChatContinuation'];
      if (liveChatContinuation != null) {
        final actions = liveChatContinuation['actions'] as List? ?? [];
        for (final action in actions) {
          final item = action['addChatItemAction']?['item'];
          if (item != null) {
            if (item.containsKey('liveChatTextMessageRenderer')) {
              messages.add(LiveChatItem.fromTextMessage(
                item['liveChatTextMessageRenderer'] as Map<String, dynamic>,
              ));
            } else if (item.containsKey('liveChatPaidMessageRenderer')) {
              messages.add(LiveChatItem.fromPaidMessage(
                item['liveChatPaidMessageRenderer'] as Map<String, dynamic>,
              ));
            }
          }
        }

        final continuations = liveChatContinuation['continuations'] as List? ?? [];
        for (final c in continuations) {
          if (c.containsKey('invalidationContinuationData')) {
            nextContinuation = c['invalidationContinuationData']?['continuation'] as String?;
            break;
          } else if (c.containsKey('timedContinuationData')) {
            nextContinuation = c['timedContinuationData']?['continuation'] as String?;
            break;
          }
        }
      }
    } catch (_) {}

    return LiveChatResponse(
      messages: messages,
      continuationToken: nextContinuation,
    );
  }
}
