# KTuber: 100% Client-Side Flutter YouTube Client — Architectural Design Document

> **Tên dự án**: KTuber  
> **Ngày lập**: 23/10/2026  
> **Trạng thái**: Chờ duyệt (Design Review)  
> **Nền tảng**: Flutter (Dart 3.11 / Flutter 3.41), Target Android (minSdk 24, targetSdk 35+)  

---

## 1. Mục Đích & Bối Cảnh (Intent & Why)

Sau khi dịch ngược và phân tích toàn diện mã nguồn bytecode của Pure Tuber (`v5.6.1.003`), chúng ta đã nắm giữ 100% bí quyết công nghệ trích xuất video của họ:
* Khai thác giao thức YouTube InnerTube API nội bộ.
* Nhúng trực tiếp nhân JavaScript **QuickJS C++** vào ứng dụng để giải mã chữ ký Cipher `s` và vô hiệu hóa cơ chế bóp băng thông `n-param` từ file `base.js` của YouTube.
* Tự động mux (ghép) luồng video độ nét cao và luồng âm thanh rời (kèm hỗ trợ track lồng tiếng Tiếng Việt `vi.*`).
* Đồng bộ tài khoản Google an toàn qua WebView Cookie Interception mà hoàn toàn **không cần phụ thuộc vào MicroG**.

Tuy nhiên, bản gốc Pure Tuber chứa quá nhiều rác (ad SDKs, pop-up 5 sao, mini-game H5, thông báo đẩy quảng cáo, activity rác). Dự án **KTuber** được khởi động nhằm mục tiêu:
> **Xây dựng lại từ đầu một ứng dụng YouTube client hoàn chỉnh, thuần túy và hiện đại bằng Flutter**, kế thừa toàn bộ sức mạnh công nghệ trích xuất và phát media của Pure Tuber, nhưng giữ cho mã nguồn sạch 100%, siêu nhẹ, mượt mà và hoạt động độc lập (100% Client-Side) mà không phụ thuộc vào bất kỳ server trung gian nào.

---

## 2. Mục Tiêu (Goals), Giới Hạn (Non-Goals) & Tiêu Chuẩn Loại Trừ (Anti-Goals)

### A. Goals (Mục tiêu cốt lõi giai đoạn 1)
1. **100% Client-Side Architecture**: Mọi tác vụ trích xuất stream, giải mã cipher, gọi API và phát video đều diễn ra hoàn toàn trên thiết bị của người dùng, không cần server proxy/BFF.
2. **InnerTube Client bằng Dart**:
   * Gọi trực tiếp các endpoint `/youtubei/v1/browse`, `/youtubei/v1/player`, `/youtubei/v1/search`, `/youtubei/v1/next`.
   * Hỗ trợ luân chuyển Client Context Spoofing (Android, TV, iOS, Mobile Web) để nhận luồng stream tốt nhất và tránh bot-check.
3. **Nhân giải mã Cipher cục bộ (QuickJS Dart Engine)**:
   * Nhúng QuickJS C++ qua FFI (`flutter_qjs`).
   * Tải và cache file `base.js` của YouTube theo cơ chế thông minh.
   * Thực thi script giải mã chữ ký `s` (Signature) và tính toán tham số chống bóp băng thông `n-param` trả về URL video đầy đủ băng thông gốc.
4. **Player Engine phần cứng (`media_kit`)**:
   * Dựa trên nhân `libmpv` phần cứng C++, giải mã phần cứng qua Android MediaCodec.
   * Phát video độ nét cao (1080p, 1440p, 4K 60fps), mux trực tiếp adaptive video track và audio track trên RAM.
   * Ưu tiên tự động chọn luồng âm thanh lồng tiếng Tiếng Việt (`defAudTrkId: vi.*`) khi video có sẵn.
   * Hỗ trợ Picture-in-Picture (PiP) chuẩn Android và chạy dưới nền khi tắt màn hình (Foreground Service Audio).
