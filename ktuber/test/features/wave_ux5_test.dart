import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/endpoints/comments_endpoint.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/stream_manifest.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/navigation/deep_link_handler.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/sponsor_block_service.dart';
import 'package:ktuber/core/player/storyboard_spec.dart';
import 'package:ktuber/core/storage/backup_restore_service.dart';
import 'package:ktuber/core/download/download_option.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/features/player/presentation/widgets/player_more_options_sheet.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/comments/presentation/widgets/comment_tile.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';
import 'package:ktuber/features/player/presentation/widgets/action_buttons_bar.dart';
import 'package:ktuber/features/player/presentation/widgets/caption_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/download_quality_dialog.dart';
import 'package:ktuber/features/player/providers/break_reminder_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';
import 'package:ktuber/features/playlist/providers/user_playlists_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';
import 'package:ktuber/features/sound_effects/providers/equalizer_provider.dart';

import '../core/player/player_service_test.dart' show FakeKtuberPlayerBackend;
import '../core/player/queue_fixture.dart' show clip;

const _enTrack = CaptionTrack(
  languageCode: 'en',
  name: 'English',
  url: 'https://www.youtube.com/api/timedtext?v=abc12345678&lang=en',
  isDefault: true,
);

const _enLines = [
  CaptionLine(
    start: Duration(seconds: 1),
    duration: Duration(seconds: 4),
    text: 'Hello world',
  ),
];
const _viTranslatedLines = [
  CaptionLine(
    start: Duration(seconds: 1),
    duration: Duration(seconds: 4),
    text: 'Xin chào thế giới',
  ),
];

class _StubClient extends InnertubeClient {
  final fetchedCaptionUrls = <String>[];

  @override
  Future<List<CaptionLine>> fetchCaptionLines(String url) async {
    fetchedCaptionUrls.add(url);
    return url.contains('tlang=vi') ? _viTranslatedLines : _enLines;
  }

  @override
  Future<WatchNextResponse> fetchWatchNext(String id) async =>
      WatchNextResponse(
        videoId: id,
        title: id,
        description: '',
        channelId: '',
        channelTitle: '',
      );
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeKtuberPlayerBackend backend;
  late _StubClient client;
  late ProviderContainer scope;

  Future<void> start(WidgetTester t) async {
    backend = FakeKtuberPlayerBackend();
    backend.onPlayVideo = (_, id) async => BackendPlayResult(
      videoId: id,
      durationMs: 60000,
      captionTracks: const [_enTrack],
    );
    final service = KtuberPlayerService(backend: backend);
    final startTime = t.binding.clock.now();
    client = _StubClient();
    scope = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
        breakReminderProvider.overrideWith(
          (ref) => BreakReminderNotifier(
            ref,
            now: () => t.binding.clock.now().difference(startTime),
          ),
        ),
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(scope.dispose);
    await scope.read(playerProvider.notifier).playVideo(clip('abc12345678'));
    backend.emit('main', 'firstFrame', {'textureId': 101});
    backend.emit('main', 'state', {'status': 'paused', 'positionMs': 2000});
    await t.pump();
  }

