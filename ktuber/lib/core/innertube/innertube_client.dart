import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt_exp;
import '../cipher/cipher_engine.dart';
import 'innertube_context.dart';
import 'models/video_item.dart';
import 'models/subscribed_channel.dart';
import 'models/stream_manifest.dart';
import 'models/caption_track.dart';
import 'models/audio_track.dart';
import 'models/watch_next_response.dart';
import 'models/comment_thread.dart';
import 'models/channel_detail.dart';
import 'models/playlist_detail.dart';
import 'models/shorts_item.dart';
import 'models/search_filter.dart';
import 'endpoints/next_endpoint.dart';
import 'endpoints/channel_endpoint.dart';
import 'endpoints/playlist_endpoint.dart';
import 'endpoints/shorts_endpoint.dart';

class InnertubeClient {
  static const String baseUrl = 'https://www.youtube.com/youtubei/v1';
  final http.Client _httpClient;
  final CipherEngine? _cipherEngine;
  final yt_exp.YoutubeExplode _yt = yt_exp.YoutubeExplode();
  final Map<String, StreamManifest> _manifestCache = {};
  String? _sessionCookie;
  String? _authorizationHeader;

  InnertubeClient({http.Client? httpClient, CipherEngine? cipherEngine})
    : _httpClient = httpClient ?? http.Client(),
      _cipherEngine = cipherEngine;

  void setAuthCredentials({String? cookie, String? authorization}) {
    _sessionCookie = cookie;
    _authorizationHeader = authorization;
  }

  bool get isAuthenticated =>
      (_sessionCookie?.isNotEmpty ?? false) ||
      (_authorizationHeader?.isNotEmpty ?? false);

  Future<bool> subscribeChannel(String channelId) =>
      _setChannelSubscription('subscribe', channelId);

  Future<bool> unsubscribeChannel(String channelId) =>
      _setChannelSubscription('unsubscribe', channelId);

