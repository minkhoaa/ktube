# Hoàn Thiện Bộ Tính Năng Trình Phát Video P0 & P1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hoàn thiện 5 tính năng còn thiếu / khiếm khuyết của Video Player trong `puretube_web`: Autoplay đếm ngược 5 giây, Resume vị trí đã xem, Chế độ rạp chiếu phim (Theater Mode), Phụ đề thực tế (CC) bóc tách cues, Vòng lặp (Loop) & Nút tua $\pm 10$s trên thanh điều khiển.

**Architecture:** Sử dụng kiến trúc Store tập trung (`store.ts` và `libraryStore.ts`) để đồng bộ trạng thái giữa `WatchPage`, `PersistentPlayer`, `CustomPlayer` và `Controls`; nâng cấp backend `server.ts` để nạp và parse phụ đề XML từ YouTube; xây dựng component `<AutoplayOverlay />` với bộ đếm ngược SVG 5 giây chuẩn YouTube.

**Tech Stack:** Bun, Express, YouTube.js (InnerTube), Hls.js, Preact, TypeScript, CSS Variables.

**Spec:** `docs/superpowers/specs/2026-10-23-video-player-p0-p1-enhancements-design.md`

## Global Constraints

- Không làm vỡ cơ chế DOM Reparenting (Persistent Player không bao giờ bị remount khi chuyển trang hoặc đổi chế độ rạp chiếu phim).
- Toàn bộ test suite `bun test` trong `puretube_web` phải PASS 100%.
- Giữ vững nguyên tắc bảo mật và quyền riêng tư: Lưu trữ lịch sử/tiến độ trên LocalStorage của người dùng, không phụ thuộc tài khoản Google.
- Không đưa bất kỳ mã quảng cáo hay tracking nào vào ứng dụng (giữ sạch 100% no-ads).

## Review Focus

1. **Autoplay khi hết video:** Khi video kết thúc (`ended`), nếu có video tiếp theo, popup đếm ngược 5s phải xuất hiện; nếu người dùng bấm "Hủy", video dừng lại tại giây cuối và không tự nhảy bài.
2. **Khôi phục vị trí xem (Resume):** Mở video đã xem dở dang (ví dụ xem đến phút 02:30 của video 10 phút) phải tự động seek đến đúng phút 02:30; nếu đã xem $>95\%$ thời lượng, phải bắt đầu từ 0:00.
3. **Chế độ rạp chiếu phim (Theater Mode):** Bấm nút trên Controls hoặc phím `t` phải mở rộng player ra 100% chiều ngang màn hình, đẩy cột video đề xuất xuống dưới; bấm lần nữa quay lại bố cục 2 cột ban đầu.
4. **Phụ đề (CC):** Khi bật CC, text phụ đề phải xuất hiện chính xác theo từng mốc thời gian, ký tự tiếng Việt có dấu và các ký tự đặc biệt (`&`, `"`, `'`) không bị lỗi font hay mã HTML.
5. **Nút tua $\pm 10$s & Loop:** Bấm nút tua lùi/tiến 10s trên Controls cập nhật thời gian tức thì; bật Loop trong menu Cài đặt thì khi hết video tự động phát lại từ đầu mà không kích hoạt Autoplay.

---

### Task 1: Backend Closed Captions (CC) XML Parser & Cues API

**Files:**
- Modify: `puretube_web/server.ts:346-375`
- Test: `puretube_web/api.test.ts`

**Interfaces:**
- Consumes: YouTube caption track URL (`t.base_url`) từ `info.captions?.caption_tracks`
- Produces: `GET /api/captions?v=:videoId&lang=:langCode` trả về:
  ```typescript
  {
    availableLanguages: Array<{ code: string; name: string; url: string }>;
    selectedLanguage: string;
    cues: Array<{ start: number; end: number; text: string }>;
  }
  ```

- [ ] **Step 1: Viết test kiểm tra endpoint `/api/captions` trả về cues thực tế**

Mở `puretube_web/api.test.ts`, cập nhật test case cho captions để kiểm tra mảng `cues` không rỗng và chứa các thuộc tính `start`, `end`, `text`:

