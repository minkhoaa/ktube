# Kế Hoạch Triển Khai: Tinh Gọn Toàn Diện Bản Pure Tuber APK (Deep Clean & Debloat)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Triệt tiêu hoàn toàn các thành phần rác (thẻ game, thẻ ad, tab Coins/FansZone, pop-up đánh giá/nâng cấp, màn hình khóa nhắc nhở và nút nổi tích điểm) trong bản Pure Tuber Android APK (`free.tube.premium.advanced.tuber`) để mang lại trải nghiệm xem video YouTube thuần túy, mượt mà và an toàn.

**Architecture:** Áp dụng phương pháp Tinh gọn Toàn diện Kết hợp (Hybrid Surgical Smali Nullification + Manifest/Component Pruning): can thiệp bytecode Smali ở tầng Data Provider, Router và Lifecycle để vô hiệu hóa tận gốc nguồn nạp dữ liệu và sự kiện hiển thị; kết hợp gỡ bỏ định nghĩa Activity/Provider rác trong `AndroidManifest.xml`; sau đó re-assemble MultiDex, căn chỉnh 4-byte zipalign và ký số APK bằng debug keystore.

**Tech Stack:** Smali Bytecode, Apktool 3.0.3, Android SDK Build-Tools 36.0.0 (`zipalign`, `apksigner`), Java 17, MultiDex (DEX v35).

**Spec:** `docs/superpowers/specs/2026-10-23-puretuber-apk-deep-clean-and-debloat-design.md`

## Global Constraints

- Không làm ảnh hưởng đến các bản vá hiện có: Packer bypass (`ptoapp.m.wm`), Anti-cloak bypass (`re0.o$m.m`), VIP Premium unlock (`FansCompat`), Repack latency bypass, Lồng tiếng Tiếng Việt (`PlayerRespParser`).
- MultiDex boundary: Không dịch chuyển class giữa các file DEX; sửa đúng file Smali thuộc thư mục tương ứng (`test_smali_classes5` cho `classes5.dex`, `test_smali_classes6` cho `classes6.dex`, `test_smali_classes7` cho `classes7.dex`).
- Keystore: Sử dụng `/home/khoa/debug.keystore` (alias: `androiddebugkey`, password: `android`).
- Build Tools: Sử dụng `/home/khoa/Android/Sdk/build-tools/36.0.0/` và `/home/khoa/tools/apktool/apktool.jar`.

## Review Focus

1. **Rủi ro NoClassDefFound / ActivityNotFound**: Gỡ bỏ Activity trong Manifest nhưng vẫn có Intent gọi đến $\rightarrow$ Đảm bảo triệt tiêu các điểm gọi Intent ở tầng Smali trước hoặc đặt `android:enabled="false"`.
2. **Crash do NullPointerException trong RecyclerView Adapter**: Khi `AdRecyclerItemProvider` trả về danh sách rỗng $\rightarrow$ Phải trả về `CollectionsKt.emptyList()` thay vì null.
3. **Mất Tab điều hướng chính**: Can thiệp `MainRouter` hoặc ALC $\rightarrow$ Phải đảm bảo các tab `Featured`, `Trending`, `Subscription`, `Library` và `Shorts` vẫn đăng ký bình thường.
4. **Vỡ cấu trúc DEX khi re-assemble bằng Apktool**: Không thêm method vượt quá method limit 65K; chỉ can thiệp thay thế thân hàm (body replacement).
5. **Lỗi xác thực chữ ký APK**: Chữ ký v1/v2/v3 phải hợp lệ và zipalign 4-byte phải đạt chuẩn `Verification successful`.

---

### Task 1: Triệt tiêu cơ chế chèn Game & Ads vào Feed (`classes5.dex`)

**Files:**
- Modify: `test_smali_classes5/smali/free/premium/tuber/ad/adbusiness/recyclerad/AdRecyclerItemProvider.smali`
- Modify: `test_smali_classes5/smali/free/premium/tuber/base_impl/main_bottom/MainRouter.smali`
- Output: `playstore_base_src/classes5.dex`

