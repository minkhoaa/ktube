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
import 'models/paged_result.dart';
import 'models/search_result_item.dart';
import 'endpoints/discovery_endpoint.dart';
import 'models/subscribed_channel.dart';
import 'models/stream_manifest.dart';
import 'models/caption_track.dart';
import 'models/live_chat_item.dart';
import 'models/watch_next_response.dart';
import '../storage/sapisid_hasher.dart';
import 'endpoints/account_endpoint.dart';
import 'endpoints/comments_endpoint.dart';
import 'endpoints/history_endpoint.dart';
import 'endpoints/user_library_endpoint.dart';
import 'models/channel_detail.dart';
import 'models/playlist_detail.dart';
import 'models/shorts_item.dart';
import 'models/search_filter.dart';
import 'endpoints/next_endpoint.dart';
import 'endpoints/channel_endpoint.dart';
import 'endpoints/playlist_endpoint.dart';
import 'endpoints/shorts_endpoint.dart';
import 'endpoints/live_chat_endpoint.dart';
import 'playback_history_reporter.dart';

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

enum VideoRating { like, dislike, removelike }

class InnertubeHttpException extends HttpException {
  final int statusCode;

  const InnertubeHttpException(String path, this.statusCode)
    : super('InnerTube /$path HTTP $statusCode');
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
  int _profileRevision = InnertubeContext.defaultProfileRevision;

  String? _sessionCookie;
  String? _sapisid;
  String? _pageId;
  String? _visitorData;
  Future<bool> Function()? _onSessionExpiredRefresh;

  int get profileRevision => _profileRevision;
  String? get activePageId => _pageId;

