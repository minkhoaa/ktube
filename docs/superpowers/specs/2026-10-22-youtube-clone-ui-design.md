# Tài liệu Thiết kế Kỹ thuật: YouTube Clone UI & Advanced Streaming Web (Pure Tuber Web)

> **Ngày tạo**: 22/10/2026  
> **Trạng thái**: Chờ phê duyệt (Pending Approval)  
> **Kế thừa**: `HANDOFF.md` & kế hoạch tối ưu hiệu năng trước đó

---

## 1. Mục đích & Bối cảnh (Intent & The Why)

Pure Tuber Web hiện đã có phần lõi backend truyền phát (streaming engine) cực mạnh: phân giải luồng HLS VisionOS, proxy phân đoạn zero-buffering, bộ đệm LRU cache dưới 1ms, và tự động kích hoạt lồng tiếng Tiếng Việt từ giây đầu tiên.

Mục tiêu của giai đoạn này là **biến toàn bộ giao diện phía client thành một bản sao chuẩn mực, hoàn chỉnh và sắc nét của YouTube Web (YouTube Clone UI)** hỗ trợ cả Desktop và Mobile Responsive:
- Cung cấp trải nghiệm tìm kiếm thông minh với gợi ý thời gian thực (autocomplete), nhận diện giọng nói (voice search) và bộ lọc nâng cao (filter drawer).
- Trang chủ sinh động với thanh phân loại chủ đề (filter chips) và lưới video 16:9 kèm thumbnail, duration badge, thông tin kênh và thời gian tương đối.
- Trang xem video (Watch Page) bố cục 2 cột chuyên nghiệp: Custom Video Player chuẩn YouTube với thanh tiến trình đỏ, phụ đề, menu bánh răng cài đặt đa cấp (độ phân giải, tốc độ, audio track tiếng Việt), hộp mô tả gập/bung, bình luận thực tế từ YouTube và danh sách video đề xuất.
- Đảm bảo **tốc độ nhanh nhất, dễ code, dễ maintain** bằng việc kết hợp **Preact (3 KB) + Vite + CSS Design Tokens**.

---

## 2. Mục tiêu, Phi mục tiêu & Tiêu chí chống suy thoái (Goals, Non-Goals, Anti-Goals)

### A. Mục tiêu (Goals)
1. **Top Navigation Bar chuẩn YouTube**:
   * Logo YouTube SVG sắc nét kèm tag quốc gia `VN`.
   * Thanh tìm kiếm thông minh: Gợi ý autocomplete thời gian thực khi gõ phím (`/api/suggestions?q=...`), hỗ trợ phím mũi tên Lên/Xuống và Enter để chọn; nút Voice Search tích hợp Web Speech API.
   * Cụm tiện ích bên phải: Nút Tạo (+), Chuông thông báo, Avatar người dùng, và Nút chuyển đổi Dark/Light Mode tức thì.
2. **Thanh điều hướng Sidebar (Collapsible Sidebar)**:
   * Chế độ thu gọn (Mini Sidebar): Trang chủ, Shorts, Đăng ký, Bạn.
   * Chế độ mở rộng (Full Sidebar): Nhóm Chính, Nhóm Cá nhân, Nhóm Khám phá (Âm nhạc, Game, Tin tức...).
   * Tự động thu gọn trên màn hình trung bình/nhỏ hoặc khi ở trang Watch.
3. **Trang chủ & Lưới Video (Feed & Filter Bar)**:
   * Filter Chips Bar cuộn ngang: Tất cả, Âm nhạc, Trò chơi, Tin tức, Hoạt hình, Khám phá...
   * Endpoint `GET /api/feed`: Cung cấp danh sách video khám phá/thịnh hành thực tế từ YouTube thay vì danh sách demo tĩnh.
   * Video Grid responsive (3–4 cột trên màn hình rộng, 1–2 cột trên mobile). Thẻ video có ảnh thu nhỏ 16:9 bo góc, duration badge góc phải dưới, avatar kênh tròn, tiêu đề tối đa 2 dòng, lượt xem và thời gian tải lên tương đối (`2 ngày trước`).
   * Tích hợp Speculative Preload khi rê chuột 150ms hoặc chạm nhẹ trên mobile.
