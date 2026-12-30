import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/player/android_media3_backend.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/playback_queue.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

import 'queue_fixture.dart' show clip;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PipController Tests', () {
    const channel = MethodChannel('com.ktuber/system_player');
    final log = <MethodCall>[];

    setUp(() {
      log.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (methodCall) async {
        log.add(methodCall);
        if (methodCall.method == 'isPipSupported') {
          return true;
        } else if (methodCall.method == 'enterPictureInPicture') {
          return true;
        } else if (methodCall.method == 'setAutoPipEnabled') {
          return true;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('metered cache refreshes after 15 seconds without blocking reads', () async {
      var now = DateTime(2026);
      var requests = 0;
      final refreshStarted = Completer<void>();
      final refreshed = Completer<bool>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'isMeteredNetwork');
        if (++requests == 1) return true;
        refreshStarted.complete();
        return refreshed.future;
      });
      final pip = PipController(clock: () => now);
      addTearDown(pip.dispose);
      expect(await pip.isMeteredNetwork(), isTrue);
      now = now.add(const Duration(seconds: 14));
      expect(pip.cachedMeteredNetwork, isTrue);
      expect(requests, 1);

      now = now.add(const Duration(seconds: 1));
      expect(pip.cachedMeteredNetwork, isTrue);
      expect(pip.cachedMeteredNetwork, isTrue);
      await refreshStarted.future;
      expect(requests, 2);
      refreshed.complete(false);
      await Future<void>.delayed(Duration.zero);
      expect(pip.cachedMeteredNetwork, isFalse);
      expect(requests, 2);
    });

    test('PiP actions advertise availability and dispatch only in PiP', () async {
      final pip = PipController();
      addTearDown(pip.dispose);
      final actions = <String>[];
      pip.onAction = actions.add;
      await pip.setAutoPipEnabled(
        enabled: false,
        actions: (previous: true, playing: true, next: false),
      );
      expect(log.last.arguments, {
        'enabled': false, 'previous': true, 'playing': true, 'next': false,
      });
      Future<void> send(MethodCall call) async {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name, const StandardMethodCodec().encodeMethodCall(call), (_) {},
            );
      }
      await send(const MethodCall('onPipAction', 'next'));
      await send(const MethodCall('onPipModeChanged', true));
      for (final action in ['previous', 'toggle', 'next']) {
        await send(MethodCall('onPipAction', action));
      }
      expect(actions, ['previous', 'toggle', 'next']);
    });

    test('PipController checks support and invokes enterPictureInPicture', () async {
      final pip = PipController();
      final isSupported = await pip.isPipSupported();
      expect(isSupported, isTrue);

      final entered = await pip.enterPipMode(
        aspectRatioWidth: 16,
        aspectRatioHeight: 9,
      );
      expect(entered, isTrue);
      expect(log.length, 2);
      expect(log[0].method, 'isPipSupported');
      expect(log[1].method, 'enterPictureInPicture');
      expect((log[1].arguments as Map)['width'], 16);
      expect((log[1].arguments as Map)['height'], 9);
    });

    test('PipController clamps extreme aspect ratios into Android PiP bounds', () async {
      final pip = PipController();
      await pip.enterPipMode(aspectRatioWidth: 500, aspectRatioHeight: 100);
      expect((log.last.arguments as Map)['width'], 239);
      expect((log.last.arguments as Map)['height'], 100);

      await pip.enterPipMode(aspectRatioWidth: 100, aspectRatioHeight: 1000);
      expect((log.last.arguments as Map)['width'], 42);
      expect((log.last.arguments as Map)['height'], 100);

      final autoPipOk = await pip.setAutoPipEnabled(
        enabled: true,
        aspectRatioWidth: 500,
        aspectRatioHeight: 100,
      );
      expect(autoPipOk, isTrue);
      expect(log.last.method, 'setAutoPipEnabled');
      expect((log.last.arguments as Map)['enabled'], isTrue);
      expect((log.last.arguments as Map)['width'], 239);
      expect((log.last.arguments as Map)['height'], 100);

      await pip.enterPipMode(aspectRatioWidth: 0, aspectRatioHeight: 1080);
      expect((log.last.arguments as Map)['width'], 16);
      expect((log.last.arguments as Map)['height'], 9);

      await pip.enterPipMode(aspectRatioWidth: 1920, aspectRatioHeight: 0);
      expect((log.last.arguments as Map)['width'], 16);
      expect((log.last.arguments as Map)['height'], 9);

      await pip.setAutoPipEnabled(enabled: true, width: 1080, height: 1920);
      expect((log.last.arguments as Map)['enabled'], isTrue);
      expect((log.last.arguments as Map)['width'], 1080);
      expect((log.last.arguments as Map)['height'], 1920);
    });

    test('Disposing a superseded PipController does not wipe out the active handler', () async {
      final first = PipController();
      final active = PipController();
      addTearDown(active.dispose);

      first.dispose();

      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.ktuber/system_player',
        codec.encodeMethodCall(
          const MethodCall('onPipModeChanged', {'isInPip': true}),
        ),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);

      expect(active.isInPipMode, isTrue);
    });

    test('PipController listens to native onPipModeChanged and updates pipModeStream & isInPipModeProvider', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final pip = container.read(pipControllerProvider);
      expect(pip.isInPipMode, isFalse);
      expect(container.read(isInPipModeProvider), isFalse);

      final emitted = <bool>[];
      final sub = pip.pipModeStream.listen(emitted.add);
      addTearDown(sub.cancel);

      const codec = StandardMethodCodec();
      Future<void> sendNativePipChange(bool isInPip) async {
        final encoded = codec.encodeMethodCall(
          MethodCall('onPipModeChanged', {'isInPip': isInPip}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          'com.ktuber/system_player',
          encoded,
          (_) {},
        );
        await Future<void>.delayed(Duration.zero);
      }

      await sendNativePipChange(true);
      expect(pip.isInPipMode, isTrue);
      expect(container.read(isInPipModeProvider), isTrue);

      await sendNativePipChange(true);
      expect(emitted, [true]);

      await sendNativePipChange(false);
      expect(pip.isInPipMode, isFalse);
      expect(container.read(isInPipModeProvider), isFalse);
      expect(emitted, [true, false]);
    });
  });

  testWidgets('MediaSession next advances main playback while in PiP', (tester) async {
    const methods = MethodChannel(AndroidMedia3Backend.methodChannelName);
    const events = MethodChannel(AndroidMedia3Backend.eventChannelName);
    const system = MethodChannel('com.ktuber/system_player');
    const codec = StandardMethodCodec();
    final messenger = tester.binding.defaultBinaryMessenger;
    final plays = <Map>[];
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(system, (call) async => call.method == 'enterPictureInPicture');
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'initialize') return {'textureId': 8};
      if (call.method == 'playVideo') {
        final args = call.arguments as Map;
        plays.add(args);
        return {'videoId': args['videoId'], 'playGeneration': plays.length};
      }
      return true;
    });
    addTearDown(() {
      for (final channel in [events, system, methods]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final player = container.read(playerProvider.notifier);
    final pip = container.read(pipControllerProvider);
    await player.playQueue([
      QueueEntry(video: clip('one'), localPath: '/one.mp4'),
      QueueEntry(video: clip('two'), localPath: '/two.mp4'),
    ], source: QueueSourceType.playlist);
    expect(await pip.enterPipMode(), isTrue);
    await messenger.handlePlatformMessage(
      system.name,
      codec.encodeMethodCall(const MethodCall('onPipModeChanged', {'isInPip': true})),
      (_) {},
    );
    await tester.pump();
    expect(container.read(isInPipModeProvider), isTrue);
    expect(container.read(playerProvider).currentVideo?.id, 'one');

    await messenger.handlePlatformMessage(
      events.name,
      codec.encodeSuccessEnvelope({
        'slot': 'main',
        'type': 'mediaAction',
        'action': 'next',
        'videoId': 'one',
        'playGeneration': 1,
      }),
      (_) {},
    );
    await tester.pump();
    expect(plays.map((args) => args['videoId']), ['one', 'two']);
    expect(plays.last, containsPair('slot', 'main'));
    expect(plays.last, containsPair('title', 'Clip two'));
    expect(container.read(isInPipModeProvider), isTrue);
  });
}
