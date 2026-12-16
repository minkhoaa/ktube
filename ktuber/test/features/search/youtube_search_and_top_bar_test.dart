import 'dart:async';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/user_playlist.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/presentation/widgets/search_filter_bottom_sheet.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';
import 'package:ktuber/main.dart';

class _InMemorySearchHistoryStore implements SearchHistoryStore {
  final List<String> _history;
  int addQueryCalls = 0;

  _InMemorySearchHistoryStore([List<String>? initial])
      : _history = List<String>.from(initial ?? const []);

  @override
  Future<List<String>> getHistory() async => List.unmodifiable(_history);

  @override
  Future<void> addQuery(String query) async {
    addQueryCalls++;
    final clean = query.trim();
    if (clean.isEmpty) return;
    _history.remove(clean);
    _history.insert(0, clean);
  }

  @override
  Future<void> removeQuery(String query) async {
    _history.remove(query);
  }

  @override
  Future<void> clearAll() async {
    _history.clear();
  }
}

class _RecordedSearchCall {
  final String query;
  final SearchFilter? filter;

  const _RecordedSearchCall(this.query, this.filter);
}

class _FakeSearchInnertubeClient extends InnertubeClient {
  final List<VideoItem> homeVideos;
  final List<VideoItem> shelf;
  final List<ShortsItem> shorts;
  final Future<List<VideoItem>> Function()? onGetHomeFeed;
  final Future<List<ShortsItem>> Function()? onFetchShortsFeed;
  final Future<List<String>> Function(String query)? onGetSuggestions;
  final Future<List<VideoItem>> Function(String query, SearchFilter? filter)?
      onSearch;

  final List<String> suggestionQueries = [];
  final List<_RecordedSearchCall> searchCalls = [];

  _FakeSearchInnertubeClient({
    this.homeVideos = const [],
    this.shelf = const [],
    this.shorts = const [],
    this.onGetHomeFeed,
    this.onFetchShortsFeed,
    this.onGetSuggestions,
    this.onSearch,
  });

  @override
  Future<HomePage> getHomeFeedPage({String? continuation}) async =>
      HomePage(items: onGetHomeFeed != null ? await onGetHomeFeed!() : homeVideos, shortsShelf: shelf);

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({String? continuation}) async {
    return PagedResult(items: await onFetchShortsFeed?.call() ?? shorts);
  }

  @override
  Future<List<String>> getSearchSuggestions(String query) async {
    suggestionQueries.add(query);
    if (onGetSuggestions != null) {
      return onGetSuggestions!(query);
    }
    return ['$query tutorial', '$query 2026'];
  }

  @override
  Future<PagedResult<SearchResultItem>> searchPage(
    String query, {
    String? continuation,
    SearchFilter? filter,
  }) async {
    searchCalls.add(_RecordedSearchCall(query, filter));
    final videos = await onSearch?.call(query, filter) ?? const <VideoItem>[];
    return PagedResult(items: videos.map(SearchResultItem.fromVideo).toList());
  }
}

class _Likes extends Fake implements LocalPlaylistsStore {
  final ids = <String>{};

  @override
  Future<List<UserPlaylist>> getAllPlaylists() async => [
    UserPlaylist(
      id: 'liked_videos',
      title: 'Video đã thích',
      isDefault: true,
      videoIds: ids.toList(),
    ),
  ];

  @override
  Future<bool> isVideoInPlaylist(String playlistId, String videoId) async =>
      ids.contains(videoId);
  @override
  Future<void> toggleVideoInPlaylist(
    String playlistId,
    String videoId, {
    VideoItem? video,
  }) async {
    if (!ids.remove(videoId)) ids.add(videoId);
  }

  @override
  Future<void> removeVideoFromPlaylist(
    String playlistId,
    String videoId,
  ) async => ids.remove(videoId);
}

class _Downloads extends Fake implements DownloadsStore {
  @override
  Future<List<DownloadTask>> getAllDownloads() async => const [
    DownloadTask(
      id: 'broken',
      videoId: 'bad',
      title: 'Broken offline video',
      quality: '360p',
      status: DownloadStatus.completed,
      localPath: 'https://example.invalid/not-local',
    ),
  ];
}

class _NavigationClient extends _FakeSearchInnertubeClient {
  _NavigationClient()
    : super(
        homeVideos: [item('Home', 0)],
        onSearch: (_, _) async => List.generate(35, (i) => item('Result', i)),
      );

  static VideoItem item(String type, int i) => VideoItem(
    id: '${type}_$i',
    title: '$type #$i',
    author: 'Source channel',
    duration: '01:10',
    thumbnailUrl: '',
    channelId: 'UC_test',
  );

  @override
  Future<ChannelDetail> fetchChannel(String channelId) async => ChannelDetail(
    channelId: channelId,
    title: 'Source channel',
    homeVideos: List.generate(30, (i) => item('Upload', i)),
  );

  static const cue = 'Dòng một\nDòng hai';

  @override
  Future<List<CaptionLine>> fetchCaptionLines(String url) async => const [
    CaptionLine(
      start: Duration.zero,
      duration: Duration(seconds: 10),
      text: cue,
    ),
  ];

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async =>
      WatchNextResponse(
        videoId: videoId,
        title: 'Watching $videoId',
        description: '',
        channelId: 'UC_test',
        channelTitle: 'Source channel',
        relatedVideos: videoId.startsWith('Result_')
            ? [item('Related', 0)]
            : [],
      );
}

class _FakeBackend implements KtuberPlayerBackend {
  final _events = StreamController<BackendPlayerEvent>.broadcast();
  final List<String> prefetchPointerDownIds = [];
  final List<List<String>> watchPrefetchCalls = [];
  final List<String> playedMainIds = [];
  final List<String> playedShortsIds = [];
  int pauseShortsCalls = 0;
  int resumeShortsCalls = 0;
  int stopShortsCalls = 0;
  int pauseMainCalls = 0;
  List<CaptionTrack> tracks = const [];

  void emit(String slot, String type, Map<String, dynamic> data) {
    if (!_events.isClosed) {
      _events.add(BackendPlayerEvent(slot: slot, type: type, data: data));
    }
  }

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;

