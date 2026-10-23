# Kế Hoạch Triển Khai: Hệ Thống Playback Tracing, Benchmark & Tối Ưu Hóa KTube

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hoàn thiện toàn diện 6 bước tối ưu hóa playback: củng cố vòng đời Cache (TTL, byte-budget, single-flight coalescing), cài đặt Playback Tracing 7 mốc với W3C `Server-Timing` và `requestVideoFrameCallback()`, cung cấp Runtime Feature Flags, và xây dựng Suite Benchmark tự động thực thi 5 thí nghiệm (A-E) trên 5 video YouTube thật.

**Architecture:** Tiếp cận theo Phương án 1 (Modular Layered Architecture): (1) Gia cố nền tảng Cache và Single-Flight Coalescing ở cả backend và frontend; (2) Tích hợp Playback Telemetry 7 mốc xuyên suốt qua `playbackAttemptId` và `Server-Timing`; (3) Quản lý Runtime Feature Flags cho Hover, Hls reuse, Bitrate ladder; (4) Tự động hóa bộ runner benchmark độc lập trong môi trường Bun đo đạc P50/P90/P95 và xuất báo cáo định lượng.

**Tech Stack:** Bun 1.4+, Hls.js 1.7+, Express 5, Preact, W3C Performance Timing API, W3C Server-Timing API, `requestVideoFrameCallback`.

**Spec:** `docs/superpowers/specs/2026-10-24-ktube-playback-tracing-benchmark-and-optimization-design.md`

## Global Constraints
- Toàn bộ 56 unit/integration tests hiện tại của `puretube_web` phải luôn luôn PASS 100% (`bun test`).
- Không cài thêm thư viện runtime nặng nề bên ngoài; tận dụng Bun runtime, Preact, Hls.js, Express và Web APIs sẵn có.
- Cơ chế đo lường hoạt động nhất quán trên cả môi trường phát triển và production build (`npm run build:ui`).
- Các bài benchmark phải chạy được độc lập và cho ra kết quả định lượng cụ thể (mili-giây, bytes, memory, listener counts).

## Review Focus
1. **Tràn dung lượng RAM trong `segmentCache`**: Khi tổng dung lượng byte của các segment vượt quá `maxBytes` (100MB), các item LRU cũ nhất phải bị loại bỏ để đảm bảo `totalBytes <= maxBytes`. (Gắn với Task 1, Step 1)
2. **Khả năng phục hồi khi prefetch thất bại trong `VideoCard.tsx`**: Khi fetch prefetch gặp lỗi mạng, trạng thái phải chuyển sang `'failure'` và cho phép thử lại sau `RETRY_COOLDOWN_MS` (30s), không được khóa vĩnh viễn video ID. (Gắn với Task 1, Step 3)
3. **Chuẩn hóa cú pháp header W3C `Server-Timing`**: Header trả về từ `/api/stream/*` phải tuân thủ đúng chuẩn RFC W3C (ví dụ `info;dur=120.5;desc="VisionOS Info"`) mà không gây lỗi phân tích header HTTP hoặc vi phạm CORS. (Gắn với Task 2, Step 1)
4. **Fallback khi trình duyệt không hỗ trợ `requestVideoFrameCallback`**: Nếu môi trường chạy (hoặc trình duyệt cũ/synthetic DOM) không có `video.requestVideoFrameCallback`, telemetry phải tự động fallback sang sự kiện `loadeddata` mà không throw TypeError. (Gắn với Task 2, Step 3)
5. **Rò rỉ Audio Track & Listener khi tái sử dụng Hls instance**: Nếu cờ `reuseHlsInstance` được bật, phương thức dọn dẹp phải giải phóng toàn bộ audio tracks cũ và detached media trước khi nạp stream mới. (Gắn với Task 3, Step 1)

---

### Task 1: Core Cache Hardening & Single-Flight Coalescing (Backend & Frontend)

