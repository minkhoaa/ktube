import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/next_endpoint.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';

void main() {
  test('NextEndpoint parses watch next response and related items', () {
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

    final WatchNextResponse response = NextEndpoint.parseWatchNextJson(jsonDecode(mockJson), 'video_123');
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

  test('NextEndpoint parses comment thread items', () {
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
              }
            ]
          }
        }
      ]
    }''';

    final List<CommentThread> comments = NextEndpoint.parseCommentsJson(jsonDecode(mockCommentJson));
    expect(comments.length, equals(1));
    expect(comments.first.commentId, equals('comment_99'));
    expect(comments.first.authorName, equals('Nguyen Van A'));
    expect(comments.first.authorAvatarUrl, equals('https://avatar.jpg'));
    expect(comments.first.text, equals('Bài hát quá tuyệt vời lúc 02:15!'));
    expect(comments.first.replyCount, equals(15));
    expect(comments.first.replyContinuationToken, equals('REPLY_TOKEN_456'));
  });
}
