# Tài Liệu Thiết Kế: Hệ Thống Đo Đạc (Tracing), Benchmark & Tối Ưu Hóa Playback KTube

**Ngày tạo:** 2026-10-24  
**Trạng thái:** Chờ duyệt (Pending Review)  
**Tác giả:** KTube Architecture & Performance Team  
**Mục tiêu:** Xây dựng hệ sinh thái đo đạc thực nghiệm (Playback Tracing với 7 mốc), bộ benchmark tự động cho 5 thí nghiệm A-E, và tối ưu hóa toàn diện vòng đời Cache cùng chiến lược phát video đạt mục tiêu khởi động tức thì (<250ms TTFF).

---

## 1. Intent & The Why

### Bối cảnh hiện tại
KTube (PureTube Web) đặt mục tiêu phát video tức thì với độ trễ khởi động khung hình đầu tiên (TTFF - Time to First Frame) dưới 250ms. Tuy nhiên:
1. **Thiếu cơ sở dữ liệu có thể tái lập**: Con số 250ms trong tài liệu chưa được xác thực bằng benchmark tự động định lượng (P50/P90/P95).
2. **Điểm mù trong Playback Pipeline**: Chưa có cơ chế phân tách thời gian tiêu tốn giữa các công đoạn: từ lúc người dùng click -> request master playlist -> VisionOS extraction ở BFF -> sub-playlist download -> first segment chunk -> frame được vẽ lên màn hình (`requestVideoFrameCallback`).
3. **Khiếm khuyết vòng đời Cache**:
   - `VideoCard.tsx`: `prefetchedIds` là một `Set<string>` toàn cục không có TTL, đánh dấu ID trước khi biết fetch thành công. Nếu prefetch lỗi hoặc cache backend hết hạn, hover lại không kích hoạt fetch mới.
   - `server.ts`: `segmentCache` chỉ lọc bằng một số chuỗi URL cố định (`gosq/0`, `gosq%2F0`, `slices=0-`), lưu `Buffer` trong RAM mà không có giới hạn tổng số byte (byte budget), nguy cơ tràn RAM khi benchmark nhiều vòng.
   - Thiếu cơ chế Single-Flight Coalescing: nhiều hover/click đồng thời vào cùng một video tạo ra các request trùng lặp làm nghẽn backend.

### Mục đích của thiết kế
Thiết lập một hệ thống quan sát (observability) và kiểm chứng thực nghiệm chặt chẽ, loại bỏ hoàn toàn các giả định cảm tính, cung cấp số liệu P50/P95 chính xác cho 5 thí nghiệm cốt lõi (A-E), đồng thời gia cố tầng cache và BFF để đạt hiệu năng cao nhất mà vẫn an toàn bộ nhớ.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- **G1 (7-Stage Playback Telemetry)**: Đo đạc chính xác 7 mốc phát video bằng cách kết hợp W3C `Server-Timing` ở backend và `performance.mark` + `requestVideoFrameCallback()` ở frontend qua định danh duy nhất `playbackAttemptId`.
- **G2 (Core Cache Hardening)**: 
  - Nâng cấp `prefetchedIds` thành state machine có TTL (5 phút) và trạng thái `in-flight | success | failure`.
  - Bổ sung Byte Budget (mặc định 100 MB) và cơ chế dọn dẹp LRU theo byte cho `segmentCache`.
  - Áp dụng Single-Flight Request Coalescing ở cả frontend và backend.
