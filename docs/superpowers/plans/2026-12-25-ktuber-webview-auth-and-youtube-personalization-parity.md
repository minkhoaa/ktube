# KTuber WebView Auth & Full YouTube Personalization Parity Plan

> **Ngày lập:** 25/12/2026  
> **Trạng thái:** Đã chốt hướng (WebView-only `WEB` + `SAPISIDHASH`), chờ triển khai  
> **Nền tảng mục tiêu:** Flutter (`ktuber/`), Android (`minSdk 24+`)  
> **Tiền đề đã hoàn tất trước plan này:**
> - Đồng bộ 2 chiều Lịch sử xem (`FEhistory` + `PlaybackHistoryReporter` qua `api/stats/playback` & `api/stats/watchtime`)
> - Đồng bộ 2 chiều Xem sau (`VLWL`), Video đã thích (`VLLL`), và Toàn bộ Danh sách phát (`FEplaylist_aggregation` / `FElibrary` + `browse/edit_playlist`, `playlist/create`, `playlist/delete`)
> - Đồng bộ toàn bộ Kênh đăng ký (`FEchannels` + `/guide`), trạng thái Like/Dislike/Subscribe thật từ `/next` & `ChannelEndpoint`, Home Feed "Không quan tâm" (`/feedback`), Shorts reload theo phiên, gợi ý tìm kiếm có cookie, và `PersonalizationSyncNotifier` tách sạch dữ liệu remote khi đăng xuất (`671 / 671` Flutter tests pass).

---

## 1. Quyết Định Kiến Trúc Đã Chốt

- **Duy nhất 1 cơ chế xác thực:** WebView đăng nhập Google (`youtube.com`) → trích xuất `Cookie` + `SAPISID` → ký `SAPISIDHASH` gọi thẳng InnerTube `WEB`.
- **Lý do:** Mở khóa **100% tính năng y hệt app YouTube gốc** (bao gồm Watch History, tiến độ xem dở, Watch Later, Liked, Custom Playlists, Subscriptions, Home Feed, Shorts, **đăng/trả lời/thích bình luận**, gợi ý tìm kiếm cá nhân hóa, Brand Account) mà không cần MicroG/GMS hay phải bảo trì bộ parser `TVHTML5` song song.
- **Mục tiêu của Plan này:** Nâng cấp WebView Auth thành trải nghiệm **"đăng nhập 1 lần, dùng lâu dài"** + hoàn thiện các chi tiết cá nhân hóa cuối cùng để trải nghiệm y hệt YouTube.

---

## 2. Chi Tiết 5 Hạng Mục Triển Khai

### Hạng mục 1: Hardening `GoogleLoginWebView` (Đăng nhập mượt, chống Google chặn)
- **File chính:** `ktuber/lib/features/auth/presentation/google_login_webview.dart`
- **Công việc:**
  1. Cập nhật User-Agent lên Chrome mới nhất (`Chrome/134.0.0.0`, không chứa dấu vết `; wv`), khớp với `InnertubeContext.webUserAgent`.
  2. Bật tường minh **Third-Party Cookies** trên Android WebView (`AndroidWebViewCookieManager.setAcceptThirdPartyCookies(controller, true)`) để luồng chuyển hướng `accounts.google.com` → `m.youtube.com` / `www.youtube.com` không bị rớt phiên.
  3. Chuẩn hóa gom cookie: đọc cookie cho cả `https://www.youtube.com` và `https://m.youtube.com`, khử trùng lặp theo tên cookie, lấy `SAPISID` (fallback `__Secure-3PAPISID`).
  4. Thêm nút chuyển nhanh chế độ **Di động / Máy tính** (Mobile/Desktop UA toggle) trên AppBar phòng trường hợp bước 2FA hoặc Passkey cần đổi layout.

---

### Hạng mục 2: Tự Gia Hạn Phiên Ngầm (`SilentCookieRefresher`)
- **Files:**
  - *Mới:* `ktuber/lib/features/auth/services/silent_cookie_refresher.dart`
  - *Sửa:* `ktuber/lib/features/auth/providers/auth_provider.dart`, `ktuber/lib/core/innertube/innertube_client.dart`
