# Kế Hoạch Triển Khai: Chuyển Cảnh Tải & Phát Video Tức Thì (Instant Playback Transition)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Xây dựng hệ thống chuyển cảnh tải mượt mà chuẩn YouTube với thanh tiến trình đỏ đỉnh trang và lớp phủ Splash Thumbnail có vòng xoay đệm để loại bỏ hoàn toàn cảm giác khựng/đơ khi click video.

**Architecture:** Kết hợp Top Red Progress Bar toàn cục được kích hoạt tức thì khi click video cùng lớp phủ Splash Thumbnail che phủ player trong `CustomPlayer.tsx`. Lớp phủ hiển thị thumbnail sắc nét và vòng xoay đệm YouTube ở giữa, chỉ tan biến (`fade-out 250ms`) khi khung hình video thực tế bắt đầu lăn bánh (`playing` / `loadeddata`), tạo cảm giác video bắt đầu phát ngay khi animation hoàn tất.

**Tech Stack:** Preact, Vite, CSS Variables, CSS Keyframe Animations, SVG icons.

**Spec:** `docs/superpowers/specs/2026-10-23-instant-playback-transition-design.md`

## Global Constraints
- Không hiển thị khung đen hoặc video bị đứng trong suốt quá trình chuyển trang.
- Top Red Progress Bar xuất hiện ngay ở mili-giây thứ 0 khi click video (`z-index: 99999`).
- Thumbnail Splash phải giải phóng hoàn toàn khỏi DOM sau khi chuyển cảnh xong để không chiếm tài nguyên.
- Toàn bộ 48 tests hiện tại phải tiếp tục PASS 100% và Vite UI build thành công 0 lỗi.

## Review Focus
- **Video chuyển trang từ Miniplayer sang Docked**: Thumbnail Splash không được chớp lại nếu video đang phát dở.
- **Click chuyển tiếp nhiều video liên tục**: Top Progress Bar tự reset và lướt lại từ đầu mà không bị kẹt ở 80%.
- **Thumbnail rỗng hoặc lỗi ảnh**: Có màu nền gradient đen/xám tối mặc định để không lộ vỡ ảnh.
- **Mạng cực nhanh (<50ms)**: Thanh loading vẫn đảm bảo hiển thị một nhịp lướt mượt mà rồi hoàn tất 100%, không bị giật biến mất đột ngột.
- **Không rò rỉ timer**: Các `setTimeout` và event listeners phải được dọn dẹp sạch sẽ khi unmount.

---

### Task 1: Top Red Progress Bar Component & Loading Event Bus

**Files:**
- Create: `puretube_web/src/components/Common/TopProgressBar.tsx`
- Create: `puretube_web/src/components/Common/TopProgressBar.css`
- Modify: `puretube_web/src/services/store.ts`
- Modify: `puretube_web/src/services/store.test.ts`

**Interfaces:**
- Produces:
  - `<TopProgressBar />`
  - `startPageLoading(): void`
  - `completePageLoading(): void`
  - `subscribePageLoading(listener: (isLoading: boolean) => void): () => void`

- [ ] **Step 1: Write the failing tests in `puretube_web/src/services/store.test.ts`**
  Viết test kiểm tra:
  - `startPageLoading` kích hoạt trạng thái loading và thông báo cho listener.
  - `completePageLoading` hoàn tất trạng thái loading.

- [ ] **Step 2: Run test to verify it fails**
  Run: `cd puretube_web && bun test src/services/store.test.ts`
  Expected: FAIL (`startPageLoading` is not defined)

- [ ] **Step 3: Implement loading state helpers in `puretube_web/src/services/store.ts`**
  - Thêm `pageLoadingListeners = new Set<(loading: boolean) => void>()`.
  - Triển khai `startPageLoading()`, `completePageLoading()`, `subscribePageLoading()`.

- [ ] **Step 4: Create `TopProgressBar.tsx` and `TopProgressBar.css`**
  - Component hiển thị thanh đỏ 3px ở mép trên cùng màn hình.
  - Tự động lướt từ 0% $\rightarrow$ 35% trong 100ms $\rightarrow$ 80% trong 250ms khi `startPageLoading`.
  - Phóng lên 100% trong 120ms và mờ dần trong 150ms khi `completePageLoading`.

- [ ] **Step 5: Run tests and verify build**
  Run: `cd puretube_web && bun test src/services/store.test.ts && bun run build:ui`
  Expected: PASS

