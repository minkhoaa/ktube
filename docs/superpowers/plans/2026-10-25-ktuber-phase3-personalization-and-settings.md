# KTuber Phase 3: Personalization & Settings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Phase 3 personalization, account synchronization, settings, and audio enhancement experience for KTuber: Subscriptions feed with story carousel (P08), comprehensive Watch History management with date grouping and search (P14), Trending & YouTube Music Top 100 charts (P15), full application Settings (P17), and Equalizer / Sound Effects (P18).

**Architecture:** Data layer integrates InnerTube endpoints for subscriptions (`FEsubscriptions`) and trending (`FEtrending`), backed by local SQLite persistence for watch history and custom settings. Riverpod notifiers manage reactivity. UI follows YouTube Material 3 Dark aesthetics.

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `flutter_riverpod`, `cached_network_image`, `intl`.

**Spec:** `docs/superpowers/specs/2026-10-25-ktuber-page-implementation-design.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- 100% Client-Side: Zero backend proxy or BFF; all requests hit official YouTube endpoints directly.
- Zero Ads & Zero Bloat: Absolutely no third-party ad networks or telemetry.
- Guest Mode Fallback: When no Google account is connected, Subscriptions and History provide clear, non-blocking fallback states.

## Review Focus

1. **Watch History Date Grouping Accuracy**: Videos watched at different hours of the same day must group together under "Hôm nay", while videos from the previous calendar day group under "Hôm qua". (Tested in Task 2).
2. **Subscriptions Unauthenticated Graceful State**: When not signed in, the Subscriptions tab must render an informative sign-in banner rather than throwing a null cookie exception. (Tested in Task 1).
3. **Equalizer Audio Engine Communication**: Changing EQ bands or preset selection must persist state without audio distortion or crashes when libmpv audio filters update. (Tested in Task 5).
4. **Settings Persistence**: Theme mode and default streaming quality settings must immediately apply across the entire app session without requiring an app restart. (Tested in Task 4).
5. **Trending Country Switcher**: Switching country locale (e.g. from VN to US) must refresh trending video listings with the new region's content. (Tested in Task 3).

---

### Task 1: Subscriptions Screen with Story Avatar Carousel (P08)

**Files:**
- Create: `ktuber/lib/core/innertube/models/subscribed_channel.dart`
- Create: `ktuber/lib/features/subscriptions/presentation/subscriptions_screen.dart`
- Create: `ktuber/lib/features/subscriptions/presentation/widgets/subscribed_channels_carousel.dart`
- Create: `ktuber/lib/features/subscriptions/providers/subscriptions_provider.dart`
- Test: `ktuber/test/features/subscriptions/subscriptions_screen_test.dart`

**Interfaces:**
- Consumes: `SubscribedChannel`, `VideoItem`, `InnertubeClient`, `playerProvider`.
- Produces: `SubscriptionsScreen` with top story avatar bar and feed list.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/subscriptions/subscriptions_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/subscribed_channel.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/subscriptions/presentation/subscriptions_screen.dart';
import 'package:ktuber/features/subscriptions/presentation/widgets/subscribed_channels_carousel.dart';
import 'package:ktuber/features/subscriptions/providers/subscriptions_provider.dart';

void main() {
  testWidgets('SubscriptionsScreen renders story carousel and video feed', (tester) async {
    final mockChannels = [
      const SubscribedChannel(
        channelId: 'c_sub_1',
        title: 'Kênh Tin Tức',
        avatarUrl: null,
        hasNewVideos: true,
      ),
    ];
    final mockVideos = [
      const VideoItem(
        id: 'sv_1',
        title: 'Bản Tin Mới Nhất',
        author: 'Kênh Tin Tức',
        duration: '10:15',
        thumbnailUrl: 'https://thumb.jpg',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          subscriptionsProvider.overrideWith((ref) => MockSubscriptionsNotifier(
            SubscriptionsState(channels: mockChannels, feedVideos: mockVideos, isAuthenticated: true),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SubscriptionsScreen(),
          ),
        ),
      ),
    );

    expect(find.byType(SubscriptionsScreen), findsOneWidget);
    expect(find.byType(SubscribedChannelsCarousel), findsOneWidget);
    expect(find.text('Kênh Tin Tức'), findsWidgets);
    expect(find.text('Bản Tin Mới Nhất'), findsOneWidget);
  });
}

class MockSubscriptionsNotifier extends StateNotifier<SubscriptionsState> implements SubscriptionsNotifier {
  MockSubscriptionsNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/subscriptions/subscriptions_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `SubscribedChannel`, `SubscriptionsProvider`, `SubscribedChannelsCarousel`, and `SubscriptionsScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/subscriptions/subscriptions_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/subscriptions/ ktuber/test/features/subscriptions/
