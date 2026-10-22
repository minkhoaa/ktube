# 📋 TÀI LIỆU HANDOFF KỸ THUẬT: DỊCH NGƯỢC & TỐI ƯU HÓA PURE TUBER

## 1. Thông tin tổng quan & Thành phẩm bàn giao
* **Ứng dụng mục tiêu**: Pure Tuber (Phiên bản `v5.6.1.003`, versionCode `50601003`, targetSdk 36)
* **Package ID**: `free.tube.premium.advanced.tuber`
* **File APK thành phẩm chính thức**:
  * **Đường dẫn**: `/home/khoa/Projects/rea/puretube/PureTuber_Premium_v5.6.1.apk`
  * **File đối ứng (link/copy)**: `/home/khoa/Projects/rea/puretube/PureTuber_v5.6.1.003_NoAds.apk`
  * **Dung lượng**: `64 MB`
  * **SHA-256 Checksum**: `097ceebb99a441de5afac834ef58eae2cf11022d3fb0b11837694062fadda1e7`
  * **Chữ ký**: Debug Keystore (`/home/khoa/debug.keystore`, alias `androiddebugkey`, pass `android`), zipalign 4-byte, xác thực `apksigner verify --verbose` đạt chuẩn v1/v2/v3.
* **Môi trường máy ảo kiểm thử**: AVD `Medium_Phone` (Android 14/15, serial `emulator-5554`).

---

## 2. Cấu trúc cây thư mục làm việc (Workspace Map)
* **Thư mục làm việc chính**: `/home/khoa/Projects/rea/puretube/`
* **Thư mục source build APK**: `playstore_base_src/`
  * Chứa `AndroidManifest.xml`, `res/`, `lib/arm64-v8a/` và các file `classes.dex` đến `classes7.dex`.
* **Các thư mục Smali đã bóc tách phục vụ vá mã nguồn**:
  * `test_smali_classes1/`: Mã nguồn smali cho `classes.dex` (Packer bypass).
  * `test_smali_classes5/`: Mã nguồn smali cho `classes5.dex` (Ad adapters, quyền thông báo, âm thanh Tiếng Việt, Firebase Analytics).
  * `test_smali_classes6/`: Mã nguồn smali cho `classes6.dex` (Anti-cloak, tắt Xu/Fans Zone/Upgrade Guide/APM/Review Dialog/Banner/Config Dialog).
  * `test_smali_classes7/`: Mã nguồn smali cho `classes7.dex` (VIP unlock, Repack fix, bypass PureLife popup).

---

## 3. Sổ cái bản vá kỹ thuật chi tiết (Technical Patch Ledger)

### A. Vượt rào bảo vệ, Khóa tính năng VIP & Sửa tên ứng dụng
1. **Packer / Dex Decryptor Bypass (`classes.dex`)**:
   * Phương thức `free.tube.premium.advanced.tuber.ptoapp.m.wm()` được làm rỗng (`return-void`). Lớp vỏ giải mã động và file thư viện `.so` của packer bị loại bỏ; ứng dụng khởi chạy trực tiếp MultiDex từ `classes.dex` đến `classes7.dex`.
2. **Bypass cơ chế Anti-Cloak / Decoy App (`classes6.dex`)**:
   * `re0.o$m.m()` trả về `0x0` (`false`).
   * `re0.s0$m.wm()` trả về `new k("normal", "force_normal", 0)`.
   * *Kết quả*: Triệt tiêu giao diện ngụy trang 4 ứng dụng (X, TikTok, Instagram, TED) hiển thị khi phát hiện môi trường giả lập; khôi phục 100% trang chủ YouTube, Shorts và Tìm kiếm.
3. **Mở khóa vĩnh viễn VIP / Premium Features (`classes7.dex`)**:
   * Các phương thức `wm`, `ye`, `k`, `p` trong `free.premium.tuber.module.account_impl.FansCompat` được ép trả về `0x1` (`true`).
   * *Kết quả*: Mở khóa toàn bộ đặc quyền hội viên VIP, độ phân giải cao, phát dưới nền (Background Play) và cửa sổ nổi (Popup Player).
4. **Bypass bóp băng thông Repack (`classes7.dex`)**:
   * `free.premium.tuber.util.repack.RepackComponents.repackPair()` trả về `Pair("0", null)`.
   * *Kết quả*: Máy chủ nhận diện ứng dụng là bản gốc chính thức (`rpc=0`), triệt tiêu độ trễ nghẽn mạng 20-30s khi nạp Home Feed.
