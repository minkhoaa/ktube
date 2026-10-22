# YouTube Experience Expansion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Triển khai trọn bộ gói tính năng mở rộng chuẩn YouTube cho `puretube_web`: Phụ đề Closed Captions (CC), Ambient Mode (ánh sáng nền điện ảnh), Thư viện cá nhân LocalStorage (Lịch sử xem kèm thanh tiến trình và resume mốc thời gian, Video đã thích, Xem sau, Kênh đăng ký), Trang Kênh chi tiết (`/channel/:id`), và Giao diện xem Shorts dọc (`/shorts`).

**Architecture:**
1. Backend: Bổ sung 3 endpoint mới trong `server.ts`: `/api/captions`, `/api/channel`, `/api/shorts` kèm bộ đệm LRU Cache.
2. Media Enhancement: Tích hợp hook `useCaptions` và `useAmbientCanvas` vào `CustomPlayer.tsx`, bổ sung nút toggle `[CC]` và Ambient mode vào `Controls.tsx` & `SettingsMenu.tsx`.
3. Privacy-First Data Store: Xây dựng `src/services/libraryStore.ts` đồng bộ với `localStorage` để quản lý `history`, `liked`, `watchLater`, `subscriptions` hoàn toàn ở phía client mà không cần tài khoản Google.
4. Screen Expansion: Tích hợp `ChannelPage.tsx`, `ShortsPage.tsx`, `HistoryPage.tsx`, `SubscriptionsPage.tsx` vào Keep-Alive Viewport trong `App.tsx`.

**Tech Stack:** Bun, Express, Preact, Vite, TypeScript, Hls.js, YouTube.js (InnerTube), HTML5 Canvas.

**Spec:** `docs/superpowers/specs/2026-10-22-youtube-experience-expansion-design.md`

## Global Constraints
- Nền tảng: Chạy trong thư mục `puretube_web/` với Bun và Vite.
- Tuyệt đối không dùng Shadow DOM; tuân thủ Light DOM + scoped CSS variables.
- Tuyệt đối không ảnh hưởng đến tính năng phát video không gián đoạn của Persistent Root Player.
- Bỏ tính năng tải xuống video (Download MP4/MP3) theo yêu cầu người dùng.

## Review Focus
1. **Videos without Captions**: Video không có track phụ đề từ YouTube phải trả về `{ availableLanguages: [], cues: [] }`, nút `[CC]` tự động disabled, không gây lỗi runtime.
2. **Ambient Mode CPU Throttling**: Sampling màu trên canvas chỉ chạy khi `!video.paused` ở tần số tối đa 10-15 FPS, ngắt hoàn toàn khi video pause/seek/hide.
3. **Corrupted LocalStorage Resilience**: Khi `localStorage` bị lỗi hoặc dữ liệu cũ sai cấu trúc, `libraryStore` phải fallback về state mặc định an toàn, không làm crash app.
4. **Playback Resuming Threshold**: Nếu người dùng đã xem > 95% thời lượng video, khi mở lại sẽ phát từ giây thứ 0 thay vì nhảy ngay về cuối video.
5. **Shorts Navigation Debouncing**: Cuộn chuột hoặc bấm phím mũi tên nhanh liên tục trong Shorts phải có debounce 300ms để không nhảy cóc qua nhiều video.

---

### Task 1: Backend Endpoints for Captions, Channel, and Shorts (`server.ts`)

**Files:**
- Modify: `puretube_web/server.ts`
- Modify: `puretube_web/api.test.ts`

**Interfaces:**
- Produces:
  - `GET /api/captions?v=:videoId&lang=:langCode?` $\rightarrow$ `{ availableLanguages: Array<{ code: string, name: string }>, cues: Array<{ start: number, end: number, text: string }> }`
  - `GET /api/channel?id=:channelId` $\rightarrow$ `{ id: string, title: string, avatar: string, banner: string, subscribers: string, description: string, videos: VideoItem[] }`
  - `GET /api/shorts` $\rightarrow$ `{ results: VideoItem[] }`

- [ ] **Step 1: Write failing tests in `puretube_web/api.test.ts`**

