import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/storage/sapisid_hasher.dart';

void main() {
  test('SapisidHasher generates valid SHA1 SAPISIDHASH authorization header', () {
    const sapisid = 'test_sapisid_secret_123';
    const origin = 'https://m.youtube.com';
    const fixedTimestamp = 1729670000;

    final header = SapisidHasher.generateHeader(
      sapisid: sapisid,
      origin: origin,
      timestampSeconds: fixedTimestamp,
    );

    expect(header.startsWith('SAPISIDHASH 1729670000_'), isTrue);
    expect(header.length, equals('SAPISIDHASH 1729670000_'.length + 40));
  });
}
