import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/next_endpoint.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';

Map<String, dynamic> _set(Object? id) => {
  'autoplayVideo': {
    'watchEndpoint': {'videoId': id},
  },
};

Map<String, dynamic> _video(String id) => {
  'compactVideoRenderer': {
    'videoId': id,
    'title': {'simpleText': 'Card $id'},
  },
};

Map<String, dynamic> _compact(List<Object?> cards) => {
  'compactAutoplayRenderer': {'contents': cards},
};

WatchNextResponse _parse(List<Object?> rows, {Object? sets}) =>
    NextEndpoint.parseWatchNextJson({
      'contents': {
        'twoColumnWatchNextResults': {
          'results': {
            'results': {
              'contents': [
                {
                  'videoPrimaryInfoRenderer': {
                    'title': {'simpleText': 'Watch title'},
                  },
                },
              ],
            },
          },
          'autoplay': {
            'autoplay': {'sets': sets},
          },
          'secondaryResults': {
            'secondaryResults': {'results': rows},
          },
        },
      },
    }, 'SELF');

void main() {
  test('explicitAutoplayBeatsFirstSecondaryResult', () {
    final data = _parse(
      [
        _video('NEWS_A'),
        _compact([_video('COMPACT')]),
        _video('MUSIC_B'),
      ],
      sets: [null, _set(42), _set(''), _set('SELF'), _set('MUSIC_B')],
    );
    expect(data.relatedVideos.map((v) => v.id), ['NEWS_A', 'MUSIC_B']);
    expect(data.autoplaySource, AutoplaySource.explicitSet);
    expect(data.autoplayVideoId, 'MUSIC_B');
    expect(data.autoplayVideo, same(data.relatedVideos.last));
  });

  test(
    'compactAutoplayRenderer accepts compactVideoRenderer after bad cards',
    () {
      final data = _parse(
        [
          _video('OTHER'),
          _compact([
            _video('SELF'),
            {
              'compactVideoRenderer': {'videoId': 1},
            },
            {
              'lockupViewModel': {
                'contentType': 'LOCKUP_CONTENT_TYPE_PLAYLIST',
                'contentId': 'LIST',
              },
            },
            _video('NEXT'),
          ]),
        ],
        sets: [_set('SELF')],
      );
      expect(data.autoplaySource, AutoplaySource.compactRenderer);
      expect(data.autoplayVideoId, 'NEXT');
      expect(data.autoplayVideo?.title, 'Card NEXT');
      expect(data.relatedVideos.single.id, 'OTHER');
    },
  );

  test('compactAutoplayRenderer lockup prefers watchEndpoint to contentId', () {
    final data = _parse([
      _compact([
        {
          'lockupViewModel': {
            'contentId': 'WRONG',
            'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
            'rendererContext': {
              'commandContext': {
                'onTap': {
                  'innertubeCommand': {
                    'watchEndpoint': {'videoId': 'RIGHT'},
                  },
                },
              },
            },
          },
        },
      ]),
    ]);
    expect(data.autoplayVideo?.id, 'RIGHT');
    expect(data.autoplaySource, AutoplaySource.compactRenderer);
  });

  test('explicit set can use the metadata of a matching compact card', () {
    final data = _parse(
      [
        _compact([_video('OTHER'), _video('NEXT')]),
      ],
      sets: [_set('NEXT')],
    );
    expect(data.autoplaySource, AutoplaySource.explicitSet);
    expect(data.autoplayVideo?.title, 'Card NEXT');
  });

  test(
    'unlisted explicit target is playable and survives related pagination',
    () {
      final data = _parse([], sets: [_set('UNLISTED')]);
      expect(data.relatedVideos, isEmpty);
      expect(data.autoplayVideo?.id, 'UNLISTED');
      expect(data.autoplayVideo?.title, isNotEmpty);
      expect(data.autoplayVideo?.thumbnailUrl, contains('/UNLISTED/'));
      final page = data
          .withRelated(loading: true)
          .withRelated(
            page: PagedResult(items: _parse([_video('PAGE')]).relatedVideos),
          );
      expect(page.relatedVideos.single.id, 'PAGE');
      expect(page.autoplayVideo, same(data.autoplayVideo));
      expect(page.autoplayVideoId, 'UNLISTED');
      expect(page.autoplaySource, AutoplaySource.explicitSet);
    },
  );

  test(
    'malformed and self targets preserve metadata and ignore unrelated commands',
    () {
      for (final sets in [
        'not a list',
        [
          false,
          _set('SELF'),
          _set(' '),
          _set('bad/id'),
          _set({}),
          {'autoplayVideo': 2},
        ],
      ]) {
        final data = _parse([
          {
            'compactAutoplayRenderer': {'contents': 'invalid'},
          },
          _compact([
            {'menu': _set('MENU')},
            {
              'lockupViewModel': {
                'contentType': 'LOCKUP_CONTENT_TYPE_SHORTS',
                'contentId': 'SHORT',
              },
            },
          ]),
          {
            'adSlotRenderer': {
              'watchEndpoint': {'videoId': 'AD'},
            },
          },
          _video('NORMAL'),
        ], sets: sets);
        expect(data.title, 'Watch title');
        expect(data.relatedVideos.single.id, 'NORMAL');
        expect(data.autoplayVideoId, isNull);
        expect(data.autoplayVideo, isNull);
        expect(data.autoplaySource, isNull);
      }
    },
  );
}
