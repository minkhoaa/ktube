# Search & Explore (P0, P1, P2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Triển khai toàn diện bộ tính năng Tìm kiếm & Khám phá (Search & Explore - P0, P1, P2) chuẩn YouTube Advanced Search cho PureTube Web, bao gồm lọc đa chiều (Shorts, Playlist, HD, Phụ đề, Live), lưu/xóa lịch sử tìm kiếm cục bộ, tìm kiếm trong kênh, hiển thị truy vấn liên quan, banner sửa lỗi chính tả, và gợi ý cá nhân hóa thông minh.

**Architecture:** Kiến trúc kết hợp Hybrid YouTube InnerTube BFF + Client-Side Privacy Intelligence. Backend mở rộng các tham số lọc `yt.search` và thêm endpoint `GET /api/channel/search`; `libraryStore` quản lý lịch sử tìm kiếm cục bộ an toàn trên `localStorage`; `searchIntelligence.ts` nhận diện từ đồng nghĩa và phối hợp gợi ý cá nhân hóa không độ trễ; giao diện Preact SPA nâng cấp `SearchBox`, `FilterDrawer`, `SearchResults`, `PlaylistCard` và `ChannelPage`.

**Tech Stack:** Bun, Express, YouTube.js (InnerTube Web Client), Preact, TypeScript, Vite, LRU Cache, LocalStorage.

**Spec:** `docs/superpowers/specs/2026-10-23-search-and-explore-design.md`

## Global Constraints
* Toàn bộ mã nguồn chạy trên Bun runtime (`bun test`, `bun run dev`, `bun run build:ui`).
* Không phụ thuộc vào tài khoản Google hay gửi dữ liệu người dùng ra bên ngoài (100% Privacy-First).
* LRU Memory Cache cho các request tìm kiếm và gợi ý nhằm tránh rate limit và giữ TTFB < 5ms với dữ liệu đã cache.
* Giữ nguyên tính liên tục của Root Persistent Player khi người dùng tìm kiếm hoặc đổi bộ lọc.
* Giao diện nhạy bén, phản hồi gõ phím trong ô tìm kiếm < 16ms (60 FPS), không chèn thư viện nặng (>20KB).

## Review Focus
1. **Empty Query hoặc Whitespace Only**: Khi người dùng submit chuỗi rỗng hoặc chỉ có khoảng trắng, hệ thống không gọi API tìm kiếm vô nghĩa mà giữ nguyên hoặc hiển thị gợi ý.
2. **Missing Video ID hoặc Channel ID trong In-Channel Search**: Backend phải trả về mã lỗi 400 rõ ràng và client xử lý graceful fallback.
3. **Quá giới hạn 50 mục lịch sử tìm kiếm**: Thêm mục thứ 51 phải tự động drop mục cũ nhất (FIFO), không làm phình `localStorage`.
4. **Bộ lọc đặc tính đa chọn (Multi-select features)**: Khi chọn đồng thời cả `hd` và `subtitles`, tham số truy vấn phải nối đúng định dạng và InnerTube phải xử lý mà không bị lỗi 500.
5. **Kênh không có video nào khớp từ khóa tìm kiếm**: Hiển thị trạng thái Empty State thân thiện ("Không tìm thấy video nào khớp với từ khóa trong kênh này") kèm nút xóa bộ lọc.

---

### Task 1: Search Types, Interfaces & Library Store Search History Extension

**Files:**
- Modify: `puretube_web/src/types/index.ts`
- Modify: `puretube_web/src/services/libraryStore.ts`
- Modify: `puretube_web/src/services/libraryStore.test.ts`

**Interfaces:**
- Consumes: `LibraryData` từ `libraryStore.ts`
- Produces:
  - `SearchHistoryItem`: `{ query: string; timestamp: number }`
  - `PlaylistItem`: `{ id: string; title: string; author: string; videoCount: string; thumbnail: string }`
  - `SearchFilters`: `{ upload_date?: string; duration?: string; type?: string; sort_by?: string; features?: string[] | string }`
  - `SearchResultsResponse`: `{ videos: VideoItem[]; channels: ChannelItem[]; playlists: PlaylistItem[]; correctedQuery?: string; refinements?: string[]; hasContinuation?: boolean }`
  - Functions: `addSearchQuery(query: string): void`, `removeSearchQuery(query: string): void`, `clearSearchHistory(): void`, `getSearchHistory(): SearchHistoryItem[]`

