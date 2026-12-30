import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/account_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/playback_history_reporter.dart';

http.Response loggedOut() => http.Response('''{
  "responseContext":{"mainAppWebResponseContext":{"loggedOut":true},"visitorData":"anonymous"},
  "contents":{"feedNudgeRenderer":{}}
}''', 200);

http.Response accepted() =>
    http.Response('{"responseContext":{"visitorData":"verified"}}', 200);

InnertubeClient create(
  Future<http.Response> Function(http.Request) send, {
  bool authenticated = true,
}) {
  final client = InnertubeClient(
    httpClient: MockClient(send),
    homeDiscoveryPolicy: HomeDiscoveryPolicy.personalizedWhenAuthenticated,
  );
  addTearDown(client.dispose);
  if (authenticated) {
    client.setAuthCredentials(cookie: 'SID=A', sapisid: 'a');
    client.setVisitorData('trusted');
  }
  return client;
}

void main() {
  test(
    'HTTP 200 loggedOut next retries with fresh headers; delayed sibling shares rotation',
    () async {
      final gate = Completer<void>();
      final cookies = <String?>[];
      final client = create((req) async {
        final cookie = req.headers['Cookie'];
        cookies.add(cookie);
        if (cookie == 'SID=A') {
          if (cookies.length == 2) await gate.future;
          return loggedOut();
        }
        return accepted();
      });
      var refreshes = 0;
      String? before;
      client.setSessionExpiredRefresher(() async {
        refreshes++;
        before = client.visitorData;
        client.setAuthCredentials(cookie: 'SID=B', sapisid: 'b');
        return true;
      });
      final first = client.fetchWatchNext('id');
      final second = client.getRelatedVideosPage('id', continuation: 'next');
      await first;
      gate.complete();
      await second;
      expect(before, 'trusted');
      expect(cookies, ['SID=A', 'SID=A', 'SID=B', 'SID=B']);
      expect(client.visitorData, 'verified');
      expect(refreshes, 1);
    },
  );

  for (final mode in [
    'failed',
    'rejected again',
    'region before',
    'region during',
  ]) {
    test(
      'logged out next: $mode never returns anonymous content or visitor',
      () async {
        var sends = 0;
        var refreshes = 0;
        late InnertubeClient client;
        client = create((_) async {
          sends++;
          if (mode == 'region before') client.setDefaultGl('JP');
          return loggedOut();
        });
        client.setSessionExpiredRefresher(() async {
          refreshes++;
          if (mode == 'region during') client.setDefaultGl('JP');
          return mode != 'failed';
        });
        await expectLater(
          client.fetchWatchNext('v'),
          throwsA(isA<SessionExpired>()),
        );
        expect(client.visitorData, isNot('anonymous'));
        expect(refreshes, mode == 'region before' ? 0 : 1);
        expect(sends, mode == 'rejected again' ? 2 : 1);
      },
    );
  }

  test(
    'logged-out mutations and explicit validation never replay or capture visitor',
    () async {
      var calls = 0;
      var refreshes = 0;
      final client = create((_) async {
        calls++;
        return loggedOut();
      });
      client.setSessionExpiredRefresher(() async {
        refreshes++;
        return true;
      });
      await expectLater(
        client.deleteRemotePlaylist('x'),
        throwsA(isA<SessionExpired>()),
      );
      await expectLater(
        client.fetchAccountMenu(cookie: 'SID=B', sapisid: 'b'),
        throwsA(isA<SessionExpired>()),
      );
      expect(client.visitorData, 'trusted');
      expect(calls, 2);
      expect(refreshes, 0);
    },
  );

  test(
    'tracking player 403 stays HTTP failure; loggedOut is auth rejection',
    () async {
      var blocked = true;
      var refreshes = 0;
      final client = create(
        (_) async => blocked ? http.Response('', 403) : loggedOut(),
      );
      client.setSessionExpiredRefresher(() async {
        refreshes++;
        return false;
      });
      await expectLater(
        client.fetchPlaybackTracking('id', cpn: 'cpn'),
        throwsA(isA<InnertubeHttpException>()),
      );
      expect(refreshes, 0);
      blocked = false;
      await expectLater(
        client.fetchPlaybackTracking('id', cpn: 'cpn'),
        throwsA(isA<SessionExpired>()),
      );
      expect(refreshes, 1);
      expect(client.visitorData, 'trusted');
    },
  );

  test(
    'production authenticated nudge is distinct from an empty feed and never searches',
    () async {
      final paths = <String>[];
      final client = create((req) async {
        paths.add(req.url.pathSegments.last);
        return http.Response('{"elsewhere":[{"feedNudgeRenderer":{}}]}', 200);
      });
      final home = await client.getHomeFeedPage();
      expect(home.items, isEmpty);
      expect(home.hasHistoryNudge, isTrue);
      expect(paths, ['browse']);
    },
  );

  test('region-aware discovery cursors cannot cross region or login', () async {
    final queries = <String>[];
    final client = create((req) async {
      if (req.url.path.endsWith('/browse')) return loggedOut();
      queries.add(jsonDecode(req.body)['query'] as String);
      return http.Response('{"contents":{}}', 200);
    }, authenticated: false)..setDefaultGl('JP');
    final home = await client.getHomeFeedPage();
    expect(queries, ['trending videos JP']);
    client.setDefaultGl('US');
    await expectLater(
      client.getHomeFeedPage(continuation: home.continuationToken),
      throwsFormatException,
    );
    final us = await client.getHomeFeedPage();
    client.setAuthCredentials(cookie: 'SID=B', sapisid: 'b');
    await expectLater(
      client.getHomeFeedPage(continuation: us.chips.first.token),
      throwsFormatException,
    );
    expect(queries, ['trending videos JP', 'trending videos US']);
  });

  test(
    'login during anonymous Home browse cancels synthetic discovery',
    () async {
      final gate = Completer<void>();
      var calls = 0;
      final client = create((_) async {
        calls++;
        await gate.future;
        return loggedOut();
      }, authenticated: false);
      final page = client.getHomeFeedPage();
      client.setAuthCredentials(cookie: 'SID=B', sapisid: 'b');
      gate.complete();
      await expectLater(page, throwsStateError);
      expect(calls, 1);
      expect(client.visitorData, isNull);
    },
  );

  group('history delivery', () {
    const playback = 'https://www.youtube.com/api/stats/playback';
    const watchtime = 'https://www.youtube.com/api/stats/watchtime';
    http.Response tracking() => http.Response(
      jsonEncode({
        'playbackTracking': {
          'videostatsPlaybackUrl': {'baseUrl': playback},
          'videostatsWatchtimeUrl': {'baseUrl': watchtime},
        },
      }),
      200,
    );

    test(
      'only approved HTTPS destinations see credentials, 204 succeeds and 500 fails',
      () async {
        final requests = <http.Request>[];
        final client = create((req) async {
          requests.add(req);
          return http.Response('', requests.length == 1 ? 204 : 500);
        });
        Future<void> start(String url) => client.reportPlaybackStart(
          playbackUrl: url,
          cpn: 'cpn',
          videoId: 'v',
        );
        for (final url in [
          'https://www.youtube.com.evil.test/',
          'http://www.youtube.com/',
          'https://www.youtube.com@evil.test/',
          'https://www.youtube.com:8443/',
        ]) {
          await expectLater(
            start(url),
            throwsA(isA<TrackingDeliveryFailure>()),
          );
        }
        expect(requests, isEmpty);
        await start(playback);
        expect(requests.single.headers['Cookie'], 'SID=A');
        expect(requests.single.followRedirects, isFalse);
        await expectLater(
          client.reportWatchtime(
            watchtimeUrl: watchtime,
            cpn: 'cpn',
            videoId: 'v',
            startSeconds: 0,
            endSeconds: 1,
          ),
          throwsA(
            isA<TrackingDeliveryFailure>().having(
              (e) => e.statusCode,
              'status',
              500,
            ),
          ),
        );
        expect(client.isAuthenticated, isTrue);
      },
    );

    test(
      'failed playback start retries once with same CPN and never releases watchtime',
      () async {
        final urls = <Uri>[];
        final client = create((req) async {
          if (req.method == 'POST') return tracking();
          urls.add(req.url);
          return http.Response('', 500);
        });
        final reporter = PlaybackHistoryReporter(
          client: client,
          isHistoryPaused: () => false,
        );
        reporter.onPlaybackStarted('v');
        await pumpEventQueue();
        reporter.onProgress('v', positionMs: 30000, durationMs: 90000);
        reporter.onPausedOrCompleted(
          'v',
          positionMs: 31000,
          durationMs: 90000,
          completed: true,
        );
        await pumpEventQueue();
        expect(urls, hasLength(2));
        expect(urls.toSet(), hasLength(1));
        expect(urls.first.path, endsWith('/playback'));
      },
    );

    test(
      'acknowledge dispatched position only and retry failed final without duplicates',
      () async {
        final gate = Completer<void>();
        final pings = <Map<String, String>>[];
        var status = 204;
        final client = create((req) async {
          if (req.method == 'POST') return tracking();
          if (req.url.path.endsWith('/watchtime')) {
            pings.add(req.url.queryParameters);
            if (pings.length == 1) await gate.future;
          }
          return http.Response('', status);
        });
        final reporter = PlaybackHistoryReporter(
          client: client,
          isHistoryPaused: () => false,
        );
        reporter.onPlaybackStarted('v');
        await pumpEventQueue();
        void tick(int s) =>
            reporter.onProgress('v', positionMs: s * 1000, durationMs: 90000);
        void finish() => reporter.onPausedOrCompleted(
          'v',
          positionMs: 60000,
          durationMs: 90000,
          completed: true,
        );
        tick(12);
        gate.complete();
        await pumpEventQueue();
        status = 500;
        tick(25);
        await pumpEventQueue();
        expect(pings.last['st'], '0.000');
        status = 204;
        tick(26);
        await pumpEventQueue();
        expect(pings.last['et'], '26.000');
        expect(pings.last['st'], '0.000');
        status = 500;
        finish();
        finish();
        await pumpEventQueue();
        expect(pings.where((p) => p.containsKey('final')), hasLength(2));
        status = 204;
        finish();
        finish();
        await pumpEventQueue();
        finish();
        await pumpEventQueue();
        expect(pings.where((p) => p.containsKey('final')), hasLength(3));
        expect(pings.last['st'], '26.000');
        expect(pings.map((p) => p['cpn']).toSet(), hasLength(1));
      },
    );

    test('account replacement cancels in-flight tracking retries', () async {
      final gate = Completer<void>();
      final calls = <String?>[];
      final client = create((req) async {
        if (req.method == 'POST') return tracking();
        calls.add(req.headers['Cookie']);
        await gate.future;
        return http.Response('', 500);
      });
      final reporter = PlaybackHistoryReporter(
        client: client,
        isHistoryPaused: () => false,
      );
      reporter.onPlaybackStarted('v');
      await pumpEventQueue();
      client.setAuthCredentials(cookie: 'SID=B', sapisid: 'b');
      gate.complete();
      await pumpEventQueue();
      expect(calls, ['SID=A']);
    });
  });
}