- [ ] **Step 6: Commit changes**
  ```bash
  git add puretube_web/src/components/Common/TopProgressBar.tsx puretube_web/src/components/Common/TopProgressBar.css puretube_web/src/services/store.ts puretube_web/src/services/store.test.ts
  git commit -m "feat(ui): add TopProgressBar component and page loading state bus"
  ```

---

### Task 2: Thumbnail Splash & Buffering Spinner Overlay in CustomPlayer

**Files:**
- Modify: `puretube_web/src/components/Player/CustomPlayer.tsx`
- Modify: `puretube_web/src/components/Player/CustomPlayer.css`

**Interfaces:**
- Consumes:
  - `completePageLoading` từ `store.ts`
  - `thumbnail` prop từ `CustomPlayerProps`
- Produces:
  - Seamless thumbnail splash transition overlay with centered YouTube buffering ring

- [ ] **Step 1: Implement Thumbnail Splash & Buffering Spinner in `CustomPlayer.tsx`**
  - Thêm state `isReadyToReveal` (mặc định `false` khi `videoId` thay đổi).
  - Lớp phủ `.player-thumbnail-splash` nằm đè lên `<video>`, hiển thị ảnh `thumbnail` và vòng xoay SVG YouTube Spinner ở giữa.
  - Lắng nghe sự kiện `onPlaying` hoặc `onLoadedData` từ thẻ `<video>`:
    - Khi video phát khung hình đầu tiên: Đổi `isReadyToReveal = true`, gọi `completePageLoading()`.
    - Lớp splash kích hoạt CSS transition `opacity: 0` trong 250ms.
    - Sau 250ms, unmount lớp splash để giải phóng tài nguyên.

- [ ] **Step 2: Add styles in `CustomPlayer.css`**
  - Định dạng `.player-thumbnail-splash` bao phủ 100% khung hình player với ảnh bìa `object-fit: cover`.
  - Hiệu ứng vòng xoay SVG YouTube Spinner quay 360 độ mượt mà.
  - Hiệu ứng tan biến `opacity: 0; transition: opacity 0.25s ease-out`.

- [ ] **Step 3: Run test and verify build**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 4: Commit changes**
  ```bash
  git add puretube_web/src/components/Player/CustomPlayer.tsx puretube_web/src/components/Player/CustomPlayer.css
  git commit -m "feat(player): implement thumbnail splash and buffering spinner transition overlay"
  ```

---

### Task 3: Integration in App.tsx & VideoCard

**Files:**
- Modify: `puretube_web/src/App.tsx`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`

**Interfaces:**
- Integrates:
  - `<TopProgressBar />` ở root `App.tsx`
  - Kích hoạt `startPageLoading()` ngay khi bấm vào bất kỳ video card nào

- [ ] **Step 1: Integrate `TopProgressBar` and `startPageLoading` in `App.tsx`**
  - Thêm `<TopProgressBar />` ở vị trí cao nhất của `App.tsx`.
  - Trong `navigateWatch`: Gọi `startPageLoading()` ngay khi click.

- [ ] **Step 2: Ensure `VideoCard.tsx` calls `startPageLoading`**
  - Trong `handleCardClick`: Gọi `startPageLoading()` ngay tại mili-giây thứ 0.

- [ ] **Step 3: Run test and verify build**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 4: Commit changes**
  ```bash
  git add puretube_web/src/App.tsx puretube_web/src/components/Feed/VideoCard.tsx
  git commit -m "feat(ui): integrate TopProgressBar into App and trigger startPageLoading on video click"
  ```

---

### Task 4: End-to-End Verification in Browser & Test Suites

**Files:**
- Run all 48 test suites
- Playwright browser verification

- [ ] **Step 1: Run complete test suite**
  Run: `cd puretube_web && bun test`
  Expected: 100% tests PASS.

- [ ] **Step 2: Production UI Build**
  Run: `cd puretube_web && bun run build:ui`
  Expected: Clean build in `dist/`.

- [ ] **Step 3: Playwright browser verification**
  - Mở trang chủ `http://localhost:3000`.
  - Click vào video và quan sát trực tiếp:
    - Thanh đỏ đỉnh trang lướt mượt mà ngay khi click.
    - Khung player xuất hiện ngay với thumbnail và spinner (không có màn hình đen).
    - Video phát và thumbnail tan biến mượt mà trong ~200ms.

- [ ] **Step 4: Commit final completion**
  ```bash
  git add .
  git commit -m "chore: complete instant playback transition implementation"
  ```