```typescript
test('GET /api/captions returns available languages and cues for video with captions', async () => {
  // Rick Astley - Never Gonna Give You Up has subtitles
  const res = await fetch(`http://localhost:${testPort}/api/captions?v=dQw4w9WgXcQ`);
  expect(res.status).toBe(200);
  const data = await res.json();
  expect(Array.isArray(data.availableLanguages)).toBe(true);
});

test('GET /api/channel returns channel profile and videos', async () => {
  // Rick Astley channel id: UCuAXFkgsw1L7xaCfnd5JJOw
  const res = await fetch(`http://localhost:${testPort}/api/channel?id=UCuAXFkgsw1L7xaCfnd5JJOw`);
  expect(res.status).toBe(200);
  const data = await res.json();
  expect(data).toHaveProperty('title');
  expect(data).toHaveProperty('avatar');
  expect(Array.isArray(data.videos)).toBe(true);
});

test('GET /api/shorts returns trending shorts list', async () => {
  const res = await fetch(`http://localhost:${testPort}/api/shorts`);
  expect(res.status).toBe(200);
  const data = await res.json();
  expect(Array.isArray(data.results)).toBe(true);
  expect(data.results.length).toBeGreaterThan(0);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test api.test.ts`
Expected: FAIL with 404 for `/api/captions`, `/api/channel`, `/api/shorts`

- [ ] **Step 3: Implement endpoints in `puretube_web/server.ts`**

1. Khởi tạo 3 bộ đệm LRU Cache: `captionsCache` (200 items, 2h), `channelCache` (100 items, 1h), `shortsCache` (50 items, 30m).
2. Endpoint `app.get('/api/captions', ...)`:
   - Đọc `v = req.query.v`, `lang = req.query.lang`.
   - Lấy `info = await yt.getInfo(v)`.
   - Đọc `captionTracks = info.playerResponse?.captions?.playerCaptionsTracklistRenderer?.captionTracks || []`.
   - Map `availableLanguages`. Nếu có `lang`, fetch transcript hoặc parse WebVTT cues.
3. Endpoint `app.get('/api/channel', ...)`:
   - Đọc `id = req.query.id`.
   - Gọi `channel = await yt.getChannel(id)`.
   - Map profile, avatar, banner, subscribers, và video list.
4. Endpoint `app.get('/api/shorts', ...)`:
   - Gọi `yt.search('#shorts', { type: 'video' })` hoặc lấy danh sách shorts feed.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test api.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/server.ts puretube_web/api.test.ts
git commit -m "feat(api): add captions, channel, and shorts endpoints"
```

---

### Task 2: Closed Captions (CC) System in Player

**Files:**
- Create: `puretube_web/src/hooks/useCaptions.ts`
- Create: `puretube_web/src/components/Player/CaptionsOverlay.tsx`
- Modify: `puretube_web/src/components/Player/Controls.tsx`
- Modify: `puretube_web/src/components/Player/SettingsMenu.tsx`
- Modify: `puretube_web/src/components/Player/CustomPlayer.tsx`

**Interfaces:**
- Consumes: `GET /api/captions?v=:videoId&lang=:langCode`
- Produces: Hook `useCaptions`, Component `<CaptionsOverlay />`, nút toggle CC trên thanh điều khiển.

- [ ] **Step 1: Implement `src/hooks/useCaptions.ts`**

- Fetch danh sách ngôn ngữ và cues từ `/api/captions`.
- Cung cấp:
  - `availableLanguages: Array<{ code: string, name: string }>`
  - `selectedLanguage: string | null` (null = Tắt)
  - `currentCueText: string` (tự động cập nhật theo `video.currentTime`)
  - `toggleCaptions: () => void`
  - `setLanguage: (lang: string | null) => void`
  - `hasCaptions: boolean`

- [ ] **Step 2: Implement `src/components/Player/CaptionsOverlay.tsx`**

- Render div nổi phía trên khung video:
  ```tsx
  {currentCueText && (
    <div className="player-captions-overlay">
      <span className="caption-text-box">{currentCueText}</span>
    </div>
  )}
  ```
- CSS: chữ trắng viền đen dày, background `rgba(0,0,0,0.75)`, bo góc 4px.

- [ ] **Step 3: Update `Controls.tsx` & `SettingsMenu.tsx` & `CustomPlayer.tsx`**

- Thêm nút `[CC]` vào cụm nút bên phải của `Controls.tsx`.
- Thêm menu con "Phụ đề" vào `SettingsMenu.tsx` cho phép chọn ngôn ngữ.
- Tích hợp `<CaptionsOverlay />` vào `CustomPlayer.tsx`.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/hooks/useCaptions.ts puretube_web/src/components/Player/CaptionsOverlay.tsx puretube_web/src/components/Player/Controls.tsx puretube_web/src/components/Player/SettingsMenu.tsx puretube_web/src/components/Player/CustomPlayer.tsx
git commit -m "feat(player): implement closed captions system with language switcher"
```

---

### Task 3: Ambient Mode (Cinematic Lighting Canvas Backdrop)

**Files:**
- Create: `puretube_web/src/hooks/useAmbientCanvas.ts`
- Modify: `puretube_web/src/components/Player/CustomPlayer.tsx`
- Modify: `puretube_web/src/components/Player/SettingsMenu.tsx`
- Create: `puretube_web/src/styles/ambient.css`

**Interfaces:**
- Produces: `<canvas className="player-ambient-canvas" />`, toggle "Ánh sáng nền" trong Settings.

- [ ] **Step 1: Implement `src/hooks/useAmbientCanvas.ts`**

- Nhận `videoRef` và `canvasRef`, cờ `isEnabled: boolean`.
- Khởi tạo sampling loop:
  - Khi `!video.paused && isEnabled`: gọi `ctx.drawImage(video, 0, 0, 64, 36)` mỗi 100ms.
  - Khi `video.paused`: dừng loop lập tức (Review Focus 2).

- [ ] **Step 2: Create `src/styles/ambient.css`**

```css
.player-ambient-canvas {
  position: absolute;
  top: 50%;
  left: 50%;
  width: 108%;
  height: 108%;
  transform: translate(-50%, -50%);
  filter: blur(48px) opacity(0.55);
  z-index: 1;
  pointer-events: none;
  transition: opacity 0.4s ease;
}
```

- [ ] **Step 3: Integrate Ambient Canvas into `CustomPlayer.tsx` & `SettingsMenu.tsx`**

- Thêm canvas nằm sau video.
- Thêm toggle switch "Ánh sáng nền (Ambient mode)" vào `SettingsMenu.tsx`.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/hooks/useAmbientCanvas.ts puretube_web/src/components/Player/CustomPlayer.tsx puretube_web/src/components/Player/SettingsMenu.tsx puretube_web/src/styles/ambient.css
git commit -m "feat(player): add cinematic ambient lighting canvas backdrop"
```

---

### Task 4: Local Library Store (`src/services/libraryStore.ts`)

**Files:**
- Create: `puretube_web/src/services/libraryStore.ts`
- Create: `puretube_web/src/services/libraryStore.test.ts`

**Interfaces:**
- Produces:
  ```typescript
  export interface HistoryEntry {
    id: string;
    title: string;
    author: string;
    thumbnail: string;
    duration: string;
    progressPercent: number;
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

  export function getLibraryData(): LibraryData;
  export function recordHistoryProgress(video: Partial<HistoryEntry> & { id: string }, currentTime: number, duration: number): void;
  export function clearHistory(): void;
  export function toggleLikedVideo(video: HistoryEntry): boolean;
  export function isVideoLiked(id: string): boolean;
  export function toggleSubscription(channel: SubscriptionEntry): boolean;
  export function isSubscribed(channelId: string): boolean;
  export function subscribeLibrary(listener: (data: LibraryData) => void): () => void;
  ```

- [ ] **Step 1: Write test in `puretube_web/src/services/libraryStore.test.ts`**

```typescript
import { test, expect, beforeEach } from 'bun:test';
import { getLibraryData, recordHistoryProgress, toggleLikedVideo, isVideoLiked, toggleSubscription, isSubscribed, clearHistory } from './libraryStore';

beforeEach(() => {
  clearHistory();
});

test('records history progress and clamps threshold > 95%', () => {
  recordHistoryProgress({ id: 'v1', title: 'Video 1', author: 'A1', thumbnail: 't1.jpg' }, 100, 1000);
  expect(getLibraryData().history[0].progressPercent).toBe(10);

  // When > 95% threshold (Review Focus 4)
  recordHistoryProgress({ id: 'v1', title: 'Video 1', author: 'A1', thumbnail: 't1.jpg' }, 980, 1000);
  expect(getLibraryData().history[0].currentTime).toBe(0); // Resets for next watch
});

test('toggles liked video and subscription', () => {
  expect(isVideoLiked('v1')).toBe(false);
  toggleLikedVideo({ id: 'v1', title: 'Video 1', author: 'A1', thumbnail: 't1.jpg', duration: '10:00', progressPercent: 0, currentTime: 0, durationSeconds: 600, watchedAt: Date.now() });
  expect(isVideoLiked('v1')).toBe(true);

  expect(isSubscribed('ch1')).toBe(false);
  toggleSubscription({ channelId: 'ch1', channelName: 'Channel 1', avatar: 'c.jpg', subscribedAt: Date.now() });
  expect(isSubscribed('ch1')).toBe(true);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test src/services/libraryStore.test.ts`
Expected: FAIL with "Cannot find module './libraryStore'"

- [ ] **Step 3: Implement `src/services/libraryStore.ts`**

- Lưu trữ trong `localStorage.getItem('puretube_library_v1')`.
- Bọc `try-catch` khi parse JSON (Review Focus 3).
- Xử lý mốc > 95% reset `currentTime = 0` (Review Focus 4).
- Cung cấp Pub/Sub listener cập nhật UI tức thì.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test src/services/libraryStore.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/services/libraryStore.ts puretube_web/src/services/libraryStore.test.ts
git commit -m "feat(library): implement privacy-first local library store"
```

---

### Task 5: Library & History Views (`HistoryPage.tsx`, `SubscriptionsPage.tsx`)

**Files:**
- Create: `puretube_web/src/components/Library/HistoryPage.tsx`
- Create: `puretube_web/src/components/Library/SubscriptionsPage.tsx`
- Modify: `puretube_web/src/components/Sidebar/Sidebar.tsx`
- Modify: `puretube_web/src/App.tsx`

**Interfaces:**
- Consumes: `libraryStore.ts`
- Produces: Màn hình "Video đã xem" (`view === 'history'`) và "Kênh đăng ký" (`view === 'subscriptions'`).

- [ ] **Step 1: Implement `HistoryPage.tsx`**

- Danh sách video đã xem sắp xếp thời gian mới nhất.
- Mỗi card có thanh tiến trình màu đỏ ở đáy thumbnail (`height: 4px; width: ${progressPercent}%`).
- Nút "Xóa tất cả nhật ký xem".

- [ ] **Step 2: Implement `SubscriptionsPage.tsx`**

- Hiển thị danh sách kênh đã theo dõi (avatar tròn + tên kênh + nút Đã đăng ký).
- Lưới các video gần đây từ các kênh đã đăng ký.

- [ ] **Step 3: Connect Sidebar & App.tsx**

- Bấm "Video đã xem" ở Sidebar $\rightarrow$ chuyển `view = 'history'`.
- Bấm "Đăng ký" ở Sidebar $\rightarrow$ chuyển `view = 'subscriptions'`.
- Tích hợp cả 2 trang vào Keep-Alive Viewport của `App.tsx`.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Library/HistoryPage.tsx puretube_web/src/components/Library/SubscriptionsPage.tsx puretube_web/src/components/Sidebar/Sidebar.tsx puretube_web/src/App.tsx
git commit -m "feat(library): add history and subscriptions views with sidebar integration"
```

---

### Task 6: Dedicated Channel Page (`ChannelPage.tsx`)

**Files:**
- Create: `puretube_web/src/components/Channel/ChannelPage.tsx`
- Create: `puretube_web/src/styles/channel.css`
- Modify: `puretube_web/src/App.tsx`
- Modify: `puretube_web/src/components/Watch/VideoMetadata.tsx`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`

**Interfaces:**
- Consumes: `GET /api/channel?id=:channelId`
- Produces: `<ChannelPage channelId={...} />`

- [ ] **Step 1: Create `src/styles/channel.css`**

- Định dạng Banner 16:9 rộng, Avatar tròn 128px, hàng tiêu đề tên kênh + nút Đăng ký, tabs bar ("Video", "Giới thiệu").

- [ ] **Step 2: Implement `src/components/Channel/ChannelPage.tsx`**

- Fetch dữ liệu từ `/api/channel?id={channelId}`.
- Tab "Video": hiển thị `<VideoGrid videos={channelData.videos} />`.
- Tab "Giới thiệu": hiển thị mô tả, thống kê lượt xem, ngày tham gia.
- Nút "Đăng ký" liên kết trực tiếp với `toggleSubscription` của `libraryStore`.

- [ ] **Step 3: Update `App.tsx` & Links to Channel**

- Thêm view `'channel'` vào Keep-Alive Viewport.
- Bấm vào tên/avatar kênh trong `VideoCard.tsx` và `VideoMetadata.tsx` sẽ điều hướng đến kênh đó.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Channel/ChannelPage.tsx puretube_web/src/styles/channel.css puretube_web/src/App.tsx puretube_web/src/components/Watch/VideoMetadata.tsx puretube_web/src/components/Feed/VideoCard.tsx
git commit -m "feat(channel): add dedicated channel page with banner and video tabs"
```

---

### Task 7: Dedicated Vertical Shorts Feed (`ShortsPage.tsx`)

**Files:**
- Create: `puretube_web/src/components/Shorts/ShortsPage.tsx`
- Create: `puretube_web/src/styles/shorts.css`
- Modify: `puretube_web/src/App.tsx`

**Interfaces:**
- Consumes: `GET /api/shorts`
- Produces: `<ShortsPage />`

- [ ] **Step 1: Create `src/styles/shorts.css`**

- Khung phát tỉ lệ 9:16 (`max-width: 420px; aspect-ratio: 9/16; border-radius: 16px;`).
- Cột nút tương tác dọc bên phải (Like, Dislike, Comment, Share).
- Overlay thông tin: Tiêu đề video ngắn, tên kênh + nút Subscribe.

- [ ] **Step 2: Implement `src/components/Shorts/ShortsPage.tsx`**

- State: `shortsList: VideoItem[]`, `currentIndex: number`.
- Lắng nghe:
  - Phím mũi tên `ArrowDown` $\rightarrow$ `currentIndex + 1` (debounce 300ms, Review Focus 5).
  - Phím mũi tên `ArrowUp` $\rightarrow$ `currentIndex - 1`.
  - Sự kiện cuộn chuột `wheel` với threshold deltaY > 50 $\rightarrow$ chuyển bài.
- Sử dụng thẻ `<video>` tự động phát và lặp lại (`loop`).

- [ ] **Step 3: Connect Sidebar "Shorts" to `ShortsPage` in `App.tsx`**

- Bấm "Shorts" ở Sidebar $\rightarrow$ chuyển `view = 'shorts'`.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Shorts/ShortsPage.tsx puretube_web/src/styles/shorts.css puretube_web/src/App.tsx
git commit -m "feat(shorts): implement dedicated 9:16 vertical shorts feed"
```

---

### Task 8: Full Integration & Browser End-to-End Verification

**Files:**
- Test: `puretube_web/api.test.ts`
- Test: `puretube_web/src/services/libraryStore.test.ts`

- [ ] **Step 1: Run complete test suite**

Run: `cd puretube_web && bun test`
Expected: 100% tests pass.

- [ ] **Step 2: Build UI for production**

Run: `cd puretube_web && bun run build:ui`
Expected: Build thành công không có cảnh báo/lỗi.

- [ ] **Step 3: Playwright Live Verification**

Chạy kịch bản kiểm tra:
1. Mở video $\rightarrow$ Bật nút `[CC]` $\rightarrow$ Phụ đề hiển thị trên màn hình.
2. Ambient Mode $\rightarrow$ Canvas ánh sáng nền hoạt động quanh player.
3. Xem video 15s $\rightarrow$ Bấm "Video đã xem" $\rightarrow$ Video xuất hiện kèm thanh tiến trình đỏ.
4. Bấm vào kênh tác giả $\rightarrow$ Mở ChannelPage với banner và video.
5. Bấm "Shorts" $\rightarrow$ Mở màn hình video dọc 9:16, chuyển bài bằng phím mũi tên.

- [ ] **Step 4: Commit**

```bash
git add .
git commit -m "chore: complete full youtube experience expansion integration"
```
