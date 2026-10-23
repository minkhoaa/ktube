import { describe, it, expect } from 'bun:test';
import Hls from 'hls.js';

describe('P1 Benchmark: Hls.js Lifecycle & Stream Switching Overhead', () => {
  const hlsConfig = {
    capLevelToPlayerSize: false,
    testBandwidth: false,
    abrEwmaDefaultEstimate: 5000000,
    startFragPrefetch: false,
    maxBufferLength: 15,
    maxMaxBufferLength: 30,
    enableWorker: true,
    lowLatencyMode: true
  };

  it('measures CPU overhead: Mode A (destroy & new Hls) vs Mode B (instance reuse)', () => {
    const ITERATIONS = 100;

    // Mode A: Destroy and recreate every time (Current implementation in useHls.ts)
    const tStartA = performance.now();
    let currentHlsA: Hls | null = null;
    for (let i = 0; i < ITERATIONS; i++) {
      if (currentHlsA) {
        currentHlsA.destroy();
        currentHlsA = null;
      }
      currentHlsA = new Hls(hlsConfig);
      // Simulate listener attachments in useEffect
      currentHlsA.on(Hls.Events.MANIFEST_PARSED, () => {});
      currentHlsA.on(Hls.Events.AUDIO_TRACKS_UPDATED, () => {});
      currentHlsA.on(Hls.Events.ERROR, () => {});
    }
    if (currentHlsA) currentHlsA.destroy();
    const durationA = performance.now() - tStartA;
    const avgPerSwitchA = durationA / ITERATIONS;

    // Mode B: Reuse single instance with stopLoad()
    const tStartB = performance.now();
    const currentHlsB = new Hls(hlsConfig);
    // Listeners attached once
    currentHlsB.on(Hls.Events.MANIFEST_PARSED, () => {});
    currentHlsB.on(Hls.Events.AUDIO_TRACKS_UPDATED, () => {});
    currentHlsB.on(Hls.Events.ERROR, () => {});

    for (let i = 0; i < ITERATIONS; i++) {
      currentHlsB.stopLoad();
      // In reuse mode, caller must avoid re-attaching duplicate listeners
    }
    currentHlsB.destroy();
    const durationB = performance.now() - tStartB;
    const avgPerSwitchB = durationB / ITERATIONS;

    const deltaMs = avgPerSwitchA - avgPerSwitchB;

    console.log('\n======================================================');
    console.log('📊 P1 BENCHMARK RESULTS: Hls.js Lifecycle Overhead');
    console.log('======================================================');
    console.log(`Iterations: ${ITERATIONS}`);
    console.log(`Mode A (Destroy & new Hls): Total ${durationA.toFixed(2)}ms | Avg ${avgPerSwitchA.toFixed(3)}ms per switch`);
    console.log(`Mode B (Reuse instance)   : Total ${durationB.toFixed(2)}ms | Avg ${avgPerSwitchB.toFixed(3)}ms per switch`);
    console.log(`⚡ Overhead of Destroy/New : ${deltaMs.toFixed(3)}ms per switch`);
    console.log('======================================================\n');

    expect(avgPerSwitchA).toBeLessThan(10); // Even full recreate should be < 10ms CPU
  });

  it('demonstrates listener accumulation hazard when reusing Hls instance without teardown', () => {
    const reusableHls = new Hls(hlsConfig);
    const initialInternalListeners = reusableHls.listenerCount(Hls.Events.MANIFEST_PARSED);

    // Simulate 5 video transitions where useEffect naively adds user listeners on an existing instance
    for (let i = 0; i < 5; i++) {
      reusableHls.on(Hls.Events.MANIFEST_PARSED, () => {});
    }

    const finalListeners = reusableHls.listenerCount(Hls.Events.MANIFEST_PARSED);
    // Without destroy() or off(), listeners accumulate linearly with each video change
    expect(finalListeners).toBe(initialInternalListeners + 5);

    // Clean up
    reusableHls.destroy();
  });

  it('verifies that full destroy() eliminates all listeners and references cleanly', () => {
    const hls = new Hls(hlsConfig);
    hls.on(Hls.Events.MANIFEST_PARSED, () => {});
    expect(hls.listenerCount(Hls.Events.MANIFEST_PARSED)).toBeGreaterThan(0);

    hls.destroy();

    // After destroy, listener count drops to 0
    expect(hls.listenerCount(Hls.Events.MANIFEST_PARSED)).toBe(0);
  });
});
