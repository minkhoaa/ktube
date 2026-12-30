import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/cipher/base_js_cache.dart';

void main() {
  group('BaseJsCacheKey.fromUrl (W3.6 resource/version scoping)', () {
    test('derives resource identity and version from player URLs', () {
      final key = BaseJsCacheKey.fromUrl(
        'https://www.youtube.com/s/player/abc12345/player_ias.vflset/en_US/base.js',
      );
      expect(key.resourceId, 'www.youtube.com/base.js');
      expect(key.version, 'abc12345');
    });

    test('falls back to the v query parameter when there is no /player/ path', () {
      final key = BaseJsCacheKey.fromUrl(
        'https://static.example.com/js/base.js?v=2026.04',
      );
      expect(key.resourceId, 'static.example.com/base.js');
      expect(key.version, '2026.04');
    });

    test('explicit resourceId and version override URL-derived values', () {
      final key = BaseJsCacheKey.fromUrl(
        'https://www.youtube.com/s/player/abc12345/base.js',
        resourceId: 'custom-resource',
        version: 'v9',
      );
      expect(key.resourceId, 'custom-resource');
      expect(key.version, 'v9');
    });

    test('distinct resources and versions do not collide', () {
      final a = BaseJsCacheKey.fromUrl(
        'https://cdn-a.example.com/s/player/1/base.js',
      );
      final b = BaseJsCacheKey.fromUrl(
        'https://cdn-b.example.com/s/player/1/base.js',
      );
      final c = BaseJsCacheKey.fromUrl(
        'https://cdn-a.example.com/s/player/2/base.js',
      );
      final aAgain = BaseJsCacheKey.fromUrl(
        'https://cdn-a.example.com/s/player/1/base.js?ignored=true',
      );

      expect(a, isNot(equals(b)));
      expect(a, isNot(equals(c)));
      expect(a, equals(aAgain));
      expect(a.hashCode, aAgain.hashCode);
      expect(a.toString(), contains('cdn-a.example.com/base.js@1'));
    });
  });

  group('BaseJsCache storage (W3.6)', () {
    test('scoped entries are stored and evicted by LRU order', () {
      final cache = BaseJsCache(maxEntries: 2);
      cache.setCachedJs(
        'js-v1',
        baseJsUrl: 'https://cdn.example.com/s/player/v1/base.js',
      );
      cache.setCachedJs(
        'js-v2',
        baseJsUrl: 'https://cdn.example.com/s/player/v2/base.js',
      );
      expect(cache.length, 2);

      expect(
        cache.getCached(
          resourceId: 'cdn.example.com/base.js',
          version: 'v1',
        ),
        'js-v1',
      );
      cache.setCachedJs(
        'js-v3',
        baseJsUrl: 'https://cdn.example.com/s/player/v3/base.js',
      );
      expect(cache.length, 2);
      expect(
        cache.getCached(
          resourceId: 'cdn.example.com/base.js',
          version: 'v2',
        ),
        isNull,
      );
      expect(
        cache.getCached(
          resourceId: 'cdn.example.com/base.js',
          version: 'v1',
        ),
        'js-v1',
      );
      expect(
        cache.getCached(
          resourceId: 'cdn.example.com/base.js',
          version: 'v3',
        ),
        'js-v3',
      );
    });

    test('different resource identities do not share an entry', () {
      final cache = BaseJsCache();
      cache.setCachedJs(
        'from-a',
        baseJsUrl: 'https://cdn-a.example.com/s/player/same/base.js',
      );
      cache.setCachedJs(
        'from-b',
        baseJsUrl: 'https://cdn-b.example.com/s/player/same/base.js',
      );
      expect(
        cache.getCached(
          resourceId: 'cdn-a.example.com/base.js',
          version: 'same',
        ),
        'from-a',
      );
      expect(
        cache.getCached(
          resourceId: 'cdn-b.example.com/base.js',
          version: 'same',
        ),
        'from-b',
      );
    });

    test('entries expire against the injected clock TTL', () {
      var now = DateTime.utc(2026, 1, 1);
      final cache = BaseJsCache(
        cacheTtl: const Duration(minutes: 5),
        clock: () => now,
      );
      cache.setCachedJs('payload', resourceId: 'resource', version: 'v1');
      expect(cache.getCached(resourceId: 'resource', version: 'v1'), 'payload');
      expect(cache.cachedJs, 'payload');
      expect(cache.isExpired, isFalse);

      now = now.add(const Duration(minutes: 4));
      expect(cache.getCached(resourceId: 'resource', version: 'v1'), 'payload');

      now = now.add(const Duration(minutes: 2));
      expect(cache.getCached(resourceId: 'resource', version: 'v1'), isNull);
      expect(cache.length, 0);
      expect(cache.cachedJs, isNull);
      expect(cache.isExpired, isTrue);
      expect(
        cache.isEntryExpired(resourceId: 'resource', version: 'v1'),
        isTrue,
      );
    });

    test('setCachedJs uses explicit resource/version without a URL and clear resets', () {
      final cache = BaseJsCache();
      cache.setCachedJs('payload', resourceId: 'r1', version: 'v1');
      expect(cache.getCached(resourceId: 'r1', version: 'v1'), 'payload');
      expect(cache.cachedJs, 'payload');

      cache.setCachedJs('default-payload');
      expect(
        cache.getCached(resourceId: 'default', version: 'default'),
        'default-payload',
      );
      expect(cache.length, 2);

      cache.clear();
      expect(cache.length, 0);
      expect(cache.cachedJs, isNull);
    });
  });

  group('BaseJsCache.fetchBaseJs (W3.6)', () {
    test('caches successful fetches per URL version and reuses the response', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.headers['User-Agent'], contains('Mozilla/5.0'));
        return http.Response('player-js-$requests', 200);
      });
      final cache = BaseJsCache();
      const url = 'https://cdn.example.com/s/player/v1/base.js';

      expect(await cache.fetchBaseJs(url, client: client), 'player-js-1');
      expect(await cache.fetchBaseJs(url, client: client), 'player-js-1');
      expect(requests, 1);

      expect(
        await cache.fetchBaseJs(
          'https://cdn.example.com/s/player/v2/base.js',
          client: client,
        ),
        'player-js-2',
      );
      expect(requests, 2);
      expect(cache.length, 2);
    });

    test('HTTP failures throw and are not cached', () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response('nope', 404);
      });
      final cache = BaseJsCache();
      const url = 'https://cdn.example.com/s/player/v1/base.js';

      await expectLater(
        cache.fetchBaseJs(url, client: client),
        throwsA(isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('HTTP 404'),
        )),
      );
      expect(cache.length, 0);
      expect(cache.cachedJs, isNull);

      await expectLater(
        cache.fetchBaseJs(url, client: client),
        throwsA(isA<Exception>()),
      );
      expect(requests, 2);
    });
  });
}
