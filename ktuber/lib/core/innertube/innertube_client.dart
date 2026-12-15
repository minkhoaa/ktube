import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;
import '../cipher/cipher_engine.dart';
import 'innertube_context.dart';
import 'models/video_item.dart';
import 'models/subscribed_channel.dart';
import 'models/stream_manifest.dart';
import 'models/caption_track.dart';
import 'models/live_chat_item.dart';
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
import 'endpoints/live_chat_endpoint.dart';

final Converter<List<int>, Object?> _fusedUtf8JsonDecoder = utf8.decoder.fuse(
  const JsonDecoder(),
);

/// Top-level isolate-safe decoder using fused UTF-8 -> JSON decoding.
/// Automatically decompresses raw gzip bytes if not already decompressed.
Map<String, dynamic> _decodeJsonMapSync(Uint8List bytes) {
  if (bytes.isEmpty) return const <String, dynamic>{};
  List<int> input = bytes;
  if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
    input = gzip.decode(bytes);
  }
  final decoded = _fusedUtf8JsonDecoder.convert(input);
  if (decoded is Map<String, dynamic>) {
    return decoded;
  }
  if (decoded is Map) {
    return Map<String, dynamic>.from(decoded);
  }
  return const <String, dynamic>{};
}

class InnertubeClient {
  static const String baseUrl = InnertubeContext.baseUrl;
  static const int maxManifestCacheSize = 50;
  static const int isolateDecodeThresholdBytes = 150 * 1024;
  static const int isolateGzipDecodeThresholdBytes = 40 * 1024;
  static const Duration expirySafetyMargin =
      StreamManifest.defaultExpirySafetyMargin;
  static const Duration defaultManifestTtl = Duration(minutes: 45);

  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final CipherEngine? _cipherEngine;
  final DateTime Function() _clock;
  final int _maxCacheSize;

  final LinkedHashMap<String, StreamManifest> _manifestCache = LinkedHashMap();
  final Map<String, Future<StreamManifest>> _inFlightManifests = {};
  int _cacheEpoch = 0;

  String? _sessionCookie;
  String? _authorizationHeader;
  String? _visitorData;

  InnertubeClient({
    http.Client? httpClient,
    CipherEngine? cipherEngine,
    DateTime Function()? clock,
    int maxCacheSize = maxManifestCacheSize,
  }) : _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _cipherEngine = cipherEngine,
       _clock = clock ?? DateTime.now,
       _maxCacheSize = maxCacheSize > 0 ? maxCacheSize : maxManifestCacheSize;

  /// Exposes synchronous fused UTF-8 + JSON decoding for diagnostics & testing.
  static Map<String, dynamic> decodeJsonBytesSync(List<int> bytes) {
    final uint8 = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    return _decodeJsonMapSync(uint8);
  }

  Future<Map<String, dynamic>> _decodeResponseJson(Uint8List bodyBytes) async {
    if (bodyBytes.isEmpty) return const <String, dynamic>{};
    final isGzip =
        bodyBytes.length >= 2 && bodyBytes[0] == 0x1f && bodyBytes[1] == 0x8b;
    final threshold =
        isGzip ? isolateGzipDecodeThresholdBytes : isolateDecodeThresholdBytes;
    if (bodyBytes.length > threshold) {
      return Isolate.run(() => _decodeJsonMapSync(bodyBytes));
    }
    return _decodeJsonMapSync(bodyBytes);
  }

  void setAuthCredentials({String? cookie, String? authorization}) {
    _sessionCookie = cookie;
    _authorizationHeader = authorization;
  }

  void setVisitorData(String? visitorData) {
    _visitorData = visitorData;
  }

  String? get visitorData => _visitorData;

  bool get isAuthenticated =>
      (_sessionCookie?.isNotEmpty ?? false) ||
      (_authorizationHeader?.isNotEmpty ?? false);

  int get manifestCacheLength => _manifestCache.length;

  /// Clears cached stream manifests (e.g. on Wi-Fi <-> 4G network change to
  /// avoid IP-bound 403 errors). In-flight requests started prior to this call
  /// will not repopulate the cache when they finish.
  void clearCache() {
    _cacheEpoch++;
    _manifestCache.clear();
    _inFlightManifests.clear();
  }

