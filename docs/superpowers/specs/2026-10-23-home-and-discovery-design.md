# Tài Liệu Thiết Kế Kỹ Thuật: Hệ Thống Trang Chủ & Khám Phá (Home & Discovery)

> **Mã thiết kế**: `SPEC-HOME-DISCOVERY-2026`  
> **Ngày phê duyệt**: 23/10/2026  
> **Trạng thái**: Chờ phê duyệt (Pending Approval)  
> **Mục tiêu**: Hiện thực hóa trọn vẹn các tính năng P0, P1, P2 cho Trang chủ PureTube Web  

---

## 1. Intent & The Why (Mục Đích & Động Lực)
PureTube là nền tảng streaming video bảo vệ quyền riêng tư người dùng (Privacy-First), không yêu cầu đăng nhập tài khoản Google nhưng vẫn mang lại trải nghiệm khám phá và cá nhân hóa tương đương hoặc vượt trội so với YouTube chính thức.

Trang chủ hiện tại của PureTube Web mới chỉ hiển thị danh sách tìm kiếm tĩnh theo từ khóa cố định, chưa có khả năng gợi ý đa dạng, chưa có infinite scroll thực sự, chưa có xem trước video khi rê chuột (Hover Preview), thiếu hàng "Tiếp tục xem", và chưa tận dụng kho dữ liệu cục bộ (`history`, `subscriptions`) để cá nhân hóa thông minh.

Việc triển khai toàn diện hệ thống **Trang chủ & Khám phá (P0 + P1 + P2)** sẽ biến PureTube Web thành một ứng dụng video streaming hoàn chỉnh, nhạy bén, sống động, đồng thời giữ vững 100% tính riêng tư cho người dùng.

---

## 2. Goals, Non-Goals & Anti-Goals

### A. Goals (Mục tiêu bắt buộc đạt được)
* **P0 - Cốt lõi & Trải nghiệm cơ bản**:
  1. Hiển thị danh sách video phong phú trên trang chủ dưới dạng responsive grid (2-4 cột tùy viewport).
  2. Phân loại nội dung rõ ràng: Video đề xuất, Video mới tải lên (`sort_by: upload_date`), Video phổ biến (`sort_by: view_count`), và danh mục theo chủ đề.
  3. Cuộn vô tận mượt mà (Infinite Scroll) với continuation token / pagination thực sự từ backend.
  4. Xem trước video khi rê chuột qua thumbnail (Hover Preview) sau 400ms debounce, phát video tắt tiếng (muted 240p/360p siêu nhẹ) và tự hủy khi chuột rời đi.
  5. Đầy đủ siêu dữ liệu: Tiêu đề, thumbnail lazy load, avatar kênh, tên kênh, lượt xem, thời gian đăng, huy hiệu thời lượng.
  6. Điều hướng chuẩn xác: Bấm vào video phát ngay, bấm vào avatar/tên kênh chuyển hướng mượt mà sang `ChannelPage`.
