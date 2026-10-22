# Tài liệu Thiết Kế Kiến Trúc: YouTube-Grade Frontend & Persistent Streaming Architecture

> **Mã thiết kế**: SPEC-20261022-PURETUBE-FRONTEND  
> **Ngày tạo**: 22/10/2026  
> **Trạng thái**: Chờ phê duyệt (Pending Approval)  
> **Dự án**: PureTube Web (`puretube_web`)  
> **Tiêu chuẩn tham chiếu**: Phân tích thực nghiệm YouTube Kevlar Web Architecture  

---

## 1. Bối cảnh & Mục tiêu (Intent & The Why)

### 1.1. Bối cảnh hiện tại
`puretube_web` là ứng dụng web streaming hiệu năng cao chạy trên Bun + Express + YouTube.js (InnerTube VisionOS Client) + Hls.js + Preact + Vite.
Ở phiên làm việc trước, backend đã được tối ưu triệt để:
* TTFB video chunk đạt ~217ms.
* Bộ đệm RAM LRU Cache đạt thời gian phản hồi API ~0.5ms.
* Hỗ trợ tự động lồng tiếng Tiếng Việt (Multi-audio track).
* Hover speculative preloading cho thumbnail.

Tuy nhiên, kiến trúc frontend hiện tại trong `puretube_web/src/App.tsx` còn mang nặng nhược điểm của các SPA thông thường:
1. **Unmount toàn bộ trang cũ khi chuyển route**: Chuyển từ `feed` sang `watch` sẽ destroy hoàn toàn `FeedPage`. Khi người dùng quay lại trang chủ, feed bị load lại từ đầu, mất toàn bộ vị trí cuộn chuột, DOM bị xóa sạch và phải re-render.
2. **Player bị cô lập bên trong `WatchPage`**: Rời khỏi trang xem video sẽ ngắt đứt thẻ `<video>` và luồng HLS, không thể vừa nghe nhạc/xem video vừa tìm kiếm hay lướt feed.
3. **Thiếu các tính năng giao diện cốt lõi**: Chưa có Search Autocomplete real-time, chưa có bình luận, chưa có bộ lọc topics/chips, chưa có phân trang vô tận chuẩn.

### 1.2. Mục tiêu (Goals)
1. **0ms Page Switch & Keep-Alive**: Áp dụng mô hình DOM Node Recycling của YouTube. Giữ nguyên 100% DOM, state, và vị trí cuộn của Feed và Search khi chuyển đổi qua lại.
2. **Persistent Root Player & Miniplayer xuyên suốt**: Đưa Player lên tầng root (`App.tsx`). Video phát liền mạch không ngắt quãng giữa chế độ Xem toàn phần (Docked trong WatchPage) và Chế độ thu nhỏ nổi (Miniplayer ở góc dưới phải khi duyệt Feed/Search).
3. **Chuẩn hóa Infinite Scroll bằng Continuation Pattern**: Sử dụng `IntersectionObserver` với component `<ContinuationItem>` duy nhất cho mọi danh sách dài (Feed, Search, Comments, Related).
4. **Centralized Thumbnail Observer**: Thay thế các observer rời rạc bằng 1 observer tập trung ở root để tối ưu RAM và FPS khi cuộn nhanh.
5. **Hoàn thiện trọn bộ Giao diện chuẩn YouTube**:
   * Top Navbar: Gợi ý tìm kiếm thời gian thực (`/api/suggestions`), Theme switch mượt mà.
   * Watch Page 2 cột: Cột trái (Player, Info, Action buttons, Description rút gọn, Comments lazy-load), Cột phải (Related videos, Autoplay).
   * Sidebar linh hoạt: Chuyển đổi giữa Mini-sidebar (dạng rail) và Full-sidebar (mở rộng).
   * Filter Chips bar cho trang chủ.

### 1.3. Phi mục tiêu (Non-goals) & Chống mục tiêu (Anti-goals)
* **Non-goals**: Không triển khai tài khoản Google đăng nhập thực tế (giữ nguyên mô hình phi tài khoản bảo vệ quyền riêng tư).
* **Anti-goals**: 
  * Tuyệt đối không để xảy ra hiện tượng gián đoạn phát video (audio cut/re-buffer) khi người dùng bấm chuyển giữa WatchPage và Feed/Search.
  * Không sử dụng Shadow DOM cho các component giao diện (tuân thủ phát hiện thực tế từ YouTube: dùng Light DOM + CSS scoping để tối đa hóa tốc độ cascade và giảm overhead bộ nhớ).

---

## 2. Các phương án kiến trúc đã cân nhắc (Approaches)

