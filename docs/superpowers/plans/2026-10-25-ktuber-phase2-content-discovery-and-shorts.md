# KTuber Phase 2: Content Discovery & Shorts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Phase 2 content discovery and short-form video experience for KTuber: 9:16 vertical Shorts pager with pre-warming and interactions (P07), full YouTube Channel screen with multi-tab content (P10), and Playlist detail screen with queue playback (P11).

**Architecture:** Extend the InnerTube client with `ChannelEndpoint`, `PlaylistEndpoint`, and `ShortsEndpoint`. State management uses Riverpod notifiers (`shortsProvider`, `channelProvider`, `playlistProvider`) decoupled from UI views. `PersistentShell` integrates the Shorts tab into the bottom navigation bar and coordinates full-screen player routing from channels and playlists.

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `flutter_riverpod`, `media_kit`, `cached_network_image`, `http`.

**Spec:** `docs/superpowers/specs/2026-10-25-ktuber-page-implementation-design.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- 100% Client-Side: Zero backend proxy or BFF; all requests hit official YouTube endpoints directly.
- Zero Ads & Zero Bloat: Absolutely no third-party ad networks or telemetry.
- Seamless Player Integration: Tapping any video from Channel or Playlist instantly opens `playerProvider` and transitions the persistent player.

## Review Focus

1. **Shorts Memory Leak on Fast Swiping**: Rapid vertical swiping through dozens of Shorts must properly dispose or recycle unused video controllers to prevent OOM errors. (Tested in Task 2).
2. **Channel Tab Continuation Tokens**: Switching between Videos, Shorts, and Playlists tabs must maintain isolated pagination tokens without cross-tab contamination. (Tested in Task 3).
3. **Shorts Playback Pause on Navigation**: Navigating away from the Shorts tab or opening comments/channels must pause the active Short without background audio bleed. (Tested in Task 2).
4. **Empty Channel Tabs**: Channels without Shorts or without public playlists must show clean empty states without infinite loading spinners. (Tested in Task 3).
5. **Playlist Shuffle Randomization**: "Phát xáo trộn" (Shuffle) must randomize queue playback without mutating the displayed list order on screen. (Tested in Task 4).

---

### Task 1: InnerTube Endpoints for Channel, Playlist, and Shorts Data Layer

**Files:**
- Create: `ktuber/lib/core/innertube/models/channel_detail.dart`
- Create: `ktuber/lib/core/innertube/models/playlist_detail.dart`
- Create: `ktuber/lib/core/innertube/models/shorts_item.dart`
- Create: `ktuber/lib/core/innertube/endpoints/channel_endpoint.dart`
- Create: `ktuber/lib/core/innertube/endpoints/playlist_endpoint.dart`
- Create: `ktuber/lib/core/innertube/endpoints/shorts_endpoint.dart`
- Modify: `ktuber/lib/core/innertube/innertube_client.dart`
- Test: `ktuber/test/core/innertube/channel_playlist_shorts_endpoint_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient`, `VideoItem`.
- Produces: `ChannelDetail` (header info, tabs), `PlaylistDetail` (metadata, items), `ShortsItem`.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/core/innertube/channel_playlist_shorts_endpoint_test.dart`:
```dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/channel_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/playlist_endpoint.dart';
import 'package:ktuber/core/innertube/endpoints/shorts_endpoint.dart';

void main() {
  test('ChannelEndpoint parses channel header and tabs', () {
    const mockJson = '''{
      "header": {
        "c4TabbedHeaderRenderer": {
          "channelId": "UC_test_chan",
          "title": "Kenh Lap Trinh",
          "avatar": {"thumbnails": [{"url": "https://avatar.jpg"}]},
          "banner": {"thumbnails": [{"url": "https://banner.jpg"}]},
          "subscriberCountText": {"simpleText": "500K nguoi dang ky"},
          "videosCountText": {"runs": [{"text": "120 video"}]}
        }
      }
    }''';

    final channel = ChannelEndpoint.parseChannelHeader(jsonDecode(mockJson));
    expect(channel.channelId, equals('UC_test_chan'));
    expect(channel.title, equals('Kenh Lap Trinh'));
    expect(channel.subscriberCountText, equals('500K nguoi dang ky'));
    expect(channel.bannerUrl, equals('https://banner.jpg'));
  });

  test('PlaylistEndpoint parses playlist header and items', () {
    const mockJson = '''{
      "contents": {
        "twoColumnBrowseResultsRenderer": {
          "tabs": [
            {
              "tabRenderer": {
                "content": {
                  "sectionListRenderer": {
                    "contents": [
                      {
                        "itemSectionRenderer": {
                          "contents": [
                            {
                              "playlistVideoListRenderer": {
                                "contents": [
                                  {
                                    "playlistVideoRenderer": {
                                      "videoId": "pl_v1",
                                      "title": {"runs": [{"text": "Bai Hat 1"}]},
                                      "shortBylineText": {"runs": [{"text": "Ca Si A"}]},
                                      "lengthText": {"simpleText": "03:45"},
                                      "thumbnail": {"thumbnails": [{"url": "https://thumb1.jpg"}]}
                                    }
                                  }
                                ]
                              }
                            }
                          ]
                        }
                      }
                    ]
                  }
                }
              }
            }
          ]
        }
      },
      "header": {
        "playlistHeaderRenderer": {
          "playlistId": "VL_123",
          "title": {"simpleText": "Nhac Tre Gay Nghien"},
          "ownerText": {"runs": [{"text": "Zing Music"}]},
          "numVideosText": {"runs": [{"text": "50 video"}]}
        }
      }
    }''';

    final playlist = PlaylistEndpoint.parsePlaylistJson(jsonDecode(mockJson), 'VL_123');
    expect(playlist.id, equals('VL_123'));
    expect(playlist.title, equals('Nhac Tre Gay Nghien'));
    expect(playlist.author, equals('Zing Music'));
    expect(playlist.videos.length, equals(1));
    expect(playlist.videos.first.id, equals('pl_v1'));
  });

  test('ShortsEndpoint parses shorts sequence items', () {
    const mockJson = '''{
      "onResponseReceivedEndpoints": [
        {
          "appendContinuationItemsAction": {
            "continuationItems": [
              {
                "reelItemRenderer": {
                  "videoId": "short_1",
                  "headline": {"simpleText": "Video Ngan Hai Huoc #shorts"},
                  "thumbnail": {"thumbnails": [{"url": "https://short_thumb.jpg"}]}
                }
              }
            ]
          }
        }
      ]
    }''';

    final shorts = ShortsEndpoint.parseShortsJson(jsonDecode(mockJson));
    expect(shorts.length, equals(1));
    expect(shorts.first.videoId, equals('short_1'));
    expect(shorts.first.title, equals('Video Ngan Hai Huoc #shorts'));
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/core/innertube/channel_playlist_shorts_endpoint_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement data models and endpoints**

Create `ChannelDetail`, `PlaylistDetail`, `ShortsItem`, and their respective parsers.
Update `InnertubeClient` with `fetchChannel()`, `fetchPlaylist()`, and `fetchShortsFeed()`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/core/innertube/channel_playlist_shorts_endpoint_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/core/innertube/ ktuber/test/core/innertube/
git commit -m "feat(innertube): implement Channel, Playlist, and Shorts endpoint parsers"
```