**Interfaces:**
- `AdRecyclerItemProvider.s0(...)Ljava/util/List;` -> Luôn trả về `CollectionsKt.emptyList()`
- `AdRecyclerItemProvider.wm(...)Ljava/util/List;` -> Luôn trả về `CollectionsKt.emptyList()`
- `MainRouter.sf(Lms/sn;Ljava/lang/String;Lkotlin/jvm/functions/Function0;)V` -> Bỏ qua không đăng ký nếu tab id là `coins`, `fans_zone`, `purelife`.

- [ ] **Step 1: Kiểm tra cấu trúc hiện tại của `AdRecyclerItemProvider.smali` và `MainRouter.smali`**

Chạy lệnh grep kiểm tra vị trí hàm `s0`, `wm` và `sf`:
```bash
grep -n -E "^\.method public final (s0|wm)\(" test_smali_classes5/smali/free/premium/tuber/ad/adbusiness/recyclerad/AdRecyclerItemProvider.smali
grep -n "^\.method public final sf(" test_smali_classes5/smali/free/premium/tuber/base_impl/main_bottom/MainRouter.smali
```

- [ ] **Step 2: Sửa `AdRecyclerItemProvider.smali` để triệt tiêu chèn thẻ Game & Ads**

Trong phương thức `s0(...)Ljava/util/List;` và `wm(...)Ljava/util/List;`, chèn đoạn code trả về danh sách rỗng ngay đầu method:
```smali
    invoke-static {}, Lkotlin/collections/CollectionsKt;->emptyList()Ljava/util/List;
    move-result-object v0
    return-object v0
```

- [ ] **Step 3: Sửa `MainRouter.smali` để lọc các tab rác**

Trong phương thức `sf(Lms/sn;Ljava/lang/String;Lkotlin/jvm/functions/Function0;)V`:
Lấy identifier của target (`invoke-interface {p1}, Lms/sn;->j()Ljava/lang/String;`), so sánh với chuỗi `"coins"`, `"fans_zone"`, `"purelife"`. Nếu trùng thì `return-void` ngay lập tức.

- [ ] **Step 4: Rebuild `test_smali_classes5` và cập nhật `classes5.dex`**

Chạy lệnh build DEX bằng apktool:
```bash
java -jar /home/khoa/tools/apktool/apktool.jar b test_smali_classes5 -o test_classes5_rebuilt.apk
unzip -p test_classes5_rebuilt.apk classes.dex > playstore_base_src/classes5.dex
ls -lh playstore_base_src/classes5.dex
```
Kỳ vọng: File `classes5.dex` được tạo thành công, dung lượng ~8-9MB, exit code 0.

- [ ] **Step 5: Commit Task 1**

```bash
git add test_smali_classes5/ playstore_base_src/classes5.dex
git commit -m "feat(apk): neutralize ad and game recycler injection and filter bottom tabs in classes5"
```

---

### Task 2: Triệt tiêu Game Data Manager, Coins/FansZone ALC & Floating UI (`classes6.dex`)

**Files:**
- Modify: `test_smali_classes6/smali/free/premium/tuber/game/TabGameDataManager.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/fission_impl/coins/ui/init/CoinsBottomALC.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/fans_zone_impl/bottom_tab/FansZoneBottomALC.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/pure_enjoy_impl/init/PureEnjoyMainBottomALC.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/risk_impl/init/MinimalistMainBottomALC.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/fission_impl/coins/ui/viewmodel/CoinsEntranceViewModel.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/fission_impl/coins/ui/fragment/CoinsEntranceFragment.smali`
- Output: `playstore_base_src/classes6.dex`

**Interfaces:**
- `TabGameDataManager.k(Ljava/lang/String;)Ljava/util/List;` -> Trả về `CollectionsKt.emptyList()`
- `TabGameDataManager.va()V`, `v1()V`, `wq()V` -> `return-void`
- `TabGameDataManager.wg(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;` -> Trả về `Unit.INSTANCE`
- `CoinsBottomALC.v1(Landroid/app/Activity;)V` -> `return-void` (không gọi `Lkj0/m$o;->sf`)
- `FansZoneBottomALC.ye(Landroid/app/Activity;)V` -> `return-void`
- `PureEnjoyMainBottomALC.va(Landroid/app/Activity;)V` -> `return-void`
- `CoinsEntranceFragment.ht(Ljava/lang/Boolean;)V` -> `return-void` hoặc ép GONE

