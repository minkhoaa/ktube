import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/player/presentation/widgets/action_buttons_bar.dart';
import 'package:ktuber/features/player/presentation/widgets/audio_track_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/caption_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/player_more_options_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/quality_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/related_videos_list.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget body, {
    double height = 576,
    double width = 320,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(body: body),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'long metadata opens a separate description without changing layout',
    (tester) async {
      const title =
          'A long video title with a second part and a third part and a final sentence';
      const description = 'The full original description';
      await show(
        tester,
        SingleChildScrollView(
          child: VideoMetadataSection(
            title: title,
            description: description,
            viewCountText: '123.456.789 lượt xem',
            publishDateText: '3 tuần trước',
            channelTitle: 'Kênh dài có phụ đề',
            subscriberCountText: '12,3 Tr người đăng ký',
            isSubscribed: true,
            isLiked: false,
            likeCount: 1100000,
            onLike: () {},
            onDislike: () {},
            onShare: () {},
            onSavePlaylist: () {},
            onSubscribe: () {},
            onBackgroundPlay: () {},
            onPiP: () {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.widget<Text>(find.text(title)).maxLines, 2);
      expect(find.text('1,1 Tr'), findsOneWidget);
      expect(find.text(description), findsNothing);
      final oldRect = tester.getRect(find.byType(ActionButtonsBar));
      await tester.tap(find.text('...thêm'));
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      Navigator.pop(tester.element(find.text(description)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ActionButtonsBar)), oldRect);
    },
  );

  testWidgets(
    'a long caption list scrolls to select the last track in landscape',
    (tester) async {
      final tracks = List.generate(
        24,
        (i) => CaptionTrack(
          name: 'Caption $i',
          languageCode: 'en',
          url: 'https://example.test/$i',
        ),
      );
      CaptionTrack? selected;
      await show(
        tester,
        CaptionSelectorSheet(
          tracks: tracks,
          selectedTrack: tracks.first,
          onSelected: (value) => selected = value,
        ),
        width: 640,
        height: 180,
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Caption 23'), 120);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Caption 23'));
      expect(selected, tracks.last);
    },
  );

  testWidgets('empty audio selector has an explicit unavailable state', (
    tester,
  ) async {
    await show(
      tester,
      AudioTrackSelectorSheet(
        availableTracks: const [],
        onTrackSelected: (_) {},
      ),
    );
    expect(find.text('Không có bản âm thanh khác'), findsOneWidget);
  });

  testWidgets(
    'quality checkmark precedes label; HD and 4K track actual resolution',
    (tester) async {
      await show(
        tester,
        QualitySelectorSheet(
          availableQualities: const ['Auto', '720p60', '2160p', '480p'],
          selectedQuality: '720p60',
          onQualitySelected: (_) {},
        ),
      );
      expect(
        tester.getCenter(find.byIcon(KtuberIcons.check)).dx,
        lessThan(tester.getTopLeft(find.text('720p60')).dx),
      );
      expect(find.text('HD'), findsOneWidget);
      expect(find.text('4K'), findsOneWidget);
    },
  );

  testWidgets('nested speed picker on a narrow viewport keeps 2x reachable', (
    tester,
  ) async {
    double? selected;
    await show(
      tester,
      PlayerMoreOptionsSheet(
        currentSpeed: 1,
        isLooping: false,
        onSelectQuality: () {},
        onSelectAudioTrack: () {},
        onSelectSpeed: (speed) => selected = speed,
        onToggleLoop: (_) {},
        onSetSleepTimer: () {},
      ),
    );
    await tester.ensureVisible(find.text('Tốc độ phát'));
    await tester.tap(find.text('Tốc độ phát'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('2.0x'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.0x'));
    expect(selected, 2);
  });

  testWidgets('menu gesture does not prefetch or start the related video', (
    tester,
  ) async {
    int prefetch = 0;
    int plays = 0;
    const sample = VideoItem(
      id: 'a',
      title: 'Related',
      author: 'Author',
      duration: '02:45',
      thumbnailUrl: '',
    );
    await show(
      tester,
      RelatedVideosList(
        videos: const [sample],
        onVideoTap: (_) => plays++,
        onVideoPointerDown: (_) => prefetch++,
      ),
    );
    await tester.tap(find.byIcon(KtuberIcons.moreVert));
    await tester.pumpAndSettle();
    expect(find.text('Sao chép liên kết'), findsOneWidget);
    expect(prefetch, 0);
    expect(plays, 0);
    await tester.tapAt(const Offset(1, 575));
    await tester.pumpAndSettle();
    final thumb = tester.getSize(find.byType(AspectRatio));
    expect(thumb.aspectRatio, closeTo(16 / 9, .01));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Related')),
    );
    expect(prefetch, 1);
    expect(plays, 0);
    await gesture.up();
    expect(plays, 1);
  });

  testWidgets(
    'like buttons keep 48dp target, omit unknown counts and dispatch timer',
    (tester) async {
      var likes = 0;
      var timers = 0;
      Widget bar(int? count) => ActionButtonsBar(
        isLiked: false,
        likeCount: count,
        onLike: () => likes++,
        onShare: () {},
        onSavePlaylist: () {},
        onBackgroundPlay: () {},
        onPiP: () {},
        onSetSleepTimer: () => timers++,
      );
      await show(tester, bar(null), width: 360);
      final like = find
          .ancestor(
            of: find.byIcon(KtuberIcons.like),
            matching: find.byType(InkWell),
          )
          .first;
      expect(tester.getSize(like).height, greaterThanOrEqualTo(48));
      expect(find.text('Thích'), findsOneWidget);
      await tester.tapAt(tester.getRect(like).topCenter + const Offset(0, 2));
      expect(likes, 1);
      final timer = find.text('Hẹn giờ');
      await tester.ensureVisible(timer);
      await tester.pumpAndSettle();
      await tester.tap(timer);
      expect(timers, 1);
      await show(tester, bar(25000), width: 360);
      expect(find.text('25 N'), findsOneWidget);
    },
  );
}
