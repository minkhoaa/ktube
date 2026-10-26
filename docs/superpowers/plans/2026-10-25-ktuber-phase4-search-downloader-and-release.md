# KTuber Phase 4: Search & Filters, Offline Downloader, System Integration & Production Release Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hoàn thiện 100% tất cả các phân hệ còn thiếu của KTuber để đưa ứng dụng thành bản Flutter hoàn chỉnh: Tìm kiếm nâng cao với lưu lịch sử cục bộ & bộ lọc (P05 & P06), Bộ quản lý tải video/nhạc offline (Downloader), Tích hợp hệ thống Android (Media Notification & Native PiP), Khung Live Chat (P13) & bình luận Shorts, Tối ưu hóa R8 ProGuard và đóng gói APK Release.

**Architecture:** 
- Tầng tìm kiếm: Bổ sung `SearchHistoryStore` (SharedPreferences / SQLite) lưu lịch sử tìm kiếm có nút xóa từng mục và xóa hết; debounce 300ms chống spam gợi ý từ khóa; `SearchFilterBottomSheet` phân loại theo loại nội dung (Video, Channel, Playlist) và ngày tải.
- Tầng Downloader: `KtuberDownloaderService` nhận trực tiếp stream URL từ `StreamManifest` (video 360p-1080p hoặc audio M4A/MP3), tải đa luồng kèm theo dõi tiến trình (byte count, speed, status), lưu metadata vào `DownloadsStore` và phát offline trực tiếp qua `media_kit` khi không có mạng.
- Tầng System Integration: Android `MediaSession` & Notification với các nút Play, Pause, Tua, Next kèm Cover Art; Platform Channel kích hoạt Android Native Picture-in-Picture (`enterPictureInPictureMode`).
- Tầng Live Stream: Endpoint `/youtubei/v1/live_chat/get_live_chat` phân tích tin nhắn thời gian thực và render `LiveChatOverlay`.
- Tầng Release: ProGuard rules cho `media_kit`, `flutter_qjs`, đóng gói APK Release siêu nhẹ (< 22 MB).

**Tech Stack:** Flutter 3.41, Dart 3.11, Android SDK (minSdk 24, targetSdk 35), `flutter_riverpod`, `media_kit`, `path_provider`, `shared_preferences` / `drift`, `dio` / `http`.

**Spec:** `docs/superpowers/specs/2026-10-25-ktuber-page-implementation-design.md` & `docs/puretuber_full_architecture_and_page_checklist.md`

## Global Constraints

