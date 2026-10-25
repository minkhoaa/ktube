# Thiết Kế Chi Tiết Triển Khai Toàn Diện Các Trang KTuber (Flutter Client-Side)

> **Tài liệu**: Technical Design Document  
> **Ngày lập**: 25/10/2026  
> **Trạng thái**: Chờ duyệt (Awaiting Approval)  
> **Nền tảng**: Flutter (Dart 3.11 / Flutter 3.41), Target Android minSdk 24 (API 24 - Android 7.0+), targetSdk 35 (Android 15)  
> **Căn cứ đối chiếu**: `docs/puretuber_full_architecture_and_page_checklist.md`  

---

## 1. Mục Đích & Bối Cảnh (Intent & Why)

Sau khi phân tích bytecode gốc của Pure Tuber (`v5.6.1.003`), chúng ta đã xây dựng thành công bộ khung MVP cơ bản của **KTuber** (Scaffold, QuickJS Cipher Engine, MediaKit Player Service, Google Auth qua WebView cookie interception).

Tuy nhiên, giao diện hiện tại của KTuber mới chỉ ở mức sơ khai (trang Home cơ bản, Player đơn giản, Search tối thiểu). Người dùng thực tế cần một trải nghiệm xem video YouTube **đầy đủ, mượt mà và không quảng cáo**, sở hữu trọn vẹn các tính năng cao cấp của Pure Tuber:
1. Trình phát video chuyên nghiệp: Đổi chất lượng linh hoạt (1080p/4K), tự động chuyển sang luồng lồng tiếng Tiếng Việt (`vi.*`), hẹn giờ tắt nhạc (Sleep Timer), phát dưới nền (Background Play) và Picture-in-Picture (PiP).
2. Tương tác cộng đồng: Đọc bình luận lồng nhau (Replies), xem danh sách video liên quan và tự động phát tiếp theo (Autoplay Next).
3. Duyệt nội dung hiện đại: Lướt video ngắn Shorts 9:16 cuộn dọc mượt mà, xem trang chi tiết Kênh (Channel) với đầy đủ các tab, nghe danh sách phát (Playlist).
4. Cá nhân hóa & Cài đặt: Quản lý lịch sử xem đầy đủ (Watch History), Kênh đăng ký (Subscriptions), Thịnh hành & BXH Âm nhạc (Trending Charts), Cài đặt giao diện & Bộ cân bằng âm thanh (Equalizer).

Tài liệu này thiết kế kiến trúc và lộ trình triển khai chi tiết cho **toàn bộ các trang và component** theo **Phương án 1 (Experience-Driven Vertical Slices)**.

---

## 2. Mục Tiêu (Goals), Giới Hạn (Non-Goals) & Tiêu Chuẩn Loại Trừ (Anti-Goals)

### A. Goals (Mục tiêu cốt lõi)
1. **Hoàn thiện Phase 1 - Trình Phát & Chi Tiết Video (P03, P04, P12)**:
   - Video Player Surface với bộ điều khiển lớp phủ đầy đủ (Seekbar buffer, Next/Prev, Fullscreen toggle ngang/dọc tự động).
   - Menu tùy chọn mở rộng `PlayerMoreOptionsSheet`: Đổi chất lượng video, chọn track âm thanh đa ngôn ngữ (ưu tiên bản lồng tiếng Việt), chỉnh tốc độ phát (0.25x - 2.0x), hẹn giờ tắt nhạc Sleep Timer đếm ngược, lặp lại video.
   - Chi tiết video: Tiêu đề, mô tả mở rộng, thông tin kênh (nút Đăng ký), hàng nút bấm hành động (Like, Dislike, Share, Save Playlist, Nghe dưới nền, PiP).
   - Danh sách video liên quan (Related Videos) và cơ chế tự động chuyển bài kế tiếp khi hết video.
   - BottomSheet bình luận (Comments): Sắp xếp (Hàng đầu / Mới nhất), phân trang vô tận, hiển thị luồng phản hồi con (Replies thread), hỗ trợ tap vào timestamp tua video.