- **Cơ chế:**
  1. Khi `AuthNotifier` khôi phục phiên lúc khởi động app HOẶC bất kỳ request authenticated nào nhận `SessionExpired` (do `SAPISID` xoay vòng theo chu kỳ):
     - Không lập tức xóa phiên & đá văng người dùng.
     - Kích hoạt **single-flight `SilentCookieRefresher`** (timeout ~8s): khởi tạo một `WebViewController` ngầm tải `https://m.youtube.com` tận dụng cookie Google bền vững trong `WebViewCookieManager`.
     - Trích xuất cặp `SAPISID` + `cookieString` mới, xác thực lại qua `fetchAccountMenu()`, lưu đè vào `SecureAuthStore`, cập nhật `InnertubeClient` và retry request bị `SessionExpired` đúng 1 lần.
  2. Chỉ khi silent refresh thất bại (Google thực sự đã thu hồi phiên) hoặc người dùng bấm **Đăng xuất** thì mới xóa `SecureAuthStore` + `WebViewCookieManager.clearCookies()` và phát `sessionExpired: true`.
  3. Đảm bảo có provider injectable (`silentCookieRefresherProvider`) để unit test không phụ thuộc WebView platform thật.

---

### Hạng mục 3: Hỗ Trợ Brand Account & Chuyển Kênh YouTube (`X-Goog-PageId`)
- **Files:**
  - `ktuber/lib/core/innertube/endpoints/account_endpoint.dart`
  - `ktuber/lib/core/innertube/innertube_context.dart`
  - `ktuber/lib/core/innertube/innertube_client.dart`
  - `ktuber/lib/core/storage/secure_auth_store.dart`
  - `ktuber/lib/features/auth/providers/auth_provider.dart`
  - `ktuber/lib/features/library/presentation/library_screen.dart`
- **Công việc:**
  1. **Mở rộng `AccountProfile`:** bổ sung `channelHandle` (`@handle`) từ `activeAccountHeaderRenderer` và danh sách `AccountChannel` (`pageId`, `userName`, `channelHandle`, `userAvatar`, `subscriberCountText`, `isSelected`).
  2. **Parser `account/accounts_list`:** parse `accountItemSectionRenderer` → `accountItemRenderer`, trích xuất `pageId` từ `serviceEndpoint.selectActiveIdentityEndpoint.supportedTokens[].pageIdToken.pageId` (và `obfuscatedGaiaId` / `gaiaDelegationType` nếu là kênh chính).
  3. **Gắn ngữ cảnh kênh vào InnerTube `WEB`:**
     - Lưu `auth_page_id` trong `SecureAuthStore` (xóa khi logout).
     - `InnertubeClient.setAuthCredentials({cookie, sapisid, pageId})` gắn đồng thời:
       - Header `X-Goog-PageId: <pageId>` (khi `pageId` không rỗng)
       - Payload `context.user.onBehalfOfUser: <pageId>` (trong `InnertubeContext.buildWebPayload`)
  4. **UI Chuyển kênh trên tab Bạn (`LibraryScreen`):**
     - Hiển thị tên kênh + `@handle` dưới hồ sơ.
     - Khi tài khoản có ≥ 2 kênh (có Brand Account), hiện nút **Chuyển kênh** mở bottom sheet danh sách kênh (avatar, tên, `@handle`, số người đăng ký, dấu tick kênh đang chọn).
     - Chọn kênh mới → `AuthNotifier.switchChannel(AccountChannel)` lưu `pageId`, tăng `sessionRevision`, kích hoạt `PersonalizationSyncNotifier` dọn cache kênh cũ và đồng bộ lại toàn bộ History, Playlists, Subscriptions, Home Feed, Shorts cho kênh mới.

---

### Hạng mục 4: Hoàn Thiện Các Tương Tác Cá Nhân Hóa Chuẩn YouTube
1. **Tìm kiếm trong toàn bộ lịch sử YouTube (`FEhistory query`):**
   - *Files:* `ktuber/lib/features/history/providers/history_provider.dart`, `ktuber/lib/features/history/presentation/history_screen.dart`
   - Khi đã đăng nhập và người dùng gõ từ khóa vào ô tìm kiếm trong `HistoryScreen` (debounce ~350ms): ngoài lọc nhanh cục bộ, gọi `client.getWatchHistoryPage(query: q)` để tìm video đã xem nhiều tháng/năm trước trên YouTube; hỗ trợ phân trang `continuationToken` cho kết quả tìm kiếm lịch sử.