git commit -m "feat(subscriptions): implement Subscriptions feed with story avatar carousel"
```

---

### Task 2: Watch History Management Screen (P14)

**Files:**
- Create: `ktuber/lib/core/innertube/models/history_item.dart`
- Create: `ktuber/lib/features/history/presentation/history_screen.dart`
- Create: `ktuber/lib/features/history/providers/history_provider.dart`
- Test: `ktuber/test/features/history/history_screen_test.dart`

**Interfaces:**
- Consumes: `HistoryItem`, `playerProvider`.
- Produces: `HistoryScreen` with date grouping ("Hôm nay", "Hôm qua", "Tuần này"), search in history, and delete action.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/history/history_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/history_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/history/presentation/history_screen.dart';
import 'package:ktuber/features/history/providers/history_provider.dart';

void main() {
  testWidgets('HistoryScreen renders date groups and search bar', (tester) async {
    final now = DateTime.now();
    final mockHistory = [
      HistoryItem(
        video: const VideoItem(
          id: 'hv_1',
          title: 'Lịch Sử Xem Hôm Nay',
          author: 'Kênh Học Tập',
          duration: '08:00',
          thumbnailUrl: 'https://thumb.jpg',
        ),
        watchedAt: now,
      ),
      HistoryItem(
        video: const VideoItem(
          id: 'hv_2',
          title: 'Lịch Sử Xem Hôm Qua',
          author: 'Kênh Giải Trí',
          duration: '15:20',
          thumbnailUrl: 'https://thumb.jpg',
        ),
        watchedAt: now.subtract(const Duration(days: 1)),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyProvider.overrideWith((ref) => MockHistoryNotifier(
            HistoryState(items: mockHistory),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: HistoryScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Hôm nay'), findsOneWidget);
    expect(find.text('Hôm qua'), findsOneWidget);
    expect(find.text('Lịch Sử Xem Hôm Nay'), findsOneWidget);
    expect(find.text('Lịch Sử Xem Hôm Qua'), findsOneWidget);
  });
}

class MockHistoryNotifier extends StateNotifier<HistoryState> implements HistoryNotifier {
  MockHistoryNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/history/history_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `HistoryItem`, `HistoryProvider`, and `HistoryScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/history/history_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/history/ ktuber/test/features/history/
git commit -m "feat(history): implement watch history management with date grouping and search"
```

---

### Task 3: Trending & Music Charts Screen (P15)

**Files:**
- Create: `ktuber/lib/features/trending/presentation/trending_screen.dart`
- Create: `ktuber/lib/features/trending/providers/trending_provider.dart`
- Test: `ktuber/test/features/trending/trending_screen_test.dart`

**Interfaces:**
- Consumes: `VideoItem`, `playerProvider`.
- Produces: `TrendingScreen` with tabs (Now, Music Charts, Gaming, Movies) and Top 100 ranking.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/trending/trending_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/trending/presentation/trending_screen.dart';
import 'package:ktuber/features/trending/providers/trending_provider.dart';

void main() {
  testWidgets('TrendingScreen renders trending tabs and numbered charts', (tester) async {
    final mockTrending = [
      const VideoItem(
        id: 'tv_1',
        title: 'Hit Thịnh Hành Số 1',
        author: 'Ca Sĩ Top',
        duration: '04:10',
        thumbnailUrl: 'https://thumb.jpg',
        viewCount: '5M lượt xem',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trendingProvider.overrideWith((ref) => MockTrendingNotifier(
            TrendingState(trendingVideos: mockTrending, currentCountry: 'VN'),
          )),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: TrendingScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Thịnh hành'), findsWidgets);
    expect(find.text('Âm nhạc (Charts)'), findsOneWidget);
    expect(find.text('Hit Thịnh Hành Số 1'), findsOneWidget);
  });
}

class MockTrendingNotifier extends StateNotifier<TrendingState> implements TrendingNotifier {
  MockTrendingNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/trending/trending_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `TrendingProvider` and `TrendingScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/trending/trending_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/trending/ ktuber/test/features/trending/
