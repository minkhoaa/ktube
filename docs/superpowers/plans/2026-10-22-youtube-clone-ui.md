# YouTube Clone UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a complete, responsive YouTube Web Clone UI (Desktop & Mobile) with Preact, Vite, and CSS Design Tokens, featuring a custom 60 FPS video player, real-time search suggestions, filter drawer, infinite scrolling, 2-column watch page, real YouTube comments, and automatic Vietnamese dubbed audio.

**Architecture:** The frontend is a lightweight Single Page Application powered by Preact (3 KB) and Vite, structured into modular components (Navbar, Sidebar, Feed, Search, Player, Watch) with URL sync via HTML5 History API. The Express backend is extended with endpoints for autocomplete suggestions, real comments, and feed discovery while maintaining zero-buffering HLS proxying and in-memory LRU cache.

**Tech Stack:** Bun, Express, YouTubei.js v18.2, Hls.js, Preact v10, Vite, TypeScript, CSS Custom Properties (YouTube Dark & Light themes).

**Spec:** `docs/superpowers/specs/2026-10-22-youtube-clone-ui-design.md`

## Global Constraints

- Backend must remain Bun + Express + YouTubei.js, maintaining 100% pass on existing 13 tests in `cache.test.ts` and `stream.test.ts`.
- Client bundle size must remain under 40 KB gzipped; Preact (3 KB) is used instead of heavy React.
- Custom Player must maintain 60 FPS rendering; seekbar progress updates must use CSS GPU transform or direct style updates without causing full component re-renders.
- Audio engine must prioritize Vietnamese dubbed audio tracks (`DEFAULT=YES, AUTOSELECT=YES` and special UI badge).
- Cross-browser responsive support for Desktop (1920x1080, 1440x900) and Mobile (375px+).

## Review Focus

1. **Empty or whitespace-only search query**: Must not trigger suggestion calls or empty searches; UI stays stable. (Covered in Task 1 & Task 3).
2. **Video with disabled comments**: `/api/comments` returns `{ comments: [], disabled: true }` without crashing; UI renders a friendly message. (Covered in Task 1 & Task 7).
3. **Deep linking directly to a video (`/?v=0e3GPea1Tyg`)**: Direct page load opens Watch page immediately with metadata and player without flashing Home Feed. (Covered in Task 2 & Task 6).
4. **HLS playback / stream error recovery**: Hls.js network errors must attempt automatic recovery or display retry overlay instead of a stuck black box. (Covered in Task 6).
5. **Video without HLS manifest or restricted**: Server returns 404/appropriate error, UI displays clear explanatory banner. (Covered in Task 1 & Task 6).

---

### Task 1: Backend API Extensions (`/api/suggestions`, `/api/comments`, `/api/feed`, enhanced `/api/search`)

**Files:**
- Modify: `puretube_web/server.ts`
- Create: `puretube_web/api.test.ts`

**Interfaces:**
- Consumes: `getYtWeb()`, `getYtVision()`, `cleanVideoId()`, `infoCache` from `server.ts`.
- Produces:
  - `GET /api/suggestions?q=query` -> `{ suggestions: string[] }`
  - `GET /api/comments?v=videoId` -> `{ comments: Array<{ id, author: { name, avatar }, content, published, likes, replyCount }>, disabled: boolean }`
  - `GET /api/feed` -> `{ results: Array<{ id, title, author, duration, views, published, thumbnail }> }`
  - Enhanced `GET /api/search` supporting filters and pagination.

- [ ] **Step 1: Write the failing tests for the new backend endpoints**