- **G3 (Automated Benchmark Suite)**: Xây dựng script benchmark độc lập bằng Bun (`puretube_web/benchmark/playback_ab.runner.ts`) tự động chạy 30-50 lượt trên 5 video YouTube thật, xuất thống kê Min, Mean, P50, P90, P95.
- **G4 (Kiểm chứng 5 Thí nghiệm A-E)**:
  - **A (Cold vs Warm Master)**: Định lượng TTFB P50/P95.
  - **B (Hover Preload)**: Đo TTFF và số byte media tải trùng khi bật/tắt preview.
  - **C (HLS Lifecycle)**: So sánh `destroy() + new Hls()` vs `reuse instance` về TTFF, CPU time, listener leakage và audio track desync.
  - **D (Startup Bitrate)**: So sánh 720p Crisp HD vs Auto EWMA vs Low-first về TTFF và hiện tượng rebuffer.
  - **E (Visual Overlay)**: Định lượng khoảng trễ giữa frame thực tế (`requestVideoFrameCallback`) và khi splash skeleton biến mất.
- **G5 (Feature Flags)**: Cung cấp cấu hình runtime để dễ dàng chuyển đổi các chế độ thử nghiệm mà không cần sửa code.

### Non-Goals
- Không tích hợp các giải pháp APM bên thứ ba nặng nề (OpenTelemetry collector, Datadog, Sentry). Toàn bộ telemetry là zero-dependency dựa trên web standards.
- Không lưu trữ telemetry vào cơ sở dữ liệu dài hạn; số liệu được in ra console log và xuất báo cáo JSON/Markdown phục vụ benchmark.
- Không thay đổi giao thức trích xuất upstream của YouTubei.js.

### Anti-Goals
- Tuyệt đối không gây rò rỉ audio tracks hoặc phát sai ngôn ngữ khi chuyển video (đặc biệt khi tái sử dụng Hls instance).
- Không để rò rỉ bộ nhớ hoặc nhân bản event listeners trong Hls.js (`duplicate triggers`).
- Không để backend bị OOM (Out Of Memory) do cache segment video không giới hạn dung lượng byte.

---

## 3. Constraints
1. **Zero Regression**: Toàn bộ 56 unit/integration tests hiện tại của `puretube_web` phải tiếp tục PASS 100% (`bun test`).
2. **Zero External Dependencies**: Không cài thêm package npm nặng nề; sử dụng Bun runtime, Preact, Hls.js, Express và Web APIs sẵn có.
3. **Production Parity**: Cơ chế đo lường phải hoạt động chính xác trên cả bản dev và production bundle (`npm run build:ui`).
4. **Reproducibility**: Mọi phép benchmark phải độc lập, có thể chạy lại nhiều lần và đưa ra kết quả nhất quán trên cùng một điều kiện mạng/thiết bị.

---

## 4. Approaches Considered & Decision

### Phương án A: Modular Layered Architecture (Được chọn)
- **Kiến trúc**: 
  - Bước 1 & 6 (Nền tảng): Nâng cấp Cache Lifecycle (TTL, state machine), Byte Budget (100MB), Single-Flight Coalescing và Telemetry (`Server-Timing` + `requestVideoFrameCallback` + `playbackAttemptId`).
  - Bước 2 (Benchmark tự động): Tạo runner Bun chạy tự động 30-50 vòng cho 5 video thực tế.
  - Bước 3, 4, 5 (A/B Tuning & Flags): Thêm runtime flags cho Hover Preview, Bitrate ladder, và kiểm chứng an toàn cho Hls reuse.
- **Đánh đổi**: Cần đầu tư công sức viết script runner và chuẩn hóa model đo lường ngay từ đầu.
- **Lý do chọn**: Giúp kết quả benchmark A-E hoàn toàn tin cậy, không bị nhiễu bởi hiện tượng nghẽn mạng do request trùng hoặc tràn RAM trong quá trình chạy 50 lần liên tục.

### Phương án B: Tuần tự nghiêm ngặt 1 → 6 (Giữ sửa Cache ở cuối)
- **Kiến trúc**: Làm lần lượt từ 1 đến 6. Cache TTL và single-flight chỉ được sửa ở bước cuối cùng.
- **Đánh đổi**: Các bài benchmark ở bước 2 và 3 dễ bị sai lệch do prefetch hover không có state machine và cache segment không giới hạn byte dễ gây nghẽn RAM/GC jitter.
- **Lý do loại**: Kết quả đo đạc ban đầu không phản ánh đúng thực tế hệ thống khi đã tối ưu.