2. **Hoàn thiện Phase 2 - Duyệt Nội Dung & Shorts (P07, P10, P11)**:
   - Màn hình Shorts 9:16: `PageView` cuộn dọc toàn màn hình, tự động lặp (loop), pre-warm nạp trước video kế tiếp, cột nút tương tác (Like, Comment, Share, Sound Disc).
   - Trang Chi tiết Kênh (Channel): Banner ảnh bìa, Avatar, Handle, nút Subscribe, các tab nội dung: Trang chủ (Home), Video (Lọc: Mới nhất, Phổ biến, Cũ nhất), Shorts grid, Playlist, Giới thiệu (About).
   - Trang Danh sách phát (Playlist Detail): Bìa playlist, nút Phát tất cả, Phát xáo trộn (Shuffle), danh sách video có số thứ tự.
3. **Hoàn thiện Phase 3 - Cá Nhân Hóa & Cài Đặt (P08, P14, P15, P17, P18)**:
   - Trang Kênh đăng ký (Subscriptions): Dải story avatar các kênh có chấm thông báo mới, feed video mới nhất từ các kênh đăng ký.
   - Quản lý Lịch sử xem (Watch History): Gom nhóm theo ngày, tìm kiếm trong lịch sử, xóa từng video, xóa toàn bộ lịch sử, tạm dừng ghi lịch sử.
   - Bảng xếp hạng & Thịnh hành (Trending & Music Charts): Danh sách Top thịnh hành và Top 100 ca khúc theo quốc gia.
   - Cài đặt (Settings): Chọn Theme (Dark/Light/System), cấu hình chất lượng video mặc định trên Wi-Fi vs 4G, ưu tiên ngôn ngữ âm thanh, xóa bộ nhớ đệm cache.
   - Bộ cân bằng âm thanh (Equalizer): EQ 5 băng tần, Presets có sẵn (Rock, Pop, Jazz, Bass...), Bass Boost, hiệu ứng 3D surround.

### B. Non-Goals (Tạm hoãn)
* **Tải video offline (Downloader module)**: Lưu file MP4/MP3 vật lý vào bộ nhớ máy (hoãn sang giai đoạn sau để tối ưu hóa 100% trải nghiệm stream trực tuyến).
* **Đăng bình luận / Thao tác ghi tương tác Google lên server**: Trong giai đoạn này tập trung đọc dữ liệu bình luận và lưu tương tác (like, subscribe) vào database cục bộ và sync trạng thái cookie an toàn.

### C. Anti-Goals (Tuyệt đối không có)
* Tuyệt đối không tích hợp Ad SDK, tracking analytics gián điệp, notification quảng cáo, pop-up xin đánh giá 5 sao hay mini-game H5.
* Không sử dụng bất kỳ backend proxy trung gian nào; 100% request gọi trực tiếp từ thiết bị đến endpoint YouTube.
* Không yêu cầu MicroG / GMS Core.

---

## 3. Các Ràng Buộc Kỹ Thuật (Constraints)

1. **Framework & Ngôn ngữ**: Flutter `3.41.9` / Dart `3.11.5`.
2. **Hệ điều hành mục tiêu**: Android minSdk 24 (Android 7.0+), targetSdk 35 (Android 15), ABI `arm64-v8a`, `armeabi-v7a`, `x86_64`.
3. **Thư viện chủ đạo**:
   - Quản lý trạng thái: `flutter_riverpod` (v2.5.1).
   - Trình phát media: `media_kit`, `media_kit_video`, `media_kit_libs_android_video`.
   - Nhân giải mã Cipher: `flutter_qjs` (QuickJS C++ qua FFI).
   - Lưu trữ cục bộ: `drift` (SQLite) và `flutter_secure_storage`.
   - Mạng & Hình ảnh: `http`, `cached_network_image`.

---

## 4. Các Phương Án Kiến Trúc Đã Cân Nhắc (Approaches)

### Phương Án 1: Chia Theo Cụm Trải Nghiệm Hoàn Chỉnh (Experience-Driven Vertical Slices) — [ĐƯỢC CHỌN]
* **Chiến lược**: Triển khai theo 3 giai đoạn độc lập:
  - Giai đoạn 1: Lõi Phát & Chi Tiết Video (`P03`, `P04`, `P12`, Related Videos).
  - Giai đoạn 2: Khám Phá Nội Dung & Shorts (`P07`, `P10`, `P11`).
  - Giai đoạn 3: Cá Nhân Hóa & Cài Đặt (`P08`, `P14`, `P15`, `P17`, `P18`).
* **Lý do chọn**: Mỗi giai đoạn đều hoàn chỉnh từ Tầng Dữ liệu (InnerTube API / Drift DB), Tầng Logic (Riverpod Notifier) đến Tầng Giao diện (Flutter Widgets). Giúp kiểm thử trực quan và xác minh tính ổn định ngay trên thiết bị sau từng chặng.