Create `puretube_web/api.test.ts`:
```typescript
import { describe, it, expect } from 'bun:test';
import { app } from './server';

describe('Backend API Extensions', () => {
  it('GET /api/suggestions returns empty suggestions array when query is empty or whitespace', async () => {
    const res = await app.fetch(new Request('http://localhost:3000/api/suggestions?q=   '));
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(data.suggestions).toEqual([]);
  });

  it('GET /api/suggestions returns suggestions list for a valid query', async () => {
    const res = await app.fetch(new Request('http://localhost:3000/api/suggestions?q=mrbeast'));
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(Array.isArray(data.suggestions)).toBe(true);
    expect(data.suggestions.length).toBeGreaterThan(0);
  });

  it('GET /api/feed returns popular/trending feed videos', async () => {
    const res = await app.fetch(new Request('http://localhost:3000/api/feed'));
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(Array.isArray(data.results)).toBe(true);
    expect(data.results.length).toBeGreaterThan(0);
    expect(data.results[0]).toHaveProperty('id');
    expect(data.results[0]).toHaveProperty('title');
  });

  it('GET /api/comments returns 400 when video ID is missing', async () => {
    const res = await app.fetch(new Request('http://localhost:3000/api/comments'));
    expect(res.status).toBe(400);
  });

  it('GET /api/comments handles comments gracefully and returns comments array or disabled state', async () => {
    const res = await app.fetch(new Request('http://localhost:3000/api/comments?v=0e3GPea1Tyg'));
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(Array.isArray(data.comments)).toBe(true);
    expect(typeof data.disabled).toBe('boolean');
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test api.test.ts`
Expected: FAIL with 404 on `/api/suggestions`, `/api/feed`, `/api/comments`

- [ ] **Step 3: Implement new endpoints in `puretube_web/server.ts`**

Add `/api/suggestions`, `/api/comments`, `/api/feed`, and update static serving to serve `dist/` if present or fallback to `public/`.
- For `/api/suggestions`: call `yt.getSearchSuggestions(q)`, handle empty query with `[]`.
- For `/api/feed`: search or fetch trending (`yt.getTrending()` or `yt.search('trending việt nam')`), map to standard video format.
- For `/api/comments`: fetch comments with `yt.getComments(cleanId)` or fallback gracefully if comments are disabled (`disabled: true, comments: []`).

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test api.test.ts`
Expected: PASS (5/5 tests pass)

- [ ] **Step 5: Run existing tests to ensure no regression**

Run: `cd puretube_web && bun test`
Expected: PASS (all tests pass across cache.test.ts, stream.test.ts, api.test.ts)

- [ ] **Step 6: Commit**

```bash
git add puretube_web/server.ts puretube_web/api.test.ts
git commit -m "feat(api): add suggestions, comments, feed endpoints and static dist fallback"
```

---

### Task 2: Frontend Tooling & Scaffolding (Vite + Preact + Design Tokens + State Router)

**Files:**
- Modify: `puretube_web/package.json`
- Create: `puretube_web/vite.config.ts`
- Create: `puretube_web/index.html`
- Create: `puretube_web/src/main.tsx`
- Create: `puretube_web/src/App.tsx`
- Create: `puretube_web/src/types/index.ts`
- Create: `puretube_web/src/styles/tokens.css`
- Create: `puretube_web/src/styles/base.css`
- Create: `puretube_web/src/services/api.ts`

**Interfaces:**
- Consumes: Backend endpoints `/api/feed`, `/api/search`, `/api/suggestions`, `/api/info`, `/api/comments`.
- Produces:
  - Global app state: `view: 'feed' | 'search' | 'watch'`, `currentVideoId: string | null`, `theme: 'dark' | 'light'`.
  - Type definitions: `VideoItem`, `VideoInfo`, `CommentItem`, `SearchFilter`.
  - API client methods in `services/api.ts`.
  - Working Vite build script `bun run build:ui`.

- [ ] **Step 1: Install Preact & Vite dependencies in `puretube_web`**

Run: `cd puretube_web && bun add preact && bun add -d vite @preact/preset-vite`
Verify `package.json` updated with scripts `"build:ui": "vite build"`.

- [ ] **Step 2: Create `vite.config.ts` and `index.html`**

Configure `vite.config.ts`:
```typescript
import { defineConfig } from 'vite';
import preact from '@preact/preset-vite';

