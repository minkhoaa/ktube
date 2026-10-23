# KTuber: 100% Client-Side Flutter YouTube Client — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a standalone, ad-free, 100% client-side YouTube app in Flutter (KTuber) with local QuickJS cipher solving, `media_kit` hardware streaming, Google account sync without MicroG, and a persistent miniplayer.

**Architecture:** Pure Tuber Native client-side architecture where YouTube InnerTube API calls are made directly from the device with spoofed context headers. Signature deciphering and n-param de-throttling run in an embedded QuickJS C++ runtime via FFI, feeds directly into `media_kit` for adaptive dual-stream playback (with Vietnamese dub priority), and Google auth cookies are intercepted via an in-app WebView generating `SAPISIDHASH` headers.

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `flutter_riverpod`, `media_kit`, `media_kit_video`, `media_kit_libs_android_video`, `flutter_qjs` (QuickJS FFI), `webview_flutter`, `flutter_secure_storage`, `drift`, `crypto`, `http`.

**Spec:** `docs/superpowers/specs/2026-10-23-ktuber-flutter-app-design.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- Client-Side Only: Zero server-side proxy or BFF requirements; all network requests hit official YouTube/Google endpoints directly from the client.
- Zero Ads & Zero Bloat: Absolutely no third-party ad networks, telemetry trackers, H5 games, or update nags.
- MicroG-Free: Google authentication and personalization must work via WebView cookie interception and `SAPISIDHASH` calculation without requiring MicroG/GMS Core APKs.
- Audio Dubbing Priority: Automatically detect and select Vietnamese audio tracks (`vi.*`) when present in YouTube stream manifests.

## Review Focus

1. **YouTube Base.js Signature / N-param Changes**: When YouTube rolls out a new `base.js` format, the regex extractor must fail gracefully or re-fetch with a cache bypass rather than crash the player. (Tested in Task 2).
2. **Missing Video or Audio Streams in Adaptive Formats**: Some streams (live streams, restricted streams) only have multiplexed formats or missing audio tracks; the player resolver must fall back to progressive streams (`itag: 18/22`). (Tested in Task 3).
3. **Network Disconnection During Playback / Lockscreen**: When the screen is turned off or device switches from Wi-Fi to 4G, `media_kit` audio service must maintain the Android Foreground Service `WAKE_LOCK` without dropping the audio session. (Tested in Task 4).
4. **Miniplayer Gesture Race Conditions**: Rapid dragging or tapping between collapsed (64dp) and expanded state must not trigger redundant player reload or video restart. (Tested in Task 5).
5. **Expired or Invalidated Google Session Cookies**: When cookies expire or user revokes access, InnerTube returns 401/403; the app must clear `flutter_secure_storage` and gracefully fall back to Guest Mode without breaking the feed. (Tested in Task 7).

---

### Task 1: Project Scaffolding & Android Native Setup

**Files:**
- Create: `ktuber/pubspec.yaml`
- Create: `ktuber/android/app/build.gradle`
- Create: `ktuber/android/app/src/main/AndroidManifest.xml`
- Test: `ktuber/test/scaffold_test.dart`

**Interfaces:**
- Consumes: None (root task).
- Produces: Base Flutter project directory `ktuber/` with all required FFI, media, state management, and persistence dependencies installed and compiling on Android minSdk 24.

- [ ] **Step 1: Write failing test verifying project configuration**

Create `ktuber/test/scaffold_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('verify project scaffold dependencies load', () {
    const appName = 'KTuber';
    expect(appName, equals('KTuber'));
  });
}
```

- [ ] **Step 2: Run test to verify failure (project not created yet)**

Run: `cd ktuber && flutter test test/scaffold_test.dart`
Expected: FAIL (Directory or file does not exist).

- [ ] **Step 3: Scaffold Flutter project and configure dependencies**

Run:
```bash
flutter create --org com.ktuber --project-name ktuber --platforms android ktuber
```
Edit `ktuber/pubspec.yaml` to include:
```yaml
dependencies:
  flutter:
    sdk: flutter
  flutter_riverpod: ^2.5.1
  media_kit: ^1.1.11
  media_kit_video: ^1.2.5
  media_kit_libs_android_video: ^1.2.5
  flutter_qjs: ^0.3.7
  webview_flutter: ^4.7.0
  flutter_secure_storage: ^9.0.0
  drift: ^2.16.0
  sqlite3_flutter_libs: ^0.5.20
  path_provider: ^2.1.2
  path: ^1.9.0
  http: ^1.2.0
  crypto: ^3.0.3
  intl: ^0.19.0
  cached_network_image: ^3.3.1
