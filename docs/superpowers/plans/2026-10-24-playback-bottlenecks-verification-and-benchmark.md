# Kế Hoạch Kiểm Chứng & Benchmark: Điểm Giới Hạn Tốc Độ Playback (P0 & P1)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Xây dựng bộ công cụ đo lường và kiểm chứng thực nghiệm hai giả định tối ưu hóa playback (P0: Hover preload media buffer & HTTP caching; P1: Tái sử dụng Hls.js instance khi chuyển video), cung cấp số liệu thực tế về độ trễ TTFF, chi phí CPU và rủi ro rò rỉ trạng thái trước khi đưa ra quyết định kiến trúc.

**Architecture:** Sử dụng Bun Test Runner và Performance API để thiết lập 2 suite kiểm chứng độc lập: (1) Benchmark so sánh vòng đời Hls.js `destroy() + new Hls()` vs `loadSource()` để định lượng chi phí CPU và kiểm tra tính toàn vẹn của audio/subtitle tracks; (2) Benchmark đo lường độ trễ mạng của chuỗi endpoint `/api/stream/*` ở các kịch bản Cold vs Pre-warmed (Hover Preload) cùng kiểm thử bổ sung HTTP `Cache-Control` header cho media segments; (3) Client-side TTFF telemetry instrumentation trong `useHls.ts` để hiển thị thời gian phát khung hình đầu tiên.

**Tech Stack:** Bun 1.4+, Hls.js 1.7+, Express 5, Preact, W3C Performance Timing API (`performance.mark`, `performance.measure`).

**Spec:** Tài liệu review kiến trúc Playback PureTube (P0 & P1 bottlenecks review).

## Global Constraints
- Không phá vỡ 50 test cases hiện tại của toàn bộ dự án (`bun test` luôn phải pass 100%).
- Các bài benchmark phải chạy được độc lập và cho ra kết quả định lượng cụ thể (mili-giây, số lượng listener, headers).
- Mọi thay đổi ở backend và frontend phải an toàn tuyệt đối, không gây rò rỉ bộ nhớ hoặc desync audio.

## Review Focus
- **Audio tracks desync khi reuse Hls instance (P1)**: Khi chuyển từ video có tiếng Việt sang video chỉ có tiếng Anh mà không destroy instance, audio tracks cũ có bị lưu lại trong `hls.audioTracks` không?
- **Listener leakage khi reuse Hls instance (P1)**: Các listener gắn trên `Hls.Events` có bị nhân đôi (duplicate triggers) nếu không destroy hoặc unbind đúng cách không?
- **Thiếu Cache-Control header ở Stream Proxy (P0)**: Trình duyệt có cache được segment 0 từ hover preview không khi endpoint proxy chưa khai báo header `Cache-Control`?
- **Tốc độ phản hồi manifest khi pre-warm (P0)**: Độ trễ của master manifest và sub-playlist giảm bao nhiêu mili-giây giữa lần fetch đầu (cold) và lần fetch sau (warm cache)?
- **TTFF Telemetry không ảnh hưởng FPS**: Các lời gọi `performance.mark` trong client phải chạy nhẹ nhàng, không gây overhead hay rác memory.

---

### Task 1: P1 Benchmark — Hls.js Lifecycle & Stream Switching Overhead

**Files:**
- Create: `puretube_web/hls_lifecycle.bench.test.ts`
- Test: `puretube_web/hls_lifecycle.bench.test.ts`

**Interfaces:**
- Consumes: `hls.js`
- Produces: Benchmark suite so sánh 100 chu kỳ chuyển đổi stream giữa 2 chế độ:
  - Mode A: Full Destroy & Recreate (`hls.destroy()` -> `new Hls()`)
  - Mode B: LoadSource Reuse (`hls.stopLoad()` -> `hls.loadSource()`)
  - Đo lường: Tổng thời gian CPU (ms), thời gian trung bình mỗi lần switch, kiểm tra audio track leakage.

- [ ] **Step 1: Viết test benchmark vòng đời Hls trong `puretube_web/hls_lifecycle.bench.ts`**
  Khởi tạo 2 manifest mẫu (một video có track tiếng Việt, một video có track tiếng Anh). Chạy 100 lần chuyển đổi giữa 2 manifest cho cả 2 mode, đo đạc `performance.now()`, đếm số listener và kiểm tra `audioTracks`.

- [ ] **Step 2: Chạy benchmark bằng Bun**
  Run: `cd puretube_web && bun test hls_lifecycle.bench.test.ts`
  Expected: PASS và in ra bảng số liệu chi tiết so sánh CPU time và trạng thái track.

- [ ] **Step 3: Phân tích kết quả P1**
  Ghi nhận kết quả: chi phí của `new Hls()` là bao nhiêu mili-giây, có đáng để đánh đổi rủi ro audio track/state leakage hay không.