### Phương án C: Live Debug HUD trên UI kết hợp Benchmark thủ công
- **Kiến trúc**: Dựng giao diện overlay HUD hiển thị 7 mốc đo đạc trực tiếp khi người dùng click xem video trên trình duyệt.
- **Đánh đổi**: Tốn tài nguyên vẽ UI, khó thu thập đủ 30-50 mẫu định lượng để tính P95 một cách tự động.
- **Lý do loại**: Thiếu tính tự động hóa và độ lặp lại chuẩn khoa học.

---

## 5. Detailed Technical Specifications

### 5.1. Subsystem 1: Core Cache Hardening & Single-Flight Coalescing
Tạo nền móng vững chắc cho hệ thống cache trước khi chịu tải benchmark:

1. **Frontend `VideoCard.tsx`**:
   - Thay thế `Set<string>` bằng `Map<string, PrefetchRecord>`:
     ```typescript
     interface PrefetchRecord {
       status: 'in-flight' | 'success' | 'failure';
       timestamp: number;
       promise?: Promise<void>;
     }
     ```
   - Hằng số `PREFETCH_TTL_MS = 5 * 60 * 1000` (5 phút) và `RETRY_COOLDOWN_MS = 30 * 1000` (30 giây sau khi thất bại).
   - Kiểm tra trạng thái: nếu đang `in-flight`, tái sử dụng Promise hiện tại; nếu `success` và chưa hết TTL, bỏ qua; nếu `failure` và chưa hết cooldown, không kích hoạt lại.

2. **Backend `cache.ts` & `server.ts`**:
   - Cập nhật `MemoryCache` để hỗ trợ tính toán kích thước byte:
     ```typescript
     export interface MemoryCacheOptions<T> {
       maxItems?: number;
       maxBytes?: number; // Giới hạn tổng số byte trong RAM
       defaultTtlMs?: number;
       sizeCalculator?: (value: T) => number;
     }
     ```
   - Cấu hình cho `segmentCache`: `maxItems: 200`, `maxBytes: 100 * 1024 * 1024` (100 MB RAM budget), với `sizeCalculator: (item) => item.buffer.length`.
   - Khi `totalBytes > maxBytes`, thực hiện evict các mục LRU cũ nhất cho đến khi dung lượng bộ nhớ nằm trong ngưỡng an toàn.
   - Bổ sung backend **Single-Flight Coalescing** cho việc fetch manifest và info:
     ```typescript
     const inFlightMasterRequests = new Map<string, Promise<string>>();
     ```
     Nếu 10 request cùng hỏi master playlist của một video ID chưa có trong cache, chỉ 1 request gọi upstream YouTubei.js, 9 request còn lại chờ cùng Promise.

---

### 5.2. Subsystem 2: 7-Stage Playback Telemetry Pipeline

#### Chuỗi 7 Mốc Thời Gian (Timeline):
1. **T1 (User Click)**: Ghi nhận ngay khi click card hoặc chọn video: `performance.mark('puretube:click')`. Tạo `playbackAttemptId = 'pa_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7)`.
2. **T2 (HLS Master Requested)**: Gửi request `/api/stream/master.m3u8?v=ID` kèm header `X-Playback-Attempt: <id>`. Đánh dấu `performance.mark('puretube:master-req')`.
3. **T3 (VisionOS Basic Info Completed)**: Backend xử lý YouTubei.js trích xuất `hlsManifestUrl`.
4. **T4 (Master Playlist Delivered)**: Backend hoàn tất rewrite master playlist, trả về kèm `Server-Timing`:
   `Server-Timing: info;dur=120;desc="VisionOS Info", master;dur=25;desc="Master Rewrite"`.
   Frontend nhận response: `performance.mark('puretube:master-res')`.
