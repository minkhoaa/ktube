# Kế Hoạch Triển Khai: Hệ Thống Trang Chủ & Khám Phá (Home & Discovery)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Xây dựng hoàn chỉnh toàn bộ tính năng P0, P1, P2 cho Trang chủ PureTube Web bao gồm cuộn vô tận thực sự, xem trước hover preview, hàng tiếp tục xem, bộ lọc topic chips nâng cao, menu loại trừ video/kênh và bộ gợi ý cá nhân hóa time-decay bảo mật 100% cục bộ.

**Architecture:** Sử dụng kiến trúc Client-Side Privacy-First Engine kết hợp Express BFF. Backend InnerTube quản lý phân trang continuation, sắp xếp theo ngày/view, và các nhóm danh mục khám phá; Frontend Discovery Engine tính toán điểm sở thích theo thời gian thực từ `libraryStore` (lịch sử, đăng ký, blacklist) và phối trộn tỷ lệ hợp lý (cá nhân hóa, phổ biến, khám phá mới) mà không bao giờ gửi dữ liệu người dùng ra ngoài.

**Tech Stack:** Bun, Express, YouTube.js (InnerTube Web/VisionOS), Preact, Vite, Hls.js, CSS Variables.

**Spec:** `docs/superpowers/specs/2026-10-23-home-and-discovery-design.md`

## Global Constraints
- Không gửi lịch sử xem, kênh đăng ký, hay blacklist của người dùng lên server (Privacy-First & Local-First).
- Không phá vỡ luồng phát của Root Persistent Player khi người dùng chuyển trang hoặc tương tác trên Trang chủ.
- Hover preview phải tắt tiếng (`muted`), tải chất lượng thấp nhất (240p/360p) sau 400ms debounce và hủy sạch instance khi rời chuột.
- Mọi thao tác loại trừ "Không quan tâm" / "Chặn kênh" phải ẩn ngay lập tức (0ms delay) và có thể "Hoàn tác" (Undo).
- Toàn bộ test suite phải đạt 100% PASS và build Vite UI không có lỗi TypeScript.

## Review Focus
- **Continuation Token hết hạn hoặc sai lệch**: Backend phải trả về `continuationToken: null` và client dừng tải tiếp một cách nhẹ nhàng mà không văng lỗi.
- **Rê chuột nhanh lướt qua thumbnail**: Bộ đếm 400ms debounce phải tự hủy lập tức, không được kích hoạt stream thừa gây tốn tài nguyên.
- **Lịch sử trống (người dùng mới)**: Discovery Engine tự động fallback về 100% video thịnh hành và phổ biến mà không bị crash.
- **Video xem gần hết (> 95%)**: Không xuất hiện trên hàng "Tiếp tục xem" (Continue Watching).
- **Trùng lặp video khi phối trộn feed**: Bộ lọc `filterDuplicates` trên client phải đảm bảo mỗi videoId chỉ xuất hiện duy nhất một lần trên Feed.

---

### Task 1: Backend Feed Continuation, Sorting & Explore Endpoints

**Files:**
- Create: `puretube_web/feed.test.ts`
- Modify: `puretube_web/server.ts`
- Modify: `puretube_web/src/services/api.ts`

**Interfaces:**
- Produces:
  - `GET /api/feed?category=...&sort_by=...&continuation=...` -> `{ results: VideoItem[], continuationToken: string | null }`
  - `GET /api/explore?topic=...` -> `{ results: VideoItem[] }`
  - `fetchFeed(category?: string, sortBy?: string, continuation?: string)` -> `Promise<{ results: VideoItem[], continuationToken: string | null }>`
  - `fetchExplore(topic: string)` -> `Promise<VideoItem[]>`

- [ ] **Step 1: Write the failing tests in `puretube_web/feed.test.ts`**
  Viết test kiểm tra:
  - `GET /api/feed?sort_by=upload_date` trả về danh sách video kèm cờ `continuationToken`.
  - `GET /api/feed?sort_by=view_count` trả về video có lượt xem cao.
  - `GET /api/explore?topic=music` trả về danh sách video theo chủ đề âm nhạc.
  - Sử dụng `continuationToken` để nạp tiếp trang thứ hai không rỗng.

