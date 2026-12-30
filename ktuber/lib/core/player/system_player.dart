import 'package:flutter/services.dart';

const _channel = MethodChannel('com.ktuber/system_player');

Future<T?> systemPlayer<T>(String method, [Object? arguments]) async {
  try {
    return await _channel.invokeMethod<T>(method, arguments);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

Future<T?> invokeSystemPlayerOrThrow<T>(
  String method, [
  Object? arguments,
]) async {
  try {
    return await _channel.invokeMethod<T>(method, arguments);
  } on MissingPluginException {
    return null;
  }
}

Future<bool> shareText(String text, {String? subject}) async {
  final shared = await systemPlayer<bool>('shareText', {
    'text': text,
    'subject': subject,
  });
  if (shared == true) return true;
  await Clipboard.setData(ClipboardData(text: text));
  return false;
}