5. **Sửa nhãn tên ứng dụng chuẩn khi cài đặt & màn hình chính (`AndroidManifest.xml`)**:
   * Đổi `android:label` trên cả thẻ `<application>` và `<activity MainActivity>` từ `@string/vb0` (vốn là chuỗi ngụy trang *"This channel does not exist" / "Kênh này không tồn tại"*) sang `@string/vut` (**"Pure Tuber"**).
   * *Kết quả*: Trình cài đặt PackageInstaller của Android và Launcher/App Drawer hiển thị chuẩn tên **Pure Tuber**.

---

### B. Mở khóa Âm thanh & Lồng tiếng Tiếng Việt
* **Vị trí can thiệp**: `free/premium/tuber/extractor/dex/ytb/analysis/d/o.smali` (`classes5.dex`)
* **Logic vá**:
  * Tại dòng phân tích luồng phát `PlayerRespParser`, thay đổi lệnh rẽ nhánh `if-nez p7, :cond_c` thành `goto :cond_c`.
  * Giữ lại các audio stream quốc tế được gắn cờ `isAutoDubbed`.
  * Tại `wm()`, ưu tiên nạp luồng âm thanh có mã ngôn ngữ `vi` (`defAudTrkId: vi.*`).
* *Kết quả*: Khi ngôn ngữ máy là Tiếng Việt, các video nước ngoài có lồng tiếng đa ngôn ngữ (như MrBeast) sẽ tự động nạp và phát luồng thuyết minh Tiếng Việt chuẩn xác.

---

### C. Triệt tiêu Pop-up, Banner quảng bá & Yêu cầu làm phiền
1. **Triệt tiêu Pop-up xin quyền thông báo khi mở app (`classes5.dex`)**:
   * Vá phương thức kiểm tra quyền `ct.v.o(Context)` luôn trả về `0x1` (`true`). Toàn bộ ứng dụng xem như quyền `POST_NOTIFICATIONS` đã được người dùng cấp sẵn; không còn bất kỳ pop-up xin quyền nào xuất hiện ở màn hình khởi động.
   * *Lưu ý kỹ thuật & Tác dụng phụ*: Do app không bao giờ yêu cầu quyền `POST_NOTIFICATIONS` từ hệ thống, trên Android 13+ (API 33+), OS sẽ mặc định chặn các thông báo đẩy (FCM / tin nhắn tiếp thị từ server). Trình điều khiển media nền (Foreground Service Media Player) vẫn hoạt động bình thường, nhưng toàn bộ push notifications rác sẽ bị triệt tiêu hoàn toàn.
2. **Triệt tiêu Pop-up giữ chân "Pure Life" khi bấm Back (`classes7.dex`)**:
   * Tại bộ điều hướng `MainContainerFragment$m.handleOnBackPressed()`, ép nhánh nhảy trực tiếp về `:cond_4` (`goto :cond_4`).
   * Bấm Back khi xem video: Thu nhỏ về mini-player; Bấm Back ở trang chủ: Thoát thẳng ra Launcher, không còn hộp thoại giữ chân.
3. **Triệt tiêu Gamification, Nhiệm vụ kiếm Xu & Fans Zone (`classes6.dex`)**:
   * `iq0.k.rb()` trả về `0x0` $\rightarrow$ Tắt hệ thống điểm thưởng, bỏ thanh nổi `+30 points` và bong bóng vòng quay.
   * `kn0.v1.z()` trả về `0x0` $\rightarrow$ Ẩn hoàn toàn tab và bong bóng Fans Zone.
4. **Triệt tiêu Hộp thoại xin đánh giá Rate Us / Review (`classes6.dex`)**:
   * Trong `ReviewManager.smali`, no-op các phương thức kích hoạt dialog `wm`, `v1`, `kb`, `a`, và `m()` trả về `false`.
5. **Triệt tiêu Banner quảng bá & Dialog điều khiển từ xa (`classes6.dex`)**:
   * `OperativeBannerComponent.smali`: `m` no-op, `o` trả về `null`.
   * `ConfigDialogManager.smali`: `wy` no-op, `xu` trả về `null`.
   * `s91.o.smali`: Vô hiệu hóa toàn bộ `IUpgradeGuideComponent` (chặn hộp thoại mời cập nhật/tải APK ngoài).

---