- [ ] **Step 2: Run test to verify it fails**
  Run: `cd puretube_web && bun test feed.test.ts`
  Expected: FAIL (endpoint chưa hỗ trợ `continuationToken` hoặc `sort_by`)

- [ ] **Step 3: Implement feed continuation and explore endpoints in `puretube_web/server.ts`**
  - Cập nhật `/api/feed`: Lưu `searchInstance` vào `MemoryCache<any>` với TTL 10 phút để gọi `search.getContinuation()` khi có query `continuation`.
  - Hỗ trợ tham số `sort_by`: `upload_date` (Mới tải lên), `view_count` (Phổ biến), `relevance` (Mặc định).
  - Thêm endpoint `/api/explore`: Phục vụ các topic `music`, `gaming`, `news`, `live` với cache 15 phút.
  - Cập nhật hàm `fetchFeed` và `fetchExplore` trong `puretube_web/src/services/api.ts`.

- [ ] **Step 4: Run test to verify it passes**
  Run: `cd puretube_web && bun test feed.test.ts`
  Expected: PASS

- [ ] **Step 5: Commit changes**
  ```bash
  git add puretube_web/server.ts puretube_web/feed.test.ts puretube_web/src/services/api.ts
  git commit -m "feat(api): add feed continuation, sort_by filters, and explore endpoints"
  ```

---

### Task 2: Library Store Blacklist & Negative Feedback (P1)

**Files:**
- Modify: `puretube_web/src/services/libraryStore.ts`
- Modify: `puretube_web/src/services/libraryStore.test.ts`

**Interfaces:**
- Produces:
  - `interface BlacklistData { videos: string[]; channels: string[]; }`
  - `addNotInterestedVideo(videoId: string): void`
  - `removeNotInterestedVideo(videoId: string): void`
  - `blockChannel(channelName: string): void`
  - `unblockChannel(channelName: string): void`
  - `isBlacklisted(videoId: string, channelName?: string): boolean`

- [ ] **Step 1: Write the failing tests in `puretube_web/src/services/libraryStore.test.ts`**
  Viết test kiểm tra:
  - Thêm video vào blacklist qua `addNotInterestedVideo` khiến `isBlacklisted(videoId)` trả về `true`.
  - Gỡ video khỏi blacklist qua `removeNotInterestedVideo` (hỗ trợ Undo).
  - Chặn kênh qua `blockChannel` khiến mọi video của kênh đó bị `isBlacklisted(anyId, channelName)` coi là blacklisted.
  - Gỡ chặn kênh qua `unblockChannel`.

- [ ] **Step 2: Run test to verify it fails**
  Run: `cd puretube_web && bun test src/services/libraryStore.test.ts`
  Expected: FAIL (`addNotInterestedVideo` is not a function)

- [ ] **Step 3: Implement Blacklist storage & methods in `puretube_web/src/services/libraryStore.ts`**
  - Mở rộng `LibraryData` với trường `blacklist: { videos: string[]; channels: string[] }`.
  - Khởi tạo mặc định nếu chưa có trong `localStorage`.
  - Triển khai các hàm thao tác `addNotInterestedVideo`, `removeNotInterestedVideo`, `blockChannel`, `unblockChannel`, `isBlacklisted`.

- [ ] **Step 4: Run test to verify it passes**
  Run: `cd puretube_web && bun test src/services/libraryStore.test.ts`
  Expected: PASS

- [ ] **Step 5: Commit changes**
  ```bash
  git add puretube_web/src/services/libraryStore.ts puretube_web/src/services/libraryStore.test.ts
  git commit -m "feat(library): add blacklist management and negative feedback support"
  ```

---

### Task 3: Client-Side Discovery Engine with Time-Decay Scoring (P1/P2)

**Files:**
- Create: `puretube_web/src/services/discoveryEngine.ts`
- Create: `puretube_web/src/services/discoveryEngine.test.ts`