4. **Trang Tìm kiếm Nâng cao (Search Results Page)**:
   * Nút & Ngăn kéo Bộ lọc (Filter Drawer): Lọc theo ngày tải lên (Giờ qua, Hôm nay, Tuần này, Tháng này, Năm nay), thời lượng (< 4 phút, 4–20 phút, > 20 phút), loại (Video, Kênh), sắp xếp theo (Mức độ liên quan, Ngày, Lượt xem).
   * Thẻ Kênh (Channel Card): Hiển thị avatar tròn lớn, tên kênh, số người đăng ký và nút "Đăng ký".
   * Cuộn vô tận (Infinite Scroll): Tự động nạp thêm kết quả khi cuộn xuống đáy trang qua continuation token.
5. **Trang Xem Video 2 Cột (Watch Page Layout)**:
   * **Cột trái (Chính)**:
     * **Custom Video Player chuẩn YouTube 60 FPS**:
       * Thanh Seekbar đỏ: Tiến trình phát, thanh đệm buffer, chấm tròn kéo thả (scrubber), tooltip hiển thị thời gian khi rê chuột.
       * Cụm điều khiển: Nút Play/Pause, Next, Thanh trượt Volume, Bộ đếm thời gian thực (`04:12 / 18:30`).
       * Nút Bật/Tắt phụ đề (CC).
       * Menu Cài đặt bánh răng (Gear Settings) đa cấp: Chọn **Độ phân giải** (Auto, 1080p, 720p, 480p, 360p), **Tốc độ phát** (0.25x – 2x), và **Âm thanh / Thuyết minh** (Đánh dấu nhãn Tiếng Việt nổi bật).
       * Chế độ Rạp chiếu phim (Theater Mode), Cửa sổ nổi (PiP), và Toàn màn hình (Fullscreen).
       * Phím tắt tiện lợi (Space/K = Play/Pause, M = Mute, F = Fullscreen, T = Theater, J/L = Tua 10s).
     * Thông tin video: Tiêu đề lớn, hàng kênh (avatar, tên kênh, sub count, nút Đăng ký đỏ/đen), cụm nút Like/Dislike viên thuốc, Chia sẻ, Tải xuống.
     * Hộp mô tả (Description Box): Khung nền bo góc, hiển thị 3 dòng tóm tắt, nút "Thêm/Ẩn bớt" để bung toàn bộ nội dung text và links.
     * Khu vực Bình luận (Comments Section): Endpoint `GET /api/comments?v=...` hiển thị bình luận thực tế từ YouTube kèm avatar, tên người dùng, thời gian và số lượt like.
   * **Cột phải (Đề xuất liên quan)**:
     * Danh sách video đề xuất (Thumbnail trái, thông tin phải), nút bật/tắt Tự động phát (Autoplay).
6. **Backend Additions**:
   * Bổ sung `/api/suggestions`, `/api/comments`, mở rộng `/api/search` với filter/continuation và `/api/feed`.

### B. Phi mục tiêu (Non-Goals)
* Không tích hợp đăng nhập tài khoản Google cá nhân (ứng dụng hoạt động độc lập như một privacy client không cần tài khoản).
* Không hỗ trợ đăng tải video (Upload) hay đăng bình luận (Post comment) lên YouTube (chế độ Read-Only).
* Không dựng giao diện vuốt cuộn dọc riêng cho Shorts (Shorts sẽ được phát trực tiếp trên Custom Player).

### C. Tiêu chí chống suy thoái (Anti-Goals)
* **Không làm giảm hiệu năng streaming**: Giữ nguyên cơ chế VisionOS HLS, stream piping TTFB ~200ms, và LRU Cache phản hồi < 1ms đã hoàn thành ở session trước.
* **Không gây giật lag (frame drop)**: Player controls và Seekbar phải mượt mà 60 FPS, không bị re-render thừa.
* **Không phình to bundle**: Toàn bộ bundle client sau khi build qua Vite phải dưới 40 KB gzipped.

---

## 3. Ràng buộc Kỹ thuật (Constraints)

1. **Backend**: Giữ nguyên nền tảng Bun + Express + YouTubei.js. Toàn bộ 13 unit tests hiện tại (`bun test`) phải luôn PASS.
2. **Frontend Framework**: Sử dụng **Preact (v10+) + Vite**. 
   * Preact chỉ tốn ~3 KB runtime.
   * Vite đóng gói siêu nhanh và tối ưu CSS/JS.
   * Express phục vụ file tĩnh từ thư mục `dist/` khi production, hoặc chạy song song Vite dev proxy khi phát triển.