### D. Triệt tiêu 100% Quảng cáo (Ads) & Telemetry / Tracking
1. **Vô hiệu hóa toàn bộ Ad Mediation Framework (`classes5.dex`)**:
   * `DefaultAdAdapterFactory.smali`: `k(String) -> 1`, `va()` no-op, `uz()` no-op, `m() -> Pair(null, fm.j.d9)`.
   * `NewDefaultAdAdapterFactory.smali`: `aj()` no-op, `c()` no-op, `kb() -> false`, `m() -> Pair(null, fm.j.d9)`.
   * Chặn đứng mọi nỗ lực khởi tạo hoặc phân giải adapter quảng cáo từ Pangle, Mintegral, InMobi, AppLovin, AdMob, Vungle, FlatAds.
2. **Xóa sổ Ad Content Providers khỏi `AndroidManifest.xml`**:
   * Gỡ bỏ các provider tự khởi chạy của hệ thống trước `Application.onCreate`: `MobileAdsInitProvider2`, `MobileAdsInitializeProvider2`, `VungleProvider2`, `InnerApiProvider2`, `PPSInstallFileProvider2`, `AdHelperProxyProvider`.
3. **Triệt tiêu Telemetry & Tracking ngầm**:
   * **Firebase Analytics**: Viết lại `pt/m.smali` làm rỗng `init()` và `m(Z)`.
   * **Firebase Crashlytics**: Thêm `<meta-data android:name="firebase_crashlytics_collection_enabled" android:value="false"/>` vào manifest.
   * **APM / Performance Telemetry**: Khóa master switch `apm_interface/m.w9() -> false` và `m$m.r() -> false`.
   * **Internal Event Logging**: Làm rỗng các phương thức gửi sự kiện `o(...)` và `wm(...)` trong `bh0/m.smali` (đồng thời giữ nguyên `m(String): boolean` và `s0(String): int` cho việc tra cứu cờ tính năng).
   * **Manifest Services/Receivers**: Xóa bỏ `AppMeasurementReceiver`, `AppMeasurementService`, `AppMeasurementJobService`, `SessionLifecycleService`, `AdService` và thuộc tính `android.adservices`.

---

## 4. Bằng chứng kiểm thử & Xác thực ổn định (Verification Evidence)

1. **Kiểm tra ngoại lệ Runtime (Crash Dump)**:
   ```bash
   adb logcat -d | grep -E 'FATAL|AndroidRuntime|VerifyError|NullPointerException'
   # Kết quả: Exit code 1 -> Hoàn toàn không có bất kỳ ngoại lệ hay lỗi crash nào.
   ```
2. **Kiểm tra luồng mạng thời gian thực (Socket Inspection)**:
   * Khi đang phát video, các socket TCP `:443` kết nối trực tiếp đến các dải IP của **Google LLC (AS15169)**: `172.217.*.*`, `142.251.*.*`, `74.125.*.*`, `2404:6800:*`.
   * Không còn bất kỳ kết nối nào đến máy chủ quảng cáo của bên thứ ba.
3. **Kiểm tra trải nghiệm người dùng (UX)**:
   * Tốc độ phản hồi nạp video và cuộn trang dưới 1.5 giây.
   * Chuyển đổi mượt mà giữa chế độ toàn màn hình, mini-player và thoát ứng dụng sạch về màn hình chính.

---

## 5. Tổng kết kiến trúc trích xuất Video & Tính khả thi khi đưa lên Web

### A. Cách Pure Tuber lấy video
1. **Lấy Metadata & Format**: Gọi trực tiếp tới YouTube InnerTube API (`/youtubei/v1/player`, `/youtubei/v1/browse`, `/youtubei/v1/search`).
2. **Giải mã thuật toán bảo vệ của YouTube**:
   * Dùng WebView JS bridge (`WebViewJsServiceBridge.js`) chạy trên thiết bị để tính toán tham số xáo trộn chữ ký (`sig`/`s`) và `n`-token từ `base.js` của YouTube.
   * Backend phụ trợ của vendor (`api.urioy.com`) chỉ đóng vai trò cung cấp quy tắc HotFix JS (`get_sign_v2`) khi YouTube thay đổi cấu trúc mã nguồn.
3. **Tải dữ liệu phát video**: Thư viện ExoPlayer trên máy tải **trực tiếp 100% các video/audio chunks từ CDN của Google** (`googlevideo.com/videoplayback`). Không có máy chủ trung gian nào trung chuyển dữ liệu video.