5. **T5 (Selected Sub-playlist Delivered)**: Hls.js request sub-playlist (level 1080p/720p). Backend trả về với `Server-Timing: sub;dur=15;desc="Sub Rewrite"`. Frontend đánh dấu `performance.mark('puretube:sub-res')`.
6. **T6 (First Segment First Byte)**: Hls.js tải segment đầu tiên (`/api/stream/segment?url=...`). Backend trả về với `Server-Timing: seg;dur=30;desc="Segment Stream"`. Frontend hook vào `fragLoaded` hoặc response stream: `performance.mark('puretube:first-segment')`.
7. **T7 (First Frame Presented)**: Sử dụng Web API hiện đại `video.requestVideoFrameCallback()` (với fallback `loadeddata` cho trình duyệt không hỗ trợ):
   ```typescript
   if ('requestVideoFrameCallback' in video) {
     video.requestVideoFrameCallback((now, metadata) => {
       performance.mark('puretube:first-frame-presented');
       recordPlaybackTrace(attemptId);
     });
   }
   ```

#### Định dạng Trace Report Console & In-Memory:
Mỗi phiên phát video sẽ xuất ra cấu trúc dữ liệu chuẩn:
```typescript
interface PlaybackTraceReport {
  attemptId: string;
  videoId: string;
  isPreloaded: boolean;
  totalTtffMs: number; // T1 -> T7
  clientClickToMasterReqMs: number; // T1 -> T2
  masterNetworkMs: number; // T2 -> T4
  backendInfoMs: number; // trích từ Server-Timing
  backendMasterMs: number; // trích từ Server-Timing
  subPlaylistMs: number; // T4 -> T5
  firstSegmentMs: number; // T5 -> T6
  segmentToFirstFrameMs: number; // T6 -> T7
}
```

---

### 5.3. Subsystem 3: Automated A/B Benchmark Suite (5 Thí nghiệm A-E)

File triển khai: `puretube_web/benchmark/playback_ab.runner.ts`.  
Chạy trực tiếp bằng: `bun puretube_web/benchmark/playback_ab.runner.ts` (hoặc `bun test`).  
**Môi trường thực thi (Execution Environment)**:
Runner chạy hoàn toàn trong môi trường Bun (không phụ thuộc vào browser driver bên ngoài hay Playwright):
- Các bài đo mạng (Thí nghiệm A, B network bytes) sử dụng Bun native HTTP client gửi request tới local Express server.
- Các bài đo player lifecycle và A/B bitrate (Thí nghiệm C, D, E) tận dụng Hls.js và synthetic video DOM context tương tự như `hls_lifecycle.bench.test.ts`.

#### Danh sách 5 Video Tiêu Chuẩn để Benchmark:
1. `9oxkJ__B-tk` (4K 60fps Music Video, có nhiều audio tracks)
2. `jNQXAC9IVRw` (Classic short video)
3. `dQw4w9WgXcQ` (Pop standard HD)
4. `kJQP7kiw5Fk` (Despacito - high-traffic CDN)
5. `L_LUpnjgPso` (Live / long-form stream format)

#### Chi tiết 5 Thí nghiệm:
- **Thí nghiệm A — Cold vs Warm Master**:
  - So sánh: Lần đầu tải master manifest (Cold) vs các lần tiếp theo (Warm Cache trong RAM).
  - Metric: TTFB P50, P90, P95 và chênh lệch tốc độ (speedup factor).
- **Thí nghiệm B — Hover Preload Impact**:
  - So sánh: Phát video khi ĐÃ hover 500ms (pre-warm master + sub + segment 0) vs KHÔNG hover (phát lạnh).
  - Metric: TTFF thực tế, tổng lượng byte tải xuống và lượng byte trùng lặp nếu người dùng không click.
