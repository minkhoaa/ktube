# YouTube-Grade Frontend Architecture Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Chuyển đổi toàn diện frontend của `puretube_web` sang kiến trúc chuẩn YouTube: Persistent Root Player & Miniplayer xuyên trang (phát liên tục không ngắt), DOM Recycling / Keep-Alive Router (0ms phản hồi và giữ vị trí cuộn), Continuation Pattern cho Infinite Scroll & Comments, Centralized Thumbnail Observer, cùng trọn bộ giao diện YouTube (Navbar Autocomplete, Watch Page 2 cột, Filter Chips).

**Architecture:** 
1. Core Platform: Global State Store quản lý `activeVideo` và `playerState`. Trình phát video được đưa lên root `App.tsx` (`<PersistentPlayer />`) tự động chuyển đổi giữa khung Docked trong WatchPage và Miniplayer nổi ở góc dưới khi duyệt Feed/Search mà thẻ `<video>` và Hls.js không bao giờ bị re-mount.
2. DOM Recycling: Bố cục 3 trang (`feed`, `search`, `watch`) được giữ nguyên trong DOM dưới dạng Keep-Alive Container (`display: block / none`), lưu và phục hồi chính xác vị trí cuộn chuột.
3. Data & Observers: Bổ sung 2 endpoint backend (`/api/suggestions` và `/api/comments`). Chuẩn hóa mọi danh sách vô tận và tải trễ bằng `<ContinuationItem />` (`IntersectionObserver`), kèm Singleton Image Observer cho toàn bộ thumbnails.
4. Full UI: Nâng cấp Top Navbar (Autocomplete real-time, phím mũi tên), Feed Page (Filter Chips bar, 3-4 cột), Watch Page (Bố cục 2 cột, Description rút gọn, Comments lazy-load, Related sidebar).

**Tech Stack:** Bun, Express, Preact, Vite, TypeScript, Hls.js, YouTube.js (InnerTube).

**Spec:** `docs/superpowers/specs/2026-10-22-youtube-architecture-frontend-design.md`

## Global Constraints
- Nền tảng: Chạy trong thư mục `puretube_web/` với Bun và Vite.
- Tuyệt đối không dùng Shadow DOM cho các UI component; toàn bộ dùng Light DOM + BEM/scoped CSS variables.
- Tuyệt đối không để xảy ra ngắt luồng phát (audio/video cut) khi chuyển view giữa Watch và Feed/Search.
- Giữ nguyên toàn bộ tính năng backend đã tối ưu trước đó: LRU Cache (`cache.ts`), Zero-Buffering stream piping (`server.ts`), Tự động lồng tiếng Tiếng Việt (`DEFAULT=YES`), và VisionOS client.

## Review Focus
1. **Closing Miniplayer mid-playback**: Khi người dùng bấm nút $\times$ trên Miniplayer, instance Hls.js phải detach và destroy ngay lập tức, video paused, tránh tình trạng âm thanh ma (phantom audio) tiếp tục phát ngầm.
2. **Fast Route Thrashing**: Người dùng bấm liên tục và nhanh giữa Logo, Search và Watch: trạng thái Keep-Alive `display` không được desync hoặc gây trùng lặp thẻ video.
3. **Continuation Token Exhaustion / Error**: Khi API comments hoặc feed hết token (hoặc gặp lỗi mạng), `ContinuationItem` phải ngắt observer cleanly, không gửi request vô tận (infinite loop).
4. **Autocomplete Race Conditions**: Người dùng gõ "lofi" rồi đổi sang "rock": nếu response của "lofi" về sau, dropdown không được ghi đè kết quả của "rock" (dùng request ID hoặc so khớp query hiện tại).
5. **Scroll Restoration Integrity**: Khi quay lại Feed, `window.scrollTo` phải được gọi sau khi `display: block` có hiệu lực và clamp an toàn với chiều cao DOM thực tế.

---

### Task 1: Backend BFF Endpoints (`/api/suggestions` & `/api/comments`)

**Files:**
- Modify: `puretube_web/server.ts`
- Modify: `puretube_web/api.test.ts`

