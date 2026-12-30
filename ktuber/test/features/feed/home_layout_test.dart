import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/download_quality_dialog.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_shelf.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

const _recorded = VideoItem(
  id: 'a',
  title: 'Cuộc sống đô thị qua góc nhìn của những nhà làm phim độc lập',
  author: 'Ánh',
  thumbnailUrl: '',
  duration: '10:51',
  viewCount: '105 lượt xem',
  publishedTime: '2 giờ trước',
);

const _stream = VideoItem(
  id: 'b',
  title: 'Chương trình',
  author: 'N',
  thumbnailUrl: '',
  duration: 'LIVE',
);

class _Playlists extends JsonPlaylistsStore {
  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [];
}

class _TopicClient extends InnertubeClient {
  final manifest = Completer<StreamManifest>();
  final manifestCalls = <String>[];

  @override
  Future<StreamManifest> getPlayerManifest(String videoId) {
    manifestCalls.add(videoId);
    return manifest.future;
  }

  final responses = <String, Completer<List<VideoItem>>>{};

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async => HomePage(
    items: continuation == null
        ? const [_recorded, _stream]
        : await (responses[continuation] = Completer<List<VideoItem>>()).future,
    chips: const [
      (label: 'Âm nhạc', token: 'Âm nhạc'),
      (label: 'Tin tức', token: 'Tin tức'),
    ],
  );
}

Widget _home({
  double scale = 1,
  Future<List<VideoItem>>? loading,
  _TopicClient? client,
  bool reduceMotion = false,
}) => ProviderScope(
  overrides: [
    if (client == null)
      feedProvider.overrideWith(
        (ref) => FeedNotifier(
          ({continuation}) async => HomePage(
            items: loading == null ? const [_recorded, _stream] : await loading,
          ),
        ),
      ),
    if (client != null) innertubeClientProvider.overrideWithValue(client),
    localPlaylistsStoreProvider.overrideWithValue(_Playlists()),
  ],
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
        ),
        child: const FeedScreen(),
      ),
    ),
  ),
);