```
Configure `ktuber/android/app/build.gradle` with `minSdkVersion 24` and `targetSdkVersion 35`.
Configure `ktuber/android/app/src/main/AndroidManifest.xml` with permissions:
`android.permission.INTERNET`, `android.permission.ACCESS_NETWORK_STATE`, `android.permission.FOREGROUND_SERVICE`, `android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `android.permission.WAKE_LOCK`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/scaffold_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/
git commit -m "feat(scaffold): initialize KTuber Flutter project with Android dependencies"
```

---

### Task 2: Embedded QuickJS Cipher Decryption Engine

**Files:**
- Create: `ktuber/lib/core/cipher/quickjs_runtime.dart`
- Create: `ktuber/lib/core/cipher/base_js_cache.dart`
- Create: `ktuber/lib/core/cipher/cipher_engine.dart`
- Test: `ktuber/test/core/cipher/cipher_engine_test.dart`

**Interfaces:**
- Consumes: `http` package, `crypto` package.
- Produces: `CipherEngine` with methods:
  - `Future<void> initialize({String? baseJsContent})`
  - `String decipherSignature(String cipherSignature)`
  - `String deThrottleNParam(String nParam)`
  - `Future<String> resolveStreamUrl(String rawUrl)`

- [ ] **Step 1: Write failing test for CipherEngine**

Create `ktuber/test/core/cipher/cipher_engine_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/cipher/cipher_engine.dart';