  Future<List<SubscribedChannel>> fetchSubscribedChannels() async {
    if (!isAuthenticated) return [];
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {'browseId': 'FEsubscriptions'},
    );
    final response = await _httpClient.post(
      Uri.parse('$baseUrl/browse'),
      headers: _getHeaders(),
      body: jsonEncode(payload),
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to load subscribed channels');
    }
    return _parseSubscribedChannels(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  List<SubscribedChannel> _parseSubscribedChannels(Map<String, dynamic> json) {
    final channels = <String, SubscribedChannel>{};
    void visit(dynamic value) {
      if (value is List) {
        for (final item in value) {
          visit(item);
        }
      } else if (value is Map) {
        final channelRenderer = value['channelRenderer'];
        if (channelRenderer is Map) {
          final channelId = channelRenderer['channelId'] as String?;
          if (channelId != null && channelId.isNotEmpty) {
            final titleData = channelRenderer['title'];
            final title = titleData is Map
                ? (titleData['simpleText'] as String? ?? '')
                : '';
            final thumbnails =
                channelRenderer['thumbnail']?['thumbnails'] as List?;
            final avatarUrl = thumbnails != null && thumbnails.isNotEmpty
                ? thumbnails.last['url'] as String?
                : null;
            channels[channelId] = SubscribedChannel(
              channelId: channelId,
              title: title,
              avatarUrl: avatarUrl,
            );
          }
        }
        value.forEach((_, child) => visit(child));
      }
    }

    visit(json);
    return channels.values.toList();
  }

  Future<bool> _setChannelSubscription(String action, String channelId) async {
    final response = await _httpClient.post(
      Uri.parse('$baseUrl/subscription/$action'),
      headers: _getHeaders(),
      body: jsonEncode({
        'channelIds': [channelId],
      }),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  Map<String, String> _getHeaders() {
    return InnertubeContext.buildHeaders(
      cookie: _sessionCookie,
      authorization: _authorizationHeader,
    );
  }

  // Parses browse JSON from /browse endpoint
  List<VideoItem> parseBrowseFeed(Map<String, dynamic> json) {
    final List<VideoItem> items = [];
    try {
      final contents = json['contents'];
      if (contents == null) return items;

      if (contents.containsKey('twoColumnBrowseResultsRenderer')) {
        final tabs =
            contents['twoColumnBrowseResultsRenderer']['tabs'] as List?;
        if (tabs != null && tabs.isNotEmpty) {
          for (final tab in tabs) {
            final tabRenderer = tab['tabRenderer'];
            if (tabRenderer != null && tabRenderer.containsKey('content')) {
              _extractFromContainer(tabRenderer['content'], items);
            }
          }
        }
      }

      if (contents.containsKey('singleColumnBrowseResultsRenderer')) {
        final tabs =
            contents['singleColumnBrowseResultsRenderer']['tabs'] as List?;
        if (tabs != null) {
          for (final tab in tabs) {
            final tabRenderer = tab['tabRenderer'];
            if (tabRenderer != null && tabRenderer.containsKey('content')) {
              _extractFromContainer(tabRenderer['content'], items);
            }
          }
        }
      }
    } catch (_) {}
    return items;
  }

  void _extractFromContainer(
    Map<String, dynamic> container,
    List<VideoItem> items,
  ) {
    if (container.containsKey('richGridRenderer')) {
      final contents = container['richGridRenderer']['contents'] as List?;
      if (contents != null) {
        for (final item in contents) {
          if (item is Map && item.containsKey('richItemRenderer')) {
            final content = item['richItemRenderer']['content'];
            if (content is Map && content.containsKey('videoRenderer')) {
              items.add(VideoItem.fromRenderer(content['videoRenderer']));
            }
          }
        }
      }
    } else if (container.containsKey('sectionListRenderer')) {
      final contents = container['sectionListRenderer']['contents'] as List?;
      if (contents != null) {
        for (final section in contents) {
          if (section is Map && section.containsKey('itemSectionRenderer')) {
            final subContents =
                section['itemSectionRenderer']['contents'] as List?;
            if (subContents != null) {
              for (final subItem in subContents) {
                if (subItem is Map && subItem.containsKey('videoRenderer')) {
                  items.add(VideoItem.fromRenderer(subItem['videoRenderer']));
                }
              }
            }
          }
        }
      }
    }
  }

  // Parses player response JSON from /player endpoint
  StreamManifest parsePlayerManifest(
    String videoId,
    Map<String, dynamic> json,
  ) {
    final List<StreamFormat> videoStreams = [];
    final List<StreamFormat> audioStreams = [];
    final List<StreamFormat> progressiveStreams = [];

    if (json.containsKey('streamingData')) {
      final streamingData = json['streamingData'] as Map<String, dynamic>;

      if (streamingData.containsKey('adaptiveFormats')) {
        final formats = streamingData['adaptiveFormats'] as List;
        for (final f in formats) {
          if (f is Map<String, dynamic>) {
            final format = StreamFormat.fromJson(f);
            if (format.isVideo) {
              videoStreams.add(format);
            } else if (format.isAudio) {
              audioStreams.add(format);
            }
          }
        }
      }

      if (streamingData.containsKey('formats')) {
        final formats = streamingData['formats'] as List;
        for (final f in formats) {
          if (f is Map<String, dynamic>) {
            progressiveStreams.add(StreamFormat.fromJson(f));
          }
        }
      }
    }

    final rawTracks =
        (((json['captions'] as Map?)?['playerCaptionsTracklistRenderer']
                as Map?)?['captionTracks']
            as List?) ??
        const [];
    final captionTracks = rawTracks
        .whereType<Map<String, dynamic>>()
        .map(CaptionTrack.fromJson)
        .toList();
    return StreamManifest(
      videoId: videoId,
      videoStreams: videoStreams,
      audioStreams: audioStreams,
      progressiveStreams: progressiveStreams,
      captionTracks: captionTracks,
    );
  }

  // Fetch Home Feed 100% Client-Side
  Future<List<VideoItem>> getHomeFeed({String? continuation}) async {
    try {
      final payload = InnertubeContext.buildWebPayload(additional: {
        'browseId': 'FEwhat_to_watch',
        if (continuation != null) 'continuation': continuation,
      });
      final res = await _httpClient.post(
        Uri.parse('$baseUrl/browse'),
        headers: _getHeaders(),
        body: jsonEncode(payload),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final items = parseBrowseFeed(json);
        if (items.isNotEmpty) return items;
      }
    } catch (_) {}
    return search('thịnh hành việt nam', continuation: continuation);
  }

  // Fetch Player Manifest 100% Client-Side via Fast Direct Extractor
  Future<StreamManifest> getPlayerManifest(String videoId) async {
    if (_manifestCache.containsKey(videoId)) {
      print('[KTUBER_PLAY] Cache hit for $videoId (0ms)');
      return _manifestCache[videoId]!;
    }

    print('[KTUBER_PLAY] getPlayerManifest for $videoId (Direct Android client)');
    try {
      final manifestFuture = _yt.videos.streamsClient.getManifest(
        videoId,
        ytClients: [yt_exp.YoutubeApiClient.android],
      );
      final ccFuture = _yt.videos.closedCaptions
          .getManifest(videoId)
          .then((cc) => cc.tracks)
          .catchError((_) => const <yt_exp.ClosedCaptionTrackInfo>[]);

      final results = await Future.wait([manifestFuture, ccFuture]);
      final manifest = results[0] as yt_exp.StreamManifest;
      final ccTracks = results[1] as Iterable<yt_exp.ClosedCaptionTrackInfo>;

      final videoStreams = manifest.videoOnly
          .map(
            (v) => StreamFormat(
              itag: v.tag,
              url: v.url.toString(),
              mimeType: 'video/${v.container.name}',
              width: v.videoResolution.width,
              height: v.videoResolution.height,
              qualityLabel: v.qualityLabel,
              bitrate: v.bitrate.bitsPerSecond,
            ),
          )
          .toList();

      final audioStreams = manifest.audioOnly
          .map(
            (a) => StreamFormat(
              itag: a.tag,
              url: a.url.toString(),
              mimeType: 'audio/${a.container.name}',
              bitrate: a.bitrate.bitsPerSecond,
              audioTrack: AudioTrack(
                id: a.audioCodec,
                displayName:
                    '${a.audioCodec.toUpperCase()} (${(a.bitrate.kiloBitsPerSecond).toInt()} kbps)',
              ),
            ),
          )
          .toList();

      final progressiveStreams = manifest.muxed
          .map(
            (m) => StreamFormat(
              itag: m.tag,
              url: m.url.toString(),
              mimeType: 'video/${m.container.name}',
              qualityLabel: m.qualityLabel,
              bitrate: m.bitrate.bitsPerSecond,
            ),
          )
          .toList();

      final captionTracks = ccTracks
          .map(
            (t) => CaptionTrack(
              languageCode: t.language.code,
              name: t.language.name,
              url: t.url.toString(),
            ),
          )
          .toList();

      if (progressiveStreams.isNotEmpty || videoStreams.isNotEmpty) {
        final streamManifest = StreamManifest(
          videoId: videoId,
          videoStreams: videoStreams,
          audioStreams: audioStreams,
          progressiveStreams: progressiveStreams,
          captionTracks: captionTracks,
        );
        _manifestCache[videoId] = streamManifest;
        return streamManifest;
      }
    } catch (e) {
      print('[KTUBER_PLAY] Fast Android client failed: $e, falling back to /player');
    }

    // Fallback: direct player endpoint
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {
        'videoId': videoId,
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
    );

    final res = await _httpClient.post(
      Uri.parse('$baseUrl/player'),
      headers: _getHeaders(),
      body: jsonEncode(payload),
    );

    if (res.statusCode == 200) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final manifest = parsePlayerManifest(videoId, json);
      if (_cipherEngine != null && _cipherEngine.isReady) {
        final resolvedVideo = await Future.wait(
          manifest.videoStreams.map((s) async {
            final url = await _cipherEngine.resolveStreamUrl(s.url);
            return StreamFormat(
              itag: s.itag,
              url: url,
              mimeType: s.mimeType,
              width: s.width,
              height: s.height,
              qualityLabel: s.qualityLabel,
              bitrate: s.bitrate,
            );
          }),
        );
        final resolvedAudio = await Future.wait(
          manifest.audioStreams.map((s) async {
            final url = await _cipherEngine.resolveStreamUrl(s.url);
            return StreamFormat(
              itag: s.itag,
              url: url,
              mimeType: s.mimeType,
              bitrate: s.bitrate,
              audioTrack: s.audioTrack,
            );
          }),
        );
        return StreamManifest(
          videoId: videoId,
          videoStreams: resolvedVideo,
          audioStreams: resolvedAudio,
          progressiveStreams: manifest.progressiveStreams,
        );
      }
      return manifest;
    }
    throw Exception('Failed to load video player');
  }

  Future<List<CaptionLine>> fetchCaptionLines(String url) async {
    final response = await _httpClient.get(
      Uri.parse(url),
      headers: _getHeaders(),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Failed to load captions');
    }
    return CaptionLine.parse(response.body);
  }

  // Get Related Videos 100% Client-Side
  Future<List<VideoItem>> getRelatedVideos(String videoId) async {
    try {
      final yt = yt_exp.YoutubeExplode();
      final video = await yt.videos.get(videoId);
      final related = await yt.videos.getRelatedVideos(video);
      yt.close();
      if (related != null) {
        return related.map((v) {
          final dur = v.duration != null
              ? '${v.duration!.inMinutes}:${(v.duration!.inSeconds % 60).toString().padLeft(2, '0')}'
              : '';
          return VideoItem(
            id: v.id.value,
            title: v.title,
            author: v.author,
            duration: dur,
            thumbnailUrl: v.thumbnails.highResUrl,
            channelId: v.channelId.value,
          );
        }).toList();
      }
    } catch (_) {}
    return [];
  }

  // Search videos 100% Client-Side
  Future<List<VideoItem>> search(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    if (query.trim().isEmpty) return [];
    final paramStr = filter?.toParamString();
    if (paramStr == null || paramStr.isEmpty) {
      try {
        final yt = yt_exp.YoutubeExplode();
        final results = await yt.search.search(query);
        yt.close();
        return results.map((v) {
          final dur = v.duration != null
              ? '${v.duration!.inMinutes}:${(v.duration!.inSeconds % 60).toString().padLeft(2, '0')}'
              : '';
          return VideoItem(
            id: v.id.value,
            title: v.title,
            author: v.author,
            duration: dur,
            thumbnailUrl: v.thumbnails.highResUrl,
            channelId: v.channelId.value,
            viewCount: '${v.engagement.viewCount} lượt xem',
          );
        }).toList();
      } catch (_) {}
    }

    // Fallback: Web search endpoint
    final payload = InnertubeContext.buildWebPayload(
      additional: {
        'query': query,
        if (paramStr != null && paramStr.isNotEmpty) 'params': paramStr,
        if (continuation != null) 'continuation': continuation,
      },
    );

    final res = await _httpClient.post(
      Uri.parse('$baseUrl/search'),
      headers: _getHeaders(),
      body: jsonEncode(payload),
    );

    if (res.statusCode == 200) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final List<VideoItem> items = [];
      try {
        List? contents;
        final rootContents = json['contents'];
        if (rootContents is Map) {
          if (rootContents.containsKey('twoColumnSearchResultsRenderer')) {
            contents =
                rootContents['twoColumnSearchResultsRenderer']?['primaryContents']?['sectionListRenderer']?['contents']
                    as List?;
          } else if (rootContents.containsKey('sectionListRenderer')) {
            contents =
                rootContents['sectionListRenderer']?['contents'] as List?;
          }
        }

        if (contents != null) {
          for (final section in contents) {
            final itemSection =
                section['itemSectionRenderer']?['contents'] as List?;
            if (itemSection != null) {
              for (final item in itemSection) {
                if (item is Map && item.containsKey('videoRenderer')) {
                  items.add(VideoItem.fromRenderer(item['videoRenderer']));
                }
              }
            }
          }
        }
      } catch (_) {}
      return items;
    }
    return [];
  }

  // Live search suggestions
  Future<List<String>> getSearchSuggestions(String query) async {
    if (query.trim().isEmpty) return [];
    try {
      final url = Uri.parse(
        'https://suggestqueries-clients6.youtube.com/complete/search?client=youtube&hl=vi&gl=VN&q=${Uri.encodeComponent(query)}&ds=yt',
      );
      final res = await _httpClient.get(url);
      if (res.statusCode == 200) {
        final body = res.body;
        final start = body.indexOf('[');
        final end = body.lastIndexOf(']');
        if (start != -1 && end != -1) {
          final jsonArr = jsonDecode(body.substring(start, end + 1)) as List;
          if (jsonArr.length > 1 && jsonArr[1] is List) {
            final suggestions = (jsonArr[1] as List)
                .map((e) => (e as List)[0] as String)
                .toList();
            return suggestions;
          }
        }
      }
    } catch (_) {}
    return [];
  }

  // Fetch Watch Next details (metadata, related videos, comment continuation)
  Future<WatchNextResponse> fetchWatchNext(String videoId) async {
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {'videoId': videoId},
    );

    try {
      final res = await _httpClient.post(
        Uri.parse('$baseUrl/next'),
        headers: _getHeaders(),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        return NextEndpoint.parseWatchNextJson(json, videoId);
      }
    } catch (_) {}

    return WatchNextResponse(
      videoId: videoId,
      title: '',
      description: '',
      channelId: '',
      channelTitle: '',
    );
  }

