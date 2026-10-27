# KTuber 2-Way Sync & Player Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Hoàn thiện các tính năng cốt lõi còn lại: (1) Tự động ghi nhận lịch sử xem & Sao chép liên kết chia sẻ, (2) Quản lý kênh đăng ký cục bộ & đồng bộ 2 chiều với Google, (3) Quản lý Playlist cá nhân & Hộp thoại "Lưu danh sách phát", (4) Trích xuất và hiển thị phụ đề thời gian thực (Captions / CC), (5) Hộp thoại tùy biến Theme và thời gian tua trong Cài đặt.

**Architecture:** 
- Tầng History & Share: `PlayerNotifier` tự động gọi `historyProvider.recordHistory(video)` khi nạp stream; nút Share sử dụng `Clipboard.setData` sao chép link chuẩn.
- Tầng Subscriptions: `LocalSubscriptionsStore` lưu trữ các kênh đã đăng ký trên máy; `SubscriptionsNotifier.toggleSubscribe` cập nhật bộ nhớ máy tức thì và gửi ngầm request `/subscription/subscribe` hoặc `/unsubscribe` tới Google nếu đã đăng nhập.
- Tầng Playlists: `LocalPlaylistsStore` quản lý playlist Xem sau, Đã thích, và playlist người dùng tự tạo; `SaveToPlaylistBottomSheet` cho phép tick chọn hoặc tạo playlist mới; đồng bộ like qua `/like/like`.
- Tầng Captions: Trích xuất `captionTracks` từ InnerTube, tải và parse timestamp phụ đề, render `CaptionOverlay` đồng bộ theo `position` của player, tích hợp menu chọn phụ đề vào `PlayerMoreOptionsSheet`.
- Tầng Settings: Triển khai dialog chọn `ThemeMode` và `doubleTapSeekSeconds`.

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `flutter_riverpod`, `media_kit`, `flutter/services.dart`.

