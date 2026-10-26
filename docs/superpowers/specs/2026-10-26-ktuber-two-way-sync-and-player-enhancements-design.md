# KTuber 2-Way Synchronization & Player Polish Design

> **Tài liệu**: Technical Design Document  
> **Ngày lập**: 26/10/2026  
> **Trạng thái**: Chờ duyệt (Awaiting Approval)  
> **Nền tảng**: Flutter (Dart 3.11 / Flutter 3.41), Target Android minSdk 24 (API 24 - Android 7.0+), targetSdk 35 (Android 15)  

---

## 1. Mục Đích & Bối Cảnh (Intent & Why)

Sau khi hoàn thành 4 giai đoạn cốt lõi và kiểm thử trên Android Emulator, KTuber đã chứng minh năng lực streaming 100% không quảng cáo, giải mã cipher, tìm kiếm gợi ý, và phát video mượt mà.

Tuy nhiên, để trở thành một ứng dụng hoàn thiện thay thế hoàn toàn Pure Tuber và YouTube gốc, ứng dụng cần hoàn thiện các tương tác vi mô thiết yếu:
1. Tự động ghi lại lịch sử xem khi video bắt đầu phát.
2. Lưu trữ kênh đăng ký cục bộ (offline-first) và đồng bộ 2 chiều với tài khoản Google khi đăng nhập.
3. Hộp thoại "Lưu" vào Playlist cá nhân (Xem sau, Danh sách phát tự tạo, Video đã thích) kèm đồng bộ 2 chiều.
4. Nút "Chia sẻ" sao chép liên kết video chuẩn hoặc mở share sheet Android.
5. Bật/tắt Phụ đề đa ngôn ngữ (Captions / CC) trực tiếp trong trình phát video.
6. Hộp thoại tùy biến trong Cài đặt (Đổi Chế độ giao diện Sáng/Tối và Thời gian tua chạm đúp).

---

## 2. Mục Tiêu (Goals), Giới Hạn (Non-Goals) & Tiêu Chuẩn Loại Trừ (Anti-Goals)

### A. Goals
- **Auto History**: `PlayerNotifier.playVideo` tự động gọi `HistoryNotifier.recordHistory(video)` ghi nhận timestamp và thông tin video vào bộ nhớ.
- **2-Way Subscriptions Sync**:
  - Khi chưa đăng nhập (Guest): Kênh đăng ký lưu trong `LocalSubscriptionsStore`.
  - Khi đã đăng nhập: Gọi InnerTube authenticated endpoint `/subscription/subscribe` và `/subscription/unsubscribe` mang mã băm `SAPISIDHASH`, đồng thời hợp nhất danh sách từ Google về máy.
- **2-Way Playlists & Liked Sync**:
  - Hộp thoại `SaveToPlaylistDialog` cho phép thêm vào danh sách phát sẵn có hoặc tạo mới.
  - Khi đã đăng nhập: Đồng bộ thao tác Thích video (`/like/like`) và thêm vào Xem sau (`/browse/edit_playlist`).
- **Share**: Sao chép URL `https://youtu.be/{videoId}` vào `Clipboard` kèm SnackBar thông báo hoặc share intent.
- **Captions (CC)**: Trích xuất `captionTracks` từ `player_response`, hiển thị phụ đề chạy đồng bộ theo `position` của player, cho phép chọn ngôn ngữ hoặc tắt trong `PlayerMoreOptionsSheet`.
- **Settings Dialogs**: Dialog chọn Chế độ giao diện (Dark, Light, System) và Dialog chọn thời gian tua (5s, 10s, 15s, 30s) có cập nhật tức thì vào Riverpod state.

### B. Non-Goals
- Đồng bộ bình luận cá nhân (User comment posting) lên máy chủ Google (chỉ hỗ trợ đọc bình luận và xem luồng replies).
- Chỉnh sửa ảnh bìa kênh hoặc đổi tên tài khoản Google.

### C. Anti-Goals
- Tuyệt đối không tích hợp Google Play Services (GMS), MicroG hay các SDK theo dõi dữ liệu người dùng.
- Không có bất kỳ quảng cáo hay nội dung rác nào.

---

## 3. Các Phương Án Kiến Trúc Đã Cân Nhắc (Approaches)

