# 📋 TÀI LIỆU HANDOFF KỸ THUẬT: PURE TUBER APK (NO-BLOAT) & KẾ HOẠCH REWRITE FLUTTER CLIENT-SIDE

> **Ngày cập nhật**: 23/10/2026  
> **Trạng thái dự án**: Hoàn thiện toàn diện (Bản APK No-Bloat đã kiểm thử thành công trên Emulator + Hoàn thiện Blueprint kiến trúc Rewrite Flutter)  
> **Phiên bản APK thành phẩm**: `PureTuber_v5.6.1_NoBloat.apk` (Sạch 100% rác, đã ký số & zipalign)  
> **Trình giả lập đã kiểm thử**: Android CLI Emulator (`Medium_Phone` AVD, Android 16/API 36)  

---

## 1. Thông Tin Thành Phẩm APK Native (Pure Tuber Debloated)

* **Ứng dụng mục tiêu**: Pure Tuber (`v5.6.1.003`, versionCode `50601003`, targetSdk 36)
* **Package ID**: `free.tube.premium.advanced.tuber`
* **File APK thành phẩm chính thức**:
  * **Đường dẫn**: `/home/khoa/Projects/rea/puretube/PureTuber_v5.6.1_NoBloat.apk`
  * **Dung lượng**: `64 MB`
  * **Checksum SHA-256**: `75e74232c989c678661f0c28cc1acf11e3b8f75bc93d6a5b4360407237c153bf`
  * **Chữ ký số**: Debug Keystore (`/home/khoa/debug.keystore`), Zipalign 4-byte (`Verification successful`), chuẩn chữ ký **v1, v2, v3** (`apksigner verify: Verifies`).

### Các bản vá kỹ thuật đã hoàn thiện:
1. **Packer Bypass & MultiDex Fix**: Làm rỗng `ptoapp.m.wm()`, gỡ bỏ lớp vỏ `.so` giải mã động, MultiDex trực tiếp từ `classes.dex` đến `classes7.dex`.
2. **Anti-Cloak / Anti-Decoy**: Ép `re0.o$m.m()` trả về `false`, xóa bỏ giao diện ngụy trang 4 app khi phát hiện giả lập, khôi phục 100% Home Feed YouTube.
3. **Mở khóa VIP Premium**: Bypass `FansCompat`, mở full tính năng độ phân giải cao, phát dưới nền (Background Play) và PiP.
4. **Fix nghẽn băng thông Repack**: `RepackComponents.repackPair()` trả về `Pair("0", null)`, loại bỏ độ trễ 20-30s khi load Home.
5. **Mở khóa Lồng tiếng Tiếng Việt**: Giữ lại `isAutoDubbed`, ưu tiên nạp luồng `defAudTrkId: vi.*` trong `PlayerRespParser`.
6. **Triệt tiêu toàn bộ Game & Ad Injection**: `AdRecyclerItemProvider` (`classes5.dex`) trả về `CollectionsKt.emptyList()`, xóa sạch 100% thẻ mini-game H5 (`TabGameItem`) và thẻ quảng cáo chèn xen kẽ trong Feed và Video Detail.
7. **Đóng băng TabGameDataManager**: Vô hiệu hóa `k`, `va`, `v1`, `wq`, `wg` trong `TabGameDataManager` (`classes6.dex`), ngắt hoàn toàn mọi tiến trình ngầm kéo dữ liệu game về máy.
8. **Dọn sạch Top Toolbar (`h6.xml`)**:
   - Xóa bỏ hoàn toàn icon Chuông thông báo (kèm chấm đỏ), icon PureLife, icon FansZone, icon Coins.
   - Mở rộng thanh tìm kiếm nối thẳng tới icon Tài khoản cá nhân.
9. **Triệt tiêu Tab Chips "Trò chơi" & "Trực tiếp"**:
   - Khóa `q91.m` trong `oo0/m.smali` (`classes6.dex`), ẩn dải `TabLayout` trong `ci.xml`.
   - Giao diện Trang chủ giờ đây mở ra là **100% video YouTube thuần túy toàn màn hình**.
10. **Tối giản Bottom Navigation Bar**:
    - Vô hiệu hóa các tab rác: `CoinsBottomALC`, `FansZoneBottomALC`, `PureEnjoyMainBottomALC`, `MinimalistMainBottomALC`, và `LocalMediaApp` ("Địa phương") (`classes6.dex`).
    - Bộ lọc `MainRouter.sf` (`classes5.dex`) loại bỏ sạch các tab thừa.
    - Thanh điều hướng đáy chỉ còn đúng **3 tab video cốt lõi**:
      1. 🏠 **TRANG CHỦ** (Home Feed YouTube sạch 100%)
      2. ⚡ **Shorts** (Lướt video ngắn mượt mà)
      3. ▶️ **VIDEO CỦA TÔI** (Đăng ký, Lịch sử xem, Danh sách phát, Đã thích)
