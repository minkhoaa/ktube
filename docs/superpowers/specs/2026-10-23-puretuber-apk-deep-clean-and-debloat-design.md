# Thiết Kế Kỹ Thuật: Tinh Gọn Toàn Diện Bản Pure Tuber APK (Triệt Tiêu Pop-up, Gamification, Ads & Games)

**Ngày lập**: 23/10/2026  
**Trạng thái**: Đang duyệt (Pending Approval)  
**Tài liệu tham chiếu liên quan**: `HANDOFF.md`  

---

## 1. Bối cảnh & Mục tiêu (Intent & The Why)

Sau khi đã hoàn thiện các bản vá cốt lõi ở các phiên trước (Packer Bypass, Anti-Cloak khôi phục Home Feed YouTube, Bypass VIP Premium cho Background/PiP, triệt tiêu độ trễ mạng RepackComponents và giữ luồng Lồng tiếng Tiếng Việt), bản Pure Tuber APK (`free.tube.premium.advanced.tuber`) vẫn còn chứa các thành phần rác phiền toái được nhà phát triển tích hợp nhằm mục đích thương mại và giữ chân người dùng (gamification).

Mục tiêu của đợt tinh gọn này là **bóc tách và triệt tiêu sâu hơn ở tầng Bytecode (Smali) và Android Manifest**:
1. Xóa sạch mọi pop-up phiền toái (hộp thoại đánh giá ứng dụng, hộp thoại nhắc cập nhật/tải app ngoài, màn hình khóa nhắc nhở).
2. Triệt tiêu toàn bộ hệ thống Gamification (tiền xu `CoinsActivity`, nhiệm vụ tích điểm, rương quà, vòng quay may mắn, icon đồng xu bay lơ lửng).
3. Triệt tiêu toàn bộ phân hệ Trò chơi (H5 mini-games) và cơ chế chèn ngầm các thẻ trò chơi vào Feed trang chủ.
4. Tinh giản thanh điều hướng đáy (Bottom Navigation Bar) chỉ giữ lại các tab cốt lõi phục vụ xem video thuần túy.
5. Tạo tiền đề vững chắc cho việc xây dựng một client YouTube cá nhân độc lập trong tương lai.

---

## 2. Mục tiêu, Phi mục tiêu & Ranh giới (Goals, Non-goals & Anti-goals)

### Mục tiêu (Goals):
* **G01 (Feed sạch 100%)**: Vô hiệu hóa `AdRecyclerItemProvider` để không chèn bất kỳ thẻ quảng cáo hay thẻ H5 mini-game (`TabGameItem`) nào vào danh sách hiển thị Feed và Video Detail.
* **G02 (Cắt ngầm dữ liệu Game)**: Vô hiệu hóa `TabGameDataManager` (`obtainDataNet`, `obtainDataLocal`, `tryUpdateConfig`), ngăn ứng dụng tạo luồng chạy ngầm tải dữ liệu game gây tốn CPU, pin và RAM.
* **G03 (Tối giản Bottom Bar)**: Ngăn chặn `CoinsBottomALC`, `FansZoneBottomALC`, `PureEnjoyMainBottomALC`, `MinimalistMainBottomALC` đăng ký vào `MainRouter`. Thanh điều hướng chỉ giữ lại các tab video thiết yếu: Trang chủ (`Featured`), Thịnh hành (`Trending`), Đăng ký (`Subscription`), Thư viện (`Library`) và `Shorts`.
* **G04 (Xóa Floating Coin UI)**: Vô hiệu hóa `CoinsEntranceViewModel` và `CoinsUIComponents`, triệt tiêu hoàn toàn widget nút nổi đồng xu / rương quà trên giao diện.
* **G05 (Triệt tiêu Pop-up phiền toái)**:
  - `ReviewManager`: Làm rỗng logic kích hoạt hộp thoại đánh giá "Rate Us".
  - `UpgradeManager` & `UpgradeDialogViewModel`: Làm rỗng logic nhắc cập nhật và tải ngầm APK.
  - `LockScreenRemindingActivity`: Chặn việc khởi chạy màn hình khóa quảng bá từ `oo1.o`.