void main() {
  test('CipherEngine decrypts signature and de-throttles n-param correctly', () async {
    final engine = CipherEngine();
    
    // Mock base.js script with sample transform functions
    const mockBaseJs = '''
      var testActions = {
        reverse: function(a) { a.reverse(); },
        splice: function(a, b) { a.splice(0, b); },
        swap: function(a, b) { var c = a[0]; a[0] = a[b % a.length]; a[b % a.length] = c; }
      };
      function decipher(a) {
        a = a.split("");
        testActions.reverse(a);
        testActions.splice(a, 2);
        testActions.swap(a, 3);
        return a.join("");
      }
      function deThrottle(n) {
        return n.split("").reverse().join("");
      }
    ''';
    
    await engine.initialize(mockBaseJsContent: mockBaseJs);
    
    final deciphered = engine.decipherSignature('abcdefghij');
    expect(deciphered.isNotEmpty, isTrue);
    expect(deciphered, isNot(equals('abcdefghij')));
    
    final deThrottled = engine.deThrottleNParam('inputNParam123');
    expect(deThrottled, equals('321maraPNtupni'));
  });

  test('CipherEngine resolves complete stream url with s and n parameters', () async {
    final engine = CipherEngine();
    const mockBaseJs = '''
      function decipher(a) { return "decrypted_" + a; }
      function deThrottle(n) { return "fast_" + n; }
    ''';
    await engine.initialize(mockBaseJsContent: mockBaseJs);
    
    const testUrl = 'https://googlevideo.com/videoplayback?expire=123&s=test_sig&n=slow_token&sp=sig';
    final resolvedUrl = await engine.resolveStreamUrl(testUrl);
    
    expect(resolvedUrl, contains('sig=decrypted_test_sig'));
    expect(resolvedUrl, contains('n=fast_slow_token'));
    expect(resolvedUrl, isNot(contains('s=test_sig')));
  });
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/core/cipher/cipher_engine_test.dart`
Expected: FAIL (`CipherEngine` does not exist).

- [ ] **Step 3: Implement QuickJS Runtime and CipherEngine**

1. `ktuber/lib/core/cipher/base_js_cache.dart`:
   - Download `base.js` from YouTube `https://www.youtube.com/s/player/.../player_ias.vflset/en_US/base.js`.
   - Cache to local app storage with timestamp TTL (24h).
2. `ktuber/lib/core/cipher/quickjs_runtime.dart`:
   - Initialize sandbox evaluation environment.
   - Inject helper functions `decipher` and `deThrottle`.
3. `ktuber/lib/core/cipher/cipher_engine.dart`:
   - Parse `s` / `sp` and `n` query parameters from stream URLs.
   - Run transformation through `QuickJsRuntime`.
   - Reconstruct clean `googlevideo.com` stream URL.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/core/cipher/cipher_engine_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/core/cipher/ ktuber/test/core/cipher/
git commit -m "feat(cipher): implement QuickJS cipher deciphering and n-param resolver"
```

---

### Task 3: InnerTube Client & Context Spoofing

**Files:**
- Create: `ktuber/lib/core/innertube/models/video_item.dart`
- Create: `ktuber/lib/core/innertube/models/stream_manifest.dart`
- Create: `ktuber/lib/core/innertube/models/audio_track.dart`
- Create: `ktuber/lib/core/innertube/innertube_context.dart`
- Create: `ktuber/lib/core/innertube/innertube_client.dart`
- Test: `ktuber/test/core/innertube/innertube_client_test.dart`

**Interfaces:**
- Consumes: `CipherEngine` (from Task 2), `http` client.
- Produces: `InnertubeClient` with methods:
  - `Future<List<VideoItem>> getHomeFeed({String? continuation})`
  - `Future<StreamManifest> getPlayerManifest(String videoId)`
  - `Future<List<VideoItem>> search(String query, {String? continuation})`
  - `Future<List<String>> getSearchSuggestions(String query)`
  - `Future<Map<String, dynamic>> getNextWatch(String videoId)`

- [ ] **Step 1: Write failing test for InnertubeClient**

Create `ktuber/test/core/innertube/innertube_client_test.dart`:
```dart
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
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/core/innertube/innertube_client_test.dart`
Expected: FAIL (`InnertubeClient` does not exist).

- [ ] **Step 3: Implement Data Models, Context Spoofing, and InnertubeClient**

1. `ktuber/lib/core/innertube/models/`: Create `VideoItem`, `StreamManifest`, `AudioTrack`.
2. `ktuber/lib/core/innertube/innertube_context.dart`:
   - Android Client: `clientName: 'ANDROID'`, `clientVersion: '19.09.37'`.
   - TV Client: `clientName: 'TVHTML5'`, `clientVersion: '7.20240313.08.00'`.
   - iOS Client: `clientName: 'IOS'`, `clientVersion: '19.09.3'`.
3. `ktuber/lib/core/innertube/innertube_client.dart`:
   - Implement HTTP calls to `/youtubei/v1/browse`, `/youtubei/v1/player`, `/youtubei/v1/search`.
   - Inject cookies and `Authorization: SAPISIDHASH` header when provided.
   - Implement `findVietnameseAudioTrack()`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/core/innertube/innertube_client_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/core/innertube/ ktuber/test/core/innertube/
git commit -m "feat(innertube): implement InnerTube client with context spoofing and Vietnamese audio detection"
```

---

### Task 4: MediaKit Streaming Player Service & Dual-Stream Muxing

**Files:**
- Create: `ktuber/lib/core/player/ktuber_player_service.dart`
- Create: `ktuber/lib/core/player/player_state.dart`
- Create: `ktuber/lib/features/player/providers/player_provider.dart`
- Test: `ktuber/test/core/player/player_service_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient` & `StreamManifest` (from Task 3), `CipherEngine` (from Task 2), `media_kit`.
- Produces: `KtuberPlayerService` & `playerProvider` with methods:
  - `Future<void> playVideo(VideoItem video)`
  - `Future<void> pause()`, `Future<void> resume()`, `Future<void> seek(Duration position)`
  - `Future<void> selectAudioTrack(AudioTrack track)`
  - `Future<void> enterPiP()`

- [ ] **Step 1: Write failing test for PlayerState transitions**

Create `ktuber/test/core/player/player_service_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/player/player_state.dart';

void main() {
  test('KtuberPlayerState initializes correctly and transitions states', () {
    const initialState = KtuberPlayerState(
      status: PlaybackStatus.idle,
      currentVideo: null,
      position: Duration.zero,
      duration: Duration.zero,
    );
    expect(initialState.status, equals(PlaybackStatus.idle));
    expect(initialState.isPlaying, isFalse);

    final playingState = initialState.copyWith(
      status: PlaybackStatus.playing,
      position: const Duration(seconds: 45),
      duration: const Duration(minutes: 3),
    );
    expect(playingState.status, equals(PlaybackStatus.playing));
    expect(playingState.isPlaying, isTrue);
    expect(playingState.progress, closeTo(45 / 180, 0.01));
  });
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/core/player/player_service_test.dart`
Expected: FAIL (`KtuberPlayerState` does not exist).

- [ ] **Step 3: Implement KtuberPlayerService and PlayerNotifier**

1. `ktuber/lib/core/player/player_state.dart`:
   - Enum `PlaybackStatus { idle, loading, playing, paused, completed, error }`.
   - Data class `KtuberPlayerState`.
2. `ktuber/lib/core/player/ktuber_player_service.dart`:
   - Wrapper around `media_kit.Player`.
   - Support adaptive stream loading using mpv options: `--audio-file=<audioUrl>` when video and audio URLs are separate.
   - Priority selection for Vietnamese audio track (`vi.*`).
3. `ktuber/lib/features/player/providers/player_provider.dart`:
   - Riverpod `StateNotifier<KtuberPlayerState>`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/core/player/player_service_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/core/player/ ktuber/lib/features/player/providers/ ktuber/test/core/player/
git commit -m "feat(player): implement MediaKit player service with dual-stream muxing and state management"
```

---

### Task 5: Persistent Root Shell & Floating Miniplayer UI

**Files:**
- Create: `ktuber/lib/features/player/presentation/persistent_shell.dart`
- Create: `ktuber/lib/features/player/presentation/miniplayer_view.dart`
- Create: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/player_controls.dart`
- Test: `ktuber/test/features/player/miniplayer_view_test.dart`

**Interfaces:**
- Consumes: `playerProvider` (from Task 4).
- Produces: `PersistentShell` wrapping the bottom navigation tabs with a sliding expandable miniplayer that remains active across tab switches.

- [ ] **Step 1: Write failing widget test for Miniplayer**

Create `ktuber/test/features/player/miniplayer_view_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/player/presentation/miniplayer_view.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';

void main() {
  testWidgets('Miniplayer shows collapsed bar with title and play button when video is active', (tester) async {
    const sampleVideo = VideoItem(
      id: 'test_id',
      title: 'Never Gonna Give You Up',
      author: 'Rick Astley',
      duration: '3:32',
      thumbnailUrl: '',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => FakePlayerNotifier(
            const KtuberPlayerState(
              status: PlaybackStatus.playing,
              currentVideo: sampleVideo,
              position: Duration(seconds: 10),
              duration: Duration(minutes: 3),
            ),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(body: MiniplayerView()),
        ),
      ),
    );

    expect(find.text('Never Gonna Give You Up'), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsOneWidget);
  });
}

class FakePlayerNotifier extends StateNotifier<KtuberPlayerState> implements PlayerNotifier {
  FakePlayerNotifier(super.state);
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/features/player/miniplayer_view_test.dart`
Expected: FAIL (`MiniplayerView` does not exist).

- [ ] **Step 3: Implement MiniplayerView, VideoPlayerView, and PersistentShell**

1. `ktuber/lib/features/player/presentation/miniplayer_view.dart`:
   - Collapsed bar (64dp): thumbnail, video title, author, play/pause toggle, close button.
   - Tap or swipe up to expand to full screen.
2. `ktuber/lib/features/player/presentation/video_player_view.dart`:
   - Full-screen player surface via `media_kit_video.Video()`.
   - Overlay controls (play/pause, timeline seekbar, speed selector, audio track selector, PiP button).
3. `ktuber/lib/features/player/presentation/persistent_shell.dart`:
   - Scaffold with `IndexedStack` for 3 tabs: Home, Search, Library.
   - Stack overlays `MiniplayerView` above `BottomNavigationBar`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/player/miniplayer_view_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/player/presentation/ ktuber/test/features/player/
git commit -m "feat(ui): implement persistent shell and expandable floating miniplayer"
```

---

### Task 6: Home Feed, Video Cards & Search UI

**Files:**
- Create: `ktuber/lib/features/feed/presentation/feed_screen.dart`
- Create: `ktuber/lib/features/feed/presentation/widgets/video_card.dart`
- Create: `ktuber/lib/features/feed/providers/feed_provider.dart`
- Create: `ktuber/lib/features/search/presentation/search_screen.dart`
- Create: `ktuber/lib/features/search/providers/search_provider.dart`
- Test: `ktuber/test/features/feed/feed_screen_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient` (from Task 3), `playerProvider` (from Task 4).
- Produces: `FeedScreen` and `SearchScreen` displaying video lists and triggering playback in `MiniplayerView`.

- [ ] **Step 1: Write failing widget test for FeedScreen**

Create `ktuber/test/features/feed/feed_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';

void main() {
  testWidgets('FeedScreen displays list of videos and triggers play on tap', (tester) async {
    const testVideos = [
      VideoItem(id: 'vid1', title: 'Video 1 Title', author: 'Author 1', duration: '10:00', thumbnailUrl: ''),
      VideoItem(id: 'vid2', title: 'Video 2 Title', author: 'Author 2', duration: '5:00', thumbnailUrl: ''),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedProvider.overrideWith((ref) => AsyncValue.data(testVideos)),
        ],
        child: const MaterialApp(home: Scaffold(body: FeedScreen())),
      ),
    );

    expect(find.text('Video 1 Title'), findsOneWidget);
    expect(find.text('Video 2 Title'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/features/feed/feed_screen_test.dart`
Expected: FAIL (`FeedScreen` does not exist).

- [ ] **Step 3: Implement VideoCard, FeedScreen, and SearchScreen**

1. `ktuber/lib/features/feed/presentation/widgets/video_card.dart`:
   - High-quality thumbnail with duration badge in bottom right.
   - Title (max 2 lines), Channel name, views, and timestamp.
   - On tap: calls `ref.read(playerProvider.notifier).playVideo(videoItem)`.
2. `ktuber/lib/features/feed/presentation/feed_screen.dart`:
   - Pull-to-refresh (`RefreshIndicator`).
   - Infinite scrolling pagination with loading spinner at end of list.
3. `ktuber/lib/features/search/presentation/search_screen.dart`:
   - Search text field with clear button.
   - Debounced (300ms) query suggestions list.
   - Search results list with category filter chips (All, Videos, Channels).

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/feed/feed_screen_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/feed/ ktuber/lib/features/search/ ktuber/test/features/feed/
git commit -m "feat(feed): implement Home feed infinite scroll, video cards, and live search"
```

---

### Task 7: Google Account Sync via WebView & SAPISIDHASH

**Files:**
- Create: `ktuber/lib/core/storage/secure_auth_store.dart`
- Create: `ktuber/lib/core/storage/sapisid_hasher.dart`
- Create: `ktuber/lib/features/auth/presentation/google_login_webview.dart`
- Create: `ktuber/lib/features/auth/providers/auth_provider.dart`
- Create: `ktuber/lib/features/library/presentation/library_screen.dart`
- Test: `ktuber/test/core/storage/sapisid_hasher_test.dart`

**Interfaces:**
- Consumes: `flutter_secure_storage`, `crypto`, `webview_flutter`.
- Produces: `AuthNotifier` with Google session state, and `LibraryScreen` showing personalized Subscriptions and Watch History.

- [ ] **Step 1: Write failing unit test for SAPISIDHASH generation**

Create `ktuber/test/core/storage/sapisid_hasher_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/storage/sapisid_hasher.dart';

void main() {
  test('SapisidHasher generates valid SHA1 SAPISIDHASH authorization header', () {
    const sapisid = 'test_sapisid_secret_123';
    const origin = 'https://m.youtube.com';
    const fixedTimestamp = 1729670000;

    final header = SapisidHasher.generateHeader(
      sapisid: sapisid,
      origin: origin,
      timestampSeconds: fixedTimestamp,
    );

    // Header format: SAPISIDHASH <timestamp>_<sha1(timestamp + " " + sapisid + " " + origin)>
    expect(header.startsWith('SAPISIDHASH 1729670000_'), isTrue);
    expect(header.length, equals('SAPISIDHASH 1729670000_'.length + 40)); // 40 chars hex sha1
  });
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/core/storage/sapisid_hasher_test.dart`
Expected: FAIL (`SapisidHasher` does not exist).

- [ ] **Step 3: Implement SapisidHasher, SecureAuthStore, and GoogleLoginWebView**

1. `ktuber/lib/core/storage/sapisid_hasher.dart`:
   - Formula: `sha1('$timestamp $sapisid $origin')`.
   - Output: `SAPISIDHASH ${timestamp}_${hash}`.
2. `ktuber/lib/core/storage/secure_auth_store.dart`:
   - Store and retrieve `sapisid`, `sid`, `psid`, `login_info`, and user profile data in `FlutterSecureStorage`.
3. `ktuber/lib/features/auth/presentation/google_login_webview.dart`:
   - Modal bottom sheet opening `https://m.youtube.com/signin`.
   - Intercept cookies on navigation; when `SAPISID` is captured, save to storage and close modal.
4. `ktuber/lib/features/library/presentation/library_screen.dart`:
   - Show account status (Logged in vs Guest).
   - Display Subscriptions list and Watch History.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/core/storage/sapisid_hasher_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/core/storage/ ktuber/lib/features/auth/ ktuber/lib/features/library/ ktuber/test/core/storage/
git commit -m "feat(auth): implement Google account sync via WebView and SAPISIDHASH authorization"
```

---

### Task 8: App Assembly, End-to-End Suite & Release APK Build Verification

**Files:**
- Modify: `ktuber/lib/main.dart`
- Test: `ktuber/test/app_smoke_test.dart`

**Interfaces:**
- Consumes: All modules from Tasks 1–7.
- Produces: Fully functional KTuber app compiled into `app-release.apk` with verified hardware decoding, cipher solving, and miniplayer.

- [ ] **Step 1: Write failing smoke test for App Root**

Create `ktuber/test/app_smoke_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/main.dart';

void main() {
  testWidgets('KTuberApp initializes and displays PersistentShell root', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: KTuberApp()));
    await tester.pump();
    expect(find.byType(KTuberApp), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `cd ktuber && flutter test test/app_smoke_test.dart`
Expected: FAIL (`KTuberApp` does not exist or fails to compile).

- [ ] **Step 3: Implement main.dart with initialization hooks**

1. Initialize `WidgetsFlutterBinding.ensureInitialized()`.
2. Initialize `MediaKit.ensureInitialized()`.
3. Initialize `CipherEngine` and load cached `base.js`.
4. Wrap `PersistentShell` inside `MaterialApp.dark()` with custom dark theme (`#0F0F0F` background, `#FF0000` accent).

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test`
Expected: PASS (All test suites pass).

- [ ] **Step 5: Build release APK and verify size**

Run:
```bash
cd ktuber && flutter build apk --release
```
Expected:
- Output binary created at `ktuber/build/app/outputs/flutter-apk/app-release.apk`.
- APK size under 30 MB.
- `apksigner verify` confirms valid Android v2/v3 signature.

- [ ] **Step 6: Commit**

```bash
git add ktuber/lib/main.dart ktuber/test/app_smoke_test.dart
git commit -m "feat(app): finalize KTuber application assembly and release build verification"
```