export default defineConfig({
  plugins: [preact()],
  server: {
    port: 5173,
    proxy: {
      '/api': 'http://localhost:3000'
    }
  },
  build: {
    outDir: 'dist',
    emptyOutDir: true
  }
});
```

Create `index.html` with viewport meta, theme color, and entry `src/main.tsx`.

- [ ] **Step 3: Create types, styles, API service, and App scaffold**

1. `src/types/index.ts`: VideoItem, VideoInfo, AudioTrack, CommentItem.
2. `src/styles/tokens.css`: YouTube Dark (`--yt-bg: #0f0f0f`, `--yt-text: #f1f1f1`, `--yt-red: #ff0000`, `--yt-surface: #222222`) and Light theme tokens.
3. `src/styles/base.css`: CSS reset, font-family Roboto/Inter, layout container styles.
4. `src/services/api.ts`: typed fetch helpers for `fetchFeed()`, `fetchSuggestions(q)`, `fetchSearch(q, filters)`, `fetchVideoInfo(v)`, `fetchComments(v)`.
5. `src/App.tsx`: State router handling URL query params (`?v=`, `?q=`), listening to `popstate` for Back/Forward navigation, and deep-linking support.

- [ ] **Step 4: Verify build works cleanly**

Run: `cd puretube_web && bun run build:ui`
Expected: Build finishes with `dist/index.html` and bundled assets created under `puretube_web/dist`.

- [ ] **Step 5: Commit**

```bash
git add puretube_web/package.json puretube_web/vite.config.ts puretube_web/index.html puretube_web/src/
git commit -m "feat(frontend): scaffold Preact and Vite application with design tokens and router"
```

---

### Task 3: Top Navigation Bar & Collapsible Sidebar

**Files:**
- Create: `puretube_web/src/components/Navbar/Navbar.tsx`
- Create: `puretube_web/src/components/Navbar/Navbar.css`
- Create: `puretube_web/src/components/Navbar/SearchBox.tsx`
- Create: `puretube_web/src/components/Navbar/SearchBox.css`
- Create: `puretube_web/src/components/Sidebar/Sidebar.tsx`
- Create: `puretube_web/src/components/Sidebar/Sidebar.css`

**Interfaces:**
- Consumes: `fetchSuggestions(query)` from `api.ts`, App state `theme`, `setTheme`, `view`, `onSearch(query)`, `isSidebarOpen`, `toggleSidebar()`.
- Produces:
  - `<Navbar />`: Sticky 56px header with YouTube SVG logo + `VN` tag, search box with real-time suggestions, voice search button, theme toggle button.
  - `<Sidebar />`: Full drawer and Mini sidebar switching based on `isSidebarOpen` and screen width.

- [ ] **Step 1: Implement `<SearchBox />` with debounced autocomplete & keyboard navigation**

Create `SearchBox.tsx`:
- 150ms debounce on input change fetching `/api/suggestions?q=...`.
- If query is empty or whitespace, clear suggestions immediately.
- Keyboard navigation: ArrowDown / ArrowUp changes selected suggestion, Enter submits or selects suggestion, Escape closes dropdown.
- Click outside closes suggestions.
- Voice search button uses `webkitSpeechRecognition` / `SpeechRecognition` if supported with feedback.

- [ ] **Step 2: Implement `<Navbar />` and `<Sidebar />` components**

1. `Navbar.tsx`:
   - Left: Hamburger menu button (calls `toggleSidebar()`), YouTube logo SVG with `VN` badge, clicking logo resets to Home Feed (`/?`).
   - Center: `<SearchBox />`.
   - Right: Theme toggle button (Dark / Light mode), user placeholder avatar, simulated notification bell.
2. `Sidebar.tsx`:
   - Mini mode: 4 items (Trang chủ, Shorts, Kênh đăng ký, Bạn).
   - Full mode: Sections (Chính, Cá nhân, Khám phá: Âm nhạc, Trò chơi, Tin tức, Thể thao).

- [ ] **Step 3: Integrate into `App.tsx` and verify build**

