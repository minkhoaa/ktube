import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/caption_track.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/live_chat_item.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/player/sponsor_block_service.dart';
import 'package:ktuber/core/storage/backup_restore_service.dart';
import 'package:ktuber/core/storage/local_playlists_store.dart';
import 'package:ktuber/core/storage/local_subscriptions_store.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/storage/watch_history_store.dart';
import 'package:ktuber/core/theme/yt_theme.dart';
import 'package:ktuber/features/player/presentation/widgets/caption_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/caption_selector_sheet.dart';
import 'package:ktuber/features/player/presentation/widgets/live_chat_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';
import 'package:ktuber/features/player/presentation/widgets/transcript_bottom_sheet.dart';
import 'package:ktuber/features/player/providers/live_chat_provider.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

import '../core/player/player_service_test.dart' show FakeKtuberPlayerBackend;
import '../core/player/queue_fixture.dart' show clip;

const vi = CaptionTrack(
  languageCode: 'vi',
  name: 'Tiếng Việt',
  url: 'vi',
  isDefault: true,
);
const en = CaptionTrack(languageCode: 'en', name: 'English', url: 'en');
const viLines = [
  CaptionLine(
    start: Duration(seconds: 2),
    duration: Duration(seconds: 4),
    text: 'Xin chào',
  ),
  CaptionLine(
    start: Duration(seconds: 14),
    duration: Duration(seconds: 4),
    text: 'Tiếng Việt',
  ),
];
const enLines = [
  CaptionLine(
    start: Duration(seconds: 2),
    duration: Duration(seconds: 4),
    text: 'Hello',
  ),
];

class _Client extends InnertubeClient {
  final captions = <String>[];
  bool failOnce = false;