### Phương án A: Kiến trúc Dựng UI trước rồi ghép nối lõi (UI-First)
* *Mô tả*: Dựng xong toàn bộ UI (Navbar, Comments, Watch 2 cột) rồi mới refactor Player và Router.
* *Nhược điểm*: Rủi ro cao, nợ kỹ thuật lớn vì khi di dời Player ra root sẽ phải đập đi viết lại toàn bộ CSS layout của WatchPage và luồng event props.

### Phương án B: Triển khai theo từng màn hình độc lập (Screen-by-Screen)
* *Mô tả*: Làm xong Feed, sang Search, rồi đến Watch.
* *Nhược điểm*: Player và Router là các thành phần xuyên suốt (cross-cutting); cô lập từng trang làm cho tính năng Miniplayer bị trì hoãn tới tận bước cuối.

### Phương án C: Kiến trúc Từng Tầng (Layer-by-Layer: Core Platform $\rightarrow$ Data/Continuation $\rightarrow$ UI Details) — **ĐÃ ĐƯỢC CHỌN**
* *Lý do chọn*: Xây dựng nền móng vững chắc từ Core State và Persistent Player trước. Đảm bảo tính năng phát xuyên trang hoạt động ngay lập tức, sau đó phát triển Data Layer và hoàn thiện UI trên một kiến trúc không có nợ kỹ thuật.

---

## 3. Thiết kế Kỹ thuật Chi tiết theo Từng Tầng (Detailed Architecture)

```
+------------------------------------------------------------------------------------+
|                                      App.tsx                                       |
|  +------------------------------------------------------------------------------+  |
|  |                  Global State Store (Preact Signals / Hooks)                 |  |
|  |  view: 'feed' | 'search' | 'watch'  |  activeVideoId  |  playerDockState      |  |
|  +------------------------------------------------------------------------------+  |
|                                                                                    |
|  +-------------------------+  +-------------------------------------------------+  |
|  |        Navbar           |  |           Persistent Player Container           |  |
|  | (Search Autocomplete,   |  |   Mode: DOCKED (in Watch) / MINIPLAYER (Bottom)  |  |
|  |  Theme, Voice, Logo)    |  |   Thẻ <video> & Hls.js instance chạy liên tục   |  |
|  +-------------------------+  +-------------------------------------------------+  |
|                                                                                    |
|  +------------------------------------------------------------------------------+  |
|  |                Keep-Alive Main Content Area (DOM Recycling)                  |  |
|  |                                                                              |  |
|  |  +------------------------+ +-----------------------+ +--------------------+ |  |
|  |  |      FeedPageContainer | |  SearchResultsContainer| | WatchPageContainer | |  |
|  |  | (display: view==='feed'| | (display: view==='search| | (display: view===| |  |
|  |  |   ? 'block' : 'none')  | |    ? 'block' : 'none') | | 'watch'?'flex':'none|  |
|  |  |                        | |                       | |                      |  |
|  |  | * Chips Filter Bar     | | * Filter Bar (Date/Len| | * Player Dock Slot | |  |
|  |  | * Video Grid 3-4 cols  | | * Video/Channel Cards | | * Video Meta & Acts| |  |
|  |  | * ContinuationItem     | | * ContinuationItem    | | * Collapsible Desc | |  |
|  |  |                        | |                       | | * Comments (Lazy)  | |  |
|  |  |                        | |                       | | * Related Sidebar  | |  |
|  |  +------------------------+ +-----------------------+ +--------------------+ |  |
|  +------------------------------------------------------------------------------+  |
|                                                                                    |
|  +------------------------------------------------------------------------------+  |
|  |              Centralized Thumbnail Observer (Singleton in App)               |  |
|  +------------------------------------------------------------------------------+  |
+------------------------------------------------------------------------------------+
```

---

### TẦNG 1: CORE STATE, PERSISTENT PLAYER & KEEP-ALIVE ROUTER

#### 1.1. Quản lý Trạng thái Toàn cục (Global State Store)
Tạo file `src/services/store.ts` quản lý trạng thái tập trung:
* `currentView`: `'feed' | 'search' | 'watch'`
* `activeVideo`: `{ id: string, title?: string, author?: string, thumbnail?: string } | null`
* `playerState`:
  * `mode`: `'docked' | 'miniplayer' | 'hidden'`
  * `isPlaying`: boolean
  * `currentTime`: number
  * `duration`: number
  * `volume`: number
  * `isMuted`: boolean
  * `activeAudioTrack`: string
  * `availableAudioTracks`: Array<{ id: string, label: string, language: string }>
* `searchState`: `{ query: string, results: any[], continuationToken: string | null }`
* `feedState`: `{ videos: any[], selectedTopic: string, continuationToken: string | null }`