```typescript
it('GET /api/captions returns available languages and parsed cues', async () => {
  const res = await fetch(`http://localhost:${testPort}/api/captions?v=dQw4w9WgXcQ`);
  expect(res.status).toBe(200);
  const data = await res.json();
  expect(Array.isArray(data.availableLanguages)).toBe(true);
  expect(Array.isArray(data.cues)).toBe(true);
  if (data.cues.length > 0) {
    expect(typeof data.cues[0].start).toBe('number');
    expect(typeof data.cues[0].end).toBe('number');
    expect(typeof data.cues[0].text).toBe('string');
  }
});
```

- [ ] **Step 2: Chạy test để xác nhận hiện trạng trả về `cues: []`**

Run: `cd puretube_web && bun test api.test.ts`  
Expected: Test pass nếu chỉ kiểm tra isArray, nhưng cần đảm bảo cues được nạp thật.

- [ ] **Step 3: Triển khai logic fetch và parse XML subtitle cues trong `server.ts`**

Trong `puretube_web/server.ts`, thay thế hàm xử lý `GET /api/captions`:
1. Nhận query params `v` (videoId) và `lang` (tùy chọn, mặc định lấy track đầu tiên hoặc tiếng Việt / tiếng Anh).
2. Kiểm tra cache `captionsCache.get(`${videoId}:${requestedLang}`)`.
3. Fetch URL `track.base_url` từ YouTube.
4. Parse nội dung XML:
   - Dùng regex bóc tách `<text start="([\d\.]+)" dur="([\d\.]+)">([^<]+)<\/text>`
   - Decode ký tự HTML: `&amp;` $\to$ `&`, `&#39;` $\to$ `'`, `&quot;` $\to$ `"`, `&lt;` $\to$ `<`, `&gt;` $\to$ `>`.
   - Tính toán `end = start + dur`.
5. Lưu vào LRU cache và trả về JSON.

- [ ] **Step 4: Chạy lại test suite để kiểm tra**

Run: `cd puretube_web && bun test api.test.ts`  
Expected: PASS 100%.

---

### Task 2: Cập Nhật Global Store & Resume Playback Helper

**Files:**
- Modify: `puretube_web/src/services/store.ts`
- Modify: `puretube_web/src/services/libraryStore.ts`
- Modify: `puretube_web/src/services/store.test.ts`
- Modify: `puretube_web/src/services/libraryStore.test.ts`

**Interfaces:**
- `store.ts`:
  - `PlayerState.isTheater: boolean`
  - `PlayerState.isLoop: boolean`
  - `PlayerState.nextVideo: ActiveVideo | null`
  - `toggleTheater(): void`
  - `toggleLoop(): void`
  - `setNextVideo(video: ActiveVideo | null): void`
- `libraryStore.ts`:
  - `getResumeTime(videoId: string): number`

- [ ] **Step 1: Viết test cho `getResumeTime` và các store actions mới**

Trong `puretube_web/src/services/libraryStore.test.ts`:
```typescript
test('getResumeTime returns saved time when < 95% and > 5s', () => {
  recordHistoryProgress({ id: 'test-resume' }, 120, 600); // 20%
  expect(getResumeTime('test-resume')).toBe(120);

  recordHistoryProgress({ id: 'test-almost-done' }, 580, 600); // > 95%
  expect(getResumeTime('test-almost-done')).toBe(0);
});
```

Trong `puretube_web/src/services/store.test.ts`:
```typescript
test('toggleTheater and toggleLoop update playerState', () => {
  expect(getAppState().playerState.isTheater).toBe(false);
  toggleTheater();
  expect(getAppState().playerState.isTheater).toBe(true);

  expect(getAppState().playerState.isLoop).toBe(false);
  toggleLoop();
  expect(getAppState().playerState.isLoop).toBe(true);
});
```

- [ ] **Step 2: Chạy test để xác nhận fail**

Run: `cd puretube_web && bun test src/services/store.test.ts src/services/libraryStore.test.ts`  
Expected: FAIL (functions not defined).

- [ ] **Step 3: Triển khai các hàm trong `store.ts` và `libraryStore.ts`**

1. Trong `puretube_web/src/services/store.ts`:
   - Bổ sung `isTheater`, `isLoop`, `nextVideo` vào `PlayerState` và `defaultPlayerState`.
   - Export các hàm `toggleTheater()`, `toggleLoop()`, `setNextVideo()`.
2. Trong `puretube_web/src/services/libraryStore.ts`:
   - Export hàm `getResumeTime(videoId: string): number`: tìm `history.find(h => h.id === videoId)`, nếu có và `progressPercent < 95` và `currentTime > 5`, trả về `currentTime`, ngược lại trả về `0`.

- [ ] **Step 4: Chạy lại test để xác nhận pass**