**Interfaces:**
- Produces: 
  - `GET /api/suggestions?q=:query` $\rightarrow$ `{ suggestions: string[] }`
  - `GET /api/comments?v=:videoId&token=:token?` $\rightarrow$ `{ commentsCount: string, comments: CommentItem[], continuationToken: string | null }`

- [ ] **Step 1: Write failing tests in `puretube_web/api.test.ts` for suggestions and comments**

```typescript
test('GET /api/suggestions returns search queries', async () => {
  const res = await fetch('http://localhost:3000/api/suggestions?q=lofi');
  expect(res.status).toBe(200);
  const data = await res.json();
  expect(Array.isArray(data.suggestions)).toBe(true);
  expect(data.suggestions.length).toBeGreaterThan(0);
});

test('GET /api/comments returns video comments list', async () => {
  // Never Gonna Give You Up video id: dQw4w9WgXcQ
  const res = await fetch('http://localhost:3000/api/comments?v=dQw4w9WgXcQ');
  expect(res.status).toBe(200);
  const data = await res.json();
  expect(Array.isArray(data.comments)).toBe(true);
  expect(data.comments.length).toBeGreaterThan(0);
  expect(data.comments[0]).toHaveProperty('author');
  expect(data.comments[0]).toHaveProperty('content');
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test api.test.ts`
Expected: FAIL with 404 Not Found for `/api/suggestions` and `/api/comments`

- [ ] **Step 3: Implement `/api/suggestions` and `/api/comments` in `puretube_web/server.ts`**

Trong `server.ts`:
1. Thêm bộ đệm LRU cache `suggestionsCache = new MemoryCache<string[]>(200)` (TTL 15 phút).
2. Endpoint `app.get('/api/suggestions', async (req, res) => ...)`:
   - Đọc `q = req.query.q as string`. Nếu rỗng trả về `{ suggestions: [] }`.
   - Kiểm tra cache. Nếu miss: gọi `yt.getSearchSuggestions(q)` từ YouTube.js InnerTube, lưu cache và trả về `{ suggestions }`.
3. Endpoint `app.get('/api/comments', async (req, res) => ...)`:
   - Đọc `v = req.query.v as string`, `token = req.query.token as string`.
   - Gọi `yt.getComments(v, token ? token : undefined)`.
   - Chuẩn hóa payload trả về: `{ commentsCount: commentsData.header?.count?.text || '', comments: mappedComments, continuationToken: commentsData.continuation || null }`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test api.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/server.ts puretube_web/api.test.ts
git commit -m "feat(api): add suggestions and comments endpoints"
```

---

### Task 2: Global State Store & Event Notification (`src/services/store.ts`)

**Files:**
- Create: `puretube_web/src/services/store.ts`
- Create: `puretube_web/src/services/store.test.ts`

**Interfaces:**
- Produces:
  ```typescript
  export interface ActiveVideo {
    id: string;
    title: string;
    author: string;
    thumbnail: string;
  }

  export interface PlayerState {
    mode: 'docked' | 'miniplayer' | 'hidden';
    isPlaying: boolean;
    currentTime: number;
    duration: number;
    volume: number;
    isMuted: boolean;
    activeAudioTrack: string;
    availableAudioTracks: Array<{ id: string; label: string; language: string }>;
  }

  export interface AppState {
    view: 'feed' | 'search' | 'watch';
    activeVideo: ActiveVideo | null;
    playerState: PlayerState;
    searchQuery: string;
    scrollPositions: { feed: number; search: number };
  }

  export function getAppState(): AppState;
  export function setAppState(partial: Partial<AppState>): void;
  export function subscribeAppState(listener: (state: AppState) => void): () => void;
  export function updatePlayerState(partial: Partial<PlayerState>): void;
  export function setView(view: 'feed' | 'search' | 'watch'): void;
  export function playVideo(video: ActiveVideo): void;
  export function closePlayer(): void;
  ```

- [ ] **Step 1: Write test in `puretube_web/src/services/store.test.ts`**

```typescript
import { test, expect } from 'bun:test';
import { getAppState, setAppState, subscribeAppState, playVideo, closePlayer, setView } from './store';

