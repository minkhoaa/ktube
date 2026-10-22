# Tài liệu Thiết Kế: Gói Tính Năng Trải Nghiệm Mở Rộng Chuẩn YouTube (YouTube Experience Expansion Spec)

> **Mã thiết kế**: SPEC-20261022-EXP-EXPANSION  
> **Ngày tạo**: 22/10/2026  
> **Trạng thái**: Chờ phê duyệt (Pending Approval)  
> **Dự án**: PureTube Web (`puretube_web`)  
> **Phạm vi**: Phụ đề CC, Ambient Mode, Thư viện cá nhân LocalStorage, Trang Kênh chi tiết, Giao diện Shorts dọc (Bỏ tính năng Tải xuống theo yêu cầu)  

---

## 1. Bối cảnh & Mục tiêu (Intent & Goals)

### 1.1. Bối cảnh
Ở giai đoạn 1, `puretube_web` đã hoàn thiện nền tảng kiến trúc lõi:
* Persistent Root Player & Miniplayer xuyên trang không ngắt stream.
* Keep-Alive DOM Recycling (chuyển đổi 0ms giữa Feed/Search/Watch).
* Autocomplete tìm kiếm thời gian thực, Lưới video 3-4 cột có Filter Chips, và Bình luận tải trễ.

Giai đoạn 2 tập trung nâng tầm trải nghiệm người dùng lên mức tương đương 100% với YouTube Web bản gốc, hoàn thiện các tính năng nâng cao mà người dùng mong đợi hàng ngày:
1. **Phụ đề (Closed Captions - CC)**: Giúp người dùng theo dõi nội dung đa ngôn ngữ (đặc biệt là video tiếng nước ngoài có thuyết minh hoặc phụ đề gốc).
2. **Ambient Mode (Cinematic Lighting)**: Tỏa ánh sáng nền phản chiếu màu sắc của video ra xung quanh player để tạo chiều sâu thị giác.
3. **Thư viện Cục bộ (Local Library Store)**: Hoàn toàn không cần đăng nhập Google, lưu trữ an toàn trên trình duyệt để ghi nhớ:
   * Lịch sử xem (kèm thanh tiến trình đỏ và mốc thời gian xem dở).
   * Video đã thích (Liked Videos).
   * Video xem sau (Watch Later).
   * Danh sách kênh đã Đăng ký (Subscriptions).
4. **Trang Kênh Chi Tiết (`/channel/:id`)**: Cho phép người dùng bấm vào tác giả để xem toàn bộ video và thông tin của kênh.
5. **Chế độ Lướt Shorts Dọc (`/shorts`)**: Trải nghiệm xem video ngắn cuộn dọc liên tục chuẩn YouTube Shorts / TikTok.

### 1.2. Mục tiêu (Goals) & Phi mục tiêu (Non-goals)
* **Goals**:
  * Phụ đề đồng bộ chính xác từng mili-giây với luồng video HLS.
  * Ambient Mode tối ưu CPU/GPU: lấy mẫu màu ở tần số thấp (10-15 fps) hoặc qua `requestVideoFrameCallback` để không tụt FPS phát video.
  * Local Library phản ứng tức thì qua Reactive Store, tự động đồng bộ xuống `localStorage`.
  * Trang Kênh và Shorts tích hợp liền mạch vào hệ thống Keep-Alive Router.
* **Non-goals**:
  * Tính năng tải xuống video (Download MP4/MP3) — **Đã loại bỏ theo yêu cầu của người dùng**.
  * Đăng nhập tài khoản Google OAuth (bảo vệ quyền riêng tư 100% bằng LocalStorage).

---

## 2. Các phương án kiến trúc (Approaches)