### Phương Án 2: Phân Tầng Kỹ Thuật Toàn Diện (Layer-First Architecture) — [LOẠI]
* **Mô tả**: Viết tất cả API Endpoints và Models trước, sau đó viết tất cả Notifiers, cuối cùng lắp ráp UI 19 trang cùng lúc.
* **Lý do loại**: Quá trễ trong việc kiểm chứng trải nghiệm người dùng; nếu YouTube thay đổi cấu trúc renderer thì phải quay lại sửa hàng loạt model.

### Phương Án 3: Chỉ Làm 4 Màn Hình Cốt Lõi (Core YouTube Must-Haves) — [LOẠI]
* **Mô tả**: Chỉ làm Player, Comments, Shorts, và Channel; bỏ qua toàn bộ Playlists, History chi tiết, Trending và Equalizer.
* **Lý do loại**: Người dùng yêu cầu đối chiếu và thực hiện toàn bộ danh sách trang theo Pure Tuber checklist.

---

## 5. Thiết Kế Kiến Trúc & Chi Tiết Triển Khai Từng Giai Đoạn

```
┌────────────────────────────────────────────────────────────────────────┐
│                        KTUBER APPLICATION SHELL                        │
│                                                                        │
│  ┌──────────────────────────────────────────────────────────────────┐  │
│  │                    Root Shell & Miniplayer Widget                │  │
│  │    (Trượt mượt mà Dock 64dp <---> Mở rộng Fullscreen 100%)       │  │
│  └──────────────────────────────────────────────────────────────────┘  │
│                                                                        │
│   GIAI ĐOẠN 1                  GIAI ĐOẠN 2              GIAI ĐOẠN 3    │
│  ┌───────────────────────┐   ┌────────────────────┐   ┌─────────────┐  │
│  │ P03: Video Player     │   │ P07: Shorts Pager  │   │ P08: Subs   │  │
│  │ P04: More Options     │   │ P10: Channel Page  │   │ P14: History│  │
│  │ P12: Comments/Replies │   │ P11: Playlist Page │   │ P15: Trends │  │
│  │ Related & Autoplay    │   │                    │   │ P17: Sett   │  │
│  │                       │   │                    │   │ P18: EQ     │  │
│  └───────────────────────┘   └────────────────────┘   └─────────────┘  │
│             ▲                          ▲                     ▲         │
├─────────────┼──────────────────────────┼─────────────────────┼─────────┤
│             │            RIVERPOD STATE MANAGEMENT           │         │
│  - PlayerNotifier (Controls, Stream Muxing, Audio Track, PiP, Sleep)   │
│  - CommentsNotifier (Sort, Pagination, Reply Thread Expansions)        │
│  - ShortsNotifier (Page pre-warming, Auto-loop, Interaction State)     │
│  - ChannelNotifier & PlaylistNotifier (Tabs, Multi-source Streams)     │
│  - Library & HistoryNotifier (Local SQLite Drift Sync, Date Grouping)  │
├────────────────────────────────────────────────────────────────────────┤
│                 CORE INNERTUBE & CLIENT-SIDE EXTRACTOR                 │
│  - NextEndpoint (/youtubei/v1/next: metadata, related, comments)       │
│  - BrowseEndpoint (/youtubei/v1/browse: channel, playlist, shorts)     │
│  - PlayerEndpoint (/youtubei/v1/player: adaptive stream manifests)     │
│  - QuickJS CipherEngine (Signature 's' & Throttle 'n-param' Solver)    │
│  - Drift SQLite Database (History, Liked, Playlists, Search Cache)     │
└────────────────────────────────────────────────────────────────────────┘
```

---

### PHẦN I: GIAI ĐOẠN 1 — LÕI PHÁT & CHI TIẾT VIDEO (P03, P04, P12)

#### 1. Màn hình Chi tiết Video & Trình phát (P03 - Video Detail & Player View)
* **File chính**:
  - `lib/features/player/presentation/video_player_view.dart` (Tái cấu trúc và mở rộng).
  - `lib/features/player/presentation/widgets/player_controls_overlay.dart` (Lớp phủ điều khiển).
  - `lib/features/player/presentation/widgets/video_metadata_section.dart` (Tiêu đề, mô tả, nút tương tác).
  - `lib/features/player/presentation/widgets/related_videos_list.dart` (Danh sách video liên quan).