#### 1.2. Persistent Player & Miniplayer Architecture
* **Vị trí**: Đặt component `<PersistentPlayer />` tại `App.tsx`.
* **Cơ chế Reparenting / Positioning**:
  * Khi `currentView === 'watch'`:
    * Player neo vào `.player-dock-slot` của `WatchPage` thông qua CSS layout linh hoạt hoặc dynamic portal container.
  * Khi `currentView !== 'watch'` và `activeVideo !== null`:
    * **Desktop (>= 656px)**: Neo cố định ở góc dưới bên phải màn hình (`bottom: 24px; right: 24px; width: 400px; height: 225px; z-index: 1000; box-shadow: 0 8px 24px rgba(0,0,0,0.5); border-radius: 12px; overflow: hidden;`).
    * **Mobile (< 656px)**: Neo thành thanh Bottom Floating Bar rộng 100% phía trên mép dưới màn hình, hiển thị video mini bên trái kèm tiêu đề và nút Play/Pause, Close bên phải (chuẩn YouTube Mobile Web).
  * **Các nút điều khiển trên Miniplayer**:
    * Nút Play/Pause.
    * Nút Mở rộng ($\nearrow$): Điều hướng URL về `/?v=${activeVideo.id}` và chuyển view sang `'watch'` ngay lập tức.
    * Nút Đóng ($\times$): Dừng luồng stream Hls.js, xóa `activeVideo`, ẩn Miniplayer.
  * Thẻ `<video>` và instance `Hls.js` **không bao giờ bị re-mount** khi chuyển view. Video tiếp tục phát liền mạch.

#### 1.3. Page Instance Recycling (Keep-Alive Routing)
Trong `App.tsx`, thay thế router unmount cũ bằng cấu trúc lưu giữ DOM:
```tsx
<div className="keep-alive-viewport">
  <div className="page-slot feed-slot" style={{ display: view === 'feed' ? 'block' : 'none' }}>
    <FeedPage onSelectVideo={handlePlayVideo} />
  </div>
  <div className="page-slot search-slot" style={{ display: view === 'search' ? 'block' : 'none' }}>
    <SearchResults query={searchQuery} onSelectVideo={handlePlayVideo} />
  </div>
  <div className="page-slot watch-slot" style={{ display: view === 'watch' ? 'flex' : 'none' }}>
    <WatchPage videoId={currentVideoId} onSelectVideo={handlePlayVideo} />
  </div>
</div>
```
* Khi chuyển từ `feed` sang `watch`, vị trí cuộn chuột của `window` cho feed được lưu vào `feedScrollTop`. Khi quay lại, khôi phục ngay lập tức `window.scrollTo(0, feedScrollTop)`.

---

### TẦNG 2: DATA LAYER, CONTINUATION & CENTRALIZED OBSERVERS

#### 2.1. Nâng cấp Backend BFF (`server.ts`)
Bổ sung 2 endpoint thiết yếu:
1. `GET /api/suggestions?q=:query`:
   * Gọi `yt.getSearchSuggestions(query)` qua YouTube.js InnerTube.
   * Trả về mảng chuỗi gợi ý: `["lofi hip hop", "lofi chill", "lofi study", ...]`.
   * Cache kết quả 15 phút.
2. `GET /api/comments?v=:videoId&token=:token?`:
   * Gọi `yt.getComments(videoId, token)` qua YouTube.js.
   * Trả về:
     ```json
     {
       "commentsCount": "2.4M",
       "comments": [
         {
           "id": "...",
           "author": "...",
           "avatar": "...",
           "content": "...",
           "publishedTime": "...",
           "likeCount": "...",
           "replyCount": 0
         }
       ],
       "continuationToken": "..."
     }
     ```

#### 2.2. Component Chuẩn `<ContinuationItem />`
* Tạo component `src/components/Common/ContinuationItem.tsx`.
* Nhận props: `token: string | null`, `onLoadMore: (token: string) => Promise<void>`, `loadingText?: string`.
* Sử dụng `IntersectionObserver` với `rootMargin: '400px'` để kích hoạt request trước khi người dùng chạm đáy.

#### 2.3. Centralized Thumbnail Observer (`src/services/imageObserver.ts`)
* Tạo Singleton Observer cho toàn ứng dụng.
* Mọi ảnh thumbnail được render dưới dạng: `<img data-src={thumbnailUrl} alt={title} className="yt-lazy-thumb" />`.
* Khi vào viewport (+200px), observer gán `src = data-src`, kích hoạt hiệu ứng fade-in mượt mà và unobserve phần tử.

---

### TẦNG 3: CHI TIẾT GIAO DIỆN & TÍNH NĂNG (FULL YOUTUBE UI)