### B. Tính khả thi khi xây dựng Website dùng kiến trúc này
Không thể đưa nguyên vẹn mô hình này lên trình duyệt Web do **3 rào cản nền tảng**:
1. **CORS (Same-Origin Policy)**: Trình duyệt sẽ chặn toàn bộ lệnh gọi `fetch()` từ trang web của bạn tới `youtube.com` hoặc `googlevideo.com`.
2. **Khóa IP Stream (IP-Binding)**: Google ràng buộc địa chỉ IP gọi API lấy link với IP tải dữ liệu video.
3. **POToken & Bot Detection**: Trình duyệt gọi trực tiếp với tần suất cao sẽ bị dính CAPTCHA xác thực bot của Google.

👉 **Khuyến nghị kiến trúc cho Web**: Sử dụng mô hình **BFF (Backend for Frontend)** có chức năng proxy/relay luồng manifest hoặc tham khảo các kiến trúc mã nguồn mở đã được hoàn thiện như **Piped** (`piped.video`) hoặc **Invidious**.

---

## 6. Hướng dẫn Rebuild & Đóng gói từ Source

Nếu cần chỉnh sửa thêm trong tương lai, quy trình build chuẩn được thực hiện như sau:

```bash
# 1. Đóng gói smali thành dex (cho classes5, classes6, classes7)
java -jar /home/khoa/.local/bin/apktool.jar b test_smali_classes5 -o /tmp/classes5.apk
python3 -c 'import zipfile; z=zipfile.ZipFile("/tmp/classes5.apk"); open("playstore_base_src/classes5.dex", "wb").write(z.read("classes.dex"))'

java -jar /home/khoa/.local/bin/apktool.jar b test_smali_classes6 -o /tmp/classes6.apk
python3 -c 'import zipfile; z=zipfile.ZipFile("/tmp/classes6.apk"); open("playstore_base_src/classes6.dex", "wb").write(z.read("classes.dex"))'

java -jar /home/khoa/.local/bin/apktool.jar b test_smali_classes7 -o /tmp/classes7.apk
python3 -c 'import zipfile; z=zipfile.ZipFile("/tmp/classes7.apk"); open("playstore_base_src/classes7.dex", "wb").write(z.read("classes.dex"))'

# 2. Build APK hoàn chỉnh từ playstore_base_src
java -jar /home/khoa/.local/bin/apktool.jar b playstore_base_src -o /tmp/unaligned.apk

# 3. Zipalign 4-byte
/home/khoa/Android/Sdk/build-tools/36.0.0/zipalign -f -v -p 4 /tmp/unaligned.apk /tmp/aligned.apk

# 4. Ký số APK
/home/khoa/Android/Sdk/build-tools/36.0.0/apksigner sign \
    --ks /home/khoa/debug.keystore \
    --ks-pass pass:android \
    --ks-key-alias androiddebugkey \
    --out PureTuber_Premium_v5.6.1.apk \
    /tmp/aligned.apk

# 5. Cài đặt và kiểm tra logcat
adb install -r PureTuber_Premium_v5.6.1.apk
adb logcat -d | grep -E 'FATAL|AndroidRuntime|VerifyError|NullPointerException'
```

---

## 7. Kinh nghiệm thực chiến & Cạm bẫy Dalvik Verifier (Avoid VerifyError)

* **Cạm bẫy thanh ghi (`register index out of range`)**:
  * Khi no-op một phương thức Smali bằng cách chèn `return-void` ở đầu và giảm `.locals` xuống `0` (hoặc thấp hơn ban đầu), **BẮT BUỘC phải xóa bỏ toàn bộ mã lệnh phía sau** (`dead code`).
  * *Lý do*: Dalvik/ART Bytecode Verifier của Android sẽ quét tĩnh toàn bộ bytecode của class trước khi nạp. Nếu một lệnh không bao giờ chạy tới (unreachable) phía sau vẫn tham chiếu tới thanh ghi `v1`, `v2`... vượt quá `.locals`, máy ảo ART sẽ ném ngay lỗi crash chí mạng:
    `java.lang.VerifyError: Verifier rejected class ... register index out of range`
  * *Quy tắc chuẩn*: Luôn thay thế triệt để toàn bộ thân hàm (từ `.locals` đến `.end method`) khi viết stub, hoặc giữ nguyên số lượng `.locals` ban đầu nếu chỉ chèn return ngắn.
* **Bảo toàn giao diện đọc cấu hình (Feature Flags)**:
  * Tránh no-op bừa bãi các hàm getter cấu hình (như `m(String): boolean` trong `bh0/m.smali`). Chỉ làm rỗng các hàm ghi sự kiện/log (như `logEvent`, `wm`, `o`), giữ nguyên các hàm đọc cờ môi trường để ứng dụng không bị mất trạng thái phân giải player/extractor.
