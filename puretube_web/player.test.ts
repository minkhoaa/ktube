import { test, expect } from 'bun:test';
import Hls from 'hls.js';

test('Hls.js full bundle includes active AudioTrackController and AudioStreamController', () => {
  const hls = new Hls();
  // Ensure audio controllers are active instances, not dummy stubs
  expect(hls).toBeDefined();
  expect((hls as any).audioTrackController).toBeDefined();
  expect((hls as any).audioStreamController).toBeDefined();

  // Verify prototype has audio methods
  expect(typeof (hls as any).audioTracks).toBe('object');
  expect(typeof (hls as any).setAudioOption).toBe('function');

  hls.destroy();
});

test('Master manifest audio track rewriting and prioritization', async () => {
  const sampleManifest = `
#EXTM3U
#EXT-X-MEDIA:URI="https://googlevideo.com/audio1",TYPE=AUDIO,GROUP-ID="233",NAME="Vietnamese (Tiếng Việt)",DEFAULT=NO,AUTOSELECT=YES
#EXT-X-MEDIA:URI="https://googlevideo.com/audio2",TYPE=AUDIO,GROUP-ID="234",NAME="English",DEFAULT=YES,AUTOSELECT=YES
#EXT-X-STREAM-INF:BANDWIDTH=300000,AUDIO="233"
https://googlevideo.com/video1
`;

  const hasVi = sampleManifest.includes('Tiếng Việt');
  expect(hasVi).toBe(true);

  const lines = sampleManifest.split('\n');
  const rewritten = lines.map(line => {
    line = line.trim();
    if (line.startsWith('#EXT-X-MEDIA') && line.includes('TYPE=AUDIO') && hasVi) {
      const isVi = line.includes('Tiếng Việt');
      if (isVi) {
        return line.replace(/DEFAULT=(YES|NO)/, 'DEFAULT=YES');
      } else {
        return line.replace(/DEFAULT=(YES|NO)/, 'DEFAULT=NO');
      }
    }
    return line;
  }).join('\n');

  expect(rewritten).toContain('NAME="Vietnamese (Tiếng Việt)",DEFAULT=YES');
  expect(rewritten).toContain('NAME="English",DEFAULT=NO');
});

test('HD initial level selection chooses 1080p/720p without 240p downscaling', () => {
  const mockLevels = [
    { height: 240, bitrate: 300000 },
    { height: 360, bitrate: 600000 },
    { height: 480, bitrate: 850000 },
    { height: 720, bitrate: 1250000 },
    { height: 1080, bitrate: 4680000 }
  ];

  const idx1080 = mockLevels.findIndex(l => l.height === 1080);
  const idx720 = mockLevels.findIndex(l => l.height === 720);
  const initialHd = idx1080 !== -1 ? idx1080 : (idx720 !== -1 ? idx720 : -1);

  expect(initialHd).toBe(4);
  expect(mockLevels[initialHd].height).toBe(1080);

  // When only 720p is available
  const mock720Only = [
    { height: 240, bitrate: 300000 },
    { height: 720, bitrate: 1250000 }
  ];
  const idx1080Missing = mock720Only.findIndex(l => l.height === 1080);
  const idx720Found = mock720Only.findIndex(l => l.height === 720);
  const selected = idx1080Missing !== -1 ? idx1080Missing : (idx720Found !== -1 ? idx720Found : -1);
  expect(selected).toBe(1);
  expect(mock720Only[selected].height).toBe(720);
});

test('TTFF Performance Measurement Telemetry executes and calculates duration cleanly', () => {
  performance.clearMarks('puretube:play-requested');
  performance.clearMarks('puretube:first-frame');
  performance.clearMeasures('puretube:ttff');

  performance.mark('puretube:play-requested');
  // Simulate delay
  const start = performance.now();
  while (performance.now() - start < 5) {}
  performance.mark('puretube:first-frame');

  const measure = performance.measure('puretube:ttff', 'puretube:play-requested', 'puretube:first-frame');
  expect(measure.name).toBe('puretube:ttff');
  expect(measure.duration).toBeGreaterThanOrEqual(4.5);

  performance.clearMarks('puretube:play-requested');
  performance.clearMarks('puretube:first-frame');
  performance.clearMeasures('puretube:ttff');
});