* **Luồng xử lý (Playback Workflow)**:
  1. Khi người dùng chọn một video, `playerProvider.playVideo(item)` được gọi.
  2. Extractor gọi song song:
     - `InnertubeClient.fetchStreamManifest(videoId)` lấy video formats và audio formats.
     - `InnertubeClient.fetchWatchNext(videoId)` lấy danh sách video liên quan và thông tin mô tả chi tiết từ `/youtubei/v1/next`.
  3. `CipherEngine` thực thi trên QuickJS để giải mã URL đầy đủ băng thông.
  4. Bộ lọc audio tìm kiếm track Tiếng Việt (`vi.*`); nếu có, tự động chọn làm luồng âm thanh mặc định.
  5. Đưa 2 URL độc lập vào `KtuberPlayerService` (`media_kit`) để phát video và âm thanh đồng bộ.
* **Bộ điều khiển (Controls Overlay)**:
  - Tự động ẩn sau 3.5 giây không chạm.
  - Cử chỉ chạm 2 lần (Double Tap): Chạm bên trái tua lùi 10s, chạm bên phải tua tiến 10s (kèm animation gợn sóng và icon `+10s`/`-10s`).
  - Thanh Seekbar kéo mượt hiển thị đồng thời: Vị trí đang phát (thanh trắng), Vị trí đã nạp đệm Buffer (thanh xám mờ), và Tổng thời lượng.
  - Nút chuyển Toàn màn hình (Fullscreen toggle): Khóa màn hình ngang (`LandscapeLeft`/`LandscapeRight`) và ẩn status bar hệ thống. Khi thoát toàn màn hình, khôi phục `PortraitUp`.

#### 2. Menu Tùy Chọn Phát Nâng Cao (P04 - Player More Options Sheet)
* **File chính**:
  - `lib/features/player/presentation/widgets/player_more_options_sheet.dart`
  - `lib/features/player/presentation/widgets/quality_selector_dialog.dart`
  - `lib/features/player/presentation/widgets/audio_track_selector_dialog.dart`
  - `lib/features/player/presentation/widgets/sleep_timer_dialog.dart`
* **Các tính năng chi tiết**:
  - **Chọn độ phân giải (Quality)**: Tự động phát hiện các luồng khả dụng trong manifest: `2160p (4K)`, `1440p (2K)`, `1080p (Full HD)`, `720p (HD)`, `480p`, `360p`, `Tự động (Auto)`. Khi đổi độ phân giải, lưu vị trí timestamp hiện tại và hoán đổi luồng video trong `media_kit` mà không làm ngắt âm thanh.
  - **Chọn luồng âm thanh (Audio Track)**: Hiển thị danh sách các track tiếng kèm nhãn rõ ràng (ví dụ: `Tiếng Việt [Lồng tiếng gốc]`, `English [Original]`).
  - **Tốc độ phát (Playback Speed)**: 0.25x, 0.5x, 0.75x, Chuẩn (1.0x), 1.25x, 1.5x, 1.75x, 2.0x qua `player.setRate(speed)`.
  - **Hẹn giờ tắt (Sleep Timer)**: 10 phút, 15 phút, 30 phút, 45 phút, 60 phút, hoặc "Khi phát hết video này". Timer chạy đếm ngược ngầm, khi kích hoạt sẽ tự động dừng phát và giải phóng Foreground Service.
  - **Phát lặp lại (Loop Video)**: Toggle bật/tắt cờ `isLooping`.

#### 3. Hệ Thống Bình Luận & Phản Hồi Con (P12 - Comments & Replies Sheet)
* **File chính**:
  - `lib/core/innertube/endpoints/next_endpoint.dart` (Bổ sung parser comment continuation).
  - `lib/features/comments/models/comment_item.dart`
  - `lib/features/comments/providers/comments_provider.dart`
  - `lib/features/comments/presentation/comments_bottom_sheet.dart`
  - `lib/features/comments/presentation/widgets/comment_tile.dart`
  - `lib/features/comments/presentation/widgets/replies_thread_view.dart`
