import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/player/presentation/widgets/action_buttons_bar.dart';
import 'package:ktuber/features/player/presentation/widgets/player_more_options_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';

const _sampleVideo = VideoItem(
  id: 'theme-v1',
  title: 'Thiết kế giao diện sáng tối đồng bộ',
  author: 'KTuber Studio',
  duration: '12:34',
  thumbnailUrl: '',
  viewCount: '12 N lượt xem',
  publishedTime: '1 ngày trước',
);

const _sampleComment = CommentThread(
  commentId: 'c1',
  authorName: 'Minh Anh',
  authorAvatarUrl: '',
  text: 'Giao diện rất thoáng và dễ đọc ở 01:23!',
  publishedTimeText: '2 giờ trước',
  likeCount: 15,
  replyCount: 0,
);

void main() {
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = la > lb ? la : lb;
    final darker = la > lb ? lb : la;
    return (lighter + 0.05) / (darker + 0.05);
  }

  test('Install-permission warning meets WCAG AA on each dialog surface', () {
    for (final (theme, palette) in [
      (YtTheme.light, KtuberPalette.light),
      (YtTheme.dark, KtuberPalette.dark),
      (YtTheme.darkTheme(oledTrueBlack: true), KtuberPalette.oled),
    ]) {
      expect(
        contrast(palette.warning, theme.dialogTheme.backgroundColor!),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test(
    'Neutral Light & Soft Charcoal Dark palettes preserve accessible contrast',
    () {
      for (final palette in const [KtuberPalette.light, KtuberPalette.dark]) {
        expect(contrast(palette.inkPrimary, palette.canvas), greaterThan(10.0));
        expect(
          contrast(palette.inkPrimary, palette.surface),
          greaterThan(10.0),
        );
        expect(contrast(palette.actionFg, palette.actionBg), greaterThan(7.0));
        expect(contrast(palette.selectFg, palette.selectBg), greaterThan(7.0));
        expect(
          contrast(palette.actionTonalFg, palette.actionTonalBg),
          greaterThan(6.0),
        );
      }
    },
  );

  for (final (name, theme, expected) in [
    ('light', YtTheme.light, KtuberPalette.light),
    ('dark', YtTheme.dark, KtuberPalette.dark),
  ]) {
    group('Theme parity ($name)', () {
      Future<void> pump(WidgetTester tester, Widget child) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              feedProvider.overrideWith(
                (ref) => FeedNotifier(
                  ({continuation}) async =>
                      const HomePage(items: [_sampleVideo]),
                ),
              ),
            ],
            child: MaterialApp(
              theme: theme,
              builder: (context, w) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.2)),
                child: w!,
              ),
              home: child,
            ),
          ),
        );
        await tester.pump();
      }

      testWidgets('FeedScreen and VideoCard actions match palette', (t) async {
        await pump(t, const FeedScreen());
        await t.pump();
        expect(t.takeException(), isNull);
        final scaffold = t.widget<Scaffold>(find.byType(Scaffold));
        expect(
          scaffold.backgroundColor ?? theme.scaffoldBackgroundColor,
          expected.canvas,
        );

        await t.tap(find.byTooltip('Thao tác khác'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final sheetMaterials = t
            .widgetList<Material>(find.byType(Material))
            .where((m) => m.color == expected.sheet);
        expect(sheetMaterials, isNotEmpty);
      });

      testWidgets('LibraryScreen and SettingsScreen render cleanly', (t) async {
        await pump(t, const LibraryScreen());
        await t.pump();
        expect(t.takeException(), isNull);
        expect(find.text('Bạn'), findsOneWidget);
        expect(find.text('Cài đặt KTuber'), findsOneWidget);

        await pump(t, const SettingsScreen());
        await t.pump();
        expect(t.takeException(), isNull);
        expect(find.text('Giao diện & Chủ đề'), findsOneWidget);
        final cardMaterials = t
            .widgetList<Material>(find.byType(Material))
            .where((m) => m.color == expected.surface);
        expect(cardMaterials, isNotEmpty);
      });

      testWidgets('Watch metadata, actions, player sheet, and comments adapt', (
        t,
      ) async {
        await pump(
          t,
          Scaffold(
            body: SingleChildScrollView(
              child: VideoMetadataSection(
                title: _sampleVideo.title,
                description: 'Xem tại 00:30 https://example.com',
                viewCountText: _sampleVideo.viewCount,
                publishDateText: _sampleVideo.publishedTime,
                channelTitle: _sampleVideo.author,
                subscriberCountText: '10 N người đăng ký',
                isSubscribed: false,
                isLiked: true,
                likeCount: 120,
                onLike: () {},
                onDislike: () {},
                onShare: () {},
                onSavePlaylist: () {},
                onSubscribe: () {},
                onBackgroundPlay: () {},
                onPiP: () {},
              ),
            ),
          ),
        );
        expect(t.takeException(), isNull);
        final titleWidget = t.widget<Text>(find.text(_sampleVideo.title));
        expect(titleWidget.style?.color, expected.inkPrimary);
        expect(find.byType(ActionButtonsBar), findsOneWidget);

        await pump(
          t,
          Scaffold(
            body: PlayerMoreOptionsSheet(
              currentQuality: '1080p',
              currentSpeed: 1.0,
              isLooping: false,
              onSelectQuality: () {},
              onSelectAudioTrack: () {},
              onSelectSpeed: (_) {},
              onToggleLoop: (_) {},
              onSetSleepTimer: () {},
            ),
          ),
        );
        expect(t.takeException(), isNull);
        final playerSheetMat = t.widget<Material>(
          find
              .descendant(
                of: find.byType(PlayerSheet),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(playerSheetMat.color, expected.sheet);

        await pump(
          t,
          Scaffold(
            body: CommentsBottomSheet(
              commentCountText: '1',
              comments: const [_sampleComment],
              onLoadMore: () {},
              onTimestampTap: (_) {},
            ),
          ),
        );
        expect(t.takeException(), isNull);
        final commentContainer = t.widget<Container>(
          find
              .descendant(
                of: find.byType(CommentsBottomSheet),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (commentContainer.decoration! as BoxDecoration).color,
          expected.sheet,
        );
      });
    });
  }
}
