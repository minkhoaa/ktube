import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class PipController {
  static const MethodChannel _channel = MethodChannel('com.ktuber/system_player');

  Future<bool> isPipSupported() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('isPipSupported');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> enterPipMode({
    int aspectRatioWidth = 16,
    int aspectRatioHeight = 9,
  }) async {
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'enterPictureInPicture',
        {
          'width': aspectRatioWidth,
          'height': aspectRatioHeight,
        },
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }
}

final pipControllerProvider = Provider<PipController>((ref) {
  return PipController();
});