- **Thí nghiệm C — HLS Lifecycle (Destroy/Recreate vs Reuse)**:
  - So sánh: Chuyển 50 lần liên tục giữa video tiếng Việt và video tiếng Anh.
  - Chế độ A: `hls.destroy()` -> `new Hls()`.
  - Chế độ B: `hls.stopLoad()` -> `hls.detachMedia()` -> `hls.loadSource()`.
  - Metric: CPU time mỗi lần switch, số lượng `hls.audioTracks` tồn đọng, số lượng event listeners gắn trên `hls`.
- **Thí nghiệm D — Startup Quality Ladder**:
  - So sánh 3 cấu hình Hls.js:
    1. `Crisp HD (720p/1080p)` (cấu hình hiện tại)
    2. `Auto Bandwidth EWMA` (mặc định của Hls.js)
    3. `Lowest-first (240p/360p)` rồi nhảy lên HD
  - Metric: TTFF, độ phân giải của khung hình đầu tiên, tỷ lệ rebuffer/stall trong 5 giây đầu.
- **Thí nghiệm E — Visual Overlay Overhead**:
  - So sánh: Đo mốc khung hình vật lý xuất hiện (`requestVideoFrameCallback`) so với mốc DOM overlay (video splash thumbnail/skeleton) bị ẩn đi.
  - Metric: Delta latency (ms) giữa "First-Frame Physically Rendered" và "Visible to User".

---

### 5.4. Subsystem 4: Runtime Feature Flags & Player Config
Tạo module quản lý cấu hình nhẹ `src/services/playerConfig.ts` lưu trong LocalStorage với fallback mặc định:
```typescript
export interface PlayerExperimentConfig {
  hoverPreloadEnabled: boolean; // default: true
  reuseHlsInstance: boolean; // default: false (an toàn tuyệt đối)
  startupLadder: 'hd-first' | 'auto' | 'low-first'; // default: 'hd-first'
  overlayOptimization: boolean; // default: true (ẩn splash ngay khi có frame đầu)
}
```
Giúp developer và QA có thể bật/tắt từng thí nghiệm trên môi trường chạy thực tế chỉ bằng một cờ hoặc câu lệnh console mà không phải rebuild code.

---

## 6. What's Left to the Builder

Các chi tiết kỹ thuật cụ thể giao cho kỹ sư cài đặt tự quyết định:
1. **Exotic URL Matching**: Tinh chỉnh các pattern regex nhận diện segment đầu của YouTube CDN nếu gặp các định dạng mới (`sq/`, `range/`, v.v.).
2. **Benchmark Output Formatting**: Quyết định định dạng hiển thị kết quả (bảng ANSI Terminal màu sắc hay file `benchmark_report.json` và `benchmark_report.md`).
3. **Trace Buffer Cap**: Giới hạn số lượng trace reports lưu trong RAM client (khuyến nghị giữ 50 phiên gần nhất trong `window.__PLAYBACK_TRACES__`).

---

## 7. Plan of Action (Tiến Trình Thực Hiện Sau Khi Duyệt)

Khi tài liệu thiết kế này được duyệt, tiến trình thực hiện sẽ được chuyển sang skill `writing-plans` theo 4 giai đoạn cụ thể:
1. **Giai đoạn 1**: Hoàn thiện Cache Hardening (TTL, byte-budget, single-flight coalescing).
2. **Giai đoạn 2**: Cài đặt Playback Tracing 7 mốc (`Server-Timing`, `requestVideoFrameCallback`, `playbackAttemptId`).
3. **Giai đoạn 3**: Xây dựng Suite Benchmark tự động cho 5 Thí nghiệm A-E và chạy thực nghiệm trên 5 video mẫu.
4. **Giai đoạn 4**: Tích hợp Runtime Feature Flags & Tinh chỉnh cấu hình Hls.js dựa trên kết quả thực tế.
