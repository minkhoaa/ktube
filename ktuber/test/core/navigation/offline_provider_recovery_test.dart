import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/navigation/offline_provider.dart';

const control = MethodChannel('ktuber/connectivity_control');
const events = EventChannel('ktuber/connectivity');

class _Network {
  int? handle = 1;
  int revision = 0;
  bool validated = true;
  bool monitoring = true;
  final calls = <String>[];
  final probes = <http.Request>[];
  late MockStreamHandlerEventSink sink;
  late ProviderContainer scope;

  Map<String, Object?> snapshot() => {
    'revision': ++revision,
    'networkHandle': handle,
    'hasDefaultNetwork': handle != null,
    'hasInternetCapability': handle != null,
    'validated': validated && handle != null,
    'captivePortal': false,
    'monitoringActive': monitoring,
    'observedAtMs': revision * 50,
  };

  bool get offline => scope.read(offlineProvider);
  RecoveryEvent? get event => scope.read(networkRecoveryProvider);

  Future<void> start(WidgetTester t, {int status = 200}) async {
    final messenger = t.binding.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(control, null);
      messenger.setMockStreamHandler(events, null);
    });
    messenger.setMockMethodCallHandler(control, (call) async {
      calls.add(call.method);
      return snapshot();
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, stream) {
          sink = stream;
        },
      ),
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    scope = ProviderContainer(
      overrides: [
        reachabilityClientProvider.overrideWithValue(
          () => MockClient((request) async {
            probes.add(request);
            return http.Response(
              status == 200 ? '<html>Login</html>' : '',
              status,
            );
          }),
        ),
      ],
    );
    addTearDown(scope.dispose);
    scope.read(offlineProvider);
    await t.pump();
  }

  Future<void> publish(WidgetTester t) async {
    sink.success(snapshot());
    await t.pump();
  }
}