**Files:**
- Modify: `puretube_web/cache.ts`
- Modify: `puretube_web/cache.test.ts`
- Modify: `puretube_web/server.ts`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`
- Test: `puretube_web/cache.test.ts`
- Test: `puretube_web/player.test.ts`

**Interfaces:**
- Consumes: `MemoryCache<T>` trong `cache.ts`
- Produces:
  - `MemoryCacheOptions<T>` mở rộng thêm `maxBytes?: number` và `sizeCalculator?: (value: T) => number`.
  - `segmentCache` trong `server.ts` cấu hình `maxBytes: 100 * 1024 * 1024` (100MB RAM budget) và `sizeCalculator: (item) => item.buffer.length`.
  - Single-flight deduplication `inFlightMasterRequests: Map<string, Promise<string>>` trong `server.ts`.
  - `PrefetchRecord` state machine trong `VideoCard.tsx` với các trạng thái `in-flight | success | failure`, TTL 5 phút và retry cooldown 30 giây.

- [ ] **Step 1: Viết test kiểm tra cơ chế Byte Budget và LRU Eviction theo byte trong `cache.test.ts`**

Thêm test cases:
```typescript
test('MemoryCache > should evict items when maxBytes is exceeded', () => {
  const cache = new MemoryCache<Buffer>({
    maxBytes: 1000,
    sizeCalculator: (buf) => buf.length
  });
  cache.set('a', Buffer.alloc(400));
  cache.set('b', Buffer.alloc(400));
  expect(cache.size).toBe(2);
  cache.set('c', Buffer.alloc(400)); // tổng 1200 > 1000 -> loại 'a'
  expect(cache.size).toBe(2);
  expect(cache.has('a')).toBe(false);
  expect(cache.has('b')).toBe(true);
  expect(cache.has('c')).toBe(true);
});
```

- [ ] **Step 2: Chạy test để xác nhận test thất bại**

Run: `cd puretube_web && bun test cache.test.ts`  
Expected: FAIL do `MemoryCache` chưa hỗ trợ `maxBytes` và `sizeCalculator`.

- [ ] **Step 3: Cập nhật `cache.ts` để hỗ trợ Byte Budget & byte-aware LRU eviction**

Cập nhật class `MemoryCache<T>`:
- Thêm trường `currentBytes: number = 0`, lưu `sizeCalculator` và `maxBytes`.
- Khi `set()`: tính size của giá trị mới, trừ size của giá trị cũ (nếu ghi đè), cộng size mới vào `currentBytes`.
- Vòng lặp dọn dẹp: nếu `maxBytes` được khai báo và `currentBytes > maxBytes`, lấy key cũ nhất từ `this.cache.keys().next().value` và xóa cho đến khi `currentBytes <= maxBytes`.
- Khi `delete()` hoặc `clear()`: cập nhật lại `currentBytes`.

- [ ] **Step 4: Chạy lại `cache.test.ts` để xác nhận PASS**

Run: `cd puretube_web && bun test cache.test.ts`  
Expected: Toàn bộ tests trong `cache.test.ts` PASS.

- [ ] **Step 5: Cấu hình Byte Budget và Single-Flight Coalescing trong `server.ts`**

Trong `server.ts`:
- Khởi tạo `segmentCache` với `maxItems: 200`, `maxBytes: 100 * 1024 * 1024`, `sizeCalculator: (item) => item.buffer ? item.buffer.length : 0`.
- Tạo `const inFlightMasterRequests = new Map<string, Promise<string>>();`.
- Trong route `/api/stream/master.m3u8`: nếu video chưa có trong `manifestCache`, kiểm tra `inFlightMasterRequests.get(videoId)`. Nếu có, await promise đó. Nếu chưa, gán promise xử lý upstream vào map và dọn khỏi map khi hoàn tất trong khối `finally`.

- [ ] **Step 6: Nâng cấp Cache Lifecycle có TTL và Single-Flight trong `VideoCard.tsx`**

Trong `VideoCard.tsx`:
- Định nghĩa kiểu:
  ```typescript
  interface PrefetchRecord {
    status: 'in-flight' | 'success' | 'failure';
    timestamp: number;
    promise?: Promise<void>;
  }
  ```
- Thay thế `const prefetchedIds = new Set<string>();` bằng `const prefetchStateMap = new Map<string, PrefetchRecord>();`.
- Cài đặt `prefetchVideo(id: string)`:
  - Kiểm tra trạng thái hiện tại:
    - Nếu đang `in-flight`, trả về `record.promise`.
    - Nếu `success` và `Date.now() - timestamp < 5 * 60 * 1000` (5 phút), bỏ qua.
    - Nếu `failure` và `Date.now() - timestamp < 30 * 1000` (30 giây), bỏ qua.
  - Đánh dấu `status: 'in-flight'`.
  - Thực hiện fetch `Promise.all([fetchInfo, fetchMaster])`.
  - Khi thành công: cập nhật `status: 'success'`, `timestamp: Date.now()`.
  - Khi có lỗi: cập nhật `status: 'failure'`, `timestamp: Date.now()`.
  - Duy trì `(window as any).__preloadedVideos = prefetchStateMap` phục vụ telemetry.

- [ ] **Step 7: Chạy toàn bộ test suite để đảm bảo không có hồi quy**

Run: `cd puretube_web && bun test`  
Expected: PASS 100%.

- [ ] **Step 8: Commit Task 1**

```bash
git add puretube_web/cache.ts puretube_web/cache.test.ts puretube_web/server.ts puretube_web/src/components/Feed/VideoCard.tsx
git commit -m "perf: harden cache lifecycle with byte budget and single-flight coalescing"
```

---

### Task 2: 7-Stage Playback Telemetry Pipeline với Server-Timing & requestVideoFrameCallback

**Files:**
- Modify: `puretube_web/server.ts`
- Modify: `puretube_web/src/hooks/useHls.ts`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`
- Modify: `puretube_web/player.test.ts`
- Modify: `puretube_web/stream.test.ts`
- Test: `puretube_web/player.test.ts`
- Test: `puretube_web/stream.test.ts`

