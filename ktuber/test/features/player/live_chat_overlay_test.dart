import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/live_chat_item.dart';
import 'package:ktuber/core/innertube/endpoints/live_chat_endpoint.dart';
import 'package:ktuber/features/player/presentation/widgets/live_chat_overlay.dart';

void main() {
  group('LiveChatItem and LiveChatEndpoint Tests', () {
    test('LiveChatEndpoint parses live chat messages correctly', () {
      final mockJson = {
        'continuationContents': {
          'liveChatContinuation': {
            'actions': [
              {
                'addChatItemAction': {
                  'item': {
                    'liveChatTextMessageRenderer': {
                      'id': 'msg_001',
                      'authorName': {'simpleText': 'Nguyen Van A'},
                      'message': {
                        'runs': [{'text': 'Livestream rat hay!'}]
                      },
                      'authorPhoto': {
                        'thumbnails': [{'url': 'https://avatar.jpg'}]
                      },
                      'timestampUsec': '1700000000000000',
                      'authorBadges': [
                        {
                          'liveChatAuthorBadgeRenderer': {
                            'tooltip': 'Moderator'
                          }
                        }
                      ]
                    }
                  }
                }
              },
              {
                'addChatItemAction': {
                  'item': {
                    'liveChatPaidMessageRenderer': {
                      'id': 'msg_superchat',
                      'authorName': {'simpleText': 'Donator B'},
                      'message': {
                        'runs': [{'text': 'Ủng hộ kênh 50K'}]
                      },
                      'purchaseAmountText': {'simpleText': '50.000 ₫'},
                    }
                  }
                }
              }
            ],
            'continuations': [
              {
                'invalidationContinuationData': {
                  'continuation': 'next_chat_token_123'
                }
              }
            ]
          }
        }
      };

      final response = LiveChatEndpoint.parse(mockJson);
      expect(response.messages.length, 2);
      expect(response.messages[0].id, 'msg_001');
      expect(response.messages[0].authorName, 'Nguyen Van A');
      expect(response.messages[0].messageText, 'Livestream rat hay!');
      expect(response.messages[0].isModerator, isTrue);
      expect(response.messages[1].isSuperChat, isTrue);
      expect(response.messages[1].superChatAmount, '50.000 ₫');
      expect(response.continuationToken, 'next_chat_token_123');
    });
  });

  group('LiveChatOverlay Widget Tests', () {
    testWidgets('LiveChatOverlay renders chat messages, superchat, and toggle button', (tester) async {
      const messages = [
        LiveChatItem(
          id: '1',
          authorName: 'Viewer 1',
          messageText: 'Hello from Vietnam!',
          isModerator: true,
        ),
        LiveChatItem(
          id: '2',
          authorName: 'Fan Cung',
          messageText: 'Ung ho kenh nhe!',
          superChatAmount: '100.000 ₫',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                LiveChatOverlay(
                  messages: messages,
                  onClose: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Trò chuyện trực tiếp'), findsOneWidget);
      expect(find.textContaining('Viewer 1', findRichText: true), findsOneWidget);
      expect(find.textContaining('Hello from Vietnam!', findRichText: true), findsOneWidget);
      expect(find.text('MOD'), findsOneWidget);
      expect(find.text('Fan Cung'), findsOneWidget);
      expect(find.text('100.000 ₫'), findsOneWidget);
    });
  });
}