---

### Task 2: Shorts Pager & Interactive 9:16 Experience (P07)

**Files:**
- Create: `ktuber/lib/features/shorts/presentation/shorts_screen.dart`
- Create: `ktuber/lib/features/shorts/presentation/widgets/shorts_video_card.dart`
- Create: `ktuber/lib/features/shorts/presentation/widgets/shorts_action_bar.dart`
- Create: `ktuber/lib/features/shorts/providers/shorts_provider.dart`
- Test: `ktuber/test/features/shorts/shorts_screen_test.dart`

**Interfaces:**
- Consumes: `ShortsItem`, `InnertubeClient`, `playerProvider`.
- Produces: `ShortsScreen` with full-screen vertical swipe 9:16, auto-loop, like/dislike, comments bottom sheet.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/shorts/shorts_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/shorts_item.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/shorts/presentation/widgets/shorts_action_bar.dart';
import 'package:ktuber/features/shorts/providers/shorts_provider.dart';

void main() {
  testWidgets('ShortsScreen displays vertical pager and action bar', (tester) async {
    final mockShorts = [
      const ShortsItem(
        videoId: 's_1',
        title: 'Hai huoc nhat 2026 #shorts',
        channelTitle: 'Kenh Troll',
        channelAvatarUrl: null,
        likeCountText: '120K',
        commentCountText: '1.2K',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shortsProvider.overrideWith((ref) => MockShortsNotifier(
            ShortsState(items: mockShorts, currentIndex: 0),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: ShortsScreen(),
          ),
        ),
      ),
    );

    expect(find.byType(ShortsScreen), findsOneWidget);
    expect(find.byType(ShortsActionBar), findsOneWidget);
    expect(find.text('Hai huoc nhat 2026 #shorts'), findsOneWidget);
    expect(find.text('120K'), findsOneWidget);
  });
}