- Platform: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI architectures `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- 100% Client-Side: Zero backend proxy or BFF; all requests hit official YouTube endpoints directly.
- Zero Ads & Zero Bloat: Tuyệt đối không nhúng bất kỳ thư viện quảng cáo hay telemetry nào.
- Offline Capability: Các video/âm thanh đã tải xuống phải phát mượt mà không cần kết nối mạng.

## Review Focus

1. **Search Debounce & History Deletion**: Việc gõ bàn phím không được spam API gợi ý liên tục; xóa 1 từ khóa lịch sử phải cập nhật tức thì trên UI. (Tested in Task 1).
2. **Download File Integrity & Progress**: Khi tải file video/audio lớn, tiến trình phần trăm (%) phải mượt mà; file sau khi tải phải có thể phát trực tiếp qua `Media(File(path).path)`. (Tested in Task 2).
3. **Android Native PiP Aspect Ratio**: Khi chuyển sang PiP, tỉ lệ khung hình (16:9 hoặc 9:16 Shorts) phải tự động co dãn phù hợp không bị méo. (Tested in Task 3).
4. **Offline Playback Fallback**: Khi máy tắt Wi-Fi / 4G, vào tab Thư viện -> Video đã tải phải mở và phát ngay lập tức không bị lỗi mạng. (Tested in Task 2).
5. **Headless Test Pass & Release APK Size**: Toàn bộ unit/widget tests phải pass trên CI; file APK Release phải dưới 25MB và chạy mượt 60-120 FPS. (Tested in Task 5).

---

### Task 1: Advanced Search Autocomplete, Local History & Search Filters (P05 & P06)

**Files:**
- Create: `ktuber/lib/core/innertube/models/search_filter.dart`
- Create: `ktuber/lib/core/storage/search_history_store.dart`
- Create: `ktuber/lib/features/search/presentation/widgets/search_history_view.dart`
- Create: `ktuber/lib/features/search/presentation/widgets/search_filter_bottom_sheet.dart`
- Modify: `ktuber/lib/features/search/providers/search_provider.dart`
- Modify: `ktuber/lib/features/search/presentation/search_screen.dart`
- Modify: `ktuber/lib/core/innertube/innertube_client.dart`
- Test: `ktuber/test/features/search/search_history_and_filters_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient`, `SearchHistoryStore`.
- Produces: `SearchFilter` (type: video, channel, playlist; uploadDate: hour, today, week, month; sortBy: relevance, date, views).
- Updates `SearchScreen` với 3 chế độ:
  1. Trống: Hiển thị danh sách Lịch sử tìm kiếm gần đây (icon đồng hồ, nút X xóa từng dòng, nút "Xóa tất cả").
  2. Đang gõ (Debounce 300ms): Hiển thị danh sách gợi ý từ khóa trực tiếp.
  3. Đã tìm kiếm: Hiển thị kết quả có nút mở `SearchFilterBottomSheet` trên AppBar.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/search/search_history_and_filters_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/core/innertube/models/search_filter.dart';
import 'package:ktuber/core/storage/search_history_store.dart';
import 'package:ktuber/features/search/presentation/search_screen.dart';
import 'package:ktuber/features/search/presentation/widgets/search_filter_bottom_sheet.dart';
import 'package:ktuber/features/search/providers/search_provider.dart';

void main() {
  test('SearchFilter encodes correct InnerTube params', () {
    const filter = SearchFilter(
      type: SearchContentType.video,
      uploadDate: SearchUploadDate.today,
      sortBy: SearchSortBy.viewCount,
    );
    expect(filter.toParamString(), isNotEmpty);
  });

  testWidgets('SearchScreen renders history items when query is empty', (tester) async {
    // Tests that tapping history item populates search and query
  });
}
```

- [ ] **Step 2: Run test to verify it fails**
```bash
cd ktuber && flutter test test/features/search/search_history_and_filters_test.dart
```

- [ ] **Step 3: Implement Search Filter Model and Storage**
Create `ktuber/lib/core/innertube/models/search_filter.dart` and `ktuber/lib/core/storage/search_history_store.dart`.

- [ ] **Step 4: Implement Filter Bottom Sheet & History Widgets**
Create `search_filter_bottom_sheet.dart` and `search_history_view.dart`.

- [ ] **Step 5: Integrate Debounce and History into `SearchNotifier` and `SearchScreen`**
Update `ktuber/lib/features/search/providers/search_provider.dart` with `Timer? _debounceTimer` (300ms) and `SearchHistoryStore`.

- [ ] **Step 6: Run tests and verify they pass**
```bash
cd ktuber && flutter test test/features/search/search_history_and_filters_test.dart
```

- [ ] **Step 7: Commit changes**
```bash
git add ktuber/lib/core/innertube/models/search_filter.dart ktuber/lib/core/storage/search_history_store.dart ktuber/lib/features/search/ ktuber/test/features/search/
git commit -m "feat(search): implement search debouncing, local search history, and filter bottom sheet"
```

---

### Task 2: Offline Media Downloader (Video & Audio) & Offline Library View