3. **Cơ chế Player**: Tích hợp trực tiếp với `hls.js` qua `ref`, đảm bảo việc cập nhật thời gian phát trên seekbar sử dụng CSS GPU transform để đạt 60 FPS.
4. **Lồng tiếng Tiếng Việt**: Giữ vững đặc tính ưu tiên luồng audio tiếng Việt (`vi`) mặc định.

---

## 4. Các Phương án Đã xem xét & Lý do Lựa chọn (Approaches Considered)

1. **Phương án A: Vanilla ES Modules + CSS thuần**
   * *Ưu điểm*: 0 KB runtime, tốc độ tuyệt đối.
   * *Nhược điểm*: Xử lý state cho menu bánh răng đa cấp (Settings Submenus), autocomplete phím mũi tên, render danh sách comments lồng nhau rất dài dòng và dễ phát sinh lỗi lệch DOM (DOM desynchronization).
2. **Phương án B: Preact + Vite + CSS Variables (ĐƯỢC CHỌN ⭐)**
   * *Ưu điểm*: Chỉ thêm 3 KB runtime (bằng kích thước 1 file SVG), tốc độ tải trang gần như tương đương Vanilla (~15ms FCP), nhưng đem lại sức mạnh của Component JSX và Hooks (`useState`, `useEffect`, `useRef`). Dễ dàng chia module, dễ bảo trì, dễ viết và mở rộng.
   * *Đánh đổi*: Cần cấu hình Vite build.
3. **Phương án C: React / Next.js**
   * *Loại bỏ*: Bundle nặng (100–150+ KB), hydration lag, không phù hợp với mục tiêu streaming hiệu năng cao.

---

## 5. Kiến trúc Hệ thống & Thiết kế Chi tiết (Detailed Design)

### A. Cấu trúc Thư mục Phân tầng (Directory Structure)

```
puretube_web/
├── server.ts                   # Express Backend (BFF + HLS Proxy + APIs)
├── cache.ts                    # In-Memory LRU Cache
├── cache.test.ts               # Unit tests cho Cache
├── stream.test.ts              # Unit tests cho Stream Proxy
├── package.json                # Quản lý script bun & dependencies (Preact, Vite)
├── vite.config.ts              # Cấu hình Vite (proxy API về Express :3000, build vào dist)
├── index.html                  # File HTML entrypoint cho Vite
├── dist/                       # Output bundle tĩnh phục vụ bởi Express
└── src/                        # Mã nguồn Frontend (Preact)
    ├── main.tsx                # Mount ứng dụng Preact
    ├── App.tsx                 # Root Router / View State Controller
    ├── types/                  # Type definitions (Video, AudioTrack, Comment, SearchFilter)
    ├── services/               # API clients (fetch feed, search, suggestions, comments, info)
    ├── hooks/                  # Custom hooks (useTheme, useHlsPlayer, useKeyboardShortcuts)
    ├── styles/                 # Hệ thống CSS Design Tokens (Dark/Light variables, reset, layout)
    └── components/             # Các khối UI độc lập
        ├── Navbar/             # Top bar, Logo VN, SearchInput, SuggestionsDropdown, ThemeSwitch
        ├── Sidebar/            # MiniSidebar, FullSidebar, SidebarDrawer
        ├── Feed/               # FilterChips, VideoGrid, VideoCard (Hover preview)
        ├── Search/             # SearchResults, FilterDrawer, ChannelCard
        ├── Player/             # CustomPlayer, Seekbar, VolumeControl, SettingsGearMenu
        └── Watch/              # WatchPage, VideoInfo, DescriptionBox, CommentsSection, RelatedList
```

---

### B. Thiết kế Backend Endpoints Bổ sung

1. **`GET /api/suggestions?q=:query`**:
   * Gọi `yt.getSearchSuggestions(query)` từ InnerTube.
   * Trả về danh sách chuỗi string gợi ý: `["squid game mrbeast", "squid game tiếng việt", ...]`.
   * Cache LRU 10 phút.

