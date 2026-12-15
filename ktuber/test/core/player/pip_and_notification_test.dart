import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/media_notification_service.dart';
import 'package:ktuber/core/player/player_state.dart';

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

      // Single-zero dimensions must fall back cleanly to 16:9 instead of
      // forming 16:1080 (clamped to 42:100) or 1920:9 (clamped to 239:100).
      await pip.enterPipMode(aspectRatioWidth: 0, aspectRatioHeight: 1080);
      expect((log.last.arguments as Map)['width'], 16);
      expect((log.last.arguments as Map)['height'], 9);

      await pip.enterPipMode(aspectRatioWidth: 1920, aspectRatioHeight: 0);
      expect((log.last.arguments as Map)['width'], 16);
      expect((log.last.arguments as Map)['height'], 9);

      // Direct width/height parameters on setAutoPipEnabled also work.
      await pip.setAutoPipEnabled(enabled: true, width: 1080, height: 1920);
      expect((log.last.arguments as Map)['enabled'], isTrue);
      expect((log.last.arguments as Map)['width'], 1080);
      expect((log.last.arguments as Map)['height'], 1920);
    });

    test('Disposing a superseded PipController does not wipe out the active handler', () async {
      final first = PipController();
      final active = PipController();
      addTearDown(active.dispose);

      // Disposing the older instance must NOT clear active's channel handler.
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

      // Duplicate true does not re-emit
      await sendNativePipChange(true);
      expect(emitted, [true]);

      await sendNativePipChange(false);
      expect(pip.isInPipMode, isFalse);
      expect(container.read(isInPipModeProvider), isFalse);
      expect(emitted, [true, false]);
    });
  });

  group('MediaNotificationService Tests', () {
    test('MediaNotificationService formats track info, syncs state, and stops cleanly', () {
      final service = MediaNotificationService();
      expect(service.isActive, isFalse);

      service.updateMetadata(
        title: 'Song Title',
        author: 'Artist Name',
        thumbnailUrl: 'https://thumb.jpg',
        duration: const Duration(minutes: 3, seconds: 45),
      );
      expect(service.isActive, isTrue);
      expect(service.currentTitle, 'Song Title');
      expect(service.currentAuthor, 'Artist Name');

      service.updatePlaybackState(
        isPlaying: true,
        position: const Duration(seconds: 30),
      );
      expect(service.isPlaying, isTrue);
      expect(service.currentPosition.inSeconds, 30);

      service.syncFromPlayerState(
        const KtuberPlayerState(
          status: PlaybackStatus.playing,
          currentVideo: VideoItem(
            id: 'v1',
            title: 'Synced Video',
            author: 'Synced Channel',
            duration: '2:00',
            thumbnailUrl: 'https://thumb2.jpg',
          ),
          position: Duration(seconds: 45),
          duration: Duration(minutes: 2),
        ),
      );
      expect(service.currentTitle, 'Synced Video');
      expect(service.currentAuthor, 'Synced Channel');
      expect(service.currentPosition, const Duration(seconds: 45));

      service.syncFromPlayerState(
        const KtuberPlayerState(status: PlaybackStatus.idle),
      );
      expect(service.isActive, isFalse);
      expect(service.isPlaying, isFalse);
      expect(service.currentTitle, isNull);
    });
  });
}
