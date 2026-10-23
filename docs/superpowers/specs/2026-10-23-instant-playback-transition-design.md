# Tài Liệu Thiết Kế: Hệ Thống Chuyển Cảnh Tải & Phát Video Tức Thì (Instant Playback Transition)

> **Mã thiết kế**: `SPEC-PLAYBACK-TRANSITION-2026`  
> **Ngày phê duyệt**: 23/10/2026  
> **Trạng thái**: Chờ phê duyệt (Pending Approval)  
> **Mục tiêu**: Loại bỏ hoàn toàn cảm giác khựng/đơ khi click video thông qua thanh tiến trình đỉnh trang và lớp phủ Splash Thumbnail chuyển tiếp mượt mà.

---

## 1. Intent & The Why
Khi người dùng bấm vào một thẻ video trên Feed, trình duyệt cần khoảng 150ms - 300ms để tải manifest HLS và nạp segment đầu tiên. Việc thẻ `<video>` tự động xóa ảnh `poster` trước khi có dữ liệu giải mã gây ra hiện tượng khung đen hoặc khung hình đứng tạm thời.

Thiết kế này đưa vào cơ chế chuyển tiếp đa tầng chuẩn YouTube: hiển thị ngay thanh đỏ đỉnh trang và giữ nguyên ảnh thumbnail sắc nét cùng vòng xoay đệm (spinner) cho đến khi khung hình video thực tế bắt đầu lăn bánh, rồi hòa tan (cross-dissolve) để lộ video đang chạy mượt mà.

---

## 2. Goals, Non-Goals & Anti-Goals
* **Goals**:
  1. **Top Red Progress Bar**: Xuất hiện ngay ở mili-giây thứ 0 khi click video, trượt mượt từ 0% $\rightarrow$ 80% và phóng lên 100% khi video bắt đầu phát.
  2. **Thumbnail Splash & Spinner Overlay**: Lớp phủ hiển thị ảnh thumbnail sắc nét kết hợp vòng tròn xoay loading YouTube ở giữa khung player; chỉ mờ dần (`fade-out 250ms`) khi video kích hoạt sự kiện `playing` hoặc `loadeddata`.
  3. **Zero Black Screen**: Tuyệt đối không để lộ khung đen hoặc video bị khựng trong suốt quá trình chuyển trang.
* **Non-Goals**:
  * Thay đổi cấu trúc stream HLS hoặc logic proxy backend (backend đã tối ưu hóa chunk stream trực tiếp).
* **Anti-Goals**:
  * Không làm tăng kích thước bundle frontend (chỉ dùng CSS animation và SVG thuần, không cài thêm thư viện nprogress).
  * Không làm gián đoạn tính năng Persistent Miniplayer khi người dùng chuyển trang khác.

---

## 3. Constraints
* Tương thích hoàn toàn với kiến trúc DOM Reparenting của `PersistentPlayer` và `CustomPlayer`.
* Hiệu ứng CSS chuyển động phải đạt 60 FPS trên cả mobile và desktop.

---

## 4. Approaches Considered
* **Cách 1: Bộ chuyển tiếp đa tầng chuẩn YouTube (ĐƯỢC CHỌN)**: Kết hợp Top Red Progress Bar và Thumbnail Splash Overlay có vòng xoay đệm. Liền mạch thị giác 100%, tạo cảm giác video bắt đầu phát tức thì ngay sau khi animation hoàn tất.
* **Cách 2: Skeleton Shimmer Placeholder (LOẠI BỎ)**: Dùng khối xám quét sáng thay thế player slot. Gây đứt đoạn thị giác và chớp mắt khó chịu.

---

## 5. Architectural & Component Design

### A. Top Red Progress Bar (`TopProgressBar.tsx` + `TopProgressBar.css`)
* Vị trí: Cố định sát mép trên cùng của màn hình (`position: fixed; top: 0; left: 0; right: 0; z-index: 99999`).
* Trạng thái & Animation:
  * Chiều cao 3px, dải màu gradient đỏ rực kèm bóng sáng (`box-shadow: 0 0 10px #ff0000, 0 0 5px #ff4e45`).
  * Khi kích hoạt: Trượt nhanh lên 35% trong 100ms, tiến dần đến 80% trong 250ms tiếp theo.
  * Khi nhận tín hiệu hoàn tất (video bắt đầu phát): Vọt lên 100% trong 120ms và mờ dần (`opacity: 0`) trong 150ms rồi ẩn.

### B. Thumbnail Splash & Buffering Spinner Overlay trong `CustomPlayer.tsx`
* Bổ sung state `isReadyToReveal` (mặc định là `false` khi nạp video mới).
* Render lớp phủ `.player-thumbnail-splash`:
  * Hình nền là ảnh thumbnail (`object-fit: cover`) lấp đầy toàn bộ khung player.
  * Giữa màn hình là vòng xoay SVG YouTube Buffering Spinner kích thước 48x48px xoay tròn mượt mà (`@keyframes spin`).
  * Khi `video.onplaying` hoặc `video.onloadeddata` kích hoạt và `video.currentTime > 0`:
    * Chuyển `isReadyToReveal = true`.
    * Áp dụng class `.reveal-active` với hiệu ứng `opacity: 0; transition: opacity 0.25s ease-out; pointer-events: none`.
    * Sau 250ms, gỡ bỏ hoàn toàn khỏi DOM để giải phóng bộ nhớ.

### C. Đồng bộ Sự kiện Chuyển cảnh ở Global Store / Events
* Bổ sung custom event `playback-loading-start` và `playback-loading-complete` (hoặc cờ trong global store).
* Khi `playVideo` hoặc `navigateWatch` được gọi: Phát tín hiệu `playback-loading-start`.
* Khi video phát frame đầu tiên trong `CustomPlayer` / `useHls`: Phát tín hiệu `playback-loading-complete`.

---

## 6. What's Left to the Builder
* Tinh chỉnh thời gian chuyển động (easing cubic-bezier) của thanh đỏ đỉnh trang để tạo cảm giác tự nhiên nhất.
* Xử lý trường hợp video có sẵn trong cache (thời gian nạp < 50ms) để thanh loading vẫn hiển thị một nhịp lướt mượt mà rồi hoàn tất ngay.
