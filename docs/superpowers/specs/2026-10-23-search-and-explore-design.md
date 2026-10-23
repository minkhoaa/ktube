# Tài Liệu Thiết Kế Kỹ Thuật: Hệ Thống Tìm Kiếm & Khám Phá Toàn Diện (Search & Explore - P0, P1, P2)

> **Mã thiết kế**: `SPEC-SEARCH-EXPLORE-2026`  
> **Ngày phê duyệt**: 23/10/2026  
> **Trạng thái**: Chờ phê duyệt (Pending Approval)  
> **Mục tiêu**: Hiện thực hóa trọn vẹn toàn bộ các tính năng P0, P1, P2 cho phân hệ Tìm kiếm & Khám phá trên PureTube Web chuẩn YouTube Advanced Search  

---

## 1. Intent & The Why (Mục Đích & Động Lực)
Tìm kiếm là cổng vào quan trọng bậc nhất của trải nghiệm video streaming. Trong một ứng dụng tôn trọng quyền riêng tư (Privacy-First) như PureTube, người dùng không đăng nhập tài khoản Google nhưng vẫn mong muốn khả năng tìm kiếm chính xác, bộ lọc linh hoạt chuẩn YouTube Advanced Search, lịch sử tìm kiếm cục bộ tiện lợi, và các tính năng thông minh (gợi ý cá nhân hóa, phát hiện lỗi chính tả, nhận diện từ đồng nghĩa và tìm kiếm trong kênh).

Hiện tại, `puretube_web` mới chỉ hỗ trợ tìm kiếm cơ bản (video/kênh) với vài bộ lọc đơn sơ, chưa có lịch sử tìm kiếm, chưa lọc theo đặc tính (HD, phụ đề, trực tiếp), chưa có loại Shorts/Playlist, chưa tìm kiếm trong kênh, và hoàn toàn thiếu các tính năng thông minh P2.

Bản thiết kế này chuẩn hóa toàn bộ kiến trúc từ backend InnerTube đến frontend Preact UI, mang lại trải nghiệm tìm kiếm tương đương hoặc ưu việt hơn YouTube chính thức mà vẫn bảo vệ tuyệt đối dữ liệu người dùng.

---

## 2. Goals, Non-Goals & Anti-Goals

### A. Goals (Mục tiêu bắt buộc đạt được)

#### P0: Cốt lõi & Trải nghiệm cơ bản
1. **Tìm kiếm đa dạng**: Tìm kiếm video, kênh, playlist theo từ khóa, tiêu đề và phần mô tả (snippet).
2. **Hiển thị danh sách kết quả trực quan**: Thẻ video chuẩn kèm thời lượng, thumbnail lazy load, kênh đăng, avatar, số lượt xem, ngày tải lên và snippet mô tả; thẻ kênh nổi bật với nút Đăng ký; thẻ playlist với số lượng video.
3. **Bộ lọc loại nội dung (Content Type Filter)**: Đầy đủ các loại: `Tất cả`, `Video`, `Shorts`, `Kênh` (Channel), `Danh sách phát` (Playlist).

#### P1: Mở rộng bộ lọc, Lịch sử & Tương tác nâng cao
1. **Gợi ý từ khóa thời gian thực (Autocomplete)**: Phản hồi nhanh dưới 150ms debounce với danh sách từ khóa gợi ý từ YouTube API.
2. **Lịch sử tìm kiếm cục bộ (Search History)**:
   - Lưu trữ tự động các từ khóa đã tìm kiếm vào `localStorage` (`libraryStore`).
   - Hiển thị danh sách tìm kiếm gần đây trong dropdown của SearchBox kèm biểu tượng đồng hồ (🕒).
   - Nút xóa nhanh từng từ khóa ($\times$) ngay trên dropdown và nút "Xóa toàn bộ lịch sử tìm kiếm".
3. **Bộ lọc nâng cao chuẩn YouTube**:
   - **Ngày tải lên (Upload Date)**: `Mọi lúc`, `Giờ qua`, `Hôm nay`, `Tuần này`, `Tháng này`, `Năm nay`.
   - **Thời lượng (Duration)**: `Mọi thời lượng`, `Dưới 4 phút` (Short), `4 - 20 phút` (Medium), `Trên 20 phút` (Long).
   - **Đặc điểm video (Features)**: `HD` (Độ nét cao), `Phụ đề (CC)`, `Trực tiếp (Live Stream)`.
   - **Sắp xếp theo (Sort By)**: `Độ liên quan` (Relevance), `Ngày tải lên` (Upload Date), `Lượt xem` (View Count), `Xếp hạng` (Rating).