#### 3.1. Top Navigation Bar (`Navbar.tsx`)
* **Logo**: SVG chuẩn YouTube kèm badge quốc gia `VN`.
* **Search Box thông minh**:
  * Input có nút xóa nhanh ($\times$) khi có text.
  * Dropdown hiển thị danh sách gợi ý từ `/api/suggestions`.
  * Hỗ trợ bàn phím: phím Mũi tên Lên/Xuống để duyệt gợi ý, Enter để tìm kiếm, Escape để đóng dropdown.
  * Biểu tượng Tìm kiếm giọng nói (Voice Search).
* **Tiện ích bên phải**: Nút chuyển đổi Dark/Light mode, Avatar giả lập.

#### 3.2. Collapsible Sidebar (`Sidebar.tsx`)
* Hỗ trợ 2 chế độ:
  1. **Mini Sidebar (Rail)**: Hiển thị icon + chữ nhỏ (Trang chủ, Shorts, Đăng ký, Bạn) khi người dùng đóng sidebar hoặc trên màn hình vừa.
  2. **Full Sidebar (Drawer)**: Mở rộng đầy đủ các nhóm menu chính, nhóm Khám phá (Âm nhạc, Gaming, Tin tức), và footer bản quyền.

#### 3.3. Feed Page (`FeedPage.tsx`)
* **Filter Chips Bar**: Thanh trượt ngang chứa các danh mục: "Tất cả", "Âm nhạc", "Trò chơi", "Tin tức", "Hoạt hình", "Lofi", "Mới tải lên". Bấm vào chip sẽ lọc nhanh feed hoặc tìm kiếm theo chủ đề.
* **Lưới Video**: 3-4 cột trên desktop, 1-2 cột trên mobile. Bo góc thumbnail 12px, badge thời lượng góc phải dưới, avatar tròn, hover preloading.

#### 3.4. Watch Page (`WatchPage.tsx` - Bố cục 2 cột)
* **Cột trái (Chính)**:
  * Khung neo Player lớn (`.player-dock-slot`).
  * Tiêu đề video to đậm chuẩn YouTube.
  * Hàng tác giả: Avatar kênh, Tên kênh có tick xác minh, số subscriber, nút "Đăng ký" (màu đen/trắng tương phản cao).
  * Cụm nút hành động hình viên thuốc (Pill shape): Like/Dislike (gộp), Chia sẻ, Tải xuống, Lưu danh sách.
  * Hộp mô tả rút gọn (Collapsible Description Box): Mặc định hiện 3 dòng, bấm "Thêm" để mở rộng xem toàn bộ description, số lượt xem, ngày đăng.
  * Khu vực Bình luận: Hiển thị tổng số bình luận, nạp theo đợt qua `<ContinuationItem />` khi cuộn tới.
* **Cột phải (Đề xuất liên quan)**:
  * Danh sách video đề xuất (thumbnail bên trái tỉ lệ 168x94, tiêu đề 2 dòng bên phải).
  * Công tắc Tự động phát (Autoplay toggle switch).

---

## 4. Kế hoạch Kiểm thử & Tiêu chí Nghiệm thu (Verification & Acceptance Criteria)

1. **Kiểm thử Persistent Player & Miniplayer**:
   * Đang phát một video bất kỳ, bấm click Logo YouTube hoặc tìm kiếm từ khóa mới $\rightarrow$ Video **không bị dừng**, tự trượt thành Miniplayer ở góc phải tiếp tục phát tiếng & hình.
   * Trên Miniplayer, bấm nút $\nearrow$ $\rightarrow$ Trở lại WatchPage của video đó ngay lập tức tại đúng giây đang phát.
2. **Kiểm thử Keep-Alive & Scroll Position**:
   * Cuộn FeedPage xuống 10 video (khoảng 2.000px) $\rightarrow$ Bấm xem 1 video $\rightarrow$ Bấm nút Back của trình duyệt hoặc click Logo $\rightarrow$ FeedPage hiển thị lại trong **0ms**, vị trí cuộn giữ nguyên đúng 2.000px, không bị giật hay load lại.
3. **Kiểm thử Backend Suggestions & Comments**:
   * Gõ chữ "lofi" trong ô tìm kiếm $\rightarrow$ Dropdown xuất hiện ngay danh sách gợi ý trong dưới 100ms.
   * Mở trang Watch $\rightarrow$ Khi chưa cuộn xuống, network chưa gọi `/api/comments`. Cuộn tới phần bình luận $\rightarrow$ Gọi API và hiển thị bình luận mượt mà.
4. **Kiểm thử Multi-audio Lồng tiếng**:
   * Tiếp tục đảm bảo video có audio Tiếng Việt (như MrBeast) tự động chọn audio Tiếng Việt và cho phép chuyển đổi ngôn ngữ trong cài đặt Player.
5. **Kiểm thử Test Suite**:
   * `bun test` đảm bảo 100% các test case backend & streaming pass.
