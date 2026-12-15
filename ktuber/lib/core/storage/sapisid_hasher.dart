import 'dart:convert';
import 'package:crypto/crypto.dart';

class SapisidHasher {
  static String generateHeader({
    required String sapisid,
    String origin = 'https://www.youtube.com',
    int? timestampSeconds,
  }) {
    final ts =
        timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final input = '$ts $sapisid $origin';
    final digest = sha1.convert(utf8.encode(input));
    return 'SAPISIDHASH ${ts}_$digest';
  }
}