* **P1 - Cá nhân hóa cục bộ & Kiểm soát nội dung**:
  1. Gợi ý cá nhân hóa dựa trên lịch sử xem gần đây (`libraryStore.history`).
  2. Xen kẽ video từ các kênh người dùng đã đăng ký (`libraryStore.subscriptions`).
  3. Hàng ngang "Tiếp tục xem" (Continue Watching Shelf) ở đầu trang chủ cho các video xem dở (tiến trình 5% - 95%) kèm nút phát tiếp từ đúng giây đã dừng.
  4. Thanh Topic Chips cuộn ngang mượt mà, bao gồm cả danh mục lớn (Âm nhạc, Trò chơi, Tin tức, Trực tiếp) và các chủ đề động sinh ra từ sở thích.
  5. Menu ngữ cảnh 3 chấm trên mỗi thẻ video: "Không quan tâm" (Not interested) và "Không đề xuất kênh này" (Don't recommend channel) kèm hiệu ứng ẩn ngay lập tức và nút Hoàn tác (Undo).
* **P2 - Thuật toán tinh chỉnh & Khám phá thông minh**:
  1. Mô hình tính điểm sở thích có độ suy giảm theo thời gian (Time-decay interest scoring).
  2. Đảm bảo tỷ lệ nội dung khám phá mới lạ (Serendipity ~20-25%) để tránh bẫy lọc thông tin (filter bubble).
  3. Tự động điều chỉnh trọng số dựa trên tương tác thực tế (Like, xem hết >70%, bỏ qua nhanh <10s).
  4. Blacklist video và kênh bị từ chối được lưu trữ an toàn trong `libraryStore` và loại trừ triệt để khỏi toàn bộ feed.

### B. Non-Goals (Không thuộc phạm vi)
* Đồng bộ dữ liệu lịch sử hoặc đăng ký lên cloud/tài khoản Google (PureTube cam kết Local-First & Zero-Telemetry).
* Bình luận hoặc đăng video mới từ phía người dùng (PureTube tập trung vào Consumer Discovery & Streaming).

### C. Anti-Goals (Tuyệt đối tránh)
* Không gửi lịch sử xem hoặc danh sách kênh của người dùng lên máy chủ backend hoặc bất kỳ bên thứ ba nào. Toàn bộ thuật toán tính điểm và lọc blacklist phải chạy 100% trên trình duyệt.
* Không làm lag hoặc nghẽn giao diện khi cuộn trang hoặc khi kích hoạt hover preview. Hover preview phải giới hạn độ phân giải thấp nhất (240p/360p) và giải phóng bộ nhớ ngay khi chuột rời card.
* Không làm gián đoạn luồng phát video của Root Persistent Player khi người dùng tương tác với Trang chủ.

---

## 3. Constraints (Ràng Buộc Kỹ Thuật)
* **Backend**: Bun + Express + `youtubei.js` (InnerTube API). Các truy vấn phải có in-memory LRU cache để không bị YouTube rate-limit và đạt độ trễ < 5ms với các request đã cache.
* **Frontend**: Preact (JSX) + Vite + Light DOM CSS Variables. Không đưa thêm các thư viện cồng kềnh ngoài `hls.js` và Preact có sẵn.
* **Tương thích thiết bị**: Responsive từ Mobile (1 cột), Tablet (2 cột) đến Desktop (3-4 cột).

---

## 4. Approaches Considered & Trade-offs (Các Hướng Tiếp Cận & Quyết Định)

### Cách tiếp cận 1: Bộ gợi ý lai cục bộ (Client-Side Privacy-First Engine) — **ĐƯỢC CHỌN**
* **Mô tả**: Backend cung cấp các feed đa dạng (trending, new, popular, explore category, continuation). Client (`discoveryEngine.ts`) tính điểm sở thích từ `libraryStore` (history, subscriptions, blacklist, time-decay), phối trộn tỷ lệ hợp lý (~45% cá nhân hóa, ~30% phổ biến/mới, ~25% khám phá mở rộng), và xử lý phản hồi menu 3 chấm tức thì.
* **Đánh đổi**: Client cần một mô-đun JavaScript nhỏ gọn (~5KB) để tính toán điểm số và lọc blacklist; bù lại bảo vệ quyền riêng tư 100%, phản hồi UI 0ms, không phụ thuộc vào database server.

### Cách tiếp cận 2: Xử lý tập trung hoàn toàn trên Server (Server-Heavy BFF Engine) — **LOẠI BỎ**
* **Mô tả**: Frontend gửi toàn bộ lịch sử, kênh đăng ký và blacklist lên server để server tính toán và trả về mảng video hoàn chỉnh.
* **Lý do loại bỏ**: Vi phạm nguyên tắc quyền riêng tư của PureTube (lộ lịch sử người dùng), tốn tài nguyên CPU server và dễ bị YouTube rate-limit khi server phải scrape hàng chục kênh đồng thời cho mỗi user.

### Cách tiếp cận 3: Tách Biệt Theo Tabs Cố Định (Tabbed Portal) — **LOẠI BỎ**
* **Mô tả**: Chia trang chủ thành các tab riêng lẻ "Dành cho bạn", "Mới", "Hot", "Lịch sử" mà không phối trộn.
* **Lý do loại bỏ**: Trải nghiệm rời rạc, không mang lại cảm giác lướt khám phá bất tận như YouTube hiện đại.

---

## 5. Architectural & Component Design (Thiết Kế Chi Tiết)

### A. Backend BFF API Extensions (`server.ts`)
1. **`/api/feed` (Nâng cấp)**:
   * Tham số query:
     * `category` (optional): từ khóa danh mục hoặc chủ đề (ví dụ: `Âm nhạc`, `Trò chơi`, `Tin tức`).
     * `sort_by` (optional): `relevance` (mặc định), `upload_date` (Mới tải lên), `view_count` (Phổ biến).
     * `continuation` (optional): token nạp tiếp trang sau.
   * Logic:
     * Sử dụng `yt.search(query, { type: 'video', sort_by: ... })`.
     * Lưu trữ instance search result vào MemoryCache kèm continuation token để hỗ trợ `search.getContinuation()` khi client cuộn trang.
     * Trả về: `{ results: VideoItem[], continuationToken: string | null }`.
2. **`/api/explore`**:
   * Trả về danh sách video curated cho các chủ đề chính: `music`, `gaming`, `news`, `live`.
   * Sử dụng client Web InnerTube với các từ khóa explore chuẩn hóa và cache 15 phút.

### B. Client-side Discovery & Recommendation Engine (`discoveryEngine.ts`)
* **Thuật toán tính điểm sở thích (Time-Decay Scoring)**:
  * Với mỗi video $v$ trong lịch sử:
    $$Score(v) = (1.0 + isLiked \times 2.0) \times \left(\frac{progressPercent}{100}\right) \times e^{-\frac{\Delta t}{7 \text{ ngày}}}$$
  * Tổng hợp điểm theo Kênh ($Score_{channel}$) và Từ khóa chủ đề ($Score_{topic}$).
* **Xử lý phản hồi tiêu cực & Blacklist**:
  * Khi chọn "Không quan tâm": Phạt $Score_{topic} -= 3.0$, lưu `videoId` vào `blacklist.videos`.
  * Khi chọn "Không đề xuất kênh": Lưu `channelName` vào `blacklist.channels`.
  * Bộ lọc `filterBlacklist(videos)` tự động loại bỏ mọi video thuộc blacklist trước khi render lên UI.
* **Phối trộn Feed (Interleaving Engine)**:
  * Khi người dùng ở chế độ "Tất cả":
    * Slot 1-2: Video từ kênh đăng ký hoặc chủ đề có điểm cao nhất.
    * Slot 3-4: Video thịnh hành / phổ biến.
    * Slot 5: Video khám phá mới lạ (serendipity) từ danh mục khác với sở thích.
    * Lặp lại mô hình để tạo feed cân bằng, cuốn hút.

### C. Mở Rộng Kho Lưu Trữ Cục Bộ (`libraryStore.ts`)
* Bổ sung trường dữ liệu vào `LibraryData`:
  ```typescript
  export interface BlacklistData {
    videos: string[]; // Danh sách videoId đã chọn "Không quan tâm"
    channels: string[]; // Danh sách tên kênh đã chọn "Không đề xuất kênh này"
  }
  ```
* Bổ sung các hàm helper:
  * `addNotInterestedVideo(videoId: string)`
  * `removeNotInterestedVideo(videoId: string)` (Hỗ trợ Undo)
  * `blockChannel(channelName: string)`
  * `unblockChannel(channelName: string)` (Hỗ trợ Undo)
  * `isBlacklisted(video: VideoItem): boolean`

### D. Hàng Ngang "Tiếp tục xem" (`ContinueWatchingShelf.tsx`)
* Vị trí: Hiển thị ngay trên đầu `FeedPage` (dưới FilterChips), chỉ xuất hiện khi có video thỏa mãn điều kiện $5\% \le progressPercent < 95\%$.
* Cấu trúc:
  * Băng cuộn ngang (Horizontal scroll container) với nút trượt Trái/Phải.
  * Mỗi thẻ hiển thị thumbnail kèm thanh tiến trình đỏ (progress bar) ở đáy.
  * Thời gian còn lại (ví dụ: "Còn 12:45").
  * Nút "Tiếp tục xem" (Play) mở player và resume ngay lập tức.
  * Nút "X" nhỏ góc trên để xóa video này khỏi danh sách tiếp tục xem.

### E. Xem Trước Khi Rê Chuột (`HoverPreview` trong `VideoCard.tsx`)
* **Trạng thái**:
  * Khi hover qua card: Sau 400ms (`setTimeout`), nếu chuột vẫn ở trên card, component kích hoạt `showPreview = true`.
  * Khi `showPreview = true`: Hiển thị một thẻ `<video>` hoặc luồng stream trực tiếp 240p/360p không âm thanh (`muted autoplay playsinline loop`).
  * Có thanh chỉ báo tiến độ xem trước (mini progress line màu trắng/xanh) chạy 10 giây.
  * Khi chuột rời đi (`onMouseLeave`): Hủy timer, xóa instance video preview, giải phóng RAM và stream buffer ngay lập tức (0 rò rỉ bộ nhớ).
* **Điều hướng Kênh**:
  * Avatar và Tên kênh được bọc riêng bằng phần tử click handler có `e.stopPropagation()`.
  * Khi click vào kênh: Gọi `setView('channel', video.author)` hoặc điều hướng đến trang kênh chi tiết, không làm kích hoạt mở video watch.

### F. Menu Ngữ Cảnh 3 Chấm (`CardActionMenu.tsx`)
* Nút icon 3 chấm dọc ($\vdots$) xuất hiện ở góc phải thẻ video khi hover hoặc luôn hiển thị trên mobile.
* Khi click mở dropdown menu với 2 tùy chọn chuẩn:
  1. 🚫 **Không quan tâm**: Ẩn thẻ video khỏi giao diện ngay lập tức với hiệu ứng thu nhỏ mượt mà (`transition: all 0.25s ease`), đồng thời hiện thanh thông báo (Toast) ở góc màn hình có nút "Hoàn tác".
  2. ⛔ **Không đề xuất kênh này**: Ẩn toàn bộ các video của kênh này trên feed, lưu vào blacklist, kèm Toast thông báo "Chúng tôi sẽ không đề xuất video từ kênh này nữa".

### G. Bộ Lọc Topic Chips Nâng Cao (`FilterChips.tsx`)
* Hỗ trợ cuộn ngang với nút mũi tên Trái/Phải và kéo vuốt trên cảm ứng.
* Danh mục phân loại:
  * Tầng cơ bản: `Tất cả`, `Thịnh hành`, `Mới tải lên`, `Phổ biến`.
  * Tầng nhóm nội dung lớn: `Âm nhạc`, `Trò chơi`, `Tin tức`, `Trực tiếp`, `Hoạt hình`, `Khoa học & Công nghệ`, `Lập trình`.
  * Tầng động (Dynamic chips): Tự động nạp các chủ đề/từ khóa mà người dùng xem nhiều nhất từ lịch sử.

---

## 6. What's Left to the Builder (Quyết Định Dành Cho Lập Trình Viên Triển Khai)
* Lựa chọn cấu trúc cache key tối ưu cho continuation tokens trên MemoryCache của backend.
* Tinh chỉnh CSS hiệu ứng chuyển động (Fade-out animation) của thẻ video khi bị ẩn bởi "Không quan tâm".
* Thiết lập độ trễ hover preview tối ưu (giữ trong khoảng 350ms - 450ms để tránh kích hoạt vô tình khi lướt chuột nhanh).
* Tỷ lệ khung hình và padding responsive trên các kích thước màn hình nhỏ (< 600px).

---

## 7. Verification & Acceptance Criteria (Tiêu Chí Nghiệm Thu)
1. **Kiểm thử tự động (`bun test`)**:
   * Viết thêm test suite cho `discoveryEngine.test.ts`, `server.continuation.test.ts` và mở rộng `libraryStore.test.ts`.
   * Toàn bộ 100% test cases phải vượt qua (PASS).
2. **Kiểm thử chức năng P0**:
   * Trang chủ tải đầy đủ danh sách video, hiển thị đúng tiêu đề, thumbnail, tác giả, views, thời gian.
   * Lọc theo "Mới tải lên" sắp xếp theo video mới nhất, "Phổ biến" sắp xếp theo lượt xem cao.
   * Cuộn chuột xuống đáy kích hoạt tải thêm video liên tục (Infinite Scroll) không trùng lặp id.
   * Rê chuột 400ms trên thumbnail kích hoạt xem trước mượt mà, rời chuột hủy ngay.
   * Click vào avatar/tên kênh chuyển đúng sang trang kênh.
3. **Kiểm thử chức năng P1**:
   * Xem dở video bất kỳ và quay lại trang chủ: Hàng "Tiếp tục xem" xuất hiện đúng video đó kèm thanh đỏ tiến trình.
   * Bấm 3 chấm "Không quan tâm" hoặc "Không đề xuất kênh": Video biến mất ngay lập tức và không còn xuất hiện khi refresh trang chủ.
   * Bấm "Hoàn tác" trên toast khôi phục lại video/kênh đó.
4. **Kiểm thử chức năng P2**:
   * Sau khi xem các video về một chủ đề (ví dụ: Tin tức, Nhạc lofi), trang chủ tự động ưu tiên các video liên quan đến chủ đề đó theo thuật toán tính điểm.
   * Luôn có các video khám phá mới lạ đan xen vào feed.
5. **Kiểm thử Build**:
   * `bun run build:ui` thành công sạch sẽ 0 lỗi TypeScript.
