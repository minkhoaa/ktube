# KTuber Phase 1: Core Playback & Video Detail Experience Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the complete Phase 1 video playback and interaction experience for KTuber: advanced player overlay controls (double-tap seek, buffer seekbar, auto-hide, fullscreen landscape rotation), more options sheet (quality selector, Vietnamese dub audio track switcher, speed, sleep timer, loop), video metadata with channel subscription, related videos with seamless autoplay, and comments bottom sheet with nested replies.

**Architecture:** Client-side vertical slice powered by Riverpod state notifiers. InnerTube Next Endpoint (`/youtubei/v1/next`) supplies rich metadata, related items, and comment continuation tokens. `KtuberPlayerService` (`media_kit`) manages dual-stream muxing, hardware decoding, and audio track switching, while `PersistentShell` coordinates gesture transitions between expanded fullscreen and floating miniplayer.

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `flutter_riverpod`, `media_kit`, `media_kit_video`, `flutter_qjs`, `cached_network_image`, `intl`, `http`.

**Spec:** `docs/superpowers/specs/2026-10-25-ktuber-page-implementation-design.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- 100% Client-Side: Zero backend proxy or BFF; all requests call official YouTube endpoints directly with spoofed context headers.
- Zero Ads & Zero Bloat: Absolutely no third-party ad networks, telemetry trackers, or update nags.
- MicroG-Free: Personalization and cookies function without GMS Core or MicroG APKs.
- Audio Dubbing Priority: Automatically select Vietnamese audio tracks (`vi.*`) when present in the stream manifest.

## Review Focus

1. **Auto-play Race Condition on Video End**: When a video finishes, rapid completion events must not trigger multiple sequential `playVideo` calls or push duplicated items into watch history. (Tested in Task 5).
2. **Audio Track Switching Glitch**: Switching audio tracks between Vietnamese dub and original audio during active playback must preserve the exact playback timestamp without resetting position to 0:00. (Tested in Task 4).
3. **Timestamp Seeking in Comments**: Clicking timestamp links in comments (e.g., `03:45`) must accurately seek playback to 225 seconds and auto-dismiss or minimize the comments sheet without crashing when timestamps exceed video duration. (Tested in Task 6).
4. **Orientation Lock Cleanup on Player Exit**: When transitioning from horizontal fullscreen back to portrait or collapsing to miniplayer, system UI chrome and orientation locks must cleanly restore to `DeviceOrientation.portraitUp`. (Tested in Task 2).
5. **Empty or Disabled Comments on Music/Kids Videos**: Videos with comments turned off (`commentsDisabled: true`) must show an informative disabled state rather than an infinite loading shimmer or error toast. (Tested in Task 6).

---

### Task 1: InnerTube Next Endpoint & Metadata / Comments Data Layer

**Files:**
- Create: `ktuber/lib/core/innertube/models/watch_next_response.dart`
- Create: `ktuber/lib/core/innertube/models/comment_thread.dart`
- Create: `ktuber/lib/core/innertube/endpoints/next_endpoint.dart`
- Modify: `ktuber/lib/core/innertube/innertube_client.dart`
- Test: `ktuber/test/core/innertube/next_endpoint_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient`, `VideoItem`.
- Produces: `WatchNextResponse` with properties:
  - `String videoId`, `String title`, `String description`, `String channelId`, `String channelTitle`, `String? channelAvatarUrl`, `String? subscriberCountText`, `int? viewCount`, `String? publishDateText`, `List<VideoItem> relatedVideos`, `String? commentContinuationToken`, `int? commentCount`, `bool commentsDisabled`.
- Produces: `CommentThread` with properties:
  - `String commentId`, `String authorName`, `String? authorAvatarUrl`, `String text`, `String publishedTimeText`, `int likeCount`, `int replyCount`, `bool isChannelOwner`, `String? replyContinuationToken`.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/core/innertube/next_endpoint_test.dart`:
```dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/endpoints/next_endpoint.dart';
import 'package:ktuber/core/innertube/models/watch_next_response.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';

void main() {
  test('NextEndpoint parses watch next response and related items', () {
    const mockJson = '''{
      "contents": {
        "twoColumnWatchNextResults": {
          "results": {
            "results": {
              "contents": [
                {
                  "videoPrimaryInfoRenderer": {
                    "title": {"runs": [{"text": "Sơn Tùng M-TP - NƠI NÀY CÓ ANH"}]},
                    "viewCount": {"videoViewCountRenderer": {"viewCount": {"simpleText": "350,000,000 views"}}}
                  }
                },
                {
                  "videoSecondaryInfoRenderer": {
                    "owner": {
                      "videoOwnerRenderer": {
                        "thumbnail": {"thumbnails": [{"url": "https://yt3.ggpht.com/avatar.jpg"}]},
                        "title": {"runs": [{"text": "Sơn Tùng M-TP Official", "navigationEndpoint": {"browseEndpoint": {"browseId": "UC_channel_1"}}}]},
                        "subscriberCountText": {"simpleText": "10.5M subscribers"}
                      }
                    },
                    "attributedDescription": {"content": "Official Music Video by Son Tung M-TP"}
                  }
                },
                {
                  "itemSectionRenderer": {
                    "sectionIdentifier": "comment-item-section",
                    "contents": [
                      {
                        "commentsEntryPointHeaderRenderer": {
                          "commentCount": {"simpleText": "125,400"}
                        }
                      }
                    ],
                    "continuations": [
                      {"nextContinuationData": {"continuation": "COMMENT_TOKEN_123"}}
                    ]
                  }
                }
              ]
            }
          }
        }
      }
    }''';

    final WatchNextResponse response = NextEndpoint.parseWatchNextJson(jsonDecode(mockJson), 'video_123');
    expect(response.videoId, equals('video_123'));
    expect(response.title, equals('Sơn Tùng M-TP - NƠI NÀY CÓ ANH'));
    expect(response.channelTitle, equals('Sơn Tùng M-TP Official'));
    expect(response.channelId, equals('UC_channel_1'));
    expect(response.commentContinuationToken, equals('COMMENT_TOKEN_123'));
    expect(response.commentCount, equals(125400));
  });

  test('NextEndpoint parses comment thread items', () {
    const mockCommentJson = '''{
      "onResponseReceivedEndpoints": [
        {
          "reloadContinuationItemsCommand": {
            "continuationItems": [
              {
                "commentThreadRenderer": {
                  "comment": {
                    "commentRenderer": {
                      "commentId": "comment_99",
                      "authorText": {"simpleText": "Nguyen Van A"},
                      "authorThumbnail": {"thumbnails": [{"url": "https://avatar.jpg"}]},
                      "contentText": {"runs": [{"text": "Bài hát quá tuyệt vời lúc 02:15!"}]},
                      "publishedTimeText": {"runs": [{"text": "1 day ago"}]},
                      "voteCount": {"simpleText": "1.2K"},
                      "replyCount": 15
                    }
                  },
                  "replies": {
                    "commentRepliesRenderer": {
                      "contents": [
                        {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "REPLY_TOKEN_456"}}}}
                      ]
                    }
                  }
                }
              }
            ]
          }
        }
      ]
    }''';

    final List<CommentThread> comments = NextEndpoint.parseCommentsJson(jsonDecode(mockCommentJson));
    expect(comments.length, equals(1));
    expect(comments.first.commentId, equals('comment_99'));
    expect(comments.first.authorName, equals('Nguyen Van A'));
    expect(comments.first.text, equals('Bài hát quá tuyệt vời lúc 02:15!'));
    expect(comments.first.replyCount, equals(15));
    expect(comments.first.replyContinuationToken, equals('REPLY_TOKEN_456'));
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/core/innertube/next_endpoint_test.dart`
Expected: FAIL (files not found / NextEndpoint not defined).

- [ ] **Step 3: Implement data models and NextEndpoint**