Run: `cd puretube_web && bun test src/services/store.test.ts src/services/libraryStore.test.ts`  
Expected: PASS 100%.

---

### Task 3: Tích Hợp Resume Playback & Captions Language Switching

**Files:**
- Modify: `puretube_web/src/hooks/useHls.ts`
- Modify: `puretube_web/src/hooks/useCaptions.ts`

**Interfaces:**
- `useHls.ts`: Đọc `getResumeTime(videoId)` khi media gắn kết và tự động seek
- `useCaptions.ts`: Nhận `langCode` trong `setLanguage` và fetch `/api/captions?v=...&lang=...`

- [ ] **Step 1: Cập nhật `useHls.ts` để tự động seek đến vị trí đã lưu**

1. Import `getResumeTime` từ `../services/libraryStore`.
2. Trong listener `Hls.Events.MANIFEST_PARSED` (hoặc `loadedmetadata`):
   ```typescript
   const resumeTime = getResumeTime(videoId);
   if (resumeTime > 5) {
     video.currentTime = resumeTime;
   }
   ```

- [ ] **Step 2: Cập nhật `useCaptions.ts` để nạp đúng cues khi đổi ngôn ngữ**

1. Khi `setLanguage(langCode)` được gọi:
   - Nếu `langCode === null`: xóa `cues` và `currentCueText`.
   - Nếu có `langCode`: fetch `/api/captions?v=${videoId}&lang=${langCode}`, cập nhật mảng `cues`.
2. Cập nhật `currentCueText` theo `video.currentTime` trong `timeupdate`.

- [ ] **Step 3: Kiểm tra tính ổn định qua build**

Run: `cd puretube_web && bun run build:ui`  
Expected: Build thành công không có lỗi type.

---

### Task 4: Nâng Cấp Giao Diện Controls (Nút Tua $\pm 10$s, Loop, Next & Theater)

**Files:**
- Modify: `puretube_web/src/components/Player/Controls.tsx`
- Modify: `puretube_web/src/components/Player/Controls.css`
- Modify: `puretube_web/src/components/Player/SettingsMenu.tsx`
- Modify: `puretube_web/src/components/Player/CustomPlayer.tsx`
- Modify: `puretube_web/src/components/Player/PersistentPlayer.tsx`

**Interfaces:**
- `Controls.tsx`:
  - Thêm props `onSeekRelative: (offset: number) => void`
  - Thêm props `isLoop: boolean`
  - Nút tua lùi 10s: SVG icon mũi tên tròn ngược kèm số 10
  - Nút tua tiến 10s: SVG icon mũi tên tròn xuôi kèm số 10
- `SettingsMenu.tsx`:
  - Thêm mục "Lặp lại (Loop)" kèm trạng thái Bật / Tắt

- [ ] **Step 1: Thêm 2 nút tua $\pm 10$s vào `Controls.tsx`**

1. Thêm 2 button tua $\pm 10$s bên cạnh nút Play:
   - Nút tua lùi: gọi `onSeekRelative(-10)`, title="Tua lùi 10 giây (j)"
   - Nút tua tiến: gọi `onSeekRelative(10)`, title="Tua tiến 10 giây (l)"
2. Thêm CSS cho nút tua để canh chỉnh icon 22x22px hài hòa với thanh controls.

- [ ] **Step 2: Bổ sung tùy chọn Loop vào `SettingsMenu.tsx`**

1. Nhận props `isLoop: boolean`, `onToggleLoop: () => void`.
2. Hiển thị dòng "Lặp lại video" kèm chữ "Bật" hoặc "Tắt" trên trang cài đặt chính.

- [ ] **Step 3: Kết nối Loop & Nút tua trong `CustomPlayer.tsx`**

1. Gán `video.loop = isLoop`.
2. Truyền hàm `seekRelative = (offset) => { video.currentTime = Math.max(0, Math.min(video.duration, video.currentTime + offset)); }`.
3. Bổ sung phím tắt `Shift + N` gọi `onNext()`.

- [ ] **Step 4: Kiểm tra build giao diện**

Run: `cd puretube_web && bun run build:ui`  
Expected: Clean build, 0 lỗi TypeScript.

---

### Task 5: Triển Khai Autoplay 5s Countdown Overlay