Run: `cd puretube_web && bun run build:ui`
Expected: Build passes without TypeScript or bundling errors.

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Navbar/ puretube_web/src/components/Sidebar/ puretube_web/src/App.tsx
git commit -m "feat(ui): add YouTube navbar with autocomplete search and collapsible sidebar"
```

---

### Task 4: Feed Page & Video Grid (Filter Chips, Responsive Grid, Hover Preload)

**Files:**
- Create: `puretube_web/src/components/Feed/FilterChips.tsx`
- Create: `puretube_web/src/components/Feed/FilterChips.css`
- Create: `puretube_web/src/components/Feed/VideoGrid.tsx`
- Create: `puretube_web/src/components/Feed/VideoCard.tsx`
- Create: `puretube_web/src/components/Feed/VideoCard.css`
- Create: `puretube_web/src/components/Feed/FeedPage.tsx`

**Interfaces:**
- Consumes: `fetchFeed()` from `api.ts`, `onVideoSelect(videoId: string)`.
- Produces:
  - `<FilterChips />`: Horizontal scrollable topics bar with active selection.
  - `<VideoGrid />`: Responsive grid (4 cols on large screens, 3 on desktop, 2 on tablet, 1 on mobile).
  - `<VideoCard />`: 16:9 thumbnail with duration badge, channel avatar, 2-line title, relative time, and hover preloading (`/api/info` and `/api/stream/master.m3u8`).

- [ ] **Step 1: Implement `<FilterChips />` component**

Horizontal scroll chips: "Tất cả", "Âm nhạc", "MrBeast", "Trò chơi", "Tin tức", "Hoạt hình", "Lập trình", "Trực tiếp", "Mới tải lên gần đây".
Clicking a chip triggers search for that topic or resets to general feed.

- [ ] **Step 2: Implement `<VideoCard />` with 16:9 ratio, duration badge & speculative preloading**

Create `VideoCard.tsx`:
- Render 16:9 thumbnail, bottom-right duration pill.
- Channel avatar, title (max 2 lines `line-clamp: 2`), author name, view count formatted, published time relative.
- Speculative preloading: `onMouseEnter` (150ms debounce) and `onTouchStart` (100ms debounce) trigger low-priority fetch for `/api/info?v=...` and `/api/stream/master.m3u8?v=...`.
- Clicking invokes `onVideoSelect(video.id)`.

- [ ] **Step 3: Implement `<VideoGrid />` and `<FeedPage />` with skeleton loading states**

Show skeleton cards while feed is loading, then render video cards.
Integrate into `App.tsx`.

- [ ] **Step 4: Verify build**

Run: `cd puretube_web && bun run build:ui`
Expected: Build passes cleanly.

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/components/Feed/ puretube_web/src/App.tsx
git commit -m "feat(feed): implement YouTube feed page with filter chips and responsive video grid"
```

---

### Task 5: Search Results Page (Filter Drawer, Channel Card & Infinite Scroll)

**Files:**
- Create: `puretube_web/src/components/Search/SearchResults.tsx`
- Create: `puretube_web/src/components/Search/SearchResults.css`
- Create: `puretube_web/src/components/Search/FilterDrawer.tsx`
- Create: `puretube_web/src/components/Search/FilterDrawer.css`
- Create: `puretube_web/src/components/Search/ChannelCard.tsx`

**Interfaces:**
- Consumes: `fetchSearch(query, filters, continuation)` from `api.ts`, `onVideoSelect(videoId)`.
- Produces:
  - `<SearchResults />`: Search list layout with Filter button, Channel cards, and Infinite Scroll.
  - `<FilterDrawer />`: Accordion / modal filtering by Upload Date, Duration, Type, Sort By.

- [ ] **Step 1: Implement `<FilterDrawer />` component**

Filter options:
- Ngày tải lên: Mọi lúc, Giờ qua, Hôm nay, Tuần này, Tháng này, Năm nay.
- Thời lượng: Mọi thời lượng, Dưới 4 phút, 4-20 phút, Trên 20 phút.
- Loại: Tất cả, Video, Kênh.
- Sắp xếp: Mức độ liên quan, Ngày tải lên, Lượt xem.
Selecting an option triggers updated search query.

- [ ] **Step 2: Implement `<ChannelCard />` and `<SearchResults />`**

Horizontal video cards layout (thumbnail on left 360px, title, channel avatar & name, description snippet on right).
ChannelCard for channel results with circular avatar, channel name, sub count, and Subscribe button.

- [ ] **Step 3: Implement Infinite Scroll in `<SearchResults />`**

Attach intersection observer to a sentinel element at the bottom of the list.
When visible, fetch next batch of results if continuation token exists, appending new items without flickering.