5. **Đồng bộ tài khoản Google sạch (Pure Tuber Style)**:
   * Mở trang đăng nhập chính thức `m.youtube.com/signin` qua WebView tích hợp.
   * Tự động bắt session cookies (`SAPISID`, `__Secure-3PAPISID`, `SID`, `LOGIN_INFO`).
   * Tính toán chữ ký `SAPISIDHASH` theo thời gian thực đính kèm Header request InnerTube.
   * Hỗ trợ 100% xác thực 2FA, mã xác minh Google Authenticator, Passkeys.
   * Lưu trữ cookie an toàn bằng `flutter_secure_storage`.
   * Không yêu cầu MicroG / Vanced MicroG hay root máy.
6. **UI/UX YouTube Hiện Đại & Tinh Gọn**:
   * Persistent Root Shell với Bottom Navigation Bar (Trang chủ, Tìm kiếm, Kênh đăng ký / Thư viện).
   * Floating / Expandable Miniplayer: Trượt kéo mượt mà từ toàn màn hình xuống góc dưới bên phải, duy trì phát liên tục khi chuyển đổi giữa các tab.
   * Trang Chi tiết Video (Thông tin kênh, mô tả, nút thích/đăng ký, danh sách video liên quan, xem bình luận).
   * Tìm kiếm thông minh với gợi ý từ khóa (Autocomplete).
   * Lưu lịch sử xem cục bộ bằng SQLite (`drift`).

### B. Non-Goals (Tạm hoãn trong giai đoạn 1)
* **Tính năng tải offline (Downloader)**: Chưa tích hợp bộ tải MP4/MP3 về bộ nhớ máy (sẽ bổ sung ở giai đoạn 2 để tập trung làm thật mượt trải nghiệm xem trực tuyến).
* **Tab Shorts chuyên biệt**: Chưa xây dựng pager cuộn dọc 9:16 Shorts chuyên dụng trong v1 (Shorts vẫn hiển thị và xem được như video bình thường).
* **Đăng bình luận / Like tương tác**: Trong giai đoạn 1 chỉ hỗ trợ đọc bình luận và xem trạng thái like, chưa hỗ trợ post comment hoặc thao tác gửi tương tác lên tài khoản YouTube.

### C. Anti-Goals (Tuyệt đối không có)
* Không tích hợp bất kỳ Ad SDK nào (Google AdMob, Pangle, InMobi, AppLovin, Vungle...).
* Không có mã theo dõi gián điệp, analytics rác, hoặc thu thập dữ liệu người dùng.
* Không có game mini H5, notification quảng cáo, pop-up xin đánh giá 5 sao ("Rate Us").
* Không bắt buộc đăng nhập tài khoản; ở chế độ khách (Guest Mode) mọi tính năng xem video và tìm kiếm vẫn hoạt động trơn tru 100%.

---

## 3. Các Ràng Buộc Kỹ Thuật (Constraints)

1. **Môi trường phát triển**:
   * Flutter SDK: `3.41.9` / Dart SDK: `3.11.5`.
   * Hệ điều hành mục tiêu: Android (minSdkVersion: `24` - Android 7.0+, targetSdkVersion: `35` - Android 15).
   * ABI hỗ trợ: `arm64-v8a`, `armeabi-v7a`, `x86_64` (đáp ứng cả điện thoại thật và Android Emulator).
2. **Yêu cầu Native FFI**:
   * QuickJS C++ wrapper (`flutter_qjs`) phải liên kết FFI tĩnh/động không lỗi build trên NDK.
   * `media_kit_libs_android_video` nhúng `libmpv` prebuilt binaries.
3. **Chính sách cấp quyền Android (Permissions)**:
   * `INTERNET`, `ACCESS_NETWORK_STATE`: Kết nối mạng.
   * `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`: Duy trì âm thanh khi tắt màn hình.
   * `WAKE_LOCK`: Giữ CPU tỉnh khi phát nhạc dưới nền.