1. **Phương án A (All-at-Once)**: Viết toàn bộ API và toàn bộ UI cùng lúc. *Nhược điểm*: Khó kiểm thử và dễ xung đột state giữa các màn hình.
2. **Phương án B (Feature Plugin Modules)**: Đóng gói thành các plugin rời rạc. *Nhược điểm*: Over-engineering, tăng kích thước bundle không cần thiết.
3. **Phương án C (Triển khai Theo 2 Khối Lõi: Khối 1 Player & Library $\rightarrow$ Khối 2 Màn hình Kênh & Shorts) — ĐÃ CHỌN**:
   * *Khối 1*: Hoàn thiện các tính năng cốt lõi của Player (Phụ đề CC, Ambient Mode) và tầng dữ liệu cá nhân (`libraryStore.ts`).
   * *Khối 2*: Bổ sung API và xây dựng 2 màn hình lớn mới (Channel Page & Shorts Feed) kế thừa lại Player và Library Store đã hoàn thiện.

---

## 3. Thiết kế Kỹ thuật Chi tiết theo 2 Khối Lõi

```
+-----------------------------------------------------------------------------------------+
|                                     App.tsx Router                                      |
|                                                                                         |
|  Views: 'feed' | 'search' | 'watch' | 'channel' | 'shorts' | 'history' | 'library'      |
|  +-----------------------------------------------------------------------------------+  |
|  |                 Persistent Root Player (Docked / Mini / Shorts)                   |  |
|  |   * CustomPlayer + Subtitles Overlay (CC)                                         |  |
|  |   * Canvas Ambient Glow Backdrop                                                  |  |
|  |   * Auto-track watch history to libraryStore                                      |  |
|  +-----------------------------------------------------------------------------------+  |
|                                                                                         |
|  +-----------------------------------------------------------------------------------+  |
|  |                       Local Library Store (LocalStorage)                          |  |
|  |   * History (with progress bar)  * Liked Videos  * Watch Later  * Subscriptions    |  |
|  +-----------------------------------------------------------------------------------+  |
|                                                                                         |
|  +-----------------------------------------------------------------------------------+  |
|  |                                Keep-Alive Pages                                   |  |
|  |  +------------------+ +------------------+ +------------------+ +---------------+ |  |
|  |  | Feed / Search    | | WatchPage (2 Col)| | ChannelPage      | | ShortsPage    | |  |
|  |  | / Library Pages  | | (CC + Ambient)   | | (Banner + Videos)| | (9:16 Vertical| |  |
|  |  +------------------+ +------------------+ +------------------+ +---------------+ |  |
|  +-----------------------------------------------------------------------------------+  |
+-----------------------------------------------------------------------------------------+
```

---

### KHỐI 1: NÂNG CẤP TRÌNH PHÁT VIDEO & THƯ VIỆN CÁ NHÂN

#### 1.1. Hệ thống Phụ đề (Closed Captions - CC)
* **Backend Endpoint**:
  * `GET /api/captions?v=:videoId&lang=:langCode`:
    * Gọi InnerTube Player API, trích xuất danh sách `captionTracks` (Tiếng Việt, Tiếng Anh, hoặc Auto-generated).
    * Trả về danh sách ngôn ngữ sẵn có và nội dung phụ đề định dạng WebVTT hoặc JSON cues:
      ```json
      {
        "availableLanguages": [
          { "code": "vi", "name": "Tiếng Việt" },
          { "code": "en", "name": "Tiếng Anh" }
        ],
        "cues": [
          { "start": 1.2, "end": 3.5, "text": "Chào mừng bạn đến với video" }
        ]
      }
      ```
* **Frontend Hook `useCaptions(videoRef, videoId)`**:
  * Theo dõi `currentTime` của thẻ video.
  * Tìm cue thỏa mãn `cue.start <= currentTime && currentTime <= cue.end`.
* **Giao diện Player**:
  * Thêm nút `[CC]` trên thanh điều khiển `Controls.tsx` (sáng viền đỏ khi bật).
  * Lớp hiển thị `<div className="player-captions-overlay">` đặt phía trên video: chữ trắng viền đen bo góc nhẹ, tự động co giãn theo kích thước màn hình.
  * Menu cài đặt `SettingsMenu.tsx`: bổ sung mục chọn phụ đề (Tắt, Tiếng Việt, Tiếng Anh...).