4. **Tìm kiếm trong một kênh (In-channel Search)**:
   - Cho phép người dùng tìm kiếm video cụ thể thuộc về một kênh ngay trong giao diện `ChannelPage`.
5. **Truy vấn liên quan (Related Queries / Refinements)**:
   - Hiển thị dải thẻ chip các truy vấn liên quan ("Có thể bạn quan tâm", "Từ khóa liên quan") ở đầu/cuối kết quả tìm kiếm để mở rộng khám phá.

#### P2: Trí tuệ cục bộ & Tối ưu ngữ nghĩa (Local Intelligence & Semantics)
1. **Sửa lỗi chính tả từ khóa (Did you mean / Typo correction)**:
   - Nhận diện khi người dùng gõ sai chính tả (ví dụ: "son tung mtp" $\rightarrow$ "Sơn Tùng M-TP", "pythn" $\rightarrow$ "Python").
   - Hiển thị banner: "Có phải bạn muốn tìm: *[Từ khóa chuẩn]*?" kèm link click để chuyển ngay sang kết quả đã sửa.
2. **Nhận diện từ khóa đồng nghĩa (Synonyms Recognition)**:
   - Bản đồ ánh xạ ngữ nghĩa đa ngôn ngữ (Việt - Anh: nhạc $\leftrightarrow$ music/lofi, phim $\leftrightarrow$ movie, hướng dẫn $\leftrightarrow$ tutorial, đánh giá $\leftrightarrow$ review, hoạt hình $\leftrightarrow$ anime/animation).
   - Gợi ý chip mở rộng từ đồng nghĩa tương ứng.
3. **Tìm kiếm theo ngữ nghĩa (Intent Detection & Semantic Search)**:
   - Phát hiện ý định tìm kiếm (như nghe nhạc liên tục, xem livestream, tìm bài học) để tự động điều chỉnh ưu tiên kết quả và gợi ý bộ lọc thông minh.
4. **Gợi ý tìm kiếm cá nhân hóa (Personalized Search Suggestions)**:
   - Khi người dùng click vào khung tìm kiếm, kết hợp gợi ý từ:
     1. Lịch sử tìm kiếm gần đây.
     2. Chủ đề hoặc kênh người dùng xem nhiều nhất từ `libraryStore.history`.
     3. Kênh đã đăng ký (`libraryStore.subscriptions`).

### B. Non-Goals (Không thuộc phạm vi)
* Đồng bộ lịch sử tìm kiếm lên cloud / tài khoản Google (cam kết 100% Client-Side Privacy).
* Huấn luyện mô hình Deep Learning GPU trên server (không cần thiết vì đã có YouTube Search Core + Client Rule Engine).

### C. Anti-Goals (Tuyệt đối tránh)
* Không làm tăng độ trễ gõ phím trong ô tìm kiếm (SearchBox phải phản hồi < 16ms, giữ nguyên tốc độ mượt mà 60 FPS).
* Không gửi dữ liệu lịch sử tìm kiếm cá nhân của người dùng ra ngoài phạm vi thiết bị.
* Không phá vỡ luồng phát của Root Persistent Player khi người dùng thực hiện tìm kiếm hoặc áp dụng bộ lọc.

---

## 3. Constraints (Ràng Buộc Kỹ Thuật)
* **Backend**: Bun + Express + `youtubei.js` (InnerTube API). Các API `/api/search`, `/api/suggestions`, `/api/channel/search` có LRU Memory Cache tối thiểu 10 phút.
* **Frontend**: Preact (JSX) + TypeScript + Light DOM CSS Variables. Không cài thêm thư viện nặng (>20KB).
* **LocalStorage**: Sử dụng `puretube_library_v1` để đồng bộ nhất quán cùng Lịch sử xem và Kênh đăng ký.

---

## 4. Approaches Considered & Trade-offs (Các Hướng Tiếp Cận & Quyết Định)

