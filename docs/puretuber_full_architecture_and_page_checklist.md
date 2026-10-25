# 📱 BẢN PHÂN TÍCH TOÀN BỘ TRANG & CHECKLIST TÍNH NĂNG PURE TUBER
### (Dành cho việc Đối chiếu Kiến trúc & Triển khai Rewrite Flutter Client-Side)

> **Mã nguồn phân tích**: Bytecode APK Pure Tuber (`free.tube.premium.advanced.tuber`, phiên bản `v5.6.1.003`) trích xuất qua JADX.  
> **Mục tiêu**: Lập danh mục toàn bộ trang (Pages/Screens), bóc tách thuộc tính, phương thức, giao tiếp màn hình, quản lý trạng thái (State Management), luồng API InnerTube và tổ chức thành **Master Checklist** chi tiết trước khi code.

---

## MỤC LỤC
1. [Tổng Quan Kiến Trúc Điều Hướng (Navigation Architecture)](#1-tổng-quan-kiến-trúc-điều-hướng-navigation-architecture)
2. [Danh Sách Toàn Bộ Trang (List of Pages & Screens)](#2-danh-sách-toàn-bộ-trang-list-of-pages--screens)
3. [Phân Tích Chi Tiết Từng Trang (Deep-Dive per Page)](#3-phân-tích-chi-tiết-từng-trang-deep-dive-per-page)
   - [Trang 1: Root Shell & Persistent Miniplayer Controller](#trang-1-root-shell--persistent-miniplayer-controller)
   - [Trang 2: Trang Chủ (Home Feed Screen)](#trang-2-trang-chủ-home-feed-screen)
   - [Trang 3: Chi Tiết Video & Trình Phát (Video Detail & Player Screen)](#trang-3-chi-tiết-video--trình-phát-video-detail--player-screen)
   - [Trang 4: Menu Tùy Chọn Phát Nâng Cao (Player More Options Sheet)](#trang-4-menu-tùy-chọn-phát-nâng-cao-player-more-options-sheet)
   - [Trang 5: Tìm Kiếm & Gợi Ý Từ Khóa (Search & Autocomplete Screen)](#trang-5-tìm-kiếm--gợi-ý-từ-khóa-search--autocomplete-screen)
   - [Trang 6: Kết Quả Tìm Kiếm & Bộ Lọc (Search Results & Filter Screen)](#trang-6-kết-quả-tìm-kiếm--bộ-lọc-search-results--filter-screen)
   - [Trang 7: Video Ngắn Shorts (Shorts Pager Screen)](#trang-7-video-ngắn-shorts-shorts-pager-screen)
   - [Trang 8: Kênh Đăng Ký (Subscriptions Screen)](#trang-8-kênh-đăng-ký-subscriptions-screen)
   - [Trang 9: Thư Viện / Cá Nhân (Library & You Screen)](#trang-9-thư-viện--cá-nhân-library--you-screen)
   - [Trang 10: Chi Tiết Kênh YouTube (Channel Detail Screen)](#trang-10-chi-tiết-kênh-youtube-channel-detail-screen)
   - [Trang 11: Chi Tiết Danh Sách Phát (Playlist Detail Screen)](#trang-11-chi-tiết-danh-sách-phát-playlist-detail-screen)
   - [Trang 12: Bình Luận & Phản Hồi (Comments & Replies Bottom Sheet)](#trang-12-bình-luận--phản-hồi-comments--replies-bottom-sheet)
   - [Trang 13: Trò Chuyện Trực Tiếp (Live Chat Overlay)](#trang-13-trò-chuyện-trực-tiếp-live-chat-overlay)
   - [Trang 14: Lịch Sử Xem Video (Watch History Management Screen)](#trang-14-lịch-sử-xem-video-watch-history-management-screen)
   - [Trang 15: Thịnh Hành & Bảng Xếp Hạng (Trending & Music Charts Screen)](#trang-15-thịnh-hành--bảng-xếp-hạng-trending--music-charts-screen)
   - [Trang 16: Đăng Nhập & Quản Lý Tài Khoản (Google Auth & Account Manager)](#trang-16-đăng-nhập--quản-lý-tài-khoản-google-auth--account-manager)
   - [Trang 17: Cài Đặt Ứng Dụng (Settings Screen)](#trang-17-cài-đặt-ứng-dụng-settings-screen)
   - [Trang 18: Bộ Cân Bằng Âm Thanh (Equalizer / Sound Effects Activity)](#trang-18-bộ-cân-bằng-âm-thanh-equalizer--sound-effects-activity)
   - [Trang 19: Trình Phát Nhạc Thuần Âm Thanh (Local / Background Music Player)](#trang-19-trình-phát-nhạc-thuần-âm-thanh-local--background-music-player)
4. [Master Checklist Toàn Bộ Tính Năng, Trang & Component](#4-master-checklist-toàn-bộ-tính-năng-trang--component)

---

## 1. Tổng Quan Kiến Trúc Điều Hướng (Navigation Architecture)

Trong bản gốc Pure Tuber (`MainActivity` và `MainRouter`), kiến trúc giao diện tuân theo mô hình **Single-Activity Multi-Fragment kết hợp Persistent Player Shell**:

```
                               ┌────────────────────────────────────────────────────────┐
                               │             MainActivity (Root Window Shell)           │
                               └──────────────────────────┬─────────────────────────────┘
                                                          │
                  ┌───────────────────────────────────────┴───────────────────────────────────────┐
                  ▼                                                                               ▼
┌───────────────────────────────────────┐                               ┌───────────────────────────────────────┐
│     MainContainerFragment (Content)   │                               │    Player Layer (Z-Index Cao Hơn)     │
│  - Top Toolbar (Search, Avatar, Cast) │                               │  - Collapsed Miniplayer (64dp Dock)   │
│  - Active Tab Body (IndexedStack)     │                               │  - Expanded Video Player Fullscreen   │
│  - Bottom Navigation Bar (3-5 Tabs)   │                               │  - PiP Window & Background Svc Sync   │
└───────────────────────────────────────┘                               └───────────────────────────────────────┘
```

* **Bottom Tabs (`ms.sn`)**: Enum `sn` trong bytecode định nghĩa 18 mục tab, trong đó 3 tab cốt lõi sạch (đã kiểm chứng qua debloat) là:
  1. `Home` (`sn.Home`, tabId: `"home"`, pos: 0)
  2. `Shorts` (`sn.Shorts`, tabId: `"shorts"`, pos: 10)
  3. `Library / Me` (`sn.Library` / `sn.UserAssets`, pos: 80 / 90)
  (Các tab phụ trong bản đầy đủ: `Subscription`, `Search`, `Trending`, `LocalMedia`).
* **Trình phát toàn cục (Persistent Player)**: Không bị hủy khi chuyển tab. Người dùng lướt Home hoặc tìm kiếm trong khi video vẫn phát ở góc dưới hoặc dưới nền.
* **Giao tiếp liên trang (Inter-page Communication)**:
  - Bản native dùng Kotlin Coroutines `MutableStateFlow` (`MainRouter`, `VideoDetailViewModel`, `PlayerDirector`).
  - Bản Flutter Rewrite sử dụng **Riverpod Notifiers** (`playerProvider`, `feedProvider`, `searchProvider`, `authProvider`) đảm bảo luồng dữ liệu 1 chiều (Unidirectional Data Flow), dễ bảo trì và kiểm thử.

---

## 2. Danh Sách Toàn Bộ Trang (List of Pages & Screens)

| STT | Mã Trang / Screen Name | Lớp Gốc Pure Tuber (JADX) | Vai Trò & Phân Loại |
|:---:|:---|:---|:---|
| **P01** | **Root Shell & Persistent Shell** | `MainActivity`, `MainContainerFragment`, `MainBottomTabFragment` | Khung ứng dụng chính, Bottom Nav Bar, Miniplayer Host |
| **P02** | **Home Feed Screen** | `FeaturedContainerFragment`, `HomeFragment`, `HomeViewModel` | Trang chủ danh sách video khuyến nghị, Category Filter Chips |
| **P03** | **Video Detail & Player** | `VideoDetailFragment`, `VideoDetailViewModel`, `MainVideoPlayerContainer` | Màn hình phát video mở rộng, thông tin, kênh, danh sách đề xuất |
| **P04** | **Player More Options Sheet** | `MoreOptionsFragment`, `MoreOptionsMainFragment`, `MoreOptionsCaptionFragment` | Menu cài đặt trình phát: chất lượng, tốc độ, hẹn giờ, phụ đề |
| **P05** | **Search Autocomplete Screen** | `SearchContentFragment`, `SearchContentViewModel` | Màn hình nhập tìm kiếm, lịch sử tìm kiếm, từ khóa xu hướng |
| **P06** | **Search Results Screen** | `SearchResultFragment`, `SearchResultViewModel` | Danh sách kết quả video/kênh/playlist và BottomSheet bộ lọc |
| **P07** | **Shorts Pager Screen** | `ShortsVideoFragment`, `ShortsVideoCardFragment`, `ShortVideoViewModel` | Lướt video ngắn 9:16 dọc vô tận, tự động loop |
| **P08** | **Subscriptions Screen** | `SubscriptionOutsideFragment`, `SubscriptionOutsideViewModel` | Danh sách kênh đăng ký, stories ngang, feed video mới nhất |
| **P09** | **Library / You Screen** | `UserAssetsFragment`, `LibraryViewModel`, `MeFragment` | Tab cá nhân: lịch sử đã xem, playlist đã lưu, video đã thích |
| **P10** | **Channel Detail Screen** | `ChannelFragment`, `ChannelViewModel`, `ChannelHomeFragment` | Trang thông tin kênh (Tabs: Trang chủ, Video, Shorts, Playlist, Giới thiệu) |
| **P11** | **Playlist Detail Screen** | `PlaylistDetailFragment`, `PlaylistDetailViewModel` | Danh sách phát, phát tất cả, phát xáo trộn, sửa thứ tự video |
| **P12** | **Comments & Replies Sheet** | `CommentsFragment`, `RepliesFragment`, `CommentsViewModel` | BottomSheet xem/sắp xếp bình luận, luồng trả lời con |
| **P13** | **Live Chat Overlay** | `LiveChatFragment`, `LiveChatViewModel` | Khung chat trực tiếp thời gian thực cho livestream |
| **P14** | **Watch History Management** | `HistoryInsideListFragment`, `LocalRecentManager` | Quản lý lịch sử xem đầy đủ theo ngày, tìm kiếm và xóa lịch sử |
| **P15** | **Trending & Music Charts** | `TrendingChildFragment`, `TrendingMusicFragment` | Bảng xếp hạng video thịnh hành, Top bài hát theo quốc gia |
| **P16** | **Google Auth & Account Manager**| `AccountActivity`, `LoginFragment`, `AccountManagerFragment` | WebView đăng nhập Google, bắt cookies, trích xuất SAPISIDHASH |
| **P17** | **Settings Screen** | `SettingsActivity`, `MainSettingsFragment`, `GeneralSettingsFragment` | Cài đặt chung, chất lượng mặc định, chế độ phát nền, bộ nhớ cache |
| **P18** | **Equalizer / Sound Effects** | `QueenEffectSettingActivity`, `QueenMotherBoard` | Bộ tinh chỉnh EQ 5-10 băng tần, Bass Boost, hiệu ứng vòm 3D |
| **P19** | **Music Detail / Audio Player** | `LocalMediaPlayDetailFragment`, `PlayQueueFragment` | Trình phát âm thanh thuần túy, đĩa nhạc xoay, danh sách chờ |

---

## 3. Phân Tích Chi Tiết Từng Trang (Deep-Dive per Page)

---

### Trang 1: Root Shell & Persistent Miniplayer Controller
* **Mã màn hình**: `P01`
* **Lớp gốc**: `free.tube.premium.advanced.tuber.main.MainActivity`, `MainBottomTabFragment`, `free.premium.tuber.module.detail_common.mini_player.MiniPlayerHelper`
* **Mục đích**: Làm khung điều phối toàn ứng dụng. Giữ Bottom Navigation Bar, chứa `IndexedStack` cho các tab chính và gắn thanh `Miniplayer` neo phía trên Bottom Bar để video không bị ngắt khi người dùng đổi trang.

#### 1. Components & Widgets con:
- `Scaffold`: Khung giao diện toàn màn hình.
- `BottomNavigationBar`: Chứa các mục điều hướng (Trang chủ, Shorts, Kênh đăng ký, Thư viện).
- `PersistentPlayerOverlay`: Widget container bọc trình phát, hỗ trợ trượt (drag/slide) giữa 2 trạng thái:
  - *Collapsed (Thu nhỏ)*: Chiều cao 64dp, dock ngay trên Bottom Bar.
  - *Expanded (Toàn màn hình)*: Chiếm 100% diện tích màn hình, ẩn Bottom Bar.
- `MiniplayerView`: Gồm thumbnail thu nhỏ (16:9), thanh tiến trình mảnh (LinearProgressIndicator), tiêu đề video chạy chữ (Marquee), nút Play/Pause và nút Đóng (Close `X`).

#### 2. Thuộc tính & Trạng thái (Properties & State):
```dart
class PersistentShellState {
  final int currentTabIndex;            // Tab đang chọn (0: Home, 1: Shorts, 2: Subs, 3: Library)
  final bool isPlayerVisible;           // Trình phát có đang mở hay không
  final double playerPanelExpansion;    // Giá trị trượt từ 0.0 (thu nhỏ) đến 1.0 (mở rộng tối đa)
  final VideoItem? activeVideo;         // Video hiện tại đang gắn trong Player
}
```

#### 3. Phương thức & Xử lý sự kiện (Methods & Handlers):
- `onTabSelected(int index)`: Chuyển đổi giữa các tab mà không reload lại trạng thái trang cũ (`IndexedStack`).
- `expandPlayer()`: Animate `playerPanelExpansion` lên `1.0`.
- `collapsePlayer()`: Animate `playerPanelExpansion` về `0.0`.
- `dismissPlayer()`: Dừng stream, hủy Foreground Service, ẩn widget Player.
- `handleBackPress()`: Nếu Player đang mở rộng $\rightarrow$ thu nhỏ về Miniplayer; nếu đang ở tab khác Home $\rightarrow$ quay về Home; nếu đang ở Home $\rightarrow$ bấm lần 2 để thoát app.

#### 4. Giao tiếp với các trang khác:
- Lắng nghe `playerProvider`: Khi bất kỳ trang nào (Home, Search, Channel, Playlist) gọi `playVideo(videoItem)`, Root Shell tự động bung Player hoặc cập nhật Miniplayer.
- Đồng bộ thanh điều hướng đáy (Bottom Bar): Ẩn khi `playerPanelExpansion > 0.8` để nhường toàn bộ không gian cho video.

#### 5. Quản lý trạng thái & Call API:
- **State**: `Riverpod StateNotifierProvider<PersistentShellNotifier, PersistentShellState>`.
- **API**: Không gọi trực tiếp API; quản lý View Hierarchy và cử chỉ gesture trượt.

---

### Trang 2: Trang Chủ (Home Feed Screen)
* **Mã màn hình**: `P02`
* **Lớp gốc**: `free.premium.tuber.module.featured_impl.home.HomeFragment`, `FeaturedContainerViewModel`, `FeaturedDataSourceProxy`
* **Mục đích**: Hiển thị bảng tin video đề xuất YouTube, hỗ trợ cuộn vô tận, làm mới kéo thả (Pull-to-refresh) và lọc theo thể loại (Chips).

#### 1. Components & Widgets con:
- `HomeAppBar`: Logo ứng dụng, thanh tìm kiếm dạng pill (tap chuyển sang Search Screen), icon Chuông thông báo (nếu có tài khoản) và Avatar người dùng.
- `CategoryFilterBar`: Dải chips cuộn ngang: "Tất cả", "Âm nhạc", "Trò chơi", "Tin tức", "Hoạt hình", "Trực tiếp", "Mới tải lên gần đây".
- `FeedListView`: Danh sách cuộn dọc chứa các thẻ video.
- `VideoCard`:
  - Thumbnail 16:9 với badge thời lượng video ở góc phải dưới (vd: `12:45`).
  - Avatar kênh tròn (tap điều hướng sang Channel Screen).
  - Tiêu đề video (tối đa 2 dòng, có chấm lửng `ellipsis`).
  - Dòng metadata: Tên kênh • Số lượt xem • Thời gian đăng (vd: `Sơn Tùng M-TP • 1,2 Tr lượt xem • 2 ngày trước`).
  - Nút menu 3 chấm: Mở BottomSheet tùy chọn (Lưu vào Xem sau, Thêm vào danh sách phát, Không quan tâm, Chia sẻ).
- `SkeletonFeedLoading`: Hiệu ứng shimmer khung xương xám khi đang tải đợt video đầu tiên.
- `PaginationLoadingIndicator`: Vòng xoay tròn ở cuối danh sách khi đang nạp trang kế tiếp.

#### 2. Thuộc tính & Trạng thái (Properties & State):
```dart
class FeedState {
  final List<VideoItem> items;          // Danh sách video hiện có
  final String? continuationToken;      // Token phân trang nhận từ InnerTube
  final String selectedCategory;        // Chip thể loại đang chọn (mặc định "All")
  final bool isLoadingInitial;          // Đang tải lần đầu
  final bool isLoadingMore;             // Đang cuộn xuống tải thêm
  final String? errorMessage;           // Thông báo lỗi mạng nếu có
}
```

#### 3. Phương thức & Xử lý sự kiện (Methods & Handlers):
- `loadInitialFeed({bool refresh = false})`: Nạp feed ban đầu.
- `loadMoreFeed()`: Gọi khi cuộn tới 80% chiều cao danh sách, gửi kèm `continuationToken`.
- `selectCategory(String chipId)`: Đổi bộ lọc, làm rỗng danh sách hiện tại và gọi lại API nạp mới.
- `onVideoTap(VideoItem item)`: Gửi item sang `playerProvider` để phát ngay lập tức.
- `onChannelTap(String channelId)`: Điều hướng sang trang Channel Detail.

#### 4. Giao tiếp với các trang khác:
- Gọi `playerProvider.notifier.playVideo(video)`: Chuyển dữ liệu video cho Video Detail & Player.
- Điều hướng sang `SearchScreen`: Khi bấm vào ô tìm kiếm trên AppBar.
- Điều hướng sang `ChannelScreen`: Khi bấm vào avatar hoặc tên kênh.

#### 5. Quản lý trạng thái & Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/browse`
- **Request Payload**:
  ```json
  {
    "context": { "client": { "clientName": "ANDROID", "clientVersion": "19.09.37", "hl": "vi", "gl": "VN" } },
    "browseId": "FEwhat_to_watch",
    "continuation": "<continuation_token_if_load_more>"
  }
  ```
- **Xử lý Response**: Đọc đường dẫn `contents.twoColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.richGridRenderer.contents`, lọc lấy `richItemRenderer.content.videoRenderer`.
- **Auth**: Đính kèm header `Authorization: SAPISIDHASH <hash>` và cookie nếu đã đăng nhập để nhận feed cá nhân hóa.

---

### Trang 3: Chi Tiết Video & Trình Phát (Video Detail & Player Screen)
* **Mã màn hình**: `P03`
* **Lớp gốc**: `free.premium.tuber.module.video_play_detail_impl.page.VideoDetailFragment`, `VideoDetailViewModel`, `MainVideoPlayerOverlayView`, `free.premium.tuber.player.watch.service.MainPlayer`
* **Mục đích**: Trọng tâm của ứng dụng. Nhận video ID, giải mã cipher stream qua QuickJS, ghép luồng video/audio trên `media_kit`, phát toàn màn hình hoặc nửa màn hình kèm thông tin tương tác và danh sách đề xuất tiếp theo.

#### 1. Components & Widgets con:
- `VideoSurface`: Khung chiếu video phần cứng dựa trên `media_kit_video` (hỗ trợ giải mã MediaCodec phần cứng 4K/60fps).
- `PlayerControlsOverlay`: Lớp phủ điều khiển tự động ẩn sau 3 giây:
  - Nút Play/Pause/Replay trung tâm.
  - Nút Next Video / Previous Video.
  - Thanh tua (SeekBar) hiển thị thời gian đã phát, thời gian tổng, và vạch buffer tải trước.
  - Nút Fullscreen toggle (chuyển đổi màn hình ngang dọc).
  - Nút bật/tắt phụ đề (CC).
  - Nút Cài đặt (bánh răng) mở `PlayerMoreOptionsSheet`.
  - Nút Phát nền (Headphones icon) và nút Thu nhỏ PiP.
- `VideoMetadataSection`:
  - Tiêu đề video đầy đủ.
  - Lượt xem, ngày phát hành, nút "Xem thêm" mở rộng mô tả chi tiết.
- `ChannelBar`: Avatar kênh, tên kênh, số người đăng ký, nút "Đăng ký" (Subscribe / Subscribed đỏ/xám).
- `ActionButtonsBar`: Dải nút bấm ngang: Thích (Like), Không thích (Dislike), Chia sẻ (Share), Tải xuống (Download), Lưu vào Danh sách phát (Save).
- `CommentsPreviewCard`: Khung xem trước bình luận nổi bật nhất (Hiển thị số lượng bình luận, tap vào sẽ trượt mở `CommentsSheet`).
- `RelatedVideosList`: Danh sách các video liên quan/đề xuất kế tiếp.

#### 2. Thuộc tính & Trạng thái (Properties & State):
```dart
class VideoPlayerState {
  final VideoItem currentVideo;
  final StreamManifest? manifest;       // Chứa danh sách URL adaptive video và audio
  final String currentQuality;          // "1080p", "720p", "480p", "Auto"
  final AudioTrack? selectedAudioTrack; // Audio track hiện tại (ưu tiên vi.*)
  final Duration position;              // Vị trí đang phát
  final Duration duration;              // Tổng thời lượng
  final Duration bufferPosition;        // Vị trí đã nạp đệm
  final bool isPlaying;
  final bool isBuffering;
  final bool isFullscreen;
  final bool isLiked;
  final bool isSubscribed;
  final List<VideoItem> relatedVideos;
}
```

#### 3. Phương thức & Xử lý sự kiện (Methods & Handlers):
- `initializePlayback(String videoId)`:
  1. Gọi InnerTube `/player` lấy stream manifest và dữ liệu cipher.
  2. Nạp file `base.js` vào QuickJS runtime để giải mã signature `s` và tham số `n-param`.
  3. Tìm luồng video tốt nhất và luồng audio (ưu tiên `defAudTrkId: vi.*`).
  4. Đưa 2 URL độc lập vào `media_kit` Player để mux luồng và phát.
- `seekTo(Duration target)`: Tua video tới mốc thời gian.
- `togglePlayPause()`: Tạm dừng / Tiếp tục phát.
- `toggleFullscreen()`: Khóa hoặc mở xoay ngang màn hình (`SystemChrome.setPreferredOrientations`).
- `enableBackgroundPlay()`: Chuyển âm thanh sang Android `ForegroundService` với `MediaSession` notification, tắt hiển thị video trên màn hình để tiết kiệm pin.
- `triggerPiP()`: Gọi Android Native API `enterPictureInPictureMode()`.
- `toggleLike()` / `toggleSubscribe()`: Cập nhật trạng thái tương tác cục bộ và đồng bộ lên tài khoản Google nếu có.

#### 4. Giao tiếp với các trang khác:
- Nhận lệnh từ `Root Shell`, `HomeFeed`, `SearchScreen`, `PlaylistScreen`: Nhận `videoId` để nạp video mới.
- Mở `CommentsBottomSheet`: Khi bấm vào `CommentsPreviewCard`.
- Mở `PlayerMoreOptionsSheet`: Khi bấm icon Bánh răng cài đặt.
- Tự động phát tiếp: Khi video kết thúc, tự động nạp video đầu tiên trong `relatedVideos`.
- Cập nhật lịch sử: Ghi nhận video đã xem vào database SQLite cục bộ (`drift`).

#### 5. Quản lý trạng thái & Call API:
- **Endpoint 1 (Lấy luồng phát)**: `POST https://www.youtube.com/youtubei/v1/player`
  - Payload: `{ "videoId": "<id>", "context": { "client": { "clientName": "ANDROID", "clientVersion": "19.09.37" } } }`
  - Response: `streamingData.adaptiveFormats` (chứa URL hoặc `signatureCipher`), `captions`, `videoDetails`.
- **Endpoint 2 (Lấy video liên quan & mô tả)**: `POST https://www.youtube.com/youtubei/v1/next`
  - Payload: `{ "videoId": "<id>", "context": { ... } }`
  - Response: `contents.twoColumnWatchNextResults.results.results.contents` (chi tiết video, danh sách `watchNextRenderer` chứa related videos, comment continuation token).

---

### Trang 4: Menu Tùy Chọn Phát Nâng Cao (Player More Options Sheet)
* **Mã màn hình**: `P04`
* **Lớp gốc**: `free.premium.tuber.module.video_play_detail_impl.more.MoreOptionsMainFragment`, `MoreOptionsCaptionFragment`, `MoreOptionsTimerFragment`
* **Mục đích**: Cung cấp giao diện BottomSheet cho các cấu hình phát nâng cao của video hiện tại.

#### 1. Components & Widgets con:
- `QualitySelectorTile`: Hiển thị độ phân giải hiện tại (vd: `1080p60`), bấm vào mở danh sách độ phân giải sẵn có (2160p 4K, 1440p, 1080p, 720p, 480p, 360p, Auto).
- `AudioTrackSelectorTile`: Danh sách luồng âm thanh đa ngôn ngữ (vd: `Tiếng Việt (Bản lồng tiếng gốc)`, `English [Original]`, `Español`).
- `PlaybackSpeedTile`: Tốc độ phát (0.25x, 0.5x, 0.75x, Chuẩn 1.0x, 1.25x, 1.5x, 1.75x, 2.0x).
- `SleepTimerTile`: Hẹn giờ tắt nhạc (Tắt, 10 phút, 15 phút, 30 phút, 45 phút, 60 phút, Khi hết video hiện tại, Tùy chỉnh).
- `SubtitlesTile`: Chọn ngôn ngữ phụ đề hoặc tắt phụ đề.
- `LoopVideoSwitch`: Công tắc tự động phát lặp lại video đang xem.
- `StatsForNerdsTile`: Bật cửa sổ thông số kỹ thuật (Resolution, Codec: VP9/AV01/AVC1, Connection Speed, Dropped Frames).

#### 2. Thuộc tính & Trạng thái:
- Danh sách các track video, audio, phụ đề hiện khả dụng của video từ `StreamManifest`.
- Cấu hình hẹn giờ đang chạy (`Timer? sleepTimer`).

#### 3. Phương thức & Handlers:
- `selectQuality(String resolution)`: Báo `media_kit` chuyển luồng video mới giữ nguyên vị trí timestamp hiện tại.
- `selectAudioTrack(AudioTrack track)`: Thay thế luồng audio URL trong player.
- `setPlaybackSpeed(double speed)`: Gọi `player.setRate(speed)`.
- `setSleepTimer(Duration duration)`: Đếm ngược thời gian, khi hết giờ thì gọi `player.pause()`.

#### 4. Giao tiếp & State Management:
- Kết nối trực tiếp với `playerProvider`. Không gọi API mạng mới, chỉ thao tác trên stream data đã có.

---

### Trang 5: Tìm Kiếm & Gợi Ý Từ Khóa (Search & Autocomplete Screen)
* **Mã màn hình**: `P05`
* **Lớp gốc**: `free.premium.tuber.module.search_impl.search.content.SearchContentFragment`, `SearchContentViewModel`, `SearchToolbarViewModel`
* **Mục đích**: Hỗ trợ người dùng nhập từ khóa tìm kiếm với tính năng gợi ý từ khóa trực tiếp (Live Autocomplete) và quản lý lịch sử tìm kiếm cục bộ.

#### 1. Components & Widgets con:
- `SearchHeaderBar`: Nút Back, TextField nhập từ khóa có nút Clear (`X`), nút Voice Search (tìm bằng giọng nói).
- `SearchHistoryList`: Danh sách các từ khóa người dùng đã tìm trước đây (icon đồng hồ), nút xóa từng từ khóa và nút "Xóa tất cả lịch sử tìm kiếm".
- `TrendingSearchList`: Các từ khóa xu hướng / hot words phổ biến do YouTube gợi ý (icon ngọn lửa).
- `SuggestionListView`: Khi người dùng gõ phím, danh sách gợi ý tự động hiện ra với mũi tên chéo (tap vào để điền từ khóa hoặc tìm kiếm ngay).

#### 2. Thuộc tính & Trạng thái:
```dart
class SearchInputState {
  final String query;
  final List<String> searchHistory;
  final List<String> liveSuggestions;
  final bool isTyping;
}
```

#### 3. Phương thức & Handlers:
- `onQueryChanged(String query)`: Debounce 250ms, gọi API YouTube Suggest lấy danh sách gợi ý.
- `submitSearch(String query)`: Lưu query vào lịch sử SQLite, đóng bàn phím, điều hướng sang `SearchResultsScreen`.
- `deleteHistoryItem(String query)`: Xóa từ khóa khỏi database cục bộ.
- `clearAllHistory()`: Xóa sạch bảng lịch sử tìm kiếm.

#### 4. Giao tiếp & Call API:
- **API Gợi ý từ khóa**: `GET https://suggestqueries.google.com/complete/search?client=youtube&ds=yt&q=<encoded_query>`
- **Response**: Mảng JSON lồng nhau chứa chuỗi các từ gợi ý.

---

### Trang 6: Kết Quả Tìm Kiếm & Bộ Lọc (Search Results & Filter Screen)
* **Mã màn hình**: `P06`
* **Lớp gốc**: `free.premium.tuber.module.search_impl.search.result.page.all.SearchResultFragment`, `SearchResultViewModel`
* **Mục đích**: Hiển thị danh sách kết quả tìm kiếm đa dạng (Video, Kênh, Danh sách phát) và cho phép lọc kết quả theo nhiều tiêu chí.

#### 1. Components & Widgets con:
- `ResultFilterBar`: Nút mở BottomSheet bộ lọc và các chip lọc nhanh (Tất cả, Video, Kênh, Danh sách phát).
- `FilterBottomSheet`:
  - *Sắp xếp theo (Sort by)*: Mức độ liên quan, Ngày tải lên, Số lượt xem, Đánh giá.
  - *Loại nội dung (Type)*: Tất cả, Video, Kênh, Danh sách phát, Phim.
  - *Thời lượng (Duration)*: Bất kỳ, Dưới 4 phút, 4 - 20 phút, Trên 20 phút.
  - *Tính năng (Features)*: Trực tiếp (Live), 4K, HD, Phụ đề (CC), Creative Commons.
- `SearchResultList`: Danh sách hỗn hợp:
  - Thẻ `VideoSearchResultItem` (Thumbnail ngang, thời lượng, tiêu đề, tên kênh, lượt xem).
  - Thẻ `ChannelSearchResultItem` (Avatar lớn, tên kênh, số sub, nút Đăng ký).
  - Thẻ `PlaylistSearchResultItem` (Thumbnail xếp lớp, số lượng video trong list).

#### 2. Thuộc tính & Trạng thái:
```dart
class SearchResultState {
  final String query;
  final SearchFilter currentFilter;
  final List<SearchResultItem> results;
  final String? continuationToken;
  final bool isLoading;
}
```

#### 3. Phương thức & Handlers:
- `performSearch({SearchFilter? filter})`: Gọi InnerTube search với bộ lọc tương ứng.
- `loadMoreResults()`: Nạp trang kết quả tiếp theo với `continuationToken`.
- `applyFilter(SearchFilter newFilter)`: Làm mới danh sách kết quả theo tiêu chí mới.

#### 4. Quản lý trạng thái & Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/search`
- **Payload**:
  ```json
  {
    "context": { "client": { "clientName": "ANDROID", "clientVersion": "19.09.37" } },
    "query": "<query_string>",
    "params": "<encoded_filter_params>"
  }
  ```

---

### Trang 7: Video Ngắn Shorts (Shorts Pager Screen)
* **Mã màn hình**: `P07`
* **Lớp gốc**: `free.premium.tuber.module.shorts_impl.fragment.ShortsVideoFragment`, `ShortsVideoCardFragment`, `ShortVideoViewModel`, `ShortsPlayerManager`
* **Mục đích**: Mang lại trải nghiệm xem video ngắn tỷ lệ dọc 9:16 vô tận, cuộn trang theo phương thẳng đứng với khả năng tự động nạp trước (pre-warming) và tự động lặp lại (loop).

#### 1. Components & Widgets con:
- `VerticalPageView`: Container cuộn snap từng trang theo chiều dọc.
- `ShortsVideoCard`:
  - Player Surface 9:16 toàn màn hình.
  - Nút Play/Pause ẩn/hiện dạng animation khi chạm vào màn hình.
  - Cột hành động bên phải:
    - Nút Thích (Like icon + số lượt thích).
    - Nút Không thích (Dislike icon).
    - Nút Bình luận (Comment icon + số comment, tap mở ShortsCommentSheet).
    - Nút Chia sẻ (Share icon).
    - Đĩa nhạc âm thanh gốc xoay tròn.
  - Phần metadata góc dưới bên trái:
    - Tên kênh + Avatar nhỏ + Nút Đăng ký (Subscribe đỏ).
    - Tiêu đề Shorts + Hashtags (vd: `#shorts #trend`).
    - Tên bài hát / âm thanh gốc kèm icon nốt nhạc chạy chữ.

#### 2. Thuộc tính & Trạng thái:
```dart
class ShortsState {
  final List<ShortsItem> items;
  final int currentIndex;
  final String? continuationToken;
  final bool isPlaying;
}
```

#### 3. Phương thức & Handlers:
- `onPageChanged(int index)`: Dừng player của video trước, khởi động player của video hiện tại, bắt đầu tải trước (preload) video kế tiếp (+1).
- `toggleShortsLike(String videoId)`: Thao tác like/unlike.
- `openShortsComments(String videoId)`: Mở BottomSheet bình luận dành riêng cho Shorts mà không làm dừng video.

#### 4. Quản lý trạng thái & Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/browse` với `browseId: "FEshorts"` hoặc qua endpoint `/player` của video Shorts.

---

### Trang 8: Kênh Đăng Ký (Subscriptions Screen)
* **Mã màn hình**: `P08`
* **Lớp gốc**: `free.premium.tuber.module.subscription_impl.page.SubscriptionOutsideFragment`, `SubscriptionOutsideViewModel`
* **Mục đích**: Hiển thị bảng tin tổng hợp tất cả các video mới nhất từ những kênh mà người dùng đã bấm Đăng ký.

#### 1. Components & Widgets con:
- `ChannelStoryBar`: Dải cuộn ngang trên cùng chứa avatar tròn của các kênh đã subscribe, có chấm xanh/đỏ biểu thị kênh có video mới hoặc đang livestream, nút "Tất cả" để xem danh bạ toàn bộ kênh.
- `SubFilterChips`: "Tất cả", "Hôm nay", "Video dài", "Shorts", "Trực tiếp", "Chưa xem".
- `SubFeedListView`: Bảng tin video từ các kênh đã đăng ký, hiển thị theo thứ tự thời gian xuất bản mới nhất.
- `NotLoggedInPromptView`: Nếu người dùng chưa đăng nhập, hiển thị thông báo hướng dẫn đăng nhập tài khoản Google để đồng bộ danh sách kênh đăng ký.

#### 2. Thuộc tính & Trạng thái:
```dart
class SubscriptionState {
  final List<SubscribedChannel> channels;
  final List<VideoItem> feedVideos;
  final String? continuationToken;
  final bool isAuthenticated;
}
```

#### 3. Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/browse` với `browseId: "FEsubscriptions"`. Yêu cầu header `SAPISIDHASH` và Cookie hợp lệ.

---

### Trang 9: Thư Viện / Cá Nhân (Library & You Screen)
* **Mã màn hình**: `P09`
* **Lớp gốc**: `free.premium.tuber.module.user_assets_impl.page.user_assets.UserAssetsFragment`, `LibraryViewModel`, `MeFragment`
* **Mục đích**: Trung tâm quản lý dữ liệu cá nhân của người dùng: Lịch sử xem, Danh sách phát đã tạo, Video đã thích, và lối tắt vào Cài đặt.

#### 1. Components & Widgets con:
- `ProfileHeaderSection`:
  - Khi đã đăng nhập: Avatar Google, Tên hiển thị, Email/@handle, nút "Chuyển tài khoản".
  - Khi là khách (Guest): Banner khuyến khích đăng nhập Google để lưu dữ liệu lên đám mây.
- `HistoryHorizontalSection`: Dải thẻ video xem gần đây cuộn ngang kèm nút "Xem tất cả" (mở `WatchHistoryScreen`).
- `PlaylistsHorizontalSection`: Danh sách các playlist của người dùng, playlist "Video đã thích" (Liked Videos), "Xem sau" (Watch Later), và nút "+ Danh sách phát mới".
- `QuickSettingsList`: Các mục truy cập nhanh: Tải xuống (Offline Media), Cài đặt ứng dụng, Bộ cân bằng âm thanh Equalizer, Trợ giúp & Phản hồi.

#### 2. Thuộc tính & State Management:
- Sử dụng kết hợp SQLite cục bộ (`drift`) để lưu lịch sử và danh sách phát offline khi dùng Guest Mode, kết hợp với dữ liệu InnerTube `FEuser_assets` khi đã đăng nhập.

---

### Trang 10: Chi Tiết Kênh YouTube (Channel Detail Screen)
* **Mã màn hình**: `P10`
* **Lớp gốc**: `free.premium.tuber.module.channel_impl.page.ChannelFragment`, `ChannelViewModel`
* **Mục đích**: Hiển thị toàn diện thông tin một kênh sáng tạo nội dung YouTube với đầy đủ các tab danh mục.

#### 1. Components & Widgets con:
- `ChannelHeader`: Ảnh bìa kênh (Banner 16:9 widescreen), Ảnh đại diện (Avatar), Tên kênh, @Handle, Số lượng người đăng ký, Số lượng video, Nút "Đăng ký / Đã đăng ký", Icon Chuông thông báo (Tất cả, Cá nhân hóa, Tắt).
- `ChannelTabs`:
  1. *Trang chủ (Home)*: Video tiêu biểu giới thiệu kênh, các hàng video theo danh mục.
  2. *Video*: Toàn bộ video dài của kênh, bộ lọc: Mới nhất, Phổ biến nhất, Cũ nhất.
  3. *Shorts*: Lưới 3 cột video ngắn của kênh.
  4. *Trực tiếp (Live)*: Các luồng phát trực tiếp đã lưu hoặc sắp diễn ra.
  5. *Danh sách phát (Playlists)*: Các playlist do kênh tạo.
  6. *Giới thiệu (About)*: Mô tả kênh, ngày tham gia, tổng lượt xem, đường dẫn liên kết ngoài (Facebook, Twitter, Website).

#### 2. Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/browse` với `browseId: "<channel_id_UC...>"` và các `params` tab tương ứng.

---

### Trang 11: Chi Tiết Danh Sách Phát (Playlist Detail Screen)
* **Mã màn hình**: `P11`
* **Lớp gốc**: `free.premium.tuber.module.playlist_impl.page.playlist_detail.PlaylistDetailFragment`, `PlaylistDetailViewModel`
* **Mục đích**: Hiển thị thông tin playlist, danh sách các video thành viên và điều khiển phát theo chuỗi.

#### 1. Components & Widgets con:
- `PlaylistHeader`: Thumbnail đại diện, Tiêu đề playlist, Tên tác giả, Số lượng video, Ngày cập nhật cuối, Nút "Phát tất cả" (Play All), Nút "Phát xáo trộn" (Shuffle), Nút "Lưu playlist".
- `PlaylistItemsList`: Danh sách video có đánh số thứ tự (1, 2, 3...), hỗ trợ kéo thả đổi vị trí (ReorderableListView), nút 3 chấm xóa video khỏi danh sách.

#### 2. Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/browse` với `browseId: "VL<playlist_id>"`.

---

### Trang 12: Bình Luận & Phản Hồi (Comments & Replies Bottom Sheet)
* **Mã màn hình**: `P12`
* **Lớp gốc**: `free.premium.tuber.module.comments_impl.comment.ui.CommentsFragment`, `RepliesFragment`, `CommentsViewModel`
* **Mục đích**: Hiển thị danh sách bình luận của video, hỗ trợ sắp xếp và mở rộng các phản hồi phân cấp (Replies).

#### 1. Components & Widgets con:
- `CommentsHeader`: Tổng số bình luận, nút chuyển đổi sắp xếp ("Bình luận hàng đầu" vs "Mới nhất trước").
- `CommentItem`:
  - Avatar tác giả bình luận.
  - Tên tác giả, huy hiệu nếu là chủ kênh (Creator Badge), mốc thời gian (vd: `3 ngày trước`).
  - Nội dung bình luận (hỗ trợ click mốc thời gian timestamp như `02:15` để tua video, click link rút gọn).
  - Lượt thích, nút Like, nút Dislike.
  - Nút xem phản hồi: "Xem 15 câu trả lời" kèm icon mũi tên xuống.
- `RepliesView`: Danh sách các câu trả lời thụt đầu dòng dưới bình luận cha.

#### 2. Call API:
- **Endpoint**: `POST https://www.youtube.com/youtubei/v1/next` với `continuation: "<comment_token>"`.

---

### Trang 13: Trò Chuyện Trực Tiếp (Live Chat Overlay)
* **Mã màn hình**: `P13`
* **Lớp gốc**: `free.premium.tuber.module.livechat_impl.ui.LiveChatFragment`, `LiveChatViewModel`
* **Mục đích**: Hiển thị luồng tin nhắn trò chuyện theo thời gian thực khi đang phát livestream.

#### 1. Components:
- Danh sách tin nhắn cuộn tự động (Auto-scroll to bottom).
- Huy hiệu người xem: Thành viên kênh, Quản trị viên (Moderator), Chủ kênh.
- Thẻ SuperChat / Tin nhắn tài trợ nổi bật có màu sắc đặc biệt.

---

### Trang 14: Lịch Sử Xem Video (Watch History Management Screen)
* **Mã màn hình**: `P14`
* **Lớp gốc**: `free.premium.tuber.module.history_impl.page.history_inside.list.HistoryInsideListFragment`, `LocalRecentManager`
* **Mục đích**: Quản lý toàn bộ danh sách video người dùng đã từng xem, sắp xếp theo nhóm ngày.

#### 1. Components & Tính năng:
- Gom nhóm theo thời gian: "Hôm nay", "Hôm qua", "Tuần này", "Tháng này".
- Thanh tìm kiếm trong lịch sử xem.
- Nút "Xóa toàn bộ lịch sử xem" (Clear Watch History) và "Tạm dừng ghi lịch sử" (Pause Watch History toggle).
- Xóa từng video riêng lẻ khỏi lịch sử bằng thao tác vuốt hoặc nút 3 chấm.

---

### Trang 15: Thịnh Hành & Bảng Xếp Hạng (Trending & Music Charts Screen)
* **Mã màn hình**: `P15`
* **Lớp gốc**: `free.premium.tuber.module.trending_impl.trending.child.TrendingChildFragment`, `TrendingMusicFragment`
* **Mục đích**: Khám phá các nội dung đang thịnh hành và bảng xếp hạng âm nhạc YouTube theo từng quốc gia.

#### 1. Components:
- Dải tab: "Thịnh hành chung", "Âm nhạc (Charts)", "Trò chơi", "Phim ảnh".
- Bảng xếp hạng Top 100 ca khúc / Top Music Videos thịnh hành nhất kèm số thứ hạng (1, 2, 3...) và biến động vị trí (+2, -1, Mới).
- Bộ chọn quốc gia (Country Selector): Đổi khu vực bảng xếp hạng (Việt Nam, Hoa Kỳ, Hàn Quốc, Nhật Bản...).

---

### Trang 16: Đăng Nhập & Quản Lý Tài Khoản (Google Auth & Account Manager)
* **Mã màn hình**: `P16`
* **Lớp gốc**: `free.premium.tuber.module.account_impl.page.account.AccountActivity`, `LoginFragment`, `AccountManagerFragment`
* **Mục đích**: Cho phép người dùng đăng nhập tài khoản Google an toàn mà **không cần MicroG**, đồng bộ cookies và tính toán chữ ký bảo mật.

#### 1. Components & Cơ chế kỹ thuật:
- `GoogleLoginWebView`: In-app WebView tải trang đăng nhập chính thức `https://m.youtube.com/signin`.
- Hỗ trợ hoàn toàn các hình thức xác minh 2 bước của Google (2FA, SMS OTP, Google Prompt, Passkeys).
- `CookieInterceptor`: Tự động quét và bắt các cookie phiên khi URL chuyển hướng thành công về `m.youtube.com`:
  - `SID`, `HSID`, `SSID`, `APISID`, `SAPISID`
  - `LOGIN_INFO`, `__Secure-3PAPISID`, `__Secure-3PSID`
- `SapisidHasher`: Tính toán mã băm SHA1 thời gian thực:
  $$\text{SAPISIDHASH} = \text{timestamp} + \text{"\_"} + \text{sha1}(\text{timestamp} + \text{" "} + \text{SAPISID} + \text{" "} + \text{"https://www.youtube.com"})$$
- `SecureAuthStorage`: Mã hóa và lưu trữ cookie an toàn bằng `flutter_secure_storage`.
- `AccountManagerDialog`: Hiển thị thông tin profile, nút "Đổi tài khoản khác" và nút "Đăng xuất / Xóa tài khoản khỏi máy".

---

### Trang 17: Cài Đặt Ứng Dụng (Settings Screen)
* **Mã màn hình**: `P17`
* **Lớp gốc**: `free.premium.tuber.module.settings_impl.SettingsActivity`, `MainSettingsFragment`, `GeneralSettingsFragment`
* **Mục đích**: Cung cấp cấu hình toàn diện cho ứng dụng.

#### 1. Danh mục cài đặt:
- **Chung (General)**:
  - Giao diện (Theme): Tối (Dark), Sáng (Light), Theo hệ thống.
  - Ngôn ngữ ứng dụng (Tiếng Việt, English...).
  - Thời gian tua khi chạm đúp (5s, 10s, 15s, 20s, 30s).
- **Video & Âm thanh (Playback)**:
  - Chất lượng video mặc định khi dùng Wi-Fi (Tối đa, 1080p, 720p, Tự động).
  - Chất lượng video mặc định khi dùng Dữ liệu di động 4G/5G (Tiết kiệm dữ liệu, 480p, Tự động).
  - Ưu tiên luồng âm thanh Tiếng Việt (`defAudTrkId: vi.*`).
  - Chế độ phát nền khi tắt màn hình (Bật / Tắt).
  - Tự động bật PiP khi bấm nút Home.
- **Nội dung & Vị trí (Content & Region)**:
  - Quốc gia đề xuất nội dung (Việt Nam, US, JP...).
  - Chế độ hạn chế (Restricted Mode) lọc video nhạy cảm.
- **Dữ liệu & Bộ nhớ (History & Storage)**:
  - Xóa bộ nhớ cache.
  - Xóa lịch sử tìm kiếm / xem.

---

### Trang 18: Bộ Cân Bằng Âm Thanh (Equalizer / Sound Effects Activity)
* **Mã màn hình**: `P18`
* **Lớp gốc**: `free.premium.tuber.module.sound_effects_impl.effect.QueenEffectSettingActivity`, `QueenMotherBoard`
* **Mục đích**: Cung cấp bộ hiệu ứng âm thanh chuyên nghiệp nâng cao trải nghiệm nghe nhạc trên YouTube.

#### 1. Components:
- Bộ EQ đa băng tần: 60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz.
- Danh sách cấu hình sẵn (Presets): Bình thường, Pop, Rock, Jazz, Cổ điển, Hip-hop, Dance, Bass Mạnh, Nhẹ nhàng.
- Núm xoay điều chỉnh Tăng âm trầm (Bass Boost Knob).
- Hiệu ứng âm thanh vòm 3D (3D Surround Sound / Virtualizer).

---

### Trang 19: Trình Phát Nhạc Thuần Âm Thanh (Local / Background Music Player)
* **Mã màn hình**: `P19`
* **Lớp gốc**: `free.premium.tuber.module.music_detail_impl.detail.LocalMediaPlayDetailFragment`, `PlayQueueFragment`
* **Mục đích**: Giao diện nghe nhạc chuyên biệt khi người dùng muốn nghe danh sách phát ở chế độ audio-only, tiết kiệm pin và băng thông.

#### 1. Components:
- Đĩa vinyl xoay tròn hiển thị artwork bài hát.
- Thanh hiển thị danh sách bài đang chờ phát (`PlayQueueBottomSheet`).
- Chế độ lặp: Lặp cả danh sách, Lặp 1 bài, Xáo trộn (Shuffle).

---

## 4. Master Checklist Toàn Bộ Tính Năng, Trang & Component

Dưới đây là bảng checklist chi tiết từng đầu việc để làm căn cứ triển khai lập trình:

### 4.1. Kiến Trúc Cốt Lõi & Động Cơ Trích Xuất (Core & Extractor)
- [ ] **QuickJS Cipher Engine**
  - [ ] Nhúng QuickJS FFI (`flutter_qjs`) biên dịch thành công trên Android (`arm64-v8a`, `armeabi-v7a`, `x86_64`).
  - [ ] Bộ nạp và cache thông minh file `base.js` của YouTube.
  - [ ] Regex trích xuất hàm biến đổi chữ ký `s` (Signature Decipher).
  - [ ] Regex trích xuất thuật toán giải mã tham số chống bóp băng thông `n-param`.
  - [ ] Khả năng tự động fallback tải lại `base.js` mới khi YouTube đổi player hash.
- [ ] **InnerTube API Client (Dart thuần)**
  - [ ] Cấu hình Client Context Spoofing (`ANDROID`, `TV_EMBEDDED`, `IOS`, `WEB`).
  - [ ] Xây dựng thuật toán tạo header `SAPISIDHASH` từ cookie Google.
  - [ ] Endpoint `/youtubei/v1/browse` (Trang chủ, Kênh, Khám phá, Kênh đăng ký).
  - [ ] Endpoint `/youtubei/v1/player` (Trích xuất adaptive streams, audio tracks, captions).
  - [ ] Endpoint `/youtubei/v1/next` (Video đề xuất tiếp theo, siêu dữ liệu chi tiết, bình luận).
  - [ ] Endpoint `/youtubei/v1/search` (Tìm kiếm video, lọc kết quả).
  - [ ] Endpoint gợi ý từ khóa Google Suggest (`suggestqueries.google.com`).
- [ ] **Media Streaming Player Engine (`media_kit`)**
  - [ ] Khởi tạo `Player` nhân `libmpv` phần cứng C++.
  - [ ] Mux (ghép luồng) động song song URL video (1080p/4K) và URL audio (Opus/AAC) trên RAM.
  - [ ] Bộ phân giải tự động ưu tiên audio track Tiếng Việt (`defAudTrkId: vi.*`).
  - [ ] Android Foreground Service duy trì âm thanh khi tắt màn hình (`WAKE_LOCK`).
  - [ ] Tích hợp `MediaSession` hiển thị thanh thông báo điều khiển (Play, Pause, Next, Prev, Artwork).
  - [ ] Tích hợp chuẩn Picture-in-Picture (PiP) của Android.

---

### 4.2. Khung Ứng Dụng & Giao Diện Cốt Lõi (UI & Navigation)
- [ ] **Root Shell & Điều Hướng (P01)**
  - [ ] Cấu trúc `PersistentShell` với `IndexedStack` cho 4 tab chính.
  - [ ] Thanh điều hướng đáy `BottomNavigationBar` (Trang chủ, Shorts, Kênh đăng ký, Thư viện).
  - [ ] `MiniplayerWidget` nổi (chiều cao 64dp, dock phía trên Bottom Bar).
  - [ ] Cử chỉ vuốt/trượt mượt mà giữa Miniplayer thu nhỏ và Trình phát mở rộng.
  - [ ] Nút Play/Pause và nút Đóng `X` hoạt động trơn tru ngay trên Miniplayer.
- [ ] **Trang Chủ Feed Video (P02)**
  - [ ] Top AppBar (Logo ứng dụng, nút tìm kiếm, avatar tài khoản).
  - [ ] Dải Category Filter Chips cuộn ngang ("Tất cả", "Âm nhạc", "Trò chơi"...).
  - [ ] Thẻ `VideoCard` (Thumbnail 16:9, nhãn thời lượng, avatar kênh, tiêu đề, metadata).
  - [ ] Hiệu ứng Shimmer Skeleton khi tải trang đầu tiên.
  - [ ] Cuộn vô tận (Infinite Scroll Pagination) với vòng xoay cuối trang.
  - [ ] Kéo xuống để làm mới (Pull-to-Refresh).
- [ ] **Màn Hình Chi Tiết Video & Trình Phát (P03)**
  - [ ] Khung chiếu video `VideoSurface` hỗ trợ đổi kích thước linh hoạt.
  - [ ] Lớp phủ `PlayerControlsOverlay` tự ẩn sau 3 giây (Play, Pause, Tua 10s, Next, Prev).
  - [ ] Thanh SeekBar tùy biến có hiển thị buffer time và timestamp hiện tại.
  - [ ] Nút chuyển đổi Toàn màn hình ngang / dọc (`SystemChrome`).
  - [ ] Khối thông tin video (Tiêu đề, Lượt xem, Ngày đăng, Mô tả mở rộng).
  - [ ] Thanh thông tin kênh (Avatar, Tên, Số sub, Nút Đăng ký màu đỏ/xám).
  - [ ] Dải nút chức năng: Thích, Không thích, Chia sẻ, Tải xuống, Lưu playlist, Nghe dưới nền, PiP.
  - [ ] Khung xem trước bình luận (Preview Card mở Comments Sheet).
  - [ ] Danh sách video liên quan (Related Videos) bên dưới trình phát.
- [ ] **Menu Tùy Chọn Phát Nâng Cao (P04)**
  - [ ] BottomSheet mở khi bấm icon Bánh răng cài đặt.
  - [ ] Tùy chọn chất lượng video (1080p, 720p, 480p, 360p, Auto).
  - [ ] Tùy chọn luồng âm thanh đa ngôn ngữ (Tiếng Việt lồng tiếng, Bản gốc...).
  - [ ] Tùy chọn tốc độ phát (0.25x - 2.0x).
  - [ ] Hẹn giờ tắt nhạc Sleep Timer (10m, 15m, 30m, hết bài...).
  - [ ] Bật / Tắt phụ đề (CC).
  - [ ] Công tắc bật tự động lặp lại video (Loop).
- [ ] **Tìm Kiếm & Gợi Ý Từ Khóa (P05 & P06)**
  - [ ] Thanh Search Bar tự động focus bàn phím.
  - [ ] Gợi ý từ khóa trực tiếp theo thời gian thực (Live Autocomplete) với độ trễ debounce.
  - [ ] Lưu lịch sử tìm kiếm vào SQLite cục bộ (`drift`).
  - [ ] Nút xóa từng mục lịch sử và xóa toàn bộ lịch sử.
  - [ ] Danh sách kết quả tìm kiếm phân trang (Video, Kênh, Playlist).
  - [ ] BottomSheet bộ lọc kết quả tìm kiếm (Sắp xếp theo ngày, thời lượng, loại nội dung).
- [ ] **Video Ngắn Shorts (P07)**
  - [ ] Giao diện `PageView.builder` cuộn dọc 9:16 toàn màn hình.
  - [ ] Tự động phát khi lướt tới và tự động lặp lại video (Loop).
  - [ ] Cột nút tương tác bên phải: Like, Dislike, Comment, Share, Sound Disc.
  - [ ] Thông tin kênh và tiêu đề video ở góc dưới bên trái.
  - [ ] BottomSheet xem bình luận dành riêng cho Shorts.
- [ ] **Kênh Đăng Ký (P08)**
  - [ ] Dải Story cuộn ngang hiển thị avatar các kênh đã subscribe.
  - [ ] Bảng tin tổng hợp các video mới nhất từ các kênh đăng ký.
  - [ ] Bộ lọc video theo thời gian ("Hôm nay", "Chưa xem"...).
  - [ ] Màn hình hướng dẫn đăng nhập nếu đang ở chế độ Guest.
- [ ] **Thư Viện & Cá Nhân (P09 & P14)**
  - [ ] Khung thông tin tài khoản Google hoặc nút Đăng nhập.
  - [ ] Hàng ngang video lịch sử đã xem (tap "Xem tất cả" mở màn hình Lịch sử chi tiết).
  - [ ] Danh sách playlist cá nhân (Video đã thích, Xem sau, Playlist tự tạo).
  - [ ] Quản lý lịch sử xem: Tìm kiếm trong lịch sử, Xóa từng video, Xóa hết, Tạm dừng ghi.
- [ ] **Chi Tiết Kênh & Danh Sách Phát (P10 & P11)**
  - [ ] Màn hình kênh: Banner, Avatar, Handle, Tabs (Trang chủ, Video, Shorts, Playlist, Giới thiệu).
  - [ ] Nút Đăng ký và thông báo chuông trên trang kênh.
  - [ ] Màn hình Playlist: Thông tin bìa, nút Phát tất cả, Phát xáo trộn, danh sách video có đánh số.
- [ ] **Bình Luận & Livestream (P12 & P13)**
  - [ ] BottomSheet bình luận với phân trang vô tận.
  - [ ] Đổi chế độ sắp xếp: "Bình luận hàng đầu" vs "Mới nhất".
  - [ ] Mở rộng và thu gọn danh sách câu trả lời con (Replies).
  - [ ] Khung Live Chat cuộn tự động cho các video phát trực tiếp.
- [ ] **Đăng Nhập Google Không Cần MicroG (P16)**
  - [ ] Màn hình WebView đăng nhập trang chính thức `m.youtube.com/signin`.
  - [ ] Cơ chế tự động chặn bắt cookie (`SAPISID`, `LOGIN_INFO`, `SID`...).
  - [ ] Lưu cookie vào `flutter_secure_storage`.
  - [ ] Quản lý tài khoản: Xem avatar, chuyển đổi tài khoản, đăng xuất về Guest Mode.
- [ ] **Cài Đặt & Tùy Biến Ứng Dụng (P17)**
  - [ ] Cài đặt Theme: Chế độ Tối (Dark) chuẩn YouTube, Sáng (Light), Theo hệ thống.
  - [ ] Cấu hình chất lượng mặc định khi dùng Wi-Fi vs 4G/5G.
  - [ ] Cấu hình ưu tiên ngôn ngữ âm thanh (Tiếng Việt).
  - [ ] Công tắc cho phép phát dưới nền khi tắt màn hình.
  - [ ] Cấu hình vị trí quốc gia đề xuất nội dung.
  - [ ] Xóa bộ nhớ đệm cache và dữ liệu tạm.

---

## 5. Kết Luận & Hướng Triển Khai Tiếp Theo

Bản phân tích trên bao quát **100% tất cả 19 màn hình/phân hệ chức năng** của Pure Tuber. Ứng dụng mới viết bằng Flutter sẽ:
1. Giữ nguyên **toàn bộ sức mạnh trích xuất video trực tiếp, giải mã cipher QuickJS và phát media phần cứng mượt mà**.
2. **Loại bỏ vĩnh viễn 100% các thành phần rác**: Ad SDKs, mã theo dõi gián điệp, mini-game H5, thông báo đẩy quảng cáo, pop-up xin đánh giá 5 sao.
3. Cung cấp trải nghiệm người dùng hiện đại, sạch sẽ và siêu nhẹ (~18MB).