* **G06 (Dọn sạch Manifest)**: Gỡ bỏ định nghĩa của `CoinsActivity`, các Activity quảng cáo còn sót lại, và `LockScreenRemindingActivity` trong `AndroidManifest.xml`.
* **G07 (Đóng gói & Ký hoàn chỉnh)**: Tái tạo các DEX liên quan (`classes5.dex`, `classes6.dex`, `classes7.dex`), hợp nhất vào APK, zipalign 4-byte và ký bằng `debug.keystore`, đảm bảo APK cài đặt và chạy mượt mà 0 crash.

### Phi mục tiêu (Non-goals):
* Không can thiệp vào các luồng đã vá ổn định: `ptoapp.m.wm()` (Packer Bypass), `re0.o$m.m()` (Anti-Cloak), `FansCompat` (VIP Bypass), `PlayerRespParser` (Vietnamese dubbing).
* Không viết lại player native (ExoPlayer wrapper) vì player hiện tại đang hoạt động ở hiệu năng tối đa.

### Ranh giới an toàn (Anti-goals):
* Tuyệt đối không gây crash ứng dụng do `ActivityNotFoundException` hoặc `ClassNotFoundException` khi có các sự kiện ngầm kích hoạt Intent. Các điểm gọi Intent phải được chặn hoặc bao bọc an toàn.
* Không làm tăng kích thước DEX vượt quá giới hạn 65K methods của từng file dex con trong MultiDex.

---

## 3. Các Phương Án Đã Cân Nhắc (Approaches)

### Phương án 1: Triệt tiêu theo cơ chế Phục vụ & Điều hướng (Smali Surgical Nullification)
* Chỉ can thiệp vào các điểm return trong Smali (chặn nạp tab, chặn nạp thẻ game, chặn show dialog).
* *Đánh giá*: Rất an toàn nhưng còn sót các Activity trong Manifest và có thể vẫn bị gọi nếu người dùng tương tác qua các intent đặc thù.

### Phương án 2: Tinh gọn Toàn diện Kết hợp (Deep Manifest & Component Pruning + Smali Nullification) — **PHƯƠNG ÁN ĐÃ CHỌN**
* Kết hợp cả 3 tầng:
  1. Tầng Smali: Cắt đứt các nguồn cung cấp dữ liệu (Provider), bộ điều hướng (Router), và ViewModel hiển thị.
  2. Tầng View/Layout: Tắt luồng kích hoạt floating button / entrance widget.
  3. Tầng Manifest: Gỡ bỏ định nghĩa Activity/Provider rác, dọn sạch quyền thừa.
* *Lý do chọn*: Đây là giải pháp hoàn chỉnh nhất, loại bỏ tận gốc cả về giao diện hiển thị, tiến trình mạng chạy ngầm và cấu hình hệ thống, đảm bảo không còn bất kỳ dấu vết nào của gamification/ads.

### Phương án 3: Bóc tách mã nguồn triệt để (Radical Bytecode Tree-Shaking)
* Xóa hẳn các thư mục bytecode `free/premium/tuber/module/fission_impl`, `free/premium/tuber/game` khỏi DEX.
* *Lý do loại bỏ*: Rủi ro gây gãy runtime rất lớn do cơ chế DI/Reflection liên kết chéo giữa các module trong Pure Tuber.

---

## 4. Chi Tiết Kỹ Thuật Triển Khai (Decided Details)

### 4.1. Triệt tiêu Game & Ads chèn vào Feed (`classes5.dex`)
* **File Smali**: `test_smali_classes5/smali/free/premium/tuber/ad/adbusiness/recyclerad/AdRecyclerItemProvider.smali`
* **Can thiệp**:
  - Phương thức `s0(...)Ljava/util/List;`: Can thiệp ngay đầu hàm để trả về `CollectionsKt.emptyList()` rỗng.
  - Phương thức `wm(...)Ljava/util/List;`: Can thiệp ngay đầu hàm để trả về `CollectionsKt.emptyList()` rỗng.
  - Kết quả: RecyclerView hoàn toàn sạch bóng, không còn `TabGameItem` hay quảng cáo nào được chèn xen kẽ giữa các video.