### Phương án 1: Hybrid YouTube InnerTube + Local Privacy Intelligence — **ĐÃ ĐƯỢC CHỌN**
* **Mô tả**:
  - Tận dụng sức mạnh thuật toán tìm kiếm gốc của YouTube InnerTube cho P0 (video, channel, playlist, snippets) và P1 (các bộ lọc thời gian, thời lượng, đặc điểm, sorting, refinements).
  - Tầng Client & BFF xử lý lịch sử tìm kiếm, gợi ý cá nhân hóa từ `libraryStore`, bản đồ từ đồng nghĩa và bắt sự kiện sửa lỗi chính tả (`did_you_mean`).
* **Lý do chọn**: Độ trễ cực thấp (phản hồi UI 0ms, cache API 0.5ms), không tốn RAM thiết bị, tuyệt đối an toàn riêng tư và tích hợp hoàn hảo với hệ thống PureTube hiện hữu.

### Phương án 2: Tích hợp Mô hình Vector Embedding (Transformers.js / WASM) — **ĐÃ BỎ QUA**
* **Mô tả**: Chạy mô hình nhúng vector ngữ nghĩa trên trình duyệt hoặc server để tính toán embedding cho mỗi video.
* **Lý do bỏ qua**: Làm tăng dung lượng tải trang thêm 60-100MB, gây nghẽn CPU khi thiết bị cấu hình yếu, độ trễ tìm kiếm tăng thêm 1-2 giây mà kết quả ngữ nghĩa không vượt qua được mô hình phân tích tự nhiên của YouTube.

---

## 5. Architectural & Component Design (Thiết Kế Kiến Trúc Chi Tiết)

### A. Backend BFF Search Extensions (`server.ts`)

#### 1. Mở rộng Endpoint `GET /api/search`
* **Query Parameters**:
  - `q` (string, required): từ khóa tìm kiếm.
  - `upload_date` (string, optional): `'hour' | 'today' | 'this_week' | 'this_month' | 'this_year'`.
  - `duration` (string, optional): `'short' | 'medium' | 'long'`.
  - `type` (string, optional): `'video' | 'channel' | 'playlist' | 'shorts' | 'all'`.
  - `sort_by` (string, optional): `'relevance' | 'upload_date' | 'view_count' | 'rating'`.
  - `features` (string, optional, comma-separated): `'hd,subtitles,live'`.
* **Xử lý đặc biệt cho `type=shorts`**:
  - Khi người dùng lọc loại Shorts: Truy vấn dạng `q + ' #shorts'` hoặc lọc thời lượng `short` kèm duration `< 60s`.
* **Trích xuất dữ liệu trả về**:
  - `videos`: Mảng video (id, title, author, authorAvatar, duration, views, published, thumbnail, description, badges: HD/CC/LIVE).
  - `channels`: Mảng kênh (id, name, avatar, subscriberCount, description).
  - `playlists`: Mảng playlist (id, title, author, videoCount, thumbnail).
  - `correctedQuery`: Chuỗi từ khóa gợi ý nếu phát hiện gõ sai (`results.corrected_query` hoặc `did_you_mean`).
  - `refinements`: Mảng các từ khóa truy vấn liên quan gợi ý từ YouTube (`results.refinements`).
  - `hasContinuation`: boolean.

#### 2. Endpoint Mới `GET /api/channel/search`
* **Query Parameters**:
  - `channelId` (string, required): ID kênh.
  - `q` (string, required): Từ khóa tìm trong kênh.
* **Logic**:
  - Khởi tạo instance kênh qua `yt.getChannel(channelId)`.
  - Gọi phương thức `channel.search(q)`.
  - Trả về danh sách video kết quả thuộc kênh.

---

### B. Kho Lưu Trữ Cục Bộ & Lịch Sử Tìm Kiếm (`libraryStore.ts`)
* **Mở rộng `LibraryData`**:
  ```typescript
  export interface SearchHistoryItem {
    query: string;
    timestamp: number;
  }

  export interface LibraryData {
    history: HistoryEntry[];
    liked: HistoryEntry[];
    watchLater: HistoryEntry[];
    subscriptions: SubscriptionEntry[];
    searchHistory: SearchHistoryItem[];
  }
  ```