  @override
  Future<BackendInitResult> initialize(String slot) async =>
      BackendInitResult(textureId: slot == 'shorts' ? 22 : 11);

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    prefetchPointerDownIds.add(videoId);
    return true;
  }

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async {
    watchPrefetchCalls.add(List<String>.from(videoIds));
    return true;
  }

  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async => true;

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async => PreparedShortResult(textureId: 33, videoId: videoId);

  @override
  Future<PlayVideoResult?> activatePreparedShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
    bool loop = true,
  }) async => playVideo(
    slot: KtuberPlayerBackend.shortsSlot,
    videoId: videoId,
    role: 'shorts',
    title: title,
    author: author,
    thumbnailUrl: thumbnailUrl,
    preferVietnameseAudio: preferVietnameseAudio,
    autoPlay: true,
    loop: loop,
  );

  @override
  Future<BackendPlayResult?> playVideo({
    required String slot,
    required String videoId,
    String role = 'watch',
    String? title,
    String? author,
    String? thumbnailUrl,
    int? preferredQualityHeight,
    bool preferVietnameseAudio = true,
    bool autoPlay = true,
    bool loop = false,
    bool forceRefresh = false,
    int startPositionMs = 0,
    String? localUri,
    bool isAudioOnly = false,
  }) async {
    if (slot == KtuberPlayerBackend.shortsSlot) {
      playedShortsIds.add(videoId);
      emit(slot, 'state', {'status': 'playing'});
    } else {
      playedMainIds.add(videoId);
      emit(slot, 'state', {'status': 'playing'});
    }
    return BackendPlayResult(
      videoId: videoId,
      durationMs: 120000,
      captionTracks: tracks,
    );
  }

  @override
  Future<bool> pause(String slot) async {
    if (slot == KtuberPlayerBackend.shortsSlot) {
      pauseShortsCalls++;
    } else {
      pauseMainCalls++;
    }
    emit(slot, 'state', {'status': 'paused'});
    return true;
  }

  @override
  Future<bool> resume(String slot) async {
    if (slot == KtuberPlayerBackend.shortsSlot) {
      resumeShortsCalls++;
    }
    emit(slot, 'state', {'status': 'playing'});
    return true;
  }

  @override
  Future<bool> stop(String slot) async {
    if (slot == KtuberPlayerBackend.shortsSlot) {
      stopShortsCalls++;
    }
    emit(slot, 'state', {'status': 'idle'});
    return true;
  }

  @override
  Future<bool> seekTo(String slot, int positionMs) async => true;

  @override
  Future<bool> setPlaybackRate(String slot, double rate) async => true;

  @override
  Future<bool> setLooping(String slot, bool looping) async => true;

  @override
  Future<bool> setVolume(String slot, double volume) async => true;

  @override
  Future<bool> setQuality(String slot, int maxHeight) async => true;

  @override
  Future<bool> setAudioTrack(
    String slot, {
    String? languageCode,
    String? trackId,
  }) async => true;

  @override
  Future<bool> setAudioOnlyMode(String slot, bool enabled) async => true;

  @override
  Future<Map<String, dynamic>> setEqualizer(String slot, List<double> gainsDb, {int bassBoostStrength = 0, int virtualizerStrength = 0}) async => {'applied': true};

  @override
  Future<Map<String, dynamic>> getTelemetry(String slot) async => const {};

  @override
  Future<bool> disposeSlot(String slot) async => true;

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