2. **Menu 3 chấm `VideoCard` — thêm "Không đề xuất kênh này":**
   - *Files:* `ktuber/lib/features/feed/presentation/widgets/video_card.dart`, `ktuber/lib/features/feed/providers/feed_provider.dart`, `ktuber/lib/features/feed/presentation/feed_screen.dart`
   - Hiển thị thêm dòng **Không đề xuất kênh này** (`Icons.do_not_disturb_on_outlined`) khi video có `dontRecommendChannelFeedbackToken`.
   - Khi bấm: gọi `client.sendFeedback([token])`, ẩn toàn bộ video cùng `channelId` khỏi feed hiện tại kèm SnackBar **Hoàn tác**.
3. **Chọn quyền riêng tư khi tạo Danh sách phát mới:**
   - *Files:* `ktuber/lib/features/playlist/presentation/widgets/save_to_playlist_bottom_sheet.dart`, `ktuber/lib/features/playlist/providers/user_playlists_provider.dart`
   - Thêm dropdown/chip chọn quyền riêng tư (**Riêng tư `PRIVATE`** mặc định / **Không công khai `UNLISTED`** / **Công khai `PUBLIC`**) khi đang đăng nhập và tạo danh sách phát mới, truyền thẳng `privacyStatus` vào `createRemotePlaylist`.
4. **Avatar tài khoản trong ô viết bình luận (`CommentComposer`):**
   - *Files:* `ktuber/lib/features/comments/presentation/widgets/comment_composer.dart`, `ktuber/lib/features/comments/presentation/comments_bottom_sheet.dart`
   - Hiển thị `CircleAvatar` của tài khoản/kênh đang chọn ngay cạnh `TextField` nhập bình luận.
5. *(Tùy chọn UI — xác nhận lại trước khi code)* Nút avatar tài khoản nhỏ trên AppBar của **Trang chủ (`FeedScreen`)** để bấm nhảy nhanh sang tab **Bạn** (hoặc mở trang Đăng nhập) giống YouTube gốc.

---

### Hạng mục 5: Kiểm Thử & Xác Minh Thực Tế
- **Unit & Widget Tests mới** (`ktuber/test/features/auth/` và `ktuber/test/features/history/`):
  - `SilentCookieRefresher`: retry thành công khi `SAPISID` hết hạn vs xử lý sạch khi phiên đã bị thu hồi; single-flight dedup khi nhiều request gặp `SessionExpired` cùng lúc.
  - `AccountEndpoint`: parse `@handle`, parse `account/accounts_list` (kênh chính + Brand Account), kiểm tra `X-Goog-PageId` + `context.user.onBehalfOfUser` được gửi chính xác và đổi kênh tự re-sync toàn bộ state.
  - `HistoryNotifier`: tìm kiếm remote `FEhistory` với `query` + debounce + hủy request cũ khi đổi từ khóa.
  - `FeedNotifier` & `VideoCard`: "Không đề xuất kênh này" gửi đúng `dontRecommendChannelFeedbackToken` và ẩn mọi video cùng kênh.
  - `SaveToPlaylistBottomSheet`: truyền đúng `privacyStatus` (`PRIVATE` / `UNLISTED` / `PUBLIC`) khi tạo playlist mới.
- **Lệnh kiểm chứng bắt buộc trước khi đóng gói:**
  ```bash
  FLUTTER=/home/khoa/.cache/twj-wod-check.fxAXVykb/flutter/bin/flutter
  cd ktuber && "$FLUTTER" analyze && "$FLUTTER" test
  ```
- **Kiểm thử trên máy ảo Android (`emulator-5554`):**
  - Build `--release --target-platform android-x64`, cài `adb -s emulator-5554 install -r`, test thực tế đăng nhập Google, chuyển Brand Account (nếu có), tìm kiếm trong lịch sử, tạo playlist với quyền riêng tư, và viết bình luận.