  Future<void> watch(WidgetTester t) async {
    await start(t);
    t.view.physicalSize = const Size(430, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: Scaffold(body: VideoPlayerView(onCollapse: () {})),
        ),
      ),
    );
    await t.pump();
  }

  testWidgets(
    'connected Watch sheet accepts primary translation and rejects stale attempts',
    (t) async {
      await watch(t);
      await t.tap(find.byTooltip('Cài đặt'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Phụ đề (CC)'));
      await t.tap(find.text('Phụ đề (CC)'));
      await t.pumpAndSettle();
      await t.tap(find.text('Dịch tự động'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Tiếng Việt'));
      await t.tap(find.text('Tiếng Việt'));
      await t.pumpAndSettle();
      expect(client.fetchedCaptionUrls.single, contains('tlang=vi'));
      expect(
        scope.read(playerProvider).selectedCaptionTrack?.isTranslated,
        isTrue,
      );
      expect(find.text('Xin chào thế giới'), findsOneWidget);
      await t.tap(find.byTooltip('Cài đặt'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Phụ đề (CC)'));
      await t.tap(find.text('Phụ đề (CC)'));
      await t.pumpAndSettle();
      final sheet = t.widget<CaptionSelectorSheet>(
        find.byType(CaptionSelectorSheet),
      );
      sheet.onSelected(
        const CaptionTrack(
          languageCode: 'vi',
          name: 'Tiếng Việt',
          url: 'https://unrelated/',
          isTranslated: true,
          translationSource: _enTrack,
        ),
      );
      expect(client.fetchedCaptionUrls, hasLength(1));
      backend.emit('main', 'timeline', {'sourceAttemptId': 2});
      backend.emit('main', 'captionsChanged', {
        'sourceAttemptId': 2,
        'captionTracks': [_enTrack.toJson()],
      });
      await t.pump();
      sheet.onSelected(_enTrack.translatedTo('ja', '日本語'));
      await t.pump();
      expect(
        scope.read(playerProvider).selectedCaptionTrack?.languageCode,
        'vi',
      );
      expect(
        client.fetchedCaptionUrls.any((url) => url.contains('tlang=ja')),
        isFalse,
      );
    },
  );

  testWidgets(
    'Watch seek bar reuses parsed storyboards until replaced or revoked',
    (t) async {
      await watch(t);
      StoryboardSpec? preview() =>
          t.widget<PlayerSeekBar>(find.byType(PlayerSeekBar)).storyboard;
      const raw = 'https://i.ytimg.com/sheet|160#90#120#5#5#2000#M#sig';
      backend.emit('main', 'timeline', {'storyboardSpec': raw});
      await t.pump();
      await t.pump();
      final spec = preview();
      expect(spec, isNotNull);
      for (var i = 0; i < 100; i++) {
        backend.emit('main', 'progress', {
          'positionMs': i * 250,
          'durationMs': 60000,
        });
        await t.pump();
        expect(preview(), same(spec));
      }
      backend.emit('main', 'timeline', {'storyboardSpec': '${raw}2'});
      await t.pump();
      await t.pump();
      expect(preview()?.rawSpec, '${raw}2');
      backend.emit('main', 'timeline', {'sourceAttemptId': 2});
      await t.pump();
      await t.pump();
      expect(preview(), isNull);
    },
  );

  testWidgets('break reminder accumulates 14-second slices, not the pauses', (
    t,
  ) async {
    await start(t);
    final settings = scope.read(settingsProvider.notifier);
    settings.setBreakReminderMinutes(15);
    final reminder = scope.read(breakReminderProvider.notifier);
    for (var i = 0; i < 65; i++) {
      backend.emit('main', 'state', {'status': 'playing'});
      await t.pump();
      await t.pump(const Duration(seconds: 14));
      backend.emit('main', 'state', {'status': 'paused'});
      await t.pump();
      await t.pump(const Duration(seconds: 30));
      if (i < 64) {
        expect(scope.read(breakReminderProvider).isDue, isFalse);
        expect(
          scope.read(breakReminderProvider).accumulatedSeconds,
          (i + 1) * 14,
        );
      }
    }
    expect(scope.read(breakReminderProvider).isDue, isTrue);
    expect(
      backend.calls.where(
        (c) => c.method == 'pause' && c.args['slot'] == 'main',
      ),
      hasLength(1),
    );
    reminder.dismiss();
    expect(backend.calls.where((c) => c.method == 'resume'), isEmpty);
    reminder.recordElapsed(const Duration(minutes: 5));
    settings.setBreakReminderMinutes(0);
    expect(scope.read(breakReminderProvider).accumulatedSeconds, 0);
  });

  for (final replace in [false, true]) {
    testWidgets(
      'reminder only resumes the Short it paused (replaced: $replace)',
      (t) async {
        await start(t);
        final shorts = scope.read(shortsProvider.notifier);
        shorts.state = const ShortsState(
          items: [
            ShortsItem(videoId: 'B', title: 'B'),
            ShortsItem(videoId: 'C', title: 'C'),
          ],
        );
        await shorts.setActive(true);
        backend.emit('shorts', 'state', {'videoId': 'B', 'status': 'playing'});
        await t.pump();
        scope.read(settingsProvider.notifier).setBreakReminderMinutes(15);
        final reminder = scope.read(breakReminderProvider.notifier);
        reminder.recordElapsed(const Duration(minutes: 15));
        await t.pump();
        expect(scope.read(shortsProvider).isPlaying, isFalse);
        if (replace) {
          shorts.setIndex(1);
          await t.pump();
          expect(scope.read(shortsProvider).activeVideoId, 'C');
          shorts.togglePlay();
          await t.pump();
        }
        backend.calls.clear();
        reminder.dismiss(resumePlayback: true);
        await t.pump();
        expect(
          backend.calls
              .where((c) => c.method == 'resume')
              .map((c) => c.args['slot']),
          replace ? isEmpty : ['shorts'],
        );
        expect(scope.read(playerProvider).isPlaying, isFalse);
        await shorts.setActive(false);
        await t.pump(const Duration(seconds: 1));
      },
    );
  }

  test('StoryboardSpec parses multi-tier spec and resolves sheet coordinates', () {
    const raw =
        'https://i.ytimg.com/sb/abc/storyboard3_L\$L/\$N.jpg?sqp=xyz'
        '|48#27#100#10#10#0#default#sig0'
        '|80#45#120#10#10#2000#M\$M#sig1'
        '|160#90#120#5#5#2000#M\$M#sig2';
    final spec = StoryboardSpec.tryParse(raw);
    expect(spec, isNotNull);
    expect(spec!.levels, hasLength(3));
    expect(spec.preferredLevel.frameWidth, 160);
    expect(spec.preferredLevel.levelIndex, 2);

    final frame = spec.frameAt(const Duration(seconds: 54));
    expect(frame, isNotNull);
    expect(
      frame!.sheetUrl,
      'https://i.ytimg.com/sb/abc/storyboard3_L2/M1.jpg?sqp=xyz&sigh=sig2',
    );
    expect(frame.col, 2);
    expect(frame.row, 0);
    expect(frame.frameWidth, 160);
    expect(frame.frameHeight, 90);

    expect(StoryboardSpec.tryParse('invalid-spec'), isNull);
    expect(StoryboardSpec.tryParse(''), isNull);
  });

  testWidgets(
    'Auto-translate captions works for single-track bilingual dual subtitles',
    (t) async {
      final backend = FakeKtuberPlayerBackend();
      backend.onPlayVideo = (_, id) async => BackendPlayResult(
        videoId: id,
        durationMs: 60000,
        captionTracks: const [_enTrack],
      );
      final service = KtuberPlayerService(backend: backend);
      final client = _StubClient();
      final scope = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(scope.dispose);

      final translated = _enTrack.translatedTo('vi', 'Tiếng Việt');
      expect(translated.isTranslated, isTrue);
      expect(translated.url, contains('tlang=vi'));
      expect(translated.languageCode, 'vi');

      await scope.read(playerProvider.notifier).playVideo(clip('cc1'));
      await scope.read(playerProvider.notifier).selectCaptionTrack(_enTrack);

      await t.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  final s = ref.watch(playerProvider);
                  return CaptionSelectorSheet(
                    tracks: s.captionTracks,
                    selectedTrack: s.selectedCaptionTrack,
                    secondaryTrack: s.secondaryCaptionTrack,
                    onSelected: ref
                        .read(playerProvider.notifier)
                        .selectCaptionTrack,
                    onSecondarySelected: ref
                        .read(playerProvider.notifier)
                        .selectSecondaryCaption,
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('Phụ đề phụ (Song ngữ)'), findsOneWidget);
      expect(find.text('Dịch tự động'), findsOneWidget);

      await t.tap(find.text('Phụ đề phụ (Song ngữ)'));
      await t.pumpAndSettle();
      await t.tap(find.text('Tiếng Việt').first);
      await t.pumpAndSettle();

      final s = scope.read(playerProvider);
      expect(s.secondaryCaptionTrack?.isTranslated, isTrue);
      expect(s.secondaryCaptionLines, _viTranslatedLines);
      expect(client.fetchedCaptionUrls.last, contains('tlang=vi'));
    },
  );

  testWidgets(
    'Equalizer supports Loudness boost, Skip Silence, new presets and Reset',
    (t) async {
      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      await service.initialize();
      final scope = ProviderContainer(
        overrides: [playerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(service.dispose);
      addTearDown(scope.dispose);

      scope.read(playerProvider.notifier);

      final eq = scope.read(equalizerProvider.notifier);
      eq.toggleEnabled(true);
      eq.setPreset('Podcast / Giọng nói');
      eq.setLoudnessBoost(0.7);
      await t.pump();

      final eqCall = backend.calls.lastWhere((c) => c.method == 'setEqualizer');
      expect(eqCall.args['loudnessGainMb'], 700);
      expect(scope.read(equalizerProvider).preset, 'Podcast / Giọng nói');

      eq.reset();
      await t.pump();
      expect(scope.read(equalizerProvider).loudnessBoost, 0.0);
      expect(scope.read(equalizerProvider).preset, 'Bình thường');

      await t.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: EqualizerScreen()),
        ),
      );
      expect(find.text('Tăng âm lượng (Loudness +10 dB)'), findsOneWidget);
      expect(find.text('Bỏ qua khoảng lặng (Skip Silence)'), findsOneWidget);

      await t.ensureVisible(find.text('Bỏ qua khoảng lặng (Skip Silence)'));
      await t.tap(find.text('Bỏ qua khoảng lặng (Skip Silence)'));
      await t.pumpAndSettle();

      expect(scope.read(settingsProvider).skipSilence, isTrue);
      expect(
        backend.calls.any(
          (c) => c.method == 'setSkipSilence' && c.args['enabled'] == true,
        ),
        isTrue,
      );
    },
  );

  test(
    'SponsorBlock category filter updates active segments immediately and roundtrips backup',
    () async {
      final dir = await Directory.systemTemp.createTemp('wave_ux5_sb');
      addTearDown(() => dir.delete(recursive: true));
      final settingsStore = SettingsStore(directoryProvider: () async => dir);
      final playlistsStore = JsonPlaylistsStore(
        directoryProvider: () async => dir,
      );
      final subsStore = JsonSubscriptionsStore(
        directoryProvider: () async => dir,
      );
      final historyStore = WatchHistoryStore(
        directoryProvider: () async => dir,
      );
      final backup = BackupRestoreService(
        settings: settingsStore,
        playlists: playlistsStore,
        subscriptions: subsStore,
        history: historyStore,
        directoryProvider: () async => dir,
      );

      final httpClient = MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'videoID': 'sb_cat',
                'segments': [
                  {
                    'UUID': 'seg-sponsor',
                    'category': 'sponsor',
                    'segment': [5, 15],
                  },
                  {
                    'UUID': 'seg-intro',
                    'category': 'intro',
                    'segment': [20, 25],
                  },
                ],
              },
            ]),
          ),
          200,
        ),
      );
      addTearDown(httpClient.close);

      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      final stubClient = _StubClient();
      final scope = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(settingsStore),
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(stubClient),
          sponsorBlockServiceProvider.overrideWithValue(
            SponsorBlockService(httpClient),
          ),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(stubClient.dispose);
      addTearDown(scope.dispose);

      await scope.read(settingsProvider.notifier).ready;
      scope.read(settingsProvider.notifier).setSponsorBlockEnabled(true);
      await scope.read(playerProvider.notifier).playVideo(clip('sb_cat'));
      backend.emit('main', 'state', {'status': 'playing'});
      await _flush();

      expect(scope.read(playerProvider).sponsorSegments, hasLength(2));

      scope
          .read(settingsProvider.notifier)
          .toggleSponsorBlockCategory('intro', false);
      await _flush();

      expect(
        scope.read(playerProvider).sponsorSegments.map((s) => s.category),
        ['sponsor'],
      );

      final exported = await backup.exportJson();
      scope.read(settingsProvider.notifier).setSponsorBlockCategories(
        SettingsStore.defaultSponsorCategories,
      );
      await _flush();
      await backup.restoreJson(exported);
      final restored = await settingsStore.load();
      expect(restored['sponsorBlockCategories'], isNot(contains('intro')));
    },
  );

  testWidgets(
    'Comments parses and displays Pinned & Creator Heart badges and side-panel mode',
    (t) async {
      final parsed = CommentsEndpoint.parse({
        'onResponseReceivedEndpoints': [
          {
            'reloadContinuationItemsCommand': {
              'continuationItems': [
                {
                  'commentThreadRenderer': {
                    'comment': {
                      'commentRenderer': {
                        'commentId': 'c1',
                        'authorText': {'simpleText': 'Fan #1'},
                        'contentText': {'simpleText': 'Tuyệt vời!'},
                        'publishedTimeText': {'simpleText': '1 giờ trước'},
                        'pinnedCommentBadge': {
                          'pinnedCommentBadgeRenderer': {
                            'label': {'simpleText': 'Pinned'},
                          },
                        },
                        'actionButtons': {
                          'commentActionButtonsRenderer': {
                            'creatorHeart': {
                              'creatorHeartRenderer': {'isHearted': true},
                            },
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
      });
      expect(parsed.threads, hasLength(1));
      expect(parsed.threads.single.isPinned, isTrue);
      expect(parsed.threads.single.isHearted, isTrue);

      var closed = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommentsBottomSheet(
              isSidePanel: true,
              onClose: () => closed = true,
              commentCountText: '1',
              comments: parsed.threads,
              onLoadMore: () {},
              onTimestampTap: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('Đã ghim'), findsOneWidget);
      expect(find.text('Tim chủ kênh'), findsOneWidget);
      expect(find.byType(CommentTile), findsOneWidget);

      await t.tap(find.byTooltip('Đóng bình luận'));
      expect(closed, isTrue);
    },
  );

  testWidgets(
    'ActionButtonsBar shows Watch Later & Downloaded states; DownloadQualityDialog badges downloaded option',
    (t) async {
      var watchLaterTapped = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActionButtonsBar(
              isLiked: false,
              isSavedWatchLater: true,
              isDownloaded: true,
              onLike: () {},
              onShare: () {},
              onWatchLater: () => watchLaterTapped = true,
              onSavePlaylist: () {},
              onBackgroundPlay: () {},
              onPiP: () {},
              onDownload: () {},
            ),
          ),
        ),
      );
      expect(find.text('Đã lưu Xem sau'), findsOneWidget);
      expect(find.text('Đã tải'), findsOneWidget);
      await t.tap(find.text('Đã lưu Xem sau'));
      expect(watchLaterTapped, isTrue);

      const manifest = StreamManifest(
        videoId: 'dl1',
        videoStreams: [],
        audioStreams: [
          StreamFormat(
            itag: 140,
            url: 'https://example.com/audio.m4a',
            mimeType: 'audio/mp4; codecs="mp4a.40.2"',
            bitrate: 128000,
          ),
        ],
        progressiveStreams: [
          StreamFormat(
            itag: 18,
            url: 'https://example.com/360p.mp4',
            mimeType: 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
            height: 360,
            qualityLabel: '360p',
            bitrate: 500000,
          ),
        ],
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DownloadQualityDialog(
              manifest: manifest,
              videoTitle: 'Demo',
              downloadedKeys: {
                DownloadQualityDialog.optionKey(
                  DownloadOption(manifest.progressiveStreams.single),
                ),
              },
              onSelectOption: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('Đã tải'), findsOneWidget);
    },
  );

  testWidgets('download badge identifies only the completed language and bitrate', (t) async {
    const english = StreamFormat(
      itag: 140, url: 'https://example.test/en.m4a', mimeType: 'audio/mp4',
      bitrate: 96000, audioTrack: AudioTrack(id: 'en.4', displayName: 'English'),
    );
    const vietnamese = StreamFormat(
      itag: 140, url: 'https://example.test/vi.m4a', mimeType: 'audio/mp4',
      bitrate: 96000, audioTrack: AudioTrack(id: 'vi.4', displayName: 'Tiếng Việt'),
    );
    const lowerBitrate = StreamFormat(
      itag: 140, url: 'https://example.test/en-low.m4a', mimeType: 'audio/mp4',
      bitrate: 64000, audioTrack: AudioTrack(id: 'en.4', displayName: 'English'),
    );
    const differentItag = StreamFormat(
      itag: 139, url: 'https://example.test/en-other.m4a', mimeType: 'audio/mp4',
      bitrate: 96000, audioTrack: AudioTrack(id: 'en.4', displayName: 'English'),
    );
    const manifest = StreamManifest(
      videoId: 'v', videoStreams: [], progressiveStreams: [],
      audioStreams: [english, vietnamese, lowerBitrate, differentItag],
    );
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: DownloadQualityDialog(
        manifest: manifest, videoTitle: 'Demo',
        downloadedKeys: {DownloadQualityDialog.optionKey(const DownloadOption(english, isAudioOnly: true))},
        onSelectOption: (_) {},
      )),
    ));
    expect(t.widgetList<PlayerOption>(find.byType(PlayerOption))
        .where((option) => option.label.endsWith('(.m4a)')), hasLength(4));
    expect(find.text('Đã tải'), findsOneWidget);
    final row = find.ancestor(of: find.text('Đã tải'), matching: find.byType(PlayerOption));
    expect(t.widget<PlayerOption>(row).label, contains('English'));
  });

  testWidgets(
    'Library pins Watch Later/Liked & allows creating playlist; PlaylistScreen filters and sorts',
    (t) async {
      final playlistsStore = JsonPlaylistsStore();
      final notifier = UserPlaylistsNotifier(playlistsStore);
      await notifier.loadPlaylists();
      final custom = await notifier.createPlaylist('Nhạc Việt');
      await notifier.addVideoToPlaylist(
        custom.id,
        'v1',
        video: const VideoItem(
          id: 'v1',
          title: 'Bản tình ca mùa đông',
          author: 'Ca sĩ B',
          duration: '05:00',
          thumbnailUrl: '',
        ),
      );
      await notifier.addVideoToPlaylist(
        custom.id,
        'v2',
        video: const VideoItem(
          id: 'v2',
          title: 'Ánh nắng của anh',
          author: 'Ca sĩ A',
          duration: '03:15',
          thumbnailUrl: '',
        ),
      );

      final scope = ProviderContainer(
        overrides: [userPlaylistsProvider.overrideWith((_) => notifier)],
      );
      addTearDown(scope.dispose);

      await t.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: LibraryScreen()),
        ),
      );
      await t.pump();
      expect(find.byTooltip('Tạo danh sách phát mới'), findsOneWidget);

      await t.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(home: PlaylistScreen(localPlaylistId: custom.id)),
        ),
      );
      await t.pump();

      expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));

      await t.tap(find.byTooltip('Tìm trong danh sách phát'));
      await t.pump();
      await t.enterText(
        find.byKey(const ValueKey('playlist_search_field')),
        'anh nang',
      );
      await t.pump();
      expect(find.byType(PlaylistItemTile), findsOneWidget);
      expect(find.text('Ánh nắng của anh'), findsOneWidget);

      await t.tap(find.byTooltip('Đóng tìm kiếm'));
      await t.pump();
      await t.tap(find.byTooltip('Sắp xếp danh sách phát'));
      await t.pumpAndSettle();
      await t.tap(find.text('Thời lượng ngắn → dài'));
      await t.pumpAndSettle();
      expect(
        t.widget<PlaylistItemTile>(find.byType(PlaylistItemTile).first).video.id,
        'v2',
      );
    },
  );

  test(
    'InnertubeClient uses configurable global gl and DeepLinkHandler parses #t=, start=, index=, music.youtube.com',
    () async {
      String? sentGl;
      final mockHttp = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentGl = body['context']?['client']?['gl'] as String?;
        return http.Response.bytes(
          utf8.encode(jsonEncode({'contents': {}})),
          200,
        );
      });
      final client = InnertubeClient(httpClient: mockHttp);
      addTearDown(client.dispose);

      client.setDefaultGl('JP');
      expect(client.defaultGl, 'JP');
      await client.getHomeFeedPage();
      expect(sentGl, 'JP');

      final hashLink = parseYouTubeUrl('https://youtu.be/dQw4w9WgXcQ#t=1m30s');
      expect(hashLink?.id, 'dQw4w9WgXcQ');
      expect(hashLink?.start, const Duration(seconds: 90));

      final startLink = parseYouTubeUrl(
        'https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ?start=45',
      );
      expect(startLink?.id, 'dQw4w9WgXcQ');
      expect(startLink?.start, const Duration(seconds: 45));

      final musicLink = parseYouTubeUrl(
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=PL12345&index=4',
      );
      expect(musicLink?.id, 'dQw4w9WgXcQ');
      expect(musicLink?.playlistId, 'PL12345');
      expect(musicLink?.playlistIndex, 3);
    },
  );

  test(
    'BreakReminder pauses playback at threshold and resumes on dismiss; Shorts speed persists across 2x hold',
    () async {
      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      final client = _StubClient();
      final scope = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(service.dispose);
      addTearDown(client.dispose);
      addTearDown(scope.dispose);

      await scope.read(playerProvider.notifier).playVideo(clip('br1'));
      backend.emit('main', 'state', {'status': 'playing'});
      await _flush();

      scope.read(settingsProvider.notifier).setBreakReminderMinutes(15);
      final reminder = scope.read(breakReminderProvider.notifier);
      reminder.recordElapsed(const Duration(minutes: 10));
      expect(scope.read(breakReminderProvider).isDue, isFalse);

      reminder.recordElapsed(const Duration(minutes: 5));
      expect(scope.read(breakReminderProvider).isDue, isTrue);
      expect(scope.read(breakReminderProvider).dueMinutes, 15);
      expect(backend.calls.any((c) => c.method == 'pause'), isTrue);
      backend.emit('main', 'state', {'status': 'paused'});
      await _flush();

      reminder.dismiss(resumePlayback: true);
      await _flush();
      expect(scope.read(breakReminderProvider).isDue, isFalse);
      expect(backend.calls.any((c) => c.method == 'resume'), isTrue);

      await service.playShort('s1');
      final shorts = ShortsNotifier(
        client: client,
        playerService: service,
      );
      addTearDown(shorts.dispose);
      shorts.state = shorts.state.copyWith(
        items: const [ShortsItem(videoId: 's1', title: 'Short 1')],
        isActive: true,
        isPlaying: true,
        activeVideoId: 's1',
      );
      await shorts.setPlaybackSpeed(1.5);
      expect(shorts.state.playbackSpeed, 1.5);
      await shorts.holdSpeed('s1', true);
      await shorts.holdSpeed('s1', false);
      final rateCalls = backend.calls
          .where((c) => c.method == 'setPlaybackRate')
          .map((c) => c.args['rate'])
          .toList();
      expect(rateCalls.last, 1.5);
    },
  );

  testWidgets(
    'PersistentShell adapts between BottomNavigationBar on phone and NavigationRail on tablet',
    (t) async {
      final backend = FakeKtuberPlayerBackend();
      final service = KtuberPlayerService(backend: backend);
      final scope = ProviderContainer(
        overrides: [playerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(service.dispose);
      addTearDown(scope.dispose);

      Widget app() => UncontrolledProviderScope(
        container: scope,
        child: const MaterialApp(
          home: PersistentShell(
            tabs: [
              Center(child: Text('Tab 0')),
              Center(child: Text('Tab 1')),
              Center(child: Text('Tab 2')),
              Center(child: Text('Tab 3')),
            ],
          ),
        ),
      );

      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(app());
      await t.pump();
      expect(find.byType(BottomNavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      t.view.physicalSize = const Size(960, 720);
      await t.pumpWidget(app());
      await t.pump();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(BottomNavigationBar), findsNothing);
    },
  );
}