- [ ] **Step 1: Sửa `TabGameDataManager.smali`**

- Trong method `k(Ljava/lang/String;)Ljava/util/List;`:
  ```smali
  invoke-static {}, Lkotlin/collections/CollectionsKt;->emptyList()Ljava/util/List;
  move-result-object v0
  return-object v0
  ```
- Trong method `va()V`, `v1()V`, `wq()V`: thay bằng `return-void`.
- Trong method `wg(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;`:
  ```smali
  sget-object v0, Lkotlin/Unit;->INSTANCE:Lkotlin/Unit;
  return-object v0
  ```

- [ ] **Step 2: Vô hiệu hóa đăng ký tab tại các lớp ALC**

- Trong `CoinsBottomALC.smali` (method `v1`): Xóa bỏ dòng `invoke-static {p0, p1}, Lkj0/m$o;->sf(Lkj0/m;Landroid/app/Activity;)V`, chỉ giữ lại `return-void`.
- Trong `FansZoneBottomALC.smali` (method `ye`): Tương tự, xóa bỏ lệnh gọi `sf`.
- Trong `PureEnjoyMainBottomALC.smali` (method `va`): Tương tự, xóa bỏ lệnh gọi `sf`.
- Trong `MinimalistMainBottomALC.smali` (method `va`): Tương tự, xóa bỏ lệnh gọi `sf`.

- [ ] **Step 3: Triệt tiêu nút nổi tích điểm (Coins Entrance)**

- Trong `CoinsEntranceFragment.smali` (method `ht(Ljava/lang/Boolean;)V`):
  Chèn `return-void` ngay đầu method để bỏ qua toàn bộ sự kiện hiển thị icon đồng xu.
- Trong `CoinsEntranceViewModel.smali` (method `m()` hoặc flow emit):
  Ép emit cờ hiển thị là `false`.

- [ ] **Step 4: Kiểm tra cú pháp và build thử `classes6.dex`**

```bash
java -jar /home/khoa/tools/apktool/apktool.jar b test_smali_classes6 -o test_classes6_rebuilt.apk
unzip -p test_classes6_rebuilt.apk classes.dex > playstore_base_src/classes6.dex
ls -lh playstore_base_src/classes6.dex
```
Kỳ vọng: Build thành công, file `classes6.dex` được cập nhật, dung lượng ~8-9MB.

- [ ] **Step 5: Commit Task 2**

```bash
git add test_smali_classes6/ playstore_base_src/classes6.dex
git commit -m "feat(apk): neutralize tab game data manager, coins/fans alc and floating coins in classes6"
```

---

### Task 3: Triệt tiêu Pop-up Đánh giá, Nâng cấp & Khóa màn hình (`classes6.dex` & `classes7.dex`)