- [ ] **Step 4: Verify build**

Run: `cd puretube_web && bun run build:ui`
Expected: Build passes cleanly.

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/components/Search/ puretube_web/src/App.tsx
git commit -m "feat(search): add search results page with filter drawer and infinite scroll"
```

---

### Task 6: Custom YouTube Video Player (60 FPS Seekbar, Audio Tracks, Gear Settings Menu)

**Files:**
- Create: `puretube_web/src/components/Player/CustomPlayer.tsx`
- Create: `puretube_web/src/components/Player/CustomPlayer.css`
- Create: `puretube_web/src/components/Player/Seekbar.tsx`
- Create: `puretube_web/src/components/Player/Seekbar.css`
- Create: `puretube_web/src/components/Player/Controls.tsx`
- Create: `puretube_web/src/components/Player/SettingsMenu.tsx`
- Create: `puretube_web/src/components/Player/SettingsMenu.css`
- Create: `puretube_web/src/hooks/useHls.ts`

**Interfaces:**
- Consumes: `videoId: string`, `videoInfo: VideoInfo | null`.
- Produces:
  - `<CustomPlayer />`: Full YouTube custom player with `<video>` element managed by `hls.js`.
  - State controls: Play/Pause, Volume/Mute, CurrentTime/Duration, Quality levels, Audio tracks (highlighting Vietnamese), Playback speed, Theater mode, PiP, Fullscreen.
  - Keyboard shortcuts: Space/K (Play/Pause), M (Mute), F (Fullscreen), T (Theater), J/L (-10s / +10s).

- [ ] **Step 1: Implement `useHls.ts` hook**

Hook managing `Hls` lifecycle:
- Sets `startLevel: 0` for fast-start.
- Listens to `Hls.Events.MANIFEST_PARSED`, `Hls.Events.AUDIO_TRACKS_UPDATED`, `Hls.Events.LEVEL_LOADED`.
- Automatically selects Vietnamese audio track (`lang.startsWith('vi')` or name contains "Vietnamese") if available.
- Error handling: on `Hls.ErrorTypes.NETWORK_ERROR`, call `hls.startLoad()`; on `Hls.ErrorTypes.MEDIA_ERROR`, call `hls.recoverMediaError()`. If fatal, expose error state for user retry button.

- [ ] **Step 2: Implement 60 FPS `<Seekbar />` with hover time tooltip**

- Two layers: Buffer bar (gray) + Progress bar (YouTube red `#ff0000`).
- Update progress bar width via `transform: scaleX(...)` directly on video `timeupdate` to prevent parent re-renders and maintain 60 FPS.
- Hovering shows floating tooltip with timestamp (`03:45`) positioned relative to cursor.
- Scrubbing / mouse drag updates video `currentTime`.

- [ ] **Step 3: Implement multi-level `<SettingsMenu />` (Bánh răng)**

- Level 1: Main menu (Chất lượng, Tốc độ phát, Âm thanh / Thuyết minh).
- Level 2 Quality: Auto, 1080p, 720p, 480p, 360p, 240p, 144p.
- Level 2 Speed: 0.25x, 0.5x, 0.75x, Chuẩn (1x), 1.25x, 1.5x, 1.75x, 2x.
- Level 2 Audio: List all available tracks from `hls.audioTracks`, tagging Vietnamese with `🇻🇳 Tiếng Việt (Thuyết minh)`.
- Sliding transition between levels with back button.

- [ ] **Step 4: Implement `<Controls />` and Theater / PiP / Fullscreen actions**

- Play/Pause toggle with large center splash icon on click.
- Volume slider with mute button.
- CC Subtitle button.
- Theater Mode button (toggles full-width view in parent).
- PiP button (`video.requestPictureInPicture()`).
- Fullscreen button (handles Fullscreen API).
- Auto-hide controls after 2.5 seconds of mouse inactivity during playback.

- [ ] **Step 5: Verify build**

Run: `cd puretube_web && bun run build:ui`
Expected: Build passes cleanly.

- [ ] **Step 6: Commit**