**Interfaces:**
- Produces:
  - `calculateInterestScores(history: HistoryEntry[], liked: HistoryEntry[]): { topChannels: string[]; topTopics: string[] }`
  - `interleaveFeed(params: { personalVideos: VideoItem[]; trendingVideos: VideoItem[]; exploreVideos: VideoItem[]; }): VideoItem[]`
  - `filterBlacklist(videos: VideoItem[], blacklist: BlacklistData): VideoItem[]`

- [ ] **Step 1: Write the failing tests in `puretube_web/src/services/discoveryEngine.test.ts`**
  Viết test kiểm tra:
  - `calculateInterestScores` cho điểm cao hơn cho video xem gần đây (time-decay) và video đã Like.
  - `interleaveFeed` phối trộn đúng tỷ lệ và loại bỏ các video trùng `id`.
  - `filterBlacklist` loại trừ chính xác các video trong `blacklist.videos` và kênh trong `blacklist.channels`.

- [ ] **Step 2: Run test to verify it fails**
  Run: `cd puretube_web && bun test src/services/discoveryEngine.test.ts`
  Expected: FAIL (Cannot find module `discoveryEngine`)

- [ ] **Step 3: Implement `discoveryEngine.ts`**
  - Công thức Time-decay: $W = (1 + isLiked \times 2) \times (progressPercent / 100) \times e^{-\Delta t / 7\text{d}}$.
  - Tách từ khóa và kênh từ tiêu đề/tác giả trong lịch sử xem.
  - Hàm phối trộn `interleaveFeed`: Đan xen 2 video personal, 2 video trending, 1 video explore serendipity.
  - Hàm loại bỏ trùng lặp và loại trừ blacklist.

- [ ] **Step 4: Run test to verify it passes**
  Run: `cd puretube_web && bun test src/services/discoveryEngine.test.ts`
  Expected: PASS

- [ ] **Step 5: Commit changes**
  ```bash
  git add puretube_web/src/services/discoveryEngine.ts puretube_web/src/services/discoveryEngine.test.ts
  git commit -m "feat(discovery): implement time-decay scoring, feed interleaving and blacklist filter"
  ```

---

### Task 4: Continue Watching Shelf Component (P1)

**Files:**
- Create: `puretube_web/src/components/Feed/ContinueWatchingShelf.tsx`
- Create: `puretube_web/src/components/Feed/ContinueWatchingShelf.css`

**Interfaces:**
- Produces:
  - `<ContinueWatchingShelf onResumeVideo={(video: HistoryEntry) => void} onDismiss={(videoId: string) => void} />`
- Consumes:
  - `getLibraryData().history` từ `libraryStore.ts`

- [ ] **Step 1: Write component and styling for Continue Watching Shelf**
  - Lọc các video có $5\% \le progressPercent < 95\%$.
  - Nếu danh sách rỗng, render `null`.
  - Hiển thị tiêu đề, tác giả, thumbnail, thanh tiến trình màu đỏ ở đáy thumbnail, thời gian còn lại.
  - Nút Play to rõ ràng để resume đúng `currentTime`.
  - Nút $\times$ nhỏ góc trên để xóa video này khỏi danh sách tiếp tục xem.
  - Thanh trượt ngang có nút cuộn Trái/Phải khi tràn màn hình.

- [ ] **Step 2: Verify component imports & TypeScript check**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 3: Commit changes**
  ```bash
  git add puretube_web/src/components/Feed/ContinueWatchingShelf.tsx puretube_web/src/components/Feed/ContinueWatchingShelf.css
  git commit -m "feat(ui): add ContinueWatchingShelf component with progress bar and resume action"
  ```

---

### Task 5: 3-Dot Card Action Menu & Toast Notification (P1)

**Files:**
- Create: `puretube_web/src/components/Common/Toast.tsx`
- Create: `puretube_web/src/components/Common/Toast.css`
- Create: `puretube_web/src/components/Feed/CardActionMenu.tsx`
- Create: `puretube_web/src/components/Feed/CardActionMenu.css`

**Interfaces:**
- Produces:
  - `<CardActionMenu video={video} onHideVideo={() => void} onHideChannel={() => void} />`
  - `<Toast message={string} actionLabel="Hoàn tác" onAction={() => void} onClose={() => void} />`