void main() {
  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 1.3, 1.6]) {
      testWidgets('Home card geometry: $width dp at $scale', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(_home(scale: scale));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final thumb = find.descendant(
          of: find.byType(VideoCard).first,
          matching: find.byType(AspectRatio),
        );
        final rect = tester.getRect(thumb);
        expect(rect.left, 12);
        expect(rect.size, Size(width - 24, (width - 24) * 9 / 16));
        final metadata = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data?.replaceAll('\u00a0', ' ') ==
                  'Ánh · 105 lượt xem · 2 giờ trước',
        );
        expect(metadata, findsOneWidget);
        expect(tester.widget<Text>(metadata).maxLines, scale > 1 ? 2 : 1);
        expect(find.text('TRỰC TIẾP'), findsOneWidget);
        expect(find.text('Á'), findsOneWidget);
        expect(find.text('10:51'), findsOneWidget);
        final chip = tester.getSize(
          find.widgetWithText(InkWell, 'Tất cả').first,
        );
        expect(chip.height, greaterThanOrEqualTo(48.0));
        expect(chip.width, greaterThanOrEqualTo(48.0));
        expect(find.byTooltip('Tìm kiếm'), findsOneWidget);
        expect(find.byTooltip('Cài đặt'), findsOneWidget);
        expect(find.byTooltip('Thịnh hành'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('Category changes discard late results without replacing Home', (
    tester,
  ) async {
    final client = _TopicClient();
    await tester.pumpWidget(_home(client: client));
    await tester.pump();
    await tester.tap(find.text('Âm nhạc'));
    await tester.pump();
    expect(client.responses.keys, ['Âm nhạc']);
    await tester.tap(find.text('Tin tức'));
    await tester.pump();
    client.responses['Tin tức']!.complete([_stream]);
    await tester.pump();
    await tester.pump();
    client.responses['Âm nhạc']!.complete([_recorded]);
    await tester.pump();
    expect(find.text(_recorded.title), findsNothing);
    expect(find.text(_stream.title), findsOneWidget);
    await tester.tap(find.text('Tất cả'));
    await tester.pump();
    expect(find.text(_recorded.title), findsOneWidget);
    expect(find.text(_stream.title), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Live and recent chips only show supported Home metadata', (
    tester,
  ) async {
    await tester.pumpWidget(_home());
    await tester.pump();
    for (final label in ['Trực tiếp', 'Mới tải lên']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pump();
      expect(find.byType(VideoCard), findsOneWidget);
      expect(
        find.text(label == 'Trực tiếp' ? _stream.title : _recorded.title),
        findsOneWidget,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home replaces placeholder actions with working shortcuts', (
    tester,
  ) async {
    await tester.pumpWidget(_home());
    await tester.pump();
    expect(find.byIcon(Icons.cast), findsNothing);
    expect(find.byIcon(Icons.notifications_outlined), findsNothing);
    await tester.tap(find.byTooltip('Cài đặt'));
    await tester.pumpAndSettle();
    expect(find.byType(FeedScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Video menu routes the selected ID to playlist and muxed/audio picker',
    (tester) async {
      const nativePlayer = MethodChannel(AndroidMedia3Backend.methodChannelName);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(nativePlayer, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(nativePlayer, null));
      final client = _TopicClient();
      await tester.pumpWidget(_home(client: client));
      await tester.pump();
      await tester.tap(find.byIcon(KtuberIcons.moreVert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lưu vào danh sách phát'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SaveToPlaylistBottomSheet>(
              find.byType(SaveToPlaylistBottomSheet),
            )
            .videoId,
        _recorded.id,
      );
      expect(client.manifestCalls, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(KtuberIcons.moreVert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tải xuống'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.manifestCalls, [_recorded.id]);
      client.manifest.complete(
        const StreamManifest(
          videoId: 'a',
          videoStreams: [],
          audioStreams: [],
          progressiveStreams: [],
        ),
      );
      await tester.pumpAndSettle();
      final picker = tester.widget<DownloadQualityDialog>(
        find.byType(DownloadQualityDialog),
      );
      expect(picker.manifest.videoId, _recorded.id);
      expect(picker.videoTitle, _recorded.title);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Loading respects reduced motion and has a single status', (
    tester,
  ) async {
    await tester.pumpWidget(
      _home(loading: Completer<List<VideoItem>>().future, reduceMotion: true),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('Đang tải video'), findsOneWidget);
  });

  testWidgets(
    'Overflow shows real actions without playback or pointer prefetch',
    (tester) async {
      var presses = 0;
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: VideoCard(
                video: _recorded,
                onTap: () => presses++,
                onPointerDown: () => presses++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(KtuberIcons.moreVert));
      await tester.pumpAndSettle();
      expect(presses, 0);
      expect(find.text('Lưu vào danh sách phát'), findsOneWidget);
      expect(find.text('Tải xuống'), findsOneWidget);
      await tester.tap(find.text('Chia sẻ'));
      await tester.pumpAndSettle();
      expect(copied, 'https://youtu.be/a');
    },
  );

  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 1.3, 1.6]) {
      testWidgets(
        'Home renders Tin nổi bật as a horizontal shelf without overflow: $width dp at $scale',
        (tester) async {
          const newsA = VideoItem(
            id: 'news-a',
            title: 'Bản tin thời sự tổng hợp sự kiện đáng chú ý trong ngày',
            author: 'VTV24',
            duration: '04:15',
            thumbnailUrl: '',
            viewCount: '85 N lượt xem',
            publishedTime: '1 giờ trước',
          );
          const newsB = VideoItem(
            id: 'news-b',
            title: 'Trực tiếp diễn biến mới nhất',
            author: 'Truyền hình Tin tức',
            duration: 'LIVE',
            thumbnailUrl: '',
            viewCount: '12 N đang xem',
          );
          await tester.binding.setSurfaceSize(Size(width, 960));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                feedProvider.overrideWith(
                  (_) => FeedNotifier(
                    ({continuation}) async => const HomePage(
                      items: [_recorded, _stream],
                      shelves: [
                        HomeVideoShelf(
                          title: 'Tin nổi bật',
                          subtitle: 'Cập nhật mới nhất',
                          videos: [newsA, newsB],
                          anchorIndex: 1,
                        ),
                      ],
                    ),
                  ),
                ),
                localPlaylistsStoreProvider.overrideWithValue(_Playlists()),
              ],
              child: MaterialApp(
                theme: ThemeData.dark(),
                home: Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: const FeedScreen(),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.byType(VideoShelf), findsOneWidget);
          expect(find.text('Tin nổi bật'), findsOneWidget);
          expect(find.text('Cập nhật mới nhất'), findsOneWidget);
          expect(find.text(newsA.title), findsOneWidget);
          expect(find.byType(VideoCard), findsNWidgets(2));
          final horizontalList = tester.widget<ListView>(
            find.descendant(
              of: find.byType(VideoShelf),
              matching: find.byType(ListView),
            ),
          );
          expect(horizontalList.scrollDirection, Axis.horizontal);
          final firstCardY = tester.getTopLeft(find.byType(VideoCard).first).dy;
          final shelfY = tester.getTopLeft(find.byType(VideoShelf)).dy;
          final secondCardY = tester.getTopLeft(find.byType(VideoCard).last).dy;
          expect(firstCardY, lessThan(shelfY));
          expect(shelfY, lessThan(secondCardY));

          await tester.tap(find.text('Trực tiếp'));
          await tester.pump();
          expect(find.byType(VideoShelf), findsNothing);
          expect(find.byType(VideoCard), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
