# KTuber Shorts Player, Channel Navigation & EQ Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Hoàn thiện 3 tính năng nâng cao còn thiếu của KTuber: (1) Trình phát video Shorts thực thụ (nhân `Player` & `Video` controller chạy mượt, auto-loop, tap to pause), (2) Điều hướng Kênh & Playlist từ màn hình phát video (`ChannelScreen` & `PlaylistScreen`), (3) Kết nối hiệu ứng Equalizer (EQ) trực tiếp vào nhân âm thanh `libmpv`.

**Architecture:** 
- Shorts Player: Tích hợp `media_kit` `Player` và `VideoController` vào `ShortsVideoCard`, nạp stream URL từ `InnertubeClient`, chỉ phát video ở trang hiện tại (`isPlaying && isCurrent`), giải phóng hoặc dừng khi lướt sang trang khác để tránh nghẽn RAM.
- Navigation: Thêm callback `onChannelTap(String channelId)` vào `VideoMetadataSection` và `VideoPlayerView`, mở `ChannelScreen` qua `Navigator.push`.
- EQ Hook: Bổ sung method `setEqualizerGains(List<double> gains)` trong `KtuberPlayerService`, gửi lệnh filter libmpv `player.setProperty('af', 'lavfi=[equalizer=f=...:g=...]')` khi slider EQ thay đổi.

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `media_kit`, `media_kit_video`, `flutter_riverpod`.

**Spec:** `docs/superpowers/specs/2026-10-25-ktuber-page-implementation-design.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- 100% Client-Side: Zero backend proxy; trực tiếp từ thiết bị tới endpoint YouTube.
- Smooth Swiping: Shorts player controller phải giải phóng/tạm dừng hợp lý, không gây giật lag hoặc rò rỉ bộ nhớ.
- 100% Tests Pass: Mọi tính năng phải đi kèm unit/widget tests.

## Review Focus

1. **Shorts Controller Lifecycle**: Khi người dùng vuốt qua lại giữa các Short, player của video cũ phải pause ngay lập tức, không để tiếng chạy đè lên nhau.
2. **Channel Navigation Parameter Integrity**: Bấm vào Avatar hoặc tên kênh phải truyền đúng `channelId` (hoặc fallback tìm kiếm) sang `ChannelScreen`.
3. **Equalizer Filter Stability**: Thay đổi thanh gạt tần số không được làm vấp luồng phát âm thanh hoặc gây crash libmpv.

---

### Task 1: Shorts Video Player Controller & Real Playback (P07)

**Files:**
- Modify: `ktuber/lib/features/shorts/presentation/widgets/shorts_video_card.dart`
- Modify: `ktuber/lib/features/shorts/presentation/shorts_screen.dart`
- Test: `ktuber/test/features/shorts/shorts_player_playback_test.dart`

**Interfaces:**
- `ShortsVideoCard`: Quản lý lifecycle của `Player` và `VideoController`, nạp URL stream trực tiếp từ `innertubeClientProvider.getPlayerManifest(item.videoId)`.
- Khi `isPlaying == true` và thẻ đang active: Video tự động phát và lặp lại liên tục (`PlaylistMode.loop`).
- Khi user chạm vào màn hình: Pause / Resume kèm hiệu ứng icon nhấp nháy.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement Player and VideoController in `ShortsVideoCard`**
- [x] **Step 4: Run tests and verify they pass**
- [x] **Step 5: Commit changes**

---

### Task 2: Channel & Playlist Navigation from Player (P10 & P11)

**Files:**
- Modify: `ktuber/lib/features/player/presentation/widgets/video_metadata_section.dart`
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Test: `ktuber/test/features/player/channel_navigation_test.dart`

**Interfaces:**
- `VideoMetadataSection`: Nhận `VoidCallback? onChannelTap`, bọc `InkWell` cho cả `CircleAvatar` và `widget.channelTitle`.
- `VideoPlayerView`: Truyền `onChannelTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChannelScreen(channelId: channelId)))`.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement channel tap navigation in `VideoMetadataSection` and `VideoPlayerView`**
- [x] **Step 4: Run tests and verify they pass**
- [x] **Step 5: Commit changes**

---

### Task 3: Equalizer Audio Filter Hook to `libmpv` Core (P18)

**Files:**
- Modify: `ktuber/lib/core/player/ktuber_player_service.dart`
- Modify: `ktuber/lib/features/sound_effects/providers/equalizer_provider.dart`
- Modify: `ktuber/lib/features/sound_effects/presentation/equalizer_screen.dart`
- Test: `ktuber/test/features/sound_effects/equalizer_filter_hook_test.dart`

**Interfaces:**
- `KtuberPlayerService.setEqualizer(List<double> gains, bool isEnabled)`: Cập nhật filter âm thanh `af` sang `libmpv`.
- `EqualizerNotifier`: Khi người dùng thay đổi băng tần, cập nhật sang `KtuberPlayerService`.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement Equalizer filter hook in `KtuberPlayerService` and `EqualizerNotifier`**
- [x] **Step 4: Run tests and verify they pass**
- [x] **Step 5: Commit changes**