- [ ] **Step 1: Create reusable Toast notification component**
  - Hiển thị thông báo góc dưới màn hình.
  - Nút bấm action tùy chọn ("Hoàn tác" / Undo) tự biến mất sau 5 giây.
  - Định dạng CSS nổi bật, có nút đóng $\times$.

- [ ] **Step 2: Create `CardActionMenu.tsx` with dropdown**
  - Nút 3 chấm dọc ($\vdots$) nằm ở góc phải thẻ video.
  - Menu xổ xuống với 2 lựa chọn:
    - 🚫 "Không quan tâm"
    - ⛔ "Không đề xuất kênh này"
  - Đóng dropdown khi click ra ngoài (click outside listener).

- [ ] **Step 3: Verify TypeScript compilation**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 4: Commit changes**
  ```bash
  git add puretube_web/src/components/Common/Toast.tsx puretube_web/src/components/Common/Toast.css puretube_web/src/components/Feed/CardActionMenu.tsx puretube_web/src/components/Feed/CardActionMenu.css
  git commit -m "feat(ui): add 3-dot context action menu and undo toast notification"
  ```

---

### Task 6: VideoCard Hover Preview & Channel Navigation (P0)

**Files:**
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`
- Modify: `puretube_web/src/components/Feed/VideoCard.css`

**Interfaces:**
- Consumes:
  - `CardActionMenu`
  - `/api/stream/master.m3u8?v=...`
  - `store.setView('channel')`
- Produces:
  - Enhanced `<VideoCard />` with 400ms hover preview and channel navigation

- [ ] **Step 1: Implement Hover Preview & Channel Navigation in `VideoCard.tsx`**
  - Thêm state `isPreviewing` và `hoverTimeout`. Khi `onMouseEnter`: kích hoạt timer 400ms; nếu vẫn hover sau 400ms thì bật `isPreviewing = true`.
  - Khi `isPreviewing = true`: Render thẻ `<video muted autoplay playsinline loop src="/api/stream/master.m3u8?v=${id}">` nằm đè lên thumbnail.
  - Khi `onMouseLeave`: Hủy timer, tắt `isPreviewing = false`, giải phóng video element ngay lập tức.
  - Tách Avatar và Tên kênh thành cụm riêng: Bấm vào avatar hoặc tên kênh gọi `onSelectChannel(video.author)` với `e.stopPropagation()`.
  - Tích hợp `CardActionMenu`: Bấm 3 chấm kích hoạt hành động ẩn video hoặc chặn kênh kèm hiệu ứng thu gọn.

- [ ] **Step 2: Add styles in `VideoCard.css`**
  - CSS cho `.hover-preview-video` lấp đầy thumbnail, có bo góc, thanh tiến trình preview mini màu xanh chạy 10s.
  - CSS cho hiệu ứng thu nhỏ mượt mà khi video bị ẩn `.video-card.dismissed { opacity: 0; transform: scale(0.9); }`.

- [ ] **Step 3: Verify build**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 4: Commit changes**
  ```bash
  git add puretube_web/src/components/Feed/VideoCard.tsx puretube_web/src/components/Feed/VideoCard.css
  git commit -m "feat(feed): implement 400ms hover preview and channel profile navigation on VideoCard"
  ```

---

### Task 7: Topic Chips with Content Groups & Dynamic Topics (P0/P1)

**Files:**
- Modify: `puretube_web/src/components/Feed/FilterChips.tsx`
- Modify: `puretube_web/src/components/Feed/FilterChips.css`

**Interfaces:**
- Produces:
  - `<FilterChips categories={string[]} selectedCategory={string} onSelectCategory={(cat: string) => void} dynamicTopics={string[]} />`

- [ ] **Step 1: Enhance `FilterChips.tsx` with horizontal scroll buttons**
  - Thêm nút mũi tên Trượt Trái `‹` và Trượt Phải `›` xuất hiện khi thanh chips bị tràn chiều ngang.
  - Bổ sung nhóm phân loại cốt lõi: `Tất cả`, `Thịnh hành`, `Mới tải lên`, `Phổ biến`.
  - Bổ sung nhóm khám phá: `Âm nhạc`, `Trò chơi`, `Tin tức`, `Trực tiếp`.
  - Nhận mảng `dynamicTopics` từ `discoveryEngine` dựa trên các chủ đề người dùng hay xem để hiển thị thêm các chip thông minh.

- [ ] **Step 2: Update styles in `FilterChips.css`**
  - Hỗ trợ cuộn mượt (`scroll-behavior: smooth`), ẩn thanh scrollbar thô, thêm hiệu ứng bóng mờ (shadow gradient) ở 2 mép nút cuộn.

- [ ] **Step 3: Verify build**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 4: Commit changes**
  ```bash
  git add puretube_web/src/components/Feed/FilterChips.tsx puretube_web/src/components/Feed/FilterChips.css
  git commit -m "feat(feed): enhance FilterChips with scroll buttons, content groups, and dynamic topics"
  ```

---

### Task 8: FeedPage Integration & End-to-End Discovery Experience (P0/P1/P2)

**Files:**
- Modify: `puretube_web/src/components/Feed/FeedPage.tsx`
- Modify: `puretube_web/src/App.tsx`

**Interfaces:**
- Integrates:
  - `ContinueWatchingShelf`
  - `FilterChips` (kèm `sort_by` và dynamic topics)
  - `discoveryEngine` (interleaving feed & blacklist filtering)
  - Continuation Token pagination via `<ContinuationItem />`
  - Toast notification cho hành động Hoàn tác (Undo)

- [ ] **Step 1: Update `FeedPage.tsx`**
  - Kết nối `libraryStore` và `discoveryEngine` để tính toán dynamic topics và nạp video cá nhân hóa.
  - Xử lý các chế độ chip: "Mới tải lên" (`sort_by: upload_date`), "Phổ biến" (`sort_by: view_count`), hoặc category.
  - Phân trang vô tận: Lưu `continuationToken` từ response API, khi cuộn xuống đáy gọi `fetchFeed` với `continuationToken` hiện tại và nối thêm video mới (loại trùng lặp).
  - Đặt `ContinueWatchingShelf` phía trên danh sách video.
  - Xử lý sự kiện ẩn video / chặn kênh: Hiển thị `<Toast />` có nút "Hoàn tác".
  - Kết nối click tác giả/kênh để chuyển sang view `channel`.

- [ ] **Step 2: Update `App.tsx` để hỗ trợ điều hướng kênh từ Feed**
  - Đảm bảo `onSelectChannel` chuyển sang trang kênh của tác giả chính xác.

- [ ] **Step 3: Verify build**
  Run: `cd puretube_web && bun run build:ui`
  Expected: PASS

- [ ] **Step 4: Commit changes**
  ```bash
  git add puretube_web/src/components/Feed/FeedPage.tsx puretube_web/src/App.tsx
  git commit -m "feat(feed): integrate discovery engine, continuation feed, continue shelf and undo toast"
  ```

---

### Task 9: End-to-End Verification & Production UI Build

**Files:**
- Test all suites
- Production Vite build

- [ ] **Step 1: Run complete test suite**
  Run: `cd puretube_web && bun test`
  Expected: Tất cả các test suites PASS 100%.

- [ ] **Step 2: Build production UI bundle**
  Run: `cd puretube_web && bun run build:ui`
  Expected: Build thành công trong thư mục `dist/`, không có lỗi cảnh báo TypeScript.

- [ ] **Step 3: Verification with curl commands**
  Kiểm tra các endpoints backend:
  - `curl -s "http://localhost:3000/api/feed?sort_by=upload_date" | jq .results[0]`
  - `curl -s "http://localhost:3000/api/explore?topic=music" | jq .results[0]`
  Expected: Trả về JSON hợp lệ với đầy đủ thông tin video.

- [ ] **Step 4: Commit final changes & update handoff documentation**
  ```bash
  git add .
  git commit -m "chore: complete Home & Discovery P0, P1, P2 full implementation"
  ```
