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

    final channel = ChannelEndpoint.parseChannelHeader(
      jsonDecode(mockJson) as Map<String, dynamic>,
    );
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

    final playlist = PlaylistEndpoint.parsePlaylistJson(
      jsonDecode(mockJson) as Map<String, dynamic>,
      'VL_123',
    );
    expect(playlist.id, equals('VL_123'));
    expect(playlist.title, equals('Nhac Tre Gay Nghien'));
    expect(playlist.author, equals('Zing Music'));
    expect(playlist.videos.length, equals(1));
    expect(playlist.videos.first.id, equals('pl_v1'));
    expect(playlist.videos.first.title, equals('Bai Hat 1'));
  });

  test('ShortsEndpoint parses legacy reelItemRenderer items', () {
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

    final shorts = ShortsEndpoint.parseShortsJson(
      jsonDecode(mockJson) as Map<String, dynamic>,
    );
    expect(shorts.length, equals(1));
    expect(shorts.first.videoId, equals('short_1'));
    expect(shorts.first.title, equals('Video Ngan Hai Huoc #shorts'));
    expect(shorts.first.thumbnailUrl, equals('https://short_thumb.jpg'));
  });

  test('ShortsEndpoint parses thumbnailViewModel and thumbnail.sources in shortsLockupViewModel', () {
    final mockJson = {
      'contents': {
        'items': [
          // Nested thumbnailViewModel.thumbnailViewModel.image.sources (2026)
          {
            'shortsLockupViewModel': {
              'entityId': 'shorts-shelf-item-sh_vm_1',
              'overlayMetadata': {
                'primaryText': {'content': 'Short with nested thumbnailViewModel'},
              },
              'thumbnailViewModel': {
                'thumbnailViewModel': {
                  'image': {
                    'sources': [
                      {'url': 'https://i.ytimg.com/vi/sh_vm_1/low.jpg'},
                      {'url': 'https://i.ytimg.com/vi/sh_vm_1/oardefault.jpg'},
                    ],
                  },
                },
              },
            },
          },
          // Direct thumbnailViewModel.image.sources
          {
            'shortsLockupViewModel': {
              'onTap': {
                'innertubeCommand': {
                  'reelWatchEndpoint': {'videoId': 'sh_vm_2'},
                },
              },
              'overlayMetadata': {
                'primaryText': {'content': 'Short with direct thumbnailViewModel'},
              },
              'thumbnailViewModel': {
                'image': {
                  'sources': [
                    {'url': 'https://i.ytimg.com/vi/sh_vm_2/oardefault.jpg'},
                  ],
                },
              },
            },
          },
          // WEB thumbnail.sources
          {
            'shortsLockupViewModel': {
              'entityId': 'shorts-shelf-item-sh_vm_3',
              'overlayMetadata': {
                'primaryText': {'content': 'Short with thumbnail.sources'},
              },
              'thumbnail': {
                'sources': [
                  {'url': 'https://i.ytimg.com/vi/sh_vm_3/oardefault.jpg'},
                ],
              },
            },
          },
          // Fallback to reelWatchEndpoint.thumbnail.thumbnails
          {
            'shortsLockupViewModel': {
              'onTap': {
                'innertubeCommand': {
                  'reelWatchEndpoint': {
                    'videoId': 'sh_vm_4',
                    'thumbnail': {
                      'thumbnails': [
                        {'url': 'https://i.ytimg.com/vi/sh_vm_4/frame0.jpg'},
                      ],
                    },
                  },
                },
              },
              'accessibilityText': 'Short fallback accessibility title',
            },
          },
          // videoRenderer with reelWatchEndpoint (from /search #shorts)
          {
            'videoRenderer': {
              'videoId': 'sh_vm_5',
              'title': {'runs': [{'text': 'Search Short #shorts'}]},
              'ownerText': {'runs': [{'text': 'Shorts Creator'}]},
              'thumbnail': {
                'thumbnails': [
                  {'url': 'https://i.ytimg.com/vi/sh_vm_5/hqdefault.jpg'},
                ],
              },
              'navigationEndpoint': {
                'reelWatchEndpoint': {'videoId': 'sh_vm_5'},
              },
            },
          },
          // Duplicate ID must be ignored
          {
            'shortsLockupViewModel': {
              'entityId': 'shorts-shelf-item-sh_vm_1',
              'overlayMetadata': {
                'primaryText': {'content': 'Duplicate'},
              },
            },
          },
        ],
      },
    };

    final shorts = ShortsEndpoint.parseShortsJson(mockJson);
    expect(shorts, hasLength(5));

    expect(shorts[0].videoId, equals('sh_vm_1'));
    expect(shorts[0].title, equals('Short with nested thumbnailViewModel'));
    expect(
      shorts[0].thumbnailUrl,
      equals('https://i.ytimg.com/vi/sh_vm_1/oardefault.jpg'),
    );

    expect(shorts[1].videoId, equals('sh_vm_2'));
    expect(
      shorts[1].thumbnailUrl,
      equals('https://i.ytimg.com/vi/sh_vm_2/oardefault.jpg'),
    );

    expect(shorts[2].videoId, equals('sh_vm_3'));
    expect(
      shorts[2].thumbnailUrl,
      equals('https://i.ytimg.com/vi/sh_vm_3/oardefault.jpg'),
    );

    expect(shorts[3].videoId, equals('sh_vm_4'));
    expect(shorts[3].title, equals('Short fallback accessibility title'));
    expect(
      shorts[3].thumbnailUrl,
      equals('https://i.ytimg.com/vi/sh_vm_4/frame0.jpg'),
    );

    expect(shorts[4].videoId, equals('sh_vm_5'));
    expect(shorts[4].channelTitle, equals('Shorts Creator'));
    expect(
      shorts[4].thumbnailUrl,
      equals('https://i.ytimg.com/vi/sh_vm_5/hqdefault.jpg'),
    );
  });

  test('ChannelEndpoint parses YouTube 2026 pageHeaderViewModel and shelfRenderer lockupViewModel videos', () {
    final mockJson = {
      'metadata': {
        'channelMetadataRenderer': {
          'externalId': 'UCX6OQ3DkcsbYNE6H8uQQuVA',
          'title': 'MrBeast',
          'description': 'Fallback desc',
        },
      },
      'header': {
        'pageHeaderRenderer': {
          'pageTitle': 'MrBeast',
          'content': {
            'pageHeaderViewModel': {
              'title': {
                'dynamicTextViewModel': {
                  'text': {'content': 'MrBeast'},
                },
              },
              'image': {
                'decoratedAvatarViewModel': {
                  'avatar': {
                    'avatarViewModel': {
                      'image': {
                        'sources': [
                          {'url': 'https://yt3.googleusercontent.com/avatar_160.jpg'},
                        ],
                      },
                    },
                  },
                },
              },
              'banner': {
                'imageBannerViewModel': {
                  'image': {
                    'sources': [
                      {'url': 'https://yt3.googleusercontent.com/banner_2560.jpg'},
                    ],
                  },
                },
              },
              'description': {
                'descriptionPreviewViewModel': {
                  'description': {'content': 'ĐĂNG KÝ LIỀN TAY!'},
                },
              },
              'metadata': {
                'contentMetadataViewModel': {
                  'metadataRows': [
                    {
                      'metadataParts': [
                        {'text': {'content': '@MrBeast'}},
                      ],
                    },
                    {
                      'metadataParts': [
                        {'text': {'content': '530\u00A0Tr người đăng ký'}},
                        {'text': {'content': '1\u00A0N video'}},
                      ],
                    },
                  ],
                },
              },
            },
          },
        },
      },
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {
                          'contents': [
                            {
                              'shelfRenderer': {
                                'content': {
                                  'horizontalListRenderer': {
                                    'items': [
                                      {
                                        'lockupViewModel': {
                                          'contentId': 'ch_vid_2026',
                                          'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                                          'contentImage': {
                                            'thumbnailViewModel': {
                                              'image': {
                                                'sources': [
                                                  {'url': 'https://i.ytimg.com/vi/ch_vid_2026/hqdefault.jpg'},
                                                ],
                                              },
                                              'overlays': [
                                                {
                                                  'thumbnailBottomOverlayViewModel': {
                                                    'badges': [
                                                      {
                                                        'thumbnailBadgeViewModel': {'text': '18:57'},
                                                      },
                                                    ],
                                                  },
                                                },
                                              ],
                                            },
                                          },
                                          'metadata': {
                                            'lockupMetadataViewModel': {
                                              'title': {'content': 'Channel 2026 Video'},
                                            },
                                          },
                                        },
                                      },
                                    ],
                                  },
                                },
                              },
                            },
                          ],
                        },
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    };

    final header = ChannelEndpoint.parseChannelHeader(mockJson);
    final videos = ChannelEndpoint.parseChannelVideos(mockJson);

    expect(header.channelId, equals('UCX6OQ3DkcsbYNE6H8uQQuVA'));
    expect(header.title, equals('MrBeast'));
    expect(header.avatarUrl, equals('https://yt3.googleusercontent.com/avatar_160.jpg'));
    expect(header.bannerUrl, equals('https://yt3.googleusercontent.com/banner_2560.jpg'));
    expect(header.subscriberCountText, equals('530\u00A0Tr người đăng ký'));
    expect(header.videosCountText, equals('1\u00A0N video'));
    expect(header.description, equals('ĐĂNG KÝ LIỀN TAY!'));
    expect(videos, hasLength(1));
    expect(videos.first.id, equals('ch_vid_2026'));
    expect(videos.first.duration, equals('18:57'));
  });

  test('PlaylistEndpoint parses YouTube 2026 pageHeaderViewModel and lockupViewModel playlist items', () {
    final mockJson = {
      'header': {
        'pageHeaderRenderer': {
          'pageTitle': 'Pop Music 2026',
          'content': {
            'pageHeaderViewModel': {
              'title': {
                'dynamicTextViewModel': {
                  'text': {'content': 'Pop Music Playlist 2026'},
                },
              },
              'heroImage': {
                'contentPreviewImageViewModel': {
                  'image': {
                    'sources': [
                      {'url': 'https://i.ytimg.com/vi/hero1/hqdefault.jpg'},
                    ],
                  },
                },
              },
              'metadata': {
                'contentMetadataViewModel': {
                  'metadataRows': [
                    {
                      'metadataParts': [
                        {
                          'avatarStack': {
                            'avatarStackViewModel': {
                              'text': {'content': 'của Redlist - Just Hits'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'metadataParts': [
                        {'text': {'content': 'Danh sách phát'}},
                        {'text': {'content': '200 video'}},
                      ],
                    },
                  ],
                },
              },
            },
          },
        },
      },
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {
                          'contents': [
                            {
                              'lockupViewModel': {
                                'contentId': 'kPa7bsKwL-c',
                                'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                                'contentImage': {
                                  'thumbnailViewModel': {
                                    'image': {
                                      'sources': [
                                        {'url': 'https://i.ytimg.com/vi/kPa7bsKwL-c/hqdefault.jpg'},
                                      ],
                                    },
                                    'overlays': [
                                      {
                                        'thumbnailBottomOverlayViewModel': {
                                          'badges': [
                                            {
                                              'thumbnailBadgeViewModel': {'text': '4:13'},
                                            },
                                          ],
                                        },
                                      },
                                    ],
                                  },
                                },
                                'metadata': {
                                  'lockupMetadataViewModel': {
                                    'title': {'content': 'Die With A Smile'},
                                    'metadata': {
                                      'contentMetadataViewModel': {
                                        'metadataRows': [
                                          {
                                            'metadataParts': [
                                              {'text': {'content': 'Lady Gaga'}},
                                            ],
                                          },
                                        ],
                                      },
                                    },
                                  },
                                },
                              },
                            },
                          ],
                        },
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    };

    final playlist = PlaylistEndpoint.parsePlaylistJson(mockJson, 'PL_2026');
    expect(playlist.title, equals('Pop Music Playlist 2026'));
    expect(playlist.author, equals('của Redlist - Just Hits'));
    expect(playlist.videoCountText, equals('200 video'));
    expect(playlist.thumbnailUrl, equals('https://i.ytimg.com/vi/hero1/hqdefault.jpg'));
    expect(playlist.videos, hasLength(1));
    expect(playlist.videos.first.id, equals('kPa7bsKwL-c'));
    expect(playlist.videos.first.author, equals('Lady Gaga'));
    expect(playlist.videos.first.duration, equals('4:13'));
  });
}
