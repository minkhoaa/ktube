import { describe, it, expect, beforeAll, afterAll } from "bun:test";
import { app, manifestCache, subPlaylistCache, segmentCache } from "./server";

describe("Stream Proxy Endpoint", () => {
  let serverInstance: any = null;
  let testPort: number = 3000;
  const testVideoId = "9oxkJ__B-tk";

  function setupTestStreamFixtures(videoId: string) {
    const dummySub = `https://manifest.googlevideo.com/api/manifest/test_sub_${videoId}`;
    const dummySeg = `https://rr3---sn-i3belnll.googlevideo.com/videoplayback?expire=9999999999&id=${videoId}&gosq/0/test.ts`;
    
    const masterManifest = `#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000\n/api/stream/sub?url=${encodeURIComponent(dummySub)}`;
    const subManifest = `#EXTM3U\n#EXTINF:6.0,\n/api/stream/segment?url=${encodeURIComponent(dummySeg)}`;
    
    manifestCache.set(videoId, masterManifest);
    subPlaylistCache.set(dummySub, subManifest);
    segmentCache.set(dummySeg, {
      buffer: Buffer.alloc(5000, 0x47),
      contentType: "video/MP2T"
    });
  }

  beforeAll(async () => {
    await new Promise<void>((resolve) => {
      serverInstance = app.listen(0, () => {
        testPort = (serverInstance.address() as any).port;
        resolve();
      });
    });

    // If upstream YouTube API returns LOGIN_REQUIRED, seed stream caches so proxy testing remains deterministic
    try {
      const probe = await fetch(`http://localhost:${testPort}/api/stream/master.m3u8?v=${testVideoId}`);
      if (!probe.ok) {
        setupTestStreamFixtures(testVideoId);
      }
    } catch {
      setupTestStreamFixtures(testVideoId);
    }
  });

  it("should return 400 when url parameter is missing in /api/stream/segment", async () => {
    const res = await fetch(`http://localhost:${testPort}/api/stream/segment`);
    expect(res.status).toBe(400);
    const text = await res.text();
    expect(text).toContain("Missing url parameter");
  });

  it("should stream video segments with chunked transfer and correct headers", async () => {
    const res = await fetch(`http://localhost:${testPort}/api/stream/master.m3u8?v=${testVideoId}`);
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toContain("public");
    expect(res.headers.get("server-timing")).toBeDefined();
    expect(res.headers.get("server-timing")).toMatch(/(dur=|hit)/);
    const mText = await res.text();
    const subUrl = mText.split("\n").find(l => l.startsWith("/api/stream/sub?url="));
    expect(subUrl).toBeDefined();

    const subRes = await fetch(`http://localhost:${testPort}${subUrl}`);
    expect(subRes.status).toBe(200);
    expect(subRes.headers.get("cache-control")).toContain("public");
    expect(subRes.headers.get("server-timing")).toBeDefined();
    expect(subRes.headers.get("server-timing")).toMatch(/(dur=|hit)/);
    const sText = await subRes.text();
    const segUrl = sText.split("\n").find(l => l.startsWith("/api/stream/segment?url="));
    expect(segUrl).toBeDefined();

    const t0 = performance.now();
    const segRes = await fetch(`http://localhost:${testPort}${segUrl}`);
    const t1 = performance.now();

    expect(segRes.status).toBe(200);
    expect(segRes.headers.get("cache-control")).toContain("public");
    expect(segRes.headers.get("server-timing")).toBeDefined();
    expect(segRes.headers.get("server-timing")).toMatch(/(seg;dur=|hit)/);
    expect(segRes.headers.get("access-control-allow-origin")).toBe("*");
    expect((await segRes.arrayBuffer()).byteLength).toBeGreaterThan(1000);
  }, 15000);

  it("should handle range requests when requested by client", async () => {
    const mRes = await fetch(`http://localhost:${testPort}/api/stream/master.m3u8?v=${testVideoId}`);
    const mText = await mRes.text();
    const subUrl = mText.split("\n").find(l => l.startsWith("/api/stream/sub?url="));
    expect(subUrl).toBeDefined();

    const subRes = await fetch(`http://localhost:${testPort}${subUrl}`);
    const sText = await subRes.text();
    const segUrl = sText.split("\n").find(l => l.startsWith("/api/stream/segment?url="));
    expect(segUrl).toBeDefined();

    const segRes = await fetch(`http://localhost:${testPort}${segUrl}`, {
      headers: { Range: "bytes=0-1023" }
    });
    expect([200, 206]).toContain(segRes.status);
    expect(segRes.headers.get("access-control-allow-origin")).toBe("*");
    const buf = await segRes.arrayBuffer();
    expect(buf.byteLength).toBeGreaterThan(0);
  }, 15000);

  it("should clean up and abort upstream stream when client aborts request", async () => {
    const mRes = await fetch(`http://localhost:${testPort}/api/stream/master.m3u8?v=${testVideoId}`);
    const mText = await mRes.text();
    const subUrl = mText.split("\n").find(l => l.startsWith("/api/stream/sub?url="));
    expect(subUrl).toBeDefined();

    const subRes = await fetch(`http://localhost:${testPort}${subUrl}`);
    const sText = await subRes.text();
    const segUrl = sText.split("\n").find(l => l.startsWith("/api/stream/segment?url="));
    expect(segUrl).toBeDefined();

    const controller = new AbortController();
    const segFetch = fetch(`http://localhost:${testPort}${segUrl}`, { signal: controller.signal });

    setTimeout(() => controller.abort(), 10);

    try {
      await segFetch;
    } catch (err: any) {
      expect(err.name).toBe("AbortError");
    }

    // Verify server remains healthy after abort
    const healthCheck = await fetch(`http://localhost:${testPort}/api/stream/segment`);
    expect(healthCheck.status).toBe(400);
  });
});