* **Các hàm quản trị Lịch sử tìm kiếm**:
  - `addSearchQuery(query: string): void`: Thêm từ khóa lên đầu, loại bỏ trùng lặp, tối đa 50 từ khóa.
  - `removeSearchQuery(query: string): void`: Xóa một từ khóa cụ thể.
  - `clearSearchHistory(): void`: Xóa trắng toàn bộ lịch sử tìm kiếm.
  - `getSearchHistory(): SearchHistoryItem[]`: Lấy danh sách lịch sử.

---

### C. Gợi Ý Cá Nhân Hóa & Từ Đồng Nghĩa (`searchIntelligence.ts`)
Một module client-side gọn nhẹ (`src/services/searchIntelligence.ts`) chịu trách nhiệm:
1. **Personalized Search Suggestions**:
   - Khi ô tìm kiếm rỗng hoặc bắt đầu gõ, tổng hợp:
     - Các từ khóa trong `searchHistory` khớp với từ đang gõ.
     - Các tên kênh đã đăng ký trong `subscriptions`.
     - Các chủ đề được xem nhiều trong `history`.
   - Trả về danh sách gợi ý kèm thẻ phân loại (`type: 'history' | 'suggestion' | 'personalized'`).
2. **Synonym & Intent Expansion**:
   - Bản đồ từ đồng nghĩa phổ cập:
     ```typescript
     const SYNONYM_MAP: Record<string, string[]> = {
       'nhac': ['lofi chill', 'nhạc trẻ', 'edm', 'acoustic'],
       'phim': ['phim ngắn', 'trailer', 'review phim', 'phim chiếu rạp'],
       'game': ['gameplay', 'highlights', 'livestream game', 'walkthrough'],
       'lap trinh': ['coding tutorial', 'javascript', 'python', 'hướng dẫn lập trình'],
       'hoc': ['bài giảng', 'course', 'hướng dẫn', 'kiến thức']
     };
     ```
   - Sinh ra các chip gợi ý "Có thể bạn muốn tìm thêm về: [từ đồng nghĩa]".
3. **Intent Detection**:
   - Nhận diện từ khóa mang tính chất `live` ("trực tiếp", "live", "stream") $\rightarrow$ Tự động gợi ý gắn bộ lọc Live.
   - Nhận diện từ khóa mang tính chất `shorts` ("shorts", "tiktok", "ngắn") $\rightarrow$ Tự động gợi ý mở tab Shorts.

---

### D. Cải Tiến Thành Phần Giao Diện (Preact UI)

#### 1. Nâng cấp Thanh Tìm Kiếm (`SearchBox.tsx`)
* **Dropdown Thông Minh 3 Tầng**:
  - Khi click vào ô tìm kiếm (chưa gõ chữ): Hiển thị danh sách Lịch sử tìm kiếm gần đây (biểu tượng 🕒) kèm nút $\times$ bên phải để xóa nhanh từng mục và nút "Xóa tất cả" ở chân dropdown.
  - Khi bắt đầu gõ chữ:
    - Nhóm 1: Các mục trong lịch sử tìm kiếm khớp với từ khóa (biểu tượng 🕒 tím).
    - Nhóm 2: Các gợi ý cá nhân hóa từ kênh đăng ký / sở thích (biểu tượng ✨ vàng).
    - Nhóm 3: Các gợi ý từ YouTube API (`/api/suggestions`) (biểu tượng 🔍).
* **Phím tắt**: Điều hướng $\uparrow$ / $\downarrow$ chọn gợi ý, `Enter` để tìm kiếm, `Escape` để đóng dropdown.

#### 2. Nâng cấp Bộ Lọc Tìm Kiếm (`FilterDrawer.tsx`)
* Bố cục 5 cột responsive chuẩn YouTube Advanced Search:
  1. **Ngày tải lên**: Mọi lúc, Giờ qua, Hôm nay, Tuần này, Tháng này, Năm nay.
  2. **Thời lượng**: Mọi thời lượng, Dưới 4 phút, 4 - 20 phút, Trên 20 phút.
  3. **Loại nội dung**: Tất cả, Video, Shorts, Kênh, Danh sách phát.
  4. **Đặc điểm video (Multi-select)**:
     - [ ] Độ nét cao (HD)
     - [ ] Phụ đề (CC)
     - [ ] Trực tiếp (Live)
  5. **Sắp xếp theo**: Độ liên quan, Ngày tải lên, Lượt xem, Xếp hạng.
* Nút "Xóa bộ lọc" khi có bất kỳ tiêu chí nào đang áp dụng.