**Files:**
- Create: `puretube_web/src/components/Player/AutoplayOverlay.tsx`
- Create: `puretube_web/src/components/Player/AutoplayOverlay.css`
- Modify: `puretube_web/src/components/Player/CustomPlayer.tsx`
- Modify: `puretube_web/src/components/Watch/WatchPage.tsx`
- Modify: `puretube_web/src/components/Watch/RelatedVideos.tsx`

**Interfaces:**
- `<AutoplayOverlay />`:
  - Props: `nextVideo: ActiveVideo; onPlayNow: () => void; onCancel: () => void;`
  - Đồng hồ đếm ngược SVG đường tròn (stroke-dashoffset animation 5 giây).
  - Tự động gọi `onPlayNow()` khi hết 5 giây.

- [ ] **Step 1: Tạo component `<AutoplayOverlay />` và CSS**

Tạo `AutoplayOverlay.tsx`:
- Render vòng tròn SVG đếm ngược (`r="24"`, `stroke-dasharray="150.796"`).
- Đếm ngược từ 5 về 0 mỗi giây qua `setInterval`.
- Hiển thị card video tiếp theo gồm thumbnail, tiêu đề.
- 2 nút: "HỦY" (gọi `onCancel`) và "PHÁT NGAY" (gọi `onPlayNow`).

Tạo `AutoplayOverlay.css`:
- Overlay nền đen mờ `rgba(0,0,0,0.85)` bao phủ khung video.
- Thiết kế chuẩn Material Design của YouTube.

- [ ] **Step 2: Lắng nghe sự kiện `ended` trong `CustomPlayer.tsx`**

1. Bắt sự kiện `video.addEventListener('ended', onVideoEnded)`.
2. Nếu `isLoop` đang bật: `video.currentTime = 0; video.play();`.
3. Nếu `isLoop` tắt và có `nextVideo`:
   - Kích hoạt state `showAutoplayCountdown = true`.
4. Nếu người dùng chọn "Phát ngay" hoặc hết 5s: gọi `onNext()`.
5. Nếu người dùng chọn "Hủy": set `showAutoplayCountdown = false`.

- [ ] **Step 3: Cập nhật `nextVideo` từ `RelatedVideos.tsx` vào Global Store**

Trong `RelatedVideos.tsx`:
- Khi nạp danh sách video liên quan và lọc bỏ video hiện tại, nếu `filtered.length > 0`:
  `setNextVideo({ id: filtered[0].id, title: filtered[0].title, author: filtered[0].author, thumbnail: filtered[0].thumbnail })`.

- [ ] **Step 4: Kiểm tra build giao diện**

Run: `cd puretube_web && bun run build:ui`  
Expected: Clean build thành công.

---

### Task 6: Kích Hoạt Đồng Bộ Chế Độ Rạp Chiếu Phim (Theater Mode)

**Files:**
- Modify: `puretube_web/src/components/Player/PersistentPlayer.tsx`
- Modify: `puretube_web/src/components/Watch/WatchPage.tsx`
- Modify: `puretube_web/src/components/Watch/WatchPage.css`

**Interfaces:**
- `PersistentPlayer.tsx` đọc `isTheater` từ store và truyền vào `CustomPlayer`
- `WatchPage.tsx` đọc `isTheater` từ store để render container `.theater-top-player`

- [ ] **Step 1: Kết nối `isTheater` trong `PersistentPlayer.tsx`**

1. Đọc `playerState.isTheater` từ `state`.
2. Truyền `isTheater={playerState.isTheater}` và `onToggleTheater={toggleTheater}` vào `<CustomPlayer />`.
3. Truyền `onNext={handleNext}` vào `<CustomPlayer />`.

- [ ] **Step 2: Đồng bộ layout trong `WatchPage.tsx`**

1. Thay thế `useState(false)` cục bộ bằng `playerState.isTheater` từ `store.ts`.
2. Khi `isTheater === true`: render `#player-dock-slot` vào `.theater-top-player`.
3. Khi `isTheater === false`: render `#player-dock-slot` vào `.watch-primary-col`.
4. Gửi sự kiện `window.dispatchEvent(new CustomEvent('redock-player'))` khi `isTheater` đổi trạng thái để PersistentPlayer di chuyển mượt mà.

- [ ] **Step 3: Kiểm tra toàn diện toàn bộ test suites**

Run: `cd puretube_web && bun test`  
Expected: 100% tests PASS across all test suites.

- [ ] **Step 4: Build bản UI production**

Run: `cd puretube_web && bun run build:ui`  
Expected: Build thành công, không có cảnh báo hoặc lỗi.
