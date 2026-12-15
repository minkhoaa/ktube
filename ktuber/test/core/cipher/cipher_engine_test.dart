import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/cipher/cipher_engine.dart';

void main() {
  test('CipherEngine leaves URLs untouched when unconfigured (no mock corruption)', () async {
    final engine = CipherEngine();
    expect(engine.isReady, isFalse);

    const directUrl =
        'https://rr2---sn.googlevideo.com/videoplayback?expire=1900000000&n=abc123&itag=251';
    expect(await engine.resolveStreamUrl(directUrl), equals(directUrl));
    expect(engine.decipherSignature('raw_sig'), equals('raw_sig'));
    expect(engine.deThrottleNParam('abc123'), equals('abc123'));
  });

  test('CipherEngine transforms signature and n-param via injected pure-Dart transforms', () async {
    final engine = CipherEngine();
    await engine.initialize(
      signatureDecipherer: (s) => s.split('').reversed.join(),
      nParamSolver: (n) => '${n}_solved',
    );
    expect(engine.isReady, isTrue);

    expect(engine.decipherSignature('abcd'), equals('dcba'));
    expect(engine.deThrottleNParam('token1'), equals('token1_solved'));

    const cipheredUrl =
        'https://googlevideo.com/videoplayback?expire=123&s=abcd&sp=sig&n=token1';
    final resolved = await engine.resolveStreamUrl(cipheredUrl);
    expect(resolved, contains('sig=dcba'));
    expect(resolved, contains('n=token1_solved'));
    expect(resolved, isNot(contains('s=abcd')));
    expect(resolved, isNot(contains('sp=sig')));

    engine.dispose();
    expect(engine.isReady, isFalse);
  });

  test('CipherEngine unpacks encoded signatureCipher query strings', () async {
    final engine = CipherEngine(
      signatureDecipherer: (s) => 'dec_$s',
    );
    const signatureCipher =
        's=xyz987&sp=sig&url=https%3A%2F%2Fgooglevideo.com%2Fvideoplayback%3Fitag%3D140';
    final resolved = await engine.resolveStreamUrl(signatureCipher);
    expect(resolved, startsWith('https://googlevideo.com/videoplayback?'));
    expect(resolved, contains('itag=140'));
    expect(resolved, contains('sig=dec_xyz987'));
  });
}
