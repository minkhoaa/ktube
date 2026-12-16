import 'dart:async';
import 'package:ktuber/core/innertube/models/paged_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/innertube_client.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/player/ktuber_player_backend.dart';
import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/player/pip_controller.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_video_card.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';
import 'package:ktuber/features/subscriptions/presentation/subscriptions_screen.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const videoA = VideoItem(
    id: 'vid_w3c_1',
    title: 'Wave 3C Video',
    author: 'KTuber Creator',
    duration: '08:15',
    thumbnailUrl: '',
    channelId: 'UC_W3C',
  );

  const mockShorts = [
    ShortsItem(videoId: 'short_err_1', title: 'Short One'),
    ShortsItem(videoId: 'short_err_2', title: 'Short Two'),
  ];

  group('[P0-2] PiP full-bleed UI, aspect ratio forwarding & Auto-PiP', () {
    testWidgets(
      'PersistentShell & VideoPlayerView switch to full-bleed video surface on onPipModeChanged and pass exact video dimensions to enterPipMode',
      (tester) async {
        const pipChannel = MethodChannel('com.ktuber/system_player');
        final pipCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pipChannel, (call) async {
          pipCalls.add(call);
          return true;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pipChannel, null);
        });

        final notifier = _TestMutablePlayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: videoA,
            textureId: 55,
            isFirstFrameRendered: true,
            videoWidth: 1080,
            videoHeight: 1920,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: const MaterialApp(
              home: PersistentShell(
                tabs: [
                  SizedBox(key: ValueKey('tab0')),
                  SizedBox(key: ValueKey('tab1')),
                  SizedBox(key: ValueKey('tab2')),
                  SizedBox(key: ValueKey('tab3')),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );

        // Expand player & tap PiP action button -> sends exact 1080x1920
        container.read(playerExpandedProvider.notifier).state = true;
        await tester.pumpAndSettle();
        expect(container.read(isInPipModeProvider), isFalse);
        expect(container.read(playerExpandedProvider), isTrue);
        expect(find.byType(VideoPlayerView), findsOneWidget);
        expect(find.byType(VideoMetadataSection), findsOneWidget);
        expect(find.byType(PlayerControlsOverlay), findsOneWidget);

        final pipButtonFinder = find.text('Cửa sổ nổi (PiP)');
        await tester.ensureVisible(pipButtonFinder);
        await tester.tap(pipButtonFinder);
        await tester.pump();

        final enterCalls = pipCalls
            .where((c) => c.method == 'enterPictureInPicture')
            .toList();
        expect(enterCalls, hasLength(1));
        expect((enterCalls.single.arguments as Map)['width'], 1080);
        expect((enterCalls.single.arguments as Map)['height'], 1920);

        // Fallback to 16:9 when videoWidth/videoHeight are <= 0
        notifier.setStateForTest(
          notifier.state.copyWith(videoWidth: 0, videoHeight: 0),
        );
        await tester.pump();
        await tester.tap(pipButtonFinder);
        await tester.pump();
        final fallbackEnter = pipCalls
            .where((c) => c.method == 'enterPictureInPicture')
            .last;
        expect((fallbackEnter.arguments as Map)['width'], 16);
        expect((fallbackEnter.arguments as Map)['height'], 9);

        // Collapse to Miniplayer so we also verify entering PiP from collapsed state hides BottomNav + Miniplayer
        container.read(playerExpandedProvider.notifier).state = false;
        await tester.pumpAndSettle();
        expect(find.byType(BottomNavigationBar), findsOneWidget);
        expect(find.byType(MiniplayerView), findsOneWidget);

        // Native notifies onPipModeChanged(isInPip: true)
        const codec = StandardMethodCodec();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          'com.ktuber/system_player',
          codec.encodeMethodCall(
            const MethodCall('onPipModeChanged', {'isInPip': true}),
          ),
          (_) {},
        );
        await tester.pump();
        await tester.pump();

        // PiP full-bleed assertions:
        expect(find.byType(BottomNavigationBar), findsNothing);
        expect(find.byType(MiniplayerView), findsNothing);
        final pipSurfaceFinder = find.byKey(
          const ValueKey('pip_full_bleed_surface'),
        );
        expect(pipSurfaceFinder, findsOneWidget);
        // Must fill the entire viewport (never collapse to Size.zero when tabs are offstage!)
        expect(
          tester.getSize(pipSurfaceFinder),
          equals(tester.getSize(find.byType(PersistentShell))),
        );
        expect(find.byType(PlayerControlsOverlay), findsNothing);
        expect(find.byType(VideoMetadataSection), findsNothing);
        // Single-Texture invariant strictly holds during PiP!
        expect(find.byType(Texture, skipOffstage: false), findsOneWidget);

        // Exit PiP -> BottomNavigationBar & MiniplayerView return cleanly
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          'com.ktuber/system_player',
          codec.encodeMethodCall(
            const MethodCall('onPipModeChanged', {'isInPip': false}),
          ),
          (_) {},
        );
        await tester.pump();
        await tester.pump();

        expect(find.byType(BottomNavigationBar), findsOneWidget);
        expect(find.byType(MiniplayerView), findsOneWidget);
        expect(find.byKey(const ValueKey('pip_full_bleed_surface')), findsNothing);
      },
    );

    test(
      'PlayerNotifier automatically toggles setAutoPipEnabled on playing/expanded/size/pause/collapse/stop transitions',
      () async {
        const pipChannel = MethodChannel('com.ktuber/system_player');
        final autoPipCalls = <Map<dynamic, dynamic>>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pipChannel, (call) async {
          if (call.method == 'setAutoPipEnabled') {
            autoPipCalls.add(Map<dynamic, dynamic>.from(call.arguments as Map));
          }
          return true;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pipChannel, null);
        });

        final backend = _Wave3CFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final container = ProviderContainer(
          overrides: [
            playerServiceProvider.overrideWithValue(service),
            innertubeClientProvider.overrideWithValue(_Wave3CFakeClient()),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(playerProvider.notifier);
        container.read(playerExpandedProvider.notifier).state = true;
        await notifier.playVideo(videoA);

        // Transition to playing (dimensions not yet known -> 16:9 fallback)
        backend.emit('main', 'state', {'status': 'playing'});
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls, isNotEmpty);
        expect(autoPipCalls.last['enabled'], isTrue);
        expect(autoPipCalls.last['width'], 16);
        expect(autoPipCalls.last['height'], 9);

        // Video size arrives -> updates auto-PiP dimensions to 1920x1080
        backend.emit('main', 'firstFrame', {
          'videoId': videoA.id,
          'width': 1920,
          'height': 1080,
        });
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isTrue);
        expect(autoPipCalls.last['width'], 1920);
        expect(autoPipCalls.last['height'], 1080);

        final settings = container.read(settingsProvider.notifier);
        settings.setAutoPipEnabled(false);
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isFalse);
        settings.setAutoPipEnabled(true);
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isTrue);

        // Pause -> disables auto-PiP
        await notifier.pause();
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isFalse);

        // Resume -> re-enables auto-PiP with 1920x1080
        await notifier.resume();
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isTrue);
        expect(autoPipCalls.last['width'], 1920);
        expect(autoPipCalls.last['height'], 1080);

        // Collapse -> disables auto-PiP and exits fullscreen
        container.read(playerFullscreenProvider.notifier).state = true;
        container.read(playerExpandedProvider.notifier).state = false;
        expect(container.read(playerFullscreenProvider), isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isFalse);

        // Expand again -> re-enables, then stop() -> disables
        container.read(playerExpandedProvider.notifier).state = true;
        await Future<void>.delayed(Duration.zero);
        expect(autoPipCalls.last['enabled'], isTrue);

        container.read(playerFullscreenProvider.notifier).state = true;
        await notifier.stop();
        await Future<void>.delayed(Duration.zero);
        expect(container.read(playerFullscreenProvider), isFalse);
        expect(container.read(playerExpandedProvider), isFalse);
        expect(autoPipCalls.last['enabled'], isFalse);
      },
    );

    testWidgets(
      'PiP with no video keeps tabs visible, entering PiP with active video hides covering modal sheets, and deactivates isShortsActiveProvider',
      (tester) async {
        const pipChannel = MethodChannel('com.ktuber/system_player');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pipChannel, (_) async => true);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pipChannel, null);
        });

        final notifier = _TestMutablePlayerNotifier(
          const KtuberPlayerState(status: PlaybackStatus.idle),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => notifier),
            ],
            child: MaterialApp(
              home: PersistentShell(
                tabs: [
                  Builder(
                    builder: (context) => Center(
                      child: ElevatedButton(
                        key: const ValueKey('open_sheet_btn'),
                        onPressed: () {
                          showModalBottomSheet<void>(
                            context: context,
                            builder: (_) => const SizedBox(
                              height: 200,
                              child: Center(child: Text('Covering Sheet')),
                            ),
                          );
                        },
                        child: const Text('Tab Zero Content'),
                      ),
                    ),
                  ),
                  const SizedBox(key: ValueKey('tab1')),
                  const SizedBox(key: ValueKey('tab2')),
                  const SizedBox(key: ValueKey('tab3')),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        const codec = StandardMethodCodec();
        Future<void> emitNativePip(bool isInPip) async {
          await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
            'com.ktuber/system_player',
            codec.encodeMethodCall(
              MethodCall('onPipModeChanged', {'isInPip': isInPip}),
            ),
            (_) {},
          );
          await tester.pump();
          await tester.pump();
        }

        // 1. Entering PiP when NO video is loaded must NOT hide tabs into a blank screen!
        await emitNativePip(true);
        expect(find.text('Tab Zero Content'), findsOneWidget);
        expect(find.byType(BottomNavigationBar), findsOneWidget);
        await emitNativePip(false);

        // 2. Open a covering modal sheet while on Shorts tab with an active Watch video
        await tester.tap(find.byKey(const ValueKey('open_sheet_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Covering Sheet'), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );
        container.read(activeTabIndexProvider.notifier).state = 1;
        notifier.setStateForTest(
          const KtuberPlayerState(
            status: PlaybackStatus.playing,
            currentVideo: videoA,
            textureId: 55,
            isFirstFrameRendered: true,
            videoWidth: 1920,
            videoHeight: 1080,
          ),
        );
        await tester.pump();
        expect(container.read(isShortsActiveProvider), isTrue);

        // Enter PiP -> modal sheet remains hidden AND isShortsActiveProvider becomes false!
        await emitNativePip(true);
        await tester.pumpAndSettle();
        expect(find.text('Covering Sheet'), findsNothing);
        expect(find.byKey(const ValueKey('pip_full_bleed_surface')), findsOneWidget);
        expect(container.read(isShortsActiveProvider), isFalse);
      },
    );
  });

  group('[P0-4] Background play UI restore from activeSnapshot', () {
    testWidgets(
      'App reopen restores activeSnapshot from initialize("main") and shows MiniplayerView immediately',
      (tester) async {
        final backend = _Wave3CFakeBackend(
          mainSnapshot: const BackendActiveSnapshot(
            videoId: 'bg_restore_1',
            title: 'Background Podcast',
            author: 'Podcast Host',
            thumbnailUrl: '',
            status: 'playing',
            positionMs: 92000,
            durationMs: 600000,
            width: 1280,
            height: 720,
            selectedQuality: '720p',
            selectedAudioTrackId: 'vi.1',
            availableQualities: ['Auto', '720p', '360p'],
            availableAudioTracks: [
              AudioTrack(
                id: 'vi.1',
                displayName: 'Tiếng Việt',
                languageCode: 'vi',
                isDefault: true,
              ),
            ],
            isFirstFrameRendered: true,
          ),
        );
        final service = KtuberPlayerService(backend: backend);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(_Wave3CFakeClient()),
            ],
            child: const MaterialApp(
              home: PersistentShell(
                tabs: [
                  SizedBox(key: ValueKey('tab0')),
                  SizedBox(key: ValueKey('tab1')),
                  SizedBox(key: ValueKey('tab2')),
                  SizedBox(key: ValueKey('tab3')),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Miniplayer immediately appears with background video metadata!
        expect(find.byType(MiniplayerView), findsOneWidget);
        expect(find.text('Background Podcast'), findsOneWidget);
        expect(find.text('Podcast Host'), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PersistentShell)),
        );
        final restored = container.read(playerProvider);
        expect(restored.status, PlaybackStatus.playing);
        expect(restored.position, const Duration(seconds: 92));
        expect(restored.duration, const Duration(seconds: 600));
        expect(restored.selectedQuality, '720p');
        expect(restored.selectedAudioTrack?.id, 'vi.1');
        expect(restored.isFirstFrameRendered, isTrue);
      },
    );
  });

  group('[P0-6 & P1-15] Error overlay & Retry on Watch and Shorts', () {
    testWidgets(
      'Watch VideoPlayerView shows error overlay with Thử lại on PlaybackStatus.error and retries online or offline source accurately',
      (tester) async {
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var failCount = 0;
        final backend = _Wave3CFakeBackend(
          onPlayVideo: (slot, videoId, localUri) async {
            failCount++;
            if (failCount == 1) {
              throw Exception('Mất kết nối mạng');
            }
            return BackendPlayResult(
              videoId: videoId,
              durationMs: 120000,
              selectedQuality: localUri != null ? 'Offline' : 'Auto',
            );
          },
        );
        final service = KtuberPlayerService(backend: backend);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(_Wave3CFakeClient()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VideoPlayerView(onCollapse: () {}),
              ),
            ),
          ),
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(VideoPlayerView)),
        );

        // 1. Online play fails -> error overlay appears with zero overflow
        await container.read(playerProvider.notifier).playVideo(videoA);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('player_error_overlay')), findsOneWidget);
        expect(find.text('Không thể phát video'), findsOneWidget);
        expect(find.textContaining('Mất kết nối mạng'), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        // Tap Thử lại -> retries playVideo and clears error overlay
        await tester.tap(find.text('Thử lại'));
        await tester.pump();
        expect(container.read(playerProvider).status, PlaybackStatus.loading);
        expect(find.byKey(const ValueKey('player_error_overlay')), findsNothing);
        expect(backend.lastLocalUri, isNull);

        // 2. Offline play fails -> Retry calls playOfflineVideo with original localPath!
        failCount = 0;
        await container.read(playerProvider.notifier).playOfflineVideo(
          video: videoA,
          localPath: '/data/downloads/offline_clip.mp4',
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('player_error_overlay')), findsOneWidget);

        await tester.tap(find.text('Thử lại'));
        await tester.pump();
        expect(
          backend.lastLocalUri,
          'file:///data/downloads/offline_clip.mp4',
        );
        expect(container.read(playerProvider).selectedQuality, 'Offline');
      },
    );

    testWidgets(
      'ShortsNotifier surfaces errorMessage, clears _loadedVideoId, and ShortsVideoCard Thử lại replays Short immediately',
      (tester) async {
        final backend = _Wave3CFakeBackend();
        final service = KtuberPlayerService(backend: backend);
        final client = _Wave3CFakeClient(shorts: mockShorts);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerServiceProvider.overrideWithValue(service),
              innertubeClientProvider.overrideWithValue(client),
              activeTabIndexProvider.overrideWith((ref) => 1),
            ],
            child: const MaterialApp(
              home: Scaffold(body: ShortsScreen()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(backend.playShortCount, 1);

        // Emit error on shorts slot
        backend.emit('shorts', 'state', {
          'status': 'error',
          'errorMessage': 'HTTP 403 Shorts',
        });
        await tester.pump();
        await tester.pump();

        expect(find.byType(ShortsVideoCard), findsOneWidget);
        expect(
          find.byKey(const ValueKey('shorts_error_overlay_short_err_1')),
          findsOneWidget,
        );
        expect(find.text('HTTP 403 Shorts'), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        // Tap Thử lại -> must call playShort again (NOT resumeShorts!) & clear error
        await tester.tap(find.text('Thử lại'));
        await tester.pump();
        await tester.pump();

        expect(backend.playShortCount, 2);
        expect(
          find.byKey(const ValueKey('shorts_error_overlay_short_err_1')),
          findsNothing,
        );

        // Error with null detail must not duplicate the fallback heading text,
        // and tapping the overlay backdrop must not toggle play/pause feedback!
        backend.emit('shorts', 'state', {
          'status': 'error',
          'errorMessage': null,
        });
        await tester.pump();
        await tester.pump();
        expect(find.text('Không thể phát video Shorts'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
        expect(find.byIcon(Icons.pause_rounded), findsNothing);
      },
    );

    testWidgets(
      'MiniplayerView displays retry icon on PlaybackStatus.error and triggers retryCurrentVideo',
      (tester) async {
        var retryCount = 0;
        final spy = _SpyRetryMiniplayerNotifier(
          const KtuberPlayerState(
            status: PlaybackStatus.error,
            currentVideo: videoA,
            errorMessage: 'Stream failed',
          ),
          onRetry: () => retryCount++,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerProvider.overrideWith((ref) => spy),
            ],
            child: const MaterialApp(
              home: Scaffold(body: MiniplayerView()),
            ),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
        expect(find.byIcon(Icons.play_arrow), findsNothing);
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await tester.pump();
        expect(retryCount, 1);
      },
    );
  });

  group('[P0-7] Tapping videos on all 5 pushed routes opens Watch and keeps the source', () {
    Future<void> verifyPushedScreenVideoTap(
      WidgetTester tester, {
      required Widget Function() buildScreen,
      required String tapText,
      required String expectedVideoId,
      List<Override> extraOverrides = const [],
      bool pushTwoLevels = false,
      String? switchToTabText,
    }) async {
      final spyPlayer = _SpyPlayNotifier();

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            playerProvider.overrideWith((ref) => spyPlayer),
            ...extraOverrides,
          ],
          child: MaterialApp(
            home: PersistentShell(
              tabs: [
                Builder(
                  builder: (context) => Scaffold(
                    body: ElevatedButton(
                      onPressed: () {
                        if (pushTwoLevels) {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (ctx2) => Scaffold(
                                body: ElevatedButton(
                                  onPressed: () {
                                    Navigator.of(ctx2).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => buildScreen(),
                                      ),
                                    );
                                  },
                                  child: const Text('Push Nested'),
                                ),
                              ),
                            ),
                          );
                        } else {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => buildScreen(),
                            ),
                          );
                        }
                      },
                      child: const Text('Root Shell'),
                    ),
                  ),
                ),
                const SizedBox(),
                const SizedBox(),
                const SizedBox(),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('Root Shell'));
      await tester.pumpAndSettle();
      if (pushTwoLevels) {
        await tester.tap(find.text('Push Nested'));
        await tester.pumpAndSettle();
      }
      if (switchToTabText != null) {
        await tester.tap(find.text(switchToTabText));
        await tester.pumpAndSettle();
      }

      final container = ProviderScope.containerOf(
        tester.element(find.text(tapText)),
      );
      expect(container.read(playerExpandedProvider), isFalse);

      await tester.ensureVisible(find.text(tapText));
      await tester.pumpAndSettle();
      final source = tester.element(find.text(tapText));
      await tester.tap(find.text(tapText));
      await tester.pumpAndSettle();

      expect(spyPlayer.lastPlayedVideo?.id, expectedVideoId);
      expect(container.read(playerExpandedProvider), isTrue);
      expect(find.byType(VideoPlayerView), findsOneWidget);
      expect(find.text('Root Shell'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MiniplayerView).hitTestable(), findsOneWidget);
      final original = find.descendant(
        of: find.byKey(const ValueKey('shell_tab_0')),
        matching: find.text(tapText),
      );
      expect(tester.element(original), same(source));
      expect(container.read(playerExpandedProvider), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      if (pushTwoLevels) {
        expect(find.text('Push Nested'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.text('Root Shell'), findsOneWidget);
    }

    testWidgets('ChannelScreen (nested 2-deep) Home & Videos tabs expand player and retain the selected tab', (tester) async {
      const channel = ChannelDetail(
        channelId: 'UC_ch1',
        title: 'My Channel',
        homeVideos: [
          VideoItem(
            id: 'ch_home_vid',
            title: 'Channel Home Video',
            author: 'My Channel',
            duration: '5:00',
            thumbnailUrl: '',
          ),
        ],
        uploadVideos: [
          VideoItem(
            id: 'ch_upload_vid',
            title: 'Channel Upload Video',
            author: 'My Channel',
            duration: '7:00',
            thumbnailUrl: '',
          ),
        ],
      );

      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const ChannelScreen(initialChannel: channel),
        tapText: 'Channel Home Video',
        expectedVideoId: 'ch_home_vid',
        pushTwoLevels: true,
      );

      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const ChannelScreen(initialChannel: channel),
        switchToTabText: 'Video',
        tapText: 'Channel Upload Video',
        expectedVideoId: 'ch_upload_vid',
        pushTwoLevels: true,
      );
    });

    testWidgets('PlaylistScreen tile & Play All expand player and retain the source', (tester) async {
      const playlist = PlaylistDetail(
        id: 'PL_w3c',
        title: 'Wave 3C Playlist',
        author: 'Curator',
        videos: [
          VideoItem(
            id: 'pl_vid_1',
            title: 'Playlist Song 1',
            author: 'Artist',
            duration: '3:45',
            thumbnailUrl: '',
          ),
        ],
      );

      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const PlaylistScreen(initialPlaylist: playlist),
        tapText: 'Playlist Song 1',
        expectedVideoId: 'pl_vid_1',
      );

      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const PlaylistScreen(initialPlaylist: playlist),
        tapText: 'Phát tất cả',
        expectedVideoId: 'pl_vid_1',
      );
    });

    testWidgets('SubscriptionsScreen video tap expands player and retains the source', (tester) async {
      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const SubscriptionsScreen(),
        tapText: 'Sub Feed Video',
        expectedVideoId: 'sub_vid_1',
        extraOverrides: [
          subscriptionsProvider.overrideWith(
            (ref) => _StaticSubscriptionsNotifier(
              const SubscriptionsState(
                isAuthenticated: true,
                channels: [],
                feedVideos: [
                  VideoItem(
                    id: 'sub_vid_1',
                    title: 'Sub Feed Video',
                    author: 'Sub Channel',
                    duration: '9:00',
                    thumbnailUrl: '',
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });

    testWidgets('HistoryScreen video tap expands player and retains the source', (tester) async {
      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const HistoryScreen(),
        tapText: 'Watched History Video',
        expectedVideoId: 'hist_vid_1',
        extraOverrides: [
          historyProvider.overrideWith(
            (ref) => _StaticHistoryNotifier(
              HistoryState(
                items: [
                  HistoryItem(
                    video: const VideoItem(
                      id: 'hist_vid_1',
                      title: 'Watched History Video',
                      author: 'History Channel',
                      duration: '4:00',
                      thumbnailUrl: '',
                    ),
                    watchedAt: DateTime.now(),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });

    testWidgets('TrendingScreen both tabs expand player and retain the source', (tester) async {
      final trendingOverride = trendingProvider.overrideWith(
        (ref) => _StaticTrendingNotifier(
          const TrendingState(
            currentCountry: 'VN',
            pages: {TrendingTab.now: PagedResult(items: [
              VideoItem(
                id: 'tr_vid_1',
                title: 'Trending Clip #1',
                author: 'Top Creator',
                duration: '6:00',
                thumbnailUrl: '',
              ),
            ]),
            TrendingTab.music: PagedResult(items: [
              VideoItem(
                id: 'mc_vid_1',
                title: 'Music Chart #1',
                author: 'Pop Star',
                duration: '3:30',
                thumbnailUrl: '',
              ),
            ])},
          ),
        ),
      );

      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const TrendingScreen(),
        tapText: 'Trending Clip #1',
        expectedVideoId: 'tr_vid_1',
        extraOverrides: [trendingOverride],
      );

      await verifyPushedScreenVideoTap(
        tester,
        buildScreen: () => const TrendingScreen(),
        switchToTabText: 'Âm nhạc (Charts)',
        tapText: 'Music Chart #1',
        expectedVideoId: 'mc_vid_1',
        extraOverrides: [trendingOverride],
      );
    });
  });

  group('[P1-2 & P1-5] Default Auto ABR & Shorts codec release via stopShorts()', () {
    test('SettingsState defaults Wi-Fi quality to Auto and PlayerNotifier passes null preferredQualityHeight for True ABR', () async {
      const settings = SettingsState();
      expect(settings.defaultWifiQuality, 'Auto');

      final backend = _Wave3CFakeBackend();
      final service = KtuberPlayerService(backend: backend);
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(_Wave3CFakeClient()),
        ],
      );
      addTearDown(container.dispose);

      await container.read(playerProvider.notifier).playVideo(videoA);
      expect(backend.lastPreferredHeight, isNull);
    });

    test('ShortsNotifier calls stopShorts() when Watch starts playing or when leaving Shorts while Watch is active', () async {
      final backend = _Wave3CFakeBackend();
      final service = KtuberPlayerService(backend: backend);
      final client = _Wave3CFakeClient(shorts: mockShorts);
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      final shortsNotifier = container.read(shortsProvider.notifier);
      await shortsNotifier.activateAndLoad(isActive: true);
      expect(backend.playShortCount, 1);

      final stopsBeforeWatch = backend.stopCallsFor('shorts');

      // Watch plays a video -> Shorts must call stopShorts() to release HW MediaCodec & RAM buffer
      await container.read(playerProvider.notifier).playVideo(videoA);
      await Future<void>.delayed(Duration.zero);
      expect(backend.stopCallsFor('shorts'), greaterThan(stopsBeforeWatch));

      // Leaving Shorts while Watch is active calls stopShorts()
      final stopsBeforeLeave = backend.stopCallsFor('shorts');
      await shortsNotifier.setActive(false);
      expect(backend.stopCallsFor('shorts'), greaterThan(stopsBeforeLeave));
    });

    test('External stopShorts() (e.g. failed offline Watch validation) clears _loadedVideoId so returning to Shorts reloads via playShort()', () async {
      final backend = _Wave3CFakeBackend();
      final service = KtuberPlayerService(backend: backend);
      final client = _Wave3CFakeClient(shorts: mockShorts);
      final container = ProviderContainer(
        overrides: [
          playerServiceProvider.overrideWithValue(service),
          innertubeClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      final shortsNotifier = container.read(shortsProvider.notifier);
      await shortsNotifier.activateAndLoad(isActive: true);
      expect(backend.playShortCount, 1);

      // Leave Shorts while Watch is idle -> pauses Shorts (_loadedVideoId retained)
      await shortsNotifier.setActive(false);

      // Watch triggers playOfflineVideo with blank path: calls _releaseShortsForWatch() ->
      // stopShorts(), then returns locally with error without ever emitting Watch loading/playing!
      await container.read(playerProvider.notifier).playOfflineVideo(
        video: videoA,
        localPath: '   ',
      );
      await Future<void>.delayed(Duration.zero);

      // Returning to Shorts MUST call playShort() again (NOT resumeShorts() on stopped player!)
      await shortsNotifier.setActive(true);
      await Future<void>.delayed(Duration.zero);
      expect(backend.playShortCount, 2);
    });
  });
}

class _Wave3CFakeBackend implements KtuberPlayerBackend {
  final BackendActiveSnapshot? mainSnapshot;
  final Future<BackendPlayResult?> Function(
    String slot,
    String videoId,
    String? localUri,
  )? onPlayVideo;

  final _events = StreamController<BackendPlayerEvent>.broadcast();
  final Map<String, int> _stopsBySlot = {};
  int playShortCount = 0;
  int? lastPreferredHeight;
  String? lastLocalUri;

  _Wave3CFakeBackend({this.mainSnapshot, this.onPlayVideo});

  int stopCallsFor(String slot) => _stopsBySlot[slot] ?? 0;

  void emit(String slot, String type, Map<String, dynamic> data) {
    if (!_events.isClosed) {
      _events.add(
        BackendPlayerEvent(
          slot: slot,
          type: type,
          data: {'slot': slot, 'type': type, ...data},
        ),
      );
    }
  }

  @override
  Stream<BackendPlayerEvent> get events => _events.stream;

  @override
  Future<BackendInitResult> initialize(String slot) async => BackendInitResult(
        textureId: slot == 'shorts' ? 202 : 101,
        activeSnapshot: slot == 'main' ? mainSnapshot : null,
      );

  @override
  Future<bool> prefetchPointerDown(
    String videoId, {
    String role = 'watch',
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async => true;

  @override
  Future<bool> prefetchWatchCandidates(
    List<String> videoIds, {
    bool precacheFirst = true,
    Map<String, String> roles = const {},
    bool preferVietnameseAudio = true,
    int? preferredQualityHeight,
  }) async => true;

  @override
  Future<bool> preloadShorts(List<String> videoIds, {bool preferVietnameseAudio = true}) async => true;

  @override
  Future<PreparedShortResult?> prepareNextShort({
    required String videoId,
    String? title,
    String? author,
    String? thumbnailUrl,
    bool preferVietnameseAudio = true,
  }) async => PreparedShortResult(textureId: 303, videoId: videoId);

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
    if (slot == 'shorts') {
      playShortCount++;
    } else {
      lastPreferredHeight = preferredQualityHeight;
      lastLocalUri = localUri;
    }
    if (onPlayVideo != null) {
      return onPlayVideo!(slot, videoId, localUri);
    }
    return BackendPlayResult(videoId: videoId, durationMs: 60000);
  }

  @override
  Future<bool> pause(String slot) async => true;

  @override
  Future<bool> resume(String slot) async => true;

  @override
  Future<bool> stop(String slot) async {
    _stopsBySlot[slot] = (_stopsBySlot[slot] ?? 0) + 1;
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

class _Wave3CFakeClient extends InnertubeClient {
  final List<ShortsItem> shorts;

  _Wave3CFakeClient({this.shorts = const []});

  @override
  Future<PagedResult<ShortsItem>> fetchShortsFeed({String? continuation}) async =>
      PagedResult(items: shorts);

  @override
  Future<WatchNextResponse> fetchWatchNext(String videoId) async =>
      WatchNextResponse(
        videoId: videoId,
        title: 'Title $videoId',
        description: '',
        channelId: 'UC_1',
        channelTitle: 'Ch 1',
      );

  @override
  void dispose() {}
}

class _TestMutablePlayerNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  _TestMutablePlayerNotifier(super.state);

  void setStateForTest(KtuberPlayerState next) {
    state = next;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyPlayNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  VideoItem? lastPlayedVideo;

  _SpyPlayNotifier()
    : super(const KtuberPlayerState(status: PlaybackStatus.idle));

  @override
  Future<void> playPlaylist(List<VideoItem> videos, {
    int startIndex = 0, bool shuffle = false, String? title,
  }) => playVideo(videos[startIndex]);

  @override
  Future<void> playVideo(VideoItem video, {String? localUri, int? startPositionMs}) async {
    lastPlayedVideo = video;
    state = KtuberPlayerState(
      status: PlaybackStatus.playing,
      currentVideo: video,
      textureId: 11,
    );
  }

  @override
  Future<void> prefetchPointerDown(VideoItem video) async {}

  @override
  Future<bool> prefetchWatchCandidates(
    List<VideoItem> videos, {
    bool precacheFirst = true,
    bool deduplicate = true,
  }) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StaticSubscriptionsNotifier extends StateNotifier<SubscriptionsState>
    implements SubscriptionsNotifier {
  _StaticSubscriptionsNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StaticHistoryNotifier extends StateNotifier<HistoryState>
    implements HistoryNotifier {
  _StaticHistoryNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StaticTrendingNotifier extends StateNotifier<TrendingState>
    implements TrendingNotifier {
  _StaticTrendingNotifier(super.state);
  @override
  Future<void> loadTrending({String? country, TrendingTab? tab, bool more = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyRetryMiniplayerNotifier extends StateNotifier<KtuberPlayerState>
    implements PlayerNotifier {
  final VoidCallback onRetry;

  _SpyRetryMiniplayerNotifier(super.state, {required this.onRetry});

  @override
  Future<void> retryCurrentVideo() async {
    onRetry();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