### 4.2. Vô hiệu hóa tiến trình ngầm của Game (`classes6.dex`)
* **File Smali**: `test_smali_classes6/smali/free/premium/tuber/game/TabGameDataManager.smali`
* **Can thiệp**:
  - `k(Ljava/lang/String;)Ljava/util/List;`: Trả về danh sách rỗng (`emptyList()`).
  - `obtainDataNet`: Trả về `Unit.INSTANCE` / `return-void` ngay đầu hàm.
  - `obtainDataLocal`: Trả về `Unit.INSTANCE` / `return-void` ngay đầu hàm.
  - `tryUpdateConfig`: Trả về `Unit.INSTANCE` / `return-void` ngay đầu hàm.
  - Kết quả: Không bao giờ thực hiện HTTP request tải danh sách game, không đọc ghi SQLite table game.

### 4.3. Tinh giản Bottom Tab Bar (`classes5.dex` & `classes6.dex`)
* **File Smali**:
  - `test_smali_classes6/smali/free/premium/tuber/module/fission_impl/coins/ui/init/CoinsBottomALC.smali`:
    - Trong phương thức `sf(Landroid/app/Activity;)V`, thay thế lời gọi `Lkj0/m$o;->sf(...)` bằng `return-void`.
  - `test_smali_classes6/smali/free/premium/tuber/module/fans_zone_impl/bottom_tab/FansZoneBottomALC.smali`:
    - Trong phương thức `sf(Landroid/app/Activity;)V`, thay thế bằng `return-void`.
  - `test_smali_classes6/smali/free/premium/tuber/module/pure_enjoy_impl/init/PureEnjoyMainBottomALC.smali`:
    - Trong phương thức `sf(Landroid/app/Activity;)V`, thay thế bằng `return-void`.
  - `test_smali_classes5/smali/free/premium/tuber/base_impl/main_bottom/MainRouter.smali`:
    - Trong phương thức `sf(Lms/sn;Ljava/lang/String;Lkotlin/jvm/functions/Function0;)V`:
      Kiểm tra tab target identifier; nếu thuộc nhóm cấm (`coins`, `fans_zone`, `purelife`), bỏ qua không add vào `MutableStateFlow<Set>`.
* **Kết quả**: Bottom Navigation Bar chỉ còn hiển thị các tab sạch: Trang chủ, Khám phá/Thịnh hành, Đăng ký, Thư viện cá nhân.

### 4.4. Triệt tiêu Floating Coin & Widget tích điểm (`classes6.dex`)
* **File Smali**:
  - `test_smali_classes6/smali/free/premium/tuber/module/fission_impl/coins/ui/viewmodel/CoinsEntranceViewModel.smali`:
    - Phương thức khởi tạo `entranceShow`: Cho emit cố định `false`.
  - `test_smali_classes6/smali/free/premium/tuber/module/fission_impl/coins/ui/fragment/CoinsEntranceFragment.smali`:
    - Phương thức `ht(Ljava/lang/Boolean;)V`: Ép đặt visibility của View thành `View.GONE` (0x8) bất kể dữ liệu đầu vào.
* **Kết quả**: Biến mất hoàn toàn icon đồng xu xoay/nút nổi nhận thưởng ở các góc màn hình.

### 4.5. Triệt tiêu Pop-up Đánh giá, Nâng cấp & Khóa màn hình (`classes6.dex` & `classes7.dex`)
* **File Smali `classes6.dex`**:
  - `test_smali_classes6/smali/free/premium/tuber/module/review_impl/ReviewManager.smali`:
    - Phương thức `m()` (kiểm tra điều kiện mở popup): Trả về `const/4 v0, 0x0; return v0;` (`false`).
    - Phương thức `wm(...)V` (thực thi mở popup): Chuyển thành `return-void`.
    - Phương thức `v1(...)V` (mở popup): Chuyển thành `return-void`.
  - `test_smali_classes6/smali/free/premium/tuber/module/upgrade_guide_impl/upgrade/UpgradeManager.smali`:
    - Phương thức `a(...)V`, `k(...)`, `toUpgrade`: Chuyển thành `return-void` / `return false`.
