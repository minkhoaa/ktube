# Thiết Kế Kỹ Thuật: Hoàn Thiện Bộ Tính Năng Trình Phát Video P0 & P1 (Pure Tuber Web)

> **Mã thiết kế**: `SPEC-2026-10-23-PLAYER-P0-P1`  
> **Trạng thái**: Đề xuất (Chờ phê duyệt)  
> **Tác giả**: Software Engineering Agent  
> **Mục tiêu**: Hoàn thiện triệt để 5 khiếm khuyết cốt lõi của Video Player: Autoplay 5s countdown, Resume playback, Theater Mode, Closed Captions thực tế, Loop & Seek ±10s buttons.

---

## 1. Bối cảnh & Mục tiêu

Qua quá trình rà soát source code `puretube_web`, module Video Player đã có nền tảng rất vững (HLS VisionOS streaming, Keep-Alive DOM Reparenting Miniplayer, Ambient Mode, Multi-audio Vietnamese dubbing). Tuy nhiên, trải nghiệm xem video còn 5 điểm nghẽn chính:
1. **Autoplay (P0)**: Chưa kích hoạt khi hết video, thiếu logic đếm ngược 5 giây kèm nút bấm phát kế tiếp.
2. **Resume Playback (P0)**: Tiến độ xem được ghi vào LocalStorage mỗi 5s nhưng không được nạp lại để seek khi mở video.
3. **Theater Mode (P1)**: Nút bấm và phím tắt `t` bị ngắt kết nối (truyền rỗng trong `PersistentPlayer`).
4. **Phụ đề CC (P1)**: Backend gán cứng `cues: []`, chưa tải và parse dữ liệu subtitle text từ YouTube để hiển thị lên video.
5. **Vòng lặp (Loop) & Nút tua $\pm 10$s (P1)**: Thiếu công tắc Loop trên trình phát chính và thiếu 2 nút bấm tua nhanh $\pm 10$s trên thanh điều khiển.

---

## 2. Các hướng tiếp cận đã xem xét (Approaches Considered)

### Hướng 1: Quản lý tập trung qua Reactive Store (Được lựa chọn)
* **Mô tả**: Bổ sung `isTheater`, `nextVideo`, `isLoop` vào `PlayerState` trong `src/services/store.ts`.
* **Lý do chọn**: Đảm bảo đồng bộ tuyệt đối trạng thái giữa `WatchPage`, `PersistentPlayer`, `CustomPlayer` và `Controls` mà không làm vỡ cơ chế DOM Reparenting khi chuyển đổi giữa Docked và Miniplayer.
* **Ưu điểm**: Khả năng bảo trì cao, luồng dữ liệu một chiều rõ ràng, dễ viết kiểm thử tự động.

### Hướng 2: Xử lý rời rạc qua Custom DOM Events
* **Mô tả**: Dùng `window.dispatchEvent` cho từng hành vi `toggle-theater`, `on-next`, v.v.
* **Nhược điểm**: Dễ gây race condition khi người dùng chuyển trang nhanh, khó quản lý state khi unmount/remount các component con. Bị loại bỏ.

---

## 3. Đặc tả chi tiết từng tính năng

### 3.1. Tự động chuyển bài kèm đếm ngược 5s (Autoplay 5s Countdown)
* **Kích hoạt**: Khi thẻ `<video>` bắn sự kiện `ended` (và `isLoop === false`), nếu `nextVideo` tồn tại:
  * Xuất hiện component `<AutoplayCountdownOverlay />` phủ lên video.
  * Hiển thị: Thumbnail và tiêu đề video tiếp theo, vòng tròn đếm ngược SVG từ 5 về 0 giây (5s, 4s, 3s, 2s, 1s).
  * 2 nút hành động: **"Hủy"** (đóng overlay, giữ nguyên video hiện tại) và **"Phát ngay"** (chuyển ngay lập tức).
  * Hết 5 giây: Tự động gọi `playVideo(nextVideo)`.
* **Thanh điều khiển & Phím tắt**:
  * Nút "Video tiếp theo" trên `Controls.tsx` luôn khả dụng khi có `nextVideo`, click vào sẽ phát ngay không cần chờ hết video.
  * Hỗ trợ phím tắt `Shift + N` để chuyển sang video kế tiếp.

### 3.2. Phát tiếp từ vị trí đã xem (Resume Playback)
* Trong `libraryStore.ts`:
  * Xuất hàm helper: `getResumeTime(videoId: string): number`.
  * Trả về số giây đã xem trước đó nếu `progressPercent < 95` và `currentTime > 5s`. Ngược lại trả về `0`.
* Trong `useHls.ts` / `CustomPlayer.tsx`:
  * Khi HLS manifest nạp xong hoặc video phát sinh sự kiện `loadedmetadata`, nếu có `resumeTime > 0`, thực hiện:
    `video.currentTime = resumeTime`.
  * Hiển thị một toast nhỏ góc dưới bên trái player: `Tiếp tục xem từ mm:ss`.

### 3.3. Kích hoạt Chế độ rạp chiếu phim (Theater Mode)
* Mở rộng `PlayerState` trong `store.ts`:
  * Thêm thuộc tính `isTheater: boolean`.
  * Hàm `toggleTheater()`: Đảo cờ `isTheater`.
