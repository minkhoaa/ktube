import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_video_card.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_action_bar.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/core/theme/ktuber_icons.dart';

const _item = ShortsItem(
  videoId: 'short-a',
  title:
      'Đây là một tiêu đề dài để kiểm tra khi mở rộng chú thích ở màn hình hẹp. Âm thanh gốc và nội dung bổ sung vẫn phải hiển thị chính xác.',
  channelTitle: '@ktuber',
  likeCountText: '123 N',
);

class _Feed extends StateNotifier<ShortsState> implements ShortsNotifier {
  _Feed()
    : super(
        const ShortsState(
          isActive: true,
          items: [_item],
          activeVideoId: 'short-a',
          isFirstFrameRendered: true,
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyFeed extends _Feed {
  _EmptyFeed() {
    state = const ShortsState(isActive: true);
  }

  int loads = 0;

  @override
  Future<void> activateAndLoad({required bool isActive}) async {
    if (isActive) loads++;
  }
}

class _Playback implements KtuberPlayerService {
  final events = StreamController<KtuberPlayerState>.broadcast();
  @override
  KtuberPlayerState get shortsState =>
      const KtuberPlayerState(status: PlaybackStatus.idle);
  @override
  Stream<KtuberPlayerState> get shortsStateStream => events.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> narrow(
    WidgetTester tester,
    Widget body, {
    Size size = const Size(320, 520),
    double scale = 1.3,
    ThemeData? theme,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            padding: const EdgeInsets.only(top: 28, bottom: 12),
            textScaler: TextScaler.linear(scale),
          ),
          child: Scaffold(body: body),
        ),
      ),
    );
  }

  Widget card({
    int w = 1080,
    int h = 1920,
    void Function()? toggle,
    void Function()? like,
    bool liked = false,
    bool error = false,
  }) => ShortsVideoCard(
    item: _item.copyWith(isLiked: liked),
    isPlaying: true,
    textureId: 7,
    renderedVideoId: 'short-a',
    isFirstFrameRendered: true,
    videoWidth: w,
    videoHeight: h,
    onTogglePlay: toggle ?? () {},
    onLike: like ?? () {},
    onComments: () {},
    onShare: () {},
    errorMessage: error ? 'Lỗi phát' : null,
    onRetry: () {},
  );
  testWidgets(
    'empty Shorts retry has readable contrast in the actual dark theme',
    (t) async {
      await narrow(
        t,
        ProviderScope(
          overrides: [shortsProvider.overrideWith((_) => _EmptyFeed())],
          child: const ShortsScreen(),
        ),
        theme: YtTheme.dark,
      );
      final retry = find.text('Thử lại');
      final text = t.renderObject<RenderParagraph>(retry).text.style!.color!;
      final material = t.widget<Material>(
        find.ancestor(of: retry, matching: find.byType(Material)).first,
      );
      final light = [
        text.computeLuminance(),
        material.color!.computeLuminance(),
      ]..sort();
      expect(
        (light.last + .05) / (light.first + .05),
        greaterThanOrEqualTo(4.5),
      );
    },
  );

  testWidgets(
    'empty Shorts retry remains directly tappable on a short viewport with large text',
    (t) async {
      final feed = _EmptyFeed();
      await narrow(
        t,
        ProviderScope(
          overrides: [
            activeTabIndexProvider.overrideWith((_) => 1),
            shortsProvider.overrideWith((_) => feed),
          ],
          child: const ShortsScreen(),
        ),
        theme: YtTheme.dark,
        size: const Size(320, 260),
        scale: 2,
      );
      final initial = feed.loads;
      final retry = find.text('Thử lại');
      expect(retry.hitTestable(), findsOneWidget);
      await t.tap(retry);
      await t.pump();
      expect(feed.loads, initial + 1);
    },
  );