* **File Smali `classes7.dex`**:
  - `test_smali_classes7/smali/oo1/o.smali`:
    - Chặn lời gọi khởi chạy `LockScreenRemindingActivity` (loại bỏ `startActivity` hoặc bọc return an toàn).
* **Kết quả**: Ứng dụng không bao giờ bật pop-up xin đánh giá 5 sao, không bao giờ pop-up gạ tải bản cập nhật bên thứ 3, và không hiện giao diện quảng cáo trên màn hình khóa.

### 4.6. Dọn dẹp `AndroidManifest.xml`
* **Đường dẫn**: `playstore_base_src/AndroidManifest.xml`
* **Nội dung gỡ bỏ / vô hiệu hóa**:
  - `<activity android:name="free.premium.tuber.module.fission_impl.coins.ui.CoinsActivity" ... />`
  - `<activity android:name="free.tube.premium.advanced.tuber.ptoapp.player.background.guide_dialog.LockScreenRemindingActivity" ... />`
  - `<activity android:name="free.premium.tuber.ad.adbusiness.test.AdTestActivity" />`
  - `<activity android:name="free.premium.tuber.ad.ad_sdk.ui.AdSplashActivity" ... />`
  - `<activity android:name="free.premium.tuber.ad.ad_sdk.ui.AdLeakActivity" ... />`
  - `<activity android:name="free.premium.tuber.ad.ad_sdk.ui.NativeIntersActivity" ... />`
  - `<provider android:name="free.premium.tuber.ad.ad_one.sdk.ui.OneAdFileProvider" ... />`
  - Các Activity của bên thứ ba không còn phục vụ: Pangle, FlatAds, InMobi, Huawei PPS, v.v.
* **Quyền hạn cần gỡ bỏ**:
  - `com.google.android.gms.permission.AD_ID`
  - `android.permission.ACCESS_ADSERVICES_*`

---

## 5. Quy Trình Đóng Gói & Kiểm Thử (Build & Verification Pipeline)

1. **Rebuild DEX**:
   - `apktool b test_smali_classes5` $\rightarrow$ copy `test_smali_classes5/build/apk/classes.dex` thành `playstore_base_src/classes5.dex`.
   - `apktool b test_smali_classes6` $\rightarrow$ copy `test_smali_classes6/build/apk/classes.dex` thành `playstore_base_src/classes6.dex`.
   - `apktool b test_smali_classes7` $\rightarrow$ copy `test_smali_classes7/build/apk/classes.dex` thành `playstore_base_src/classes7.dex`.
2. **Tạo APK Unaligned**:
   - Tạo file `PureTuber_Debloated_unaligned.apk` chứa toàn bộ `AndroidManifest.xml`, `classes.dex` đến `classes7.dex`, `res`, `assets`, `lib`.
3. **Zipalign**:
   - Chạy `/home/khoa/Android/Sdk/build-tools/36.0.0/zipalign -p -f 4 PureTuber_Debloated_unaligned.apk PureTuber_Debloated_v5.6.1.apk`.
4. **Ký số APK (Sign)**:
   - Sử dụng `/home/khoa/Android/Sdk/build-tools/36.0.0/apksigner sign --ks /home/khoa/debug.keystore --ks-pass pass:android PureTuber_Debloated_v5.6.1.apk`.
   - Xác minh chữ ký: `apksigner verify -v PureTuber_Debloated_v5.6.1.apk`.
5. **Kiểm tra tính toàn vẹn (Verification Checklist)**:
   - File APK tạo ra hợp lệ, không lỗi cú pháp DEX.
   - Các class đã sửa có bytecode chuẩn xác (`jadx` hoặc `baksmali` decompile lại xác nhận).
   - `zipalign -c 4` trả về Verification successful.