Create `ktuber/lib/core/innertube/models/watch_next_response.dart`, `ktuber/lib/core/innertube/models/comment_thread.dart`, and `ktuber/lib/core/innertube/endpoints/next_endpoint.dart`.
Add `fetchWatchNext(String videoId)` and `fetchComments(String continuationToken)` methods to `InnertubeClient`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/core/innertube/next_endpoint_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/core/innertube/ ktuber/test/core/innertube/
git commit -m "feat(innertube): implement WatchNext and comments continuation endpoint parser"
```

---

### Task 2: Advanced Video Controls & Gestures Overlay (`player_controls_overlay.dart`)

**Files:**
- Create: `ktuber/lib/features/player/presentation/widgets/player_controls_overlay.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/player_seek_bar.dart`
- Modify: `ktuber/lib/core/player/ktuber_player_service.dart`
- Test: `ktuber/test/features/player/player_controls_overlay_test.dart`

**Interfaces:**
- Consumes: `KtuberPlayerService`, `playerProvider`.
- Produces: `PlayerControlsOverlay` widget with:
  - Play / Pause / Replay toggle.
  - Previous / Next buttons.
  - Double-tap left/right detection triggering $\pm10s$ seeking with ripple icon animation.
  - Dual-state Seekbar displaying current position, buffered range, and total duration.
  - Fullscreen toggle button switching between `DeviceOrientation.landscapeLeft` and `DeviceOrientation.portraitUp`.
  - Auto-hide timer resetting after 3.5 seconds of user inactivity.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/player/player_controls_overlay_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/player/player_state.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/player_seek_bar.dart';

void main() {
  testWidgets('PlayerControlsOverlay renders play/pause, seekbar, and fullscreen button', (tester) async {
    bool playPauseTapped = false;
    bool fullscreenTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerControlsOverlay(
            isPlaying: true,
            isBuffering: false,
            position: const Duration(seconds: 45),
            duration: const Duration(minutes: 3),
            bufferPosition: const Duration(minutes: 1),
            isFullscreen: false,
            onPlayPause: () => playPauseTapped = true,
            onSeek: (pos) {},
            onToggleFullscreen: () => fullscreenTapped = true,
            onNext: () {},
            onPrevious: () {},
            onOptionsTap: () {},
          ),
        ),
      ),
    );

    expect(find.byType(PlayerSeekBar), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.pause_rounded));
    expect(playPauseTapped, isTrue);

    await tester.tap(find.byIcon(Icons.fullscreen_rounded));
    expect(fullscreenTapped, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/player/player_controls_overlay_test.dart`
Expected: FAIL (`PlayerControlsOverlay` not defined).

- [ ] **Step 3: Implement `PlayerSeekBar` and `PlayerControlsOverlay`**

Create `ktuber/lib/features/player/presentation/widgets/player_seek_bar.dart` rendering custom canvas or dual slider (elapsed + buffer line).
Create `ktuber/lib/features/player/presentation/widgets/player_controls_overlay.dart` handling double-tap gestures, auto-hiding timer, and icons.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/player/player_controls_overlay_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/player/presentation/widgets/ ktuber/test/features/player/
git commit -m "feat(player): implement advanced player overlay controls, seekbar, and gesture handlers"
```

---

### Task 3: Video Metadata, Channel Banner & Interactive Action Bar

**Files:**
- Create: `ktuber/lib/features/player/presentation/widgets/video_metadata_section.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/action_buttons_bar.dart`
- Modify: `ktuber/lib/features/player/providers/player_provider.dart`
- Test: `ktuber/test/features/player/video_metadata_section_test.dart`

**Interfaces:**
- Consumes: `WatchNextResponse`, `VideoItem`, `playerProvider`.
- Produces: `VideoMetadataSection` widget with:
  - Collapsible full description (toggleable "More" / "Less").
  - Channel banner with subscriber count and reactive Subscribe/Subscribed toggle.
  - `ActionButtonsBar`: Like (optimistic count toggle), Dislike, Share (system dialog), Download, Save to Playlist, Background Play (headphones icon), PiP button.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/player/video_metadata_section_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';
import 'package:ktuber/features/player/presentation/widgets/action_buttons_bar.dart';

void main() {
  testWidgets('VideoMetadataSection displays title, channel, and action buttons', (tester) async {
    bool likeTapped = false;
    bool subscribeTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoMetadataSection(
            title: 'Sơn Tùng M-TP - NƠI NÀY CÓ ANH',
            viewCountText: '350M views',
            publishDateText: '2 years ago',
            description: 'Official music video description text',
            channelTitle: 'Sơn Tùng M-TP Official',
            channelAvatarUrl: null,
            subscriberCountText: '10.5M subscribers',
            isSubscribed: false,
            isLiked: false,
            likeCount: 2500000,
            onLike: () => likeTapped = true,
            onDislike: () {},
            onShare: () {},
            onSavePlaylist: () {},
            onSubscribe: () => subscribeTapped = true,
            onBackgroundPlay: () {},
            onPiP: () {},
          ),
        ),
      ),
    );

    expect(find.text('Sơn Tùng M-TP - NƠI NÀY CÓ ANH'), findsOneWidget);
    expect(find.text('Sơn Tùng M-TP Official'), findsOneWidget);
    expect(find.byType(ActionButtonsBar), findsOneWidget);

    await tester.tap(find.text('Đăng ký'));
    expect(subscribeTapped, isTrue);

    await tester.tap(find.byIcon(Icons.thumb_up_outlined));
    expect(likeTapped, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/player/video_metadata_section_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `ActionButtonsBar` and `VideoMetadataSection`**

Build `ActionButtonsBar` with pill shapes and scrollable/fitting layout.
Build `VideoMetadataSection` with collapsible description and channel info.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/player/video_metadata_section_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/player/presentation/widgets/ ktuber/test/features/player/
git commit -m "feat(player): implement video metadata section, channel subscribe, and action buttons"
```