  void dispose() {
    clearCache();
    _inFlightManifests.clear();
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  Map<String, String> _getHeaders(InnertubeClientType clientType) {
    return InnertubeContext.buildHeadersFor(
      clientType,
      cookie: _sessionCookie,
      authorization: _authorizationHeader,
      visitorData: _visitorData,
    );
  }

  void _captureVisitorData(Map<String, dynamic> json) {
    final vd = json['responseContext']?['visitorData'] as String?;
    if (vd != null && vd.isNotEmpty) {
      _visitorData = vd;
    }
  }

  Future<bool> subscribeChannel(String channelId) =>
      _setChannelSubscription('subscribe', channelId);

  Future<bool> unsubscribeChannel(String channelId) =>
      _setChannelSubscription('unsubscribe', channelId);

  Future<List<SubscribedChannel>> fetchSubscribedChannels() async {
    if (!isAuthenticated) return [];
    final payload = InnertubeContext.buildWebPayload(
      additional: {'browseId': 'FEsubscriptions'},
      visitorData: _visitorData,
    );
    final response = await _httpClient.post(
      InnertubeContext.endpointUri('browse'),
      headers: _getHeaders(InnertubeClientType.web),
      body: jsonEncode(payload),
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to load subscribed channels');
    }
    final json = await _decodeResponseJson(response.bodyBytes);
    _captureVisitorData(json);
    return _parseSubscribedChannels(json);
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
                ? (thumbnails.last as Map)['url'] as String?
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
    final payload = InnertubeContext.buildWebPayload(
      additional: {
        'channelIds': [channelId],
      },
      visitorData: _visitorData,
    );
    final response = await _httpClient.post(
      InnertubeContext.endpointUri('subscription/$action'),
      headers: _getHeaders(InnertubeClientType.web),
      body: jsonEncode(payload),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  // Parses browse JSON from /browse endpoint (supports both videoRenderer & lockupViewModel)
  List<VideoItem> parseBrowseFeed(Map<String, dynamic> json) {
    final List<VideoItem> items = [];
    final Set<String> seenIds = {};
    try {
      final contents = json['contents'];
      if (contents is Map) {
        if (contents.containsKey('twoColumnBrowseResultsRenderer')) {
          final tabs =
              contents['twoColumnBrowseResultsRenderer']?['tabs'] as List?;
          if (tabs != null) {
            for (final tab in tabs) {
              if (tab is! Map) continue;
              final tabRenderer = tab['tabRenderer'];
              if (tabRenderer is Map && tabRenderer['content'] is Map) {
                _extractFromContainer(
                  Map<String, dynamic>.from(tabRenderer['content'] as Map),
                  items,
                  seenIds,
                );
              }
            }
          }
        }

        if (contents.containsKey('singleColumnBrowseResultsRenderer')) {
          final tabs =
              contents['singleColumnBrowseResultsRenderer']?['tabs'] as List?;
          if (tabs != null) {
            for (final tab in tabs) {
              if (tab is! Map) continue;
              final tabRenderer = tab['tabRenderer'];
              if (tabRenderer is Map && tabRenderer['content'] is Map) {
                _extractFromContainer(
                  Map<String, dynamic>.from(tabRenderer['content'] as Map),
                  items,
                  seenIds,
                );
              }
            }
          }
        }
      }

      // Continuation append actions for /browse pagination
      final actions = json['onResponseReceivedActions'] as List?;
      if (actions != null) {
        for (final action in actions) {
          if (action is! Map) continue;
          final contItems =
              action['appendContinuationItemsAction']?['continuationItems']
                  as List?;
          if (contItems != null) {
            _extractFromRichGridItems(contItems, items, seenIds);
          }
        }
      }
    } catch (_) {}
    return items;
  }

  void _extractFromContainer(
    Map<String, dynamic> container,
    List<VideoItem> items,
    Set<String> seenIds,
  ) {
    if (container.containsKey('richGridRenderer')) {
      final contents = container['richGridRenderer']?['contents'] as List?;
      if (contents != null) {
        _extractFromRichGridItems(contents, items, seenIds);
      }
    } else if (container.containsKey('sectionListRenderer')) {
      final contents = container['sectionListRenderer']?['contents'] as List?;
      if (contents != null) {
        for (final section in contents) {
          if (section is Map && section['itemSectionRenderer'] is Map) {
            final subContents =
                (section['itemSectionRenderer'] as Map)['contents'] as List?;
            if (subContents != null) {
              for (final subItem in subContents) {
                _tryAddVideoFromContent(subItem, items, seenIds);
              }
            }
          }
        }
      }
    }
  }

  void _extractFromRichGridItems(
    List<dynamic> contents,
    List<VideoItem> items,
    Set<String> seenIds,
  ) {
    for (final item in contents) {
      if (item is! Map) continue;
      if (item['richItemRenderer'] is Map) {
        final content = (item['richItemRenderer'] as Map)['content'];
        _tryAddVideoFromContent(content, items, seenIds);
      } else if (item['richSectionRenderer'] is Map) {
        final shelfContents =
            (item['richSectionRenderer'] as Map)['content']?['richShelfRenderer']?['contents']
                as List?;
        if (shelfContents != null) {
          _extractFromRichGridItems(shelfContents, items, seenIds);
        }
      } else {
        _tryAddVideoFromContent(item, items, seenIds);
      }
    }
  }

  void _tryAddVideoFromContent(
    dynamic node,
    List<VideoItem> items,
    Set<String> seenIds,
  ) {
    if (node is! Map) return;
    if (node['videoRenderer'] is Map) {
      final video = VideoItem.fromRenderer(
        Map<String, dynamic>.from(node['videoRenderer'] as Map),
      );
      if (video.id.isNotEmpty && seenIds.add(video.id)) {
        items.add(video);
      }
    } else if (node['gridVideoRenderer'] is Map) {
      final video = VideoItem.fromRenderer(
        Map<String, dynamic>.from(node['gridVideoRenderer'] as Map),
      );
      if (video.id.isNotEmpty && seenIds.add(video.id)) {
        items.add(video);
      }
    } else if (node['lockupViewModel'] is Map) {
      final video = VideoItem.tryFromLockupViewModel(
        Map<String, dynamic>.from(node['lockupViewModel'] as Map),
      );
      if (video != null && video.id.isNotEmpty && seenIds.add(video.id)) {
        items.add(video);
      }
    } else if (node['shelfRenderer'] is Map) {
      final shelfContent = (node['shelfRenderer'] as Map)['content'] as Map?;
      final list =
          (shelfContent?['horizontalListRenderer']?['items'] ??
                  shelfContent?['expandedShelfContentsRenderer']?['items'] ??
                  shelfContent?['gridRenderer']?['items'])
              as List?;
      if (list != null) {
        for (final entry in list) {
          _tryAddVideoFromContent(entry, items, seenIds);
        }
      }
    }
  }

  // Parses player response JSON from /player endpoint
  StreamManifest parsePlayerManifest(
    String videoId,
    Map<String, dynamic> json, {
    String? clientUsed,
  }) {
    final List<StreamFormat> videoStreams = [];
    final List<StreamFormat> audioStreams = [];
    final List<StreamFormat> progressiveStreams = [];

    String? hlsManifestUrl;
    String? dashManifestUrl;
    String? serverAbrStreamingUrl;

    final rawStreamingData = json['streamingData'];
    if (rawStreamingData is Map) {
      final streamingData = Map<String, dynamic>.from(rawStreamingData);
      hlsManifestUrl = streamingData['hlsManifestUrl'] as String?;
      dashManifestUrl = streamingData['dashManifestUrl'] as String?;
      serverAbrStreamingUrl = streamingData['serverAbrStreamingUrl'] as String?;

      final adaptiveFormats = streamingData['adaptiveFormats'];
      if (adaptiveFormats is List) {
        for (final f in adaptiveFormats) {
          if (f is Map) {
            final format = StreamFormat.fromJson(Map<String, dynamic>.from(f));
            if (format.isVideo) {
              videoStreams.add(format);
            } else if (format.isAudio) {
              audioStreams.add(format);
            }
          }
        }
      }

      final formats = streamingData['formats'];
      if (formats is List) {
        for (final f in formats) {
          if (f is Map) {
            progressiveStreams.add(
              StreamFormat.fromJson(Map<String, dynamic>.from(f)),
            );
          }
        }
      }
    }

    // Video metadata (title, duration, live flag)
    final videoDetails = json['videoDetails'] as Map?;
    final title = videoDetails?['title'] as String?;
    final isLive = videoDetails?['isLiveContent'] == true &&
        (videoDetails?['isLive'] == true ||
            (hlsManifestUrl != null && videoStreams.isEmpty));
    int? approxDurationMs;
    final lengthSecondsRaw = videoDetails?['lengthSeconds'];
    if (lengthSecondsRaw != null) {
      final secs = int.tryParse(lengthSecondsRaw.toString());
      if (secs != null && secs > 0) {
        approxDurationMs = secs * 1000;
      }
    }
    if (approxDurationMs == null) {
      for (final f in [...videoStreams, ...audioStreams, ...progressiveStreams]) {
        if (f.approxDurationMs != null && f.approxDurationMs! > 0) {
          approxDurationMs = f.approxDurationMs;
          break;
        }
      }
    }

    // Caption tracks directly from /player (deduplicated by languageCode + isAutoGenerated)
    final rawTracks =
        (((json['captions'] as Map?)?['playerCaptionsTracklistRenderer']
                as Map?)?['captionTracks']
            as List?) ??
        const [];
    final seenCaptions = <String>{};
    final captionTracks = <CaptionTrack>[];
    for (final raw in rawTracks) {
      if (raw is! Map) continue;
      final track = CaptionTrack.fromJson(Map<String, dynamic>.from(raw));
      final dedupKey = '${track.languageCode}_${track.isAutoGenerated}';
      if (track.url.isNotEmpty && seenCaptions.add(dedupKey)) {
        captionTracks.add(track);
      }
    }

    final now = _clock().toUtc();
    final extractedExpiry = StreamManifest.extractEarliestExpiry([
      ...videoStreams,
      ...audioStreams,
      ...progressiveStreams,
    ]);
    final expiresAt = extractedExpiry ?? now.add(defaultManifestTtl);

    return StreamManifest(
      videoId: videoId,
      title: title,
      approxDurationMs: approxDurationMs,
      isLive: isLive,
      clientUsed: clientUsed,
      hlsManifestUrl: hlsManifestUrl,
      dashManifestUrl: dashManifestUrl,
      serverAbrStreamingUrl: serverAbrStreamingUrl,
      videoStreams: videoStreams,
      audioStreams: audioStreams,
      progressiveStreams: progressiveStreams,
      captionTracks: captionTracks,
      fetchedAt: now,
      expiresAt: expiresAt,
    );
  }

  // Fetch Home Feed using matching WEB payload + WEB headers
  Future<List<VideoItem>> getHomeFeed({String? continuation}) async {
    try {
      final hasContinuation = continuation != null && continuation.isNotEmpty;
      final payload = InnertubeContext.buildWebPayload(
        additional:
            hasContinuation
                ? {'continuation': continuation}
                : {'browseId': 'FEwhat_to_watch'},
        visitorData: _visitorData,
      );
      final res = await _httpClient.post(
        InnertubeContext.endpointUri('browse'),
        headers: _getHeaders(InnertubeClientType.web),
        body: jsonEncode(payload),
      );
      if (res.statusCode == 200) {
        final json = await _decodeResponseJson(res.bodyBytes);
        _captureVisitorData(json);
        final items = parseBrowseFeed(json);
        if (items.isNotEmpty) return items;
      }
    } catch (_) {}
    return search('thịnh hành việt nam', continuation: continuation);
  }

  /// Fetch Player Manifest via direct `/player?prettyPrint=false` waterfall:
  /// `IOS 20.10.4` -> `ANDROID 20.10.38` -> `ANDROID_VR 1.65.10`.
  /// Uses LRU (50 entries) + `expire=` TTL (minus 15 min) + single-flight dedup.
  Future<StreamManifest> getPlayerManifest(String videoId) {
    return getPlayerManifestWithOptions(videoId);
  }

  Future<StreamManifest> getPlayerManifestWithOptions(
    String videoId, {
    bool isShort = false,
    bool forceRefresh = false,
  }) async {
    final cleanedId = videoId.trim();
    if (cleanedId.isEmpty) {
      throw ArgumentError('videoId must not be empty');
    }
    final cacheKey = isShort ? '$cleanedId#short' : cleanedId;

    // 1. Check LRU + TTL cache (expire - 15 min)
    if (!forceRefresh) {
      final cached = _getCachedManifest(cacheKey);
      if (cached != null) return cached;
    }

    // 2. Single-flight in-flight deduplication
    if (!forceRefresh && _inFlightManifests.containsKey(cacheKey)) {
      return _inFlightManifests[cacheKey]!;
    }

    final epoch = _cacheEpoch;
    final future = _fetchPlayerManifestWaterfall(
      cleanedId,
      isShort: isShort,
    ).then((manifest) {
      if (epoch == _cacheEpoch) {
        _putCachedManifest(cacheKey, manifest);
      }
      return manifest;
    });

    _inFlightManifests[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightManifests[cacheKey], future)) {
        _inFlightManifests.remove(cacheKey);
      }
    }
  }

  StreamManifest? _getCachedManifest(String cacheKey) {
    final cached = _manifestCache[cacheKey];
    if (cached == null) return null;
    if (cached.isExpiredAt(_clock(), safetyMargin: expirySafetyMargin)) {
      _manifestCache.remove(cacheKey);
      return null;
    }
    // Promote to most-recently-used
    _manifestCache.remove(cacheKey);
    _manifestCache[cacheKey] = cached;
    return cached;
  }

  void _putCachedManifest(String cacheKey, StreamManifest manifest) {
    _manifestCache.remove(cacheKey);
    _manifestCache[cacheKey] = manifest;
    while (_manifestCache.length > _maxCacheSize) {
      _manifestCache.remove(_manifestCache.keys.first);
    }
  }

  Future<StreamManifest> _fetchPlayerManifestWaterfall(
    String videoId, {
    required bool isShort,
  }) async {
    final clients = isShort
        ? const [
            InnertubeClientType.androidVr,
            InnertubeClientType.android,
            InnertubeClientType.ios,
          ]
        : const [
            InnertubeClientType.ios,
            InnertubeClientType.android,
            InnertubeClientType.androidVr,
          ];

    Object? lastError;
    StreamManifest? fallbackLiveManifest;
    for (final clientType in clients) {
      try {
        final payload = InnertubeContext.buildPayloadFor(
          clientType,
          additional: {
            'videoId': videoId,
            'contentCheckOk': true,
            'racyCheckOk': true,
          },
          visitorData: _visitorData,
        );

        final res = await _httpClient.post(
          InnertubeContext.endpointUri('player'),
          headers: _getHeaders(clientType),
          body: jsonEncode(payload),
        );

        if (res.statusCode != 200) {
          lastError = Exception(
            'Player request failed (${InnertubeContext.clientLabel(clientType)}): HTTP ${res.statusCode}',
          );
          continue;
        }

        final json = await _decodeResponseJson(res.bodyBytes);
        _captureVisitorData(json);

        final playability = json['playabilityStatus'] as Map?;
        final playabilityStatus = playability?['status'] as String?;
        if (playabilityStatus != null && playabilityStatus != 'OK') {
          lastError = Exception(
            'Playability error (${InnertubeContext.clientLabel(clientType)}): '
            '$playabilityStatus ${playability?['reason'] ?? ''}',
          );
          continue;
        }

        var manifest = parsePlayerManifest(
          videoId,
          json,
          clientUsed: InnertubeContext.clientLabel(clientType),
        );

        if (!manifest.hasPlayableStreams) {
          lastError = Exception(
            'No playable streams (${InnertubeContext.clientLabel(clientType)})',
          );
          continue;
        }

        // IOS 20.10.4 returns live streams without HLS/DASH manifests; continue
        // waterfall to ANDROID 20.10.38 / ANDROID_VR 1.65.10 which provide both.
        final missingLiveManifest =
            manifest.isLive &&
            (manifest.hlsManifestUrl == null ||
                manifest.hlsManifestUrl!.isEmpty) &&
            (manifest.dashManifestUrl == null ||
                manifest.dashManifestUrl!.isEmpty);
        if (missingLiveManifest) {
          fallbackLiveManifest ??= manifest;
          lastError = Exception(
            'Live stream missing HLS/DASH (${InnertubeContext.clientLabel(clientType)})',
          );
          continue;
        }

        if (_cipherEngine != null && _cipherEngine.isReady) {
          manifest = await _resolveManifestWithCipher(manifest);
        }

        return manifest;
      } catch (e) {
        lastError = e;
      }
    }

    if (fallbackLiveManifest != null) {
      if (_cipherEngine != null && _cipherEngine.isReady) {
        return _resolveManifestWithCipher(fallbackLiveManifest);
      }
      return fallbackLiveManifest;
    }

    throw Exception(
      'Failed to load video player for $videoId: ${lastError ?? 'all clients failed'}',
    );
  }

  Future<StreamManifest> _resolveManifestWithCipher(
    StreamManifest manifest,
  ) async {
    final engine = _cipherEngine!;
    final resolvedVideo = await Future.wait(
      manifest.videoStreams.map((s) async {
        final url = await engine.resolveStreamUrl(s.url);
        return s.copyWith(url: url);
      }),
    );
    final resolvedAudio = await Future.wait(
      manifest.audioStreams.map((s) async {
        final url = await engine.resolveStreamUrl(s.url);
        return s.copyWith(url: url);
      }),
    );
    final resolvedProgressive = await Future.wait(
      manifest.progressiveStreams.map((s) async {
        final url = await engine.resolveStreamUrl(s.url);
        return s.copyWith(url: url);
      }),
    );
    return StreamManifest(
      videoId: manifest.videoId,
      title: manifest.title,
      approxDurationMs: manifest.approxDurationMs,
      isLive: manifest.isLive,
      clientUsed: manifest.clientUsed,
      hlsManifestUrl: manifest.hlsManifestUrl,
      dashManifestUrl: manifest.dashManifestUrl,
      serverAbrStreamingUrl: manifest.serverAbrStreamingUrl,
      videoStreams: resolvedVideo,
      audioStreams: resolvedAudio,
      progressiveStreams: resolvedProgressive,
      captionTracks: manifest.captionTracks,
      fetchedAt: manifest.fetchedAt,
      expiresAt: manifest.expiresAt,
    );
  }

  Future<List<CaptionLine>> fetchCaptionLines(String url) async {
    final response = await _httpClient.get(
      Uri.parse(url),
      headers: _getHeaders(InnertubeClientType.web),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Failed to load captions');
    }
    final bytes = response.bodyBytes;
    if (bytes.length >= 32 * 1024 ||
        (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b)) {
      return compute(_decodeCaptions, bytes);
    }
    return _decodeCaptions(bytes);
  }

  static List<CaptionLine> _decodeCaptions(Uint8List bytes) {
    final text = (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b)
        ? utf8.decode(gzip.decode(bytes), allowMalformed: true)
        : utf8.decode(bytes, allowMalformed: true);
    return CaptionLine.parse(text);
  }

  Future<List<CaptionLine>> fetchCaptions(String url) => fetchCaptionLines(url);

  // Get Related Videos via lightweight WEB /next (~476 KB)
  Future<List<VideoItem>> getRelatedVideos(String videoId) async {
    final watchNext = await fetchWatchNext(videoId);
    return watchNext.relatedVideos;
  }

  // Search videos via direct WEB /search?prettyPrint=false
  Future<List<VideoItem>> search(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    if (query.trim().isEmpty) return [];
    final paramStr = filter?.toParamString();

    final payload = InnertubeContext.buildWebPayload(
      additional: {
        'query': query,
        if (paramStr != null && paramStr.isNotEmpty) 'params': paramStr,
        'continuation': ?continuation,
      },
      visitorData: _visitorData,
    );

    final res = await _httpClient.post(
      InnertubeContext.endpointUri('search'),
      headers: _getHeaders(InnertubeClientType.web),
      body: jsonEncode(payload),
    );

    if (res.statusCode == 200) {
      final json = await _decodeResponseJson(res.bodyBytes);
      _captureVisitorData(json);
      return _parseSearchResults(json);
    }
    return [];
  }

  List<VideoItem> _parseSearchResults(Map<String, dynamic> json) {
    final List<VideoItem> items = [];
    final Set<String> seenIds = {};
    try {
      List? sections;
      final rootContents = json['contents'];
      if (rootContents is Map) {
        if (rootContents.containsKey('twoColumnSearchResultsRenderer')) {
          sections =
              rootContents['twoColumnSearchResultsRenderer']?['primaryContents']?['sectionListRenderer']?['contents']
                  as List?;
        } else if (rootContents.containsKey('sectionListRenderer')) {
          sections =
              rootContents['sectionListRenderer']?['contents'] as List?;
        }
      }

      if (sections != null) {
        for (final section in sections) {
          if (section is! Map) continue;
          final itemSection =
              section['itemSectionRenderer']?['contents'] as List?;
          if (itemSection != null) {
            for (final item in itemSection) {
              _tryAddVideoFromContent(item, items, seenIds);
            }
          }
        }
      }

      // Continuation append actions
      final commands = json['onResponseReceivedCommands'] as List?;
      if (commands != null) {
        for (final cmd in commands) {
          if (cmd is! Map) continue;
          final contItems =
              cmd['appendContinuationItemsAction']?['continuationItems']
                  as List?;
          if (contItems != null) {
            for (final section in contItems) {
              if (section is! Map) continue;
              final itemSection =
                  section['itemSectionRenderer']?['contents'] as List?;
              if (itemSection != null) {
                for (final item in itemSection) {
                  _tryAddVideoFromContent(item, items, seenIds);
                }
              }
            }
          }
        }
      }
    } catch (_) {}
    return items;
  }

  // Live search suggestions (explicit UTF-8 output + gzip & charset handling)
  Future<List<String>> getSearchSuggestions(String query) async {
    if (query.trim().isEmpty) return [];
    try {
      final url = Uri.parse(
        'https://suggestqueries-clients6.youtube.com/complete/search?client=youtube&hl=vi&gl=VN&ie=utf-8&oe=utf-8&q=${Uri.encodeComponent(query)}&ds=yt',
      );
      final res = await _httpClient.get(
        url,
        headers: const {'Accept-Encoding': 'gzip'},
      );
      if (res.statusCode == 200) {
        final rawBytes = res.bodyBytes;
        final decodedBytes =
            (rawBytes.length >= 2 && rawBytes[0] == 0x1f && rawBytes[1] == 0x8b)
                ? gzip.decode(rawBytes)
                : rawBytes;
        final contentType = (res.headers['content-type'] ?? '').toLowerCase();
        final body =
            (contentType.contains('iso-8859-1') || contentType.contains('latin1'))
                ? latin1.decode(decodedBytes)
                : utf8.decode(decodedBytes, allowMalformed: true);
        final start = body.indexOf('[');
        final end = body.lastIndexOf(']');
        if (start != -1 && end != -1 && end > start) {
          final jsonArr = jsonDecode(body.substring(start, end + 1)) as List;
          if (jsonArr.length > 1 && jsonArr[1] is List) {
            return (jsonArr[1] as List)
                .whereType<List>()
                .where((e) => e.isNotEmpty)
                .map((e) => e[0].toString())
                .toList();
          }
        }
      }
    } catch (_) {}
    return [];
  }

  // Fetch Watch Next details via WEB client (~476 KB vs 12.6 MB Android!)
  Future<WatchNextResponse> fetchWatchNext(String videoId) async {
    final payload = InnertubeContext.buildWebPayload(
      additional: {'videoId': videoId},
      visitorData: _visitorData,
    );

    try {
      final res = await _httpClient.post(
        InnertubeContext.endpointUri('next'),
        headers: _getHeaders(InnertubeClientType.web),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = await _decodeResponseJson(res.bodyBytes);
        _captureVisitorData(json);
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

  // Fetch Comments using WEB continuation token
  Future<List<CommentThread>> fetchComments(String continuationToken) async {
    final payload = InnertubeContext.buildWebPayload(
      additional: {'continuation': continuationToken},
      visitorData: _visitorData,
    );

    try {
      final res = await _httpClient.post(
        InnertubeContext.endpointUri('next'),
        headers: _getHeaders(InnertubeClientType.web),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = await _decodeResponseJson(res.bodyBytes);
        _captureVisitorData(json);
        return NextEndpoint.parseCommentsJson(json);
      }
    } catch (_) {}

    return [];
  }

  Future<String> _resolveHandle(String handle) async {
    final response = await _httpClient.post(
      InnertubeContext.endpointUri('navigation/resolve_url'),
      headers: _getHeaders(InnertubeClientType.web),
      body: jsonEncode(InnertubeContext.buildWebPayload(
        additional: {'url': 'https://www.youtube.com/$handle'},
        visitorData: _visitorData,
      )),
    );
    final json = await _decodeResponseJson(response.bodyBytes);
    final id = json['endpoint']?['browseEndpoint']?['browseId'];
    if (id is! String || !id.startsWith('UC')) {
      throw const FormatException('Unknown channel handle');
    }
    return id;
  }

  // Fetch Channel Details via WEB /browse
  Future<ChannelDetail> fetchChannel(String channelId) async {
    if (channelId.startsWith('@')) channelId = await _resolveHandle(channelId);
    final payload = InnertubeContext.buildWebPayload(
      additional: {'browseId': channelId},
      visitorData: _visitorData,
    );

    try {
      final res = await _httpClient.post(
        InnertubeContext.endpointUri('browse'),
        headers: _getHeaders(InnertubeClientType.web),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = await _decodeResponseJson(res.bodyBytes);
        _captureVisitorData(json);
        final header = ChannelEndpoint.parseChannelHeader(json);
        final videos = ChannelEndpoint.parseChannelVideos(json);
        return header.copyWith(uploadVideos: videos);
      }
    } catch (_) {}

    return ChannelDetail(channelId: channelId, title: '');
  }

  // Fetch Playlist Details via WEB /browse
  Future<PlaylistDetail> fetchPlaylist(String playlistId) async {
    final browseId = playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
    final payload = InnertubeContext.buildWebPayload(
      additional: {'browseId': browseId},
      visitorData: _visitorData,
    );

    try {
      final res = await _httpClient.post(
        InnertubeContext.endpointUri('browse'),
        headers: _getHeaders(InnertubeClientType.web),
        body: jsonEncode(payload),
      );

      if (res.statusCode == 200) {
        final json = await _decodeResponseJson(res.bodyBytes);
        _captureVisitorData(json);
        return PlaylistEndpoint.parsePlaylistJson(json, playlistId);
      }
    } catch (_) {}

    return PlaylistDetail(id: playlistId, title: '', author: '');
  }

  // Fetch Shorts Feed directly via WEB /search #shorts (avoids guaranteed HTTP 400
  // on deprecated browseId=FEshorts and uses zero YoutubeExplode instances).
  Future<List<ShortsItem>> fetchShortsFeed({String? continuation}) async {
    try {
      final hasContinuation = continuation != null && continuation.isNotEmpty;
      final searchPayload = InnertubeContext.buildWebPayload(
        additional:
            hasContinuation
                ? {'continuation': continuation}
                : {'query': '#shorts'},
        visitorData: _visitorData,
      );
      final sRes = await _httpClient.post(
        InnertubeContext.endpointUri('search'),
        headers: _getHeaders(InnertubeClientType.web),
        body: jsonEncode(searchPayload),
      );
      if (sRes.statusCode == 200) {
        final json = await _decodeResponseJson(sRes.bodyBytes);
        _captureVisitorData(json);
        return ShortsEndpoint.parseShortsJson(json);
      }
    } catch (_) {}

    return [];
  }

  // Fetch Live Chat messages via WEB /live_chat/get_live_chat
  Future<LiveChatResponse> fetchLiveChat(String continuationToken) async {
    if (continuationToken.isEmpty) {
      return const LiveChatResponse(messages: []);
    }

    final payload = InnertubeContext.buildWebPayload(
      additional: {'continuation': continuationToken},
      visitorData: _visitorData,
    );

    final res = await _httpClient
        .post(
          InnertubeContext.endpointUri('live_chat/get_live_chat'),
          headers: _getHeaders(InnertubeClientType.web),
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 20));
    // A failed poll is retryable; a successful page without a token is final.
    if (res.statusCode != 200) {
      throw HttpException('Live chat HTTP ${res.statusCode}');
    }
    return LiveChatEndpoint.parse(await _decodeResponseJson(res.bodyBytes));
  }
}