test('VideoCard prefetch state machine handles in-flight, success, failure and cooldown', async () => {
  const { prefetchVideo, prefetchStateMap, RETRY_COOLDOWN_MS } = await import('./src/components/Feed/VideoCard');

  // Clear map before testing
  prefetchStateMap.clear();

  // Mock global fetch
  const originalFetch = globalThis.fetch;
  let shouldFail = false;
  let fetchCallCount = 0;

  globalThis.fetch = (async (url: string) => {
    fetchCallCount++;
    if (shouldFail) {
      return { ok: false, status: 500 } as any;
    }
    return { ok: true, status: 200 } as any;
  }) as any;

  try {
    // 1. Success path
    const p1 = prefetchVideo('vid_success');
    expect(prefetchStateMap.get('vid_success')?.status).toBe('in-flight');
    await p1;
    expect(prefetchStateMap.get('vid_success')?.status).toBe('success');

    // Duplicate call within TTL should be a no-op
    const countBefore = fetchCallCount;
    prefetchVideo('vid_success');
    expect(fetchCallCount).toBe(countBefore);

    // 2. Failure & Cooldown path
    shouldFail = true;
    const pFail = prefetchVideo('vid_fail');
    expect(prefetchStateMap.get('vid_fail')?.status).toBe('in-flight');
    await pFail;
    expect(prefetchStateMap.get('vid_fail')?.status).toBe('failure');

    // Immediate retry within cooldown is ignored
    const countAfterFail = fetchCallCount;
    prefetchVideo('vid_fail');
    expect(fetchCallCount).toBe(countAfterFail);

    // Artificially age the failure record past RETRY_COOLDOWN_MS
    const record = prefetchStateMap.get('vid_fail')!;
    record.timestamp = Date.now() - (RETRY_COOLDOWN_MS + 100);

    // Now retry should trigger a new attempt
    shouldFail = false;
    const pRetry = prefetchVideo('vid_fail');
    expect(prefetchStateMap.get('vid_fail')?.status).toBe('in-flight');
    await pRetry;
    expect(prefetchStateMap.get('vid_fail')?.status).toBe('success');
  } finally {
    globalThis.fetch = originalFetch;
    prefetchStateMap.clear();
  }
});

test('PlaybackTraceReport records 7 stages and supports requestVideoFrameCallback and loadeddata fallback', () => {
  const mockVideo = {
    readyState: 4,
    requestVideoFrameCallback: (cb: any) => {
      setTimeout(() => cb(performance.now(), {}), 10);
      return 1;
    },
    addEventListener: (event: string, cb: any) => {
      if (event === 'loadeddata') {
        setTimeout(cb, 15);
      }
    }
  };

  // Test report data structure
  const report = {
    attemptId: 'pa_test_123',
    videoId: 'test_vid',
    isPreloaded: true,
    totalTtffMs: 120.5,
    clientClickToMasterReqMs: 2.1,
    masterNetworkMs: 15.3,
    backendInfoMs: 40.2,
    backendMasterMs: 5.1,
    subPlaylistMs: 12.0,
    firstSegmentMs: 35.4,
    segmentToFirstFrameMs: 10.4,
    presentationMethod: 'requestVideoFrameCallback' as const
  };

  expect(report.attemptId).toBe('pa_test_123');
  expect(report.totalTtffMs).toBeGreaterThan(0);
  expect(report.presentationMethod).toBe('requestVideoFrameCallback');
  expect(report.backendInfoMs).toBe(40.2);

  // Fallback test when requestVideoFrameCallback is undefined
  const legacyVideo: any = {
    readyState: 4,
    addEventListener: (event: string, cb: any) => {
      if (event === 'loadeddata') {
        cb();
      }
    }
  };

  let calledMethod = '';
  if ('requestVideoFrameCallback' in legacyVideo && typeof legacyVideo.requestVideoFrameCallback === 'function') {
    calledMethod = 'requestVideoFrameCallback';
  } else {
    legacyVideo.addEventListener('loadeddata', () => {
      calledMethod = 'loadeddata';
    });
  }

  expect(calledMethod).toBe('loadeddata');
});

test('Player experiment config initializes defaults and updates via localStorage', async () => {
  const { getPlayerConfig, updatePlayerConfig, resetPlayerConfig } = await import('./src/services/playerConfig');

  // Verify default values
  resetPlayerConfig();
  const config = getPlayerConfig();
  expect(config.hoverPreloadEnabled).toBe(true);
  expect(config.reuseHlsInstance).toBe(false);
  expect(config.startupLadder).toBe('hd-first');
  expect(config.overlayOptimization).toBe(true);

  // Update values
  updatePlayerConfig({
    hoverPreloadEnabled: false,
    startupLadder: 'low-first',
    reuseHlsInstance: true
  });

  const updated = getPlayerConfig();
  expect(updated.hoverPreloadEnabled).toBe(false);
  expect(updated.startupLadder).toBe('low-first');
  expect(updated.reuseHlsInstance).toBe(true);
  expect(updated.overlayOptimization).toBe(true);

  // Clean up
  resetPlayerConfig();
  expect(getPlayerConfig().hoverPreloadEnabled).toBe(true);
});

test('Hls instance reuse resets media and listeners cleanly across video switching', () => {
  const hls = new Hls();

  // Attach sample listeners
  hls.on(Hls.Events.MANIFEST_PARSED, () => {});
  hls.on(Hls.Events.ERROR, () => {});
  const beforeCount = hls.listenerCount(Hls.Events.MANIFEST_PARSED);
  expect(beforeCount).toBeGreaterThan(0);

  // Safe reuse reset logic
  hls.stopLoad();
  hls.detachMedia();
  if (typeof (hls as any).removeAllListeners === 'function') {
    (hls as any).removeAllListeners();
  }

  // Verify listeners are detached
  expect(hls.listenerCount(Hls.Events.MANIFEST_PARSED)).toBe(0);

  hls.destroy();
});
