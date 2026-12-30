import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import '../player/player_service_test.dart' show FakeKtuberPlayerBackend;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/account_endpoint.dart'
    show SessionExpired;
import 'package:ktuber/core/innertube/endpoints/discovery_endpoint.dart'
    show DiscoveryEndpoint;
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/innertube_context.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/features/channel/providers/channel_provider.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

typedef Json = Map<String, dynamic>;
Json video(String id, [String age = '2 giờ trước']) => {
  'videoRenderer': {
    'videoId': id,
    'title': {'simpleText': id},
    'publishedTimeText': {'simpleText': age},
  },
};
Json cursor(String token) => {
  'continuationItemRenderer': {
    'continuationEndpoint': {
      'continuationCommand': {'token': token},
    },
  },
};
Json chip(String label, String token) => {
  'chipCloudChipRenderer': {
    'text': {'simpleText': label},
    'navigationEndpoint': {
      'continuationCommand': {'token': token},
    },
  },
};
Json grid(List<Json> items, {List<Json> chips = const []}) => {
  'richGridRenderer': {
    'header': {
      'feedFilterChipBarRenderer': {'contents': chips},
    },
    'contents': items,
  },
};
Json tab(String title, [Json? content]) => {
  'tabRenderer': {
    'title': title,
    'content': ?content,
    'endpoint': {
      'browseEndpoint': {'params': title, 'browseId': 'UC1'},
    },
  },
};
Json browse(List<Json> tabs) => {
  'contents': {
    'twoColumnBrowseResultsRenderer': {'tabs': tabs},
  },
};
Json append(
  List<Json> items, [
  String commands = 'onResponseReceivedActions',
]) => {
  commands: [
    {
      'appendContinuationItemsAction': {'continuationItems': items},
    },
  ],
};
const reel = {
  'reelItemRenderer': {
    'videoId': 'reel',
    'headline': {'simpleText': 'Clip'},
  },
};
Json shortsGrid(List<Json> items) => {
  'gridShelfViewModel': {'contents': items},
};

const shortLockup = {
  'shortsLockupViewModel': {
    'entityId': 'shorts-shelf-item-new-short',
    'overlayMetadata': {
      'primaryText': {'content': 'Next Short'},
    },
  },
};
const homeNudge = {
  'contents': {
    'feedNudgeRenderer': {
      'title': {'simpleText': 'Thử tìm kiếm để bắt đầu'},
    },
  },
};
const playlist = {
  'playlistRenderer': {
    'playlistId': 'PL1',
    'title': {'simpleText': 'Songs'},
    'videoCount': '18',
  },
};

InnertubeClient clientWith(
  FutureOr<Object> Function(String path, Json body) handler,
) {
  final mock = MockClient((request) async {
    final result = await handler(
      request.url.pathSegments.last,
      jsonDecode(request.body),
    );
    if (result is int) return http.Response('Error', result);
    return http.Response.bytes(utf8.encode(jsonEncode(result)), 200);
  });
  addTearDown(mock.close);
  final client = InnertubeClient(httpClient: mock);
  addTearDown(client.dispose);
  return client;
}

