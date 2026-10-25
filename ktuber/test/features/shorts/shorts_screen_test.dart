import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_action_bar.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';

void main() {
  testWidgets('ShortsScreen displays vertical pager and action bar', (tester) async {
    final mockShorts = [
      const ShortsItem(
        videoId: 's_1',
        title: 'Hai huoc nhat 2026 #shorts',
        channelTitle: 'Kenh Troll',
        channelAvatarUrl: null,
        likeCountText: '120K',
        commentCountText: '1.2K',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shortsProvider.overrideWith((ref) => MockShortsNotifier(
            ShortsState(items: mockShorts, currentIndex: 0),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: ShortsScreen(),
          ),
        ),
      ),
    );

    expect(find.byType(ShortsScreen), findsOneWidget);
    expect(find.byType(ShortsActionBar), findsOneWidget);
    expect(find.text('Hai huoc nhat 2026 #shorts'), findsOneWidget);
    expect(find.text('120K'), findsOneWidget);
  });
}

class MockShortsNotifier extends StateNotifier<ShortsState> implements ShortsNotifier {
  MockShortsNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