  // Fetch Comments using continuation token
  Future<List<CommentThread>> fetchComments(String continuationToken) async {
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {'continuation': continuationToken},
    );

    try {
      final res = await _httpClient.post(
        Uri.parse('$baseUrl/next'),
        headers: _getHeaders(),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        return NextEndpoint.parseCommentsJson(json);
      }
    } catch (_) {}

    return [];
  }

  // Fetch Channel Details
  Future<ChannelDetail> fetchChannel(String channelId) async {
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {'browseId': channelId},
    );

    try {
      final res = await _httpClient.post(
        Uri.parse('$baseUrl/browse'),
        headers: _getHeaders(),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final header = ChannelEndpoint.parseChannelHeader(json);
        final videos = ChannelEndpoint.parseChannelVideos(json);
        return header.copyWith(uploadVideos: videos);
      }
    } catch (_) {}

    return ChannelDetail(channelId: channelId, title: '');
  }

  // Fetch Playlist Details
  Future<PlaylistDetail> fetchPlaylist(String playlistId) async {
    final browseId = playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {'browseId': browseId},
    );

    try {
      final res = await _httpClient.post(
        Uri.parse('$baseUrl/browse'),
        headers: _getHeaders(),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        return PlaylistEndpoint.parsePlaylistJson(json, playlistId);
      }
    } catch (_) {}

    return PlaylistDetail(id: playlistId, title: '', author: '');
  }

  // Fetch Shorts Feed
  Future<List<ShortsItem>> fetchShortsFeed({String? continuation}) async {
    final payload = InnertubeContext.buildAndroidPayload(
      additional: {
        'browseId': 'FEshorts',
        if (continuation != null) 'continuation': continuation,
      },
    );

    try {
      final res = await _httpClient.post(
        Uri.parse('$baseUrl/browse'),
        headers: _getHeaders(),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final items = ShortsEndpoint.parseShortsJson(json);
        if (items.isNotEmpty) return items;
      }
    } catch (_) {}

    // Fallback: search #shorts
    try {
      final searchPayload = InnertubeContext.buildWebPayload(
        additional: {
          'query': '#shorts',
          if (continuation != null) 'continuation': continuation,
        },
      );
      final sRes = await _httpClient.post(
        Uri.parse('$baseUrl/search'),
        headers: _getHeaders(),
        body: jsonEncode(searchPayload),
      );
      if (sRes.statusCode == 200) {
        final json = jsonDecode(sRes.body) as Map<String, dynamic>;
        return ShortsEndpoint.parseShortsJson(json);
      }
    } catch (_) {}

    return [];
  }
}
