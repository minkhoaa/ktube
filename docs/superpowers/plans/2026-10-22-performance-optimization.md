# Pure Tuber Web High-Performance Streaming Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reduce video startup and playback initiation latency on Pure Tuber Web from ~3s down to near-instant (<300–500ms time-to-first-frame), achieving YouTube-like responsiveness.

**Architecture:** Implement a 4-tier optimization pipeline: (1) In-memory LRU caching with TTL for InnerTube player metadata and rewritten HLS manifests to eliminate duplicate network calls; (2) Zero-buffering Node/Bun stream piping (`Readable.fromWeb(body).pipe(res)`) on the segment proxy for immediate time-to-first-byte; (3) Hls.js fast-start level tuning to load small initial chunks before scaling to 1080p/4K; (4) Hover-triggered speculative pre-warming on thumbnail cards to prefetch metadata before user clicks.

**Tech Stack:** Bun, TypeScript, Express, YouTube.js (InnerTube), Hls.js v1.7+, Web Streams API.

**Spec:** Pure Tuber Web Performance Enhancement Specification (defined during brainstorming).

## Global Constraints
- Do not break Vietnamese multi-audio dubbing auto-selection (`DEFAULT=YES` in rewritten manifest).
- Ensure CORS headers (`Access-Control-Allow-Origin: *`) and Range headers (`Content-Range`, `206 Partial Content`) are preserved during stream piping.
- Cache memory footprint must be bounded (LRU cache with max items and TTL) to prevent memory leaks on server.
- Hover preloading must be debounced (>= 150ms) to avoid flooding the server with requests on fast cursor passes.

## Review Focus
- High concurrency segment proxying with aborted client connections (client seeks or closes tab while streaming chunk).
- Cache invalidation when YouTube manifest expiry timestamp is reached (`expire=...`).
- Fast start level smoothly upgrading to HD without audio/video de-sync or visual stutter.
- Mobile touch devices where hover events are absent (use `touchstart` / viewport intersection pre-warming).
- Network error recovery when an upstream Google CDN node throttles or drops a chunk.

---

### Task 1: In-Memory LRU Cache for Video Info & HLS Manifests

**Files:**
- Create: `puretube_web/cache.ts`
- Modify: `puretube_web/server.ts`
- Test: `puretube_web/cache.test.ts`

**Interfaces:**
- Produces: `class MemoryCache<T>` with `get(key: string): T | undefined`, `set(key: string, value: T, ttlMs?: number): void`, `has(key: string): boolean`.
- Consumes: Used in `server.ts` to cache `/api/info` results (TTL: 1 hour) and `/api/stream/master.m3u8` rewritten manifests (TTL: 30 minutes).

- [ ] **Step 1: Write the failing test for MemoryCache**

```typescript
// puretube_web/cache.test.ts
import { describe, it, expect } from "bun:test";
import { MemoryCache } from "./cache";

describe("MemoryCache", () => {
  it("should store and retrieve values within TTL", () => {
    const cache = new MemoryCache<string>({ maxItems: 10, defaultTtlMs: 1000 });
    cache.set("foo", "bar");
    expect(cache.get("foo")).toBe("bar");
    expect(cache.has("foo")).toBe(true);
  });

  it("should expire items after TTL", async () => {
    const cache = new MemoryCache<string>({ maxItems: 10, defaultTtlMs: 50 });
    cache.set("expireKey", "value", 50);
    expect(cache.get("expireKey")).toBe("value");
    await new Promise((r) => setTimeout(r, 60));
    expect(cache.get("expireKey")).toBeUndefined();
    expect(cache.has("expireKey")).toBe(false);
  });

  it("should evict least recently used items when capacity exceeded", () => {
    const cache = new MemoryCache<number>({ maxItems: 2, defaultTtlMs: 10000 });
    cache.set("a", 1);
    cache.set("b", 2);
    cache.get("a"); // a is recently used
    cache.set("c", 3); // b should be evicted
    expect(cache.get("a")).toBe(1);
    expect(cache.get("c")).toBe(3);
    expect(cache.get("b")).toBeUndefined();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd puretube_web && bun test cache.test.ts`
Expected: FAIL with "Cannot find module './cache'"

- [ ] **Step 3: Implement `MemoryCache` in `puretube_web/cache.ts`**

Implement an LRU cache using a native JavaScript `Map` (which maintains insertion and access order) with per-entry timestamp tracking.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd puretube_web && bun test cache.test.ts`
Expected: PASS

- [ ] **Step 5: Integrate `MemoryCache` into `server.ts`**

Integrate into `server.ts`:
- Cache `infoCache` for `api/info` responses (keyed by clean video ID).
- Cache `manifestCache` for rewritten `master.m3u8` string responses (keyed by clean video ID).
- On cache hit, return immediately without calling `yt.getBasicInfo()`.

- [ ] **Step 6: Verify caching via HTTP benchmark**

Run: `curl -s -o /dev/null -w "%{time_total}\n" http://localhost:3000/api/info?v=0e3GPea1Tyg`
First call: ~500ms. Second call: < 5ms.

---

### Task 2: Zero-Buffering Stream Piping for Segment Proxy

**Files:**
- Modify: `puretube_web/server.ts`
- Test: `puretube_web/stream.test.ts`

**Interfaces:**
- Consumes: `Readable.fromWeb(upstreamRes.body as any).pipe(res)` or Bun stream forwarder.
- Produces: Endpoint `/api/stream/segment` that immediately streams chunks to the client with `200` or `206 Partial Content`.