- [ ] **Step 4: Commit benchmark Task 1**
  ```bash
  git add puretube_web/hls_lifecycle.bench.test.ts
  git commit -m "test: add Hls.js lifecycle benchmark for P1 stream switching verification"
  ```

---

### Task 2: P0 Benchmark — Backend Stream Caching & Latency Breakdown

**Files:**
- Create: `puretube_web/stream_caching.bench.test.ts`
- Test: `puretube_web/stream_caching.bench.test.ts`

**Interfaces:**
- Consumes: `puretube_web/server.ts` (`app`, `manifestCache`, `subPlaylistCache`, `segmentCache`)
- Produces: Benchmark đo lường độ trễ mạng thực tế (Latency in ms) của 3 giai đoạn:
  - Master manifest: Cold vs Warm (RAM Cache)
  - Sub-playlist: Cold vs Warm (RAM Cache)
  - Segment 0: Cold vs Warm (RAM Cache)
  - Kiểm tra sự hiện diện của header `Cache-Control` trên các response.

- [ ] **Step 1: Viết benchmark kiểm tra độ trễ và Cache headers trong `puretube_web/stream_caching.bench.ts`**
  Thực hiện request master manifest, sub-playlist và segment 0 với video ID thật (`9oxkJ__B-tk`).
  Đo thời gian phản hồi ở lần 1 (Cold) và lần 2 (Warm).
  Kiểm tra header `Cache-Control` trả về từ `/api/stream/segment` và `/api/stream/master.m3u8`.

- [ ] **Step 2: Chạy benchmark bằng Bun**
  Run: `cd puretube_web && bun test stream_caching.bench.test.ts`
  Expected: In ra số liệu chênh lệch giữa Cold và Warm cache.

- [ ] **Step 3: Commit benchmark Task 2**
  ```bash
  git add puretube_web/stream_caching.bench.test.ts
  git commit -m "test: add stream caching and latency benchmark for P0 verification"
  ```

---

### Task 3: Bổ sung HTTP Cache-Control Headers cho Media Endpoints (P0 Solution)

**Files:**
- Modify: `puretube_web/server.ts`
- Test: `puretube_web/stream.test.ts`
- Test: `puretube_web/stream_caching.bench.ts`

**Interfaces:**
- Cấu hình chuẩn HTTP Caching:
  - `/api/stream/segment`: Thêm `Cache-Control: public, max-age=86400, immutable` (Video chunks là nội dung bất biến)
  - `/api/stream/sub`: Thêm `Cache-Control: public, max-age=1800` (Sub-playlist 30 phút)
  - `/api/stream/master.m3u8`: Thêm `Cache-Control: public, max-age=900` (Master manifest 15 phút)

- [ ] **Step 1: Cập nhật test trong `stream.test.ts` để kiểm tra `Cache-Control` header**
  Thêm assertion: `expect(res.headers.get('cache-control')).toContain('public')`

- [ ] **Step 2: Cập nhật `puretube_web/server.ts` để bổ sung các header `Cache-Control`**

- [ ] **Step 3: Chạy lại toàn bộ test suite để đảm bảo không hồi quy**
  Run: `cd puretube_web && bun test`
  Expected: Toàn bộ tests PASS.

- [ ] **Step 4: Commit Task 3**
  ```bash
  git add puretube_web/server.ts puretube_web/stream.test.ts
  git commit -m "perf: add proper HTTP Cache-Control headers to stream proxy endpoints"
  ```

---

### Task 4: Client-side TTFF Telemetry Instrumentation

**Files:**
- Modify: `puretube_web/src/hooks/useHls.ts`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`
- Test: `puretube_web/player.test.ts`

**Interfaces:**
- Produces:
  - Ghi nhận `performance.mark('puretube:play-requested')` khi người dùng click video.
  - Ghi nhận `performance.mark('puretube:first-frame')` khi sự kiện `loadeddata` hoặc frame đầu tiên render.
  - Đo và in ra log console `[TTFF] First frame rendered in X ms (Preloaded: true/false)`.

- [ ] **Step 1: Thêm telemetry đo TTFF trong `useHls.ts` và đánh dấu cờ preloaded trong `VideoCard.tsx`**

- [ ] **Step 2: Kiểm tra test suite và build UI**
  Run: `cd puretube_web && bun test && npm run build:ui`
  Expected: Tests pass 100%, Vite build thành công không lỗi.

- [ ] **Step 3: Commit Task 4**
  ```bash
  git add puretube_web/src/hooks/useHls.ts puretube_web/src/components/Feed/VideoCard.tsx
  git commit -m "feat: add client-side TTFF telemetry instrumentation"
  ```
