import { describe, it, expect, beforeAll, afterAll } from 'bun:test';
import { app, manifestCache, subPlaylistCache, segmentCache } from './server';

describe('P0 Benchmark: Backend Stream Caching & Latency Breakdown', () => {
  let serverInstance: any = null;
  const PORT = 3005;
  const testVideoId = '9oxkJ__B-tk';

  beforeAll(async () => {
    serverInstance = app.listen(PORT);
    await new Promise((resolve) => setTimeout(resolve, 300));
  });

  afterAll(async () => {
    if (serverInstance) {
      if (typeof serverInstance.closeAllConnections === 'function') {
        serverInstance.closeAllConnections();
      }
      await new Promise<void>((resolve) => serverInstance.close(() => resolve()));
    }
  });

  it('measures latency breakdown: Cold vs Warm cache for Master, Sub-playlist, and Segment 0', async () => {
    // Clear caches for this video to ensure truly COLD state
    manifestCache.delete(testVideoId);

    // ----------------------------------------------------
    // PHASE 1: COLD REQUESTS (First fetch, no preload)
    // ----------------------------------------------------
    const t0MasterCold = performance.now();
    const masterResCold = await fetch(`http://localhost:${PORT}/api/stream/master.m3u8?v=${testVideoId}`);
    const tMasterCold = performance.now() - t0MasterCold;
    expect(masterResCold.status).toBe(200);

    const masterText = await masterResCold.text();
    const subUrl = masterText.split('\n').find((l) => l.startsWith('/api/stream/sub?url='));
    expect(subUrl).toBeDefined();

    const t0SubCold = performance.now();
    const subResCold = await fetch(`http://localhost:${PORT}${subUrl}`);
    const tSubCold = performance.now() - t0SubCold;
    expect(subResCold.status).toBe(200);

    const subText = await subResCold.text();
    const segUrl = subText.split('\n').find((l) => l.startsWith('/api/stream/segment?url='));
    expect(segUrl).toBeDefined();

    const t0SegCold = performance.now();
    const segResCold = await fetch(`http://localhost:${PORT}${segUrl}`);
    const tSegCold = performance.now() - t0SegCold;
    expect(segResCold.status).toBe(200);
    const segBytes = await segResCold.arrayBuffer();

    // ----------------------------------------------------
    // PHASE 2: WARM REQUESTS (Simulating Hover Preload / RAM Cache hit)
    // ----------------------------------------------------
    const t0MasterWarm = performance.now();
    const masterResWarm = await fetch(`http://localhost:${PORT}/api/stream/master.m3u8?v=${testVideoId}`);
    const tMasterWarm = performance.now() - t0MasterWarm;
    expect(masterResWarm.status).toBe(200);

    const t0SubWarm = performance.now();
    const subResWarm = await fetch(`http://localhost:${PORT}${subUrl}`);
    const tSubWarm = performance.now() - t0SubWarm;
    expect(subResWarm.status).toBe(200);

    const t0SegWarm = performance.now();
    const segResWarm = await fetch(`http://localhost:${PORT}${segUrl}`);
    const tSegWarm = performance.now() - t0SegWarm;
    expect(segResWarm.status).toBe(200);

    const totalCold = tMasterCold + tSubCold + tSegCold;
    const totalWarm = tMasterWarm + tSubWarm + tSegWarm;
    const totalSaved = totalCold - totalWarm;

    console.log('\n================================================================');
    console.log('📊 P0 BENCHMARK: Latency Breakdown (Cold vs Pre-warmed Stream)');
    console.log('================================================================');
    console.log(`1. Master Manifest : Cold: ${tMasterCold.toFixed(1)}ms | Warm: ${tMasterWarm.toFixed(1)}ms | Speedup: ${(tMasterCold / tMasterWarm).toFixed(1)}x`);
    console.log(`2. Sub-Playlist    : Cold: ${tSubCold.toFixed(1)}ms | Warm: ${tSubWarm.toFixed(1)}ms | Speedup: ${(tSubCold / tSubWarm).toFixed(1)}x`);
    console.log(`3. Segment 0       : Cold: ${tSegCold.toFixed(1)}ms | Warm: ${tSegWarm.toFixed(1)}ms | Speedup: ${(tSegCold / tSegWarm).toFixed(1)}x`);
    console.log('----------------------------------------------------------------');
    console.log(`⏱️ Total Pipeline   : Cold: ${totalCold.toFixed(1)}ms -> Warm: ${totalWarm.toFixed(1)}ms`);
    console.log(`🚀 Time Saved by Pre-warming: ${totalSaved.toFixed(1)}ms (${((totalSaved / totalCold) * 100).toFixed(1)}% latency reduction)`);
    console.log('================================================================\n');

    expect(totalWarm).toBeLessThan(totalCold);
  });

  it('audits HTTP Cache-Control headers on stream endpoints', async () => {
    const masterRes = await fetch(`http://localhost:${PORT}/api/stream/master.m3u8?v=${testVideoId}`);
    const masterCc = masterRes.headers.get('cache-control');

    const mText = await masterRes.text();
    const subUrl = mText.split('\n').find((l) => l.startsWith('/api/stream/sub?url='));
    const subRes = await fetch(`http://localhost:${PORT}${subUrl}`);
    const subCc = subRes.headers.get('cache-control');

    const sText = await subRes.text();
    const segUrl = sText.split('\n').find((l) => l.startsWith('/api/stream/segment?url='));
    const segRes = await fetch(`http://localhost:${PORT}${segUrl}`);
    const segCc = segRes.headers.get('cache-control');

    console.log('\n======================================================');
    console.log('🔍 P0 AUDIT: Current HTTP Cache-Control Headers');
    console.log('======================================================');
    console.log(`Master Manifest Cache-Control : ${masterCc || '(none - browser cannot cache)'}`);
    console.log(`Sub-Playlist Cache-Control    : ${subCc || '(none - browser cannot cache)'}`);
    console.log(`Segment 0 Cache-Control       : ${segCc || '(none - browser cannot cache)'}`);
    console.log('======================================================\n');
  });
});