---

## 4. Các Phương Án Kiến Trúc Đã Cân Nhắc (Approaches)

### Phương án 1: Pure Tuber Native (QuickJS FFI Core + Feature-First + Riverpod) — [ĐƯỢC CHỌN]
* **Mô tả**: Tái hiện chính xác mô hình đã được Pure Tuber chứng minh hiệu quả qua hàng triệu người dùng. Toàn bộ logic giải mã signature `s` và tham số `n` được nạp trực tiếp file `base.js` của YouTube và thực thi trên nhân QuickJS C++ qua Dart FFI.
* **Ưu điểm**:
  * Tỷ lệ tương thích tuyệt đối: Khi YouTube cập nhật biến đổi hàm cipher, nhân QuickJS vẫn thực thi chính xác như trình duyệt thật, không bị văng stream.
  * Kiến trúc phân tầng rõ ràng (Feature-First kết hợp Riverpod), dễ mở rộng thêm tính năng sau này.
* **Nhược điểm**: Chi phí FFI nhỏ (~100ms) khi nạp giải mã lần đầu cho một phiên video.

### Phương án 2: Hybrid Dual-Engine (Dart Parser + QuickJS Fallback) — [LOẠI]
* **Mô tả**: Dùng bộ phân tích Dart thuần (regex/AST) giải mã nhanh cho video thông thường, chỉ fallback sang QuickJS khi gặp cipher mới.
* **Lý do loại**: Tăng độ phức tạp ở tầng Extractor lên gấp đôi, phải bảo trì 2 bộ giải mã song song trong khi lợi ích chênh lệch thời gian mở video (<50ms) là không đáng kể đối với trải nghiệm người dùng thực tế.

---

## 5. Thiết Kế Kiến Trúc Chi Tiết (Detailed Architecture)

### A. Sơ đồ khối tổng thể của KTuber

```
┌────────────────────────────────────────────────────────────────────────┐
│                        FLUTTER PRESENTATION LAYER                      │
│                                                                        │
│  ┌──────────────────────────────────────────────────────────────────┐  │
│  │                    Root Shell & Miniplayer Widget                │  │
│  │  (Draggable/Sliding Panel, Smooth Collapse, Floating Controller) │  │
│  └──────────────────────────────────────────────────────────────────┘  │
│                                                                        │
│  ┌────────────────────────┬───────────────────┬─────────────────────┐  │
│  │       Home Feed        │      Search       │  Library / Account  │  │
│  │ (Infinite recommendations) (Live Autocomplete)│ (Subscriptions/Hist)│  │
│  └────────────────────────┴───────────────────┴─────────────────────┘  │
│                                   ▲                                    │
│                                   │ (Riverpod State Notifiers)         │
├───────────────────────────────────┼────────────────────────────────────┤
│                       DOMAIN & APPLICATION LAYER                       │
│                                                                        │
│  - PlaybackNotifier (Media Control, Quality, Track Selection)          │
│  - FeedNotifier (Home Items, Pagination, Refresh)                      │
│  - SearchNotifier (Debounce Queries, Filter Categories)                │
│  - AuthNotifier (Google Session, Cookie Store, Profile Info)           │
│                                   ▲                                    │
├───────────────────────────────────┼────────────────────────────────────┤
│                    CORE DATA & INFRASTRUCTURE LAYER                    │
│                                                                        │
│  ┌───────────────────────────────┐   ┌──────────────────────────────┐  │
│  │       InnertubeClient         │   │         CipherEngine         │  │
│  │  - Context Spoofing (Android/ │   │  - base.js Cache Manager     │  │
│  │    TV/iOS/Web)                │   │  - QuickJS FFI Runtime       │  │
│  │  - SAPISIDHASH Header Builder │   │  - Signature `s` Decryptor   │  │
│  │  - Browse/Player/Search API   │   │  - n-param De-throttler      │  │
│  └───────────────┬───────────────┘   └──────────────┬───────────────┘  │
│                  │                                  │                  │
│                  └────────────────┬─────────────────┘                  │
│                                   ▼                                    │
│  ┌──────────────────────────────────────────────────────────────────┐  │
│  │                     KTuberPlayerService                          │  │
│  │  - media_kit (libmpv Hardware Decoders: MediaCodec)              │  │
│  │  - Dual-Stream Adaptive Muxing (Video 1080p+ & Opus Audio)       │  │
│  │  - Multi-Audio Track Selector (Priority: vi.*)                   │  │
│  │  - Android Foreground Service & Audio Notification               │  │
│  │  - System Picture-in-Picture (PiP) Bridge                        │  │
│  └──────────────────────────────────────────────────────────────────┘  │
│                                                                        │
│  ┌───────────────────────────────┐   ┌──────────────────────────────┐  │
│  │      Local Database           │   │      AuthSecureStorage       │  │
│  │  - drift (SQLite)             │   │  - flutter_secure_storage    │  │
│  │  - Watch History & Bookmarks  │   │  - Encrypted Session Cookies │  │
│  └───────────────────────────────┘   └──────────────────────────────┘  │
└────────────────────────────────────────────────────────────────────────┘
```