class _Store implements LocalSubscriptionsStore {
  final channels = <SubscribedChannel>[];
  @override
  Future<List<SubscribedChannel>> getSubscriptions() async => [...channels];
  @override
  Future<void> addSubscription(SubscribedChannel c) async => channels.add(c);
  @override
  Future<void> removeSubscription(String id) async =>
      channels.removeWhere((c) => c.channelId == id);
  @override
  Future<bool> isSubscribed(String id) async =>
      channels.any((c) => c.channelId == id);
}

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'Discovery Home appends search pages and rolls over to the next seed',
    () async {
      final requests = <(String, Object?)>[];
      final client = clientWith((path, body) {
        final input = body['browseId'] ?? body['query'] ?? body['continuation'];
        requests.add((path, input));
        return switch (input) {
          'FEwhat_to_watch' => homeNudge,
          'video nổi bật việt nam hôm nay' => append([
            video('a'),
            reel,
            shortsGrid([shortLockup, cursor('shelf-only')]),
            cursor('opaque%3D'),
          ]),
          'opaque%3D' => append([video('a'), reel, video('b')]),
          'nhạc trẻ việt nam mới nhất' => append([
            video('c'),
            cursor('seed-1-page'),
          ]),
          _ => throw StateError('Unexpected request $input'),
        };
      });
      final feed = FeedNotifier(client.getHomeFeedPage);
      addTearDown(feed.dispose);
      await flush();
      expect(feed.state.items.map((item) => item.id), ['a']);
      expect(feed.state.shortsShelf.map((item) => item.id), [
        'reel',
        'new-short',
      ]);
      expect(feed.state.chips, [
        (label: 'Âm nhạc', token: 'ktuber:home-topic:music'),
        (label: 'Trò chơi', token: 'ktuber:home-topic:gaming'),
        (label: 'Tin tức', token: 'ktuber:home-topic:news'),
        (label: 'Thể thao', token: 'ktuber:home-topic:sports'),
        (label: 'Giải trí', token: 'ktuber:home-topic:entertainment'),
        (label: 'Phim ảnh', token: 'ktuber:home-topic:movies'),
        (label: 'Công nghệ', token: 'ktuber:home-topic:technology'),
        (label: 'Học tập', token: 'ktuber:home-topic:learning'),
      ]);
      expect(feed.state.continuationToken, 'ktuber:home-search:0:opaque%3D');

      await feed.loadMore();
      expect(feed.state.items.map((item) => item.id), ['a', 'b']);
      expect(feed.state.shortsShelf.map((item) => item.id), [
        'reel',
        'new-short',
      ]);
      expect(feed.state.continuationToken, 'ktuber:home-seed:1');

      await feed.loadMore();
      expect(feed.state.items.map((item) => item.id), ['a', 'b', 'c']);
      expect(feed.state.continuationToken, 'ktuber:home-search:1:seed-1-page');
      expect(requests, [
        ('browse', 'FEwhat_to_watch'),
        ('search', 'video nổi bật việt nam hôm nay'),
        ('search', 'opaque%3D'),
        ('search', 'nhạc trẻ việt nam mới nhất'),
      ]);
    },
  );

  test('Discovery Home uses all eight seeds and stops at the end', () async {
    final queries = <Object?>[];
    final client = clientWith((path, body) {
      if (path == 'browse') return homeNudge;
      expect(path, 'search');
      queries.add(body['query']);
      return append([video('video-${queries.length}')]);
    });
    var page = await client.getHomeFeedPage();
    for (var index = 1; index < 8; index++) {
      expect(page.continuationToken, 'ktuber:home-seed:$index');
      page = await client.getHomeFeedPage(continuation: page.continuationToken);
    }
    expect(page.continuationToken, isNull);
    expect(queries, [
      'video nổi bật việt nam hôm nay',
      'nhạc trẻ việt nam mới nhất',
      'giải trí hài hước việt nam',
      'tin tức mới nhất hôm nay',
      'game việt nam hot',
      'công nghệ review mới nhất',
      'thể thao bóng đá hôm nay',
      'ẩm thực du lịch việt nam',
    ]);
  });

  test(
    'Discovery Home chips search and follow their own continuations',
    () async {
      final client = clientWith((path, body) {
        if (path == 'browse') return homeNudge;
        expect(path, 'search');
        if (body['query'] == 'video nổi bật việt nam hôm nay') {
          return append([video('home')]);
        }
        if (body['query'] == 'nhạc trẻ việt nam mới nhất') {
          return append([video('song'), cursor('more-music')]);
        }
        expect(body.keys, unorderedEquals(['context', 'continuation']));
        expect(body['continuation'], 'more-music');
        return append([video('song-2')]);
      });
      final feed = FeedNotifier(client.getHomeFeedPage);
      addTearDown(feed.dispose);
      await flush();
      final music = feed.state.chips.first;
      await feed.selectChip(music.token);
      expect(feed.state.selectedChipToken, music.token);
      expect(feed.state.items.single.id, 'song');
      expect(feed.state.continuationToken, 'ktuber:home-topic-next:more-music');
      await feed.loadMore();
      expect(feed.state.items.map((item) => item.id), ['song', 'song-2']);
      expect(feed.state.continuationToken, isNull);
      await feed.selectChip(null);
      expect(feed.state.items.single.id, 'home');
      expect(feed.state.continuationToken, 'ktuber:home-seed:1');
    },
  );

  test(
    'Logged-in Home keeps native videos, Shorts, chips and browse cursor',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'browse');
        if (body['continuation'] == 'native') return append([video('next')]);
        expect(body['browseId'], 'FEwhat_to_watch');
        return {
          ...browse([
            tab(
              'Home',
              grid(
                [video('personalized'), reel, cursor('native')],
                chips: [chip('Music', 'native-music')],
              ),
            ),
          ]),
          'elsewhere': [homeNudge],
        };
      })..setAuthCredentials(cookie: 'SID=1', sapisid: 'key');
      final first = await client.getHomeFeedPage();
      expect(first.items.single.id, 'personalized');
      expect(first.shortsShelf.single.id, 'reel');
      expect(first.chips.single, (label: 'Music', token: 'native-music'));
      expect(first.continuationToken, 'native');
      final next = await client.getHomeFeedPage(
        continuation: first.continuationToken,
      );
      expect(next.items.single.id, 'next');
      expect(next.continuationToken, isNull);
    },
  );

  test(
    'An authenticated Home nudge can be nested outside the selected tab',
    () async {
      final paths = <String>[];
      final client = clientWith((path, _) {
        paths.add(path);
        return path == 'browse'
            ? {
                'elsewhere': [homeNudge],
              }
            : append([video('discovery')]);
      })..setAuthCredentials(cookie: 'SID=1', sapisid: 'key');
      expect((await client.getHomeFeedPage()).items.single.id, 'discovery');
      expect(paths, ['browse', 'search']);
    },
  );

  test(
    'Empty Home tabs without a nudge fall back for anonymous requests only',
    () async {
      final paths = <String>[];
      final client = clientWith((path, _) {
        paths.add(path);
        return path == 'browse'
            ? browse([tab('Home', grid([]))])
            : append([video('discovery')]);
      });
      expect((await client.getHomeFeedPage()).items.single.id, 'discovery');
      client.setAuthCredentials(cookie: 'SID=1', sapisid: 'key');
      expect((await client.getHomeFeedPage()).items, isEmpty);
      expect(paths, ['browse', 'search', 'browse']);
    },
  );

  test(
    'An empty native Home page with a continuation still uses browse',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'browse');
        if (body['continuation'] == 'native-more') return homeNudge;
        return {
          ...append([cursor('native-more')]),
          'other': homeNudge,
        };
      });
      final first = await client.getHomeFeedPage();
      expect(first.items, isEmpty);
      expect(first.continuationToken, 'native-more');
      expect(
        (await client.getHomeFeedPage(
          continuation: first.continuationToken,
        )).items,
        isEmpty,
      );
    },
  );

  test(
    'Home keeps bare responses, auth expiry and HTTP/transport failures',
    () async {
      final paths = <String>[];
      Object response = const {'contents': {}};
      final client = clientWith((path, _) {
        paths.add(path);
        if (response is Exception) throw response;
        return response;
      });
      expect((await client.getHomeFeedPage()).items, isEmpty);
      expect(paths, ['browse']);
      for (final status in [403, 500]) {
        response = status;
        await expectLater(
          client.getHomeFeedPage(),
          throwsA(
            isA<InnertubeHttpException>().having(
              (e) => e.statusCode,
              'status',
              status,
            ),
          ),
        );
      }
      for (final failure in [
        const SocketException('offline'),
        TimeoutException('timeout'),
      ]) {
        response = failure;
        await expectLater(client.getHomeFeedPage(), throwsA(same(failure)));
      }
      client.setAuthCredentials(cookie: 'SID=1', sapisid: 'key');
      response = 403;
      await expectLater(
        client.getHomeFeedPage(),
        throwsA(isA<SessionExpired>()),
      );
      expect(paths, List.filled(6, 'browse'));
    },
  );

  test('Discovery parses Gaming video cards with byline and metadata text', () {
    final cards = {
      'horizontalCardListRenderer': {
        'cards': [
          {
            'videoCardRenderer': {
              'navigationEndpoint': {
                'watchEndpoint': {'videoId': 'game'},
              },
              'title': {'simpleText': 'Gaming highlight'},
              'bylineText': {
                'runs': [
                  {
                    'text': 'Gamer',
                    'navigationEndpoint': {
                      'browseEndpoint': {'browseId': 'UCgame'},
                    },
                  },
                ],
              },
              'metadataText': {'simpleText': '12 N lượt xem'},
            },
          },
          cursor('shelf-only'),
        ],
      },
    };
    final page = DiscoveryEndpoint.parse(
      browse([
        tab('Gaming', grid([cards])),
      ]),
    );
    final card = page.videos.single;
    expect(card.id, 'game');
    expect(card.title, 'Gaming highlight');
    expect(card.author, 'Gamer');
    expect(card.channelId, 'UCgame');
    expect(card.viewCount, '12 N lượt xem');
    expect(page.continuationToken, isNull);
  });

  test('A reel navigation endpoint supplies an absent renderer video ID', () {
    final page = DiscoveryEndpoint.parse(
      append([
        {
          'videoRenderer': {
            'navigationEndpoint': {
              'reelWatchEndpoint': {'videoId': 'reel-without-id'},
            },
          },
        },
      ]),
    );
    expect(page.videos.single.id, 'reel-without-id');
    expect(page.videos.single.isShort, isTrue);
  });

  test(
    'Retired Trending falls back to localized searches for all tabs and regions',
    () async {
      const regions = {
        'VN': (language: 'vi', name: 'việt nam'),
        'US': (language: 'en', name: 'United States'),
        'KR': (language: 'ko', name: '한국'),
        'JP': (language: 'ja', name: '日本'),
        'GB': (language: 'en', name: 'United Kingdom'),
      };
      late String country;
      late TrendingTab tab;
      final queries = <Object?>{};
      final paths = <String>[];
      final client = clientWith((path, body) {
        paths.add(path);
        final context = body['context']['client'];
        expect(context['gl'], country);
        if (path == 'browse') {
          expect(body['browseId'], 'FEtrending');
          expect(body['params'], tab.params);
          return 400;
        }
        expect(path, 'search');
        expect(context['hl'], regions[country]!.language);
        final query = body['query'];
        if (query != null) {
          expect(query, isNotEmpty);
          if (tab == TrendingTab.now) {
            expect(query, contains(regions[country]!.name));
            if (country == 'VN') {
              expect(query, 'video nổi bật việt nam hôm nay');
            }
          }
          expect(queries.add(query), isTrue);
          return append([video('first'), cursor('regional%3D')]);
        }
        expect(body.keys, unorderedEquals(['context', 'continuation']));
        expect(body['continuation'], 'regional%3D');
        return append([video('next')]);
      });

      for (final region in regions.keys) {
        country = region;
        for (final category in TrendingTab.values) {
          tab = category;
          paths.clear();
          final first = await client.getTrendingPage(
            country: country,
            tab: tab,
          );
          expect(first.items.single.id, 'first');
          expect(first.continuationToken, 'ktuber:trend-search:regional%3D');
          final next = await client.getTrendingPage(
            country: country,
            tab: tab,
            continuation: first.continuationToken,
          );
          expect(next.items.single.id, 'next');
          expect(next.continuationToken, isNull);
          expect(paths, ['browse', 'search', 'search']);
        }
      }
      expect(queries, hasLength(20));
    },
  );

  test(
    'Trending only substitutes HTTP 400 on an initial browse request',
    () async {
      final requests = <(String, Object?)>[];
      Object response = 403;
      final client = clientWith((path, body) {
        requests.add((path, body['continuation']));
        if (response is Exception) throw response;
        return path == 'browse' ? response : const {'contents': {}};
      });
      await expectLater(
        client.getTrendingPage(),
        throwsA(
          isA<InnertubeHttpException>().having(
            (e) => e.statusCode,
            'status',
            403,
          ),
        ),
      );
      response = const SocketException('offline');
      await expectLater(client.getTrendingPage(), throwsA(same(response)));
      response = 400;
      await expectLater(
        client.getTrendingPage(continuation: 'native'),
        throwsA(
          isA<InnertubeHttpException>().having(
            (e) => e.statusCode,
            'status',
            400,
          ),
        ),
      );
      await expectLater(
        client.getTrendingPage(country: 'JP'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Không có bảng xếp hạng này tại JP.',
          ),
        ),
      );
      expect(requests, [
        ('browse', null),
        ('browse', null),
        ('browse', 'native'),
        ('browse', null),
        ('search', null),
      ]);
    },
  );

  test(
    '#shorts search follows the main cursor and parses continuation items',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'search');
        if (body['query'] == '#shorts') {
          return {
            'contents': {
              'twoColumnSearchResultsRenderer': {
                'primaryContents': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {
                          'contents': [
                            video('regular'),
                            shortsGrid([reel]),
                          ],
                        },
                      },
                      cursor('next-shorts'),
                    ],
                  },
                },
              },
            },
          };
        }
        expect(body.keys, unorderedEquals(['context', 'continuation']));
        expect(body['continuation'], 'next-shorts');
        return append([
          {
            'itemSectionRenderer': {
              'contents': [
                shortsGrid([reel, shortLockup, reel, cursor('shelf-only')]),
              ],
            },
          },
          cursor('following-shorts'),
        ], 'onResponseReceivedCommands');
      });
      final first = await client.fetchShortsFeed();
      expect(first.items.single.videoId, 'reel');
      expect(first.continuationToken, 'next-shorts');
      final second = await client.fetchShortsFeed(
        continuation: first.continuationToken,
      );
      expect(second.items.map((item) => item.videoId), ['reel', 'new-short']);
      expect(second.continuationToken, 'following-shorts');
    },
  );

  test(
    'Home separates both Shorts shelf formats and ignores shelf cursors, retries once without overlap',
    () async {
      var calls = 0;
      final client = clientWith((path, body) {
        expect(path, 'browse');
        calls++;
        if (calls == 1) {
          expect(body['browseId'], 'FEwhat_to_watch');
          return browse([
            tab(
              'Home',
              grid(
                [
                  video('a'),
                  {
                    'reelShelfRenderer': {
                      'items': [reel, cursor('not-home')],
                    },
                  },
                  {
                    'richSectionRenderer': {
                      'content': {
                        'richShelfRenderer': {
                          'title': {'simpleText': 'Shorts'},
                          'contents': [
                            {
                              'richItemRenderer': {'content': video('short')},
                            },
                          ],
                        },
                      },
                    },
                  },
                  cursor('home-2'),
                ],
                chips: [chip('Games', 'games')],
              ),
            ),
          ]);
        }
        expect(body.containsKey('browseId'), isFalse);
        if (body['continuation'] == 'games') return append([video('game')]);
        expect(body['continuation'], 'home-2');
        return calls == 2 ? 503 : append([video('a'), video('b')]);
      });
      final feed = FeedNotifier(client.getHomeFeedPage);
      addTearDown(feed.dispose);
      await flush();
      expect(feed.state.items.single.id, 'a');
      expect(feed.state.shortsShelf.map((v) => v.id), ['reel', 'short']);
      expect(feed.state.chips.single, (label: 'Games', token: 'games'));
      await Future.wait([feed.loadMore(), feed.loadMore()]);
      expect(calls, 2);
      expect(feed.state.errorMessage, contains('503'));
      expect(feed.state.continuationToken, 'home-2');
      await feed.loadMore();
      expect(feed.state.errorMessage, isNull);
      expect(feed.state.items.map((v) => v.id), ['a', 'b']);
      expect(feed.state.continuationToken, isNull);
      await feed.selectChip('games');
      expect(feed.state.items.single.id, 'game');
      await feed.selectChip(null);
      expect(feed.state.items.last.id, 'b');
    },
  );

  test(
    'Home separates Breaking News shelves from recommended feed and preserves anchors',
    () async {
      Json lockup(String id, String title) => {
        'lockupViewModel': {
          'contentId': id,
          'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
          'metadata': {
            'lockupMetadataViewModel': {
              'title': {'content': title},
            },
          },
        },
      };

      final response = browse([
        tab(
          'Home',
          grid(
            [
              {
                'richItemRenderer': {'content': video('rec-1')},
              },
              {
                'richItemRenderer': {'content': video('rec-2')},
              },
              {
                'richSectionRenderer': {
                  'content': {
                    'richShelfRenderer': {
                      'title': {
                        'runs': [
                          {'text': 'Tin nổi bật'},
                        ],
                      },
                      'subtitle': {'simpleText': 'Cập nhật liên tục'},
                      'contents': [
                        {
                          'richItemRenderer': {'content': video('news-1')},
                        },
                        {
                          'richItemRenderer': {
                            'content': lockup('news-2', 'Bản tin tối'),
                          },
                        },
                        chip('Shelf chip', 'ignore-chip'),
                        cursor('news-more'),
                      ],
                    },
                  },
                },
              },
              {
                'richItemRenderer': {'content': video('rec-3')},
              },
              {
                'richSectionRenderer': {
                  'content': {
                    'gridShelfViewModel': {
                      'header': {
                        'sectionHeaderViewModel': {
                          'headline': {'content': 'Tin tức hàng đầu'},
                        },
                      },
                      'contents': [lockup('top-1', 'Tiêu điểm hôm nay')],
                    },
                  },
                },
              },
              {
                'richSectionRenderer': {
                  'content': {
                    'richShelfRenderer': {
                      'title': {'simpleText': 'Shorts'},
                      'contents': [
                        {
                          'richItemRenderer': {'content': reel},
                        },
                      ],
                    },
                  },
                },
              },
              {
                'richItemRenderer': {'content': video('rec-4')},
              },
              cursor('home-page-2'),
            ],
            chips: [chip('Âm nhạc', 'music-chip')],
          ),
        ),
      ]);

      final discovery = DiscoveryEndpoint.parse(response);
      expect(discovery.videos.map((v) => v.id), [
        'rec-1',
        'rec-2',
        'news-1',
        'news-2',
        'rec-3',
        'top-1',
        'reel',
        'rec-4',
      ]);

      final client = clientWith((path, body) {
        expect(path, 'browse');
        expect(body['browseId'], 'FEwhat_to_watch');
        return response;
      })..setAuthCredentials(cookie: 'SID=1', sapisid: 'key');

      final home = await client.getHomeFeedPage();
      expect(home.items.map((v) => v.id), ['rec-1', 'rec-2', 'rec-3', 'rec-4']);
      expect(home.shortsShelf.map((v) => v.id), ['reel']);
      expect(home.shortsShelfAnchorIndex, 3);
      expect(home.chips, [(label: 'Âm nhạc', token: 'music-chip')]);
      expect(home.continuationToken, 'home-page-2');
      expect(home.shelves, hasLength(2));
      expect(home.shelves[0].title, 'Tin nổi bật');
      expect(home.shelves[0].subtitle, 'Cập nhật liên tục');
      expect(home.shelves[0].anchorIndex, 2);
      expect(home.shelves[0].videos.map((v) => v.id), ['news-1', 'news-2']);
      expect(home.shelves[1].title, 'Tin tức hàng đầu');
      expect(home.shelves[1].anchorIndex, 3);
      expect(home.shelves[1].videos.map((v) => v.id), ['top-1']);
    },
  );

  test(
    'Home pagination deduplicates shelf videos, merges matching shelves, and shifts new anchors',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'browse');
        if (body['continuation'] == 'page-2') {
          return append([
            {
              'richItemRenderer': {'content': video('news-1')},
            },
            {
              'richItemRenderer': {'content': video('rec-3')},
            },
            {
              'richSectionRenderer': {
                'content': {
                  'richShelfRenderer': {
                    'title': {'simpleText': 'Tin nổi bật'},
                    'contents': [
                      {
                        'richItemRenderer': {'content': video('news-1')},
                      },
                      {
                        'richItemRenderer': {'content': video('news-2')},
                      },
                    ],
                  },
                },
              },
            },
            {
              'richSectionRenderer': {
                'content': {
                  'shelfRenderer': {
                    'title': {'simpleText': 'Mới dành cho bạn'},
                    'content': {
                      'horizontalListRenderer': {
                        'items': [video('feat-1')],
                      },
                    },
                  },
                },
              },
            },
          ]);
        }
        return browse([
          tab(
            'Home',
            grid([
              {
                'richItemRenderer': {'content': video('rec-1')},
              },
              {
                'richSectionRenderer': {
                  'content': {
                    'richShelfRenderer': {
                      'title': {'simpleText': 'Tin nổi bật'},
                      'contents': [
                        {
                          'richItemRenderer': {'content': video('news-1')},
                        },
                      ],
                    },
                  },
                },
              },
              {
                'richItemRenderer': {'content': video('rec-2')},
              },
              cursor('page-2'),
            ]),
          ),
        ]);
      })..setAuthCredentials(cookie: 'SID=1', sapisid: 'key');

      final feed = FeedNotifier(client.getHomeFeedPage);
      addTearDown(feed.dispose);
      await flush();

      expect(feed.state.items.map((v) => v.id), ['rec-1', 'rec-2']);
      expect(feed.state.shelves.single.title, 'Tin nổi bật');
      expect(feed.state.shelves.single.anchorIndex, 1);
      expect(feed.state.shelves.single.videos.map((v) => v.id), ['news-1']);

      await feed.loadMore();
      expect(feed.state.items.map((v) => v.id), ['rec-1', 'rec-2', 'rec-3']);
      expect(feed.state.shelves, hasLength(2));
      expect(feed.state.shelves[0].title, 'Tin nổi bật');
      expect(feed.state.shelves[0].anchorIndex, 1);
      expect(feed.state.shelves[0].videos.map((v) => v.id), [
        'news-1',
        'news-2',
      ]);
      expect(feed.state.shelves[1].title, 'Mới dành cho bạn');
      expect(feed.state.shelves[1].anchorIndex, 3);
      expect(feed.state.shelves[1].videos.map((v) => v.id), ['feat-1']);
    },
  );

  test(
    'FeedNotifier hide and dontRecommendChannel update and undo shelf videos with feedback',
    () async {
      const rec = VideoItem(
        id: 'rec-1',
        title: 'Recommended',
        author: 'News Channel',
        channelId: 'UCnews',
        duration: '8:00',
        thumbnailUrl: '',
      );
      const news1 = VideoItem(
        id: 'news-1',
        title: 'Breaking 1',
        author: 'News Channel',
        channelId: 'UCnews',
        duration: '4:00',
        thumbnailUrl: '',
        notInterestedFeedbackToken: 'hide-news-1',
        dontRecommendChannelFeedbackToken: 'ban-news-channel',
      );
      final sentNotInterested = <String>[];
      final sentDontRecommend = <String>[];
      final feed = FeedNotifier(
        ({continuation}) async => const HomePage(
          items: [rec],
          shelves: [
            HomeVideoShelf(
              title: 'Tin nổi bật',
              videos: [news1],
              anchorIndex: 1,
            ),
          ],
        ),
        onNotInterested: (token) async => sentNotInterested.add(token),
        onDontRecommendChannel: (token) async => sentDontRecommend.add(token),
      );
      addTearDown(feed.dispose);
      await flush();

      final hideDone = Completer<void>();
      final undoHide = feed.hide(news1, undoUntil: hideDone.future);
      expect(feed.state.shelves, isEmpty);
      expect(feed.state.items.map((v) => v.id), ['rec-1']);
      undoHide();
      hideDone.complete();
      await flush();
      expect(feed.state.shelves.single.videos.map((v) => v.id), ['news-1']);
      expect(sentNotInterested, isEmpty);

      final banDone = Completer<void>();
      final undoBan = feed.dontRecommendChannel(
        news1,
        undoUntil: banDone.future,
      );
      expect(feed.state.items, isEmpty);
      expect(feed.state.shelves, isEmpty);
      undoBan();
      banDone.complete();
      await flush();
      expect(feed.state.items.map((v) => v.id), ['rec-1']);
      expect(feed.state.shelves.single.videos.map((v) => v.id), ['news-1']);
      expect(sentDontRecommend, isEmpty);

      final commitDone = Completer<void>();
      feed.hide(news1, undoUntil: commitDone.future);
      commitDone.complete();
      await flush();
      expect(feed.state.shelves, isEmpty);
      expect(sentNotInterested, ['hide-news-1']);
    },
  );

  test(
    'Search merges typed results and lockups with a cursor-only second request',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'search');
        if (body['continuation'] != null) {
          expect(body.keys, unorderedEquals(['context', 'continuation']));
          expect(body['continuation'], 'search-2');
          return append([
            video('dup'),
            for (final kind in ['CHANNEL', 'PLAYLIST'])
              {
                'lockupViewModel': {
                  'contentId': kind,
                  'contentType': 'LOCKUP_CONTENT_TYPE_$kind',
                  'metadata': {
                    'lockupMetadataViewModel': {
                      'title': {'content': kind},
                    },
                  },
                },
              },
          ], 'onResponseReceivedCommands');
        }
        expect(body['query'], 'cat');
        expect(Uri.decodeComponent(body['params']), 'EgIQAQ==');
        return {
          'contents': {
            'twoColumnSearchResultsRenderer': {
              'primaryContents': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'itemSectionRenderer': {
                        'contents': [
                          video('dup'),
                          {
                            'channelRenderer': {
                              'channelId': 'UC1',
                              'title': {'simpleText': 'Author'},
                              'subscriberCountText': {'simpleText': '@author'},
                            },
                          },
                          playlist,
                          reel,
                        ],
                      },
                    },
                    cursor('search-2'),
                  ],
                },
              },
            },
          },
        };
      });
      final scope = ProviderContainer(
        overrides: [innertubeClientProvider.overrideWithValue(client)],
      );
      addTearDown(scope.dispose);
      scope.listen(searchProvider, (_, _) {});
      final search = scope.read(searchProvider.notifier);
      await search.performSearch(
        'cat',
        filter: const SearchFilter(type: SearchContentType.video),
        recordHistory: false,
      );
      expect(search.state.continuationToken, 'search-2');
      expect(search.state.results[1].subtitle, '@author');
      expect(search.state.results[2].videoCount, '18');
      await search.loadMore();
      expect(search.state.results.map((r) => r.type), [
        SearchResultType.video,
        SearchResultType.channel,
        SearchResultType.playlist,
        SearchResultType.short,
        SearchResultType.channel,
        SearchResultType.playlist,
      ]);
      expect(search.state.continuationToken, isNull);
    },
  );

  testWidgets(
    'Search renders all cards, confirms real subscribe and opens the requested resources',
    (t) async {
      final store = _Store();
      final client = clientWith((path, body) {
        if (path == 'browse') {
          return {
            'metadata': {
              'channelMetadataRenderer': {'title': 'Creator'},
            },
          };
        }
        return {
          'contents': {
            'sectionListRenderer': {
              'contents': [
                {
                  'itemSectionRenderer': {
                    'contents': [
                      {
                        'channelRenderer': {
                          'channelId': 'UC1',
                          'title': {'simpleText': 'Author'},
                        },
                      },
                      playlist,
                      reel,
                      video('Recording'),
                    ],
                  },
                },
              ],
            },
          },
        };
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            innertubeClientProvider.overrideWithValue(client),
            localSubscriptionsStoreProvider.overrideWithValue(store),
          ],
          child: const MaterialApp(home: SearchScreen(initialQuery: 'test')),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Clip'), findsOneWidget);
      expect(find.text('18'), findsOneWidget);
      await t.tap(find.text('Đăng ký'));
      await t.pumpAndSettle();
      expect(store.channels.single.channelId, 'UC1');
      expect(find.text('Đã đăng ký'), findsOneWidget);
      await t.tap(find.text('Author'));
      await t.pumpAndSettle();
      expect(
        t.widget<ChannelScreen>(find.byType(ChannelScreen)).channelId,
        'UC1',
      );
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.text('Songs'));
      await t.pumpAndSettle();
      expect(
        t.widget<PlaylistScreen>(find.byType(PlaylistScreen)).playlistId,
        'PL1',
      );
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Watch deduplicates requests and discards late pages after playback changes',
    (t) async {
      final pending = Completer<Json>();
      var requests = 0;
      final client = clientWith((_, body) {
        if (body['continuation'] != null) {
          requests++;
          return pending.future;
        }
        return {
          'contents': {
            'twoColumnWatchNextResults': {
              'secondaryResults': {
                'secondaryResults': {
                  'results': [video('for-${body['videoId']}'), cursor('more')],
                },
              },
            },
          },
        };
      });
      final service = KtuberPlayerService(
        backend: FakeKtuberPlayerBackend()..renderWatchFrameOnPlay = true,
      );
      addTearDown(service.dispose);
      final scope = ProviderContainer(
        overrides: [
          innertubeClientProvider.overrideWithValue(client),
          playerServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(scope.dispose);
      final player = scope.read(playerProvider.notifier);
      VideoItem clip(String id) => VideoItem(
        id: id,
        title: id,
        author: '',
        duration: '',
        thumbnailUrl: '',
      );
      await player.playVideo(clip('a'));
      await t.pump();
      expect(
        scope.read(playerProvider).watchNextData?.relatedContinuationToken,
        'more',
      );
      final active = player.loadMoreRelated();
      await player.loadMoreRelated();
      await t.pump();
      expect(requests, 1);
      await player.playVideo(clip('b'));
      pending.complete(append([video('stale')]));
      await active;
      await t.pump();
      expect(
        scope.read(playerProvider).watchNextData!.relatedVideos.single.id,
        'for-b',
      );
    },
  );

  test(
    'Watch recommendations never pick a comment cursor and continue via next',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'next');
        if (body['continuation'] != null) {
          expect(body['continuation'], 'rel');
          return append([
            {
              'compactVideoRenderer': {'videoId': 'b'},
            },
          ], 'onResponseReceivedEndpoints');
        }
        return {
          'contents': {
            'twoColumnWatchNextResults': {
              'results': {
                'results': {
                  'contents': [cursor('comments')],
                },
              },
              'secondaryResults': {
                'secondaryResults': {
                  'results': [video('a'), cursor('rel')],
                },
              },
            },
          },
        };
      });
      final first = await client.getRelatedVideosPage('watch');
      expect(first.items.single.id, 'a');
      expect(first.continuationToken, 'rel');
      final second = await client.getRelatedVideosPage(
        'watch',
        continuation: first.continuationToken,
      );
      expect(second.items.single.id, 'b');
      expect(second.continuationToken, isNull);
    },
  );

  test(
    'HTTP and transport failures are not empty feeds or substitute searches',
    () async {
      final paths = <String>[];
      final client = clientWith((path, _) {
        paths.add(path);
        return 403;
      });
      for (final call in [
        () => client.getHomeFeed(),
        () => client.search('q'),
        () => client.getSubscriptionsFeedPage(),
        () => client.fetchChannel('UC1'),
        () => client.getTrendingPage(),
        () => client.fetchWatchNext('watch'),
      ]) {
        await expectLater(call(), throwsA(isA<HttpException>()));
      }
      expect(paths, ['browse', 'search', 'browse', 'browse', 'browse', 'next']);
      final offline = clientWith(
        (_, _) => throw const SocketException('offline'),
      );
      await expectLater(
        offline.getHomeFeedPage(),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test(
    'authenticated FEsubscriptions uses the continuation, never Home',
    () async {
      final client = clientWith((path, body) {
        expect(path, 'browse');
        if (body['continuation'] == 'subs') return append([video('b')]);
        expect(body['browseId'], 'FEsubscriptions');
        return browse([
          tab('Subscriptions', grid([video('a'), cursor('subs')])),
        ]);
      })..setAuthCredentials(cookie: 'session');
      final subs = SubscriptionsNotifier(client: client, store: _Store());
      addTearDown(subs.dispose);
      await flush();
      expect(subs.state.continuationToken, 'subs');
      await subs.loadMore();
      expect(subs.state.feedVideos.map((v) => v.id), ['a', 'b']);
      expect(subs.state.continuationToken, isNull);
    },
  );

  for (final authenticated in [true, false]) {
    test(
      'local fallback (signed in: $authenticated) batches four uploads, sorts, refreshes and marks today',
      () async {
        final store = _Store();
        var active = 0;
        var peak = 0;
        final client = clientWith((path, body) async {
          if (path == 'subscribe' || path == 'unsubscribe') {
            return {'success': true};
          }
          if (path != 'browse') return 200;
          if (body['browseId'] == 'FEsubscriptions') {
            expect(authenticated, isTrue);
            return browse([]);
          }
          expect(body['params'], isNotEmpty);
          final id = body['browseId'] as String;
          active++;
          if (active > peak) peak = active;
          await flush();
          active--;
          return browse([
            tab(
              'Videos',
              grid([video(id, id == 'UC5' ? '2 giờ trước' : '3 days ago')]),
            ),
          ]);
        });
        if (authenticated) client.setAuthCredentials(cookie: 'session');
        final subs = SubscriptionsNotifier(client: client, store: store);
        addTearDown(subs.dispose);
        await flush();
        for (var i = 0; i < 5; i++) {
          store.channels.add(
            SubscribedChannel(channelId: 'UC$i', title: 'author $i'),
          );
        }
        const added = SubscribedChannel(channelId: 'UC5', title: 'recent');
        await subs.toggleSubscribe(added);
        expect(peak, 4);
        expect(subs.state.feedVideos.first.channelId, 'UC5');
        expect(
          subs.state.channels.where((c) => c.hasNewVideos).single.channelId,
          'UC5',
        );
        expect(subs.state.feedVideos.where(isToday).single.author, 'recent');
        await subs.toggleSubscribe(added);
        expect(subs.state.feedVideos.length, 5);
        expect(subs.state.feedVideos.where(isToday), isEmpty);
      },
    );
  }

  test(
    'relative Today and Shorts filters handle localized ages and durations',
    () {
      VideoItem item(String age, {String duration = '', bool short = false}) =>
          VideoItem(
            id: 'v',
            title: '',
            author: '',
            thumbnailUrl: '',
            duration: duration,
            publishedTime: age,
            isShort: short,
          );
      for (final age in [
        '2 giờ trước',
        '15 phút trước',
        '2 minutes ago',
        '23 hours ago',
        'Hôm nay',
        'Today',
        'Vừa xong',
      ]) {
        expect(isToday(item(age)), isTrue, reason: age);
      }
      for (final age in ['24 hours ago', '1 ngày trước', '']) {
        expect(isToday(item(age)), isFalse, reason: age);
      }
      expect(isShortVideo(item('', duration: '1:00')), isTrue);
      expect(isShortVideo(item('', duration: '1:01')), isFalse);
      expect(isShortVideo(item('', short: true)), isTrue);
      expect(isShortVideo(item('', duration: 'LIVE')), isFalse);
    },
  );

  test(
    'failed remote toggles report pending sync without losing local changes',
    () async {
      final client = clientWith((path, _) {
        if (path.endsWith('unsubscribe')) {
          throw const SocketException('offline');
        }
        return 500;
      })..setAuthCredentials(cookie: 'session');
      final store = _Store();
      final ids = LocalSubscribedIdsNotifier(store: store, client: client);
      addTearDown(ids.dispose);
      const channel = SubscribedChannel(channelId: 'UC1', title: 'One');
      for (final added in [true, false]) {
        await expectLater(
          ids.toggleSubscribe(channel),
          throwsA(isA<SubscriptionSyncException>()),
        );
        expect(await store.isSubscribed('UC1'), added);
      }
    },
  );

  test(
    'channel error, retry, separate on-demand tabs, sort and pagination',
    () async {
      final params = <String?>[];
      final client = clientWith((_, body) {
        final key = body['continuation'] ?? body['params'];
        params.add(key);
        if (params.length == 1) return 500;
        return switch (key) {
          'Videos' => browse([
            tab(
              'Videos',
              grid(
                [video('v'), cursor('v2')],
                chips: [chip('Phổ biến', 'popular'), chip('Oldest', 'old')],
              ),
            ),
          ]),
          'v2' => append([video('newer')]),
          'popular' || 'old' => append([video(key)]),
          'Shorts' => browse([
            tab('Shorts', grid([reel])),
          ]),
          'Playlists' => browse([
            tab('Playlists', grid([playlist])),
          ]),
          'About' => browse([
            tab('About', {
              'channelAboutFullMetadataRenderer': {
                'description': {'simpleText': 'About us'},
              },
            }),
          ]),
          _ => {
            ...browse([
              tab('Home', grid([video('featured')])),
              tab('Videos'),
              tab('Shorts'),
              tab('Playlists'),
              tab('About'),
            ]),
            'metadata': {
              'channelMetadataRenderer': {'title': 'Channel'},
            },
          },
        };
      });
      final channel = ChannelNotifier(client: client);
      addTearDown(channel.dispose);
      await channel.loadChannel('UC1');
      expect(channel.state.channel, isNull);
      expect(channel.state.errorMessage, contains('500'));
      await channel.loadChannel('UC1');
      expect(channel.state.errorMessage, isNull);
      expect(channel.state.channel!.uploadVideos, isEmpty);
      expect(params, [null, null]);
      await channel.selectTab(ChannelTab.videos);
      await channel.loadMore();
      expect(channel.state.channel!.uploadVideos.map((v) => v.id), [
        'v',
        'newer',
      ]);
      await channel.sortVideos(ChannelSort.popular);
      expect(channel.state.channel!.uploadVideos.single.id, 'popular');
      await channel.sortVideos(ChannelSort.oldest);
      expect(channel.state.channel!.uploadVideos.single.id, 'old');
      await channel.selectTab(ChannelTab.shorts);
      expect(channel.state.channel!.shortsVideos.single.isShort, isTrue);
      await channel.selectTab(ChannelTab.playlists);
      expect(
        channel.state.channel!.pages[ChannelTab.playlists]!.items.single.id,
        'PL1',
      );
      await channel.selectTab(ChannelTab.about);
      expect(channel.state.channel!.description, 'About us');
      expect(channel.state.channel!.homeVideos.single.id, 'featured');
    },
  );

  test(
    'WEB locale defaults, region-specific Trending categories and retry',
    () async {
      expect(InnertubeContext.webContext()['client']['gl'], 'VN');
      expect(InnertubeContext.webContext()['client']['hl'], 'vi');
      expect(InnertubeContext.webContext(hl: 'ja')['client']['hl'], 'ja');
      final seen = <String>{};
      var fail = true;
      final client = clientWith((_, body) {
        expect(body['browseId'], 'FEtrending');
        final gl = body['context']['client']['gl'] as String;
        seen.add(gl);
        if (fail) return browse([]);
        return browse([
          tab('Trending', grid([video('$gl-${body['params']}')])),
        ]);
      });
      final trends = TrendingNotifier(client: client);
      addTearDown(trends.dispose);
      await flush();
      expect(trends.state.errorMessage, isNotNull);
      fail = false;
      for (final country in ['VN', 'US', 'KR', 'JP', 'GB']) {
        for (final category in TrendingTab.values) {
          await trends.loadTrending(country: country, tab: category);
          expect(trends.state.errorMessage, isNull);
        }
        final ids = trends.state.pages.values
            .map((p) => p.items.single.id)
            .toSet();
        expect(ids, hasLength(4));
        expect(ids, everyElement(startsWith('$country-')));
      }
      expect(seen, {'VN', 'US', 'KR', 'JP', 'GB'});
    },
  );
}
