import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';
import 'package:ktuber/features/player/presentation/widgets/action_buttons_bar.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

void main() {
  testWidgets('VideoMetadataSection displays title, channel, and action buttons', (tester) async {
    bool likeTapped = false;
    bool subscribeTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: VideoMetadataSection(
              title: 'Sơn Tùng M-TP - NƠI NÀY CÓ ANH',
              viewCountText: '350M views',
              publishDateText: '2 years ago',
              description: 'Official music video description text',
              channelTitle: 'Sơn Tùng M-TP Official',
              channelAvatarUrl: null,
              subscriberCountText: '10.5M subscribers',
              isSubscribed: false,
              isLiked: false,
              likeCount: 2500000,
              onLike: () => likeTapped = true,
              onDislike: () {},
              onShare: () {},
              onSavePlaylist: () {},
              onSubscribe: () => subscribeTapped = true,
              onBackgroundPlay: () {},
              onPiP: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Sơn Tùng M-TP - NƠI NÀY CÓ ANH'), findsOneWidget);
    expect(find.text('Sơn Tùng M-TP Official'), findsOneWidget);
    expect(find.byType(ActionButtonsBar), findsOneWidget);

    await tester.tap(find.text('Đăng ký'));
    expect(subscribeTapped, isTrue);

    await tester.tap(find.byIcon(KtuberIcons.like));
    expect(likeTapped, isTrue);
  });

  testWidgets('ActionButtonsBar renders like, share, background and pip buttons', (tester) async {
    bool shareTapped = false;
    bool bgTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActionButtonsBar(
            isLiked: false,
            likeCount: 1500,
            onLike: () {},
            onDislike: () {},
            onShare: () => shareTapped = true,
            onSavePlaylist: () {},
            onBackgroundPlay: () => bgTapped = true,
            onPiP: () {},
          ),
        ),
      ),
    );

    expect(find.text('Chia sẻ'), findsOneWidget);
    expect(find.text('Chỉ âm thanh'), findsOneWidget);

    await tester.tap(find.text('Chia sẻ'));
    expect(shareTapped, isTrue);

    await tester.tap(find.text('Chỉ âm thanh'));
    expect(bgTapped, isTrue);
  });
}