```bash
git add puretube_web/src/components/Player/ puretube_web/src/hooks/useHls.ts
git commit -m "feat(player): implement custom YouTube player with 60 FPS seekbar, multi-audio and gear settings"
```

---

### Task 7: Watch Page: Metadata, Description Box, Comments & Related Videos

**Files:**
- Create: `puretube_web/src/components/Watch/WatchPage.tsx`
- Create: `puretube_web/src/components/Watch/WatchPage.css`
- Create: `puretube_web/src/components/Watch/VideoMetadata.tsx`
- Create: `puretube_web/src/components/Watch/DescriptionBox.tsx`
- Create: `puretube_web/src/components/Watch/CommentsSection.tsx`
- Create: `puretube_web/src/components/Watch/RelatedVideos.tsx`

**Interfaces:**
- Consumes: `videoId: string`, `onVideoSelect(videoId: string)`.
- Produces:
  - `<WatchPage />`: 2-column layout. Left: `<CustomPlayer />`, `<VideoMetadata />`, `<DescriptionBox />`, `<CommentsSection />`. Right: `<RelatedVideos />` with Autoplay toggle.

- [ ] **Step 1: Implement `<VideoMetadata />` and `<DescriptionBox />`**

- `<VideoMetadata />`:
  - Title in bold 20px.
  - Channel avatar, channel name, subscriber count, red/black Subscribe button.
  - Pill action buttons: Like / Dislike (split pill), Share button (copies URL to clipboard with toast notification), Download simulated, More (...).
  - Vietnamese dubbed alert badge if video has Vietnamese audio.
- `<DescriptionBox />`:
  - Gray rounded box showing view count, relative upload date, and first 3 lines of description.
  - "Thêm" (Show more) / "Ẩn bớt" (Show less) toggle to expand full text with parsed clickable links.

- [ ] **Step 2: Implement `<CommentsSection />` with real YouTube comments**

- Calls `/api/comments?v=...`.
- If comments are disabled (`disabled: true`), display: "Tính năng bình luận đã bị tắt cho video này."
- Renders total comments count and comments list: user avatar, author name, timestamp, comment text, and like count.

- [ ] **Step 3: Implement `<RelatedVideos />` and `<WatchPage />` layout**

- Fetches related videos (via search or recommendation).
- Renders compact cards (thumbnail on left, title & author on right).
- Autoplay switch: when video ends, automatically plays the next video if autoplay is active.
- Responsive layout: on screens < 1000px, related videos stack below comments. In Theater mode, player takes 100vw and columns shift below.

- [ ] **Step 4: Verify build**

Run: `cd puretube_web && bun run build:ui`
Expected: Build passes cleanly.

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/components/Watch/ puretube_web/src/App.tsx
git commit -m "feat(watch): complete 2-column watch page with metadata, comments, and related videos"
```

---

### Task 8: End-to-End Build, Integration & Live Verification

**Files:**
- Modify: `puretube_web/server.ts`
- Modify: `puretube_web/package.json`

**Interfaces:**
- Consumes: `bun run build:ui` output in `puretube_web/dist`.
- Produces: Fully integrated application served at `http://localhost:3000`.

- [ ] **Step 1: Build the production UI bundle**

Run: `cd puretube_web && bun run build:ui`
Expected: Build succeeds, `puretube_web/dist/index.html` exists with optimized JS/CSS.

- [ ] **Step 2: Run all backend tests**

Run: `cd puretube_web && bun test`
Expected: All tests pass across `cache.test.ts`, `stream.test.ts`, and `api.test.ts` (0 failures).

- [ ] **Step 3: Test production server loading and API endpoints via curl**

Run server and verify:
1. `curl -I http://localhost:3000/` -> returns 200 OK with `dist/index.html`.
2. `curl -s "http://localhost:3000/api/suggestions?q=mrbeast"` -> returns JSON suggestions.
3. `curl -s "http://localhost:3000/api/comments?v=0e3GPea1Tyg"` -> returns JSON comments.
4. `curl -s "http://localhost:3000/api/feed"` -> returns JSON video list.

- [ ] **Step 4: Commit and finalize**

```bash
git add puretube_web/
git commit -m "chore(release): complete YouTube Clone UI integration with production build"
```