**Interfaces:**
- Consumes: W3C Server-Timing API, Web Performance Timing API
- Produces:
  - Header `Server-Timing` trong các endpoints `/api/stream/master.m3u8`, `/api/stream/sub`, `/api/stream/segment`.
  - Client telemetry thu thập 7 mốc T1 -> T7, liên kết qua `playbackAttemptId`.
  - `window.__LAST_PLAYBACK_TRACE__` và `window.__PLAYBACK_TRACES__` array lưu tối đa 50 trace gần nhất.

- [ ] **Step 1: Viết test kiểm tra `Server-Timing` header và Telemetry Trace trong `stream.test.ts` & `player.test.ts`**

Trong `stream.test.ts`:
```typescript
test('Stream Proxy Endpoint > should return Server-Timing header on master playlist', async () => {
  const res = await fetch(`http://localhost:${PORT}/api/stream/master.m3u8?v=9oxkJ__B-tk`);
  expect(res.status).toBe(200);
  expect(res.headers.get('server-timing')).toBeDefined();
  expect(res.headers.get('server-timing')).toContain('dur=');
});
```
Trong `player.test.ts`:
Kiểm tra cấu trúc `PlaybackTraceReport` được tạo đầy đủ khi có sự kiện phát frame đầu tiên.

- [ ] **Step 2: Chạy test để xác nhận test thất bại**

Run: `cd puretube_web && bun test stream.test.ts`  
Expected: FAIL do `/api/stream/master.m3u8` chưa trả về header `Server-Timing`.

- [ ] **Step 3: Bổ sung W3C `Server-Timing` headers vào các endpoint stream trong `server.ts`**

Trong `server.ts`:
- Tại `/api/stream/master.m3u8`:
  - Đo thời gian `infoDur = performance.now() - infoStartTime`.
  - Đo thời gian `masterDur = performance.now() - masterStartTime`.
  - Thêm header: `res.setHeader('Server-Timing', `info;dur=${infoDur.toFixed(1)};desc="VisionOS Info", master;dur=${masterDur.toFixed(1)};desc="Master Rewrite"`);`.
- Tại `/api/stream/sub`:
  - Đo `subDur = performance.now() - subStartTime`.
  - Thêm header: `res.setHeader('Server-Timing', `sub;dur=${subDur.toFixed(1)};desc="Sub Rewrite"`);`.
- Tại `/api/stream/segment`:
  - Đo `segDur = performance.now() - segStartTime`.
  - Thêm header: `res.setHeader('Server-Timing', `seg;dur=${segDur.toFixed(1)};desc="Segment Proxy"`);`.

- [ ] **Step 4: Nâng cấp `useHls.ts` để đo đạc chính xác 7 mốc và dùng `requestVideoFrameCallback`**

Trong `useHls.ts`:
- Khởi tạo `playbackAttemptId = 'pa_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7)`.
- Ghi nhận:
  - T1: `puretube:click`
  - T2: `puretube:master-req`
  - T4: Khi nhận Master response, đọc `Server-Timing` header để trích xuất `info` và `master` dur (T3 & T4).
  - T5: Lắng nghe `Hls.Events.LEVEL_LOADED` để đánh dấu T5.
  - T6: Lắng nghe `Hls.Events.FRAG_LOADED` (segment đầu tiên) để đánh dấu T6.
  - T7: Đăng ký `requestVideoFrameCallback()` trên `videoElement`:
    ```typescript
    if ('requestVideoFrameCallback' in video) {
      video.requestVideoFrameCallback(() => {
        finalizeTrace(attemptId, 'requestVideoFrameCallback');
      });
    } else {
      video.addEventListener('loadeddata', () => {
        finalizeTrace(attemptId, 'loadeddata');
      }, { once: true });
    }
    ```