* **Tính năng chi tiết**:
  - Nút chuyển đổi sắp xếp: "Bình luận hàng đầu" (Top Comments) hoặc "Mới nhất trước" (Newest First).
  - Thẻ bình luận: Avatar tròn, tên tác giả, nhãn chủ kênh (Creator Badge), thời gian đăng (vd: `2 ngày trước`), nội dung văn bản.
  - Xử lý tương tác văn bản: Nhận diện tự động các mốc thời gian dạng `02:15` hoặc `1:20:45`, bấm vào sẽ điều khiển `playerProvider.seekTo()` đến mốc đó và đóng sheet hoặc thu nhỏ sheet.
  - Phản hồi con (Replies): Bấm "Xem 12 câu trả lời" $\rightarrow$ mở rộng luồng trả lời thụt dòng, hỗ trợ phân trang nạp thêm replies.

#### 4. Danh Sách Video Liên Quan & Tự Động Phát Tiếp (Related Videos & Autoplay)
* Hiển thị bên dưới phần mô tả video.
* Khi video đang phát chạm mốc kết thúc (`position >= duration - 500ms`):
  - Nếu cờ `isLooping` bật $\rightarrow$ tua lại từ đầu (`seekTo(Duration.zero)`).
  - Nếu không lặp $\rightarrow$ tự động nạp video đầu tiên trong danh sách `relatedVideos`, duy trì phát liên tục không bị gián đoạn.

---

### PHẦN II: GIAI ĐOẠN 2 — DUYỆT NỘI DUNG & SHORTS (P07, P10, P11)

#### 1. Trình Xem Video Ngắn Shorts (P07 - Shorts Pager Screen)
* **File chính**:
  - `lib/features/shorts/presentation/shorts_screen.dart`
  - `lib/features/shorts/presentation/widgets/shorts_video_page.dart`
  - `lib/features/shorts/presentation/widgets/shorts_action_bar.dart`
  - `lib/features/shorts/providers/shorts_provider.dart`
  - `lib/features/shorts/models/shorts_item.dart`
* **Kiến trúc hoạt động**:
  - Sử dụng `PageView.builder(scrollDirection: Axis.vertical)` chiếm trọn màn hình (tỷ lệ 9:16).
  - **Tối ưu hóa hiệu năng (Pre-warming)**:
    - Khi đang xem trang `i`, tự động gọi resolver phân tích manifest cho trang `i + 1` để sẵn sàng trong RAM.
    - Hủy giải phóng player của trang `i - 2` để tránh tràn bộ nhớ bộ đệm video.
  - Cột hành động dọc bên phải: Nút Like (kèm số lượng), Nút Dislike, Nút Bình luận (mở `ShortsCommentsSheet`), Nút Chia sẻ, Icon đĩa xoay vinyl hiệu ứng xoay tròn.
  - Tự động lặp lại video ngắn khi phát hết.
  - Chạm vào màn hình để tạm dừng/phát tiếp kèm icon Play/Pause phóng to mờ dần.

#### 2. Màn Hình Kênh Chi Tiết (P10 - Channel Detail Screen)
* **File chính**:
  - `lib/core/innertube/endpoints/channel_endpoint.dart`
  - `lib/features/channel/models/channel_detail.dart`
  - `lib/features/channel/providers/channel_provider.dart`
  - `lib/features/channel/presentation/channel_screen.dart`
  - `lib/features/channel/presentation/tabs/channel_home_tab.dart`
  - `lib/features/channel/presentation/tabs/channel_videos_tab.dart`
  - `lib/features/channel/presentation/tabs/channel_shorts_tab.dart`
  - `lib/features/channel/presentation/tabs/channel_playlists_tab.dart`
  - `lib/features/channel/presentation/tabs/channel_about_tab.dart`
* **Tính năng chi tiết**:
  - Header co giãn (SliverAppBar): Ảnh bìa kênh (Banner widescreen), Avatar tròn, Tên kênh, @Handle, Số lượng người đăng ký, Số lượng video, Nút "Đăng ký / Đã đăng ký" (Subscribe toggle).
  - TabBar cuộn ngang:
    1. *Trang chủ (Home)*: Video tiêu biểu (Featured Video) kèm các hàng video nổi bật.
    2. *Video*: Lưới 2 cột hoặc danh sách video dài, có bộ lọc chip: "Mới nhất", "Phổ biến nhất", "Cũ nhất".
    3. *Shorts*: Lưới 3 cột video ngắn 9:16 của kênh kèm số lượt xem.
    4. *Danh sách phát (Playlists)*: Các playlist công khai do chủ kênh tạo.
    5. *Giới thiệu (About)*: Mô tả chi tiết, ngày lập kênh, tổng số lượt xem, vị trí quốc gia, các liên kết mạng xã hội ngoài.