**Files:**
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/review_impl/ReviewManager.smali`
- Modify: `test_smali_classes6/smali/free/premium/tuber/module/upgrade_guide_impl/upgrade/UpgradeManager.smali`
- Modify: `test_smali_classes7/smali/oo1/o.smali`
- Output: `playstore_base_src/classes6.dex`, `playstore_base_src/classes7.dex`

**Interfaces:**
- `ReviewManager.m()Z` -> Trả về `false`
- `ReviewManager.wm(...)V`, `v1(...)V`, `a(...)V`, `kb(...)V` -> `return-void`
- `UpgradeManager.a(...)V` -> `return-void`
- `UpgradeManager.k(...)Ljava/lang/Object;` -> Trả về `java.lang.Boolean.FALSE`
- `oo1.o.i(...)V` -> `return-void` (ngắt trigger `LockScreenRemindingActivity`)

- [ ] **Step 1: Sửa `ReviewManager.smali`**

- Trong method `m()Z`:
  ```smali
  const/4 v0, 0x0
  return v0
  ```
- Trong method `wm(Landroid/content/Context;Ljava/lang/String;Ljava/lang/String;)V`: thay thân hàm bằng `return-void`.
- Trong method `v1(Landroidx/fragment/app/FragmentManager;)V`: thay thân hàm bằng `return-void`.
- Trong method `a(Landroidx/fragment/app/FragmentManager;)V`: thay thân hàm bằng `return-void`.
- Trong method `kb(Landroidx/fragment/app/FragmentManager;)V`: thay thân hàm bằng `return-void`.

- [ ] **Step 2: Sửa `UpgradeManager.smali`**

- Trong method `a(Ljava/lang/String;Ljava/lang/String;)V`: thay thân hàm bằng `return-void`.
- Trong method `k(...)Ljava/lang/Object;`:
  ```smali
  sget-object v0, Ljava/lang/Boolean;->FALSE:Ljava/lang/Boolean;
  return-object v0
  ```
- Trong method `toUpgrade` / `sf` / `va`: chèn `return-void` ngay đầu hàm.

- [ ] **Step 3: Sửa `oo1/o.smali` để chặn `LockScreenRemindingActivity`**

- Trong method `i(Lfree/premium/tuber/player/watch/ui/wm;)V`:
  Chèn `return-void` ngay dòng đầu tiên để ngăn Timer và Intent khởi động `LockScreenRemindingActivity`.

- [ ] **Step 4: Rebuild `classes6.dex` và `classes7.dex`**

```bash
java -jar /home/khoa/tools/apktool/apktool.jar b test_smali_classes6 -o test_classes6_rebuilt.apk
unzip -p test_classes6_rebuilt.apk classes.dex > playstore_base_src/classes6.dex

java -jar /home/khoa/tools/apktool/apktool.jar b test_smali_classes7 -o test_classes7_rebuilt.apk
unzip -p test_classes7_rebuilt.apk classes.dex > playstore_base_src/classes7.dex