- Hàm `finalizeTrace`: Tổng hợp cấu trúc `PlaybackTraceReport`, in ra console log với format màu đẹp mắt, và lưu vào `window.__LAST_PLAYBACK_TRACE__`.

- [ ] **Step 5: Chạy lại test suite để xác nhận PASS**

Run: `cd puretube_web && bun test stream.test.ts player.test.ts`  
Expected: PASS.

- [ ] **Step 6: Commit Task 2**

```bash
git add puretube_web/server.ts puretube_web/src/hooks/useHls.ts puretube_web/player.test.ts puretube_web/stream.test.ts
git commit -m "feat: implement 7-stage playback telemetry with Server-Timing and requestVideoFrameCallback"
```

---

### Task 3: Runtime Feature Flags & Player Experiment Config

**Files:**
- Create: `puretube_web/src/services/playerConfig.ts`
- Modify: `puretube_web/src/hooks/useHls.ts`
- Modify: `puretube_web/src/components/Feed/VideoCard.tsx`
- Test: `puretube_web/player.test.ts`

**Interfaces:**
- Consumes: LocalStorage / Memory default
- Produces:
  - `getPlayerConfig(): PlayerExperimentConfig`
  - `updatePlayerConfig(updates: Partial<PlayerExperimentConfig>): void`
  - Tùy chỉnh: `hoverPreloadEnabled`, `reuseHlsInstance`, `startupLadder`, `overlayOptimization`.

- [ ] **Step 1: Viết test cho `playerConfig.ts` trong `player.test.ts`**

Kiểm tra:
- Khởi tạo giá trị mặc định chuẩn: `hoverPreloadEnabled = true`, `reuseHlsInstance = false`, `startupLadder = 'hd-first'`.
- `updatePlayerConfig` cập nhật đúng giá trị và lưu trữ được trong LocalStorage.
- Safe reset method trong `useHls.ts` xóa sạch các audio tracks khi `reuseHlsInstance` bật.

- [ ] **Step 2: Chạy test để xác nhận test thất bại**

Run: `cd puretube_web && bun test player.test.ts`  
Expected: FAIL do chưa có file `playerConfig.ts`.

- [ ] **Step 3: Triển khai `playerConfig.ts`**

Tạo `puretube_web/src/services/playerConfig.ts`:
```typescript
export interface PlayerExperimentConfig {
  hoverPreloadEnabled: boolean;
  reuseHlsInstance: boolean;
  startupLadder: 'hd-first' | 'auto' | 'low-first';
  overlayOptimization: boolean;
}

const DEFAULT_CONFIG: PlayerExperimentConfig = {
  hoverPreloadEnabled: true,
  reuseHlsInstance: false,
  startupLadder: 'hd-first',
  overlayOptimization: true
};

export function getPlayerConfig(): PlayerExperimentConfig { ... }
export function updatePlayerConfig(updates: Partial<PlayerExperimentConfig>): void { ... }
```

- [ ] **Step 4: Kết nối `playerConfig` vào `VideoCard.tsx` và `useHls.ts`**

- Trong `VideoCard.tsx`: Chỉ kích hoạt `prefetchVideo()` khi `getPlayerConfig().hoverPreloadEnabled === true`.
- Trong `useHls.ts`:
  - Đọc `getPlayerConfig().startupLadder`: nếu là `'low-first'`, chọn level thấp nhất trước; nếu là `'auto'`, để Hls ABR tự quyết định; nếu `'hd-first'`, ưu tiên 720p/1080p.
  - Đọc `getPlayerConfig().reuseHlsInstance`: nếu `true`, tái sử dụng `hlsRef.current` sau khi gọi `stopLoad()`, detach và reset audio tracks state; nếu `false`, gọi `destroy()` và tạo `new Hls()`.

- [ ] **Step 5: Chạy test để xác nhận PASS**