- [ ] **Step 1: Write test for streaming proxy**

```typescript
// puretube_web/stream.test.ts
import { describe, it, expect } from "bun:test";

describe("Stream Proxy Endpoint", () => {
  it("should stream video segments with chunked transfer and correct headers", async () => {
    const res = await fetch("http://localhost:3000/api/stream/master.m3u8?v=0e3GPea1Tyg");
    expect(res.status).toBe(200);
    const mText = await res.text();
    const subUrl = mText.split("\n").find(l => l.startsWith("/api/stream/sub?url="));
    expect(subUrl).toBeDefined();

    const subRes = await fetch("http://localhost:3000" + subUrl);
    expect(subRes.status).toBe(200);
    const sText = await subRes.text();
    const segUrl = sText.split("\n").find(l => l.startsWith("/api/stream/segment?url="));
    expect(segUrl).toBeDefined();

    const t0 = performance.now();
    const segRes = await fetch("http://localhost:3000" + segUrl);
    const t1 = performance.now();

    expect(segRes.status).toBe(200);
    expect(segRes.headers.get("access-control-allow-origin")).toBe("*");
    expect((await segRes.arrayBuffer()).byteLength).toBeGreaterThan(1000);
  });
});
```

- [ ] **Step 2: Update `/api/stream/segment` in `server.ts` to use stream piping**

Replace `Buffer.from(await upstreamRes.arrayBuffer())` with direct streaming:
```typescript
if (upstreamRes.body) {
  const nodeStream = Readable.fromWeb(upstreamRes.body as any);
  nodeStream.on('error', (err) => {
    if (!res.headersSent) res.status(500).end();
  });
  req.on('close', () => {
    nodeStream.destroy();
  });
  nodeStream.pipe(res);
} else {
  res.end();
}
```

- [ ] **Step 3: Run test to verify it passes**

Run: `cd puretube_web && bun test stream.test.ts`
Expected: PASS

---

### Task 3: Fast-Start Configuration & Buffer Optimization in Hls.js

**Files:**
- Modify: `puretube_web/public/app.js`

**Interfaces:**
- Consumes: Hls.js constructor options (`startLevel`, `capLevelToPlayerSize`, `maxBufferLength`, `startFragPrefetch`).
- Produces: Instant video start with immediate first chunk playback and smooth step-up to HD/4K.

- [ ] **Step 1: Configure Hls.js low-latency / fast-start options**

In `puretube_web/public/app.js`:
```javascript
hlsInstance = new Hls({
  enableWorker: true,
  lowLatencyMode: false,
  startLevel: 0, // Loads the lowest resolution chunk first (< 50KB) for instant start
  startFragPrefetch: true, // Prefetches the next fragment ahead of time
  capLevelToPlayerSize: true, // Optimizes bandwidth according to display resolution
  maxBufferLength: 60,
  maxMaxBufferLength: 120,
  backBufferLength: 60,
  audioPreference: { lang: 'vi' }
});
```

- [ ] **Step 2: Add smooth level step-up on initial play**

Once the initial chunk plays, allow ABR (Adaptive Bitrate) to ramp up to the optimal level:
```javascript
videoElement.addEventListener('playing', () => {
  if (hlsInstance && hlsInstance.autoLevelEnabled === false) {
    hlsInstance.currentLevel = -1; // Re-enable auto ABR
  }
}, { once: true });
```

---

### Task 4: Hover-Triggered Speculative Preloading on Frontend

**Files:**
- Modify: `puretube_web/public/app.js`

**Interfaces:**
- Consumes: Mouseover and touchstart events on `.video-card` elements.
- Produces: Background pre-fetching of `/api/info?v=...` and `/api/stream/master.m3u8?v=...` into browser cache and server RAM cache.

- [ ] **Step 1: Implement `prefetchVideo(videoId)` in `app.js`**

Add prefetch logic with a 150ms debounce so rapid mouse sweeps do not trigger unnecessary requests:
```javascript
const prefetchedIds = new Set();
let hoverTimeout = null;

function prefetchVideo(videoId) {
  const cleanId = cleanVideoId(videoId);
  if (!cleanId || prefetchedIds.has(cleanId)) return;
  prefetchedIds.add(cleanId);

  // Pre-warm server cache for info & master manifest
  fetch(`/api/info?v=${encodeURIComponent(cleanId)}`, { priority: 'low' }).catch(() => {});
  fetch(`/api/stream/master.m3u8?v=${encodeURIComponent(cleanId)}`, { priority: 'low' }).catch(() => {});
}
```

- [ ] **Step 2: Attach hover listeners to video cards and quick suggestion chips**

In `renderVideoGrid` and chips:
```javascript
card.addEventListener('mouseenter', () => {
  hoverTimeout = setTimeout(() => prefetchVideo(v.id), 150);
});
card.addEventListener('mouseleave', () => {
  clearTimeout(hoverTimeout);
});
card.addEventListener('touchstart', () => prefetchVideo(v.id), { passive: true });
```

---

### Task 5: End-to-End Latency Verification & Benchmarking

- [ ] **Step 1: Restart server with watch mode**
- [ ] **Step 2: Benchmark cold vs cached manifest requests**
- [ ] **Step 3: Benchmark stream pipe chunk time-to-first-byte**
- [ ] **Step 4: Verify full playback in browser (Instant video start on click)**