---

### B. Cấu trúc thư mục dự án (`ktuber/lib/`)

```
lib/
├── core/
│   ├── cipher/
│   │   ├── cipher_engine.dart         # Wrapper điều phối giải mã cipher
│   │   ├── quickjs_runtime.dart       # Quản lý QuickJS FFI context & eval
│   │   └── base_js_cache.dart         # Download, cache & validate player base.js
│   ├── innertube/
│   │   ├── innertube_client.dart      # HTTP Client gọi trực tiếp YouTube API
│   │   ├── innertube_context.dart     # Spoofing client headers & payload
│   │   ├── endpoints/
│   │   │   ├── player_endpoint.dart   # /youtubei/v1/player trích xuất adaptive streams
│   │   │   ├── browse_endpoint.dart   # /youtubei/v1/browse lấy Home & Subscriptions
│   │   │   ├── search_endpoint.dart   # /youtubei/v1/search tìm kiếm video/kênh
│   │   │   └── next_endpoint.dart     # /youtubei/v1/next lấy Related videos & Comments
│   │   └── models/                    # VideoItem, StreamManifest, AudioTrack, Channel...
│   ├── player/
│   │   ├── ktuber_player.dart         # Wrapper bao quanh media_kit Player
│   │   ├── audio_track_resolver.dart  # Lọc và ưu tiên luồng tiếng Việt (vi.*)
│   │   └── background_service.dart    # Android Foreground Service & MediaSession
│   ├── storage/
│   │   ├── app_database.dart          # Drift SQLite database (Lịch sử, Đã thích)
│   │   └── secure_auth_store.dart     # Lưu encrypted cookies Google
│   └── theme/
│       ├── app_colors.dart            # Theme Dark tối giản phong cách YouTube
│       └── app_typography.dart
│
├── features/
│   ├── auth/
│   │   ├── presentation/
│   │   │   └── google_login_webview.dart  # WebView bắt cookie m.youtube.com/signin
│   │   └── providers/
│   │       └── auth_provider.dart         # State quản lý đăng nhập & profile
│   ├── feed/
│   │   ├── presentation/
│   │   │   ├── feed_screen.dart           # Giao diện Trang chủ (Home Feed)
│   │   │   └── widgets/video_card.dart    # Card video (Thumbnail, Thời lượng, Kênh)
│   │   └── providers/
│   │       └── feed_provider.dart
│   ├── search/
│   │   ├── presentation/
│   │   │   ├── search_screen.dart         # Màn hình tìm kiếm
│   │   │   └── widgets/suggestion_tile.dart
│   │   └── providers/
│   │       └── search_provider.dart
│   ├── player/
│   │   ├── presentation/
│   │   │   ├── persistent_shell.dart      # Root Shell chứa Miniplayer
│   │   │   ├── miniplayer_view.dart       # Thanh miniplayer thu nhỏ góc dưới
│   │   │   ├── video_player_view.dart     # Màn hình phát video chi tiết
│   │   │   └── widgets/
│   │   │       ├── player_controls.dart   # Play/Pause, Seek, Quality, Audio track
│   │   │       ├── video_metadata.dart    # Tiêu đề, Kênh, Nút Subscribe/Like
│   │   │       ├── related_videos.dart    # Danh sách phát tiếp theo
│   │   │       └── comments_sheet.dart    # BottomSheet hiển thị bình luận
│   │   └── providers/
│   │       └── player_provider.dart
│   └── library/
│       ├── presentation/
│       │   └── library_screen.dart        # Tab Kênh đăng ký, Lịch sử, Đã thích
│       └── providers/
│           └── library_provider.dart
│
└── main.dart                              # Khởi tạo Riverpod, media_kit, database
```