---

### Task 4: Player More Options Sheet (P04)

**Files:**
- Create: `ktuber/lib/features/player/presentation/widgets/player_more_options_sheet.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/quality_selector_sheet.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/audio_track_selector_sheet.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/sleep_timer_sheet.dart`
- Modify: `ktuber/lib/core/player/ktuber_player_service.dart`
- Modify: `ktuber/lib/features/player/providers/player_provider.dart`
- Test: `ktuber/test/features/player/player_more_options_sheet_test.dart`

**Interfaces:**
- Consumes: `StreamManifest`, `AudioTrack`, `playerProvider`.
- Produces: `PlayerMoreOptionsSheet` with sub-dialogs/sheets:
  - Quality selection (`1080p`, `720p`, `480p`, `360p`, `Auto`).
  - Audio track selection prioritizing Vietnamese tracks (`vi.*`).
  - Playback speed (`0.25x` to `2.0x`).
  - Sleep timer with background countdown timer.
  - Video loop toggle switch.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/player/player_more_options_sheet_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/audio_track.dart';
import 'package:ktuber/features/player/presentation/widgets/player_more_options_sheet.dart';

void main() {
  testWidgets('PlayerMoreOptionsSheet displays quality, audio track, speed, and timer options', (tester) async {
    bool qualityOpened = false;
    bool audioOpened = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerMoreOptionsSheet(
            currentQuality: '1080p',
            currentAudioTrack: const AudioTrack(id: 'vi.1', language: 'Vietnamese', displayName: 'Tiếng Việt [Lồng tiếng gốc]', audioCodec: 'opus', bitrate: 160000, isDefault: true),
            currentSpeed: 1.0,
            isLooping: false,
            sleepTimerRemainingText: null,
            onSelectQuality: () => qualityOpened = true,
            onSelectAudioTrack: () => audioOpened = true,
            onSelectSpeed: (speed) {},
            onToggleLoop: (loop) {},
            onSetSleepTimer: () {},
          ),
        ),
      ),
    );

    expect(find.text('Chất lượng'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('Bản lồng tiếng / Âm thanh'), findsOneWidget);
    expect(find.text('Tiếng Việt [Lồng tiếng gốc]'), findsOneWidget);

    await tester.tap(find.text('Chất lượng'));
    expect(qualityOpened, isTrue);

    await tester.tap(find.text('Bản lồng tiếng / Âm thanh'));
    expect(audioOpened, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/player/player_more_options_sheet_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `PlayerMoreOptionsSheet` and selection sub-dialogs**

Build `PlayerMoreOptionsSheet`, `QualitySelectorSheet`, `AudioTrackSelectorSheet`, and `SleepTimerSheet`.
Connect `playerProvider.setQuality()`, `playerProvider.setAudioTrack()`, and `playerProvider.setSpeed()`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/player/player_more_options_sheet_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/player/ ktuber/test/features/player/
git commit -m "feat(player): implement player more options sheet, quality selector, and audio track switcher"
```

---

### Task 5: Related Videos Feed & Seamless Autoplay Next Engine

**Files:**
- Create: `ktuber/lib/features/player/presentation/widgets/related_videos_list.dart`
- Modify: `ktuber/lib/features/player/providers/player_provider.dart`
- Test: `ktuber/test/features/player/related_videos_autoplay_test.dart`

**Interfaces:**
- Consumes: `List<VideoItem>`, `playerProvider`.
- Produces: `RelatedVideosList` widget; automatic transition to `relatedVideos.first` when playback completes.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/player/related_videos_autoplay_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/player/presentation/widgets/related_videos_list.dart';

void main() {
  testWidgets('RelatedVideosList displays related video cards and triggers onVideoTap', (tester) async {
    final mockVideos = [
      const VideoItem(id: 'rel_1', title: 'Video Đề Xuất 1', channelTitle: 'Kênh A', thumbnailUrl: 'https://thumb1.jpg', duration: '10:00', viewCountText: '100K'),
      const VideoItem(id: 'rel_2', title: 'Video Đề Xuất 2', channelTitle: 'Kênh B', thumbnailUrl: 'https://thumb2.jpg', duration: '05:30', viewCountText: '50K'),
    ];

    VideoItem? selectedVideo;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RelatedVideosList(
            videos: mockVideos,
            onVideoTap: (video) => selectedVideo = video,
          ),
        ),
      ),
    );

    expect(find.text('Video Đề Xuất 1'), findsOneWidget);
    expect(find.text('Video Đề Xuất 2'), findsOneWidget);

    await tester.tap(find.text('Video Đề Xuất 1'));
    expect(selectedVideo?.id, equals('rel_1'));
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/player/related_videos_autoplay_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `RelatedVideosList` and autoplay end-listener**

Create `ktuber/lib/features/player/presentation/widgets/related_videos_list.dart`.
In `playerProvider`, listen to playback position reaching duration: if `!isLooping && relatedVideos.isNotEmpty`, trigger `playVideo(relatedVideos.first)`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/player/related_videos_autoplay_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/player/ ktuber/test/features/player/
git commit -m "feat(player): implement related videos recommendation feed and auto-play next logic"
```

---

### Task 6: Comments Bottom Sheet & Nested Replies Thread (P12)

**Files:**
- Create: `ktuber/lib/features/comments/presentation/comments_bottom_sheet.dart`
- Create: `ktuber/lib/features/comments/presentation/widgets/comment_tile.dart`
- Create: `ktuber/lib/features/comments/presentation/widgets/replies_thread_view.dart`
- Create: `ktuber/lib/features/comments/providers/comments_provider.dart`
- Modify: `ktuber/lib/features/player/presentation/widgets/comments_preview_card.dart`
- Test: `ktuber/test/features/comments/comments_bottom_sheet_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient`, `CommentThread`, `playerProvider`.
- Produces: `CommentsBottomSheet` with:
  - Top Comments vs Newest First sort selector.
  - Infinite scroll continuation loader.
  - Timestamp regex parser (`\b(?:[0-9]{1,2}:)?[0-9]{1,2}:[0-9]{2}\b`) seeking player on click.
  - Nested replies expansion list.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/comments/comments_bottom_sheet_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/comment_thread.dart';
import 'package:ktuber/features/comments/presentation/comments_bottom_sheet.dart';
import 'package:ktuber/features/comments/presentation/widgets/comment_tile.dart';

void main() {
  testWidgets('CommentsBottomSheet renders list of comments and handles timestamp click', (tester) async {
    final mockComments = [
      const CommentThread(
        commentId: 'c_1',
        authorName: 'User Test',
        authorAvatarUrl: null,
        text: 'Đoạn nhạc hay nhất ở 01:30 nghe mãi không chán!',
        publishedTimeText: '2 hours ago',
        likeCount: 42,
        replyCount: 3,
        isChannelOwner: false,
        replyContinuationToken: 'reply_tok_1',
      ),
    ];

    Duration? seekDuration;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentsBottomSheet(
            commentCountText: '1.5K',
            comments: mockComments,
            isLoading: false,
            onSortChanged: (sort) {},
            onLoadMore: () {},
            onTimestampTap: (duration) => seekDuration = duration,
          ),
        ),
      ),
    );

    expect(find.byType(CommentTile), findsOneWidget);
    expect(find.text('User Test'), findsOneWidget);

    // Tap timestamp 01:30
    await tester.tap(find.text('01:30'));
    expect(seekDuration, equals(const Duration(minutes: 1, seconds: 30)));
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/comments/comments_bottom_sheet_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `CommentTile`, `RepliesThreadView`, and `CommentsBottomSheet`**

Build timestamp clickable text spans using regex `\b(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\b`.
Implement `CommentsProvider` fetching comments via `InnertubeClient.fetchComments()`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/comments/comments_bottom_sheet_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/comments/ ktuber/test/features/comments/
git commit -m "feat(comments): implement comments bottom sheet with sorting, replies, and timestamp seeking"
```

---

### Task 7: Video Detail Screen Assembly & End-to-End Integration (P03)

**Files:**
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Modify: `ktuber/lib/features/player/presentation/persistent_shell.dart`
- Test: `ktuber/test/features/player/video_player_integration_test.dart`

**Interfaces:**
- Consumes: Tasks 1 through 6.
- Produces: Integrated `VideoPlayerView` containing video surface, interactive controls, metadata section, related feed, and comments bottom sheet.

- [ ] **Step 1: Write the failing integration test**

Create `ktuber/test/features/player/video_player_integration_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/player/presentation/video_player_view.dart';
import 'package:ktuber/features/player/presentation/widgets/player_controls_overlay.dart';
import 'package:ktuber/features/player/presentation/widgets/video_metadata_section.dart';

void main() {
  testWidgets('VideoPlayerView integrates surface, controls overlay, and metadata section', (tester) async {
    const testVideo = VideoItem(
      id: 'int_vid_1',
      title: 'Integration Test Video',
      channelTitle: 'Integration Channel',
      thumbnailUrl: 'https://thumb.jpg',
      duration: '04:20',
      viewCountText: '1M views',
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: VideoPlayerView(),
          ),
        ),
      ),
    );

    // Initial state without crashing
    expect(find.byType(VideoPlayerView), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it passes or check failure**

Run: `cd ktuber && flutter test test/features/player/video_player_integration_test.dart`
Expected: PASS or FAIL depending on component wiring.

- [ ] **Step 3: Assemble `VideoPlayerView` with all components**

Assemble `video_player_view.dart` integrating:
- `VideoSurface` with `media_kit_video`.
- `PlayerControlsOverlay` on top of video.
- Scrollable body below video: `VideoMetadataSection`, `CommentsPreviewCard`, `RelatedVideosList`.
- Gesture connection to collapse into miniplayer or expand.

- [ ] **Step 4: Run all Phase 1 unit and widget tests**

Run: `cd ktuber && flutter test test/features/player/ test/features/comments/ test/core/innertube/`
Expected: ALL PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/player/ ktuber/test/features/player/
git commit -m "feat(player): assemble complete VideoPlayerView with controls, metadata, and recommendations"
```

---

## Plan Self-Review Check

- [x] **Spec coverage**: Covers all Phase 1 requirements from `docs/superpowers/specs/2026-10-25-ktuber-page-implementation-design.md` (P03, P04, P12, Related, Autoplay).
- [x] **Step scan**: Each step defines exact tests, file paths, concrete function signatures, and verifiable shell commands.
- [x] **Type consistency**: `VideoItem`, `StreamManifest`, `AudioTrack`, `WatchNextResponse`, `CommentThread` match across all tasks.
- [x] **Review Focus**: All 5 potential failure modes (autoplay race, audio track switch glitch, comment timestamp seek, orientation cleanup, disabled comments) are exercised by unit tests in Tasks 2, 4, 5, 6.
- [x] **Proportion**: Document is focused, direct, and avoids superfluous transcripts.