test('store manages view, activeVideo, and notifies subscribers', () => {
  let notifiedState = null;
  const unsub = subscribeAppState((s) => { notifiedState = s; });

  setView('search');
  expect(getAppState().view).toBe('search');
  expect(notifiedState?.view).toBe('search');

  playVideo({ id: 'test1234', title: 'Test Video', author: 'Test Author', thumbnail: 'test.jpg' });
  expect(getAppState().activeVideo?.id).toBe('test1234');
  expect(getAppState().playerState.mode).toBe('docked');
  expect(getAppState().view).toBe('watch');

  setView('feed');
  expect(getAppState().view).toBe('feed');
  expect(getAppState().playerState.mode).toBe('miniplayer');

  closePlayer();
  expect(getAppState().activeVideo).toBeNull();
  expect(getAppState().playerState.mode).toBe('hidden');

  unsub();
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test src/services/store.test.ts`
Expected: FAIL with "Cannot find module './store'"

- [ ] **Step 3: Implement `src/services/store.ts`**

Tạo module quản lý trạng thái Reactive nhẹ (Pub/Sub pattern):
- `state: AppState` lưu trữ giá trị mặc định (`view: 'feed'`, `activeVideo: null`, `playerState: { mode: 'hidden', isPlaying: false, ... }`, `scrollPositions: { feed: 0, search: 0 }`).
- Danh sách listeners: `Set<(state: AppState) => void>`.
- `playVideo(video)`: Cập nhật `activeVideo = video`, `playerState.mode = 'docked'`, `view = 'watch'`, gọi listeners.
- `setView(newView)`: Nếu `newView !== 'watch'` và `activeVideo !== null`, chuyển `playerState.mode = 'miniplayer'`; ngược lại nếu `newView === 'watch'`, chuyển `playerState.mode = 'docked'`.
- `closePlayer()`: Gán `activeVideo = null`, `playerState.mode = 'hidden'`, `playerState.isPlaying = false`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test src/services/store.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/services/store.ts puretube_web/src/services/store.test.ts
git commit -m "feat(store): add reactive application and player state store"
```

---

### Task 3: Persistent Root Player & Miniplayer (`src/components/Player/PersistentPlayer.tsx`)

**Files:**
- Create: `puretube_web/src/components/Player/PersistentPlayer.tsx`
- Create: `puretube_web/src/styles/player.css`
- Modify: `puretube_web/src/components/Watch/WatchPage.tsx` (loại bỏ player cục bộ cũ)

**Interfaces:**
- Consumes: `getAppState()`, `updatePlayerState()`, `closePlayer()`, `setView()` từ `src/services/store.ts`.
- Produces: `<PersistentPlayer />` component.

- [ ] **Step 1: Create `src/styles/player.css` với CSS cho cả Docked mode và Miniplayer mode**

```css
/* Container chung của Persistent Player */
.persistent-player-container {
  transition: all 0.25s cubic-bezier(0.4, 0, 0.2, 1);
}

/* Chế độ Docked (Nằm trong trang Watch) */
.persistent-player-container.mode-docked {
  position: relative;
  width: 100%;
  aspect-ratio: 16 / 9;
  border-radius: 12px;
  overflow: hidden;
  background: #000;
  box-shadow: 0 4px 20px rgba(0, 0, 0, 0.3);
}

/* Chế độ Miniplayer (Nổi góc dưới bên phải trên Desktop) */
.persistent-player-container.mode-miniplayer {
  position: fixed;
  bottom: 24px;
  right: 24px;
  width: 400px;
  height: 225px;
  border-radius: 12px;
  overflow: hidden;
  z-index: 1000;
  background: #0f0f0f;
  box-shadow: 0 8px 32px rgba(0, 0, 0, 0.6);
  border: 1px solid rgba(255, 255, 255, 0.1);
}

/* Thanh điều khiển trên Miniplayer */
.miniplayer-overlay-bar {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  height: 40px;
  background: linear-gradient(to bottom, rgba(0,0,0,0.8), transparent);
  display: flex;
  align-items: center;
  justify-content: flex-end;
  padding: 0 12px;
  gap: 8px;
  opacity: 0;
  transition: opacity 0.2s ease;
}
.persistent-player-container.mode-miniplayer:hover .miniplayer-overlay-bar {
  opacity: 1;
}

/* Responsive Mobile (< 656px) Miniplayer */
@media (max-width: 656px) {
  .persistent-player-container.mode-miniplayer {
    bottom: 56px; /* Cách mép dưới mobile navigation */
    right: 0;
    left: 0;
    width: 100%;
    height: 64px;
    border-radius: 0;
    display: flex;
    align-items: center;
    border-top: 1px solid rgba(255, 255, 255, 0.1);
  }
}
```

- [ ] **Step 2: Implement `<PersistentPlayer />` trong `puretube_web/src/components/Player/PersistentPlayer.tsx`**

1. Khởi tạo ref cho thẻ `<video ref={videoRef}>`.
2. Khởi tạo `Hls.js` instance gắn với `videoRef.current` **duy nhất 1 lần** (hoặc khi `activeVideo.id` thay đổi URL master manifest).
3. Đăng ký listener cập nhật `currentTime`, `duration`, `isPlaying` vào `updatePlayerState()`.
4. Bắt cờ `mode`:
   - Nếu `mode === 'hidden'`, ẩn container (`display: 'none'`).
   - Nếu `mode === 'miniplayer'`, render thêm overlay:
     - Nút Mở rộng ($\nearrow$): gọi `setView('watch')` để đưa người dùng trở lại WatchPage.
     - Nút Play/Pause nhanh.
     - Nút Đóng ($\times$): gọi `closePlayer()`, pause video và gọi `hls.destroy()`.
5. Đảm bảo âm thanh Tiếng Việt tự động chọn: kế thừa logic `hls.audioTracks` từ `VideoPlayer.tsx` cũ.

- [ ] **Step 3: Cập nhật `WatchPage.tsx` để có `.player-dock-slot` tiếp nhận Persistent Player**

Trong `WatchPage.tsx`:
- Bỏ component `<VideoPlayer />` cục bộ.
- Tạo một div rỗng `#player-dock-slot` có tỉ lệ 16:9 để giữ chỗ cho Player khi ở chế độ Docked.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Player/PersistentPlayer.tsx puretube_web/src/styles/player.css puretube_web/src/components/Watch/WatchPage.tsx
git commit -m "feat(player): implement persistent root player and floating miniplayer"
```

---

### Task 4: Keep-Alive DOM Recycling in `App.tsx`

**Files:**
- Modify: `puretube_web/src/App.tsx`
- Modify: `puretube_web/src/styles/base.css`

**Interfaces:**
- Consumes: `getAppState()`, `subscribeAppState()`, `setView()`, `playVideo()` từ `src/services/store.ts`.
- Consumes: `<PersistentPlayer />` từ `src/components/Player/PersistentPlayer.tsx`.

- [ ] **Step 1: Update `App.tsx` với cấu trúc Keep-Alive Viewport**

Thay thế cơ chế render điều kiện `{view === 'feed' && <FeedPage />}`:
```tsx
import { useState, useEffect, useRef } from 'preact/hooks';
import { getAppState, subscribeAppState, setView, playVideo } from './services/store';
import { PersistentPlayer } from './components/Player/PersistentPlayer';
// ... imports Navbar, Sidebar, FeedPage, SearchResults, WatchPage

export function App() {
  const [appState, setAppStateLocal] = useState(getAppState());
  const feedScrollRef = useRef<number>(0);
  const searchScrollRef = useRef<number>(0);

  useEffect(() => {
    return subscribeAppState((newState) => {
      setAppStateLocal({ ...newState });
    });
  }, []);

  // Xử lý lưu và phục hồi vị trí cuộn khi chuyển view
  const handleNavigate = (targetView: 'feed' | 'search' | 'watch') => {
    if (appState.view === 'feed') feedScrollRef.current = window.scrollY;
    if (appState.view === 'search') searchScrollRef.current = window.scrollY;

    setView(targetView);

    requestAnimationFrame(() => {
      if (targetView === 'feed') window.scrollTo({ top: feedScrollRef.current, behavior: 'instant' });
      else if (targetView === 'search') window.scrollTo({ top: searchScrollRef.current, behavior: 'instant' });
      else if (targetView === 'watch') window.scrollTo({ top: 0, behavior: 'instant' });
    });
  };

  return (
    <div className="app-container">
      <Navbar ... />
      <div className="main-layout">
        {appState.view !== 'watch' && <Sidebar ... />}
        <main className={`content-area ${appState.view === 'watch' ? 'watch-mode' : ''}`}>
          {/* Cấu trúc Keep-Alive: Giữ DOM của cả 3 trang */}
          <div className="page-slot feed-slot" style={{ display: appState.view === 'feed' ? 'block' : 'none' }}>
            <FeedPage onSelectVideo={(id, meta) => playVideo({ id, ...meta })} />
          </div>
          <div className="page-slot search-slot" style={{ display: appState.view === 'search' ? 'block' : 'none' }}>
            <SearchResults query={appState.searchQuery} onSelectVideo={(id, meta) => playVideo({ id, ...meta })} />
          </div>
          <div className="page-slot watch-slot" style={{ display: appState.view === 'watch' ? 'block' : 'none' }}>
            <WatchPage />
          </div>
        </main>
      </div>

      {/* Persistent Root Player nằm ở tầng cao nhất */}
      <PersistentPlayer />
    </div>
  );
}
```

- [ ] **Step 2: Cập nhật CSS positioning trong `base.css` để gắn Player vào Watch khi ở chế độ Docked**

Khi `appState.view === 'watch'`, CSS kích hoạt class `.in-watch-mode`, đưa `<PersistentPlayer />` nằm gọn gàng bên trong cột trái của `WatchPage`.

- [ ] **Step 3: Build & Kiểm tra không lỗi TypeScript**

Run: `cd puretube_web && bun run build:ui`
Expected: Build thành công không có lỗi cú pháp hoặc import.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/App.tsx puretube_web/src/styles/base.css
git commit -m "feat(router): implement keep-alive page recycling and root player mounting"
```

---

### Task 5: Continuation Pattern & Centralized Thumbnail Observer

**Files:**
- Create: `puretube_web/src/components/Common/ContinuationItem.tsx`
- Create: `puretube_web/src/services/imageObserver.ts`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`

**Interfaces:**
- Produces:
  - `<ContinuationItem token={string | null} onLoadMore={(token: string) => Promise<void>} />`
  - `thumbnailObserver.observe(imgElement)` / `thumbnailObserver.unobserve(imgElement)`

- [ ] **Step 1: Implement `src/services/imageObserver.ts`**

```typescript
export const thumbnailObserver = new IntersectionObserver(
  (entries) => {
    entries.forEach((entry) => {
      if (entry.isIntersecting) {
        const img = entry.target as HTMLImageElement;
        const realSrc = img.dataset.src;
        if (realSrc) {
          img.src = realSrc;
          img.classList.add('loaded');
          img.removeAttribute('data-src');
          thumbnailObserver.unobserve(img);
        }
      }
    });
  },
  { rootMargin: '300px' }
);
```

- [ ] **Step 2: Implement `<ContinuationItem />` trong `src/components/Common/ContinuationItem.tsx`**

- Nhận props: `token: string | null`, `onLoadMore: (token: string) => Promise<void>`, `hasMore?: boolean`.
- Gắn `IntersectionObserver` vào một div indicator spinner.
- Kiểm soát cờ `isLoading` để tránh kích hoạt nhiều request trùng lặp (debounce).
- Nếu `!token` hoặc `!hasMore`, render null và disconnect observer (thỏa mãn tiêu chí Review Focus số 3).

- [ ] **Step 3: Cập nhật `VideoCard.tsx` sử dụng Centralized Observer**

- Thumbnail ảnh chuyển sang dùng `<img data-src={thumbnail} className="yt-lazy-thumb" />`.
- `useEffect` gọi `thumbnailObserver.observe(imgRef.current)` và cleanup gọi `unobserve`.
- Giữ nguyên tính năng rê chuột tải trước `hoverPreload`.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Common/ContinuationItem.tsx puretube_web/src/services/imageObserver.ts puretube_web/src/components/Feed/VideoCard.tsx
git commit -m "feat(perf): add continuation item component and centralized thumbnail observer"
```

---

### Task 6: Top Navbar Upgrade (Autocomplete Dropdown & Voice UI)

**Files:**
- Modify: `puretube_web/src/components/Navbar/Navbar.tsx`
- Modify: `puretube_web/src/styles/navbar.css`

**Interfaces:**
- Consumes: `GET /api/suggestions?q=:query`

- [ ] **Step 1: Update `Navbar.tsx` với Autocomplete State & Keyboard Handling**

1. Thêm state: `suggestions: string[]`, `selectedIndex: number`, `showDropdown: boolean`.
2. Tạo hàm `fetchSuggestions(query)` với debounce 150ms và kiểm tra khớp query (thỏa mãn Review Focus số 4):
   - Lưu `lastRequestedQuery = query`. Khi response về, chỉ update `suggestions` nếu input value vẫn bằng `query`.
3. Bắt phím trên ô input:
   - `ArrowDown`: `setSelectedIndex(prev => Math.min(prev + 1, suggestions.length - 1))`.
   - `ArrowUp`: `setSelectedIndex(prev => Math.max(prev - 1, -1))`.
   - `Enter`: Tìm kiếm với suggestion đang chọn (nếu có) hoặc text trong input. Đóng dropdown.
   - `Escape`: Đóng dropdown.
4. Thêm nút xóa nhanh ($\times$) khi có text trong ô tìm kiếm.
5. Thêm icon Microphone (Voice search dialog placeholder hoặc Web Speech API).

- [ ] **Step 2: Update `navbar.css` cho Dropdown Suggestions chuẩn YouTube**

```css
.suggestions-dropdown {
  position: absolute;
  top: 100%;
  left: 0;
  right: 0;
  margin-top: 4px;
  background: var(--bg-surface, #212121);
  border-radius: 12px;
  box-shadow: 0 4px 16px rgba(0, 0, 0, 0.4);
  list-style: none;
  padding: 8px 0;
  z-index: 1100;
  border: 1px solid rgba(255, 255, 255, 0.1);
}
.suggestion-item {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 8px 16px;
  cursor: pointer;
  font-size: 14px;
}
.suggestion-item.selected, .suggestion-item:hover {
  background: rgba(255, 255, 255, 0.1);
}
```

- [ ] **Step 3: Commit**

```bash
git add puretube_web/src/components/Navbar/Navbar.tsx puretube_web/src/styles/navbar.css
git commit -m "feat(navbar): add search autocomplete dropdown with keyboard navigation"
```

---

### Task 7: Feed Page Upgrade (Filter Chips Bar & Grid Layout)

**Files:**
- Modify: `puretube_web/src/components/Feed/FeedPage.tsx`
- Modify: `puretube_web/src/styles/feed.css`

**Interfaces:**
- Consumes: `<ContinuationItem />` từ Task 5.

- [ ] **Step 1: Implement Filter Chips Bar trong `FeedPage.tsx`**

1. Khai báo danh sách chips: `['Tất cả', 'Âm nhạc', 'Trò chơi', 'Tin tức', 'Hoạt hình', 'Lofi Beats', 'Vừa tải lên']`.
2. State `activeChip`: mặc định `'Tất cả'`.
3. Bấm vào chip: lọc danh sách video hoặc gọi `/api/search?q={chip}` để nạp feed tương ứng mà không reload trang.
4. Tích hợp `<ContinuationItem token={continuationToken} onLoadMore={loadMoreVideos} />` ở đáy danh sách video.

- [ ] **Step 2: Cập nhật CSS `feed.css` chuẩn lưới YouTube 3-4 cột**

```css
.filter-chips-bar {
  display: flex;
  gap: 12px;
  overflow-x: auto;
  padding: 12px 0;
  scrollbar-width: none;
}
.filter-chip {
  padding: 6px 12px;
  border-radius: 8px;
  background: rgba(255, 255, 255, 0.1);
  border: none;
  color: var(--text-primary);
  font-size: 14px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
}
.filter-chip.active {
  background: var(--text-primary);
  color: var(--bg-primary);
}
.video-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
  gap: 20px 16px;
  padding: 16px 0;
}
```

- [ ] **Step 3: Commit**

```bash
git add puretube_web/src/components/Feed/FeedPage.tsx puretube_web/src/styles/feed.css
git commit -m "feat(feed): add filter chips bar and infinite scroll continuation"
```

---

### Task 8: Watch Page 2-Column Layout & Comments Lazy Loading

**Files:**
- Create: `puretube_web/src/components/Watch/CommentsSection.tsx`
- Modify: `puretube_web/src/components/Watch/WatchPage.tsx`
- Modify: `puretube_web/src/styles/watch.css`

**Interfaces:**
- Consumes: `GET /api/comments?v=:videoId&token=:token` từ Task 1.
- Consumes: `<ContinuationItem />` từ Task 5.

- [ ] **Step 1: Implement `src/components/Watch/CommentsSection.tsx`**

1. Component nhận prop: `videoId: string`.
2. State: `comments: CommentItem[]`, `commentsCount: string`, `continuationToken: string | null`, `hasLoadedInitial: boolean`.
3. Tải trễ (Deferred Loading): Ban đầu không fetch ngay. Đặt một `<ContinuationItem token="INITIAL" onLoadMore={fetchInitialComments} />` ở đầu component. Khi người dùng cuộn đến phần bình luận, `fetchInitialComments` mới được gọi.
4. Render danh sách bình luận gồm: Avatar tác giả tròn, Tên tác giả, Thời gian đăng, Nội dung text, Lượt like.
5. Đáy danh sách đặt tiếp `<ContinuationItem token={continuationToken} onLoadMore={loadMoreComments} />` để cuộn vô tận.

- [ ] **Step 2: Nâng cấp Bố cục 2 Cột và Collapsible Description trong `WatchPage.tsx`**

1. Cột trái:
   - `#player-dock-slot` (nơi Persistent Player hiển thị khi xem video).
   - Video Title to đậm (`font-size: 20px; font-weight: 600;`).
   - Channel Info: Avatar, Tên kênh, Nút Subscribe màu đen/trắng viên thuốc.
   - Action bar: Cụm nút Like/Dislike viên thuốc, Chia sẻ, Tải xuống.
   - Description Box bo góc 12px: Mặc định hiện 3 dòng (`display: -webkit-box; -webkit-line-clamp: 3;`). Bấm nút "...Thêm" để mở bung toàn bộ nội dung.
   - `<CommentsSection videoId={currentVideoId} />`.
2. Cột phải:
   - Header có công tắc Autoplay.
   - Danh sách video liên quan dạng thẻ ngang (Thumbnail 168x94 bên trái, title & channel bên phải). Bấm vào phát ngay lập tức.

- [ ] **Step 3: Cập nhật CSS `watch.css` Bố cục 2 cột Responsive**

```css
.watch-layout {
  display: grid;
  grid-template-columns: 1fr 380px;
  gap: 24px;
  padding: 24px;
  max-width: 1750px;
  margin: 0 auto;
}
@media (max-width: 1000px) {
  .watch-layout {
    grid-template-columns: 1fr;
  }
}
```

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Watch/CommentsSection.tsx puretube_web/src/components/Watch/WatchPage.tsx puretube_web/src/styles/watch.css
git commit -m "feat(watch): implement 2-column layout, collapsible description, and lazy comments"
```

---

### Task 9: Toàn bộ Xác Minh & Kiểm Thử Tích Hợp (Full Integration Verification)

**Files:**
- Test: `puretube_web/api.test.ts`
- Test: `puretube_web/src/services/store.test.ts`

- [ ] **Step 1: Chạy toàn bộ Unit & API Tests**

Run: `cd puretube_web && bun test`
Expected: 100% tests pass.

- [ ] **Step 2: Chạy Typecheck & Build UI**

Run: `cd puretube_web && bun run build:ui`
Expected: Build production thành công vào thư mục `dist/`.

- [ ] **Step 3: Kiểm chứng Live End-to-End bằng Playwright**

Chạy script kiểm tra trình duyệt thực tế:
1. Mở trang chủ: Kiểm tra Feed hiển thị Filter Chips, Video Grid.
2. Gõ "lofi" vào Search Box: Kiểm tra Dropdown Suggestions hiển thị ngay danh sách từ khóa.
3. Bấm xem 1 video: Video phát bình thường trong Docked Player.
4. Bấm lại Logo YouTube: Video tự trượt thành Miniplayer ở góc phải tiếp tục phát không gián đoạn, trang chủ hiển thị tức thì (0ms).
5. Cuộn trang Watch: Kiểm tra Comments chỉ nạp khi cuộn đến vùng bình luận.

- [ ] **Step 4: Commit**

```bash
git add .
git commit -m "chore: complete full youtube frontend architecture integration"
```