#### 3. Màn Hình Danh Sách Phát Chi Tiết (P11 - Playlist Detail Screen)
* **File chính**:
  - `lib/core/innertube/endpoints/playlist_endpoint.dart`
  - `lib/features/playlist/models/playlist_detail.dart`
  - `lib/features/playlist/providers/playlist_provider.dart`
  - `lib/features/playlist/presentation/playlist_screen.dart`
  - `lib/features/playlist/presentation/widgets/playlist_item_tile.dart`
* **Tính năng chi tiết**:
  - Phần Header: Thumbnail đại diện xếp lớp, Tiêu đề playlist, Tên tác giả, Số lượng video, Nút "Phát tất cả" (Play All) và "Phát xáo trộn" (Shuffle).
  - Danh sách video có đánh số thứ tự từ 1 đến N. Bấm vào bất kỳ video nào sẽ nạp toàn bộ playlist vào hàng chờ phát của Player.

---

### PHẦN III: GIAI ĐOẠN 3 — CÁ NHÂN HÓA, ĐIỀU KHIỂN & CÀI ĐẶT (P08, P14, P15, P17, P18)

#### 1. Màn Hình Kênh Đăng Ký (P08 - Subscriptions Screen)
* **File chính**:
  - `lib/features/subscriptions/presentation/subscriptions_screen.dart`
  - `lib/features/subscriptions/presentation/widgets/subscribed_channels_carousel.dart`
  - `lib/features/subscriptions/providers/subscriptions_provider.dart`
* **Tính năng**:
  - Thanh Stories cuộn ngang ở đầu trang: Hiển thị avatar tròn của các kênh đã đăng ký, có chấm xanh khi kênh có video mới đăng trong 24h hoặc đang livestream.
  - Feed video tổng hợp: Danh sách video mới nhất từ các kênh đăng ký, hỗ trợ phân trang và pull-to-refresh.
  - Trạng thái chưa đăng nhập: Hiển thị banner mời đăng nhập Google để đồng bộ kênh đã theo dõi.

#### 2. Quản Lý Lịch Sử Xem Video (P14 - Watch History Screen)
* **File chính**:
  - `lib/features/history/presentation/history_screen.dart`
  - `lib/features/history/providers/history_provider.dart`
* **Tính năng**:
  - Danh sách video đã xem gom nhóm trực quan theo mốc thời gian: "Hôm nay", "Hôm qua", "Tuần này", "Tháng trước".
  - Thanh tìm kiếm từ khóa bên trong lịch sử xem.
  - Tùy chọn: Xóa từng video (vuốt để xóa), Xóa toàn bộ lịch sử xem, và Công tắc tạm dừng ghi lịch sử.
  - Đồng bộ 100% dữ liệu vào SQLite cục bộ (`drift`).

#### 3. Bảng Xếp Hạng & Thịnh Hành (P15 - Trending & Music Charts Screen)
* **File chính**:
  - `lib/features/trending/presentation/trending_screen.dart`
  - `lib/features/trending/providers/trending_provider.dart`
* **Tính năng**:
  - Tabs: "Thịnh hành chung", "Âm nhạc", "Trò chơi", "Phim ảnh".
  - BXH Top 100 ca khúc YouTube Music: Đánh số thứ tự 1-100, hiển thị biến động thứ hạng (+3, -1, Mới).
  - Dialog chọn quốc gia (Country Selector) để đổi thị trường bảng xếp hạng (Việt Nam, US, Hàn Quốc, Nhật Bản...).

#### 4. Cài Đặt Ứng Dụng (P17 - Settings Screen)
* **File chính**:
  - `lib/features/settings/presentation/settings_screen.dart`
  - `lib/features/settings/providers/settings_provider.dart`
* **Danh mục cấu hình**:
  - **Giao diện (Appearance)**: Tối (Dark YouTube thuần túy), Sáng (Light), Theo hệ thống.
  - **Chất lượng phát (Playback Quality)**: Độ phân giải mặc định trên Wi-Fi vs Mạng di động (4G/5G).
  - **Ngôn ngữ âm thanh**: Tùy chọn ưu tiên tự động chọn track lồng tiếng Tiếng Việt (`vi.*`) (Bật/Tắt).
  - **Thời gian tua cử chỉ**: 5s, 10s, 15s, 20s, 30s.
  - **Bộ nhớ & Dữ liệu**: Xóa cache hình ảnh, xóa lịch sử tìm kiếm, dung lượng bộ nhớ đang chiếm dụng.
  - **Thông tin ứng dụng**: Phiên bản KTuber, Giấy phép mã nguồn mở.