### Phương Án 1: Bộ Nhớ Lai Cục Bộ - Đám Mây (Offline-First Hybrid Sync) — [ĐƯỢC CHỌN]
- **Mô tả**: Dữ liệu người dùng (Kênh đăng ký, Lịch sử, Playlist, Đã thích) luôn được lưu trữ trước tiên vào SQLite/JSON Registry cục bộ trên máy. Khi có kết nối và đăng nhập tài khoản Google (`authState.isLoggedIn == true`), hệ thống đồng bộ ngầm hai chiều thông qua các authenticated endpoint của InnerTube (`SAPISIDHASH`).
- **Đánh đổi**: Cần thêm logic gộp (merge) dữ liệu giữa local và cloud, nhưng đổi lại giao diện phản hồi 0ms tức thì, không giật lag và dùng offline trơn tru.

### Phương Án 2: Ưu Tiên Đám Mây (Online-First Direct Dispatch) — [LOẠI]
- **Mô tả**: Khi đăng nhập, mỗi lần bấm nút Đăng ký hay Thích đều phải gửi request mạng tới Google và chờ kết quả mới cập nhật UI.
- **Lý do loại**: Trải nghiệm chậm, phụ thuộc mạng, không thao tác được khi ngoại tuyến.

---

## 4. Chi Tiết Thiết Kế Kỹ Thuật (Component Details)

### 4.1. Auto History Hook
- Trong `ktuber/lib/features/player/providers/player_provider.dart`:
  - Tiêm phụ thuộc hoặc lắng nghe `playVideo`: khi stream bắt đầu nạp thành công, gọi `_ref.read(historyProvider.notifier).recordHistory(video)`.
  - `HistoryNotifier` lưu vào `LocalRecentStore` có kiểm tra cờ `isPaused`.

### 4.2. Local Subscriptions & 2-Way Sync
- Tạo `LocalSubscriptionsStore` (lưu file `subscriptions_registry.json`).
- Chiến lược đồng bộ & xung đột (Engineering Call):
  - **Union Merge**: Khi đăng nhập thành công, danh sách kênh trên Google và trên máy được gộp lại (không bao giờ tự ý xóa kênh của người dùng).
  - **Hành động tức thì**: Bấm Subscribe/Unsubscribe cập nhật local store ngay lập tức; nếu đang đăng nhập, đẩy ngầm request tới `/subscription/subscribe` hoặc `/unsubscribe` với retry khi có mạng.
  - **Đăng xuất**: Giữ nguyên dữ liệu trên máy để người dùng tiếp tục xem ngoại tuyến.

### 4.3. Playlist Management & Save Dialog
- Tạo `LocalPlaylistsStore` quản lý các playlist: "Xem sau", "Video đã thích", và các playlist người dùng tự tạo.
- Phạm vi đồng bộ Google (Engineering Call):
  - Thao tác "Thích video" (`/like/like`) và "Xem sau" (`/browse/edit_playlist`) được đồng bộ 2 chiều với Google.
  - Các playlist tự tạo tùy biến của người dùng được lưu trữ an toàn trong local store để bảo đảm quyền riêng tư và tốc độ tải.
- Hộp thoại `SaveToPlaylistBottomSheet`:
  - Hiển thị danh sách các playlist (checkbox kiểm tra video đã có trong playlist chưa).
  - Nút "Tạo danh sách phát mới" với TextField nhập tên.
  - Khi tick chọn, thêm/bớt video khỏi playlist tương ứng.

### 4.4. Captions (CC) Engine
- Model `CaptionTrack`: `languageCode`, `name`, `baseUrl`, `isDefault`.
- Trong `StreamManifest` / `InnertubeClient`: Trích xuất `captions.playerCaptionsTracklistRenderer.captionTracks`.
- Trong `VideoPlayerView`: Widget `CaptionOverlay` hiển thị chữ phụ đề màu vàng/trắng trên nền đen mờ ở cạnh dưới video dựa trên timestamp hiện tại.
- Trong `PlayerMoreOptionsSheet`: Mục "Phụ đề (CC)" mở danh sách ngôn ngữ hoặc "Tắt".

### 4.5. Settings Dialogs & Share
- Hộp thoại Theme: Dark, Light, System (`ThemeMode`).
- Hộp thoại Seek Seconds: 5s, 10s, 15s, 30s.
- Nút Share: `Clipboard.setData(ClipboardData(text: 'https://youtu.be/${video.id}'))`.

---

## 5. Những Việc Giao Cho Builder (What's Left to Builder)
- Thiết kế bố cục chi tiết của `SaveToPlaylistBottomSheet` và `CaptionOverlay`.
- Quản lý định dạng file phụ đề (XML / WebVTT / JSON3 từ YouTube captions endpoint).
- Đảm bảo 100% unit và widget tests bao phủ các luồng dữ liệu mới.