2. **`GET /api/comments?v=:videoId`**:
   * Sử dụng `yt.getComments(videoId)` hoặc lấy từ `info.getComments()`.
   * Trả về danh sách bình luận đã chuẩn hóa: `{ id, author: { name, avatar }, content, published, likes, replyCount }`.
   * Cache LRU 15 phút.

3. **`GET /api/feed`**:
   * Trả về danh sách video phổ biến/khám phá từ YouTube (`yt.getTrending()` hoặc danh sách video curated thịnh hành tại Việt Nam).
   * Giúp trang chủ hiển thị ngay nội dung hấp dẫn khi người dùng truy cập lần đầu.

4. **`GET /api/search` (Nâng cấp)**:
   * Hỗ trợ nhận query params: `q`, `upload_date`, `duration`, `type`, `sort_by`, `continuation`.
   * Trả về kết quả phân loại: `{ videos: [...], channels: [...], continuationToken: string | null }`.

---

### C. Thiết kế Giao diện Chi tiết (UI/UX Breakdown)

1. **Top Navbar**:
   * Chiều cao chuẩn 56px, cố định trên cùng (`position: sticky`), nền tự thích ứng theo Dark/Light theme.
   * Thanh tìm kiếm bo tròn chuẩn YouTube, nút kính lúp xám, dropdown gợi ý nổi lên với nền mờ acrylic/glassmorphism nhẹ.
2. **Custom Video Player (Trọng tâm trải nghiệm)**:
   * Seekbar 2 lớp (Buffer bar màu xám nhạt thể hiện dữ liệu đã tải trước, Progress bar màu đỏ `#f00`).
   * Khi rê chuột vào seekbar: hiện thanh tiến trình mờ và bong bóng thời gian (Time Tooltip).
   * Menu Settings bánh răng: Nhấp vào mở popup góc dưới phải của player. Menu chính gồm 3 mục: *Chất lượng*, *Tốc độ phát*, *Âm thanh*. Bấm vào mục nào sẽ trượt sang submenu tương ứng (có nút quay lại).
   * Khi video ở chế độ Theater: Player mở rộng full chiều ngang 100vw, cột mô tả và bình luận trượt xuống dưới.
   * Phụ đề (CC): Tự động lấy subtitle track từ YouTubei nếu có.
3. **Bình luận (Comments Section)**:
   * Hiển thị tổng số bình luận, nút sắp xếp (Bình luận hàng đầu / Mới nhất).
   * Mỗi thẻ bình luận gồm avatar tròn, tên người bình luận, thời gian tương đối, nội dung comment và nút Like có số đếm.

---

## 6. Những gì dành cho Kỹ sư Triển khai (What's Left to the Builder)

* Bộ mã màu chi tiết cho CSS Variables (YouTube Dark `#0f0f0f` / Light `#ffffff`, đỏ YouTube `#ff0000`).
* Bộ Icon SVG tinh gọn (Play, Pause, Next, Volume High/Muted, Gear, Subtitles, Theater, Fullscreen, Search, Mic, Moon, Sun).
* Thời gian debounce cho thanh tìm kiếm (đề xuất: 150ms để gõ không bị khựng và giảm tải API).
* Logic ánh xạ phím tắt bàn phím (Keyboard listener an toàn không kích hoạt khi đang gõ trong ô tìm kiếm).

---

## 7. Kế hoạch Kiểm thử & Đo lường (Verification & Benchmarks)

1. **Kiểm thử Tự động (`bun test`)**:
   * Giữ vững 13 tests hiện tại (`cache.test.ts`, `stream.test.ts`).
   * Thêm unit test cho endpoint `/api/suggestions` và `/api/comments`.
2. **Kiểm thử Giao diện (Responsive & Cross-Browser)**:
   * Kiểm tra hiển thị responsive trên Desktop (1920x1080, 1440x900) và Mobile (375x812 iPhone / 412x915 Android).
   * Kiểm tra Custom Player: Tua mượt, chuyển audio track tiếng Việt tức thì, mở popup settings không bị che khuất.
3. **Đo lường Hiệu năng Client**:
   * Kiểm tra kích thước bundle build ra: JS < 40 KB gzipped, CSS < 15 KB.
   * Đo lường thời gian FCP (First Contentful Paint) < 50ms khi tải trang chủ.