ls -lh playstore_base_src/classes6.dex playstore_base_src/classes7.dex
```
Kỳ vọng: Cả 2 DEX build thành công, exit code 0.

- [ ] **Step 5: Commit Task 3**

```bash
git add test_smali_classes6/ test_smali_classes7/ playstore_base_src/classes6.dex playstore_base_src/classes7.dex
git commit -m "feat(apk): neutralize review popups, upgrade manager, and lock screen promo"
```

---

### Task 4: Dọn dẹp `AndroidManifest.xml`

**Files:**
- Modify: `playstore_base_src/AndroidManifest.xml`

**Interfaces:**
- Gỡ bỏ hoặc vô hiệu hóa các `<activity>` và `<provider>` rác:
  - `free.premium.tuber.module.fission_impl.coins.ui.CoinsActivity`
  - `free.tube.premium.advanced.tuber.ptoapp.player.background.guide_dialog.LockScreenRemindingActivity`
  - `free.premium.tuber.ad.adbusiness.test.AdTestActivity`
  - `free.premium.tuber.ad.ad_sdk.ui.AdSplashActivity`
  - `free.premium.tuber.ad.ad_sdk.ui.AdLeakActivity`
  - `free.premium.tuber.ad.ad_sdk.ui.NativeIntersActivity`
  - `free.premium.tuber.ad.ad_one.sdk.ui.OneAdFileProvider`
  - Toàn bộ các Activity của Ad SDKs (Pangle, Vungle, InMobi, AppLovin, FlatAds, Huawei PPS).
- Gỡ các quyền hạn quảng cáo: `AD_ID`, `ACCESS_ADSERVICES_*`.

- [ ] **Step 1: Backup `AndroidManifest.xml` trước khi chỉnh sửa**

```bash
cp playstore_base_src/AndroidManifest.xml playstore_base_src/AndroidManifest.xml.bak
```

- [ ] **Step 2: Chỉnh sửa `AndroidManifest.xml`**

Dùng script Python để parse và xóa sạch các thẻ `<activity>`, `<provider>`, `<uses-permission>` quảng cáo/gamification, đảm bảo cú pháp XML không bị lỗi đóng thẻ.

- [ ] **Step 3: Kiểm tra tính hợp lệ của `AndroidManifest.xml`**

```bash
python3 -c "import xml.etree.ElementTree as ET; ET.parse('playstore_base_src/AndroidManifest.xml'); print('Manifest XML is 100% valid')"
```
Kỳ vọng: In ra `Manifest XML is 100% valid`.

- [ ] **Step 4: Commit Task 4**

```bash
git add playstore_base_src/AndroidManifest.xml
git commit -m "feat(apk): prune unused ad and gamification components from AndroidManifest"
```

---

### Task 5: Đóng gói, Zipalign, Ký số & Xác minh APK thành phẩm

**Files:**
- Source: `playstore_base_src/`
- Output: `PureTuber_v5.6.1_NoBloat.apk`

**Interfaces:**
- Input: `AndroidManifest.xml`, `classes.dex` - `classes7.dex`, `res`, `assets`, `lib`
- Output: APK đã căn chỉnh 4-byte (`zipalign`), đã ký chữ ký v1/v2/v3 bằng `debug.keystore`.

- [ ] **Step 1: Tạo file APK unaligned từ thư mục `playstore_base_src`**

```bash
cd /home/khoa/Projects/rea/puretube/playstore_base_src
rm -f ../PureTuber_Debloated_unaligned.apk
zip -0 -r ../PureTuber_Debloated_unaligned.apk AndroidManifest.xml classes*.dex resources.arsc res assets lib
cd /home/khoa/Projects/rea/puretube
ls -lh PureTuber_Debloated_unaligned.apk
```

- [ ] **Step 2: Thực hiện Zipalign 4-byte**

```bash
/home/khoa/Android/Sdk/build-tools/36.0.0/zipalign -p -f 4 PureTuber_Debloated_unaligned.apk PureTuber_v5.6.1_NoBloat.apk
/home/khoa/Android/Sdk/build-tools/36.0.0/zipalign -c -v 4 PureTuber_v5.6.1_NoBloat.apk
```
Kỳ vọng: In ra `Verification successful`.

- [ ] **Step 3: Ký số APK bằng Debug Keystore**

```bash
/home/khoa/Android/Sdk/build-tools/36.0.0/apksigner sign \
    --ks /home/khoa/debug.keystore \
    --ks-pass pass:android \
    PureTuber_v5.6.1_NoBloat.apk

/home/khoa/Android/Sdk/build-tools/36.0.0/apksigner verify --verbose PureTuber_v5.6.1_NoBloat.apk
```
Kỳ vọng:
- `Verified using v1 scheme (JAR signing): true`
- `Verified using v2 scheme (APK Signature Scheme v2): true`
- `Verified using v3 scheme (APK Signature Scheme v3): true`

- [ ] **Step 4: Decompile kiểm tra tính toàn vẹn của các class đã can thiệp**

Dùng jadx dịch ngược các class đã sửa từ chính file APK thành phẩm để xác minh không bị lỗi syntax:
```bash
jadx -d /tmp/verify_puretuber_debloat \
    --include-subpackages "free.premium.tuber.ad.adbusiness.recyclerad,free.premium.tuber.game,free.premium.tuber.module.review_impl" \
    PureTuber_v5.6.1_NoBloat.apk

head -n 40 /tmp/verify_puretuber_debloat/sources/free/premium/tuber/ad/adbusiness/recyclerad/AdRecyclerItemProvider.java
```
Kỳ vọng: Bytecode dịch ngược sạch, các hàm `s0` và `wm` trả về rỗng, `TabGameDataManager` không có logic nạp ngầm, không có lỗi phân tích cú pháp.

- [ ] **Step 5: Cập nhật tài liệu HANDOFF.md và Commit thành phẩm**

Cập nhật thông tin file APK thành phẩm (đường dẫn, dung lượng, SHA-256) vào `HANDOFF.md`.
```bash
git add HANDOFF.md PureTuber_v5.6.1_NoBloat.apk.idsig
git commit -m "chore: complete Pure Tuber deep debloat build and update documentation"
```