  @override
  Future<List<CaptionLine>> fetchCaptionLines(String url) async {
    captions.add(url);
    if (failOnce) {
      failOnce = false;
      throw StateError('temporary captions failure');
    }
    return url == vi.url ? viLines : enLines;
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

class _Harness {
  _Harness({SponsorBlockService? sponsor}) {
    backend.onPlayVideo = (_, id) async => BackendPlayResult(
      videoId: id,
      durationMs: 60000,
      captionTracks: const [vi, en],
    );
    final service = KtuberPlayerService(backend: backend);
    scope = ProviderContainer(
      overrides: [
        playerServiceProvider.overrideWithValue(service),
        innertubeClientProvider.overrideWithValue(client),
        if (sponsor != null)
          sponsorBlockServiceProvider.overrideWithValue(sponsor),
      ],
    );
    addTearDown(service.dispose);
    addTearDown(client.dispose);
    addTearDown(scope.dispose);
  }

  final backend = FakeKtuberPlayerBackend();
  final client = _Client();
  late final ProviderContainer scope;
  PlayerNotifier get player => scope.read(playerProvider.notifier);
  KtuberPlayerState get state => scope.read(playerProvider);
  SettingsNotifier get settings => scope.read(settingsProvider.notifier);
  Iterable<int> get seeks => backend.calls
      .where((call) => call.method == 'seekTo')
      .map((call) => call.args['positionMs'] as int);

  Future<void> play([String id = 'wave-ux4']) async {
    await player.playVideo(clip(id), startPositionMs: 0);
    backend.emit('main', 'state', {'status': 'playing'});
  }

  void progress(int ms) => backend.emit('main', 'progress', {
    'positionMs': ms,
    'durationMs': 60000,
    'confirmedPositionMs': ms,
  });

  Widget screen(Widget body) => UncontrolledProviderScope(
    container: scope,
    child: MaterialApp(home: Scaffold(body: body)),
  );
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'SponsorBlock only sends the prefix, filters collisions and caches',
    () async {
      const id = 'wave-ux4';
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        final prefix = sha256
            .convert(utf8.encode(id))
            .toString()
            .substring(0, 4);
        expect(request.url.host, 'sponsor.ajay.app');
        expect(request.url.path, '/api/skipSegments/$prefix');
        expect(request.url.toString(), isNot(contains(id)));
        expect(
          jsonDecode(request.url.queryParameters['categories']!),
          contains('sponsor'),
        );
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'videoID': 'collision',
                'segments': [
                  {
                    'UUID': 'other',
                    'category': 'sponsor',
                    'segment': [1, 2],
                  },
                ],
              },
              {
                'videoID': id,
                'segments': [
                  {
                    'UUID': 'đoạn-1',
                    'category': 'intro',
                    'segment': [2.125, 5],
                  },
                  {
                    'UUID': 'invalid',
                    'category': 'sponsor',
                    'segment': [8, 7],
                  },
                ],
              },
            ]),
          ),
          200,
        );
      });
      addTearDown(client.close);
      final service = SponsorBlockService(client);
      final segments = await service.fetchSegments(id);
      expect(segments.single.uuid, 'đoạn-1');
      expect(segments.single.start.inMilliseconds, 2125);
      expect(segments.single.label, 'đoạn mở đầu');
      expect(await service.fetchSegments(id), same(segments));
      expect(calls, 1);
      expect(
        await SponsorBlockService(
          MockClient((_) async => http.Response('', 404)),
        ).fetchSegments(id),
        isEmpty,
      );
      expect(
        await SponsorBlockService(
          MockClient((_) async => throw const SocketException('offline')),
        ).fetchSegments(id),
        isEmpty,
      );
    },
  );

  test(
    'SponsorBlock is opt-in, auto skips and respects undo/manual mode',
    () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'videoID': 'wave-ux4',
                'segments': [
                  {
                    'UUID': 's1',
                    'category': 'sponsor',
                    'segment': [10, 20],
                  },
                  {
                    'UUID': 's2',
                    'category': 'intro',
                    'segment': [30, 35],
                  },
                ],
              },
            ]),
          ),
          200,
        );
      });
      addTearDown(client.close);
      final h = _Harness(sponsor: SponsorBlockService(client));
      await h.play();
      await _flush();
      expect(calls, 0);
      h.settings.setSponsorBlockEnabled(true);
      await _flush();
      expect(h.state.sponsorSegments, hasLength(2));
      h.progress(11000);
      await _flush();
      expect(h.seeks, [20000]);
      expect(h.state.sponsorUndo?.uuid, 's1');
      await h.player.undoSponsorSkip();
      h.progress(12000);
      await _flush();
      expect(h.seeks, [20000, 10000]);
      h.settings.setSponsorBlockAutoSkip(false);
      h.progress(31000);
      await _flush();
      expect(h.state.sponsorSkipOffer?.uuid, 's2');
      await h.player.skipSponsor(h.state.sponsorSkipOffer!);
      expect(h.seeks, [20000, 10000, 35000]);
      await h.player.stop();
      expect(h.state.sponsorSegments, isEmpty);
    },
  );

  test(
    'a paused sponsor offer and its callback respect changes to B',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode([
            {
              'videoID': 'wave-ux4',
              'segments': [
                {
                  'UUID': 's',
                  'category': 'sponsor',
                  'segment': [15, 30],
                },
              ],
            },
          ]),
          200,
        ),
      );
      addTearDown(client.close);
      final h = _Harness(sponsor: SponsorBlockService(client));
      await h.play();
      h.settings.setSponsorBlockAutoSkip(false);
      h.settings.setSponsorBlockEnabled(true);
      await _flush();
      h.progress(16000);
      h.backend.emit('main', 'state', {'status': 'paused'});
      await _flush();
      final stale = h.state.sponsorSkipOffer!;
      h.player.setAbLoopStart(const Duration(seconds: 10));
      for (final b in [20, 30]) {
        h.player.setAbLoopEnd(Duration(seconds: b));
        expect(h.state.sponsorSkipOffer, isNull);
        await h.player.skipSponsor(stale);
        expect(h.seeks, isEmpty);
      }
      h.player.setAbLoopEnd(const Duration(seconds: 31));
      expect(h.state.sponsorSkipOffer, stale);
      await h.player.skipSponsor(stale);
      expect(h.seeks, [30000]);
    },
  );

  test(
    'A–B rejects a short range, loops on ticks and completion, resets on change',
    () async {
      final h = _Harness();
      await h.play();
      await _flush();
      h.player.setAbLoopStart(const Duration(seconds: 12));
      h.player.setAbLoopEnd(const Duration(seconds: 11));
      expect(h.state.abLoopEnd, isNull);
      h.player.setAbLoopEnd(const Duration(seconds: 25));
      h.progress(25000);
      await _flush();
      expect(h.seeks, [12000]);
      h.backend.emit('main', 'state', {'status': 'completed'});
      await _flush();
      expect(h.seeks, [12000, 12000]);
      expect(h.state.isPlaying, isTrue);
      await h.play('next');
      expect(h.state.abLoopStart, isNull);
      expect(h.state.abLoopEnd, isNull);
    },
  );

  testWidgets('seek bar puts sponsor color and A–B markers on the timeline', (
    t,
  ) async {
    const segment = SponsorSegment(
      uuid: 'sponsor-marker',
      category: 'intro',
      start: Duration(seconds: 4),
      end: Duration(seconds: 8),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerSeekBar(
            position: Duration.zero,
            duration: const Duration(seconds: 60),
            bufferPosition: Duration.zero,
            onSeek: (_) {},
            abLoopStart: const Duration(seconds: 12),
            abLoopEnd: const Duration(seconds: 25),
            sponsorSegments: const [segment],
          ),
        ),
      ),
    );
    expect(
      t.widget<ColoredBox>(find.byKey(const ValueKey('sponsor-marker'))).color,
      segment.color,
    );
    expect(find.byKey(const ValueKey('ab_loop_range')), findsOneWidget);
    expect(
      t.getCenter(find.byKey(const ValueKey('ab_loop_A'))).dx,
      lessThan(t.getCenter(find.byKey(const ValueKey('ab_loop_B'))).dx),
    );
  });

  testWidgets(
    'transcript retries, filters Vietnamese case-insensitively and seeks without enabling CC',
    (t) async {
      final h = _Harness();
      await h.play();
      h.client.failOnce = true;
      await t.pumpWidget(
        h.screen(const TranscriptBottomSheet(videoId: 'wave-ux4')),
      );
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Thử lại'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'TIẾNG VIỆT');
      await t.pumpAndSettle();
      expect(find.text('Xin chào'), findsNothing);
      expect(find.text('00:14'), findsOneWidget);
      await t.tap(find.text('Tiếng Việt'));
      await t.pumpAndSettle();
      expect(h.seeks, [14000]);
      expect(h.state.selectedCaptionTrack, isNull);
      expect(h.scope.read(settingsProvider).captionsEnabled, isFalse);
      expect(
        t
            .widget<ListTile>(find.widgetWithText(ListTile, 'Tiếng Việt'))
            .selected,
        isTrue,
      );
      await t.tap(find.text('Đồng bộ vị trí'));
      expect(h.client.captions, ['vi', 'vi']);
    },
  );

  testWidgets(
    'secondary selector loads only the other track; both cues fit; CC off clears secondary',
    (t) async {
      final h = _Harness();
      await h.play();
      await h.player.selectCaptionTrack(vi);
      await t.pumpWidget(
        h.screen(
          Consumer(
            builder: (context, ref, _) {
              final s = ref.watch(playerProvider);
              return CaptionSelectorSheet(
                tracks: s.captionTracks,
                selectedTrack: s.selectedCaptionTrack,
                secondaryTrack: s.secondaryCaptionTrack,
                onSecondarySelected: h.player.selectSecondaryCaption,
                onSelected: h.player.selectCaptionTrack,
              );
            },
          ),
        ),
      );
      await t.tap(find.text('Phụ đề phụ (Song ngữ)'));
      await t.pumpAndSettle();
      await t.tap(find.text('English').first);
      await t.pumpAndSettle();
      expect(h.state.secondaryCaptionLines, enLines);
      expect(h.client.captions, ['vi', 'en']);
      await t.pumpWidget(
        h.screen(
          Center(
            child: SizedBox(
              width: 180,
              height: 42,
              child: CaptionOverlay(
                controlsVisible: false,
                captionFontScale: 1.5,
                position: const Duration(seconds: 3),
                lines: h.state.captionLines,
                secondaryLines: h.state.secondaryCaptionLines,
              ),
            ),
          ),
        ),
      );
      expect(
        t.getCenter(find.text('Hello')).dy,
        greaterThan(t.getCenter(find.text('Xin chào')).dy),
      );
      expect(t.takeException(), isNull);
      await h.player.selectCaptionTrack(null);
      expect(h.state.secondaryCaptionTrack, isNull);
      expect(h.state.secondaryCaptionLines, isEmpty);
    },
  );

  test('OLED dark has true black backgrounds and elevated surfaces', () {
    expect(const SettingsState().oledTrueBlack, isFalse);
    expect(YtTheme.darkTheme(), same(YtTheme.dark));
    final theme = YtTheme.darkTheme(oledTrueBlack: true);
    expect(theme.scaffoldBackgroundColor, Colors.black);
    expect(theme.canvasColor, Colors.black);
    expect(theme.appBarTheme.backgroundColor, Colors.black);
    expect(theme.colorScheme.surface, const Color(0xff0d0d10));
    expect(theme.bottomSheetTheme.backgroundColor, const Color(0xff141418));
    expect(theme.extension<KtuberPalette>(), same(KtuberPalette.oled));
  });

  test(
    'backup roundtrips four stores, excludes secrets and validates before writing',
    () async {
      final dir = await Directory.systemTemp.createTemp('wave_ux4_backup');
      addTearDown(() => dir.delete(recursive: true));
      Future<Directory> directory() async => dir;
      final settings = SettingsStore(directoryProvider: directory);
      final playlists = JsonPlaylistsStore(directoryProvider: directory);
      final channels = JsonSubscriptionsStore(directoryProvider: directory);
      final history = WatchHistoryStore(directoryProvider: directory);
      final service = BackupRestoreService(
        settings: settings,
        playlists: playlists,
        subscriptions: channels,
        history: history,
        directoryProvider: directory,
      );
      await settings.save({
        'oledTrueBlack': true,
        'sponsorBlockEnabled': true,
        'authCookie': 'secret-cookie',
        'updateManifestUrl': 'https://trusted.example/version.json',
        'lastUpdateCheckMs': 123,
      });
      final list = await playlists.createPlaylist('Nhạc của tôi');
      await playlists.addVideoToPlaylist(
        list.id,
        'video',
        video: clip('video'),
      );
      await channels.addSubscription(
        const SubscribedChannel(channelId: 'c', title: 'Kênh'),
      );
      await history.update(
        (_) => (
          items: [
            HistoryItem(
              video: clip('video'),
              watchedAt: DateTime.utc(2026),
              positionMs: 12000,
              feedbackToken: 'secret-feedback',
            ),
          ],
          isPaused: true,
        ),
      );
      await service.exportToFile();
      final backup = await service.readBackupFile();
      expect(backup, isNot(contains('secret-')));
      final data = jsonDecode(backup) as Map<String, dynamic>;
      expect(data['settings'], isNot(contains('updateManifestUrl')));
      expect(data['settings'], isNot(contains('lastUpdateCheckMs')));
      await settings.save({
        'updateManifestUrl': 'https://approved.example/version.json',
        'lastUpdateCheckMs': 456,
      });
      data['settings']['updateManifestUrl'] =
          'https://evil.example/version.json';
      data['settings']['lastUpdateCheckMs'] = 999;
      expect(data['schemaVersion'], 1);
      expect(data['exportedAt'], isA<String>());
      await settings.save({'oledTrueBlack': false});
      await playlists.deletePlaylist(list.id);
      await channels.removeSubscription('c');
      await history.update((_) => (items: [], isPaused: false));
      for (final input in [
        '{bad',
        '[]',
        '{"schemaVersion": 2}',
        jsonEncode({
          ...data,
          'history': {
            'items': [42],
            'isPaused': false,
          },
        }),
      ]) {
        await expectLater(service.restoreJson(input), throwsFormatException);
      }
      expect((await settings.load())['oledTrueBlack'], isFalse);
      expect(await channels.getSubscriptions(), isEmpty);
      await service.restoreJson(jsonEncode(data));
      final restored = await settings.load();
      expect(
        restored['updateManifestUrl'],
        'https://approved.example/version.json',
      );
      expect(restored['lastUpdateCheckMs'], 456);
      expect((await settings.load())['oledTrueBlack'], isTrue);
      expect((await settings.load())['sponsorBlockEnabled'], isTrue);
      expect((await playlists.getAllPlaylists()).last.videoIds, ['video']);
      expect((await channels.getSubscriptions()).single.title, 'Kênh');
      expect((await history.load()).items.single.positionMs, 12000);
      expect((await history.load()).isPaused, isTrue);
      expect(
        (await dir.list().toList()).map((e) => e.path),
        everyElement(endsWith('.json')),
      );
      final target = File('${dir.path}/watch_history.json');
      await target.delete();
      await Directory(target.path).create();
      await settings.save({'oledTrueBlack': false});
      await expectLater(
        service.restoreJson(backup),
        throwsA(isA<FileSystemException>()),
      );
      expect((await settings.load())['oledTrueBlack'], isFalse);
    },
  );

  testWidgets(
    'live chat resumes the same continuation across panel remount and shows status with messages',
    (t) async {
      final h = _Harness();
      await h.play();
      final tokens = <String>[];
      Future<LiveChatResponse> fetch(String token) async {
        tokens.add(token);
        if (tokens.length == 2) throw StateError('offline');
        return token == 'initial'
            ? const LiveChatResponse(
                continuationToken: 'resume',
                messages: [
                  LiveChatItem(
                    id: '1',
                    authorName: 'A',
                    messageText: 'Có tin nhắn',
                  ),
                ],
              )
            : const LiveChatResponse(
                messages: [
                  LiveChatItem(
                    id: '2',
                    authorName: 'B',
                    messageText: 'Tin cuối',
                  ),
                ],
              );
      }

      Widget panel(bool fullscreen) => LiveChatOverlay(
        videoId: 'wave-ux4',
        continuation: 'initial',
        fetch: fetch,
        isFullscreenPanel: fullscreen,
        onClose: () {},
      );
      await t.pumpWidget(h.screen(panel(false)));
      await t.pumpAndSettle();
      expect(tokens, ['initial']);
      expect(
        find.textContaining('Có tin nhắn', findRichText: true),
        findsOneWidget,
      );
      await t.pumpWidget(h.screen(const SizedBox()));
      await t.pump();
      await t.pumpWidget(
        h.screen(Row(children: [Expanded(child: panel(true))])),
      );
      await t.pumpAndSettle();
      expect(tokens, ['initial']);
      expect(
        find.textContaining('Có tin nhắn', findRichText: true),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 4));
      await t.pump();
      expect(find.text('Đang kết nối lại...'), findsOneWidget);
      expect(
        find.textContaining('Có tin nhắn', findRichText: true),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 8));
      await t.pump();
      expect(tokens, ['initial', 'resume', 'resume']);
      expect(find.text('Trò chuyện đã kết thúc'), findsOneWidget);
      expect(
        find.textContaining('Tin cuối', findRichText: true),
        findsOneWidget,
      );
      await h.player.stop();
      await t.pump();
      expect(h.scope.read(liveChatProvider('wave-ux4')).messages, isEmpty);
      expect(
        find.textContaining('Có tin nhắn', findRichText: true),
        findsNothing,
      );
    },
  );
}
