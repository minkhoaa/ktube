import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

class _Player extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _Player() : super(const KtuberPlayerState(status: PlaybackStatus.idle));

  final warmed = <String>[];
  final played = <String>[];

  @override
  Future<void> prefetchPointerDown(
    String videoId, {
    bool isShort = false,
  }) async {
    warmed.add(videoId);
  }

  @override
  Future<void> playVideo(
    VideoItem video, {
    String? localUri,
    int? startPositionMs,
  }) async {
    played.add(video.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

VideoItem _video(String id) => VideoItem(
  id: id,
  title: 'Video $id',
  author: 'Kênh $id',
  duration: '01:00',
  thumbnailUrl: '',
);

void main() {
  late ProviderContainer scope;
  late HistoryNotifier history;
  late _Player player;

  setUp(() {
    player = _Player();
    scope = ProviderContainer(
      overrides: [playerProvider.overrideWith((_) => player)],
    );
    history = scope.read(historyProvider.notifier)..recordHistory(_video('A'));
  });
  tearDown(() => scope.dispose());

  Future<void> mount(WidgetTester t, Widget page) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(home: page),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> insertWhilePressed(WidgetTester t, Finder target) async {
    final press = await t.startGesture(t.getCenter(target));
    history.recordHistory(_video('B'));
    await t.pump();
    await press.up();
    await t.pumpAndSettle();
  }

  testWidgets('clear history requires explicit confirmation', (t) async {
    await mount(t, const HistoryScreen());
    for (final confirm in [false, true]) {
      await t.tap(find.byTooltip('Xóa toàn bộ lịch sử'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(scope.read(historyProvider).items, hasLength(1));
      await t.tap(find.text(confirm ? 'Xóa' : 'Hủy'));
      await t.pumpAndSettle();
      expect(scope.read(historyProvider).items.isEmpty, confirm);
    }
  });

  testWidgets('history delete never transfers to an inserted row', (t) async {
    await mount(t, const HistoryScreen());
    await insertWhilePressed(t, find.byTooltip('Xóa khỏi lịch sử'));
    expect(scope.read(historyProvider).items.map((e) => e.video.id), [
      'B',
      'A',
    ]);
    await t.tap(find.byTooltip('Xóa khỏi lịch sử').last);
    await t.pumpAndSettle();
    expect(scope.read(historyProvider).items.single.video.id, 'B');
  });

  for (final page in const [HistoryScreen(), LibraryScreen()]) {
    testWidgets(
      '${page.runtimeType}: tap cannot start a different video after reorder',
      (t) async {
        await mount(t, page);
        await insertWhilePressed(t, find.text('Video A'));
        expect(player.warmed, ['A']);
        expect(player.played, isEmpty);
        expect(scope.read(playerExpandedProvider), isFalse);
        await t.tap(find.text('Video A'));
        await t.pumpAndSettle();
        expect(player.played, ['A']);
        expect(scope.read(playerExpandedProvider), isTrue);
      },
    );
  }

  testWidgets(
    'history matches pasted title or channel without surrounding whitespace',
    (t) async {
      await mount(t, const HistoryScreen());
      for (final query in [' video a ', ' KÊNH A  ']) {
        await t.enterText(find.byType(TextField), query);
        await t.pumpAndSettle();
        expect(find.text('Video A'), findsOneWidget);
      }
    },
  );

  testWidgets('no history matches does not claim watch history was erased', (
    t,
  ) async {
    await mount(t, const HistoryScreen());
    await t.enterText(find.byType(TextField), 'Missing');
    await t.pumpAndSettle();
    expect(find.text('Không có video nào trong lịch sử'), findsNothing);
    expect(find.text('Không tìm thấy video phù hợp'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await t.pumpAndSettle();
    expect(find.text('Video A'), findsOneWidget);
  });
}