---

### C. Quy trình Giải mã Cipher (Signature & n-param) trên QuickJS
1. **Fetch `player_ias.vflset/.../base.js`**:
   * Khi ứng dụng khởi động hoặc gặp phiên bản mới, `base_js_cache` tải file `base.js` từ YouTube và lưu cục bộ trên bộ nhớ máy (TTL 24h).
2. **Khởi tạo QuickJS Engine**:
   * `QuickJsRuntime` tạo context sandbox FFI. Nạp toàn bộ script `base.js` vào context.
3. **Trích xuất quy tắc biến đổi**:
   * Định vị các hàm giải mã `s` (chứa các phép toán `reverse`, `slice`, `splice`).
   * Định vị hàm biến đổi biến `n` (hàm tính toán hash làm chậm băng thông).
4. **Thực thi giải mã**:
   * Với mỗi URL trong danh sách `adaptiveFormats` có chứa chữ ký `s` hoặc tham số `n`:
   * Chạy `quickJs.eval("solveSignature('$s')")` và `quickJs.eval("solveNParam('$n')")`.
   * Gắn kết quả trả về vào URL gốc, thu được URL `googlevideo.com` sạch mở khóa 100% băng thông tải.

---

### D. Quy trình Đăng nhập & Đồng bộ Google (WebView Cookie Capture)
1. Người dùng bấm **"Đăng nhập tài khoản Google"** trong tab Cá nhân.
2. Ứng dụng mở `GoogleLoginWebView` điều hướng đến URL chính thức:  
   `https://m.youtube.com/signin`.
3. Người dùng nhập tài khoản, mật khẩu, xác thực 2 bước 2FA hoặc Passkey hoàn toàn an toàn trên máy chủ Google.
4. Khi WebView chuyển hướng về `m.youtube.com`:
   * `CookieManager` tự động trích xuất các cookie mang tên: `SAPISID`, `__Secure-3PAPISID`, `SID`, `SSID`, `LOGIN_INFO`.
   * Kiểm tra nếu có `SAPISID`: Lưu trữ toàn bộ cookie vào `flutter_secure_storage`.
   * Đóng WebView, cập nhật trạng thái `AuthNotifier` sang `LoggedIn`.
5. Tạo chữ ký **`SAPISIDHASH`**:
   * Mỗi khi gửi request đến InnerTube (`FEsubscriptions`, `FElibrary`...):
   * `timestamp = System.currentTimeMillis() / 1000`.
   * `hash = sha1("$timestamp $sapisid https://m.youtube.com")`.
   * Header: `Authorization: SAPISIDHASH ${timestamp}_${hash}` kèm toàn bộ Cookie chuỗi.
   * YouTube lập tức nhận diện đây là người dùng hợp lệ và trả về 100% dữ liệu cá nhân hóa!

---