#### 1.2. Hiệu ứng Ánh sáng Nền (Ambient Mode)
* **Cơ chế hoạt động**:
  * Đặt một thẻ `<canvas className="player-ambient-canvas" width="64" height="36" />` nằm ngay sau thẻ `<video>`.
  * Hook `useAmbientCanvas`: khi video đang phát (`!video.paused`), định kỳ mỗi 100ms (10 FPS) vẽ 1 frame kích thước thu nhỏ (64x36) từ video lên canvas.
  * CSS:
    ```css
    .player-ambient-canvas {
      position: absolute;
      top: 50%;
      left: 50%;
      width: 110%;
      height: 110%;
      transform: translate(-50%, -50%);
      filter: blur(50px) opacity(0.55);
      z-index: 1;
      pointer-events: none;
      transition: opacity 0.5s ease;
    }
    ```
  * Công tắc "Ánh sáng nền (Ambient mode)" có thể bật/tắt trong Menu Cài đặt của Player.

#### 1.3. Thư viện Cục bộ (Local Library Store — `src/services/libraryStore.ts`)
* **Cấu trúc dữ liệu LocalStorage (`puretube_library_v1`)**:
  ```typescript
  export interface HistoryEntry {
    id: string;
    title: string;
    author: string;
    thumbnail: string;
    duration: string;
    progressPercent: number; // 0 - 100% để vẽ thanh đỏ
    currentTime: number;
    durationSeconds: number;
    watchedAt: number;
  }

  export interface SubscriptionEntry {
    channelId: string;
    channelName: string;
    avatar: string;
    subscribedAt: number;
  }

  export interface LibraryData {
    history: HistoryEntry[];
    liked: HistoryEntry[];
    watchLater: HistoryEntry[];
    subscriptions: SubscriptionEntry[];
  }
  ```
* **Cơ chế Tự Động Ghi Nhớ & Tiếp Tục Phát (Resume Playback)**:
  * Khi xem video: mỗi 5 giây, Player tự động cập nhật `currentTime` và `progressPercent` của video vào `history`.
  * Khi mở lại video đó trong tương lai: Player tự động hỏi hoặc tiếp tục phát từ đúng giây đã xem dở.
  * Nút Like/Dislike trên `VideoMetadata`: toggle trạng thái và lưu/xóa video vào mảng `liked`.
  * Nút Subscribe: toggle trạng thái và lưu/xóa kênh vào mảng `subscriptions`.
* **Các màn hình Thư viện**:
  * Trang `history`: Hiển thị danh sách video đã xem sắp xếp mới nhất, có thanh tiến trình đỏ dưới thumbnail, nút "Xóa tất cả lịch sử".
  * Trang `subscriptions`: Hiển thị danh sách các kênh đã theo dõi và danh sách video mới từ các kênh đó.
  * Tích hợp click từ Sidebar ("Video đã xem", "Bạn", "Đăng ký").

---

### KHỐI 2: TRANG KÊNH CHI TIẾT & CHẾ ĐỘ SHORTS DỌC

#### 2.1. Trang Kênh Chi Tiết (`/channel/:id` hoặc `view === 'channel'`)
* **Backend Endpoint**:
  * `GET /api/channel?id=:channelId`:
    * Gọi `yt.getChannel(channelId)` qua YouTube.js.
    * Trả về:
      ```json
      {
        "id": "UC...",
        "title": "Tên Kênh",
        "avatar": "https://...",
        "banner": "https://...",
        "subscribers": "15.2M người đăng ký",
        "description": "Mô tả kênh...",
        "videos": [ ...danh sách VideoItem ]
      }
      ```
    * Lưu cache trong RAM LRU Cache 1 giờ.