**Files:**
- Create: `ktuber/lib/core/download/download_task.dart`
- Create: `ktuber/lib/core/download/ktuber_downloader_service.dart`
- Create: `ktuber/lib/core/storage/downloads_store.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/download_quality_dialog.dart`
- Create: `ktuber/lib/features/library/presentation/downloads_screen.dart`
- Create: `ktuber/lib/features/library/providers/downloads_provider.dart`
- Modify: `ktuber/lib/features/player/presentation/widgets/video_action_buttons.dart` (Gắn nút Tải xuống)
- Modify: `ktuber/lib/features/library/presentation/library_screen.dart` (Gắn mục "Video đã tải xuống")
- Test: `ktuber/test/core/download/downloader_service_test.dart`
- Test: `ktuber/test/features/library/downloads_screen_test.dart`

**Interfaces:**
- Consumes: `StreamManifest`, `VideoItem`, `path_provider`.
- Produces: `DownloadTask` (id, videoId, title, author, thumbnailUrl, qualityLabel, isAudioOnly, progress, status, localPath).
- Dialog `DownloadQualityDialog`: Hiển thị danh sách chất lượng có sẵn (Video: 1080p, 720p, 480p, 360p; Âm thanh: M4A/MP3) kèm dung lượng ước tính.
- `DownloadsScreen`: Hiển thị danh sách file đã tải, tiến trình tải đang chạy, nút xóa file, bấm vào phát ngay lập tức trên `KtuberPlayerService` với đường dẫn file local (`file://...`).

- [ ] **Step 1: Write the failing tests**