#### 3. Cải Tiến Trang Kết Quả Tìm Kiếm (`SearchResults.tsx`)
* **Banner Sửa Lỗi Chính Tả (Typo Correction Banner)**:
  - Nếu backend trả về `correctedQuery`: Hiển thị thanh thông báo nổi bật:
    > "Có phải bạn muốn tìm: **[Từ khóa chuẩn]**?"
    - Click vào từ khóa chuẩn sẽ thực hiện ngay tìm kiếm mới với từ khóa đúng.
* **Thanh Truy Vấn Liên Quan (Related Queries Shelf)**:
  - Hiển thị dải chip cuộn ngang các từ khóa liên quan (`refinements`) ngay bên dưới banner chính tả hoặc phía trên danh sách kết quả.
  - Bấm vào chip sẽ tìm kiếm ngay từ khóa đó.
* **Thẻ Danh Sách Phát (`PlaylistCard.tsx`)**:
  - Hiển thị thumbnail với huy hiệu số lượng video (ví dụ: "15 video"), tiêu đề playlist, tên người tạo, và nút "Xem toàn bộ danh sách phát".
* **Thẻ Shorts Trong Kết Quả**:
  - Nếu kết quả là video Shorts (hoặc khi lọc loại Shorts), hiển thị theo khung dọc 9:16 có huy hiệu ⚡ Shorts màu đỏ.

#### 4. Tìm Kiếm Trong Kênh (`ChannelPage.tsx`)
* Bổ sung thanh tìm kiếm thu nhỏ ngay trên thanh menu tab của trang Kênh (bên cạnh tab "Trang chủ", "Video", "Giới thiệu").
* Cho phép gõ từ khóa và tìm kiếm trực tiếp các video của kênh này mà không bị lẫn video của kênh khác.

---

## 6. What's Left to the Builder (Quyết Định Triển Khai Dành Cho Builder)
* Lựa chọn cấu trúc lưu trữ và debounce tối ưu cho `searchHistory` trong `localStorage` (giới hạn an toàn 50 mục để tiết kiệm bộ nhớ).
* Bố cục CSS Grid linh hoạt cho FilterDrawer khi hiển thị trên màn hình điện thoại di động (<600px: dạng accordion cuộn dọc).
* Xử lý trường hợp không có kết quả tìm kiếm (Empty State): Hiển thị gợi ý các từ khóa thịnh hành để người dùng bấm thử lại.

---

## 7. Verification & Acceptance Criteria (Tiêu Chí Nghiệm Thu)

### A. Kiểm thử Tự động (`bun test`)
1. **Backend Tests (`search.api.test.ts`)**:
   - Test endpoint `/api/search` với các bộ lọc `type` (video, channel, playlist, shorts).
   - Test endpoint `/api/search` với `features` (hd, subtitles, live) và `sort_by`.
   - Test endpoint `/api/channel/search` trả về video của kênh đúng chuẩn.
   - Test xử lý `did_you_mean` và `refinements`.
2. **Library Store Tests (`libraryStore.test.ts`)**:
   - Test thêm từ khóa vào lịch sử tìm kiếm, loại trừ trùng lặp, giới hạn 50 mục.
   - Test xóa từng từ khóa và xóa toàn bộ lịch sử tìm kiếm.
3. **Search Intelligence Tests (`searchIntelligence.test.ts`)**:
   - Test khớp từ khóa đồng nghĩa và sinh chip gợi ý.
   - Test phân loại ý định tìm kiếm (Live / Shorts / Study).

### B. Kiểm thử Trải Nghiệm Người Dùng (Manual & Browser Verification)
1. Gõ từ khóa sai chính tả (ví dụ: "pythn programming") $\rightarrow$ Thấy banner gợi ý "Python programming" và click vào tìm được.
2. Mở SearchBox $\rightarrow$ Thấy danh sách các từ khóa đã tìm trước đó, bấm nút $\times$ xóa được từng từ.
3. Bật Filter Drawer $\rightarrow$ Chọn lọc loại "Playlist" hoặc "Shorts" hoặc đặc tính "Phụ đề" $\rightarrow$ Kết quả lọc hiển thị chính xác.
4. Vào trang một kênh bất kỳ $\rightarrow$ Sử dụng thanh tìm kiếm trong kênh $\rightarrow$ Kết quả hiển thị đúng video của kênh đó.