  /// Registers a callback invoked when an authenticated request receives
  /// [SessionExpired], allowing silent cookie refresh and a single retry.
  void setSessionExpiredRefresher(Future<bool> Function()? refresher) {
    _onSessionExpiredRefresh = refresher;
  }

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
    final threshold = isGzip
        ? isolateGzipDecodeThresholdBytes
        : isolateDecodeThresholdBytes;
    if (bodyBytes.length > threshold) {
      return Isolate.run(() => _decodeJsonMapSync(bodyBytes));
    }
    return _decodeJsonMapSync(bodyBytes);
  }

  void setAuthCredentials({String? cookie, String? sapisid, String? pageId}) {
    _sessionCookie = cookie;
    _sapisid = sapisid;
    _pageId = (pageId != null && pageId.isNotEmpty) ? pageId : null;
    _visitorData = null;
    bumpProfileRevision(clearVisitorData: false);
  }

  /// Advances client metadata profile ownership revision and invalidates
  /// dependent manifest/in-flight metadata caches (W3.6).
  int bumpProfileRevision({bool clearVisitorData = true}) {
    _profileRevision++;
    if (clearVisitorData) {
      _visitorData = null;
    }
    clearCache();
    return _profileRevision;
  }

  String? _authorization(String? key) => key == null || key.isEmpty
      ? null
      : SapisidHasher.generateHeader(
          sapisid: key,
          timestampSeconds: _clock().millisecondsSinceEpoch ~/ 1000,
        );

  Future<AccountProfile> fetchAccountMenu({
    required String cookie,
    required String sapisid,
    String? pageId,
  }) async => AccountEndpoint.parse(
    await _web(
      'account/account_menu',
      {},
      headers: InnertubeContext.buildWebHeaders(
        cookie: cookie,
        authorization: _authorization(sapisid),
        pageId: pageId,
      ),
      onBehalfOfUser: pageId,
      allowSessionRetry: false,
    ),
  );

  Future<List<AccountChannel>> fetchAccountsList({
    String? cookie,
    String? sapisid,
  }) async {
    final useCookie = cookie ?? _sessionCookie;
    final useSapisid = sapisid ?? _sapisid;
    if (useCookie == null ||
        useCookie.isEmpty ||
        useSapisid == null ||
        useSapisid.isEmpty) {
      return const [];
    }
    final json = await _web(
      'account/accounts_list',
      const {},
      headers: InnertubeContext.buildWebHeaders(
        cookie: useCookie,
        authorization: _authorization(useSapisid),
      ),
      allowSessionRetry: false,
    );
    return AccountEndpoint.parseAccountsList(json);
  }

  void setVisitorData(String? visitorData) {
    _visitorData = visitorData;
  }

  String? get visitorData => _visitorData;

  bool get isAuthenticated => _sessionCookie?.isNotEmpty == true;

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
      authorization: _authorization(_sapisid),
      visitorData: _visitorData,
      pageId: _pageId,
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

  static const _timeout = Duration(seconds: 20);

  Future<Json> _web(
    String path,
    Json data, {
    String gl = 'VN',
    String hl = 'vi',
    Map<String, String>? headers,
    String? onBehalfOfUser,
    bool allowSessionRetry = true,
  }) async {
    final effectiveOnBehalfOfUser = onBehalfOfUser ?? _pageId;
    final response = await _httpClient
        .post(
          InnertubeContext.endpointUri(path),
          headers: headers ?? _getHeaders(InnertubeClientType.web),
          body: jsonEncode(
            InnertubeContext.buildWebPayload(
              additional: data,
              visitorData: _visitorData,
              gl: gl,
              hl: hl,
              onBehalfOfUser: effectiveOnBehalfOfUser,
            ),
          ),
        )
        .timeout(_timeout);
    final authenticated = headers != null || isAuthenticated;
    if (authenticated &&
        (response.statusCode == 401 || response.statusCode == 403)) {
      if (allowSessionRetry &&
          headers == null &&
          _onSessionExpiredRefresh != null &&
          await _onSessionExpiredRefresh!()) {
        return _web(
          path,
          data,
          gl: gl,
          hl: hl,
          onBehalfOfUser: onBehalfOfUser,
          allowSessionRetry: false,
        );
      }
      throw const SessionExpired();
    }
    if (response.statusCode != 200) {
      throw InnertubeHttpException(path, response.statusCode);
    }
    final json = await _decodeResponseJson(response.bodyBytes);
    if (authenticated && json['error']?['status'] == 'UNAUTHENTICATED' ||
        (headers != null &&
            json['responseContext']?['mainAppWebResponseContext']?['loggedOut'] ==
                true)) {
      if (allowSessionRetry &&
          headers == null &&
          _onSessionExpiredRefresh != null &&
          await _onSessionExpiredRefresh!()) {
        return _web(
          path,
          data,
          gl: gl,
          hl: hl,
          onBehalfOfUser: onBehalfOfUser,
          allowSessionRetry: false,
        );
      }
      throw const SessionExpired();
    }
    if (json['alerts'] case List alerts) {
      for (final alert in alerts.whereType<Map>()) {
        final renderer =
            alert['alertRenderer'] ?? alert['alertWithButtonRenderer'];
        if (renderer?['type'] == 'ERROR') {
          throw StateError(
            'InnerTube /$path: ${DiscoveryEndpoint.label(renderer['text'])}',
          );
        }
      }
    }
    if (json['error'] != null || json.isEmpty) {
      throw FormatException(
        'InnerTube /$path: ${json['error']?['message'] ?? 'invalid response'}',
      );
    }
    if (headers == null) _captureVisitorData(json);
    return json;
  }

  Future<Json> _browse(
    String id, {
    String? params,
    String? continuation,
    String gl = 'VN',
  }) => _web(
    'browse',
    continuation?.isNotEmpty == true
        ? {'continuation': continuation}
        : {'browseId': id, 'params': ?params},
    gl: gl,
  );

  Future<List<SubscribedChannel>> fetchSubscribedChannels() async =>
      isAuthenticated ? (await getSubscriptionsFeedPage()).channels : [];

  /// Fetches one page of the user's complete subscribed channels list (`FEchannels`).
  Future<PagedResult<SubscribedChannel>> getSubscribedChannelsPage({
    String? continuation,
  }) async {
    if (!isAuthenticated) return const PagedResult(items: []);
    final response = await _browse('FEchannels', continuation: continuation);
    return UserLibraryEndpoint.parseSubscribedChannelsPage(response);
  }

  /// Paginates `FEchannels` (falling back to `/guide` when empty) to obtain all
  /// subscribed channels for the signed-in account.
  Future<List<SubscribedChannel>> fetchAllSubscribedChannels({
    int maxPages = 5,
  }) async {
    if (!isAuthenticated) return const [];
    final channels = <String, SubscribedChannel>{};
    String? token;
    final seenTokens = <String>{};
    for (var pageIndex = 0; pageIndex < maxPages; pageIndex++) {
      final page = await getSubscribedChannelsPage(continuation: token);
      for (final ch in page.items) {
        channels[ch.channelId] = ch;
      }
      final next = page.continuationToken;
      if (next == null || next.isEmpty || !seenTokens.add(next)) break;
      token = next;
    }
    if (channels.isEmpty) {
      try {
        final guide = await _web('guide', const {});
        final parsed = UserLibraryEndpoint.parseSubscribedChannelsPage(guide);
        for (final ch in parsed.items) {
          channels[ch.channelId] = ch;
        }
      } catch (_) {}
    }
    return channels.values.toList();
  }

  /// Fetches a page of the signed-in user's YouTube Watch History (`FEhistory`).
  Future<HistoryPageResult> getWatchHistoryPage({
    String? continuation,
    String? query,
    int initialOffsetIndex = 0,
  }) async {
    if (!isAuthenticated) return const HistoryPageResult();
    final response = await _web(
      'browse',
      continuation?.isNotEmpty == true
          ? {'continuation': continuation}
          : {
              'browseId': 'FEhistory',
              if (query != null && query.trim().isNotEmpty)
                'query': query.trim(),
            },
    );
    return HistoryEndpoint.parse(
      response,
      now: _clock(),
      initialOffsetIndex: initialOffsetIndex,
    );
  }

  /// Sends YouTube feedback tokens (`/feedback`) for actions such as removing
  /// a video from watch history, pausing/clearing history, or "Not interested".
  Future<void> sendFeedback(List<String> feedbackTokens) async {
    final tokens = feedbackTokens.where((t) => t.trim().isNotEmpty).toList();
    if (tokens.isEmpty) return;
    await _mutate('feedback', {'feedbackTokens': tokens});
  }

  /// Fetches the signed-in user's playlists from `FEplaylist_aggregation`,
  /// falling back to `FElibrary` on the first page if empty.
  Future<PagedResult<RemotePlaylistSummary>> fetchUserPlaylistsPage({
    String? continuation,
  }) async {
    if (!isAuthenticated) return const PagedResult(items: []);
    final response = await _browse(
      'FEplaylist_aggregation',
      continuation: continuation,
    );
    final page = UserLibraryEndpoint.parseUserPlaylistsPage(response);
    if (continuation == null && page.items.isEmpty) {
      try {
        final libResponse = await _browse('FElibrary');
        return UserLibraryEndpoint.parseUserPlaylistsPage(libResponse);
      } catch (_) {}
    }
    return page;
  }

  /// Creates a new playlist on the signed-in YouTube account and returns its
  /// remote playlist ID (e.g. `PL...`).
  Future<String> createRemotePlaylist(
    String title, {
    List<String> videoIds = const [],
    String privacyStatus = 'PRIVATE',
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw ArgumentError('Playlist title cannot be empty');
    }
    final json = await _mutate('playlist/create', {
      'title': cleanTitle,
      'privacyStatus': privacyStatus,
      if (videoIds.isNotEmpty) 'videoIds': videoIds,
    });
    final id = json['playlistId'] as String?;
    if (id == null || id.isEmpty) {
      throw StateError('YouTube did not return a playlistId.');
    }
    return id;
  }

  /// Deletes a user-owned playlist on YouTube.
  Future<void> deleteRemotePlaylist(String playlistId) async {
    await _mutate('playlist/delete', {'playlistId': playlistId});
  }

  /// Applies edit actions to a YouTube playlist (`WL` or `PL...`).
  Future<Json> editRemotePlaylist(
    String playlistId,
    List<Map<String, dynamic>> actions,
  ) async {
    if (actions.isEmpty) return const {};
    return _mutate('browse/edit_playlist', {
      'playlistId': playlistId,
      'actions': actions,
    });
  }

  Future<void> addVideoToRemotePlaylist(
    String playlistId,
    String videoId,
  ) async {
    await editRemotePlaylist(playlistId, [
      {'action': 'ACTION_ADD_VIDEO', 'addedVideoId': videoId},
    ]);
  }

  Future<void> removeVideoFromRemotePlaylist(
    String playlistId,
    String videoId, {
    String? setVideoId,
  }) async {
    await editRemotePlaylist(playlistId, [
      if (setVideoId != null && setVideoId.isNotEmpty)
        {'action': 'ACTION_REMOVE_VIDEO', 'setVideoId': setVideoId}
      else
        {
          'action': 'ACTION_REMOVE_VIDEO_BY_VIDEO_ID',
          'removedVideoId': videoId,
        },
    ]);
  }

  Future<void> renameRemotePlaylist(String playlistId, String newTitle) async {
    await editRemotePlaylist(playlistId, [
      {'action': 'ACTION_SET_PLAYLIST_NAME', 'playlistName': newTitle.trim()},
    ]);
  }

  Future<void> reorderRemotePlaylistVideo(
    String playlistId, {
    required String setVideoId,
    String? movedAfterSetVideoId,
  }) async {
    await editRemotePlaylist(playlistId, [
      {
        'action': 'ACTION_MOVE_VIDEO_AFTER',
        'setVideoId': setVideoId,
        if (movedAfterSetVideoId != null && movedAfterSetVideoId.isNotEmpty)
          'movedVideoIdSuccessor': movedAfterSetVideoId,
      },
    ]);
  }

  /// Fetches authenticated WEB `/player` tracking URLs (`playbackTracking`) so
  /// [PlaybackHistoryReporter] can report watch history & resume progress back
  /// to YouTube without affecting native Media3 playback sessions.
  Future<PlaybackTrackingInfo?> fetchPlaybackTracking(
    String videoId, {
    required String cpn,
  }) async {
    if (!isAuthenticated) return null;
    final json = await _web('player', {
      'videoId': videoId,
      'cpn': cpn,
      'contentCheckOk': true,
      'racyCheckOk': true,
    });
    final tracking = json['playbackTracking'];
    if (tracking is! Map) return null;
    final playbackUrl =
        tracking['videostatsPlaybackUrl']?['baseUrl'] as String?;
    final watchtimeUrl =
        tracking['videostatsWatchtimeUrl']?['baseUrl'] as String?;
    final lengthRaw = json['videoDetails']?['lengthSeconds'];
    final lengthSec = lengthRaw == null
        ? null
        : double.tryParse(lengthRaw.toString());
    return PlaybackTrackingInfo(
      videoId: videoId,
      cpn: cpn,
      playbackUrl: playbackUrl,
      watchtimeUrl: watchtimeUrl,
      lengthSeconds: lengthSec,
    );
  }

  Map<String, String> _trackingHeaders() => {
    'User-Agent': InnertubeContext.webUserAgent,
    'Origin': 'https://www.youtube.com',
    'Referer': 'https://www.youtube.com/',
    if (_sessionCookie != null && _sessionCookie!.isNotEmpty)
      'Cookie': _sessionCookie!,
  };

  Future<void> reportPlaybackStart({
    required String playbackUrl,
    required String cpn,
    required String videoId,
    double? lengthSeconds,
    double currentTimeSeconds = 0,
  }) async {
    if (!isAuthenticated || playbackUrl.isEmpty) return;
    final base = Uri.tryParse(playbackUrl);
    if (base == null || base.host.isEmpty) return;
    final params = <String, String>{
      ...base.queryParameters,
      'ns': 'yt',
      'el': 'detailpage',
      'cpn': cpn,
      'docid': videoId,
      'ver': '2',
      'c': 'WEB',
      'cver': InnertubeContext.webClientVersion,
      'cmt': currentTimeSeconds.toStringAsFixed(3),
      if (lengthSeconds != null && lengthSeconds > 0)
        'len': lengthSeconds.toStringAsFixed(3),
    };
    await _httpClient
        .get(base.replace(queryParameters: params), headers: _trackingHeaders())
        .timeout(_timeout);
  }

  Future<void> reportWatchtime({
    required String watchtimeUrl,
    required String cpn,
    required String videoId,
    required double startSeconds,
    required double endSeconds,
    double? lengthSeconds,
    String state = 'playing',
    bool isFinal = false,
  }) async {
    if (!isAuthenticated || watchtimeUrl.isEmpty) return;
    final base = Uri.tryParse(watchtimeUrl);
    if (base == null || base.host.isEmpty) return;
    final st = startSeconds.clamp(0.0, double.infinity);
    final et = endSeconds.clamp(st, double.infinity);
    final params = <String, String>{
      ...base.queryParameters,
      'ns': 'yt',
      'el': 'detailpage',
      'cpn': cpn,
      'docid': videoId,
      'ver': '2',
      'c': 'WEB',
      'cver': InnertubeContext.webClientVersion,
      'st': st.toStringAsFixed(3),
      'et': et.toStringAsFixed(3),
      'cmt': et.toStringAsFixed(3),
      'state': state,
      if (lengthSeconds != null && lengthSeconds > 0)
        'len': lengthSeconds.toStringAsFixed(3),
      if (isFinal) 'final': '1',
    };
    await _httpClient
        .get(base.replace(queryParameters: params), headers: _trackingHeaders())
        .timeout(_timeout);
  }

  Future<SubscriptionsPage> getSubscriptionsFeedPage({
    String? continuation,
  }) async {
    final response = await _browse(
      'FEsubscriptions',
      continuation: continuation,
    );
    final page = DiscoveryEndpoint.parse(response);
    return SubscriptionsPage(
      items: page.videos,
      continuationToken: page.continuationToken,
      channels: _parseSubscribedChannels(response),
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
            final title = DiscoveryEndpoint.label(channelRenderer['title']);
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
    final response = await _httpClient
        .post(
          InnertubeContext.endpointUri('subscription/$action'),
          headers: _getHeaders(InnertubeClientType.web),
          body: jsonEncode(payload),
        )
        .timeout(_timeout);
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  List<VideoItem> parseBrowseFeed(Json json) =>
      DiscoveryEndpoint.parse(json).videos;

  static const _homeSearchPrefix = 'ktuber:home-search:';
  static const _homeSeedPrefix = 'ktuber:home-seed:';
  static const _homeTopicPrefix = 'ktuber:home-topic:';
  static const _homeTopicNextPrefix = 'ktuber:home-topic-next:';
  static const _trendingSearchPrefix = 'ktuber:trend-search:';

  static const _vietnamDiscoveryQuery = 'video nổi bật việt nam hôm nay';

  static const _homeDiscoverySeeds = [
    _vietnamDiscoveryQuery,
    'nhạc trẻ việt nam mới nhất',
    'giải trí hài hước việt nam',
    'tin tức mới nhất hôm nay',
    'game việt nam hot',
    'công nghệ review mới nhất',
    'thể thao bóng đá hôm nay',
    'ẩm thực du lịch việt nam',
  ];

  static const _homeTopics = {
    'music': (label: 'Âm nhạc', query: 'nhạc trẻ việt nam mới nhất'),
    'gaming': (label: 'Trò chơi', query: 'game việt nam hot'),
    'news': (label: 'Tin tức', query: 'tin tức mới nhất hôm nay'),
    'sports': (label: 'Thể thao', query: 'thể thao bóng đá hôm nay'),
    'entertainment': (label: 'Giải trí', query: 'giải trí hài hước việt nam'),
    'movies': (label: 'Phim ảnh', query: 'phim việt nam trailer mới nhất'),
    'technology': (label: 'Công nghệ', query: 'công nghệ review mới nhất'),
    'learning': (label: 'Học tập', query: 'kiến thức học tập việt nam'),
  };

  Future<HomePage> getHomeFeedPage({String? continuation}) async {
    if (continuation != null) {
      if (continuation.startsWith(_homeSearchPrefix)) {
        final cursor = continuation.substring(_homeSearchPrefix.length);
        final separator = cursor.indexOf(':');
        if (separator < 0 || separator == cursor.length - 1) {
          throw const FormatException('Invalid Home search continuation');
        }
        return _getHomeSeedPage(
          int.tryParse(cursor.substring(0, separator)),
          continuation: cursor.substring(separator + 1),
        );
      }
      if (continuation.startsWith(_homeSeedPrefix)) {
        return _getHomeSeedPage(
          int.tryParse(continuation.substring(_homeSeedPrefix.length)),
        );
      }
      if (continuation.startsWith(_homeTopicPrefix)) {
        final topic =
            _homeTopics[continuation.substring(_homeTopicPrefix.length)];
        if (topic == null) throw const FormatException('Unknown Home topic');
        return _getHomeTopicPage({'query': topic.query});
      }
      if (continuation.startsWith(_homeTopicNextPrefix)) {
        return _getHomeTopicPage({
          'continuation': continuation.substring(_homeTopicNextPrefix.length),
        });
      }
    }

    final response = await _browse(
      'FEwhat_to_watch',
      continuation: continuation,
    );
    final page = DiscoveryEndpoint.parse(response);
    final videos = page.videos;
    if (continuation == null &&
        videos.isEmpty &&
        page.continuationToken == null &&
        _isEmptyHomeNudge(response)) {
      return _getHomeSeedPage(0);
    }
    return _homePage(videos, page.continuationToken, chips: page.chips);
  }

  bool _isEmptyHomeNudge(Json response) {
    bool containsNudge(dynamic node) => switch (node) {
      Map() =>
        node.containsKey('feedNudgeRenderer') || node.values.any(containsNudge),
      List() => node.any(containsNudge),
      _ => false,
    };

    return (!isAuthenticated && DiscoveryEndpoint.tabs(response).isNotEmpty) ||
        containsNudge(response);
  }

  Future<HomePage> _getHomeSeedPage(int? index, {String? continuation}) async {
    if (index == null || index < 0 || index >= _homeDiscoverySeeds.length) {
      throw const FormatException('Invalid Home discovery seed');
    }
    final page = DiscoveryEndpoint.parse(
      await _web(
        'search',
        continuation == null
            ? {'query': _homeDiscoverySeeds[index]}
            : {'continuation': continuation},
      ),
    );
    final token = page.continuationToken;
    final nextSeed = index + 1;
    return _homePage(
      page.videos,
      token != null
          ? '$_homeSearchPrefix$index:$token'
          : nextSeed < _homeDiscoverySeeds.length
          ? '$_homeSeedPrefix$nextSeed'
          : null,
      chips: [
        for (final entry in _homeTopics.entries)
          (label: entry.value.label, token: '$_homeTopicPrefix${entry.key}'),
      ],
    );
  }

  Future<HomePage> _getHomeTopicPage(Json request) async {
    final page = DiscoveryEndpoint.parse(await _web('search', request));
    final token = page.continuationToken;
    return _homePage(
      page.videos,
      token == null ? null : '$_homeTopicNextPrefix$token',
    );
  }

  static HomePage _homePage(
    List<VideoItem> videos,
    String? continuation, {
    List<BrowseChip> chips = const [],
  }) => HomePage(
    items: videos.where((v) => !v.isShort).toList(),
    shortsShelf: videos.where((v) => v.isShort).toList(),
    continuationToken: continuation,
    chips: chips,
  );

  Future<PagedResult<VideoItem>> getTrendingPage({
    String country = 'VN',
    TrendingTab tab = TrendingTab.now,
    String? continuation,
  }) async {
    if (continuation != null &&
        continuation.startsWith(_trendingSearchPrefix)) {
      return _getTrendingSearchPage(
        country,
        tab,
        continuation: continuation.substring(_trendingSearchPrefix.length),
      );
    }

    final Json response;
    try {
      response = await _browse(
        'FEtrending',
        params: tab.params,
        continuation: continuation,
        gl: country,
      );
    } on InnertubeHttpException catch (e) {
      if (e.statusCode != 400 || continuation != null) rethrow;
      return _getTrendingSearchPage(country, tab);
    }
    // A region can redirect an unsupported category back to the Now tab.
    final tabs = DiscoveryEndpoint.tabs(response);
    final requested = tabs.where((entry) {
      final params = entry['endpoint']?['browseEndpoint']?['params'];
      if (params != null && params == tab.params) return true;
      final name = DiscoveryEndpoint.label(entry['title']).toLowerCase();
      return switch (tab) {
        TrendingTab.now => ['now', 'mới nhất', 'hiện tại'].contains(name),
        TrendingTab.music => ['music', 'âm nhạc'].contains(name),
        TrendingTab.gaming => ['gaming', 'trò chơi'].contains(name),
        TrendingTab.movies => [
          'movies',
          'phim',
          'phim ảnh',
          'trailers',
        ].contains(name),
      };
    }).firstOrNull;
    if (continuation == null &&
        tabs.length > 1 &&
        requested == null &&
        tab != TrendingTab.now) {
      throw StateError('Không có bảng xếp hạng này tại $country.');
    }
    final page = DiscoveryEndpoint.parse(
      requested == null ? response : requested['content'],
    );
    if (continuation == null && page.videos.isEmpty) {
      throw StateError('Không có bảng xếp hạng này tại $country.');
    }
    return page.videoPage();
  }

  static const _trendingSearch = {
    'VN': (
      language: 'vi',
      queries: {
        TrendingTab.now: _vietnamDiscoveryQuery,
        TrendingTab.music: 'bảng xếp hạng âm nhạc việt nam mới nhất',
        TrendingTab.gaming: 'game thịnh hành việt nam hôm nay',
        TrendingTab.movies: 'trailer phim việt nam mới nhất',
      },
    ),
    'US': (
      language: 'en',
      queries: {
        TrendingTab.now: 'trending videos United States today',
        TrendingTab.music: 'US top music videos this week',
        TrendingTab.gaming: 'trending gaming videos United States',
        TrendingTab.movies: 'latest US movie trailers',
      },
    ),
    'KR': (
      language: 'ko',
      queries: {
        TrendingTab.now: '오늘 한국 인기 동영상',
        TrendingTab.music: '이번 주 한국 인기 음악 뮤직비디오',
        TrendingTab.gaming: '한국 인기 게임 영상',
        TrendingTab.movies: '최신 한국 영화 예고편',
      },
    ),
    'JP': (
      language: 'ja',
      queries: {
        TrendingTab.now: '今日の日本の急上昇動画',
        TrendingTab.music: '今週の日本の人気ミュージックビデオ',
        TrendingTab.gaming: '日本の人気ゲーム実況',
        TrendingTab.movies: '最新の日本映画予告編',
      },
    ),
    'GB': (
      language: 'en',
      queries: {
        TrendingTab.now: 'trending videos United Kingdom today',
        TrendingTab.music: 'UK top music videos this week',
        TrendingTab.gaming: 'trending gaming videos United Kingdom',
        TrendingTab.movies: 'latest UK film trailers',
      },
    ),
  };

  Future<PagedResult<VideoItem>> _getTrendingSearchPage(
    String country,
    TrendingTab tab, {
    String? continuation,
  }) async {
    final regional = _trendingSearch[country.toUpperCase()];
    final page = DiscoveryEndpoint.parse(
      await _web(
        'search',
        continuation == null
            ? {
                'query':
                    regional?.queries[tab] ??
                    'trending ${tab.name} videos $country',
              }
            : {'continuation': continuation},
        gl: country,
        hl: regional?.language ?? 'en',
      ),
    );
    final videos = page.videos;
    if (continuation == null && videos.isEmpty) {
      throw StateError('Không có bảng xếp hạng này tại $country.');
    }
    final token = page.continuationToken;
    return PagedResult(
      items: videos,
      continuationToken: token == null ? null : '$_trendingSearchPrefix$token',
    );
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
        final drcAudioStreams = <StreamFormat>[];
        for (final f in adaptiveFormats) {
          if (f is Map) {
            final map = Map<String, dynamic>.from(f);
            final format = StreamFormat.fromJson(map);
            if (format.isVideo) {
              videoStreams.add(format);
            } else if (format.isAudio) {
              if (map['isDrc'] == true) {
                drcAudioStreams.add(format);
              } else {
                audioStreams.add(format);
              }
            }
          }
        }
        // Keep DRC duplicates only when no non-DRC stream exists for that (itag, trackId).
        final nonDrcKeys = audioStreams
            .map((a) => '${a.itag}:${a.audioTrack?.id ?? ''}')
            .toSet();
        for (final drc in drcAudioStreams) {
          final key = '${drc.itag}:${drc.audioTrack?.id ?? ''}';
          if (nonDrcKeys.add(key)) {
            audioStreams.add(drc);
          }
        }
      }

      final formats = streamingData['formats'];
      if (formats is List) {
        for (final f in formats) {
          if (f is Map) {
            final format = StreamFormat.fromJson(Map<String, dynamic>.from(f));
            progressiveStreams.add(format);
          }
        }
      }
    }

    // Video metadata (title, duration, live flag)
    final videoDetails = json['videoDetails'] as Map?;
    final title = videoDetails?['title'] as String?;
    final isLive =
        videoDetails?['isLiveContent'] == true &&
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
      for (final f in [
        ...videoStreams,
        ...audioStreams,
        ...progressiveStreams,
      ]) {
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
      profileRevision: _profileRevision,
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

  Future<List<VideoItem>> getHomeFeed({String? continuation}) async =>
      (await getHomeFeedPage(continuation: continuation)).items;

  /// Fetch Player Manifest via direct `/player?prettyPrint=false` waterfall:
  /// `VISIONOS 1.02` (when visitorData is present) -> `IOS_PRODUCER 0.147.945` ->
  /// `ANDROID 20.10.38` -> `IOS 20.10.4` -> `ANDROID_VR 1.65.10`.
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
    final cacheKey = isShort
        ? '$cleanedId#short#r$_profileRevision'
        : '$cleanedId#r$_profileRevision';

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
    final revision = _profileRevision;
    final future = _fetchPlayerManifestWaterfall(cleanedId, isShort: isShort)
        .then((manifest) {
          if (epoch == _cacheEpoch && revision == _profileRevision) {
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
    final hasVisitorData = _visitorData != null && _visitorData!.isNotEmpty;
    final clients = hasVisitorData
        ? const [
            InnertubeClientType.visionOs,
            InnertubeClientType.iosProducer,
            InnertubeClientType.android,
            InnertubeClientType.ios,
            InnertubeClientType.androidVr,
          ]
        : const [
            InnertubeClientType.iosProducer,
            InnertubeClientType.visionOs,
            InnertubeClientType.android,
            InnertubeClientType.ios,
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

        final res = await _httpClient
            .post(
              InnertubeContext.endpointUri('player'),
              headers: _getHeaders(clientType),
              body: jsonEncode(payload),
            )
            .timeout(_timeout);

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

        if (_cipherEngine != null && _cipherEngine.isReady) {
          manifest = await _resolveManifestWithCipher(manifest);
        }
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

        return manifest;
      } catch (e) {
        lastError = e;
      }
    }

    if (fallbackLiveManifest != null) {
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
    Future<List<StreamFormat>> resolve(List<StreamFormat> formats) =>
        Future.wait(formats.map((format) async {
          final raw = format.url.isNotEmpty
              ? format.url
              : format.signatureCipher ?? '';
          final url = await engine.resolveStreamUrl(raw);
          final resolved = format.copyWith(url: url);
          return resolved.hasDirectUrl ? resolved : format.copyWith(url: '');
        }));
    final resolved = await Future.wait([
      resolve(manifest.videoStreams),
      resolve(manifest.audioStreams),
      resolve(manifest.progressiveStreams),
    ]);
    final expiry = StreamManifest.extractEarliestExpiry(
      resolved.expand((formats) => formats),
    );
    final originalExpiry = manifest.expiresAt;
    return StreamManifest(
      videoId: manifest.videoId,
      title: manifest.title,
      approxDurationMs: manifest.approxDurationMs,
      isLive: manifest.isLive,
      clientUsed: manifest.clientUsed,
      profileRevision: manifest.profileRevision,
      hlsManifestUrl: manifest.hlsManifestUrl,
      dashManifestUrl: manifest.dashManifestUrl,
      serverAbrStreamingUrl: manifest.serverAbrStreamingUrl,
      videoStreams: resolved[0],
      audioStreams: resolved[1],
      progressiveStreams: resolved[2],
      captionTracks: manifest.captionTracks,
      fetchedAt: manifest.fetchedAt,
      expiresAt:
          expiry != null && (originalExpiry == null || expiry.isBefore(originalExpiry))
              ? expiry
              : originalExpiry,
    );
  }

  Future<List<CaptionLine>> fetchCaptionLines(String url) async {
    // W3.6: Never leak auth credentials/cookies/visitorData through caption fetches.
    final response = await _httpClient
        .get(Uri.parse(url), headers: InnertubeContext.buildWebHeaders())
        .timeout(_timeout);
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

  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    if (query.trim().isEmpty && continuation == null) {
      return const PagedResult(items: []);
    }
    final params = filter?.toParamString() ?? '';
    final json = await _web(
      'search',
      continuation?.isNotEmpty == true
          ? {'continuation': continuation}
          : {
              'query': query,
              if (params.isNotEmpty) 'params': Uri.encodeComponent(params),
            },
    );
    return DiscoveryEndpoint.parse(
      json,
      shorts: filter?.type == SearchContentType.shorts,
    );
  }

  Future<List<VideoItem>> search(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async => (await searchPage(
    query,
    continuation: continuation,
    filter: filter,
  )).items.map((r) => r.video).whereType<VideoItem>().toList();

  // Live search suggestions (explicit UTF-8 output + gzip & charset handling).
  // When signed in, attaches session cookies for personalized suggestions with
  // automatic anonymous fallback.
  Future<List<String>> getSearchSuggestions(String query) async {
    if (query.trim().isEmpty) return [];
    final url = Uri.parse(
      'https://suggestqueries-clients6.youtube.com/complete/search?client=youtube&hl=vi&gl=VN&ie=utf-8&oe=utf-8&q=${Uri.encodeComponent(query)}&ds=yt',
    );
    var res = await _httpClient
        .get(
          url,
          headers: {
            'Accept-Encoding': 'gzip',
            if (isAuthenticated &&
                _sessionCookie != null &&
                _sessionCookie!.isNotEmpty)
              'Cookie': _sessionCookie!,
          },
        )
        .timeout(_timeout);
    if (res.statusCode != 200 && isAuthenticated) {
      res = await _httpClient
          .get(url, headers: const {'Accept-Encoding': 'gzip'})
          .timeout(_timeout);
    }
    if (res.statusCode != 200) {
      throw HttpException('Suggestions HTTP ${res.statusCode}');
    }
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
    return [];
  }

  Future<WatchNextResponse> fetchWatchNext(String videoId) async =>
      NextEndpoint.parseWatchNextJson(
        await _web('next', {'videoId': videoId}),
        videoId,
      );

  Future<PagedResult<VideoItem>> getRelatedVideosPage(
    String videoId, {
    String? continuation,
  }) async {
    if (continuation == null) {
      final watch = await fetchWatchNext(videoId);
      return PagedResult(
        items: watch.relatedVideos,
        continuationToken: watch.relatedContinuationToken,
      );
    }
    return DiscoveryEndpoint.parse(
      await _web('next', {'continuation': continuation}),
    ).videoPage();
  }

  Future<CommentsPageResult> fetchComments(String token) async =>
      CommentsEndpoint.parse(await _web('next', {'continuation': token}));

  Future<Json> _mutate(String path, Json body) async {
    if (!isAuthenticated) throw const SessionExpired();
    final json = await _web(path, body);
    if (json['responseContext']?['mainAppWebResponseContext']?['loggedOut'] ==
            true ||
        json['success'] == false ||
        json['status'] == 'ERROR' ||
        (json['actionResults'] as List? ?? []).any(
          (r) => r['status'] != 'STATUS_SUCCEEDED',
        )) {
      throw StateError('YouTube từ chối yêu cầu.');
    }
    return json;
  }

  Future<CommentsPageResult> createComment(
    String text,
    String params, {
    bool reply = false,
  }) async {
    if (text.trim().isEmpty || params.isEmpty) {
      throw ArgumentError('Missing comment or parameters');
    }
    return CommentsEndpoint.parse(
      await _mutate(
        reply ? 'comment/create_comment_reply' : 'comment/create_comment',
        {
          'commentText': text.trim(),
          if (reply)
            'createReplyParams': params
          else
            'createCommentParams': params,
        },
      ),
    );
  }

  Future<void> performCommentAction(List<String> actions) async {
    if (actions.isEmpty) throw ArgumentError('Missing comment action');
    await _mutate('comment/perform_comment_action', {'actions': actions});
  }

  Future<void> rateVideo(String videoId, VideoRating rating) async {
    await _mutate('like/${rating.name}', {
      'target': {'videoId': videoId},
    });
  }

  Future<String> _resolveHandle(String handle) async {
    final json = await _web('navigation/resolve_url', {
      'url': 'https://www.youtube.com/$handle',
    });
    final id = json['endpoint']?['browseEndpoint']?['browseId'];
    if (id is! String || !id.startsWith('UC')) {
      throw const FormatException('Unknown channel handle');
    }
    return id;
  }

  Future<ChannelDetail> fetchChannel(String channelId) async {
    if (channelId.startsWith('@')) channelId = await _resolveHandle(channelId);
    final channel = ChannelEndpoint.parseChannel(
      await _browse(channelId),
      channelId,
    );
    if (channel.title.isEmpty &&
        channel.pages.isEmpty &&
        channel.endpoints.isEmpty) {
      throw const FormatException('Không thể tải thông tin kênh');
    }
    return channel;
  }

  Future<DiscoveryPage> getChannelTabPage(
    String channelId, {
    ChannelTab tab = ChannelTab.videos,
    String? params,
    String? continuation,
  }) async {
    final response = await _browse(
      channelId,
      continuation: continuation,
      params:
          params ?? (tab == ChannelTab.videos ? 'EgZ2aWRlb3PyBgQKAjoA' : null),
    );
    final tabs = DiscoveryEndpoint.tabs(response);
    final match = tabs
        .where((t) => ChannelEndpoint.tabType(t) == tab)
        .firstOrNull;
    if (match != null && match['content'] == null ||
        match == null && tabs.any((t) => ChannelEndpoint.tabType(t) != null)) {
      throw StateError('Không có thẻ này trên kênh.');
    }
    return DiscoveryEndpoint.parse(
      match?['content'] ?? response,
      shorts: tab == ChannelTab.shorts,
    );
  }

  // Fetch Playlist Details via WEB /browse (supports pagination via continuation)
  Future<PlaylistDetail> fetchPlaylistPage(
    String playlistId, {
    String? continuation,
  }) async {
    final browseId = playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
    final json = await _browse(browseId, continuation: continuation);
    return PlaylistEndpoint.parsePlaylistJson(json, playlistId);
  }

  // Fetch Playlist Details via WEB /browse (lenient wrapper returning empty detail on error)
  Future<PlaylistDetail> fetchPlaylist(String playlistId) async {
    try {
      return await fetchPlaylistPage(playlistId);
    } catch (_) {}

    return PlaylistDetail(id: playlistId, title: '', author: '');
  }

  // Fetch Shorts Feed directly via WEB /search #shorts (avoids guaranteed HTTP 400
  // on deprecated browseId=FEshorts and uses zero YoutubeExplode instances).
  Future<PagedResult<ShortsItem>> fetchShortsFeed({
    String? continuation,
  }) async => ShortsEndpoint.parsePage(
    await _web(
      'search',
      continuation == null
          ? {'query': '#shorts'}
          : {'continuation': continuation},
    ),
  );

  Future<ShortsItem> enrichShort(ShortsItem item) async {
    final json = await _web('next', {'videoId': item.videoId});
    return ShortsEndpoint.enrich(
      item,
      json,
      NextEndpoint.parseWatchNextJson(json, item.videoId),
    );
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
