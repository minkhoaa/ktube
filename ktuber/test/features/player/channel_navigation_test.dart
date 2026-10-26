import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';

void main() {
  testWidgets('tapping the channel title invokes onChannelTap', (tester) async {
    var channelTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoMetadataSection(
            title: 'Video title',
            description: '',
            channelTitle: 'Channel name',
            isSubscribed: false,
            isLiked: false,
            likeCount: 0,
            onLike: () {},
            onDislike: () {},
            onShare: () {},
            onSavePlaylist: () {},
            onSubscribe: () {},
            onBackgroundPlay: () {},
            onPiP: () {},
            onChannelTap: () => channelTapped = true,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Channel name'));
    expect(channelTapped, isTrue);
  });
}
