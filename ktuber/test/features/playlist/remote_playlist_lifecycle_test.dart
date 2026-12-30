import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/providers/playlist_provider.dart';

http.Response page(List<String> titles, [String? next]) => http.Response(
  jsonEncode({
    'onResponseReceivedActions': [
      for (final title in titles)
        {
          'playlistVideoRenderer': {
            'videoId': title,
            'title': {'simpleText': title},
          },
        },
      if (next != null)
        {
          'continuationItemRenderer': {
            'continuationEndpoint': {
              'continuationCommand': {'token': next},
            },
          },
        },
    ],
  }),
  200,
);

Future<void> mount(WidgetTester t, InnertubeClient client) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [innertubeClientProvider.overrideWithValue(client)],
      child: const MaterialApp(home: PlaylistScreen(playlistId: 'PL')),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  for (final timeout in [false, true]) {
    testWidgets(
      'remote error (timeout: $timeout) retries to real empty state',
      (t) async {
        var calls = 0;
        await mount(
          t,
          InnertubeClient(
            httpClient: MockClient((_) async {
              if (++calls > 1) return http.Response('{"contents":{}}', 200);
              if (timeout) throw TimeoutException('timeout');
              return http.Response('oops', 500);
            }),
          ),
        );
        await t.tap(find.text('Tải lại danh sách phát'));
        await t.pumpAndSettle();
        expect(find.text('Danh sách phát chưa có video.'), findsOneWidget);
        expect(calls, 2);
      },
    );
  }

  testWidgets(
    'failed footer preserves page one; repeated cursor stops and page two is searchable',
    (t) async {
      var calls = 0;
      await mount(
        t,
        InnertubeClient(
          httpClient: MockClient((r) async {
            if (jsonDecode(r.body)['continuation'] == null) {
              return page(['first'], 'next');
            }
            return ++calls == 1
                ? http.Response('offline', 500)
                : page(['second'], 'next');
          }),
        ),
      );
      await t.tap(find.text('Tải thêm'));
      await t.pumpAndSettle();
      expect(find.text('first'), findsOneWidget);
      await t.tap(find.text('Thử lại'));
      await t.pumpAndSettle();
      expect(find.text('Tải thêm'), findsNothing);
      expect(calls, 2);
      await t.tap(find.byTooltip('Tìm trong danh sách phát'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'second');
      await t.pump();
      expect(find.text('first'), findsNothing);
      expect(find.text('second'), findsNWidgets(2));
    },
  );

  testWidgets(
    'scroll dispatches one page and late result cannot replace new id',
    (t) async {
      final pending = Completer<http.Response>();
      var calls = 0;
      await mount(
        t,
        InnertubeClient(
          httpClient: MockClient((r) async {
            final body = jsonDecode(r.body);
            if (body['browseId'] == 'VLB') return page(['replacement']);
            if (body['continuation'] == null) {
              return page(List.generate(20, (i) => 'clip$i'), 'next');
            }
            calls++;
            return pending.future;
          }),
        ),
      );
      final scope = ProviderScope.containerOf(
        t.element(find.byType(PlaylistScreen)),
      );
      final actions = scope.read(playlistProvider('PL').notifier);
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, -2800));
      await t.pump();
      expect(calls, 1);
      await actions.loadMore();
      await actions.loadPlaylist('B');
      pending.complete(page(['stale']));
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(actions.state.playlist!.videos.single.id, 'replacement');
    },
  );
}