- [ ] **Step 1: Write the failing tests in `libraryStore.test.ts`**

Thêm các test cases:
```typescript
test('manages search history with deduplication and cap at 50 items', () => {
  clearSearchHistory();
  expect(getSearchHistory()).toEqual([]);

  addSearchQuery('lofi chill');
  addSearchQuery('son tung mtp');
  addSearchQuery('lofi chill'); // duplicate should move to top

  const history = getSearchHistory();
  expect(history.length).toBe(2);
  expect(history[0].query).toBe('lofi chill');
  expect(history[1].query).toBe('son tung mtp');

  removeSearchQuery('lofi chill');
  expect(getSearchHistory().length).toBe(1);
  expect(getSearchHistory()[0].query).toBe('son tung mtp');

  clearSearchHistory();
  expect(getSearchHistory()).toEqual([]);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test src/services/libraryStore.test.ts`
Expected: FAIL with `clearSearchHistory is not defined`

- [ ] **Step 3: Implement Types in `src/types/index.ts` and Search History methods in `src/services/libraryStore.ts`**

1. Cập nhật `src/types/index.ts`:
   - Thêm `PlaylistItem`.
   - Cập nhật `SearchFilters` hỗ trợ `features` và `type` mở rộng (`'video' | 'channel' | 'playlist' | 'shorts' | 'all'`).
   - Thêm `SearchHistoryItem`.
2. Cập nhật `src/services/libraryStore.ts`:
   - Thêm `searchHistory: SearchHistoryItem[]` vào `LibraryData` và `loadInitialData`.
   - Viết các hàm `addSearchQuery`, `removeSearchQuery`, `clearSearchHistory`, `getSearchHistory` (giới hạn 50 mục, loại bỏ trùng lặp case-insensitive).

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test src/services/libraryStore.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/types/index.ts puretube_web/src/services/libraryStore.ts puretube_web/src/services/libraryStore.test.ts
git commit -m "feat(search): add search types and local search history store with unit tests"
```

---

### Task 2: Backend BFF Search Extensions: P0, P1 & Channel Search (`server.ts`)

**Files:**
- Modify: `puretube_web/server.ts`
- Create: `puretube_web/search.api.test.ts`

**Interfaces:**
- Consumes: YouTube.js `yt.search`, `yt.getChannel`, `MemoryCache`
- Produces:
  - `GET /api/search?q=...&type=...&features=...&sort_by=...&upload_date=...&duration=...`
    Response: `{ results: VideoItem[], channels: ChannelItem[], playlists: PlaylistItem[], correctedQuery: string | null, refinements: string[], hasContinuation: boolean }`
  - `GET /api/channel/search?channelId=...&q=...`
    Response: `{ results: VideoItem[], channelId: string, query: string }`

- [ ] **Step 1: Write the failing tests in `search.api.test.ts`**

Tạo `puretube_web/search.api.test.ts`:
```typescript
import { describe, test, expect } from 'bun:test';

