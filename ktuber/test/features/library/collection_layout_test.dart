import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/features/channel/providers/channel_provider.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';
import 'package:ktuber/features/subscriptions/presentation/subscriptions_screen.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

const video = VideoItem(
  id: 'example',
  title: 'Một buổi sáng nhiều nắng',
  author: 'Kênh tin tức',
  duration: '10:03',
  thumbnailUrl: '',
  publishedTime: 'Hôm nay',
);

class _Channel extends StateNotifier<ChannelState> implements ChannelNotifier {
  _Channel()
    : super(
        const ChannelState(
          channel: ChannelDetail(
            channelId: 'chn',
            title: 'Kênh tin tức',
            description: 'Nội dung đầy đủ',
            uploadVideos: [video],
          ),
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ActiveService extends Fake implements KtuberDownloaderService {
  @override
  bool isActive(String taskId) => true;
}

class _Store implements DownloadsStore {
  @override
  Future<List<DownloadTask>> getAllDownloads() async => [
    DownloadTask(
      id: 'id',
      videoId: 'example',
      title: video.title,
      author: video.author,
      quality: '1080p',
      totalBytes: 4000000000,
      downloadedBytes: 2000000000,
      status: DownloadStatus.downloading,
      createdAt: DateTime.now(),
    ),
    DownloadTask(
      id: 'id2',
      videoId: 'example2',
      title: 'Đã tải',
      quality: '720p',
      localPath: '/fixture.mp4',
      status: DownloadStatus.completed,
      createdAt: DateTime.now().subtract(const Duration(days: 1)),
    ),
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Lists extends StateNotifier<List<UserPlaylist>>
    implements UserPlaylistsNotifier {
  _Lists()
    : super([
        UserPlaylist(
          id: 'local',
          title: 'Danh sách riêng',
          isDefault: false,
          videoIds: ['saved', 'example'],
          entries: {
            'saved': PlaylistVideoEntry.fromVideo(
              const VideoItem(
                id: 'saved',
                title: 'Metadata only',
                author: 'Local',
                duration: '0:30',
                thumbnailUrl: '',
              ),
            ),
          },
        ),
      ]);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Subs extends StateNotifier<SubscriptionsState>
    implements SubscriptionsNotifier {
  _Subs()
    : super(
        const SubscriptionsState(
          isAuthenticated: true,
          channels: [
            SubscribedChannel(
              channelId: 'chn',
              title: 'Kênh tin tức',
              hasNewVideos: true,
            ),
          ],
          feedVideos: [video],
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Trends extends StateNotifier<TrendingState> implements TrendingNotifier {
  _Trends()
    : super(
        const TrendingState(
          pages: {
            TrendingTab.now: PagedResult(items: [video]),
          },
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> mount(
  WidgetTester t,
  Widget child, {
  double width = 320,
  double scale = 1.3,
  double height = 640,
}) async {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      downloadsStoreProvider.overrideWithValue(_Store()),
      downloaderServiceProvider.overrideWithValue(_ActiveService()),
      userPlaylistsProvider.overrideWith((_) => _Lists()),
      subscriptionsProvider.overrideWith((_) => _Subs()),
      channelProvider('chn').overrideWith((_) => _Channel()),
      trendingProvider.overrideWith((_) => _Trends()),
    ],
  );
  addTearDown(container.dispose);
  container.read(historyProvider.notifier).addVideo(video);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, page) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: page!,
        ),
        home: child,
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'Library: view-all buttons name their destination independently',
    (t) async {
      await mount(t, const LibraryScreen());
      final history = find.semantics.byLabel('Xem tất cả: Lịch sử xem');
      final lists = find.semantics.byLabel('Xem tất cả: Danh sách phát');
      expect(history, findsOne);
      expect(lists, findsOne);
      t.semantics.tap(lists);
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await t.tap(find.text('Danh sách riêng').last);
      await t.pumpAndSettle();
      expect(find.byType(PlaylistScreen), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      t.semantics.tap(history);
      await t.pumpAndSettle();
      expect(find.byType(HistoryScreen), findsOneWidget);
    },
  );
  for (final tab in ['Giới thiệu', 'Video', 'swipe']) {
    testWidgets(
      'Channel: collapsed header leaves first $tab content reachable',
      (t) async {
        await mount(
          t,
          const SubscriptionsScreen(),
          width: 640,
          height: 280,
          scale: 1.3,
        );
        await t.tap(find.byType(CircleAvatar).first);
        await t.pumpAndSettle();
        await t.flingFrom(const Offset(400, 200), const Offset(0, -170), 1300);
        await t.pumpAndSettle();
        if (tab == 'swipe') {
          await t.flingFrom(
            const Offset(565, 210),
            const Offset(-450, 0),
            1050,
          );
        } else {
          await t.ensureVisible(find.text(tab));
          await t.pumpAndSettle();
          await t.tap(find.text(tab));
        }
        await t.pumpAndSettle();
        expect(
          DefaultTabController.of(t.element(find.byType(TabBar))).index,
          tab == 'Giới thiệu' ? 4 : 1,
        );
        final first = find.text(
          tab != 'Giới thiệu' ? video.title : 'Mô tả kênh',
        );
        expect(first.hitTestable(), findsOneWidget);
        expect(
          t.getTopLeft(first).dy,
          greaterThanOrEqualTo(t.getBottomLeft(find.byType(TabBar)).dy),
        );
      },
    );
  }

  for (final size in [(320.0, 1.0), (360.0, 1.3), (320.0, 1.6)]) {
    testWidgets('Collection screens at ${size.$1}dp and ${size.$2}x', (
      t,
    ) async {
      for (final page in const <Widget>[
        LibraryScreen(),
        HistoryScreen(),
        DownloadsScreen(),
        SubscriptionsScreen(),
        TrendingScreen(),
        SettingsScreen(),
        EqualizerScreen(),
      ]) {
        await mount(t, page, width: size.$1, scale: size.$2);
        expect(t.takeException(), isNull, reason: page.runtimeType.toString());
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }

  testWidgets(
    'Library renders real local lists and reaches local playlist without remote IDs',
    (t) async {
      await mount(t, const LibraryScreen());
      expect(find.byTooltip('Cài đặt'), findsOneWidget);
      expect(t.getSize(find.byType(CircleAvatar).first), const Size.square(56));
      expect(find.text('Xem tất cả'), findsNWidgets(2));
      expect(find.text(video.title), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Video đã tải xuống'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('1'), findsOneWidget);
      await t.ensureVisible(find.text('Danh sách riêng'));
      await t.tap(find.text('Danh sách riêng'));
      await t.pumpAndSettle();
      final playlist = t.widget<PlaylistScreen>(find.byType(PlaylistScreen));
      final videos = playlist.initialPlaylist!.videos;
      expect(videos.first.title, 'Metadata only');
      expect(videos.last.id, video.id);
      expect(videos.last.title, video.title);
    },
  );
  testWidgets('History removes a single row without opening playback', (
    t,
  ) async {
    await mount(t, const HistoryScreen());
    expect(find.text('10:03'), findsOneWidget);
    await t.tap(find.byTooltip('Xóa khỏi lịch sử'));
    await t.pumpAndSettle();
    expect(find.text(video.title), findsNothing);
    expect(find.text('Không có video nào trong lịch sử'), findsOneWidget);
  });
  testWidgets(
    'Downloads keep dates, author, status and progress on a narrow screen',
    (t) async {
      await mount(t, const DownloadsScreen());
      expect(find.text('Hôm nay'), findsOneWidget);
      expect(find.text('Hôm qua'), findsOneWidget);
      expect(find.text(video.author), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      expect(find.textContaining('50%'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('EQ fits large text with both strength sliders', (t) async {
    await mount(t, const EqualizerScreen());
    expect(t.takeException(), isNull);
    expect(find.byType(Slider), findsNWidgets(7));
    expect(find.textContaining('Virtualizer'), findsOneWidget);
  });
  testWidgets('Settings asks before clearing cache and supports cancellation', (
    t,
  ) async {
    await mount(t, const SettingsScreen());
    await t.scrollUntilVisible(
      find.text('Xóa bộ nhớ đệm (Cache)'),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.ensureVisible(find.text('Xóa bộ nhớ đệm (Cache)'));
    await t.pumpAndSettle();
    expect(
      t
          .widget<ListTile>(
            find.widgetWithText(ListTile, 'Xóa bộ nhớ đệm (Cache)'),
          )
          .enabled,
      isTrue,
    );
    await t.tap(find.text('Xóa bộ nhớ đệm (Cache)'));
    await t.pumpAndSettle();
    expect(find.text('Xóa bộ nhớ đệm?'), findsOneWidget);
    await t.tap(find.text('Hủy'));
    await t.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
  testWidgets('Subscriptions show actual channels and today filter', (t) async {
    await mount(t, const SubscriptionsScreen());
    expect(t.getSize(find.byType(CircleAvatar).first), const Size.square(54));
    await t.tap(find.text('Hôm nay'));
    await t.pumpAndSettle();
    expect(find.text(video.title), findsOneWidget);
    await t.tap(find.byTooltip('Tất cả kênh'));
    await t.pumpAndSettle();
    expect(find.text('Kênh tin tức'), findsWidgets);
  });
  testWidgets('Trending labels the feed positions, separates categories', (
    t,
  ) async {
    await mount(t, const TrendingScreen(), width: 360);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('Trò chơi'), findsOneWidget);
    expect(find.text('Phim ảnh'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