* Trong `WatchPage.tsx`:
  * Lắng nghe `appState.playerState.isTheater`. Khi bật, render slot `#player-dock-slot` vào `.theater-top-player`.
* Trong `PersistentPlayer.tsx`:
  * Truyền `isTheater={appState.playerState.isTheater}` và `onToggleTheater={toggleTheater}` vào `<CustomPlayer />`.
  * Bấm nút Theater trên `Controls` hoặc phím tắt `t` lập tức mở rộng player ra 100% chiều ngang màn hình.

### 3.4. Hoàn thiện Phụ đề (Closed Captions - CC)
* **Backend (`server.ts`)**:
  * Cập nhật endpoint `GET /api/captions?v=VIDEO_ID&lang=LANG_CODE`.
  * Nạp `caption_tracks` từ InnerTube info.
  * Lấy URL `base_url` của track phụ đề tương ứng, gọi `fetch(baseUrl)`.
  * Parse cấu trúc XML phụ đề (`<transcript><text start="1.2" dur="3.4">Nội dung</text></transcript>`) hoặc WebVTT:
    * Giải mã HTML entities (`&amp;` $\to$ `&`, `&#39;` $\to$ `'`, `&quot;` $\to$ `"`, v.v.).
    * Chuẩn hóa mảng `cues: Array<{ start: number, end: number, text: string }>`.
  * Cache kết quả theo key `videoId:lang` (RAM cache LRU 1 giờ).
* **Frontend (`useCaptions.ts`)**:
  * Khi chọn ngôn ngữ phụ đề, nạp đúng cues của ngôn ngữ đó.
  * Cập nhật `currentCueText` theo `video.currentTime` để hiển thị trên `<CaptionsOverlay />`.

### 3.5. Tính năng Lặp lại (Loop) & Nút tua $\pm 10$s
* **Loop**:
  * Thêm `isLoop: boolean` vào state của `CustomPlayer`.
  * Thêm tùy chọn "Lặp lại video" (Bật/Tắt) trong `SettingsMenu.tsx` trang chính.
  * Đồng bộ trực tiếp với thuộc tính `video.loop = isLoop`. Khi bật Loop, sự kiện `ended` sẽ không kích hoạt Autoplay mà tự động phát lại từ đầu.
* **Nút tua $\pm 10$s**:
  * Bổ sung 2 nút bấm trên `Controls.tsx` ở bên cạnh nút Play:
    * Nút "Tua lùi 10s" (icon SVG vòng tua ngược số 10).
    * Nút "Tua tiến 10s" (icon SVG vòng tua xuôi số 10).

---

## 4. Kế hoạch Tác động Tệp (File Impact Matrix)

| Tệp nguồn | Nội dung thay đổi |
| :--- | :--- |
| `puretube_web/server.ts` | Bổ sung logic fetch & parse XML caption cues theo `lang` trong `/api/captions`. |
| `puretube_web/src/services/store.ts` | Bổ sung `isTheater`, `nextVideo`, `isLoop` và các actions tương ứng. |
| `puretube_web/src/services/libraryStore.ts` | Bổ sung `getResumeTime(videoId)`. |
| `puretube_web/src/hooks/useHls.ts` | Kích hoạt resume time khi khởi tạo stream. |
| `puretube_web/src/hooks/useCaptions.ts` | Hỗ trợ nạp cues động theo ngôn ngữ đã chọn. |
| `puretube_web/src/components/Player/CustomPlayer.tsx` | Xử lý `video.onended`, hiển thị đếm ngược 5s, kết nối Loop & phím tắt `Shift+N`. |
| `puretube_web/src/components/Player/Controls.tsx` | Thêm 2 nút tua $\pm 10$s, hiển thị nút Next và Theater chuẩn xác. |
| `puretube_web/src/components/Player/PersistentPlayer.tsx` | Nối đúng props `isTheater`, `onNext`, `onToggleTheater`. |
| `puretube_web/src/components/Player/SettingsMenu.tsx` | Thêm tùy chọn Bật/Tắt "Lặp lại (Loop)". |
| `puretube_web/src/components/Watch/WatchPage.tsx` | Đồng bộ `nextVideo` vào store và layout rạp chiếu phim. |
| `puretube_web/src/components/Watch/RelatedVideos.tsx` | Cập nhật `nextVideo` vào global store khi danh sách liên quan sẵn sàng. |

---

## 5. Kế hoạch Kiểm thử & Xác nhận (Test Plan)

1. **Unit & Integration Tests**:
   - Chạy `bun test` đảm bảo toàn bộ 24+ bài test hiện có và các bài test mới về captions / store không bị lỗi.
   - Thêm test case cho endpoint `/api/captions` xác nhận trả về `cues` có dữ liệu `{ start, end, text }`.
2. **End-to-End Verification**:
   - Kiểm tra click Theater Mode: player bung rộng full-width mượt mà.
   - Kiểm tra phát hết video: hiện popup tròn đếm ngược 5 giây, bấm "Hủy" hoặc để tự động chạy sang video tiếp theo.
   - Kiểm tra mở lại video từ Lịch sử: nhảy ngay đến giây đã dừng.
   - Kiểm tra bật phụ đề: chữ hiển thị chuẩn xác từng giây trên video.
