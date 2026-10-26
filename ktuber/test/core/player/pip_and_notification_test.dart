import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/media_notification_service.dart';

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

      final entered = await pip.enterPipMode(aspectRatioWidth: 16, aspectRatioHeight: 9);
      expect(entered, isTrue);
      expect(log.length, 2);
      expect(log[0].method, 'isPipSupported');
      expect(log[1].method, 'enterPictureInPicture');
      expect(log[1].arguments['width'], 16);
      expect(log[1].arguments['height'], 9);
    });
  });

  group('MediaNotificationService Tests', () {
    test('MediaNotificationService formats track info and updates state', () {
      final service = MediaNotificationService();
      expect(service.isActive, isFalse);

      service.updateMetadata(
        title: 'Song Title',
        author: 'Artist Name',
        thumbnailUrl: 'https://thumb.jpg',
        duration: const Duration(minutes: 3, seconds: 45),
      );
      expect(service.currentTitle, 'Song Title');
      expect(service.currentAuthor, 'Artist Name');

      service.updatePlaybackState(isPlaying: true, position: const Duration(seconds: 30));
      expect(service.isPlaying, isTrue);
      expect(service.currentPosition.inSeconds, 30);
    });
  });
}