void main() {
  testWidgets(
    'missing plugin does not activate the EventChannel or assert offline',
    (t) async {
      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      scope.read(offlineProvider);
      await t.pump(const Duration(minutes: 1));
      expect(
        scope.read(connectivityControllerProvider),
        ConnectivityStatus.unknown,
      );
      expect(scope.read(offlineProvider), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('resumed refresh heals missed positive callback immediately', (
    t,
  ) async {
    final n = _Network()..handle = null;
    await n.start(t);
    expect(n.offline, isFalse);
    await t.pump(const Duration(milliseconds: 750));
    expect(n.offline, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    n.handle = 2;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(n.calls, ['getSnapshot', 'refresh']);
    expect(n.offline, isFalse);
    expect(n.event?.recoveryRevision, 1);
    await n.publish(t);
    await t.pump(Duration.zero);
    expect(n.event?.recoveryRevision, 1);
  });

  testWidgets(
    'replacement and same-network validation recover exactly once; old posts ignored',
    (t) async {
      final n = _Network();
      await n.start(t);
      final old = n.snapshot()..['validated'] = false;
      n.handle = 2;
      await n.publish(t);
      expect(n.event?.reason, RecoveryReason.replacement);
      n.sink.success(old);
      await t.pump(const Duration(seconds: 1));
      expect(n.offline, isFalse);
      n.validated = false;
      await n.publish(t);
      await t.pump(const Duration(milliseconds: 749));
      expect(n.offline, isFalse);
      n.validated = true;
      await n.publish(t);
      await n.publish(t);
      await t.pump(const Duration(seconds: 1));
      expect(n.event?.recoveryRevision, 2);
      expect(n.offline, isFalse);
    },
  );

  testWidgets('unvalidated 204 is evidence without cookies or redirects', (
    t,
  ) async {
    final n = _Network()..validated = false;
    await n.start(t, status: 204);
    await t.pump(const Duration(seconds: 1));
    final request = n.probes.single;
    expect(request.url.toString(), 'https://www.youtube.com/generate_204');
    expect(request.followRedirects, isFalse);
    expect(request.headers.keys, isNot(contains('authorization')));
    expect(request.headers.keys, isNot(contains('cookie')));
    expect(n.event?.reason, RecoveryReason.reachable);
    expect(n.offline, isFalse);
    await n.publish(t);
    expect(n.probes, hasLength(1));
    expect(n.event?.recoveryRevision, 1);
  });

  for (final status in [200, 302]) {
    testWidgets(
      'captive portal $status rejected with bounded foreground backoff',
      (t) async {
        final n = _Network()..validated = false;
        await n.start(t, status: status);
        for (final seconds in [1, 2, 6, 20, 60]) {
          await t.pump(Duration(seconds: seconds));
          expect(n.offline, isTrue);
        }
        await n.publish(t);
        expect(n.probes, hasLength(4));
        expect(n.event, isNull);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        n.handle = 2;
        await n.publish(t);
        await t.pump(const Duration(seconds: 60));
        expect(n.probes, hasLength(4));
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();
        expect(n.probes, hasLength(5));
        n.validated = true;
        await n.publish(t);
        await t.pump(Duration.zero);
      },
    );
  }

  testWidgets(
    'successful fresh HTTP only heals its own default and only once',
    (t) async {
      final n = _Network()..validated = false;
      await n.start(t);
      final response = Completer<http.Response>();
      final client = InnertubeClient(
        networkEvidence: n.scope
            .read(connectivityControllerProvider.notifier)
            .captureNetworkSuccess,
        httpClient: MockClient((request) async {
          if (!response.isCompleted) return response.future;
          return http.Response(
            '{"contents":{}}',
            200,
            headers: request.body.contains('cached') ? {'age': '120'} : {},
          );
        }),
      );
      addTearDown(client.dispose);
      final late = client.fetchWatchNext('previous');
      await t.pump();
      n.handle = 2;
      await n.publish(t);
      await t.pump(const Duration(seconds: 1));
      response.complete(http.Response('{"contents":{}}', 200));
      await late;
      await client.fetchWatchNext('cached');
      expect(n.offline, isTrue);
      await client.fetchWatchNext('fresh');
      expect(n.offline, isFalse);
      await client.fetchWatchNext('ordinary');
      await t.pump(Duration.zero);
      expect(n.event?.recoveryRevision, 1);
    },
  );

  testWidgets(
    'fresh network success reconciles a missed default network once',
    (t) async {
      final n = _Network()..handle = null;
      await n.start(t);
      await t.pump(const Duration(seconds: 1));
      expect(n.offline, isTrue);
      final client = InnertubeClient(
        networkEvidence: n.scope
            .read(connectivityControllerProvider.notifier)
            .captureNetworkSuccess,
        httpClient: MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(jsonEncode({'contents': {}})),
            200,
            headers: request.body.contains('cached') ? {'age': '1'} : {},
          ),
        ),
      );
      addTearDown(client.dispose);
      await client.fetchWatchNext('cached');
      expect(n.calls, ['getSnapshot']);
      await client.fetchWatchNext('stillMissing');
      await t.pump();
      expect(n.offline, isTrue);
      expect(n.event, isNull);
      await t.pump(const Duration(seconds: 2));
      n.handle = 42;
      await Future.wait([
        client.fetchWatchNext('first'),
        client.fetchWatchNext('second'),
      ]);
      await t.pump();
      await t.pump(Duration.zero);
      expect(n.calls, ['getSnapshot', 'refresh', 'refresh']);
      expect(n.offline, isFalse);
      expect(n.event?.recoveryRevision, 1);
      await client.fetchWatchNext('online');
      expect(n.calls, hasLength(3));
      expect(n.event?.recoveryRevision, 1);
    },
  );

  testWidgets('late refresh reply cannot undo a newer callback', (t) async {
    final n = _Network();
    await n.start(t);
    final reply = Completer<Map<String, Object?>>();
    final stale = n.snapshot()..['hasDefaultNetwork'] = false;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      control,
      (_) => reply.future,
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    n.handle = 9;
    await n.publish(t);
    reply.complete(stale);
    await t.pump(const Duration(seconds: 1));
    expect(n.offline, isFalse);
    expect(n.event?.reason, RecoveryReason.replacement);
    expect(n.event?.recoveryRevision, 1);
  });

  testWidgets('registration is retried without a permanent timer', (t) async {
    final n = _Network()..monitoring = false;
    await n.start(t);
    n.monitoring = true;
    await t.pump(const Duration(seconds: 2));
    expect(n.event?.reason, RecoveryReason.monitoring);
    await t.pump(const Duration(minutes: 1));
    expect(n.calls, ['getSnapshot', 'refresh']);
  });
}