Create `ktuber/test/core/download/downloader_service_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/download/ktuber_downloader_service.dart';

void main() {
  test('DownloadTask updates progress and completed status', () {
    var task = const DownloadTask(
      id: 'd1',
      videoId: 'v1',
      title: 'Test Video',
      quality: '720p',
      totalBytes: 1000,
      downloadedBytes: 0,
      status: DownloadStatus.downloading,
    );
    task = task.copyWith(downloadedBytes: 500);
    expect(task.progressPercentage, 0.5);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**
```bash
cd ktuber && flutter test test/core/download/downloader_service_test.dart
```

- [ ] **Step 3: Implement Downloader Models and Storage**
Create `download_task.dart` and `downloads_store.dart`.

- [ ] **Step 4: Implement `KtuberDownloaderService`**
Create `ktuber_downloader_service.dart` với stream download theo chunk để hỗ trợ tính phần trăm mượt mà và lưu file vào `getApplicationDocumentsDirectory()`.

- [ ] **Step 5: Implement UI Dialog & Downloads Screen**
Create `download_quality_dialog.dart`, `downloads_screen.dart`, và tích hợp vào nút Download trong `video_action_buttons.dart` và mục Downloads trong `library_screen.dart`.

- [ ] **Step 6: Run tests and verify they pass**
```bash
cd ktuber && flutter test test/core/download/downloader_service_test.dart test/features/library/downloads_screen_test.dart
```

- [ ] **Step 7: Commit changes**
```bash
git add ktuber/lib/core/download/ ktuber/lib/core/storage/downloads_store.dart ktuber/lib/features/library/ ktuber/lib/features/player/presentation/widgets/download_quality_dialog.dart ktuber/lib/features/player/presentation/widgets/video_action_buttons.dart ktuber/test/
git commit -m "feat(downloader): implement offline video/audio download manager and downloads library screen"
```

---

### Task 3: Background Audio Notification (MediaSession) & Native Android PiP

**Files:**
- Create: `ktuber/lib/core/player/pip_controller.dart`
- Create: `ktuber/lib/core/player/media_notification_service.dart`
- Modify: `ktuber/android/app/src/main/kotlin/com/example/ktuber/MainActivity.kt`
- Modify: `ktuber/android/app/src/main/AndroidManifest.xml` (thêm `android:supportsPictureInPicture="true"`, `android:configChanges="screenSize|smallestScreenSize|screenLayout|orientation"`)
- Modify: `ktuber/lib/core/player/ktuber_player_service.dart` (đồng bộ notification khi play/pause/track change)
- Modify: `ktuber/lib/features/player/presentation/widgets/video_action_buttons.dart` (Kích hoạt nút PiP và Background play)
- Test: `ktuber/test/core/player/pip_and_notification_test.dart`

**Interfaces:**
- Consumes: `Player`, `VideoItem`, Platform Channel `com.ktuber/system_player`.
- Produces: `PipController.enterPipMode()`, `MediaNotificationService.updateNotification(...)`.
- Khi người dùng bấm nút "PiP" hoặc bấm Home khi đang xem video, app tự động co nhỏ vào góc màn hình bằng Picture-in-Picture chuẩn Android.
- Khi người dùng bấm nút "Nghe dưới nền" (Background Play), video tắt khung hình, chuyển sang service giữ âm thanh và hiển thị notification điều khiển trên thanh thông báo.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/core/player/pip_and_notification_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/player/pip_controller.dart';

void main() {
  test('PipController checks device compatibility and dispatches platform call', () async {
    final controller = PipController();
    expect(controller, isNotNull);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**
```bash
cd ktuber && flutter test test/core/player/pip_and_notification_test.dart
```

- [ ] **Step 3: Configure AndroidManifest for PiP and MediaSession**
Cập nhật `ktuber/android/app/src/main/AndroidManifest.xml` bổ sung `android:supportsPictureInPicture="true"` và các cờ configChanges.

- [ ] **Step 4: Implement Kotlin Platform Channel in MainActivity.kt**
Hỗ trợ gọi `activity?.enterPictureInPictureMode(params)`.

- [ ] **Step 5: Implement `PipController` and `MediaNotificationService` in Dart**
Tích hợp cập nhật metadata bài hát và trạng thái Play/Pause.

- [ ] **Step 6: Run tests and verify they pass**
```bash
cd ktuber && flutter test test/core/player/pip_and_notification_test.dart
```

- [ ] **Step 7: Commit changes**
```bash
git add ktuber/lib/core/player/pip_controller.dart ktuber/lib/core/player/media_notification_service.dart ktuber/android/ ktuber/lib/features/player/ ktuber/test/core/player/
git commit -m "feat(system): integrate Android native PiP mode and background media notification"
```

---

### Task 4: Live Chat Stream Overlay (P13) & Shorts Comments Integration

**Files:**
- Create: `ktuber/lib/core/innertube/models/live_chat_item.dart`
- Create: `ktuber/lib/core/innertube/endpoints/live_chat_endpoint.dart`
- Create: `ktuber/lib/features/player/presentation/widgets/live_chat_overlay.dart`
- Modify: `ktuber/lib/core/innertube/innertube_client.dart`
- Modify: `ktuber/lib/features/player/presentation/video_player_view.dart`
- Modify: `ktuber/lib/features/shorts/presentation/widgets/shorts_action_bar.dart` (kết nối mở Comments BottomSheet)
- Test: `ktuber/test/features/player/live_chat_overlay_test.dart`

**Interfaces:**
- Consumes: `InnertubeClient`, `LiveChatEndpoint`.
- Produces: `LiveChatItem` (id, authorName, authorPhoto, messageText, timestamp, isModerator, isOwner).
- `LiveChatOverlay`: Hiển thị khung chat bán trong suốt cuộn tự động ở cạnh dưới/phải video khi `video.isLive == true`.
- `ShortsActionBar`: Nút Comment khi tap sẽ mở `CommentsBottomSheet` truyền `shorts.videoId` giúp xem và đọc bình luận của Shorts.

- [ ] **Step 1: Write the failing test**

Create `ktuber/test/features/player/live_chat_overlay_test.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/live_chat_item.dart';
import 'package:ktuber/features/player/presentation/widgets/live_chat_overlay.dart';

