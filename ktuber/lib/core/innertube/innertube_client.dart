import 'dart:convert';
import 'package:http/http.dart' as http;
import '../cipher/cipher_engine.dart';
import 'innertube_context.dart';
import 'models/video_item.dart';
import 'models/stream_manifest.dart';

class InnertubeClient {
  static const String baseUrl = 'https://www.youtube.com/youtubei/v1';
  final http.Client _httpClient;
  final CipherEngine? _cipherEngine;
  String? _sessionCookie;
  String? _authorizationHeader;

  InnertubeClient({
    http.Client? httpClient,
    CipherEngine? cipherEngine,
  })  : _httpClient = httpClient ?? http.Client(),
        _cipherEngine = cipherEngine;

  void setAuthCredentials({String? cookie, String? authorization}) {
    _sessionCookie = cookie;
    _authorizationHeader = authorization;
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

      // Handle twoColumnBrowseResultsRenderer (Web/Default)
      if (contents.containsKey('twoColumnBrowseResultsRenderer')) {
        final tabs = contents['twoColumnBrowseResultsRenderer']['tabs'] as List?;
        if (tabs != null && tabs.isNotEmpty) {
          for (final tab in tabs) {
            final tabRenderer = tab['tabRenderer'];
            if (tabRenderer != null && tabRenderer.containsKey('content')) {
              _extractFromContainer(tabRenderer['content'], items);
            }
          }
        }
      }

      // Handle singleColumnBrowseResultsRenderer (Mobile)
      if (contents.containsKey('singleColumnBrowseResultsRenderer')) {
        final tabs = contents['singleColumnBrowseResultsRenderer']['tabs'] as List?;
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

  void _extractFromContainer(Map<String, dynamic> container, List<VideoItem> items) {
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
            final subContents = section['itemSectionRenderer']['contents'] as List?;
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
  StreamManifest parsePlayerManifest(String videoId, Map<String, dynamic> json) {
    final List<StreamFormat> videoStreams = [];
    final List<StreamFormat> audioStreams = [];
    final List<StreamFormat> progressiveStreams = [];

    if (json.containsKey('streamingData')) {
      final streamingData = json['streamingData'] as Map<String, dynamic>;

      // Adaptive formats (separate video and audio)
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

      // Progressive formats (combined video + audio)
      if (streamingData.containsKey('formats')) {
        final formats = streamingData['formats'] as List;
        for (final f in formats) {
          if (f is Map<String, dynamic>) {
            progressiveStreams.add(StreamFormat.fromJson(f));
          }
        }
      }
    }

    return StreamManifest(
      videoId: videoId,
      videoStreams: videoStreams,
      audioStreams: audioStreams,
      progressiveStreams: progressiveStreams,
    );
  }

  // Fetch Home Feed
  Future<List<VideoItem>> getHomeFeed({String? continuation}) async {
    final payload = InnertubeContext.buildAndroidPayload(additional: {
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
      return parseBrowseFeed(json);
    }
    return [];
  }

  // Fetch Player Manifest with cipher resolution
  Future<StreamManifest> getPlayerManifest(String videoId) async {
    final payload = InnertubeContext.buildAndroidPayload(additional: {
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
    });

    final res = await _httpClient.post(
      Uri.parse('$baseUrl/player'),
      headers: _getHeaders(),
      body: jsonEncode(payload),
    );

    if (res.statusCode == 200) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final manifest = parsePlayerManifest(videoId, json);
      if (_cipherEngine != null && _cipherEngine!.isReady) {
        // Resolve cipher signatures on streams if needed
        final resolvedVideo = await Future.wait(manifest.videoStreams.map((s) async {
          final url = await _cipherEngine!.resolveStreamUrl(s.url);
          return StreamFormat(
            itag: s.itag,
            url: url,
            mimeType: s.mimeType,
            width: s.width,
            height: s.height,
            qualityLabel: s.qualityLabel,
            bitrate: s.bitrate,
          );
        }));
        final resolvedAudio = await Future.wait(manifest.audioStreams.map((s) async {
          final url = await _cipherEngine!.resolveStreamUrl(s.url);
          return StreamFormat(
            itag: s.itag,
            url: url,
            mimeType: s.mimeType,
            bitrate: s.bitrate,
            audioTrack: s.audioTrack,
          );
        }));
        return StreamManifest(
          videoId: videoId,
          videoStreams: resolvedVideo,
          audioStreams: resolvedAudio,
          progressiveStreams: manifest.progressiveStreams,
        );
      }
      return manifest;
    }
    throw Exception('Failed to load video player: HTTP ${res.statusCode}');
  }

  // Search videos
  Future<List<VideoItem>> search(String query, {String? continuation}) async {
    final payload = InnertubeContext.buildAndroidPayload(additional: {
      'query': query,
      if (continuation != null) 'continuation': continuation,
    });

    final res = await _httpClient.post(
      Uri.parse('$baseUrl/search'),
      headers: _getHeaders(),
      body: jsonEncode(payload),
    );

    if (res.statusCode == 200) {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final List<VideoItem> items = [];
      try {
        final contents = json['contents']?['sectionListRenderer']?['contents'] as List?;
        if (contents != null) {
          for (final section in contents) {
            final itemSection = section['itemSectionRenderer']?['contents'] as List?;
            if (itemSection != null) {
              for (final item in itemSection) {
                if (item.containsKey('videoRenderer')) {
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
          'https://suggestqueries-clients6.youtube.com/complete/search?client=youtube&hl=vi&gl=VN&q=${Uri.encodeComponent(query)}&ds=yt');
      final res = await _httpClient.get(url);
      if (res.statusCode == 200) {
        // Response format: window.google.ac.h(["query",[["sugg1",0],["sugg2",0]...]])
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
}