**Spec:** `docs/superpowers/specs/2026-10-26-ktuber-two-way-sync-and-player-enhancements-design.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- Offline-First: Tất cả các thao tác (Subscribe, Save playlist, History) phải phản hồi 0ms trên UI và lưu ngay vào bộ nhớ máy kể cả khi mất mạng.
- Zero Ads & Zero Telemetry.
- 100% Test Pass: Mọi tính năng đều phải có unit / widget tests đi kèm.

## Review Focus

1. **Auto History Duplication**: Video xem nhiều lần trong ngày phải cập nhật thời gian xem mới nhất lên đầu danh sách chứ không tạo bản ghi trùng lặp vô hạn.
2. **Subscription Optimistic State Consistency**: Khi bấm Đăng ký / Hủy đăng ký, trạng thái nút bấm trên Video, Kênh và tab Kênh đăng ký phải đồng bộ ngay lập tức.
3. **Playlist Multi-Selection**: Tick chọn nhiều playlist trong `SaveToPlaylistBottomSheet` phải cập nhật đồng thời vào các playlist tương ứng mà không làm mất video cũ.
4. **Caption Timestamp Accuracy**: Phụ đề phải hiển thị chính xác theo `position` hiện tại của player và tự ẩn khi hết câu hoặc khi tua video.
5. **Settings Immediate Reactivity**: Đổi theme hoặc thời gian tua phải áp dụng ngay cho toàn ứng dụng mà không cần khởi động lại.

---

### Task 1: Auto-Record Watch History & Video Share Link

**Files:**
- Modify: `ktuber/lib/features/player/providers/player_provider.dart`
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Test: `ktuber/test/features/player/auto_history_and_share_test.dart`

**Interfaces:**
- `PlayerNotifier.playVideo`: Khi bắt đầu phát video, gọi `_ref.read(historyProvider.notifier).recordHistory(video)`.
- `VideoPlayerView`: Gắn `onShare: () { Clipboard.setData(ClipboardData(text: 'https://youtu.be/${video.id}')); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã sao chép liên kết video'))); }`.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement Auto-Record in PlayerNotifier and Share in VideoPlayerView**
- [x] **Step 4: Run tests and verify they pass**
- [x] **Step 5: Commit changes**

---

### Task 2: Local Subscriptions Store & 2-Way Google Sync

**Files:**
- Create: `ktuber/lib/core/storage/local_subscriptions_store.dart`
- Modify: `ktuber/lib/core/innertube/innertube_client.dart`
- Modify: `ktuber/lib/features/subscriptions/providers/subscriptions_provider.dart`
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Modify: `ktuber/lib/features/channel/presentation/channel_screen.dart`
- Test: `ktuber/test/features/subscriptions/subscriptions_2way_sync_test.dart`

**Interfaces:**
- `LocalSubscriptionsStore`: Lưu/đọc danh sách `SubscribedChannel` từ file JSON máy.
- `InnertubeClient.subscribeChannel(String channelId)` & `unsubscribeChannel(String channelId)`.
- `SubscriptionsNotifier.toggleSubscribe(SubscribedChannel channel)`: Cập nhật local store và gọi API nếu đăng nhập.
- `VideoPlayerView` và `ChannelScreen`: Gọi `subscriptionsProvider.notifier.toggleSubscribe(...)` khi bấm nút Đăng ký.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement LocalSubscriptionsStore and SubscriptionsNotifier.toggleSubscribe**
- [x] **Step 4: Connect Subscribe buttons in VideoPlayerView and ChannelScreen**
- [x] **Step 5: Run tests and verify they pass**
- [x] **Step 6: Commit changes**

---

### Task 3: Local Playlists Store & Save to Playlist BottomSheet

**Files:**
- Create: `ktuber/lib/core/innertube/models/user_playlist.dart`
- Create: `ktuber/lib/core/storage/local_playlists_store.dart`
- Create: `ktuber/lib/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart`
- Create: `ktuber/lib/features/playlist/providers/user_playlists_provider.dart`
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Test: `ktuber/test/features/playlist/save_to_playlist_test.dart`

**Interfaces:**
- `UserPlaylist` (id, title, isDefault, videoCount, videoIds).
- `LocalPlaylistsStore`: Quản lý các danh sách: "Xem sau", "Video đã thích", và các playlist tự tạo.
- `SaveToPlaylistBottomSheet`: Hiển thị danh sách checklist các playlist và input tạo playlist mới.
- `VideoPlayerView`: Bấm nút "Lưu" mở `SaveToPlaylistBottomSheet`; bấm nút "Thích" tự động thêm/bớt khỏi playlist "Video đã thích".

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement UserPlaylist model and LocalPlaylistsStore**
- [x] **Step 4: Implement SaveToPlaylistBottomSheet and connect to VideoPlayerView**
- [x] **Step 5: Run tests and verify they pass**
- [x] **Step 6: Commit changes**

---

### Task 4: Captions (CC) Extraction & Synchronized Subtitle Overlay

**Files:**
- Create: `ktuber/lib/core/innertube/models/caption_track.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/caption_overlay.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/caption_selector_sheet.dart`
- Modify: `ktuber/lib/core/innertube/models/stream_manifest.dart`
- Modify: `ktuber/lib/core/innertube/innertube_client.dart`
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Modify: `ktuber/lib/features/player/presentation/widgets/player_more_options_sheet.dart`
- Test: `ktuber/test/features/player/captions_engine_test.dart`

**Interfaces:**
- `CaptionTrack` (languageCode, name, url).
- `StreamManifest`: Bổ sung `List<CaptionTrack> captionTracks`.
- `CaptionOverlay`: Hiển thị dòng phụ đề bán trong suốt ở cạnh dưới video player.
- `PlayerMoreOptionsSheet`: Thêm mục "Phụ đề (CC)" mở `CaptionSelectorSheet`.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement CaptionTrack model and parse in InnertubeClient**
- [x] **Step 4: Implement CaptionOverlay and CaptionSelectorSheet**
- [x] **Step 5: Run tests and verify they pass**
- [x] **Step 6: Commit changes**

---

### Task 5: Settings Dialogs (Theme Mode & Double-Tap Seek Duration)

**Files:**
- Modify: `ktuber/lib/features/settings/presentation/settings_screen.dart`
- Test: `ktuber/test/features/settings/settings_dialogs_test.dart`

**Interfaces:**
- Hộp thoại chọn `ThemeMode`: Tối (Chuẩn YouTube), Sáng, Theo hệ thống.
- Hộp thoại chọn `doubleTapSeekSeconds`: 5 giây, 10 giây, 15 giây, 30 giây.
- Gọi trực tiếp `settingsProvider.notifier.setThemeMode(...)` và `setDoubleTapSeekSeconds(...)`.

- [x] **Step 1: Write the failing test**
- [x] **Step 2: Run test to verify it fails**
- [x] **Step 3: Implement Theme and Seek dialogs in SettingsScreen**
- [x] **Step 4: Run tests and verify they pass**
- [x] **Step 5: Commit changes**
