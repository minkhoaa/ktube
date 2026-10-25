import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/channel_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/playlist_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/shorts_endpoint.dart';

void main() {
  test('ChannelEndpoint parses channel header and tabs', () {
    const mockJson = '''{
      "header": {
        "c4TabbedHeaderRenderer": {
          "channelId": "UC_test_chan",
          "title": "Kenh Lap Trinh",
          "avatar": {"thumbnails": [{"url": "https://avatar.jpg"}]},
          "banner": {"thumbnails": [{"url": "https://banner.jpg"}]},
          "subscriberCountText": {"simpleText": "500K nguoi dang ky"},
          "videosCountText": {"runs": [{"text": "120 video"}]}
        }
      }
    }''';

    final channel = ChannelEndpoint.parseChannelHeader(jsonDecode(mockJson));
    expect(channel.channelId, equals('UC_test_chan'));
    expect(channel.title, equals('Kenh Lap Trinh'));
    expect(channel.subscriberCountText, equals('500K nguoi dang ky'));
    expect(channel.bannerUrl, equals('https://banner.jpg'));
    expect(channel.avatarUrl, equals('https://avatar.jpg'));
  });

  test('PlaylistEndpoint parses playlist header and items', () {
    const mockJson = '''{
      "contents": {
        "twoColumnBrowseResultsRenderer": {
          "tabs": [
            {
              "tabRenderer": {
                "content": {
                  "sectionListRenderer": {
                    "contents": [
                      {
                        "itemSectionRenderer": {
                          "contents": [
                            {
                              "playlistVideoListRenderer": {
                                "contents": [
                                  {
                                    "playlistVideoRenderer": {
                                      "videoId": "pl_v1",
                                      "title": {"runs": [{"text": "Bai Hat 1"}]},
                                      "shortBylineText": {"runs": [{"text": "Ca Si A"}]},
                                      "lengthText": {"simpleText": "03:45"},
                                      "thumbnail": {"thumbnails": [{"url": "https://thumb1.jpg"}]}
                                    }
                                  }
                                ]
                              }
                            }
                          ]
                        }
                      }
                    ]
                  }
                }
              }
            }
          ]
        }
      },
      "header": {
        "playlistHeaderRenderer": {
          "playlistId": "VL_123",
          "title": {"simpleText": "Nhac Tre Gay Nghien"},
          "ownerText": {"runs": [{"text": "Zing Music"}]},
          "numVideosText": {"runs": [{"text": "50 video"}]}
        }
      }
    }''';

    final playlist = PlaylistEndpoint.parsePlaylistJson(jsonDecode(mockJson), 'VL_123');
    expect(playlist.id, equals('VL_123'));
    expect(playlist.title, equals('Nhac Tre Gay Nghien'));
    expect(playlist.author, equals('Zing Music'));
    expect(playlist.videos.length, equals(1));
    expect(playlist.videos.first.id, equals('pl_v1'));
    expect(playlist.videos.first.title, equals('Bai Hat 1'));
  });

  test('ShortsEndpoint parses shorts sequence items', () {
    const mockJson = '''{
      "onResponseReceivedEndpoints": [
        {
          "appendContinuationItemsAction": {
            "continuationItems": [
              {
                "reelItemRenderer": {
                  "videoId": "short_1",
                  "headline": {"simpleText": "Video Ngan Hai Huoc #shorts"},
                  "thumbnail": {"thumbnails": [{"url": "https://short_thumb.jpg"}]}
                }
              }
            ]
          }
        }
      ]
    }''';

    final shorts = ShortsEndpoint.parseShortsJson(jsonDecode(mockJson));
    expect(shorts.length, equals(1));
    expect(shorts.first.videoId, equals('short_1'));
    expect(shorts.first.title, equals('Video Ngan Hai Huoc #shorts'));
  });
}