void main() {
  const sampleFeedVideo = VideoItem(
    id: 'feed_vid_1',
    title: 'Home Feed Video',
    author: 'Home Channel',
    duration: '08:15',
    thumbnailUrl: '',
  );

  const sampleResultVideos = [
    VideoItem(
      id: 'search_vid_1',
      title: 'Flutter Riverpod Deep Dive',
      author: 'Dev Channel',
      duration: '15:20',
      thumbnailUrl: '',
    ),
    VideoItem(
      id: 'search_vid_2',
      title: 'YouTube Search UX Clone',
      author: 'UI Lab',
      duration: '11:05',
      thumbnailUrl: '',
    ),
  ];

  const sampleShorts = [
    ShortsItem(videoId: 'short_1', title: 'Funny Short #1'),
    ShortsItem(videoId: 'short_2', title: 'Funny Short #2'),
  ];

  group('Watch navigation retains the source route', () {
    late _FakeBackend backend;
    late _NavigationClient client;
    late ProviderContainer scope;
    Future<void> start(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      backend = _FakeBackend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);
      client = _NavigationClient();
      addTearDown(client.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(client),
            downloadsStoreProvider.overrideWithValue(_Downloads()),
            localPlaylistsStoreProvider.overrideWithValue(_Likes()),
            searchHistoryStoreProvider.overrideWithValue(
              _InMemorySearchHistoryStore(),
            ),
          ],
          child: const KTuberApp(),
        ),
      );
      await tester.pumpAndSettle();
      scope = ProviderScope.containerOf(
        tester.element(find.byType(PersistentShell)),
        listen: false,
      );
      await tester.tap(find.byIcon(Icons.search));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'navigation');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      final list = find.byKey(const PageStorageKey<String>('search-results'));
      await tester.drag(list, const Offset(0, -620));
      await tester.pumpAndSettle();
    }

    void singleTexture(WidgetTester tester) {
      final textures = tester.widgetList<Texture>(
        find.byType(Texture, skipOffstage: false),
      );
      expect(textures.where((w) => w.textureId == 11), hasLength(1));
    }

    void docked(WidgetTester tester) {
      final mini = find.byType(MiniplayerView);
      expect(mini.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(mini).dy,
        tester.getTopLeft(find.byType(BottomNavigationBar)).dy,
      );
      expect(find.byType(VideoPlayerView, skipOffstage: false), findsOneWidget);
      expect(scope.read(playerExpandedProvider), isFalse);
      singleTexture(tester);
    }

    Future<void> play(WidgetTester tester, Finder target) async {
      await tester.tap(target);
      for (final ms in [0, 16, 64, 300]) {
        await tester.pump(Duration(milliseconds: ms));
        singleTexture(tester);
      }
      expect(find.byType(VideoPlayerView), findsOneWidget);
      expect(scope.read(playerExpandedProvider), isTrue);
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      singleTexture(tester);
    }

    testWidgets('Like survives Back and reopening the same Watch', (
      tester,
    ) async {
      await start(tester);
      final target = find.textContaining('Result #').hitTestable().first;
      await play(tester, target);
      await tester.tap(find.byIcon(Icons.thumb_up_outlined));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.thumb_up_rounded), findsOneWidget);
      final id = backend.playedMainIds.single;
      bool liked() => scope
          .read(userPlaylistsProvider)
          .singleWhere((p) => p.id == 'liked_videos')
          .videoIds
          .contains(id);
      expect(liked(), isTrue);
      await back(tester);
      await play(tester, target);
      expect(backend.playedMainIds, [id, id]);
      expect(liked(), isTrue);
      expect(find.byIcon(Icons.thumb_up_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.thumb_up_rounded));
      await tester.pumpAndSettle();
      expect(liked(), isFalse);
      expect(find.byIcon(Icons.thumb_up_outlined), findsOneWidget);
    });

    testWidgets(
      'Keyboard focus retains transport until traversal leaves Watch controls',
      (tester) async {
        await start(tester);
        await play(tester, find.textContaining('Result #').hitTestable().first);
        await tester.tap(find.byIcon(Icons.fullscreen_rounded));
        tester.view.physicalSize = const Size(640, 320);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final icon = find.byIcon(Icons.keyboard_arrow_down_rounded);
        final focus = Focus.of(tester.element(icon));
        expect(focus.hasFocus, isTrue);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(icon.hitTestable(), findsOneWidget);
        expect(focus.hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(scope.read(playerFullscreenProvider), isFalse);
        expect(scope.read(playerExpandedProvider), isTrue);
        await back(tester);
        expect(find.byType(SearchScreen), findsOneWidget);
      },
    );

    testWidgets('Two-line CC clear of playback controls on narrow Watch', (
      tester,
    ) async {
      await start(tester);
      backend.tracks = const [
        CaptionTrack(languageCode: 'vi', name: 'Tiếng Việt', url: 'vi'),
      ];
      await play(tester, find.textContaining('Result #').hitTestable().first);
      tester.view.physicalSize = const Size(320, 640);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.closed_caption_outlined));
      await tester.pumpAndSettle();
      final cc = tester.getRect(find.text(_NavigationClient.cue));
      final pause = tester.getRect(find.byIcon(Icons.pause_rounded));
      final slider = tester.getRect(find.byType(Slider));
      expect(
        cc.top,
        greaterThanOrEqualTo(pause.bottom),
        reason: 'CC: $cc; pause: $pause; seek: $slider',
      );
      expect(cc.bottom, lessThan(slider.top));
    });

    testWidgets('Landscape Watch with keyboard avoids clipped controls', (
      tester,
    ) async {
      await start(tester);
      await play(tester, find.textContaining('Result #').hitTestable().first);
      tester.view.physicalSize = const Size(640, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 190);
      await tester.pumpAndSettle();
      final pause = tester.getRect(find.byIcon(Icons.pause_rounded));
      final slider = tester.getRect(find.byType(Slider));
      final skip = tester.getRect(find.byIcon(Icons.skip_next_rounded));
      final fullscreen = tester.getRect(find.byIcon(Icons.fullscreen_rounded));
      expect(
        pause.bottom,
        lessThanOrEqualTo(slider.top),
        reason: 'pause: $pause; seek: $slider',
      );
      expect(skip.bottom, lessThanOrEqualTo(fullscreen.top));
    });

    testWidgets(
      'repeated taps, related and fullscreen keep one Watch over Search',
      (tester) async {
        await start(tester);
        final source = tester.element(find.byType(SearchScreen));
        final target = find.textContaining('Result #').hitTestable().first;
        final point = tester.getCenter(target);
        await tester.tapAt(point);
        await tester.tapAt(point);
        await tester.pumpAndSettle();
        expect(backend.playedMainIds, hasLength(1));
        singleTexture(tester);
        final poster = find.byKey(const ValueKey('video_poster_overlay'));
        expect(poster, findsOneWidget);
        backend.emit('main', 'firstFrame', {
          'videoId': backend.playedMainIds.single,
        });
        // Deliver the backend event before drawing the first updated frame.
        await tester.pump();
        expect(scope.read(playerProvider).isFirstFrameRendered, isTrue);
        await tester.pump();
        expect(poster, findsNothing);
        await tester.ensureVisible(find.text('Related #0'));
        await tester.tap(find.text('Related #0'));
        await tester.pumpAndSettle();
        expect(backend.playedMainIds, hasLength(2));
        expect(backend.playedMainIds.last, 'Related_0');
        expect(poster, findsOneWidget);
        await tester.tap(find.byIcon(Icons.fullscreen_rounded));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.fullscreen_exit_rounded), findsOneWidget);
        await back(tester);
        expect(scope.read(playerExpandedProvider), isTrue);
        expect(scope.read(playerFullscreenProvider), isFalse);
        await back(tester);
        expect(tester.element(find.byType(SearchScreen)), same(source));
        expect(scope.read(playerProvider).isPlaying, isTrue);
        expect(scope.read(playerExpandedProvider), isFalse);
      },
    );

    testWidgets(
      'Home > Watch > Channel > Watch > Back Channel > Back Home with dock',
      (tester) async {
        await start(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Home #0'));
        await tester.pumpAndSettle();
        singleTexture(tester);
        await tester.tap(
          find
              .descendant(
                of: find.byType(VideoPlayerView),
                matching: find.text('Source channel'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final channel = tester.element(find.byType(ChannelScreen));
        await play(tester, find.text('Upload #0'));
        await back(tester);
        expect(tester.element(find.byType(ChannelScreen)), same(channel));
        await back(tester);
        docked(tester);
        expect(scope.read(playerProvider).currentVideo?.id, 'Upload_0');
        expect(backend.playedMainIds, ['Home_0', 'Upload_0']);
        expect(find.byType(FeedScreen), findsOneWidget);
        expect(scope.read(playerExpandedProvider), isFalse);
      },
    );

    testWidgets(
      'PiP over Watch preserves root sheets without mounting another surface',
      (tester) async {
        await start(tester);
        await play(tester, find.textContaining('Result #').hitTestable().first);
        final id = scope.read(playerProvider).currentVideo?.id;
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        expect(find.text('Tùy chọn trình phát'), findsOneWidget);
        for (final enabled in [true, false]) {
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                'com.ktuber/system_player',
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('onPipModeChanged', {'isInPip': enabled}),
                ),
                (_) {},
              );
          await tester.pumpAndSettle();
          singleTexture(tester);
          expect(scope.read(isInPipModeProvider), enabled);
          expect(
            find.byKey(const ValueKey('pip_full_bleed_surface')),
            enabled ? findsOneWidget : findsNothing,
          );
          expect(scope.read(playerProvider).currentVideo?.id, id);
          expect(find.byType(SearchScreen), findsNothing);
          expect(find.text('Tùy chọn trình phát'), enabled ? findsNothing : findsOneWidget);
        }
        await back(tester);
        expect(scope.read(playerExpandedProvider), isTrue);
        await back(tester);
        expect(find.byType(SearchScreen), findsOneWidget);
        docked(tester);
        expect(backend.playedMainIds, hasLength(1));
      },
    );

    testWidgets('Library settings and equalizer share the dock and active tab stack', (tester) async {
      await start(tester);
      final source = tester.element(find.byType(SearchScreen));
      await play(tester, find.textContaining('Result #').hitTestable().first);
      await back(tester);
      await tester.tap(find.text('Thư viện'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.descendant(
          of: find.byType(LibraryScreen),
          matching: find.byType(ListView),
        ).first,
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      for (final (label, screen) in [
        ('Cài đặt KTuber', SettingsScreen),
        ('Bộ Cân Bằng Âm Thanh (EQ)', EqualizerScreen),
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(find.byType(screen), findsOneWidget);
        docked(tester);
        await tester.tap(find.byType(MiniplayerView));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Tìm kiếm'));
        await tester.pumpAndSettle();
        docked(tester);
        await back(tester);
        expect(find.byType(screen), findsOneWidget);
        await back(tester);
        expect(find.byType(LibraryScreen), findsOneWidget);
      }
      final library = PrimaryScrollController.of(tester.element(find.byType(LibraryScreen)));
      expect(library.offset, greaterThan(0));
      await tester.tap(find.text('Thư viện'));
      await tester.pumpAndSettle();
      expect(library.offset, 0);
      await tester.tap(find.text('Trang chủ'));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(SearchScreen)), same(source));
      docked(tester);
    });

    testWidgets('Watch Search and playlist shortcuts browse with the dock and keep the first Search intact', (tester) async {
      await start(tester);
      final source = tester.element(find.byType(SearchScreen));
      final target = find.textContaining('Result #').hitTestable().first;
      final offset = Scrollable.of(tester.element(target)).position.pixels;
      await play(tester, target);
      await tester.tap(find.byTooltip('Tìm kiếm'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      docked(tester);
      expect(tester.getBottomLeft(find.byType(BottomNavigationBar)).dy, 500);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      tester.view.resetViewInsets();
      await tester.enterText(find.byType(TextField), 'another');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await back(tester);
      expect(tester.element(find.byType(SearchScreen)), same(source));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'navigation',
      );
      expect(Scrollable.of(tester.element(target)).position.pixels, offset);
      await tester.tap(find.byType(MiniplayerView));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Lưu'));
      await tester.tap(find.text('Lưu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mở danh sách phát'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistScreen), findsOneWidget);
      docked(tester);
      await back(tester);
      expect(tester.element(find.byType(SearchScreen)), same(source));
    });

    testWidgets('invalid offline source offers redownload without leaving Downloads', (
      tester,
    ) async {
      await start(tester);
      final search = tester.element(find.byType(SearchScreen));
      Navigator.of(
        search,
      ).push(MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()));
      await tester.pumpAndSettle();
      final downloads = tester.element(find.byType(DownloadsScreen));
      await tester.tap(find.text('Broken offline video'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Tải lại'), findsOneWidget);
      expect(find.byKey(const ValueKey('player_error_overlay')), findsNothing);
      expect(backend.playedMainIds, isEmpty);
      expect(tester.element(find.byType(DownloadsScreen)), same(downloads));
      expect(find.byType(Texture), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(SearchScreen)), same(search));
    });

    testWidgets('system Back and PiP restore Search query, offset and identity', (
      tester,
    ) async {
      await start(tester);
      final source = tester.element(find.byType(SearchScreen));
      final target = find.textContaining('Result #').hitTestable().first;
      final top = tester.getTopLeft(target);
      final pos = Scrollable.of(tester.element(target)).position;
      final before = pos.pixels;
      expect(before, greaterThan(0));
      await play(tester, target);
      await back(tester);
      for (final enabled in [true, false]) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'com.ktuber/system_player',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('onPipModeChanged', enabled),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(scope.read(isInPipModeProvider), enabled);
        singleTexture(tester);
      }
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(tester.element(find.byType(SearchScreen)), same(source));
      expect(tester.getTopLeft(target), top);
      expect(pos.pixels, before);
      expect(client.searchCalls, hasLength(1));
      expect(
        ProviderScope.containerOf(source).read(searchProvider).submittedQuery,
        'navigation',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'navigation',
      );
      docked(tester);
      await back(tester);
      expect(find.byType(FeedScreen), findsOneWidget);
      expect(backend.playedMainIds, hasLength(1));
    });

    testWidgets(
      'Search > Playlist > Watch > Back returns to the exact playlist scroll',
      (tester) async {
        await start(tester);
        final search = tester.element(find.byType(SearchScreen));
        Navigator.of(search).push(
          MaterialPageRoute<void>(
            builder: (_) => PlaylistScreen(
              initialPlaylist: PlaylistDetail(
                id: 'PL1',
                title: 'My list',
                author: 'Creator',
                videos: List.generate(
                  30,
                  (i) => _NavigationClient.item('Song', i),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final playlist = tester.element(find.byType(PlaylistScreen));
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -490));
        await tester.pumpAndSettle();
        final target = find.textContaining('Song #').hitTestable().first;
        final pos = Scrollable.of(tester.element(target)).position;
        final before = pos.pixels;
        expect(before, greaterThan(0));
        await play(tester, target);
        await back(tester);
        docked(tester);
        expect(tester.element(find.byType(PlaylistScreen)), same(playlist));
        expect(pos.pixels, before);
        await back(tester);
        expect(tester.element(find.byType(SearchScreen)), same(search));
      },
    );

    testWidgets(
      'Search > Watch A > Channel > Watch B > collapse > Channel > Search',
      (tester) async {
        await start(tester);
        final source = tester.element(find.byType(SearchScreen));
        await play(tester, find.textContaining('Result #').hitTestable().first);
        await tester.tap(
          find
              .descendant(
                of: find.byType(VideoPlayerView),
                matching: find.text('Source channel'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        docked(tester);
        final channel = tester.element(find.byType(ChannelScreen));
        await tester.drag(find.byType(NestedScrollView), const Offset(0, -480));
        await tester.pumpAndSettle();
        final target = find.textContaining('Upload #').hitTestable().first;
        final top = tester.getTopLeft(target);
        final pos = Scrollable.of(tester.element(target)).position;
        final before = pos.pixels;
        expect(before, greaterThan(0));
        await play(tester, target);
        await tester.tap(find.byTooltip('Thu nhỏ'));
        await tester.pumpAndSettle();
        docked(tester);
        expect(tester.element(find.byType(ChannelScreen)), same(channel));
        expect(tester.getTopLeft(target), top);
        expect(pos.pixels, before);
        await back(tester);
        docked(tester);
        expect(tester.element(find.byType(SearchScreen)), same(source));
        expect(backend.playedMainIds, hasLength(2));
      },
    );
  });

  group('Top-bar Search across Feed, Shorts, Library & 4-tab PersistentShell', () {
    testWidgets('Home Shorts shelf selects its exact video on the Shorts tab', (tester) async {
      final backend = _FakeBackend();
      final service = KtuberPlayerService(backend: backend);
      addTearDown(service.dispose);
      final client = _FakeSearchInnertubeClient(shelf: const [
        VideoItem(id:'shelf-id', title:'Shelf video', author:'',duration:'',thumbnailUrl:'',isShort:true),
      ], shorts: sampleShorts);
      await tester.pumpWidget(ProviderScope(overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
      ],child: const KTuberApp()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shelf video'));
      await tester.pumpAndSettle();
      expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 1);
      expect(backend.playedShortsIds, ['shelf-id']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'FeedScreen & LibraryScreen open SearchScreen from top AppBar Search button and Feed cancels pending idle prefetch',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          shorts: sampleShorts,
        );
        final historyStore = _InMemorySearchHistoryStore(['flutter tutorial']);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // BottomNavigationBar has strictly 4 tabs, NO bottom Search tab
        final bottomNav = tester.widget<BottomNavigationBar>(
          find.byType(BottomNavigationBar),
        );
        expect(bottomNav.items, hasLength(4));
        expect(find.text('Kênh đăng ký'), findsOneWidget);
        expect(find.text('Trang chủ'), findsOneWidget);
        expect(find.text('Shorts'), findsOneWidget);
        expect(find.text('Thư viện'), findsOneWidget);
        expect(find.text('Tìm kiếm'), findsNothing);

        // Tap Search icon in FeedScreen AppBar BEFORE 450ms idle prefetch timer fires
        final feedSearchBtn = find.descendant(
          of: find.byType(FeedScreen),
          matching: find.byIcon(Icons.search),
        );
        expect(feedSearchBtn, findsOneWidget);
        await tester.tap(feedSearchBtn);
        await tester.pumpAndSettle();

        expect(find.byType(SearchScreen), findsOneWidget);
        // Idle viewport prefetch timer from FeedScreen was cancelled!
        await tester.pump(const Duration(milliseconds: 500));
        expect(backend.watchPrefetchCalls, isEmpty);

        // Press Back -> returns to FeedScreen
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        expect(find.byType(FeedScreen), findsOneWidget);

        // Switch to Library tab (index 3) and tap top AppBar Search icon
        await tester.tap(find.text('Thư viện'));
        await tester.pumpAndSettle();
        expect(find.byType(LibraryScreen), findsOneWidget);

        final librarySearchBtn = find.descendant(
          of: find.byType(LibraryScreen),
          matching: find.byIcon(Icons.search),
        );
        expect(librarySearchBtn, findsOneWidget);
        await tester.tap(librarySearchBtn);
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        // Back returns to LibraryScreen
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        expect(find.byType(LibraryScreen), findsOneWidget);
      },
    );

    testWidgets(
      'ShortsScreen pauses Shorts before opening SearchScreen and resumes when popping back without opening a Watch video',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          shorts: sampleShorts,
        );
        final historyStore = _InMemorySearchHistoryStore(['shorts query']);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Switch to Shorts tab (index 1)
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );
        expect(container.read(isShortsActiveProvider), isTrue);
        expect(container.read(shortsProvider).isActive, isTrue);
        expect(container.read(shortsProvider).isPlaying, isTrue);
        expect(backend.playedShortsIds, ['short_1']);

        final pausesBefore = backend.pauseShortsCalls;
        final resumesBefore = backend.resumeShortsCalls;

        // Tap top-right Search overlay button on ShortsScreen
        final shortsSearchBtn = find.byKey(const ValueKey('shorts_search_button'));
        expect(shortsSearchBtn, findsOneWidget);
        await tester.tap(shortsSearchBtn);
        await tester.pumpAndSettle();

        // SearchScreen is pushed AND Shorts is paused & inactive!
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(container.read(shortsProvider).isActive, isFalse);
        expect(container.read(shortsProvider).isPlaying, isFalse);
        expect(backend.pauseShortsCalls, greaterThan(pausesBefore));

        // Press Back -> SearchScreen pops AND Shorts resumes cleanly!
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();

        expect(find.byType(SearchScreen), findsNothing);
        expect(container.read(shortsProvider).isActive, isTrue);
        expect(container.read(shortsProvider).isPlaying, isTrue);
        expect(backend.resumeShortsCalls, greaterThan(resumesBefore));
      },
    );

    testWidgets(
      'Opening a Watch video from Search pushed over Shorts keeps Shorts inactive, expands player, and retains Search',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          shorts: sampleShorts,
          onSearch: (query, filter) async => sampleResultVideos,
        );
        final historyStore = _InMemorySearchHistoryStore();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Go to Shorts tab -> playing short_1
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );
        expect(container.read(shortsProvider).isPlaying, isTrue);

        // Open Search from Shorts
        await tester.tap(find.byKey(const ValueKey('shorts_search_button')));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(container.read(shortsProvider).isActive, isFalse);

        // Search & submit
        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);

        final resumesBeforeTap = backend.resumeShortsCalls;

        // Tap video result -> pointerDown prefetches, tap plays Watch video,
        // expands player above Search, and Shorts does NOT resume!
        await tester.ensureVisible(find.text('Flutter Riverpod Deep Dive'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Flutter Riverpod Deep Dive'));
        await tester.pumpAndSettle();

        expect(find.byType(SearchScreen), findsNothing);
        expect(backend.prefetchPointerDownIds, contains('search_vid_1'));
        expect(backend.playedMainIds, contains('search_vid_1'));
        expect(container.read(playerExpandedProvider), isTrue);
        expect(find.byType(VideoPlayerView), findsOneWidget);
        expect(container.read(shortsProvider).isActive, isFalse);
        expect(container.read(shortsProvider).isPlaying, isFalse);
        expect(backend.resumeShortsCalls, resumesBeforeTap);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(container.read(shortsProvider).isPlaying, isFalse);
        expect(backend.resumeShortsCalls, resumesBeforeTap);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        expect(container.read(playerProvider).isPlaying, isTrue);
        expect(container.read(shortsProvider).isPlaying, isFalse);
        expect(backend.resumeShortsCalls, resumesBeforeTap);
      },
    );

    testWidgets(
      'ShortsScreen with background Watch audio playing does NOT hijack Watch audio when backing out of Search',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          shorts: sampleShorts,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider
                  .overrideWithValue(_InMemorySearchHistoryStore()),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Enter Shorts tab
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );

        // Start Watch video, expand, then collapse back onto Shorts (background audio mode)
        await container.read(playerProvider.notifier).playVideo(sampleFeedVideo);
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pump();
        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pump();
        await tester.pump();

        expect(container.read(playerProvider).isPlaying, isTrue);
        expect(container.read(shortsProvider).isPlaying, isFalse);
        final mainPausesBefore = backend.pauseMainCalls;

        // Open Search from Shorts, then immediately press Back
        await tester.tap(find.byKey(const ValueKey('shorts_search_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();

        // Background Watch audio MUST NOT be paused and Shorts MUST NOT steal audio!
        expect(backend.pauseMainCalls, mainPausesBefore);
        expect(container.read(shortsProvider).isPlaying, isFalse);
      },
    );
  });

  group('YouTube SearchScreen & SearchProvider behaviors', () {
    testWidgets(
      'autofocuses on open, debounces live suggestions (~200ms), merges matching history with deduplication, and insert arrow fills without submitting',
      (tester) async {
        final client = _FakeSearchInnertubeClient(
          onGetSuggestions: (query) async => [
            'flutter tutorial', // duplicate of history item -> should deduplicate
            'flutter riverpod',
            'flutter animation',
          ],
          onSearch: (query, filter) async => sampleResultVideos,
        );
        final historyStore = _InMemorySearchHistoryStore([
          'flutter tutorial',
          'son tung mtp',
          'nhac chill',
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Autofocus active immediately + TextInputAction.search + Filter hidden in editing mode
        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.autofocus, isTrue);
        expect(textField.textInputAction, TextInputAction.search);
        expect(textField.focusNode!.hasFocus, isTrue);
        expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);
        expect(find.text('Lịch sử tìm kiếm'), findsOneWidget);

        // Tap insert arrow (↖) on history item 'son tung mtp' -> fills text & cursor at end WITHOUT searching!
        final sonTungTile = find.ancestor(
          of: find.text('son tung mtp'),
          matching: find.byType(ListTile),
        );
        final sonTungInsertBtn = find.descendant(
          of: sonTungTile,
          matching: find.byIcon(Icons.north_west),
        );
        await tester.tap(sonTungInsertBtn);
        await tester.pump();
        expect(textField.controller!.text, 'son tung mtp');
        expect(textField.controller!.selection.baseOffset, 'son tung mtp'.length);
        expect(textField.focusNode!.hasFocus, isTrue);
        expect(client.searchCalls, isEmpty);

        // Clear and test 200ms debounce on rapid typing
        await tester.tap(find.byKey(const ValueKey('search_clear_button')));
        await tester.pump();
        expect(textField.controller!.text, isEmpty);
        expect(textField.focusNode!.hasFocus, isTrue);
        client.suggestionQueries.clear();

        await tester.enterText(find.byType(TextField), 'f');
        await tester.pump(const Duration(milliseconds: 80));
        await tester.enterText(find.byType(TextField), 'fl');
        await tester.pump(const Duration(milliseconds: 80));
        await tester.enterText(find.byType(TextField), 'flu');
        await tester.pump(const Duration(milliseconds: 150));
        // Still < 200ms since last keystroke -> ZERO live requests!
        expect(client.suggestionQueries, isEmpty);

        // Matching history item is visible IMMEDIATELY while typing!
        expect(find.text('flutter tutorial'), findsOneWidget);
        expect(find.text('nhac chill'), findsNothing);

        // Cross 200ms -> exactly ONE debounced suggestion call for 'flu'
        await tester.pump(const Duration(milliseconds: 60));
        expect(client.suggestionQueries, ['flu']);
        // Deduplicated: 'flutter tutorial' appears ONCE (from history), plus 2 live suggestions
        expect(find.text('flutter tutorial'), findsOneWidget);
        expect(find.text('flutter riverpod'), findsOneWidget);
        expect(find.text('flutter animation'), findsOneWidget);

        // Tap insert arrow (↖) on live suggestion 'flutter riverpod' -> fills text, cursor at end, does NOT submit!
        final riverpodTile = find.ancestor(
          of: find.text('flutter riverpod'),
          matching: find.byType(ListTile),
        );
        final riverpodInsertBtn = find.descendant(
          of: riverpodTile,
          matching: find.byIcon(Icons.north_west),
        );
        await tester.tap(riverpodInsertBtn);
        await tester.pump();

        expect(textField.controller!.text, 'flutter riverpod');
        expect(
          textField.controller!.selection.baseOffset,
          'flutter riverpod'.length,
        );
        expect(textField.focusNode!.hasFocus, isTrue);
        expect(client.searchCalls, isEmpty);

        // Flush pending debounce timer cleanly before test ends
        await tester.pump(const Duration(milliseconds: 250));
      },
    );

    testWidgets(
      'submit hides keyboard & shows results + Filter; tapping bar returns to suggestions even after results exist; Clear resets & refocuses',
      (tester) async {
        final client = _FakeSearchInnertubeClient(
          onGetSuggestions: (query) async => [
            '$query full course',
            '$query tips',
          ],
          onSearch: (query, filter) async => sampleResultVideos,
        );
        final historyStore = _InMemorySearchHistoryStore(['dart basics']);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final textField = tester.widget<TextField>(find.byType(TextField));

        // Whitespace-only submit is ignored
        await tester.enterText(find.byType(TextField), '   ');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(client.searchCalls, isEmpty);

        // Submit actual search
        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        // Keyboard unfocused, Filter shown (no red dot yet), results rendered, history saved!
        expect(textField.focusNode!.hasFocus, isFalse);
        expect(find.byKey(const ValueKey('search_filter_button')), findsOneWidget);
        expect(find.byKey(const ValueKey('search_filter_active_dot')), findsNothing);
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);
        // The quick-filter strip reduces the lazy list viewport. Scroll to
        // render the second card instead of depending on the cache extent.
        await tester.scrollUntilVisible(
          find.text('YouTube Search UX Clone'),
          240,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ).first,
          maxScrolls: 5,
        );
        await tester.pumpAndSettle();
        expect(find.text('YouTube Search UX Clone'), findsOneWidget);

        expect(await historyStore.getHistory(), contains('flutter'));

        // Apply filter -> re-searches with filter & displays red active dot on Filter icon
        await tester.tap(find.byKey(const ValueKey('search_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
          of: find.byType(SearchFilterBottomSheet),
          matching: find.text('Video'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Áp dụng'));
        await tester.pumpAndSettle();

        expect(client.searchCalls.last.filter?.type, SearchContentType.video);
        expect(
          find.byKey(const ValueKey('search_filter_active_dot')),
          findsOneWidget,
        );

        // Tap search bar while viewing results -> refocuses keyboard & switches BACK to suggestions mode
        // EVEN THOUGH previous results were non-empty!
        await tester.tap(find.byType(TextField));
        await tester.pump();
        expect(textField.focusNode!.hasFocus, isTrue);
        expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);
        expect(find.text('Flutter Riverpod Deep Dive'), findsNothing);

        // Wait 200ms debounce -> live suggestions appear!
        await tester.pump(const Duration(milliseconds: 220));
        expect(find.text('flutter full course'), findsOneWidget);
        expect(find.text('flutter tips'), findsOneWidget);

        // Tap a live suggestion row -> submits that suggestion immediately!
        await tester.tap(find.text('flutter tips'));
        await tester.pumpAndSettle();
        expect(textField.controller!.text, 'flutter tips');
        expect(textField.focusNode!.hasFocus, isFalse);
        expect(client.searchCalls.last.query, 'flutter tips');
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);

        // Tap Clear (X) while in Results mode -> clears query, shows history, refocuses keyboard!
        await tester.tap(find.byKey(const ValueKey('search_clear_button')));
        await tester.pumpAndSettle();
        expect(textField.controller!.text, isEmpty);
        expect(textField.focusNode!.hasFocus, isTrue);
        expect(find.text('Lịch sử tìm kiếm'), findsOneWidget);
        expect(find.text('flutter tips'), findsOneWidget);
        expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);
      },
    );

    testWidgets(
      'empty search results show explicit empty state (not history); error state supports Retry; RefreshIndicator refreshes results',
      (tester) async {
        var attempt = 0;
        final client = _FakeSearchInnertubeClient(
          onSearch: (query, filter) async {
            attempt++;
            if (query == 'no_match_xyz') {
              return const [];
            }
            if (query == 'flaky' && attempt == 2) {
              throw Exception('Network timeout');
            }
            return sampleResultVideos;
          },
        );
        final historyStore = _InMemorySearchHistoryStore(['previous query']);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Empty search results -> shows "Không tìm thấy kết quả", NOT history!
        await tester.enterText(find.byType(TextField), 'no_match_xyz');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.text('Không tìm thấy kết quả'), findsOneWidget);
        expect(find.text('Lịch sử tìm kiếm'), findsNothing);
        expect(find.byKey(const ValueKey('search_filter_button')), findsOneWidget);

        // 2. Error search -> shows error + "Thử lại" button -> tapping Retry succeeds!
        await tester.tap(find.byKey(const ValueKey('search_clear_button')));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'flaky');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.textContaining('Network timeout'), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        await tester.tap(find.text('Thử lại'));
        await tester.pumpAndSettle();
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);

        // 3. Pull-to-refresh via RefreshIndicator triggers another search call
        final searchCallsBeforeRefresh = client.searchCalls.length;
        await tester.fling(
          find.byType(ListView),
          const Offset(0, 300),
          1000,
        );
        await tester.pumpAndSettle();
        expect(client.searchCalls.length, greaterThan(searchCallsBeforeRefresh));
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);
      },
    );

    test(
      'SearchNotifier ignores stale out-of-order suggestion responses and handles dispose safely',
      () async {
        final slowCompleter = Completer<List<String>>();
        final fastCompleter = Completer<List<String>>();
        final client = _FakeSearchInnertubeClient(
          onGetSuggestions: (query) {
            if (query == 'first') return slowCompleter.future;
            return fastCompleter.future;
          },
        );
        final container = ProviderContainer(
          overrides: [
            innertubeClientProvider.overrideWithValue(client),
            searchHistoryStoreProvider
                .overrideWithValue(_InMemorySearchHistoryStore()),
          ],
        );
        addTearDown(container.dispose);

        // Keep autoDispose provider alive during test
        final sub = container.listen(searchProvider, (_, _) {});
        addTearDown(sub.close);

        final notifier = container.read(searchProvider.notifier);
        notifier.onQueryChanged('first');
        await Future<void>.delayed(const Duration(milliseconds: 230));
        expect(client.suggestionQueries, ['first']);

        notifier.onQueryChanged('second');
        await Future<void>.delayed(const Duration(milliseconds: 230));
        expect(client.suggestionQueries, ['first', 'second']);

        // Second finishes first
        fastCompleter.complete(['second result']);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(searchProvider).suggestions, ['second result']);

        // First finishes late -> MUST NOT overwrite newer suggestions!
        slowCompleter.complete(['stale first result']);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(searchProvider).suggestions, ['second result']);
      },
    );

    test(
      'SearchNotifier safely ignores late search completion after clear() or dispose',
      () async {
        final searchCompleter = Completer<List<VideoItem>>();
        final client = _FakeSearchInnertubeClient(
          onSearch: (query, filter) => searchCompleter.future,
        );
        final container = ProviderContainer(
          overrides: [
            innertubeClientProvider.overrideWithValue(client),
            searchHistoryStoreProvider
                .overrideWithValue(_InMemorySearchHistoryStore()),
          ],
        );
        addTearDown(container.dispose);

        final sub = container.listen(searchProvider, (_, _) {});
        addTearDown(sub.close);

        final notifier = container.read(searchProvider.notifier);
        final searchFuture = notifier.performSearch('slow query');
        await Future<void>.delayed(Duration.zero);
        expect(container.read(searchProvider).isLoading, isTrue);

        // User taps Clear before slow search finishes
        notifier.clear();
        expect(container.read(searchProvider).showSuggestions, isTrue);
        expect(container.read(searchProvider).isLoading, isFalse);

        // Late response completes -> MUST NOT flip back to results!
        searchCompleter.complete(sampleResultVideos);
        await searchFuture;
        expect(container.read(searchProvider).showSuggestions, isTrue);
        expect(container.read(searchProvider).results, isEmpty);
      },
    );

    testWidgets(
      'renders cleanly without layout overflow on narrow 320px viewport with long queries and active filter badge',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const longQuery =
            'mot chuoi tim kiem rat dai de kiem tra tran layout tren man hinh nho 320px';
        final client = _FakeSearchInnertubeClient(
          onGetSuggestions: (_) async => [
            '$longQuery goi y 1 rat dai khong duoc overflow',
          ],
          onSearch: (_, _) async => const [],
        );
        final historyStore = _InMemorySearchHistoryStore([
          '$longQuery lich su rat dai khong duoc overflow',
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), longQuery);
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);

        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Không tìm thấy kết quả'), findsOneWidget);
      },
    );

    testWidgets(
      'Back while re-editing after results restores previous results (YouTube behavior); second Back pops SearchScreen; Back after Clear pops immediately',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          onSearch: (query, filter) async => sampleResultVideos,
        );
        final historyStore = _InMemorySearchHistoryStore();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Open Search from FeedScreen
        await tester.tap(
          find.descendant(
            of: find.byType(FeedScreen),
            matching: find.byIcon(Icons.search),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        // Submit search -> results visible
        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);

        // Tap search bar to re-edit & type a draft query
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'draft edit');
        await tester.pump();
        expect(find.text('Flutter Riverpod Deep Dive'), findsNothing);

        // First Back press (AppBar arrow) cancels editing -> restores 'flutter' results without popping!
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);
        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.controller!.text, 'flutter');
        expect(textField.focusNode!.hasFocus, isFalse);

        // Re-edit again and trigger Android system Back (PopScope) -> also restores results!
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'another draft');
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);
        expect(textField.controller!.text, 'flutter');

        // Second Back press (from Results mode) pops SearchScreen back to FeedScreen!
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        expect(find.byType(FeedScreen), findsOneWidget);

        // Re-open Search, search, tap Clear (X) -> Back now pops immediately!
        await tester.tap(
          find.descendant(
            of: find.byType(FeedScreen),
            matching: find.byIcon(Icons.search),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('search_clear_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
      },
    );

    testWidgets(
      'history stays immediately synced when cancelling an in-flight search, and filter resets on Clear (X) and on brand-new queries',
      (tester) async {
        final slowSearch = Completer<List<VideoItem>>();
        final client = _FakeSearchInnertubeClient(
          onSearch: (query, filter) {
            if (query == 'slow_cancel') return slowSearch.future;
            return Future.value(sampleResultVideos);
          },
        );
        final historyStore = _InMemorySearchHistoryStore();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Submit slow search -> immediately tap Clear (X) while still loading!
        await tester.enterText(find.byType(TextField), 'slow_cancel');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(find.bySemanticsLabel('Đang tìm kiếm'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('search_clear_button')));
        await tester.pump();

        // 'slow_cancel' MUST already appear in SearchHistoryView on screen!
        expect(find.text('Lịch sử tìm kiếm'), findsOneWidget);
        expect(find.text('slow_cancel'), findsOneWidget);
        slowSearch.complete(sampleResultVideos);
        await tester.pump();

        // 2. Submit 'flutter', apply Video filter, verify refresh/filter do NOT duplicate addQuery
        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final addCallsAfterSearch = historyStore.addQueryCalls;

        await tester.tap(find.byKey(const ValueKey('search_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
          of: find.byType(SearchFilterBottomSheet),
          matching: find.text('Video'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Áp dụng'));
        await tester.pumpAndSettle();
        expect(client.searchCalls.last.filter?.type, SearchContentType.video);
        expect(historyStore.addQueryCalls, addCallsAfterSearch);

        // 3. Edit bar & submit a brand-new query -> filter resets to default (YouTube behavior)
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'dart language');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(client.searchCalls.last.query, 'dart language');
        expect(client.searchCalls.last.filter?.hasActiveFilters, isFalse);
        expect(find.byKey(const ValueKey('search_filter_active_dot')), findsNothing);

        // 4. Apply filter again -> tap Clear (X) -> filter resets to default!
        await tester.tap(find.byKey(const ValueKey('search_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
          of: find.byType(SearchFilterBottomSheet),
          matching: find.text('Kênh'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Áp dụng'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('search_filter_active_dot')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('search_clear_button')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'dart language');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(client.searchCalls.last.filter?.hasActiveFilters, isFalse);
        expect(find.byKey(const ValueKey('search_filter_active_dot')), findsNothing);
      },
    );

    testWidgets(
      'pull-to-refresh error keeps existing results visible AND displays SnackBar feedback',
      (tester) async {
        var calls = 0;
        final client = _FakeSearchInnertubeClient(
          onSearch: (query, filter) async {
            calls++;
            if (calls == 1) return sampleResultVideos;
            throw Exception('Refresh offline');
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider
                  .overrideWithValue(_InMemorySearchHistoryStore()),
            ],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);

        // Pull to refresh -> throws 'Refresh offline'
        await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
        await tester.pumpAndSettle();

        // Existing results remain visible AND SnackBar surfaces the refresh error!
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.textContaining('Refresh offline'), findsOneWidget);
      },
    );

    testWidgets(
      'rapid Back then re-open Search mid-pop-transition starts fresh in empty editing mode without stale results or filters',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          onSearch: (query, filter) async => sampleResultVideos,
        );
        final historyStore = _InMemorySearchHistoryStore(['old item']);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Open Search #1, search 'flutter', apply filter
        await tester.tap(
          find.descendant(
            of: find.byType(FeedScreen),
            matching: find.byIcon(Icons.search),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('search_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
          of: find.byType(SearchFilterBottomSheet),
          matching: find.text('Video'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Áp dụng'));
        await tester.pumpAndSettle();
        expect(find.text('Flutter Riverpod Deep Dive'), findsOneWidget);

        final firstNotifier = ProviderScope.containerOf(
          tester.element(find.byType(SearchScreen)),
        ).read(searchProvider.notifier);

        // Press Back, pump only 50ms (mid-300ms MaterialPageRoute pop animation!)
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Immediately tap Search again while SearchScreen #1 is still animating out!
        await tester.tap(
          find.descendant(
            of: find.byType(FeedScreen),
            matching: find.byIcon(Icons.search),
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(
          ProviderScope.containerOf(tester.element(find.byType(SearchScreen)))
              .read(searchProvider.notifier),
          isNot(same(firstNotifier)),
        );

        // SearchScreen #2 MUST start clean in editing/history mode with empty box & no active filter!
        expect(find.byType(SearchScreen), findsOneWidget);
        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.controller!.text, isEmpty);
        expect(find.text('Lịch sử tìm kiếm'), findsOneWidget);
        expect(find.text('Flutter Riverpod Deep Dive'), findsNothing);
        expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);
      },
    );

    testWidgets(
      'interrupting an in-flight search via search bar does NOT set bogus hasSearched, and rapid double-tap on Feed/Library Search pushes only once',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final slowSearch = Completer<List<VideoItem>>();
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          onSearch: (_, _) => slowSearch.future,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider
                  .overrideWithValue(_InMemorySearchHistoryStore()),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Rapid double-tap Search icon on FeedScreen -> pushes only ONE SearchScreen
        final feedSearchBtn = find.descendant(
          of: find.byType(FeedScreen),
          matching: find.byIcon(Icons.search),
        );
        await tester.tap(feedSearchBtn);
        await tester.tap(feedSearchBtn, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        // Start a slow search, then tap the search bar BEFORE it completes
        await tester.enterText(find.byType(TextField), 'pending query');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(find.bySemanticsLabel('Đang tìm kiếm'), findsOneWidget);

        await tester.tap(find.byType(TextField));
        await tester.pump();
        // Pressing Back MUST pop SearchScreen directly (NOT restore fake empty results!)
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        expect(find.byType(FeedScreen), findsOneWidget);
        slowSearch.complete(sampleResultVideos);
      },
    );

    testWidgets(
      'FeedScreen suppresses viewport-idle prefetch if feed finishes while SearchScreen is open, and resumes idle prefetch after returning',
      (tester) async {
        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final feedCompleter = Completer<List<VideoItem>>();
        final client = _FakeSearchInnertubeClient(
          onGetHomeFeed: () => feedCompleter.future,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider
                  .overrideWithValue(_InMemorySearchHistoryStore()),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();

        // Tap Search BEFORE feed finishes loading
        await tester.tap(
          find.descendant(
            of: find.byType(FeedScreen),
            matching: find.byIcon(Icons.search),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        // Feed finishes loading WHILE SearchScreen is covering FeedScreen!
        feedCompleter.complete(const [sampleFeedVideo]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        // MUST NOT prefetch in background while covered by SearchScreen!
        expect(backend.watchPrefetchCalls, isEmpty);

        // Back out to FeedScreen -> idle prefetch cleanly schedules and runs after 450ms!
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 500));
        expect(backend.watchPrefetchCalls, hasLength(1));
        expect(backend.watchPrefetchCalls.single, ['feed_vid_1']);
      },
    );

    testWidgets(
      'ShortsScreen opening Search mid-fetchShortsFeed stays silent when feed arrives and plays Shorts on return; PiP exit does not hijack Watch audio',
      (tester) async {
        const pipChannel = MethodChannel('com.ktuber/system_player');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pipChannel, (_) async => true);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pipChannel, null);
        });

        final backend = _FakeBackend();
        final service = KtuberPlayerService(backend: backend);
        addTearDown(service.dispose);
        final shortsCompleter = Completer<List<ShortsItem>>();
        final client = _FakeSearchInnertubeClient(
          homeVideos: const [sampleFeedVideo],
          onFetchShortsFeed: () => shortsCompleter.future,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider
                  .overrideWithValue(_InMemorySearchHistoryStore()),
            ],
            child: const KTuberApp(),
          ),
        );
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );

        // Start Watch video in background miniplayer, then navigate to Shorts tab
        await container.read(playerProvider.notifier).playVideo(sampleFeedVideo);
        await tester.pump();
        await tester.tap(find.text('Shorts'));
        await tester.pump();
        await tester.pump();

        // Shorts feed is still loading -> tap Search before fetchShortsFeed resolves
        expect(container.read(shortsProvider).isLoading, isTrue);
        await tester.tap(find.byKey(const ValueKey('shorts_search_button')));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        // Shorts feed arrives while SearchScreen is open -> MUST stay silent!
        shortsCompleter.complete(sampleShorts);
        await tester.pump();
        await tester.pump();
        expect(backend.playedShortsIds, isEmpty);
        expect(container.read(shortsProvider).isPlaying, isFalse);

        // Press Back -> Shorts now activates, pauses Watch, and plays short_1!
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(backend.playedShortsIds, ['short_1']);
        expect(container.read(shortsProvider).isPlaying, isTrue);

        // Now test PiP while Search is open over Shorts (with background Watch playing):
        await container.read(playerProvider.notifier).playVideo(sampleFeedVideo);
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pump();
        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pump();
        await tester.pump();
        expect(container.read(playerProvider).isPlaying, isTrue);
        expect(container.read(shortsProvider).isPlaying, isFalse);

        await tester.tap(find.byKey(const ValueKey('shorts_search_button')));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        final mainPausesBeforePip = backend.pauseMainCalls;
        const codec = StandardMethodCodec();
        // Enter PiP -> PersistentShell hides browsing content
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          'com.ktuber/system_player',
          codec.encodeMethodCall(
            const MethodCall('onPipModeChanged', {'isInPip': true}),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        expect(container.read(isInPipModeProvider), isTrue);

        // Exit PiP -> Watch audio MUST keep playing (Shorts MUST NOT hijack!)
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          'com.ktuber/system_player',
          codec.encodeMethodCall(
            const MethodCall('onPipModeChanged', {'isInPip': false}),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(backend.pauseMainCalls, mainPausesBeforePip);
        expect(container.read(shortsProvider).isPlaying, isFalse);
      },
    );

    testWidgets(
      'deduplicates duplicate/blank live suggestions and renders cleanly at 1.6x accessibility text scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final client = _FakeSearchInnertubeClient(
          onGetSuggestions: (_) async => [
            '   ',
            'Flutter Tutorial',
            'flutter tutorial ',
            'Flutter Riverpod',
            'flutter riverpod',
          ],
          onSearch: (_, _) async => sampleResultVideos,
        );
        final historyStore = _InMemorySearchHistoryStore(['flutter tutorial']);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              innertubeClientProvider.overrideWithValue(client),
              searchHistoryStoreProvider.overrideWithValue(historyStore),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.6),
                ),
                child: child!,
              ),
              home: const SearchScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'flutter');
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);

        // 'flutter tutorial' appears ONCE (history) and 'Flutter Riverpod' appears ONCE (deduplicated)
        expect(find.text('flutter tutorial'), findsOneWidget);
        expect(find.text('Flutter Tutorial'), findsNothing);
        expect(find.text('Flutter Riverpod'), findsOneWidget);
        expect(find.text('flutter riverpod'), findsNothing);
      },
    );
  });
}