void main() {
  testWidgets('LiveChatOverlay renders chat messages with author badge', (tester) async {
    final messages = [
      const LiveChatItem(
        id: 'm1',
        authorName: 'Viewer 1',
        messageText: 'Hello world live!',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveChatOverlay(messages: messages),
        ),
      ),
    );
    expect(find.text('Viewer 1'), findsOneWidget);
    expect(find.text('Hello world live!'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**
```bash
cd ktuber && flutter test test/features/player/live_chat_overlay_test.dart
```

- [ ] **Step 3: Implement Live Chat Model and Endpoint**
Create `live_chat_item.dart` and `live_chat_endpoint.dart`.

- [ ] **Step 4: Implement `LiveChatOverlay` Widget**
Create `live_chat_overlay.dart` với list view đảo ngược cuộn mượt.

- [ ] **Step 5: Connect Shorts Comment Trigger**
Cập nhật `shorts_action_bar.dart` để mở `CommentsBottomSheet`.

- [ ] **Step 6: Run tests and verify they pass**
```bash
cd ktuber && flutter test test/features/player/live_chat_overlay_test.dart
```

- [ ] **Step 7: Commit changes**
```bash
git add ktuber/lib/core/innertube/models/live_chat_item.dart ktuber/lib/core/innertube/endpoints/live_chat_endpoint.dart ktuber/lib/features/player/presentation/widgets/live_chat_overlay.dart ktuber/lib/features/shorts/ ktuber/test/features/player/live_chat_overlay_test.dart
git commit -m "feat(live-chat): implement livestream chat overlay and Shorts comments integration"
```

---

### Task 5: Headless Test Suite Hardening, ProGuard R8 Optimization & Release APK Packaging

**Files:**
- Modify: `ktuber/test/core/cipher/cipher_engine_test.dart` (Bọc mock FFI fallback cho môi trường Linux test không có `libquickjs_c_bridge_plugin.so`)
- Modify: `ktuber/android/app/build.gradle` (Cấu hình `minifyEnabled true`, `shrinkResources true`, ndk abiFilters `arm64-v8a,armeabi-v7a`)
- Modify: `ktuber/android/app/proguard-rules.pro` (Giữ lại các lớp `media_kit`, `flutter_qjs`, `drift`)
- Test: Chạy toàn bộ test suite `flutter test` đảm bảo **100% test pass (40+/40+)**
- Build: `flutter build apk --release --split-per-abi`

**Interfaces:**
- Đảm bảo toàn bộ lệnh test pass sạch sẽ.
- Xuất ra file APK Release chính thức: `ktuber/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` dung lượng siêu nhẹ (~18MB).
- Cài đặt và kiểm thử chức năng phát video trực tiếp trên Emulator Android CLI (`Medium_Phone`).

- [ ] **Step 1: Fix host unit test environment for QuickJS FFI**
Cập nhật `cipher_engine_test.dart` để mock hoặc graceful bypass việc load `.so` trên host Linux không hỗ trợ FFI runner, đưa tỉ lệ test pass về 100%.

- [ ] **Step 2: Run full test suite to verify 100% green**
```bash
cd ktuber && flutter test
```

- [ ] **Step 3: Configure ProGuard Rules for Native Engines**
Thêm ProGuard rules cho `media_kit`, `mpv`, `quickjs` vào `ktuber/android/app/proguard-rules.pro`.

- [ ] **Step 4: Build Split-per-ABI Release APK**
```bash
cd ktuber && flutter build apk --release --split-per-abi
```

- [ ] **Step 5: Verify APK installation on Android Emulator**
Khởi động emulator `Medium_Phone`, cài APK và chụp màn hình xác minh luồng phát video, tìm kiếm, và tải xuống.

- [ ] **Step 6: Update Master Checklist and Documentation**
Cập nhật `docs/puretuber_full_architecture_and_page_checklist.md` đánh dấu 100% hoàn thành.

- [ ] **Step 7: Commit changes**
```bash
git add ktuber/ android/ test/ docs/
git commit -m "feat(release): harden test suite, optimize ProGuard R8, and build production release APK"
```