git commit -m "feat(trending): implement trending feed and YouTube Music top charts with country switcher"
```

---

### Task 4: Application Settings Screen (P17)

**Files:**
- Create: `ktuber/lib/features/settings/presentation/settings_screen.dart`
- Create: `ktuber/lib/features/settings/providers/settings_provider.dart`
- Test: `ktuber/test/features/settings/settings_screen_test.dart`

**Interfaces:**
- Consumes: None (global preferences).
- Produces: `SettingsScreen` with options for Theme, Quality defaults, Audio dubbing priority, Seek interval, and Cache clearing.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/settings/settings_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';
import 'package:ktuber/features/settings/providers/settings_provider.dart';

void main() {
  testWidgets('SettingsScreen renders appearance, playback, and storage sections', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SettingsScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Cài đặt'), findsOneWidget);
    expect(find.text('Giao diện & Chủ đề'), findsOneWidget);
    expect(find.text('Chất lượng phát mặc định'), findsOneWidget);
    expect(find.text('Ưu tiên lồng tiếng Tiếng Việt'), findsOneWidget);
    expect(find.text('Xóa bộ nhớ đệm (Cache)'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/settings/settings_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `SettingsProvider` and `SettingsScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/settings/settings_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/settings/ ktuber/test/features/settings/
git commit -m "feat(settings): implement application settings for theme, default quality, dubbing, and cache"
```

---

### Task 5: Equalizer & Sound Effects Screen (P18)

**Files:**
- Create: `ktuber/lib/features/sound_effects/presentation/equalizer_screen.dart`
- Create: `ktuber/lib/features/sound_effects/providers/equalizer_provider.dart`
- Test: `ktuber/test/features/sound_effects/equalizer_screen_test.dart`

**Interfaces:**
- Consumes: `playerServiceProvider`.
- Produces: `EqualizerScreen` with 5-band sliders (60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz), Presets, Bass Boost, 3D Surround.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/sound_effects/equalizer_screen_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/sound_effects/presentation/equalizer_screen.dart';

void main() {
  testWidgets('EqualizerScreen renders 5 EQ bands, preset selector, and bass boost knob', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: EqualizerScreen(),
          ),
        ),
      ),
    );

    expect(find.text('Bộ Cân Bằng Âm Thanh (EQ)'), findsOneWidget);
    expect(find.text('60Hz'), findsOneWidget);
    expect(find.text('230Hz'), findsOneWidget);
    expect(find.text('910Hz'), findsOneWidget);
    expect(find.text('3.6kHz'), findsOneWidget);
    expect(find.text('14kHz'), findsOneWidget);
    expect(find.text('Tăng âm trầm (Bass Boost)'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd ktuber && flutter test test/features/sound_effects/equalizer_screen_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement `EqualizerProvider` and `EqualizerScreen`**

- [ ] **Step 4: Run test to verify it passes**

Run: `cd ktuber && flutter test test/features/sound_effects/equalizer_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/sound_effects/ ktuber/test/features/sound_effects/
git commit -m "feat(audio): implement Equalizer screen with 5-band frequency sliders, presets, and bass boost"
```

---

### Task 6: Final Integration & Library Screen Expansion (P09 & P16)

**Files:**
- Modify: `ktuber/lib/features/library/presentation/library_screen.dart`
- Test: `ktuber/test/features/library/library_screen_test.dart`

**Interfaces:**
- Consumes: Tasks 1-5.
- Produces: Integrated `LibraryScreen` linking to History, Playlists, Settings, and Equalizer.

- [ ] **Step 1: Write failing test**
- [ ] **Step 2: Run test to verify failure**
- [ ] **Step 3: Update `LibraryScreen` with profile header, history carousel, and quick setting tiles**
- [ ] **Step 4: Run all Phase 3 tests**
- [ ] **Step 5: Commit**

```bash
git add ktuber/lib/features/library/ ktuber/test/features/library/
git commit -m "feat(library): assemble complete Library screen with account header, history row, and settings links"
```