11. **Triệt tiêu toàn bộ Pop-up & Balloon Guides**:
    - `GuideComponent.j()` trả về `"show_main"`, vô hiệu hóa các bong bóng hướng dẫn tính năng.
    - `ReviewManager`: Ép `m()` trả về `false`, `o()` trả về `null`, làm rỗng các hàm mở pop-up xin đánh giá 5 sao ("Rate Us").
    - `UpgradeManager`: Ép `k()` trả về `Boolean.FALSE`, chặn pop-up nhắc cập nhật và tải APK ngầm.
    - `LockScreenRemindingActivity`: Vô hiệu hóa hàm kích hoạt `oo1.o.i()`, chặn màn hình khóa quảng bá.
12. **Dọn sạch AndroidManifest**:
    - Loại bỏ 87 Activity/Provider/Service rác và 10 `activity-alias` mồ côi (Ad SDKs: Pangle, Vungle, InMobi, AppLovin, FlatAds, Huawei PPS, CoinsActivity...).
    - Gỡ bỏ toàn bộ quyền quảng cáo: `com.google.android.gms.permission.AD_ID`, `android.permission.ACCESS_ADSERVICES_*`.

---

## 2. Kết Quả Nghiên Cứu Chuyên Sâu Về Kiến Trúc Lấy & Stream Video Của Pure Tuber

Qua quá trình reverse engineering bytecode (`jadx_unpacked/sources/free/premium/tuber/extractor/`):

### A. Quy trình trích xuất Video & Giải mã Cipher (Signature & n-param)
1. **Giao thức InnerTube**: Pure Tuber gửi request trực tiếp đến các endpoint nội bộ của YouTube:
   - `/youtubei/v1/player`: Nhận danh sách các luồng adaptive format (video & audio tách rời).
   - `/youtubei/v1/browse`: Nhận feed trang chủ, tab thịnh hành, kênh, danh sách phát.
   - `/youtubei/v1/search`: Nhận kết quả tìm kiếm và bộ lọc.
2. **Client Context Spoofing**: Luân phiên giả lập các context:
   - `TV Client` (`https://www.youtube.com/tv#/watch?v=...`) để lấy stream chất lượng cao không bị hạn chế.
   - `Android / iOS / VisionOS / Mobile Web` để bypass kiểm duyệt bot.
3. **Nhân Javascript ngầm (`JsServiceEngine` + `QuickJS`)**:
   - YouTube mã hóa các link video bằng tham số `s` (Signature) và bóp băng thông bằng biến `n` (N-parameter throttling xuống 40 KB/s) trong file `player_ias.vflset/.../base.js`.
   - Pure Tuber nhúng trực tiếp nhân **QuickJS C++** (`com.whl.quickjs.wrapper.QuickJSContext`) vào trong APK.
   - Khi chạy, app thực thi script `entry_sign_decode` trên QuickJS để giải mã `s` và `n`, trả về link trực tiếp (`googlevideo.com/videoplayback?...`) đã được mở khóa băng thông tối đa.

### B. Quy trình Phát Video & Streaming
1. **Adaptive Muxing**: YouTube phân tách luồng hình ảnh (1080p, 720p, 480p H.264/VP9/AV1) và luồng âm thanh (Opus 160kbps, AAC). ExoPlayer nhận 2 URL độc lập và thực hiện muxing (ghép luồng) đồng bộ tại thời gian thực trên RAM.
2. **Multi-audio / Dubbing**: Ưu tiên chọn audio track có `defAudTrkId: vi.*` (Tiếng Việt) trong `BusinessAnalyseInfo`.
3. **Background Play**: Sử dụng Android `ForegroundService` (`MainPlayer`) giữ CPU wake-lock để âm thanh tiếp tục phát khi tắt màn hình hoặc chuyển app.

---

## 3. Bản Thiết Kế Kiến Trúc Rewrite Bằng Flutter (100% Client-Side)

### A. Sơ đồ khối kiến trúc Flutter App độc lập:

```
┌────────────────────────────────────────────────────────┐
│                   FLUTTER UI LAYER                     │
│  - Persistent Root Player & Floating Miniplayer        │
│  - Home Feed (Infinite Scroll, Skeleton Loading)       │
│  - Shorts Page (Vertical PageView 9:16)                │
│  - Library (Local Watch History, Liked, Saved)         │
└───────────────────────────┬────────────────────────────┘
                            │
┌───────────────────────────▼────────────────────────────┐
│              DART EXTRACTOR & REPOSITORIES             │
│  - InnerTube Client (Browse, Search, Channel, Next)    │
│  - Data Models (VideoInfo, StreamManifest, Captions)   │
└───────────────────────────┬────────────────────────────┘
                            │
              ┌─────────────┴─────────────┐
              ▼                           ▼
┌──────────────────────────┐ ┌──────────────────────────┐
│   QUICKJS DART ENGINE    │ │  MEDIA_KIT / EXOPLAYER   │
│ (flutter_qjs / flutter_js│ │ (Native libmpv C++ core) │
│ - Giải mã Signature `s`  │ │ - Ghép Adaptive Video/Aud│
│ - Tính toán `n-param`    │ │ - Background Audio Svc   │
│ - Vượt bot check YouTube)│ │ - Picture-in-Picture PiP │
└──────────────────────────┘ └──────────────────────────┘
```

### B. Phân hệ công nghệ chi tiết:
1. **Engine giải mã Cipher trên Client**:
   - Sử dụng package **`flutter_qjs`** (nhúng QuickJS C++ vào Flutter qua Dart FFI).
   - Chạy trực tiếp hàm giải mã `entry_sign_decode` trên client thiết bị, không cần server trung gian.
2. **Player Engine**:
   - Sử dụng package **`media_kit`** (dựa trên nhân `libmpv` phần cứng C++ cực mạnh, hỗ trợ hardware decoding đa nền tảng).
   - Nạp song song video track + audio track rời, hỗ trợ đổi luồng lồng tiếng Tiếng Việt, PiP gốc, và background audio notification.
3. **Lưu trữ Cục bộ (Local Database)**:
   - Sử dụng **`drift`** hoặc **`isar`** (SQLite / NoSQL cục bộ siêu nhẹ) để lưu lịch sử xem, video đã thích, kênh đăng ký 100% trên máy người dùng, không cần tài khoản Google.

### C. Kế hoạch & Estimate Thời gian thực hiện:
* **Giai đoạn 1 (Core Extractor & QuickJS)**: Porting InnerTube API sang Dart + giải mã signature bằng QuickJS $\rightarrow$ **3 – 4 ngày**.
* **Giai đoạn 2 (Streaming Player, PiP, Background Play)**: Tích hợp `media_kit`, dual-stream muxing, background service $\rightarrow$ **3 – 4 ngày**.
* **Giai đoạn 3 (Giao diện Flutter mới)**: Persistent Player, Miniplayer, Home Feed, Shorts 9:16, Search Autocomplete, Library $\rightarrow$ **4 – 5 ngày**.
* **Giai đoạn 4 (Tối ưu RAM/FPS & Đóng gói APK Release)**: Profiling 60–120 FPS, tối ưu bộ nhớ, xuất APK (~18–22 MB) $\rightarrow$ **2 – 3 ngày**.
* **👉 Tổng thời gian hoàn thiện**: **12 – 16 ngày làm việc** (~2 đến 2.5 tuần).

---

## 4. Các Lựa Chọn Quyết Định Cho Session Mới

Khi bắt đầu session mới, bạn có thể chọn ngay một trong các hướng sau:

1. **LỰA CHỌN A (Bắt đầu Rewrite Flutter Standalone)**:
   - Khởi tạo repo/project Flutter mới (`puretube_flutter`).
   - Xây dựng module `dart_innertube` + `flutter_qjs` giải mã cipher trực tiếp trên mobile.
   - Tích hợp `media_kit` và xây dựng giao diện YouTube hiện đại.
2. **LỰA CHỌN B (Flutter Client kết hợp BFF Backend `puretube_web`)**:
   - Sử dụng backend Node/Bun đã có sẵn tại `puretube_web` (độ trễ 0.5ms, tải video dưới 0.25s) làm backend trung gian.
   - App Flutter chỉ tập trung vào UI và Player, siêu nhẹ (~10MB), không bao giờ lo YouTube đổi thuật toán cipher.
3. **LỰA CHỌN C (Sử dụng & Khai thác bản APK No-Bloat hiện tại)**:
   - Cài đặt file `PureTuber_v5.6.1_NoBloat.apk` lên điện thoại thật để sử dụng hàng ngày (đã sạch bóng 100% rác và quảng cáo).
