import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

class _TrendingClient extends InnertubeClient {
  final requests = <(String, TrendingTab, String?)>[];

  @override
  Future<PagedResult<VideoItem>> getTrendingPage({
    String country = 'VN',
    TrendingTab tab = TrendingTab.now,
    String? continuation,
  }) async {
    requests.add((country, tab, continuation));
    final label = '$country ${tab.name}';
    return PagedResult(
      items: [
        for (final i
            in (continuation == null ? List.generate(15, (i) => i) : [15, 16]))
          VideoItem(
            id: '$label-$i',
            title: '$label $i',
            author: 'KT',
            duration: '1:00',
            thumbnailUrl: '',
          ),
      ],
      continuationToken:
          country == 'JP' && tab == TrendingTab.music && continuation == null
          ? 'next'
          : null,
    );
  }
}

void main() {
  testWidgets('global country change reloads the visible Music tab', (t) async {
    final client = _TrendingClient();
    addTearDown(client.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [innertubeClientProvider.overrideWithValue(client)],
        child: const MaterialApp(home: TrendingScreen()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Âm nhạc (Charts)'));
    await t.pumpAndSettle();
    expect(find.text('VN music 0').hitTestable(), findsOneWidget);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(TrendingScreen)),
      listen: false,
    );
    scope.read(settingsProvider.notifier).setContentCountry('JP');
    await t.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    expect(client.requests.last, ('JP', TrendingTab.music, null));
    expect(find.text('JP music 0').hitTestable(), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'Home and Library Trending routes keep independent tabs, regions and pages',
    (t) async {
      final client = _TrendingClient();
      addTearDown(client.dispose);
      final selected = ValueNotifier(0);
      addTearDown(selected.dispose);
      final navs = List.generate(2, (_) => GlobalKey<NavigatorState>());
      await t.pumpWidget(
        ProviderScope(
          overrides: [innertubeClientProvider.overrideWithValue(client)],
          child: MaterialApp(
            home: ValueListenableBuilder<int>(
              valueListenable: selected,
              builder: (context, index, _) => IndexedStack(
                index: index,
                children: [
                  for (final (i, label) in ['Home', 'Library'].indexed)
                    Navigator(
                      key: navs[i],
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (context) => Scaffold(
                          body: TextButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const TrendingScreen(),
                              ),
                            ),
                            child: Text('$label Trending'),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Home Trending'));
      await t.pumpAndSettle();
      await t.tap(find.text('Âm nhạc (Charts)'));
      await t.pumpAndSettle();
      await t.tap(find.text('VN'));
      await t.pumpAndSettle();
      final japan = find.text('Nhật Bản (Japan)');
      await t.ensureVisible(japan);
      await t.tap(japan);
      await t.pumpAndSettle();
      expect(find.text('JP music 0'), findsOneWidget);

      ScrollPosition position() => t
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      position().jumpTo(position().maxScrollExtent);
      await t.pumpAndSettle();
      position().jumpTo(position().maxScrollExtent);
      await t.pumpAndSettle();
      final offset = position().pixels;
      expect(offset, greaterThan(100));
      expect(find.text('JP music 16').hitTestable(), findsOneWidget);

      selected.value = 1;
      await t.pumpAndSettle();
      await t.tap(find.text('Library Trending'));
      await t.pumpAndSettle();
      expect(find.text('VN now 0').hitTestable(), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(position().pixels, 0);

      selected.value = 0;
      await t.pumpAndSettle();
      expect(find.text('JP'), findsOneWidget);
      expect(find.text('JP music 16').hitTestable(), findsOneWidget);
      expect(position().pixels, closeTo(offset, 1));
      expect(client.requests, [
        ('VN', TrendingTab.now, null),
        ('VN', TrendingTab.music, null),
        ('JP', TrendingTab.music, null),
        ('JP', TrendingTab.music, 'next'),
        ('VN', TrendingTab.now, null),
      ]);
    },
  );

  testWidgets('TrendingScreen renders trending tabs and numbered charts', (
    tester,
  ) async {
    final mockTrending = [
      const VideoItem(
        id: 'tv_1',
        title: 'Hit Thịnh Hành Số 1',
        author: 'Ca Sĩ Top',
        duration: '04:10',
        thumbnailUrl: 'https://thumb.jpg',
        viewCount: '5M lượt xem',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trendingProvider.overrideWith(
            (ref) => MockTrendingNotifier(
              TrendingState(
                pages: {TrendingTab.now: PagedResult(items: mockTrending)},
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: TrendingScreen())),
      ),
    );

    expect(find.text('Thịnh hành'), findsWidgets);
    expect(find.text('Âm nhạc (Charts)'), findsOneWidget);
    expect(find.text('Hit Thịnh Hành Số 1'), findsOneWidget);
  });
}

class MockTrendingNotifier extends StateNotifier<TrendingState>
    implements TrendingNotifier {
  MockTrendingNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
