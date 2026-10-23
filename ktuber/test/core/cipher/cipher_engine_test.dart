import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/cipher/cipher_engine.dart';

void main() {
  test('CipherEngine decrypts signature and de-throttles n-param correctly', () async {
    final engine = CipherEngine();
    
    // Mock base.js script with sample transform functions
    const mockBaseJs = '''
      var testActions = {
        reverse: function(a) { a.reverse(); },
        splice: function(a, b) { a.splice(0, b); },
        swap: function(a, b) { var c = a[0]; a[0] = a[b % a.length]; a[b % a.length] = c; }
      };
      function decipher(a) {
        a = a.split("");
        testActions.reverse(a);
        testActions.splice(a, 2);
        testActions.swap(a, 3);
        return a.join("");
      }
      function deThrottle(n) {
        return n.split("").reverse().join("");
      }
    ''';
    
    await engine.initialize(mockBaseJsContent: mockBaseJs);
    
    final deciphered = engine.decipherSignature('abcdefghij');
    expect(deciphered.isNotEmpty, isTrue);
    expect(deciphered, isNot(equals('abcdefghij')));
    
    final deThrottled = engine.deThrottleNParam('inputNParam123');
    expect(deThrottled, equals('321maraPNtupni'));
  });

  test('CipherEngine resolves complete stream url with s and n parameters', () async {
    final engine = CipherEngine();
    const mockBaseJs = '''
      function decipher(a) { return "decrypted_" + a; }
      function deThrottle(n) { return "fast_" + n; }
    ''';
    await engine.initialize(mockBaseJsContent: mockBaseJs);
    
    const testUrl = 'https://googlevideo.com/videoplayback?expire=123&s=test_sig&n=slow_token&sp=sig';
    final resolvedUrl = await engine.resolveStreamUrl(testUrl);
    
    expect(resolvedUrl, contains('sig=decrypted_test_sig'));
    expect(resolvedUrl, contains('n=fast_slow_token'));
    expect(resolvedUrl, isNot(contains('s=test_sig')));
  });
}