### E. Quy trình Phát Video & Quản lý Miniplayer
1. **Persistent Root Shell**:
   * Giao diện chính được bao bọc bởi `PersistentShell`.
   * Bên dưới là `BottomNavigationBar` (Home, Search, Library) và IndexedStack để giữ nguyên vị trí cuộn trang.
   * Bên trên là một `DraggableScrollableSheet` hoặc `Miniplayer` widget có 2 trạng thái:
     * **Collapsed (Cao 64dp)**: Nằm ngay trên BottomBar, hiển thị thumbnail, tên video, nút Play/Pause và nút Đóng.
     * **Expanded (Toàn màn hình)**: Hiển thị Video Player, bảng điều khiển, thông tin chi tiết và danh sách liên quan.
2. **Audio Track Selector (Lồng tiếng Tiếng Việt)**:
   * Khi `InnertubeClient` phân tích `adaptiveFormats`, app duyệt qua danh sách `audioTracks`.
   * Nếu có track mang mã ngôn ngữ `vi` (hoặc `defAudTrkId: vi.*`), app tự động chọn track này nạp vào `media_kit` thay vì track mặc định tiếng Anh.
3. **Background Play & PiP**:
   * Khi người dùng nhấn nút Home hoặc chuyển sang ứng dụng khác:
     * Nếu video đang chạy: `media_kit` tự động kích hoạt `enterPictureInPictureMode()` của Android nếu được bật.
     * Nếu màn hình tắt: Foreground Service giữ `WAKE_LOCK` và duy trì luồng âm thanh liên tục, cập nhật tiến trình trên thanh thông báo hệ thống.

---

## 6. Phân Chia Giai Đoạn Triển Khai (Milestones)

* **Giai đoạn 1: Core Engine & Extractor (Nền móng)**
  * Khởi tạo dự án Flutter `ktuber`.
  * Cài đặt & cấu hình `flutter_qjs` FFI, kiểm thử giải mã chữ ký `s` và `n-param` trên QuickJS.
  * Xây dựng `InnertubeClient` gọi các API YouTube cơ bản.
* **Giai đoạn 2: Streaming Player & Muxing (`media_kit`)**
  * Tích hợp `media_kit` với Android hardware decoding.
  * Kiểm thử phát video dual-stream (ghép video 1080p + audio Opus), chọn track tiếng Việt.
  * Tích hợp Background Playback Service và PiP.
* **Giai đoạn 3: UI Shell, Miniplayer & Navigation**
  * Xây dựng `PersistentShell` và `Miniplayer` trượt mượt mà.
  * Xây dựng Trang chủ (Home Feed) và Màn hình Tìm kiếm kèm gợi ý từ khóa.
  * Trang chi tiết video (Player surface, thông tin, related videos, bình luận).
* **Giai đoạn 4: Google Auth Sync & Thư viện Cục bộ**
  * Tích hợp `GoogleLoginWebView` bắt cookie và sinh `SAPISIDHASH`.
  * Hiển thị danh sách Kênh đăng ký và Lịch sử xem đồng bộ từ Google.
  * Lưu trữ dữ liệu xem offline bằng SQLite (`drift`).
* **Giai đoạn 5: Tối ưu & Đóng gói APK Release**
  * Profiling RAM/CPU, tinh chỉnh mượt 60-120 FPS.
  * Đóng gói APK Release nhẹ (~18–25 MB).

---

## 7. Phần Dành Cho Kỹ Sư Triển Khai (Left to the Builder)
* Lựa chọn giữa `DraggableScrollableSheet` gốc của Flutter hay package `miniplayer` tối ưu sẵn cho cử chỉ vuốt mượt mà.
* Tinh chỉnh cấu hình cache file `base.js` (ví dụ tự động refresh nếu nhận HTTP 403 Forbidden).
* Bảng mã màu cụ thể cho Dark Theme (gợi ý: nền `#0F0F0F`, card `#212121`, accent `#FF0000` YouTube Red).