#### 5. Bộ Cân Bằng Âm Thanh (P18 - Equalizer / Sound Effects Screen)
* **File chính**:
  - `lib/features/sound_effects/presentation/equalizer_screen.dart`
  - `lib/features/sound_effects/providers/equalizer_provider.dart`
* **Tính năng**:
  - Cần gạt EQ 5 băng tần: 60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz.
  - Các cấu hình định sẵn (Presets): Pop, Rock, Jazz, Classic, Heavy Metal, Hip-Hop, Dance, Tăng cường âm trầm.
  - Núm xoay điều chỉnh Bass Boost và Hiệu ứng âm thanh vòm 3D Surround (Virtualizer) tác động trực tiếp lên audio engine của `media_kit`.

---

## 6. Phân Công Trách Nhiệm Kỹ Thuật (What's Left to the Builder)

Những chi tiết kỹ thuật sau đây được giao toàn quyền cho Builder tự quyết định khi lập trình:
1. **Layout Styling & Padding**: Tinh chỉnh khoảng cách padding, màu viền divider, typography và border radius để đạt tính thẩm mỹ cao nhất theo ngôn ngữ thiết kế Material 3 Dark của YouTube.
2. **Animation Easing**: Thời lượng và đường cong chuyển động (Curves) cho các hiệu ứng trượt mở BottomSheet, bung/thu nhỏ Miniplayer, phóng to icon Play/Pause.
3. **Database Schema Optimization**: Tối ưu hóa tên cột, index và foreign key trong SQLite (`drift`) cho bảng lịch sử và playlist offline.
4. **Debounce Timers**: Thời gian debounce cho Live Autocomplete (mặc định 250ms - 300ms) để tối ưu lưu lượng mạng và độ mượt bàn phím.

---

## 7. Đánh Giá Bản Thiết Kế (Builder Self-Check)

Tự kiểm tra dưới góc nhìn của một kỹ sư xây dựng hệ thống:
* *Câu hỏi 1: Khi mở video từ một kênh hoặc playlist, miniplayer có bị xung đột với video đang phát không?*  
  $\rightarrow$ **Trả lời**: Không. `playerProvider` quản lý một thể hiện (singleton player session) duy nhất. Bất kỳ lệnh `playVideo()` nào từ Channel hay Playlist đều thay thế nội dung đang phát và reset vị trí, thanh Miniplayer giữ nguyên vị trí neo trên Root Shell.
* *Câu hỏi 2: Khi chuyển sang chế độ PiP hoặc Background Audio, UI của video player có bị rò rỉ bộ nhớ (memory leak) không?*  
  $\rightarrow$ **Trả lời**: `KtuberPlayerService` độc lập với widget cây UI. Khi màn hình tắt hoặc app vào nền, widget video view được detach nhưng player service vẫn chạy cùng Foreground Service Android, giữ WAKE_LOCK và cập nhật notification mà không giữ tham chiếu UI.
* *Câu hỏi 3: Danh sách video liên quan có tự động phát vô tận được không?*  
  $\rightarrow$ **Trả lời**: Có. Khi video hiện tại kết thúc, player lấy item kế tiếp trong `relatedVideos` để phát tiếp. Nếu danh sách sắp hết, listener tự động kích hoạt continuation token để nạp thêm đợt gợi ý mới.

---

## 8. Kết Luận & Hành Động Tiếp Theo

Bản thiết kế này đặt ra lộ trình rõ ràng, khả thi 100% để biến KTuber thành một ứng dụng YouTube client-side hoàn chỉnh, kế thừa mọi ưu điểm của Pure Tuber nhưng vượt trội về độ sạch và hiệu năng.

Sau khi bạn duyệt bản thiết kế này, bước tiếp theo là:
👉 **Kích hoạt kỹ năng `superpowers:writing-plans`** để tạo kế hoạch thực thi từng bước (Implementation Plan Task-by-Task) và tiến hành code theo **Giai đoạn 1 (Lõi Phát & Chi Tiết Video)**.