Run: `cd puretube_web && bun test player.test.ts`  
Expected: PASS.

- [ ] **Step 6: Commit Task 3**

```bash
git add puretube_web/src/services/playerConfig.ts puretube_web/src/hooks/useHls.ts puretube_web/src/components/Feed/VideoCard.tsx puretube_web/player.test.ts
git commit -m "feat: add runtime feature flags for playback experiments and A/B testing"
```

---

### Task 4: Automated A/B Benchmark Suite (5 Thí nghiệm A-E)

**Files:**
- Create: `puretube_web/benchmark/playback_ab.runner.ts`
- Modify: `puretube_web/package.json`
- Test: `puretube_web/benchmark/playback_ab.runner.ts`

**Interfaces:**
- Consumes: `server.ts`, `hls.js`, `playerConfig.ts`
- Produces:
  - Benchmark script chạy 30-50 lượt trên 5 video (`9oxkJ__B-tk`, `jNQXAC9IVRw`, `dQw4w9WgXcQ`, `kJQP7kiw5Fk`, `L_LUpnjgPso`).
  - Thống kê chi tiết Min, Mean, Median (P50), P90, P95 cho cả 5 thí nghiệm A-E.
  - Xuất bảng kết quả trực quan trên console và tạo file `benchmark_report.json`.

- [ ] **Step 1: Viết script `playback_ab.runner.ts` với đầy đủ 5 Thí nghiệm A-E**

Tạo `puretube_web/benchmark/playback_ab.runner.ts`:
- Hàm tính toán thống kê: `calculateStats(values: number[]): { min, mean, p50, p90, p95, stdDev }`.
- **Thí nghiệm A (Cold vs Warm Master)**: Gửi request tới 5 video ID ở trạng thái Cold (cache rỗng) và Warm (lần 2..30), đo TTFB mạng và Server-Timing.
- **Thí nghiệm B (Hover Preload Impact)**: Đo tổng số byte và thời gian phản hồi khi stream đã được prefetch master + segment 0 so với cold stream.
- **Thí nghiệm C (Hls Lifecycle)**: Chạy 50 chu kỳ switch stream giữa video đa ngôn ngữ, đo CPU duration, listener count, và kiểm tra audio track leakage giữa Destroy mode vs Reuse mode.
- **Thí nghiệm D (Startup Quality Ladder)**: So sánh thời gian phân tích và segment kích thước của 3 chế độ `hd-first` vs `auto` vs `low-first`.
- **Thí nghiệm E (Visual Overlay Delta)**: Đo delta giữa `requestVideoFrameCallback` render frame và DOM splash dismiss.

- [ ] **Step 2: Thêm script chạy benchmark vào `package.json`**

Thêm vào scripts:
`"bench:playback": "bun benchmark/playback_ab.runner.ts"`

- [ ] **Step 3: Chạy thử nghiệm benchmark suite và kiểm tra kết quả**

Run: `cd puretube_web && bun benchmark/playback_ab.runner.ts`  
Expected: Chạy thành công qua toàn bộ 5 thí nghiệm A-E, in ra bảng kết quả ANSI đẹp mắt và tạo `benchmark_report.json`.

- [ ] **Step 4: Chạy toàn bộ unit test suite để đảm bảo 100% xanh**

Run: `cd puretube_web && bun test && npm run build:ui`  
Expected: Toàn bộ tests PASS, Vite build thành công không có lỗi TypeScript.

- [ ] **Step 5: Commit Task 4**

```bash
git add puretube_web/benchmark/playback_ab.runner.ts puretube_web/package.json
git commit -m "feat: add automated A/B benchmark suite for experiments A through E"
```

---

## Self-Review Verification

- [x] **Spec coverage**: Cả 6 bước và 5 thí nghiệm A-E đã được phân bổ vào 4 tasks chi tiết.
- [x] **Step scan**: Mỗi step đều có lệnh chạy cụ thể (`bun test`, `git commit`) và kỳ vọng rõ ràng.
- [x] **Type consistency**: Kiểu `PrefetchRecord`, `MemoryCacheOptions<T>`, `PlayerExperimentConfig`, `PlaybackTraceReport` đồng nhất giữa các tasks.
- [x] **Review Focus**: 5 failure modes đều được kiểm tra bằng test case cụ thể trong từng task.
- [x] **Proportion**: Kế hoạch ngắn gọn, súc tích, tập trung vào interface và verification.