* **Frontend Component `<ChannelPage channelId={...} />`**:
  * Banner ảnh bìa phía trên cùng (tỉ lệ 16:9 rộng, bo góc nhẹ).
  * Phần thông tin kênh: Avatar tròn 128px, Tên kênh có dấu tick xác minh, mã định danh `@channel`, số người đăng ký, nút "Đăng ký" (kết nối trực tiếp với `libraryStore`).
  * Tabs:
    * Tab "Video": Lưới video của kênh (3-4 cột).
    * Tab "Giới thiệu": Xem mô tả kênh, tổng số lượt xem, ngày tham gia YouTube.
  * Điều hướng: Bấm vào avatar hoặc tên kênh ở bất kỳ đâu (`VideoCard`, `VideoMetadata`, `CommentsSection`) sẽ chuyển view sang `channel` với ID tương ứng.

#### 2.2. Chế độ Xem Shorts Dọc (`/shorts` hoặc `view === 'shorts'`)
* **Backend Endpoint**:
  * `GET /api/shorts`: Lấy danh sách video ngắn thịnh hành.
* **Frontend Component `<ShortsPage />`**:
  * Khung trình phát ở giữa màn hình tỉ lệ chuẩn 9:16 (`max-width: 420px; aspect-ratio: 9 / 16; border-radius: 16px; overflow: hidden;`).
  * Thao tác điều khiển:
    * Cuộn chuột (Wheel) hoặc bấm phím mũi tên Xuống: Chuyển sang Short kế tiếp.
    * Phím mũi tên Lên: Quay lại Short trước.
    * Nút Next/Previous trên màn hình.
  * Cụm nút hành động bên phải khung hình dọc:
    * Nút Thích (Like) kèm số lượt like.
    * Nút Không thích (Dislike).
    * Nút Bình luận (mở drawer bình luận trượt lên từ dưới).
    * Nút Chia sẻ (Share).
    * Avatar kênh kèm nút "Đăng ký".
  * Tự động lặp lại (Loop) video khi chạy hết thời lượng.

---

## 4. Kế hoạch Kiểm thử & Tiêu chuẩn Nghiệm thu (Acceptance Criteria)

1. **Kiểm thử Phụ đề CC**:
   * Mở video có phụ đề $\rightarrow$ Bật nút `[CC]` $\rightarrow$ Lớp phụ đề chữ trắng viền đen xuất hiện trên màn hình khớp từng giây với lời thoại. Đổi ngôn ngữ trong Cài đặt $\rightarrow$ Phụ đề chuyển ngôn ngữ ngay tức thì.
2. **Kiểm thử Ambient Mode**:
   * Mở video ở giao diện tối $\rightarrow$ Nền xung quanh player phát sáng hiệu ứng mờ theo màu sắc chủ đạo của video. Tắt trong Cài đặt $\rightarrow$ Nền trở về đen thuần.
3. **Kiểm thử Thư viện LocalStorage**:
   * Xem video được 30s $\rightarrow$ Quay về Trang chủ $\rightarrow$ Bấm "Video đã xem" ở Sidebar $\rightarrow$ Video hiển thị trong danh sách kèm thanh tiến trình đỏ ~20-30%. Bấm xem lại $\rightarrow$ Video tự động tiếp tục phát từ giây thứ 30.
   * Bấm Like một video $\rightarrow$ Video lưu vào danh sách "Video đã thích".
   * Bấm Subscribe một kênh $\rightarrow$ Kênh lưu vào danh sách "Đăng ký" ở Sidebar.
4. **Kiểm thử Trang Kênh**:
   * Bấm vào tên kênh của video $\rightarrow$ Mở trang Kênh với đầy đủ Banner, Avatar lớn, số subscriber và lưới video của kênh.
5. **Kiểm thử Shorts Feed**:
   * Bấm vào mục "Shorts" ở Sidebar $\rightarrow$ Mở màn hình video dọc 9:16. Bấm phím mũi tên Xuống $\rightarrow$ Tự động chuyển sang Short tiếp theo mượt mà.
6. **Kiểm thử Test Suite**:
   * Tất cả unit tests và integration tests đều đạt 100% PASS.