describe('Search & Explore BFF API Extensions', () => {
  test('GET /api/search returns 400 when query is missing', async () => {
    const res = await fetch('http://localhost:3000/api/search');
    expect(res.status).toBe(400);
  });

  test('GET /api/search supports type=playlist and returns playlists array', async () => {
    const res = await fetch('http://localhost:3000/api/search?q=nhac+lofi&type=playlist');
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(Array.isArray(data.playlists)).toBe(true);
  });

  test('GET /api/search supports features filter (hd, live)', async () => {
    const res = await fetch('http://localhost:3000/api/search?q=news&features=live');
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(Array.isArray(data.results)).toBe(true);
  });

  test('GET /api/channel/search returns 400 if channelId or q is missing', async () => {
    const res = await fetch('http://localhost:3000/api/channel/search');
    expect(res.status).toBe(400);
  });

  test('GET /api/channel/search returns video list for specific channel', async () => {
    // Official channel ID: UCuAXFkgsw1L7xaCfnd5JJOw (Rick Astley)
    const res = await fetch('http://localhost:3000/api/channel/search?channelId=UCuAXFkgsw1L7xaCfnd5JJOw&q=Never');
    expect(res.status).toBe(200);
    const data = await res.json();
    expect(data.channelId).toBe('UCuAXFkgsw1L7xaCfnd5JJOw');
    expect(Array.isArray(data.results)).toBe(true);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test search.api.test.ts`
Expected: FAIL (endpoint `/api/channel/search` not found or playlists field missing)

- [ ] **Step 3: Implement Search Extensions & Channel Search in `puretube_web/server.ts`**

1. Trong route `app.get('/api/search')`:
   - Phân tích `features` (chuyển đổi chuỗi phân tách dấu phẩy thành mảng hoặc object InnerTube tương ứng: `hd`, `subtitles`, `live`).
   - Xử lý `type === 'shorts'`: Truy vấn kèm `#shorts` hoặc gán duration `short`.
   - Xử lý trích xuất `playlists` từ `results.playlists` (id, title, author, videoCount, thumbnail).
   - Trích xuất `correctedQuery` từ `results.corrected_query?.text || results.did_you_mean?.text || null`.
   - Trích xuất `refinements` từ `results.refinements || []`.
2. Bổ sung route `app.get('/api/channel/search')`:
   - Kiểm tra `channelId` và `q`.
   - Sử dụng `yt.getChannel(channelId)` sau đó gọi `channel.search(q)` (hoặc fallback `yt.search(\`${q} channelId:${channelId}\`, { type: 'video' })`).
   - Cache kết quả tìm kiếm kênh vào `channelCache`.
   - Trả về `{ results: videos, channelId, query: q }`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test search.api.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/server.ts puretube_web/search.api.test.ts
git commit -m "feat(search): extend /api/search with features/playlists/refinements and add /api/channel/search"
```

---

### Task 3: Client Search Intelligence: Personalized Suggestions, Synonyms & Intent Detection

**Files:**
- Create: `puretube_web/src/services/searchIntelligence.ts`
- Create: `puretube_web/src/services/searchIntelligence.test.ts`

**Interfaces:**
- Consumes: `libraryStore.ts` (`getLibraryData`, `getSearchHistory`)
- Produces:
  - `function getPersonalizedSuggestions(query: string): Array<{ text: string; type: 'history' | 'personalized' | 'suggestion' }>`
  - `function getSynonymExpansions(query: string): string[]`
  - `function detectQueryIntent(query: string): { isLive: boolean; isShorts: boolean; isMusic: boolean }`

- [ ] **Step 1: Write the failing tests in `searchIntelligence.test.ts`**

```typescript
import { describe, test, expect, beforeEach } from 'bun:test';
import { getPersonalizedSuggestions, getSynonymExpansions, detectQueryIntent } from './searchIntelligence';
import { addSearchQuery, clearSearchHistory } from './libraryStore';

describe('Search Intelligence Service', () => {
  beforeEach(() => {
    clearSearchHistory();
  });

  test('returns matching search history items first', () => {
    addSearchQuery('nhac lofi chill');
    addSearchQuery('hoc lap trinh python');

    const suggestions = getPersonalizedSuggestions('nhac');
    expect(suggestions.length).toBeGreaterThan(0);
    expect(suggestions[0].text).toBe('nhac lofi chill');
    expect(suggestions[0].type).toBe('history');
  });

  test('expands synonyms for known topics (e.g. nhac -> lofi, edm; phim -> trailer, movie)', () => {
    const musicSynonyms = getSynonymExpansions('nhạc');
    expect(musicSynonyms.length).toBeGreaterThan(0);
    expect(musicSynonyms.some(s => s.includes('lofi') || s.includes('chill'))).toBe(true);

    const codingSynonyms = getSynonymExpansions('lập trình');
    expect(codingSynonyms.some(s => s.includes('tutorial') || s.includes('coding'))).toBe(true);
  });

  test('detects intent correctly (live, shorts, music)', () => {
    expect(detectQueryIntent('xem bóng đá trực tiếp').isLive).toBe(true);
    expect(detectQueryIntent('video shorts vui nhộn').isShorts).toBe(true);
    expect(detectQueryIntent('nghe nhạc thư giãn').isMusic).toBe(true);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test src/services/searchIntelligence.test.ts`
Expected: FAIL with module not found

- [ ] **Step 3: Implement `src/services/searchIntelligence.ts`**

1. Khởi tạo bản đồ `SYNONYM_MAP` song ngữ Việt - Anh cho các chủ đề phổ biến (nhạc, phim, game, học/lập trình, tin tức).
2. Xây dựng hàm `detectQueryIntent` quét các từ khóa tín hiệu ("trực tiếp", "live", "shorts", "nhạc", "bài hát").
3. Xây dựng hàm `getPersonalizedSuggestions`:
   - Lọc từ `getSearchHistory()` những từ khóa chứa query.
   - Lọc từ `getLibraryData().subscriptions` những tên kênh chứa query.
   - Lọc từ `getLibraryData().history` các từ khóa tiêu đề phổ biến.
   - Sắp xếp ưu tiên: History $\rightarrow$ Subscribed Channels $\rightarrow$ Topic suggestions.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test src/services/searchIntelligence.test.ts`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/services/searchIntelligence.ts puretube_web/src/services/searchIntelligence.test.ts
git commit -m "feat(search): add search intelligence service for synonyms, intent and personalized suggestions"
```

---

### Task 4: SearchBox UI: History Dropdown, Fast Autocomplete, Badges & Voice Search

**Files:**
- Modify: `puretube_web/src/components/Navbar/SearchBox.tsx`
- Modify: `puretube_web/src/components/Navbar/SearchBox.css`

**Interfaces:**
- Consumes: `fetchSuggestions` (`api.ts`), `addSearchQuery`, `removeSearchQuery`, `clearSearchHistory`, `getPersonalizedSuggestions` (`searchIntelligence.ts`)
- Produces: Enhanced `SearchBox` component with full search history dropdown, fast keyboard navigation, delete button $\times$, and distinct suggestion badges.

- [ ] **Step 1: Update `SearchBox.tsx` to handle Search History & Personalized Suggestions**

1. Thêm trạng thái `historyItems` đọc từ `getSearchHistory()`.
2. Khi `onFocus` và `query` đang rỗng:
   - Hiển thị dropdown chứa danh sách lịch sử tìm kiếm gần đây.
   - Mỗi dòng lịch sử có icon 🕒, text từ khóa, và nút $\times$ (`removeSearchQuery`) để xóa ngay.
   - Chân dropdown có nút "Xóa toàn bộ lịch sử tìm kiếm" (`clearSearchHistory`).
3. Khi người dùng gõ phím:
   - Kết hợp `getPersonalizedSuggestions(query)` và `fetchSuggestions(query)`.
   - Hiển thị nhãn/biểu tượng phân biệt: 🕒 Lịch sử, ✨ Gợi ý cho bạn, 🔍 Tìm kiếm.
4. Khi submit form hoặc click vào gợi ý:
   - Gọi `addSearchQuery(finalQuery)`.
   - Đóng dropdown và kích hoạt `onSearch(finalQuery)`.

- [ ] **Step 2: Update `SearchBox.css` styling**

Bổ sung style cho:
- `.suggestion-item.history`: màu chữ tím/xanh nhạt đặc trưng cho lịch sử.
- `.remove-history-btn`: icon $\times$ căn phải, hover chuyển màu đỏ, `cursor: pointer`.
- `.clear-history-footer`: nút nhỏ ở chân dropdown để xóa hết.
- `.suggestion-badge`: tag "Gợi ý" hoặc "Lịch sử".

- [ ] **Step 3: Verify TypeScript build**

Run: `cd puretube_web && bun run build:ui`
Expected: PASS (không có lỗi build TypeScript / JSX)

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Navbar/SearchBox.tsx puretube_web/src/components/Navbar/SearchBox.css
git commit -m "feat(search): add search history and personalized suggestion dropdown to SearchBox"
```

---

### Task 5: FilterDrawer UI: YouTube Advanced Search 5-Column Grid

**Files:**
- Modify: `puretube_web/src/components/Search/FilterDrawer.tsx`
- Modify: `puretube_web/src/components/Search/FilterDrawer.css`

**Interfaces:**
- Consumes: `SearchFilters` from `src/types/index.ts`
- Produces: Enhanced `FilterDrawer` with 5 columns (Upload date, Duration, Type including Shorts & Playlist, Features multi-select: HD/CC/Live, Sort by).

- [ ] **Step 1: Update `FilterDrawer.tsx` logic**

1. Cập nhật cột **Loại (Type)**: Thêm `shorts` ("Shorts") và `playlist` ("Danh sách phát").
2. Bổ sung cột thứ 4: **Đặc điểm (Features)**:
   - Hỗ trợ multi-select bằng mảng `features?: string[]`:
     - `hd`: "Độ nét cao (HD)"
     - `subtitles`: "Phụ đề (CC)"
     - `live`: "Trực tiếp"
   - Checkbox hoặc chip toggle kích hoạt/hủy kích hoạt từng đặc điểm.
3. Cập nhật cột thứ 5: **Sắp xếp theo (Sort By)**: Thêm `rating` ("Xếp hạng").
4. Cập nhật nút "Xóa bộ lọc" khi bất kỳ trường nào có giá trị.

- [ ] **Step 2: Update `FilterDrawer.css` for 5-column responsive grid**

- Grid layout: `grid-template-columns: repeat(5, 1fr)` trên Desktop (>1024px).
- Responsive breakpoint: 2-3 cột trên Tablet, 1 cột Accordion trên Mobile (<600px).
- Style cho checkbox/chip đặc điểm được chọn (`active`).

- [ ] **Step 3: Verify TypeScript build**

Run: `cd puretube_web && bun run build:ui`
Expected: PASS

- [ ] **Step 4: Commit**

```bash
git add puretube_web/src/components/Search/FilterDrawer.tsx puretube_web/src/components/Search/FilterDrawer.css
git commit -m "feat(search): upgrade FilterDrawer to 5-column YouTube Advanced Search with features and content types"
```

---

### Task 6: Search Results Page: PlaylistCard, Typo Banner, Refinements Shelf & Badges

**Files:**
- Modify: `puretube_web/src/services/api.ts`
- Create: `puretube_web/src/components/Search/PlaylistCard.tsx`
- Create: `puretube_web/src/components/Search/PlaylistCard.css`
- Modify: `puretube_web/src/components/Search/SearchResults.tsx`
- Modify: `puretube_web/src/components/Search/SearchResults.css`

**Interfaces:**
- Consumes: `fetchSearch` (`api.ts`), `PlaylistItem` (`types/index.ts`), `getSynonymExpansions` (`searchIntelligence.ts`)
- Produces: Complete YouTube-like search results view with typo correction banner, related queries shelf, playlist rendering, and shorts badges.

- [ ] **Step 1: Update `fetchSearch` in `puretube_web/src/services/api.ts`**

Truyền `features` (chuyển mảng thành chuỗi phân tách dấu phẩy), nạp và trả về `playlists`, `correctedQuery`, `refinements`:
```typescript
export async function fetchSearch(
  query: string,
  filters?: SearchFilters
): Promise<{
  videos: VideoItem[];
  channels: ChannelItem[];
  playlists: PlaylistItem[];
  correctedQuery?: string;
  refinements?: string[];
  hasContinuation?: boolean;
}>
```

- [ ] **Step 2: Create `PlaylistCard.tsx` and `PlaylistCard.css`**

Tạo component hiển thị danh sách phát:
- Thumbnail có overlay góc phải biểu tượng danh sách phát + số lượng video (ví dụ: "▶ 24 video").
- Tiêu đề danh sách phát, tên tác giả, link "Xem toàn bộ danh sách phát".
- Khi click: Mở video đầu tiên vào Persistent Player.

- [ ] **Step 3: Update `SearchResults.tsx`**

1. Render **Typo Correction Banner** nếu `correctedQuery` tồn tại:
   - "Có phải bạn muốn tìm: `<a href="#" onClick={handleSearchCorrected}>`{correctedQuery}`</a>`?"
2. Render **Related Queries (Refinements) & Synonym Shelf**:
   - Dải chip cuộn ngang các từ khóa liên quan (`refinements`) và từ đồng nghĩa (`getSynonymExpansions(query)`).
   - Click vào chip sẽ thực hiện tìm kiếm từ khóa đó ngay.
3. Render **Playlists Section** nếu có kết quả danh sách phát.
4. Render **Badges** cho video: Thêm nhãn nhỏ `HD`, `CC`, `TRỰC TIẾP` (màu đỏ) trên video cards tương ứng.

- [ ] **Step 4: Verify UI build & Unit tests**

Run: `cd puretube_web && bun run build:ui && bun test`
Expected: ALL PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/services/api.ts puretube_web/src/components/Search/PlaylistCard.tsx puretube_web/src/components/Search/PlaylistCard.css puretube_web/src/components/Search/SearchResults.tsx puretube_web/src/components/Search/SearchResults.css
git commit -m "feat(search): add typo banner, related queries shelf, and PlaylistCard to SearchResults"
```

---

### Task 7: In-Channel Search UI (`ChannelPage.tsx`)

**Files:**
- Modify: `puretube_web/src/services/api.ts`
- Modify: `puretube_web/src/components/Channel/ChannelPage.tsx`
- Modify: `puretube_web/src/components/Channel/ChannelPage.css`

**Interfaces:**
- Consumes: `GET /api/channel/search` via `fetchChannelSearch` in `api.ts`
- Produces: Integrated in-channel search bar in `ChannelPage` allowing users to search videos of the current channel.

- [ ] **Step 1: Add `fetchChannelSearch` to `src/services/api.ts`**

```typescript
export async function fetchChannelSearch(channelId: string, query: string): Promise<VideoItem[]> {
  const res = await fetch(`/api/channel/search?channelId=${encodeURIComponent(channelId)}&q=${encodeURIComponent(query)}`);
  if (!res.ok) throw new Error('Failed to search channel');
  const data = await res.json();
  return data.results || [];
}
```

- [ ] **Step 2: Update `ChannelPage.tsx` with Search Input**

1. Thêm một ô nhập tìm kiếm nhỏ gọn cạnh các tab "Video", "Giới thiệu":
   - Biểu tượng kính lúp 🔍 có thể bấm để bung ra ô input tìm kiếm.
2. Khi submit tìm kiếm trong kênh:
   - Kích hoạt gọi `fetchChannelSearch(channel.id, channelSearchQuery)`.
   - Hiển thị danh sách kết quả kèm thanh thông báo:
     "Kết quả tìm kiếm cho: \"[từ khóa]\" trong kênh [tên kênh]" kèm nút `✕ Xóa tìm kiếm`.
   - Bấm `✕ Xóa tìm kiếm` sẽ đưa giao diện trở lại danh sách toàn bộ video gốc của kênh.

- [ ] **Step 3: Update `ChannelPage.css`**

Thêm định dạng cho `.channel-search-box`, `.channel-search-bar-input`, và `.channel-search-banner`.

- [ ] **Step 4: Verify UI build**

Run: `cd puretube_web && bun run build:ui`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add puretube_web/src/services/api.ts puretube_web/src/components/Channel/ChannelPage.tsx puretube_web/src/components/Channel/ChannelPage.css
git commit -m "feat(channel): add in-channel video search with reset controls"
```

---

### Task 8: End-to-End Verification & Full Regression Testing

**Files:**
- Modify: `puretube_web/search.api.test.ts`
- Run: Full test suite & manual browser verification

**Interfaces:**
- Consumes: All implemented Search & Explore features
- Produces: Clean test report, 100% tests passing, zero TypeScript errors.

- [ ] **Step 1: Run complete automated test suite**

Run: `cd puretube_web && bun test`
Expected: 100% passing across all test files (`search.api.test.ts`, `searchIntelligence.test.ts`, `libraryStore.test.ts`, `api.test.ts`, `feed.test.ts`, `cache.test.ts`, `stream.test.ts`, `player.test.ts`).

- [ ] **Step 2: Production UI Build Verification**

Run: `cd puretube_web && bun run build:ui`
Expected: Clean build without errors or warnings.

- [ ] **Step 3: Live Server Verification**

Kiểm tra live server với các truy vấn mẫu:
1. `curl -s "http://localhost:3000/api/search?q=lofi&type=playlist" | jq .playlists`
2. `curl -s "http://localhost:3000/api/search?q=news&features=live" | jq .results`
3. `curl -s "http://localhost:3000/api/channel/search?channelId=UCuAXFkgsw1L7xaCfnd5JJOw&q=Never" | jq .results`

- [ ] **Step 4: Final Documentation & Commit**

Cập nhật `HANDOFF.md` ghi nhận hoàn thành bộ tính năng Search & Explore (P0, P1, P2) và commit toàn bộ.
```bash
git add docs/ HANDOFF.md puretube_web/
git commit -m "chore(search): complete verification for Search & Explore P0, P1, P2 feature suite"
```