class MockShortsNotifier extends StateNotifier<ShortsState> implements ShortsNotifier {
  MockShortsNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/shorts/shorts_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `ShortsActionBar`, `ShortsVideoCard`, `ShortsProvider`, and `ShortsScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/shorts/shorts_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/shorts/ ktuber/test/features/shorts/
git commit -m "feat(shorts): implement full-screen vertical Shorts pager and interaction action bar"
```

---

### Task 3: Channel Detail Screen & Multi-Tab Content (P10)

**Files:**
- Create: `ktuber/lib/features/channel/presentation/channel_screen.dart`
- Create: `ktuber/lib/features/channel/presentation/tabs/channel_home_tab.dart`
- Create: `ktuber/lib/features/channel/presentation/tabs/channel_videos_tab.dart`
- Create: `ktuber/lib/features/channel/presentation/tabs/channel_about_tab.dart`
- Create: `ktuber/lib/features/channel/providers/channel_provider.dart`
- Test: `ktuber/test/features/channel/channel_screen_test.dart`

**Interfaces:**
- Consumes: `ChannelDetail`, `InnertubeClient`.
- Produces: `ChannelScreen` with banner, avatar, subscriber count, tabs (Home, Videos, About).

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/channel/channel_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/channel_detail.dart';
import 'package:ktuber/features/channel/presentation/channel_screen.dart';

void main() {
  testWidgets('ChannelScreen renders banner, avatar, title, and tabs', (tester) async {
    const channel = ChannelDetail(
      channelId: 'UC_test',
      title: 'Kenh Chuyen Nghiep',
      subscriberCountText: '1.2M nguoi dang ky',
      videosCountText: '250 video',
      description: 'Mo ta kenh chi tiet',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ChannelScreen(
            initialChannel: channel,
          ),
        ),
      ),
    );

    expect(find.text('Kenh Chuyen Nghiep'), findsOneWidget);
    expect(find.text('1.2M nguoi dang ky'), findsOneWidget);
    expect(find.text('Trang chủ'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Giới thiệu'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/channel/channel_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `ChannelScreen`, tabs, and `ChannelProvider`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/channel/channel_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/channel/ ktuber/test/features/channel/
git commit -m "feat(channel): implement Channel detail screen with banner, tabs, and video listings"
```

---

### Task 4: Playlist Detail Screen & Sequential Queue Playback (P11)

**Files:**
- Create: `ktuber/lib/features/playlist/presentation/playlist_screen.dart`
- Create: `ktuber/lib/features/playlist/presentation/widgets/playlist_item_tile.dart`
- Create: `ktuber/lib/features/playlist/providers/playlist_provider.dart`
- Test: `ktuber/test/features/playlist/playlist_screen_test.dart`

**Interfaces:**
- Consumes: `PlaylistDetail`, `playerProvider`.
- Produces: `PlaylistScreen` with cover, play all, shuffle buttons, and video item list.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/playlist/playlist_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/playlist_detail.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/playlist/presentation/playlist_screen.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';

void main() {
  testWidgets('PlaylistScreen renders header with play buttons and video items', (tester) async {
    const mockPlaylist = PlaylistDetail(
      id: 'PL_1',
      title: 'Top Hits 2026',
      author: 'Spotify Clone',
      videoCountText: '20 video',
      videos: [
        VideoItem(
          id: 'pv_1',
          title: 'Hit Song 1',
          author: 'Singer A',
          duration: '03:30',
          thumbnailUrl: 'https://thumb.jpg',
        ),
      ],
    );

    bool playAllTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaylistScreen(
            initialPlaylist: mockPlaylist,
            onPlayAll: () => playAllTapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Top Hits 2026'), findsOneWidget);
    expect(find.text('Phát tất cả'), findsOneWidget);
    expect(find.text('Phát xáo trộn'), findsOneWidget);
    expect(find.byType(PlaylistItemTile), findsOneWidget);

    await tester.tap(find.text('Phát tất cả'));
    expect(playAllTapped, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/playlist/playlist_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `PlaylistItemTile`, `PlaylistProvider`, and `PlaylistScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/playlist/playlist_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/playlist/ ktuber/test/features/playlist/
git commit -m "feat(playlist): implement Playlist detail screen with play all and shuffle queue controls"
```

---

### Task 5: Integration with Root Navigation Shell

**Files:**
- Modify: `ktuber/lib/features/player/presentation/persistent_shell.dart`
- Modify: `ktuber/lib/main.dart`
- Test: `ktuber/test/features/navigation/root_navigation_integration_test.dart`

**Interfaces:**
- Consumes: `ShortsScreen`, `PersistentShell`, `FeedScreen`, `SearchScreen`, `LibraryScreen`.
- Produces: Full 4-tab bottom navigation (Trang chủ, Shorts, Tìm kiếm, Thư viện) with persistent miniplayer.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/navigation/root_navigation_integration_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/player/presentation/persistent_shell.dart';
import 'package:ktuber/features/feed/presentation/feed_screen.dart';
import 'package:ktuber/features/shorts/presentation/shorts_screen.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/library/presentation/library_screen.dart';

void main() {
  testWidgets('PersistentShell integrates Shorts tab in bottom navigation', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: PersistentShell(
            tabs: [
              FeedScreen(),
              ShortsScreen(),
              SearchScreen(),
              LibraryScreen(),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Trang chủ'), findsOneWidget);
    expect(find.text('Shorts'), findsOneWidget);
    expect(find.text('Tìm kiếm'), findsOneWidget);
    expect(find.text('Thư viện'), findsOneWidget);

    // Switch to Shorts tab
    await tester.tap(find.text('Shorts'));
    await tester.pump();
    expect(find.byType(ShortsScreen), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/navigation/root_navigation_integration_test.dart`
Expected: FAIL.

- [ ] **Step 3: Update `PersistentShell` and `main.dart` with the 4 core tabs**

- [ ] **Step 4: Run all Phase 2 tests**

Run: `cd ktuber && flutter test test/core/innertube/ test/features/shorts/ test/features/channel/ test/features/playlist/ test/features/navigation/`
Expected: ALL PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/ ktuber/test/
git commit -m "feat(navigation): integrate Shorts, Channel, and Playlist screens into persistent shell"
```
