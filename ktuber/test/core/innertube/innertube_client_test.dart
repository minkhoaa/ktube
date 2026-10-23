import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';

void main() {
  test('InnertubeClient parses home feed JSON response into VideoItems', () async {
    final client = InnertubeClient();
    final mockJson = {
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'tabs': [{
            'tabRenderer': {
              'content': {
                'richGridRenderer': {
                  'contents': [{
                    'richItemRenderer': {
                      'content': {
                        'videoRenderer': {
                          'videoId': 'dQw4w9WgXcQ',
                          'title': {'runs': [{'text': 'Sample Video'}]},
                          'ownerText': {'runs': [{'text': 'Rick Astley'}]},
                          'lengthText': {'simpleText': '3:32'},
                          'thumbnail': {'thumbnails': [{'url': 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'}]}
                        }
                      }
                    }
                  }]
                }
              }
            }
          }]
        }
      }
    };
    
    final items = client.parseBrowseFeed(mockJson);
    expect(items.length, equals(1));
    expect(items.first.id, equals('dQw4w9WgXcQ'));
    expect(items.first.title, equals('Sample Video'));
    expect(items.first.author, equals('Rick Astley'));
  });

  test('InnertubeClient parses stream manifest and identifies Vietnamese audio tracks', () async {
    final client = InnertubeClient();
    final mockPlayerJson = {
      'streamingData': {
        'adaptiveFormats': [
          {
            'itag': 137,
            'mimeType': 'video/mp4; codecs="avc1.640028"',
            'width': 1920,
            'height': 1080,
            'url': 'https://googlevideo.com/video_1080p'
          },
          {
            'itag': 140,
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'audioQuality': 'AUDIO_QUALITY_MEDIUM',
            'url': 'https://googlevideo.com/audio_en',
            'audioTrack': {'id': 'en.default', 'displayName': 'English'}
          },
          {
            'itag': 251,
            'mimeType': 'audio/webm; codecs="opus"',
            'audioQuality': 'AUDIO_QUALITY_MEDIUM',
            'url': 'https://googlevideo.com/audio_vi',
            'audioTrack': {'id': 'vi.dubbed', 'displayName': 'Vietnamese'}
          }
        ]
      }
    };

    final manifest = client.parsePlayerManifest('testId', mockPlayerJson);
    expect(manifest.videoStreams.length, equals(1));
    expect(manifest.audioStreams.length, equals(2));
    
    final vietnameseTrack = manifest.findVietnameseAudioTrack();
    expect(vietnameseTrack, isNotNull);
    expect(vietnameseTrack!.displayName, equals('Vietnamese'));
  });
}
