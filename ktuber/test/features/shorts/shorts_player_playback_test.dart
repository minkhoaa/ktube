import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_video_card.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

void main() {
  testWidgets('ShortsVideoCard toggles play state and shows feedback', (tester) async {
    var isPlaying = true;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: ShortsVideoCard(
            item: const ShortsItem(videoId: 'short-1', title: 'Short'),
            isPlaying: isPlaying,
            isCurrent: false,
            onTogglePlay: () => setState(() => isPlaying = !isPlaying),
            onLike: () {},
            onComments: () {},
            onShare: () {},
          ),
        ),
      ),
    ));

    await tester.tap(find.byType(GestureDetector).first);
    await tester.pump();

    expect(isPlaying, isFalse);
    expect(find.byIcon(KtuberIcons.pause), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(KtuberIcons.pause), findsNothing);
  });
}
