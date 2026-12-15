import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/next_endpoint.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';

void main() {
  WatchNextResponse parse(
    String views,
    String description, {
    List markers = const [],
  }) => NextEndpoint.parseWatchNextJson({
    'contents': {
      'twoColumnWatchNextResults': {
        'conversationBar': {
          'liveChatRenderer': {
            'continuations': [
              {
                'reloadContinuationData': {'continuation': 'chat-token'},
              },
            ],
          },
        },
        'results': {
          'results': {
            'contents': [
              {
                'videoPrimaryInfoRenderer': {
                  'viewCount': {
                    'videoViewCountRenderer': {
                      'shortViewCount': {'simpleText': views},
                    },
                  },
                },
              },
              {
                'videoSecondaryInfoRenderer': {
                  'attributedDescription': {'content': description},
                },
              },
            ],
          },
        },
      },
    },
    'engagementPanels': markers,
  }, 'video');

  test(
    'structured chapters override description and chat has its own token',
    () {
      final result = parse(
        '1.2M views',
        '0:00 Fallback\n1:00 Ending',
        markers: [
          {
            'macroMarkersListItemRenderer': {
              'title': {'simpleText': 'Second'},
              'onTap': {
                'watchEndpoint': {'startTimeSeconds': 90},
              },
            },
          },
          {
            'chapterRenderer': {
              'title': {'simpleText': 'First'},
              'timeRangeStartMillis': 0,
            },
          },
        ],
      );
      expect(result.chapters.map((c) => c.title), ['First', 'Second']);
      expect(result.chapters.last.start, const Duration(seconds: 90));
      expect(result.liveChatContinuation, 'chat-token');
      expect(result.commentContinuationToken, isNull);
      expect(result.viewCount, 1200000);
    },
  );

  test('description chapters require ordered timestamps near zero', () {
    final result = parse('3,4 Tr lượt xem', 'More\n0:00 Intro\n1:23:45 Outro');
    expect(result.viewCount, 3400000);
    expect(
      result.chapters.last.start,
      const Duration(hours: 1, minutes: 23, seconds: 45),
    );
    expect(result.chapters.last.title, 'Outro');
    for (final invalid in [
      '0:00 Only',
      '0:30 Late\n0:50 End',
      '0:00 A\n0:04 B\n0:01 C',
    ]) {
      expect(parse('1', invalid).chapters, isEmpty);
    }
  });

  test('NextEndpoint parses watch next response and legacy compactVideoRenderer items', () {
    const mockJson = '''{
      "contents": {
        "twoColumnWatchNextResults": {
          "results": {
            "results": {
              "contents": [
                {
                  "videoPrimaryInfoRenderer": {
                    "title": {"runs": [{"text": "Sơn Tùng M-TP - NƠI NÀY CÓ ANH"}]},
                    "viewCount": {"videoViewCountRenderer": {"viewCount": {"simpleText": "350,000,000 views"}}}
                  }
                },
                {
                  "videoSecondaryInfoRenderer": {
                    "owner": {
                      "videoOwnerRenderer": {
                        "thumbnail": {"thumbnails": [{"url": "https://yt3.ggpht.com/avatar.jpg"}]},
                        "title": {"runs": [{"text": "Sơn Tùng M-TP Official", "navigationEndpoint": {"browseEndpoint": {"browseId": "UC_channel_1"}}}]},
                        "subscriberCountText": {"simpleText": "10.5M subscribers"}
                      }
                    },
                    "attributedDescription": {"content": "Official Music Video by Son Tung M-TP"}
                  }
                },
                {
                  "itemSectionRenderer": {
                    "sectionIdentifier": "comment-item-section",
                    "contents": [
                      {
                        "commentsEntryPointHeaderRenderer": {
                          "commentCount": {"simpleText": "125,400"}
                        }
                      }
                    ],
                    "continuations": [
                      {"nextContinuationData": {"continuation": "COMMENT_TOKEN_123"}}
                    ]
                  }
                }
              ]
            }
          },
          "secondaryResults": {
            "secondaryResults": {
              "results": [
                {
                  "compactVideoRenderer": {
                    "videoId": "rel_vid_1",
                    "title": {"simpleText": "Lạc Trôi - Sơn Tùng M-TP"},
                    "shortBylineText": {"runs": [{"text": "Sơn Tùng M-TP Official"}]},
                    "lengthText": {"simpleText": "04:15"},
                    "thumbnail": {"thumbnails": [{"url": "https://thumb_rel.jpg"}]},
                    "viewCountText": {"simpleText": "280M views"}
                  }
                }
              ]
            }
          }
        }
      }
    }''';

    final WatchNextResponse response = NextEndpoint.parseWatchNextJson(
      jsonDecode(mockJson) as Map<String, dynamic>,
      'video_123',
    );
    expect(response.videoId, equals('video_123'));
    expect(response.title, equals('Sơn Tùng M-TP - NƠI NÀY CÓ ANH'));
    expect(response.channelTitle, equals('Sơn Tùng M-TP Official'));
    expect(response.channelId, equals('UC_channel_1'));
    expect(response.channelAvatarUrl, equals('https://yt3.ggpht.com/avatar.jpg'));
    expect(response.subscriberCountText, equals('10.5M subscribers'));
    expect(response.description, equals('Official Music Video by Son Tung M-TP'));
    expect(response.commentContinuationToken, equals('COMMENT_TOKEN_123'));
    expect(response.commentCount, equals(125400));
    expect(response.relatedVideos.length, equals(1));
    expect(response.relatedVideos.first.id, equals('rel_vid_1'));
    expect(response.relatedVideos.first.title, equals('Lạc Trôi - Sơn Tùng M-TP'));
  });

  test('NextEndpoint parses YouTube 2026 lockupViewModel related videos and filters non-video lockups', () {
    final mockJson = {
      'contents': {
        'twoColumnWatchNextResults': {
          'secondaryResults': {
            'secondaryResults': {
              'results': [
                {
                  'lockupViewModel': {
                    'contentId': 'lockup_vid_1',
                    'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                    'contentImage': {
                      'thumbnailViewModel': {
                        'image': {
                          'sources': [
                            {'url': 'https://i.ytimg.com/vi/lockup_vid_1/mqdefault.jpg'},
                            {'url': 'https://i.ytimg.com/vi/lockup_vid_1/hqdefault.jpg'},
                          ],
                        },
                        'overlays': [
                          {
                            'thumbnailOverlayBadgeViewModel': {
                              'thumbnailBadges': [
                                {
                                  'thumbnailBadgeViewModel': {'text': '12:34'},
                                },
                              ],
                            },
                          },
                        ],
                      },
                    },
                    'metadata': {
                      'lockupMetadataViewModel': {
                        'title': {'content': 'Phân tích kiến trúc Media3 2026'},
                        'image': {
                          'decoratedAvatarViewModel': {
                            'avatar': {
                              'avatarViewModel': {
                                'image': {
                                  'sources': [
                                    {'url': 'https://yt3.ggpht.com/chan_avatar.jpg'},
                                  ],
                                },
                              },
                            },
                            'rendererContext': {
                              'commandContext': {
                                'onTap': {
                                  'innertubeCommand': {
                                    'browseEndpoint': {'browseId': 'UC_media3'},
                                  },
                                },
                              },
                            },
                          },
                        },
                        'metadata': {
                          'contentMetadataViewModel': {
                            'metadataRows': [
                              {
                                'metadataParts': [
                                  {'text': {'content': 'KTuber Tech'}},
                                ],
                              },
                              {
                                'metadataParts': [
                                  {'text': {'content': '1,5 Tr lượt xem'}},
                                  {'text': {'content': '3 ngày trước'}},
                                ],
                              },
                            ],
                          },
                        },
                      },
                    },
                    'rendererContext': {
                      'commandContext': {
                        'onTap': {
                          'innertubeCommand': {
                            'watchEndpoint': {'videoId': 'lockup_vid_1'},
                          },
                        },
                      },
                    },
                  },
                },
                // Non-video playlist lockup should be skipped
                {
                  'lockupViewModel': {
                    'contentId': 'PL_mix_skip',
                    'contentType': 'LOCKUP_CONTENT_TYPE_PLAYLIST',
                    'metadata': {
                      'lockupMetadataViewModel': {
                        'title': {'content': 'My Mix Playlist'},
                      },
                    },
                  },
                },
                // Nested inside itemSectionRenderer + deduplication check
                {
                  'itemSectionRenderer': {
                    'contents': [
                      {
                        'compactVideoRenderer': {
                          'videoId': 'lockup_vid_1',
                          'title': {'simpleText': 'Duplicate should be ignored'},
                        },
                      },
                      {
                        'lockupViewModel': {
                          'contentId': 'lockup_vid_2',
                          'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                          'contentImage': {
                            'thumbnailViewModel': {
                              'image': {
                                'sources': [
                                  {'url': 'https://i.ytimg.com/vi/lockup_vid_2/hqdefault.jpg'},
                                ],
                              },
                            },
                          },
                          'metadata': {
                            'lockupMetadataViewModel': {
                              'title': {'content': 'Nested Lockup Video'},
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
      'engagementPanels': [
        {
          'engagementPanelSectionListRenderer': {
            'panelIdentifier': 'engagement-panel-comments-section',
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'itemSectionRenderer': {
                      'contents': [
                        {
                          'continuationItemRenderer': {
                            'continuationEndpoint': {
                              'continuationCommand': {'token': 'PANEL_COMMENT_TOKEN'},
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
    };

    final response = NextEndpoint.parseWatchNextJson(mockJson, 'root_vid');
    expect(response.relatedVideos, hasLength(2));
    expect(response.commentContinuationToken, equals('PANEL_COMMENT_TOKEN'));

    final first = response.relatedVideos[0];
    expect(first.id, equals('lockup_vid_1'));
    expect(first.title, equals('Phân tích kiến trúc Media3 2026'));
    expect(first.author, equals('KTuber Tech'));
    expect(first.duration, equals('12:34'));
    expect(first.thumbnailUrl, equals('https://i.ytimg.com/vi/lockup_vid_1/hqdefault.jpg'));
    expect(first.viewCount, equals('1,5 Tr lượt xem'));
    expect(first.publishedTime, equals('3 ngày trước'));
    expect(first.channelId, equals('UC_media3'));
    expect(first.channelAvatarUrl, equals('https://yt3.ggpht.com/chan_avatar.jpg'));

    expect(response.relatedVideos[1].id, equals('lockup_vid_2'));
    expect(response.relatedVideos[1].title, equals('Nested Lockup Video'));
  });

  test('NextEndpoint parses legacy commentRenderer and 2026 commentViewModel threads', () {
    const mockCommentJson = '''{
      "onResponseReceivedEndpoints": [
        {
          "reloadContinuationItemsCommand": {
            "continuationItems": [
              {
                "commentThreadRenderer": {
                  "comment": {
                    "commentRenderer": {
                      "commentId": "comment_99",
                      "authorText": {"simpleText": "Nguyen Van A"},
                      "authorThumbnail": {"thumbnails": [{"url": "https://avatar.jpg"}]},
                      "contentText": {"runs": [{"text": "Bài hát quá tuyệt vời lúc 02:15!"}]},
                      "publishedTimeText": {"runs": [{"text": "1 day ago"}]},
                      "voteCount": {"simpleText": "1.2K"},
                      "replyCount": 15
                    }
                  },
                  "replies": {
                    "commentRepliesRenderer": {
                      "contents": [
                        {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "REPLY_TOKEN_456"}}}}
                      ]
                    }
                  }
                }
              },
              {
                "commentThreadRenderer": {
                  "commentViewModel": {
                    "commentViewModel": {
                      "commentKey": "Egtjb21tZW50XzIwMA==",
                      "commentId": "comment_200"
                    }
                  }
                }
              }
            ]
          }
        }
      ],
      "frameworkUpdates": {
        "entityBatchUpdate": {
          "mutations": [
            {
              "entityKey": "Egtjb21tZW50XzIwMA==",
              "payload": {
                "commentEntityPayload": {
                  "properties": {
                    "commentId": "comment_200",
                    "content": {"content": "WEB 2026 entity comment!"},
                    "publishedTime": "2 hours ago"
                  },
                  "author": {
                    "displayName": "@creator_vn",
                    "avatarThumbnailUrl": "https://yt3.ggpht.com/c200.jpg",
                    "isCreator": true
                  },
                  "toolbar": {
                    "likeCountNotliked": "2.5K",
                    "replyCount": "42"
                  }
                }
              }
            }
          ]
        }
      }
    }''';

    final List<CommentThread> comments = NextEndpoint.parseCommentsJson(
      jsonDecode(mockCommentJson) as Map<String, dynamic>,
    );
    expect(comments.length, equals(2));
    expect(comments[0].commentId, equals('comment_99'));
    expect(comments[0].authorName, equals('Nguyen Van A'));
    expect(comments[0].authorAvatarUrl, equals('https://avatar.jpg'));
    expect(comments[0].text, equals('Bài hát quá tuyệt vời lúc 02:15!'));
    expect(comments[0].likeCount, equals(1200));
    expect(comments[0].replyCount, equals(15));
    expect(comments[0].replyContinuationToken, equals('REPLY_TOKEN_456'));

    expect(comments[1].commentId, equals('comment_200'));
    expect(comments[1].authorName, equals('@creator_vn'));
    expect(comments[1].text, equals('WEB 2026 entity comment!'));
    expect(comments[1].likeCount, equals(2500));
    expect(comments[1].replyCount, equals(42));
    expect(comments[1].isChannelOwner, isTrue);
  });

  test('NextEndpoint parses YouTube 2026 thumbnailBottomOverlayViewModel duration and Vietnamese short counts (N/Tr/T)', () {
    final watchNextJson = {
      'contents': {
        'twoColumnWatchNextResults': {
          'secondaryResults': {
            'secondaryResults': {
              'results': [
                {
                  'lockupViewModel': {
                    'contentId': 'vn_vid_2026',
                    'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                    'contentImage': {
                      'thumbnailViewModel': {
                        'image': {
                          'sources': [
                            {'url': 'https://i.ytimg.com/vi/vn_vid_2026/hqdefault.jpg'},
                          ],
                        },
                        'overlays': [
                          {
                            'thumbnailBottomOverlayViewModel': {
                              'badges': [
                                {
                                  'thumbnailBadgeViewModel': {
                                    'text': '13:28',
                                  },
                                },
                              ],
                            },
                          },
                        ],
                      },
                    },
                    'metadata': {
                      'lockupMetadataViewModel': {
                        'title': {'content': 'Video 2026 Bottom Overlay'},
                        'metadata': {
                          'contentMetadataViewModel': {
                            'metadataRows': [
                              {
                                'metadataParts': [
                                  {
                                    'text': {
                                      'content': 'MrBeast',
                                      'commandRuns': [
                                        {
                                          'onTap': {
                                            'innertubeCommand': {
                                              'browseEndpoint': {
                                                'browseId': 'UC_mrbeast',
                                              },
                                            },
                                          },
                                        },
                                      ],
                                    },
                                  },
                                ],
                              },
                              {
                                'metadataParts': [
                                  {'text': {'content': '250\u00A0Tr'}},
                                  {'text': {'content': '5 năm trước'}},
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
        },
      },
      'engagementPanels': [
        {
          'engagementPanelSectionListRenderer': {
            'panelIdentifier': 'engagement-panel-comments-section',
            'header': {
              'engagementPanelTitleHeaderRenderer': {
                'title': {'runs': [{'text': 'Bình luận'}]},
                'contextualInfo': {'runs': [{'text': '662\u00A0N'}]},
              },
            },
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'itemSectionRenderer': {
                      'contents': [
                        {
                          'continuationItemRenderer': {
                            'continuationEndpoint': {
                              'continuationCommand': {'token': 'TOK_VI'},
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
    };

    final watchNext = NextEndpoint.parseWatchNextJson(watchNextJson, 'root_vn');
    expect(watchNext.commentCount, equals(662000));
    expect(watchNext.commentContinuationToken, equals('TOK_VI'));
    expect(watchNext.relatedVideos, hasLength(1));
    expect(watchNext.relatedVideos.first.duration, equals('13:28'));
    expect(watchNext.relatedVideos.first.channelId, equals('UC_mrbeast'));

    final vnCommentsJson = {
      'onResponseReceivedEndpoints': [
        {
          'reloadContinuationItemsCommand': {
            'continuationItems': [
              {
                'commentThreadRenderer': {
                  'commentViewModel': {
                    'commentViewModel': {
                      'commentKey': 'k_mrbeast',
                      'commentId': 'c1',
                    },
                  },
                },
              },
              {
                'commentThreadRenderer': {
                  'commentViewModel': {
                    'commentViewModel': {
                      'commentKey': 'k_top2',
                      'commentId': 'c2',
                    },
                  },
                },
              },
            ],
          },
        },
      ],
      'frameworkUpdates': {
        'entityBatchUpdate': {
          'mutations': [
            {
              'entityKey': 'k_mrbeast',
              'payload': {
                'commentEntityPayload': {
                  'properties': {
                    'commentId': 'c1',
                    'content': {'content': 'Subscribe!'},
                    'publishedTime': '4 năm trước',
                  },
                  'author': {'displayName': '@MrBeast', 'isCreator': true},
                  'toolbar': {
                    'likeCountNotliked': '1,1\u00A0Tr',
                    'replyCount': '741',
                  },
                },
              },
            },
            {
              'entityKey': 'k_top2',
              'payload': {
                'commentEntityPayload': {
                  'properties': {
                    'commentId': 'c2',
                    'content': {'content': 'Awesome'},
                    'publishedTime': '4 năm trước',
                  },
                  'author': {'displayName': '@Viewer', 'isCreator': false},
                  'toolbar': {
                    'likeCountNotliked': '208\u00A0N',
                    'replyCount': '1,5\u00A0N',
                  },
                },
              },
            },
          ],
        },
      },
    };

    final vnComments = NextEndpoint.parseCommentsJson(vnCommentsJson);
    expect(vnComments, hasLength(2));
    expect(vnComments[0].likeCount, equals(1100000));
    expect(vnComments[0].replyCount, equals(741));
    expect(vnComments[1].likeCount, equals(208000));
    expect(vnComments[1].replyCount, equals(1500));
  });
}