  testWidgets(
    'Shorts action labels wrap without ellipsis at large text sizes',
    (t) async {
      for (final scale in [1.0, 1.6, 2.0, 2.5, 3.0]) {
        await narrow(
          t,
          ProviderScope(
            overrides: [shortsProvider.overrideWith((_) => _Feed())],
            child: const ShortsScreen(),
          ),
          theme: YtTheme.dark,
          scale: scale,
        );
        for (final name in ['Không thích', 'Bình luận', 'Chia sẻ', 'Đăng ký']) {
          expect(
            t.renderObject<RenderParagraph>(find.text(name)).didExceedMaxLines,
            isFalse,
            reason: '$name at ${scale}x',
          );
        }
        expect(t.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'Shorts exposes a labeled playback target only on playable cards',
    (t) async {
      await narrow(t, card());
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      expect(find.bySemanticsLabel('Tạm dừng Shorts'), findsOneWidget);
      await narrow(t, card(error: true));
      expect(find.bySemanticsLabel('Tạm dừng Shorts'), findsNothing);
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
    },
  );
  testWidgets('contain horizontal texture and cover vertical texture', (
    t,
  ) async {
    for (final horizontal in [true, false]) {
      await narrow(
        t,
        card(w: horizontal ? 1920 : 1080, h: horizontal ? 1080 : 1920),
      );
      final fitted = t.widget<FittedBox>(
        find.ancestor(
          of: find.byType(Texture),
          matching: find.byType(FittedBox),
        ),
      );
      expect(fitted.fit, horizontal ? BoxFit.contain : BoxFit.cover);
    }
  });
  testWidgets(
    'safe header, independent 44dp targets and in-bounds metadata at 320/360',
    (t) async {
      for (final w in [320.0, 360.0]) {
        await narrow(
          t,
          ProviderScope(
            overrides: [shortsProvider.overrideWith((ref) => _Feed())],
            child: const ShortsScreen(),
          ),
          size: Size(w, 520),
        );
        final search = find.byKey(const ValueKey('shorts_search_button'));
        expect(t.getSize(search), const Size.square(44));
        expect(t.getTopLeft(search).dy, greaterThanOrEqualTo(28));
        expect(find.text('Shorts'), findsOneWidget);
        final menu = find.byIcon(KtuberIcons.moreVert);
        expect(menu, findsOneWidget);
        final rail = t.getRect(find.byType(ShortsActionBar));
        expect(rail.top, greaterThanOrEqualTo(t.getBottomLeft(search).dy));
        expect(
          rail.left,
          greaterThanOrEqualTo(t.getTopRight(find.text(_item.title)).dx),
        );
        expect(t.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'single tap fades a 64dp play/pause badge; double tap likes only once',
    (t) async {
      int toggles = 0, likes = 0;
      await narrow(t, card(toggle: () => toggles++, like: () => likes++));
      const p = Offset(110, 156);
      await t.tapAt(p);
      await t.pump(const Duration(milliseconds: 310));
      await t.pump();
      expect(toggles, 1);
      expect(
        t.getSize(find.byKey(const ValueKey('shorts_play_feedback'))),
        const Size.square(64),
      );
      await t.pump(const Duration(milliseconds: 360));
      expect(find.byKey(const ValueKey('shorts_play_feedback')), findsNothing);
      Future<void> twice() async {
        await t.tapAt(p);
        await t.pump(const Duration(milliseconds: 80));
        await t.tapAt(p);
        await t.pump();
        expect(find.byIcon(KtuberIcons.heart), findsOneWidget);
        await t.pump(const Duration(milliseconds: 800));
      }

      await twice();
      expect(toggles, 1);
      expect(likes, 1);
      await narrow(
        t,
        card(toggle: () => toggles++, like: () => likes++, liked: true),
      );
      await twice();
      expect(toggles, 1);
      expect(likes, 1);
    },
  );
  testWidgets(
    'expand long caption and keep controls apart; short viewport retries on top',
    (t) async {
      await narrow(t, card());
      final caption = find.text(_item.title);
      expect(t.widget<Text>(caption).maxLines, 2);
      await t.tap(caption);
      await t.pumpAndSettle();
      expect(t.widget<Text>(caption).maxLines, isNull);
      expect(t.takeException(), isNull);
      await narrow(
        t,
        card(error: true),
        size: const Size(360, 260),
        scale: 1.6,
      );
      expect(find.text('Thử lại').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('share action copies the current Short and reports success', (
    t,
  ) async {
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await narrow(
      t,
      ProviderScope(
        overrides: [shortsProvider.overrideWith((ref) => _Feed())],
        child: const ShortsScreen(),
      ),
    );
    await t.tap(find.byIcon(KtuberIcons.share));
    await t.pumpAndSettle();
    expect(copied, 'https://www.youtube.com/shorts/short-a');
    expect(find.textContaining('Đã sao chép'), findsOneWidget);
  });
  testWidgets(
    '2dp progress never leaks previous video or rebuilds card on ticks',
    (t) async {
      final player = _Playback();
      addTearDown(player.events.close);
      await narrow(
        t,
        ProviderScope(
          overrides: [
            shortsProvider.overrideWith((ref) => _Feed()),
            playerServiceProvider.overrideWithValue(player),
          ],
          child: const ShortsScreen(),
        ),
      );
      final initial = t.widget<ShortsVideoCard>(find.byType(ShortsVideoCard));
      for (final id in ['short-a', 'old']) {
        player.events.add(
          KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: VideoItem(
              id: id,
              title: '',
              author: '',
              duration: '',
              thumbnailUrl: '',
            ),
            position: const Duration(seconds: 1),
            duration: const Duration(seconds: 4),
          ),
        );
        await t.pump();
        await t.pump();
        final track = find.byKey(const ValueKey('shorts_progress'));
        expect(t.getSize(track).height, 2);
        expect(
          t.widget<LinearProgressIndicator>(track).value,
          id == 'short-a' ? .25 : 0,
        );
        expect(
          identical(
            t.widget<ShortsVideoCard>(find.byType(ShortsVideoCard)),
            initial,
          ),
          isTrue,
        );
      }
    },
  );
  testWidgets(
    'overflow menu copies the current short and keeps ordinary taps isolated',
    (t) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? link;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          link = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await narrow(
        t,
        ProviderScope(
          overrides: [
            activeTabIndexProvider.overrideWith((_) => 1),
            shortsProvider.overrideWith((_) => _Feed()),
          ],
          child: const ShortsScreen(),
        ),
      );
      await t.tap(find.byIcon(KtuberIcons.moreVert));
      await t.pumpAndSettle();
      await t.tap(find.text('Sao chép liên kết'));
      await t.pumpAndSettle();
      expect(link, 'https://www.youtube.com/shorts/short-a');
    },
  );
  testWidgets(
    'resolve channel only on explicit tap, coalesce taps and do not fake a subscription',
    (t) async {
      final client = _ChannelLookup();
      await narrow(
        t,
        ProviderScope(
          overrides: [
            activeTabIndexProvider.overrideWith((_) => 1),
            innertubeClientProvider.overrideWithValue(client),
            shortsProvider.overrideWith((_) => _Feed()),
          ],
          child: const ShortsScreen(),
        ),
      );
      expect(client.calls, 0);
      await t.tap(find.text('Đăng ký'));
      await t.pump();
      await t.tap(find.text('Đăng ký'));
      await t.pump();
      expect(client.calls, 1);
      client.result.complete(
        const WatchNextResponse(
          videoId: 'short-a',
          title: '',
          description: '',
          channelId: '',
          channelTitle: '',
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Không tìm thấy kênh của video này.'), findsOneWidget);
      expect(find.text('Đã đăng ký'), findsNothing);
    },
  );
}

class _ChannelLookup implements InnertubeClient {
  int calls = 0;
  final result = Completer<WatchNextResponse>();
  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) {
    calls++;
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
