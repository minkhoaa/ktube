import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_card.dart';
import 'package:ktuber/features/feed/presentation/widgets/video_shelf.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/main.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

const _a = VideoItem(
  id: 'a',
  title: 'Home A',
  author: 'A',
  thumbnailUrl: '',
  duration: '1:11',
);
const _b = VideoItem(
  id: 'b',
  title: 'Live B',
  author: 'B',
  thumbnailUrl: '',
  duration: 'LIVE',
);

class _Client extends InnertubeClient {
  String? next;
  bool showMusic = true;
  @override
  Future<ChannelDetail> fetchChannel(String channelId) async =>
      ChannelDetail(channelId: channelId, title: 'Creator');
  final requests = <String, List<Completer<List<VideoItem>>>>{};
  Future<List<VideoItem>> _enqueue(String label) {
    final pending = Completer<List<VideoItem>>();
    (requests[label] ??= []).add(pending);
    return pending.future;
  }

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async {
    final items = await _enqueue(continuation ?? 'Home');
    return HomePage(
      items: items,
      continuationToken: next,
      chips: showMusic
          ? const [(label: 'Âm nhạc', token: 'Âm nhạc')]
          : const [],
    );
  }
}

class _Spy extends StateNotifier<KtuberPlayerState> implements PlayerNotifier {
  _Spy([KtuberPlayerState? starting])
    : super(starting ?? const KtuberPlayerState(status: PlaybackStatus.idle));
  final played = <String>[];
  final down = <String>[];
  final idle = <List<String>>[];
  @override
  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) async => played.add(video.id);
  @override
  Future<void> prefetchPointerDown(VideoItem video) async => down.add(video.id);
  @override
  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) async {
    idle.add(videos.map((video) => video.id).toList());
    return true;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(_Client, _Spy)> _start(WidgetTester t) async {
  final client = _Client();
  final player = _Spy();
  t.view.physicalSize = const Size(360, 720);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(client.dispose);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        innertubeClientProvider.overrideWithValue(client),
        playerProvider.overrideWith((ref) => player),
      ],
      child: const MaterialApp(home: FeedScreen()),
    ),
  );
  return (client, player);
}

Future<void> _refresh(WidgetTester t) async {
  await t.drag(find.byType(ListView), const Offset(0, 400));
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
}

Future<void> _select(WidgetTester t, String label) async {
  await t.ensureVisible(find.text(label));
  await t.pump();
  await t.tap(find.text(label));
  await t.pump();
}

void main() {
  testWidgets('Home pointer down cancels the pending viewport warmup', (t) async {
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a, _b]);
    await t.pump();
    final press = await t.startGesture(t.getCenter(find.byType(VideoCard).first));
    expect(player.down, ['a']);
    await t.pump(FeedScreen.idlePrefetchDelay);
    expect(player.idle, isEmpty);
    await press.cancel();
  });

  testWidgets(
    'A recreated Home feed selects All and lets the prior chip be selected again',
    (t) async {
      final (client, _) = await _start(t);
      client.requests['Home']!.single.complete([_a]);
      await t.pumpAndSettle();
      await _select(t, 'Âm nhạc');
      client.requests['Âm nhạc']!.single.complete([_b]);
      await t.pumpAndSettle();

      bool selected(String label) => t
          .widget<Semantics>(
            find
                .ancestor(
                  of: find.text(label),
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        widget is Semantics &&
                        widget.properties.selected != null,
                  ),
                )
                .first,
          )
          .properties
          .selected!;

      expect(selected('Âm nhạc'), isTrue);
      ProviderScope.containerOf(
        t.element(find.byType(FeedScreen)),
      ).refresh(feedProvider.notifier);
      expect(client.requests['Home'], hasLength(2));
      client.requests['Home']!.last.complete([_a]);
      await t.pumpAndSettle();
      expect(selected('Tất cả'), isTrue);
      expect(selected('Âm nhạc'), isFalse);

      await _select(t, 'Âm nhạc');
      expect(client.requests['Âm nhạc'], hasLength(2));
      client.requests['Âm nhạc']!.last.complete([_b]);
      await t.pumpAndSettle();
      expect(selected('Âm nhạc'), isTrue);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Near end loads once and retries a failed page in place', (
    t,
  ) async {
    final (client, _) = await _start(t);
    client.next = 'page-two';
    client.requests['Home']!.single.complete(
      List.generate(
        6,
        (i) => VideoItem(
          id: 'row$i',
          title: 'Row $i',
          author: '',
          duration: '',
          thumbnailUrl: '',
        ),
      ),
    );
    await t.pumpAndSettle();
    final position = t
        .widget<ListView>(find.byType(ListView))
        .controller!
        .position;
    position.jumpTo(position.maxScrollExtent * .85);
    await t.pump();
    position.jumpTo(position.maxScrollExtent);
    await t.pump();
    expect(client.requests['page-two'], hasLength(1));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    client.requests['page-two']!.single.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(find.text('Row 5'), findsOneWidget);
    await t.tap(find.text('Thử lại'));
    client.next = null;
    client.requests['page-two']!.last.complete([_b]);
    await t.pumpAndSettle();
    expect(find.text(_b.title), findsOneWidget);
    expect(client.requests['Home'], hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Avatar and author open the channel; Not interested supports undo',
    (t) async {
      final (client, spy) = await _start(t);
      const creator = VideoItem(
        id: 'c',
        title: 'Clip',
        author: 'Author',
        channelId: 'UC1',
        duration: '',
        thumbnailUrl: '',
      );
      client.requests['Home']!.single.complete([creator]);
      await t.pumpAndSettle();
      for (final target in ['A', 'Author']) {
        await t.tap(find.text(target));
        await t.pumpAndSettle();
        expect(
          t.widget<ChannelScreen>(find.byType(ChannelScreen)).channelId,
          'UC1',
        );
        await t.pageBack();
        await t.pumpAndSettle();
      }
      await t.tap(find.byIcon(KtuberIcons.moreVert));
      await t.pumpAndSettle();
      expect(find.text('Đi tới kênh'), findsOneWidget);
      await t.tap(find.text('Không quan tâm'));
      await t.pumpAndSettle();
      expect(find.text(creator.title), findsNothing);
      await t.tap(find.text('Hoàn tác'));
      await t.pumpAndSettle();
      expect(find.text(creator.title), findsOneWidget);
      expect(spy.played, isEmpty);
      expect(spy.down, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Home offline Retry stays above the miniplayer in landscape', (
    t,
  ) async {
    final client = _Client();
    final player = _Spy(
      const KtuberPlayerState(currentVideo: _a, status: PlaybackStatus.paused),
    );
    t.view.physicalSize = const Size(640, 240);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(client.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          playerProvider.overrideWith((ref) => player),
        ],
        child: const KTuberApp(),
      ),
    );
    await t.pump();
    client.requests['Home']!.single.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(find.text('Xem video đã tải xuống'), findsOneWidget);
    final retry = find.widgetWithText(FilledButton, 'Thử lại');
    final scroll = find
        .ancestor(of: retry, matching: find.byType(SingleChildScrollView))
        .first;
    final miniTop = t.getTopLeft(find.byType(MiniplayerView)).dy;
    if (t.getBottomLeft(retry).dy > miniTop) {
      final top = t.getTopLeft(scroll).dy;
      await t.dragFrom(Offset(320, (top + miniTop) / 2), const Offset(0, -185));
      await t.pumpAndSettle();
    }
    expect(retry.hitTestable(), findsOneWidget);
    expect(
      t.getBottomLeft(find.text('Thử lại')).dy,
      lessThanOrEqualTo(miniTop),
    );
    await t.tap(retry);
    await t.pump();
    expect(client.requests['Home']!.length, 2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'feed undo floats above the dock and keyboard, and cancels feedback',
    (t) async {
      const hidden = VideoItem(
        id: 'feedback',
        title: 'Feedback video',
        author: 'Creator',
        channelId: 'creator',
        thumbnailUrl: '',
        duration: '1:11',
        notInterestedFeedbackToken: 'hide-token',
      );
      final sent = <String>[];
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 720);
      t.view.viewPadding = const FakeViewPadding(bottom: 24);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            feedProvider.overrideWith(
              (_) => FeedNotifier(
                ({continuation}) async => const HomePage(items: [hidden]),
                onNotInterested: (token) async => sent.add(token),
              ),
            ),
            playerProvider.overrideWith(
              (_) => _Spy(
                const KtuberPlayerState(
                  currentVideo: _a,
                  status: PlaybackStatus.paused,
                ),
              ),
            ),
          ],
          child: const KTuberApp(),
        ),
      );
      await t.pumpAndSettle();
      final card = find.byType(VideoCard);
      final avatar = find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is InkWell &&
              widget.child is SizedBox &&
              (widget.child! as SizedBox).width == 48,
        ),
      );
      expect(t.getSize(avatar), const Size.square(48));

      Future<void> hide() async {
        await t.tap(
          find.descendant(of: card, matching: find.byTooltip('Thao tác khác')),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Không quan tâm'));
        await t.pumpAndSettle();
      }

      await hide();
      final snackBar = find.byType(SnackBar);
      final mini = find.byType(MiniplayerView);
      expect(
        t.getBottomLeft(snackBar).dy,
        lessThanOrEqualTo(t.getTopLeft(mini).dy),
      );
      t.view.viewInsets = const FakeViewPadding(bottom: 220);
      await t.pumpAndSettle();
      expect(
        t.getBottomLeft(snackBar).dy,
        lessThanOrEqualTo(t.getTopLeft(mini).dy),
      );
      expect(t.getBottomLeft(snackBar).dy, lessThan(500));
      expect(sent, isEmpty);
      await t.tap(find.text('Hoàn tác'));
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      expect(find.text(hidden.title), findsOneWidget);
      await t.pump(feedFeedbackUndoWindow);
      expect(sent, isEmpty);

      await hide();
      await t.pump(feedFeedbackUndoWindow);
      await t.pumpAndSettle();
      expect(sent, ['hide-token']);
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final label in ['Home', 'Âm nhạc', 'Trực tiếp']) {
    testWidgets('Empty $label allows reloading the current topic', (t) async {
      final (client, player) = await _start(t);
      client.showMusic = label == 'Âm nhạc';
      client.requests['Home']!.single.complete(label == 'Home' ? [] : [_a]);
      await t.pumpAndSettle();
      if (label != 'Home') await _select(t, label);
      if (label == 'Âm nhạc') client.requests[label]!.single.complete([]);
      await t.pumpAndSettle();
      expect(find.text('Không có video nào'), findsOneWidget);
      final request = label == 'Âm nhạc' ? label : 'Home';
      await t.tap(find.text('Thử lại'));
      await t.pump();
      expect(client.requests[request]!.length, 2);
      expect(player.played, isEmpty);
      client.requests[request]!.last.complete([_a, _b]);
      await t.pumpAndSettle();
      expect(find.text(_b.title), findsOneWidget);
      expect(
        find.text(_a.title),
        label == 'Trực tiếp' ? findsNothing : findsOneWidget,
      );
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets('Offline retry cannot resend while pending', (t) async {
    final (client, _) = await _start(t);
    client.requests['Home']!.single.completeError(StateError('offline'));
    await t.pumpAndSettle();
    await t.tap(find.text('Thử lại'));
    await t.tap(find.text('Thử lại'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('Thử lại'), findsNothing);
    expect(find.bySemanticsLabel('Đang tải video'), findsOneWidget);
    expect(client.requests['Home']!.length, 2);
    client.requests['Home']!.last.complete([_a]);
    await t.pumpAndSettle();
    expect(find.text(_a.title), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('A refresh cannot transfer a pressed card to another video', (
    t,
  ) async {
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a]);
    await t.pumpAndSettle();
    await _refresh(t);
    expect(client.requests['Home']!.length, 2);
    final press = await t.startGesture(t.getCenter(find.byType(VideoCard)));
    await t.pump(const Duration(milliseconds: 125));
    expect(player.down, ['a']);
    client.requests['Home']!.last.complete([_b]);
    await t.pump();
    await t.pump();
    expect(find.text(_b.title), findsOneWidget);
    await press.up();
    await t.pumpAndSettle();
    expect(player.played, isEmpty);
    await t.tap(find.byType(VideoCard));
    await t.pump();
    expect(player.played, ['b']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'A refresh cannot transfer a pressed overflow action to another video',
    (t) async {
      final (client, player) = await _start(t);
      client.requests['Home']!.single.complete([_a]);
      await t.pumpAndSettle();
      await _refresh(t);
      expect(client.requests['Home']!.length, 2);
      final press = await t.startGesture(
        t.getCenter(find.byIcon(KtuberIcons.moreVert)),
      );
      await t.pump(const Duration(milliseconds: 125));
      client.requests['Home']!.last.complete([_b]);
      await t.pump();
      await t.pump();
      expect(find.text(_b.title), findsOneWidget);
      await press.up();
      await t.pumpAndSettle();
      expect(find.text('Chia sẻ'), findsNothing);
      expect(player.played, isEmpty);
      expect(player.down, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Simultaneous card presses cannot open two videos', (t) async {
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a, _b]);
    await t.pumpAndSettle();
    final a = await t.startGesture(
      t.getCenter(find.byType(VideoCard).first),
      pointer: 5,
    );
    final b = await t.startGesture(
      t.getCenter(find.byType(VideoCard).last),
      pointer: 6,
    );
    await t.pump(const Duration(milliseconds: 125));
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(player.played, ['a']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Long press overflow does not play or warm a video', (t) async {
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a]);
    await t.pumpAndSettle();
    await t.longPress(find.byIcon(KtuberIcons.moreVert));
    await t.pumpAndSettle();
    expect(player.down, isEmpty);
    expect(player.played, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Old refresh does not replace a selected topic or its idle targets',
    (t) async {
      final (client, player) = await _start(t);
      client.requests['Home']!.single.complete([_a]);
      await t.pumpAndSettle();
      await _refresh(t);
      expect(client.requests['Home']!.length, 2);
      await _select(t, 'Âm nhạc');
      player.idle.clear();
      client.requests['Âm nhạc']!.single.complete([_b]);
      await t.pumpAndSettle();
      client.requests['Home']!.last.complete([_a]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text(_b.title), findsOneWidget);
      expect(find.text(_a.title), findsNothing);
      expect(player.idle, [
        ['b'],
      ]);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Pending menu for A still handles A when feed moves to B', (
    t,
  ) async {
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a]);
    await t.pumpAndSettle();
    await _refresh(t);
    await t.tap(find.byIcon(KtuberIcons.moreVert));
    await t.pump();
    await t.pump(const Duration(milliseconds: 450));
    client.requests['Home']!.last.complete([_b]);
    await t.pumpAndSettle();
    await t.tap(find.text('Chia sẻ'));
    await t.pumpAndSettle();
    expect(copied, 'https://youtu.be/a');
    expect(player.played, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Simultaneous overflow presses do not stack sheets', (t) async {
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a, _b]);
    await t.pumpAndSettle();
    final a = await t.startGesture(
      t.getCenter(find.byIcon(KtuberIcons.moreVert).first),
      pointer: 5,
    );
    final b = await t.startGesture(
      t.getCenter(find.byIcon(KtuberIcons.moreVert).last),
      pointer: 6,
    );
    await t.pump(const Duration(milliseconds: 125));
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(find.text('Chia sẻ'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Chia sẻ'), findsNothing);
    expect(player.played, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Starting playback blocks a second finger opening overflow', (
    t,
  ) async {
    final (client, player) = await _start(t);
    client.requests['Home']!.single.complete([_a, _b]);
    await t.pumpAndSettle();
    final a = await t.startGesture(
      t.getCenter(find.byType(VideoCard).first),
      pointer: 5,
    );
    final b = await t.startGesture(
      t.getCenter(find.byIcon(KtuberIcons.moreVert).last),
      pointer: 6,
    );
    await t.pump(const Duration(milliseconds: 125));
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(player.played, ['a']);
    expect(find.text('Chia sẻ'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Music refresh does not bleed into newer Music search after chip switch',
    (t) async {
      final (client, player) = await _start(t);
      client.requests['Home']!.single.complete([_a]);
      await t.pumpAndSettle();
      await _select(t, 'Âm nhạc');
      client.requests['Âm nhạc']!.single.complete([_a]);
      await t.pumpAndSettle();
      await _refresh(t);
      expect(client.requests['Âm nhạc']!.length, 2);
      await _select(t, 'Tất cả');
      await t.pump(const Duration(milliseconds: 900));
      expect(find.text(_a.title), findsOneWidget);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      await _select(t, 'Âm nhạc');
      expect(client.requests['Âm nhạc']!.length, 3);
      player.idle.clear();
      client.requests['Âm nhạc']!.last.complete([_b]);
      await t.pumpAndSettle();
      client.requests['Âm nhạc']![1].complete([_a]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text(_b.title), findsOneWidget);
      expect(find.text(_a.title), findsNothing);
      expect(player.idle, [
        ['b'],
      ]);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Home chip selected during Music refresh can trigger its own pull',
    (t) async {
      final (client, _) = await _start(t);
      client.requests['Home']!.single.complete([_a]);
      await t.pumpAndSettle();
      await _select(t, 'Âm nhạc');
      client.requests['Âm nhạc']!.single.complete([_b]);
      await t.pumpAndSettle();
      await _refresh(t);
      expect(client.requests['Âm nhạc']!.length, 2);
      await _select(t, 'Tất cả');
      await t.pump(const Duration(milliseconds: 900));
      expect(find.text(_a.title), findsOneWidget);
      await _refresh(t);
      expect(client.requests['Home']!.length, 2);
      client.requests['Home']!.last.complete([_b]);
      client.requests['Âm nhạc']!.last.complete([_a]);
      await t.pumpAndSettle();
      expect(find.text(_b.title), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Live filter keeps a shared Home refresh and its loading feedback',
    (t) async {
      final (client, _) = await _start(t);
      client.showMusic = false;
      client.requests['Home']!.single.complete([_a, _b]);
      await t.pumpAndSettle();
      await _refresh(t);
      await _select(t, 'Trực tiếp');
      await t.pump(const Duration(milliseconds: 900));
      expect(find.text(_b.title), findsOneWidget);
      expect(find.text(_a.title), findsNothing);
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(client.requests['Home']!.length, 2);
      client.requests['Home']!.last.complete([_a]);
      await t.pumpAndSettle();
      expect(find.text('Không có video nào'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Horizontal news shelf plays on tap, warms on press, and supports hide with undo',
    (t) async {
      const news1 = VideoItem(
        id: 'news-1',
        title: 'Bản tin nổi bật 1',
        author: 'Kênh Thời Sự',
        channelId: 'UCnews',
        thumbnailUrl: '',
        duration: '03:20',
        notInterestedFeedbackToken: 'hide-news-1',
      );
      const news2 = VideoItem(
        id: 'news-2',
        title: 'Bản tin nổi bật 2',
        author: 'Kênh Thời Sự',
        channelId: 'UCnews',
        thumbnailUrl: '',
        duration: '05:10',
      );
      final player = _Spy();
      final sentFeedback = <String>[];
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      await t.pumpWidget(
        ProviderScope(
          overrides: [
            feedProvider.overrideWith(
              (_) => FeedNotifier(
                ({continuation}) async => const HomePage(
                  items: [_a, _b],
                  shelves: [
                    HomeVideoShelf(
                      title: 'Tin nổi bật',
                      videos: [news1, news2],
                      anchorIndex: 1,
                    ),
                  ],
                ),
                onNotInterested: (token) async => sentFeedback.add(token),
              ),
            ),
            playerProvider.overrideWith((_) => player),
          ],
          child: const MaterialApp(home: FeedScreen()),
        ),
      );
      await t.pumpAndSettle();

      await t.pump(FeedScreen.idlePrefetchDelay);
      expect(player.idle, isNotEmpty);
      expect(player.idle.last, isNot(contains('news-1')));

      final shelfMore = find
          .descendant(
            of: find.byType(VideoShelf),
            matching: find.byTooltip('Thao tác khác'),
          )
          .first;
      await t.tap(shelfMore);
      await t.pumpAndSettle();
      expect(player.down, isEmpty);
      expect(player.played, isEmpty);
      await t.tap(find.text('Không quan tâm'));
      await t.pumpAndSettle();
      expect(find.text(news1.title), findsNothing);
      expect(find.text(news2.title), findsOneWidget);
      await t.tap(find.text('Hoàn tác'));
      await t.pumpAndSettle();
      expect(find.text(news1.title), findsOneWidget);
      await t.pump(feedFeedbackUndoWindow);
      expect(sentFeedback, isEmpty);

      await t.tap(find.text(news1.title));
      await t.pump();
      expect(player.down, ['news-1']);
      expect(player.played, ['news-1']);
      await t.pumpWidget(const SizedBox());
    },
  );
}
