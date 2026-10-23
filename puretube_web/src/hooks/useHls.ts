import { useState, useEffect, useRef } from 'preact/hooks';
import Hls from 'hls.js';
import { getResumeTime } from '../services/libraryStore';
import { getPlayerConfig } from '../services/playerConfig';

export interface QualityLevel {
  id: number;
  label: string;
  height: number;
  bitrate: number;
}

export interface AudioTrackInfo {
  id: number;
  name: string;
  lang: string;
  isVietnamese: boolean;
}

export interface PlaybackTraceReport {
  attemptId: string;
  videoId: string;
  isPreloaded: boolean;
  totalTtffMs: number;
  clientClickToMasterReqMs: number;
  masterNetworkMs: number;
  backendInfoMs: number;
  backendMasterMs: number;
  subPlaylistMs: number;
  firstSegmentMs: number;
  segmentToFirstFrameMs: number;
  presentationMethod: 'requestVideoFrameCallback' | 'loadeddata';
}

export function useHls(videoRef: { current: HTMLVideoElement | null }, videoId: string | null) {
  const hlsRef = useRef<Hls | null>(null);
  const [levels, setLevels] = useState<QualityLevel[]>([]);
  const [currentLevel, setCurrentLevel] = useState<number>(-1); // -1 is Auto
  const [audioTracks, setAudioTracks] = useState<AudioTrackInfo[]>([]);
  const [currentAudioTrack, setCurrentAudioTrack] = useState<number>(0);
  const [hasVietnameseDub, setHasVietnameseDub] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [isLoading, setIsLoading] = useState(false);

  useEffect(() => {
    const video = videoRef.current;
    if (!video || !videoId) return;

    const config = getPlayerConfig();

    if (hlsRef.current) {
      if (config.reuseHlsInstance) {
        try {
          hlsRef.current.stopLoad();
          hlsRef.current.detachMedia();
          if (typeof (hlsRef.current as any).removeAllListeners === 'function') {
            (hlsRef.current as any).removeAllListeners();
          }
          setAudioTracks([]);
          setCurrentAudioTrack(0);
          setHasVietnameseDub(false);
        } catch {}
      } else {
        hlsRef.current.destroy();
        hlsRef.current = null;
      }
    }

    try {
      video.pause();
      video.currentTime = 0;
      video.removeAttribute('src');
      video.load();
    } catch {}

    setError(null);
    setIsLoading(true);

    // Ensure play-requested mark exists for TTFF telemetry
    const tClick = (typeof performance !== 'undefined' && performance.getEntriesByName('puretube:play-requested').length)
      ? performance.getEntriesByName('puretube:play-requested')[0].startTime
      : performance.now();
    const tMasterReq = performance.now();

    let tMasterRes = 0;
    let tSubRes = 0;
    let tFirstFrag = 0;
    let backendInfoMs = 0;
    let backendMasterMs = 0;

    let attemptId = '';
    try {
      attemptId = (typeof sessionStorage !== 'undefined' && sessionStorage.getItem('puretube_attempt_id')) ||
        ('pa_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7));
      if (typeof sessionStorage !== 'undefined') {
        sessionStorage.removeItem('puretube_attempt_id');
      }
    } catch {
      attemptId = 'pa_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7);
    }

    let traceFinalized = false;
    const finalizeTrace = (method: 'requestVideoFrameCallback' | 'loadeddata') => {
      if (traceFinalized) return;
      traceFinalized = true;

      const tNow = performance.now();
      try {
        if (typeof performance !== 'undefined') {
          performance.mark('puretube:first-frame');
        }
      } catch {}

      const isPreloaded = Boolean(
        typeof window !== 'undefined' &&
        ((window as any).__preloadedVideos?.get?.(videoId)?.status === 'success' ||
         (window as any).__preloadedVideos?.has?.(videoId))
      );

      const report: PlaybackTraceReport = {
        attemptId,
        videoId,
        isPreloaded,
        totalTtffMs: Math.max(0, tNow - tClick),
        clientClickToMasterReqMs: Math.max(0, tMasterReq - tClick),
        masterNetworkMs: tMasterRes ? Math.max(0, tMasterRes - tMasterReq) : 0,
        backendInfoMs,
        backendMasterMs,
        subPlaylistMs: (tSubRes && tMasterRes) ? Math.max(0, tSubRes - tMasterRes) : 0,
        firstSegmentMs: (tFirstFrag && tSubRes) ? Math.max(0, tFirstFrag - tSubRes) : 0,
        segmentToFirstFrameMs: tFirstFrag ? Math.max(0, tNow - tFirstFrag) : 0,
        presentationMethod: method
      };

      if (typeof window !== 'undefined') {
        (window as any).__LAST_PLAYBACK_TRACE__ = report;
        const traces = (window as any).__PLAYBACK_TRACES__ || [];
        traces.push(report);
        if (traces.length > 50) traces.shift();
        (window as any).__PLAYBACK_TRACES__ = traces;
      }

      console.log(
        `%c[Playback Trace ${attemptId}]%c TTFF: ${report.totalTtffMs.toFixed(1)}ms | Method: ${method} | Preloaded: ${isPreloaded}`,
        'color: #00ff88; font-weight: bold;',
        'color: inherit;'
      );
    };

    // Register presentation observer with requestVideoFrameCallback or loadeddata fallback
    if ('requestVideoFrameCallback' in video && typeof (video as any).requestVideoFrameCallback === 'function') {
      (video as any).requestVideoFrameCallback(() => {
        finalizeTrace('requestVideoFrameCallback');
      });
    }
    video.addEventListener('loadeddata', () => {
      finalizeTrace('loadeddata');
    }, { once: true });

    const streamUrl = `/api/stream/master.m3u8?v=${encodeURIComponent(videoId)}&attemptId=${encodeURIComponent(attemptId)}`;

    if (Hls.isSupported()) {
      let hls: Hls;
      if (config.reuseHlsInstance && hlsRef.current) {
        hls = hlsRef.current;
      } else {
        hls = new Hls({
          capLevelToPlayerSize: false, // Do not downscale based on player DOM size
          testBandwidth: false, // Do not load lowest level (240p) to test bandwidth
          abrEwmaDefaultEstimate: 5000000, // 5 Mbps initial bandwidth estimate to start at HD
          startFragPrefetch: false, // Avoid loading unneeded level fragments before levels are parsed
          maxBufferLength: 15, // Buffer 15s (fast start without network flooding)
          maxMaxBufferLength: 30,
          enableWorker: true,
          lowLatencyMode: true
        });
        hlsRef.current = hls;
      }

      hls.loadSource(streamUrl);
      hls.attachMedia(video);

      hls.on(Hls.Events.MANIFEST_LOADED, (_, data) => {
        tMasterRes = performance.now();
        try {
          const timingHeader = (data as any)?.networkDetails?.getResponseHeader?.('Server-Timing');
          if (timingHeader) {
            const infoMatch = timingHeader.match(/info;dur=([0-9.]+)/);
            if (infoMatch) backendInfoMs = parseFloat(infoMatch[1]);
            const masterMatch = timingHeader.match(/master;dur=([0-9.]+)/);
            if (masterMatch) backendMasterMs = parseFloat(masterMatch[1]);
          }
        } catch {}
      });

      hls.on(Hls.Events.LEVEL_LOADED, () => {
        if (!tSubRes) {
          tSubRes = performance.now();
        }
      });

      hls.on(Hls.Events.FRAG_LOADED, () => {
        if (!tFirstFrag) {
          tFirstFrag = performance.now();
        }
      });

      hls.on(Hls.Events.MANIFEST_PARSED, (_, data) => {
        setIsLoading(false);
        const parsedLevels: QualityLevel[] = data.levels.map((lvl, index) => ({
          id: index,
          label: lvl.height ? `${lvl.height}p` : `${Math.round(lvl.bitrate / 1000)}k`,
          height: lvl.height,
          bitrate: lvl.bitrate
        }));
        // Sort levels from highest to lowest
        parsedLevels.sort((a, b) => b.height - a.height);
        setLevels(parsedLevels);

        // Quality selection: respect user preference or start directly at crisp HD (1080p / 720p)
        try {
          const pref = localStorage.getItem('puretube_preferred_quality');
          if (pref && pref !== 'auto') {
            const targetHeight = parseInt(pref, 10);
            const foundIdx = data.levels.findIndex(l => l.height === targetHeight);
            if (foundIdx !== -1) {
              hls.currentLevel = foundIdx;
              setCurrentLevel(foundIdx);
            }
          } else {
            const ladder = config.startupLadder;
            if (ladder === 'low-first') {
              const lowestIdx = data.levels.length - 1;
              hls.nextLoadLevel = lowestIdx;
              setCurrentLevel(lowestIdx);
            } else if (ladder === 'auto') {
              setCurrentLevel(-1);
            } else {
              // 'hd-first' (default crisp HD)
              const idx720 = data.levels.findIndex(l => l.height === 720);
              const idx1080 = data.levels.findIndex(l => l.height === 1080);
              const initialFastHd = idx720 !== -1 ? idx720 : (idx1080 !== -1 ? idx1080 : -1);
              if (initialFastHd !== -1) {
                hls.nextLoadLevel = initialFastHd;
              }
              setCurrentLevel(-1);
            }
          }
        } catch {
          setCurrentLevel(-1);
        }

        // Ensure audio is ALWAYS UNMUTED by default
        video.muted = false;

        // Resume playback if user watched this video previously (Review Focus 2)
        try {
          const resumeTime = getResumeTime(videoId);
          if (resumeTime > 5) {
            const applyResume = () => {
              if (video.currentTime < resumeTime) {
                video.currentTime = resumeTime;
              }
            };
            if (video.readyState >= 1) {
              applyResume();
            } else {
              video.addEventListener('loadedmetadata', applyResume, { once: true });
            }
          }
        } catch (e) {
          console.warn('[Hls] Failed to resume playback:', e);
        }

        // Attempt autoplay with full sound
        const playPromise = video.play();
        if (playPromise !== undefined) {
          playPromise.catch((err) => {
            console.warn('[Hls] Browser policy requires user gesture for unmuted playback, starting muted for instant play:', err);
            video.muted = true;
            video.play().catch(() => {});
          });
        }
      });

      hls.on(Hls.Events.AUDIO_TRACKS_UPDATED, (_, data) => {
        const tracks: AudioTrackInfo[] = data.audioTracks.map((t, idx) => {
          const isVi =
            (t.lang && t.lang.toLowerCase().startsWith('vi')) ||
            (t.name && (t.name.toLowerCase().includes('vietnamese') || t.name.toLowerCase().includes('tiếng việt')));
          return {
            id: idx,
            name: t.name || `Track ${idx + 1}`,
            lang: t.lang || '',
            isVietnamese: !!isVi
          };
        });

        setAudioTracks(tracks);

        // Auto select Vietnamese audio track if available, or force track 0
        const viIdx = tracks.findIndex(t => t.isVietnamese);
        if (viIdx !== -1) {
          setHasVietnameseDub(true);
          hls.audioTrack = viIdx;
          setCurrentAudioTrack(viIdx);
        } else {
          setHasVietnameseDub(false);
          const defaultTrack = hls.audioTrack >= 0 ? hls.audioTrack : 0;
          hls.audioTrack = defaultTrack;
          setCurrentAudioTrack(defaultTrack);
        }
      });

      hls.on(Hls.Events.AUDIO_TRACK_SWITCHED, (_, data) => {
        setCurrentAudioTrack(data.id);
      });

      hls.on(Hls.Events.LEVEL_SWITCHED, (_, data) => {
        if (hls.autoLevelEnabled) {
          setCurrentLevel(-1);
        } else {
          setCurrentLevel(data.level);
        }
      });

      hls.on(Hls.Events.ERROR, (_, data) => {
        console.warn('[Hls.js Error]', data.type, data.details);
        if (data.fatal) {
          switch (data.type) {
            case Hls.ErrorTypes.NETWORK_ERROR:
              console.log('Network error encountered, recovering...');
              hls.startLoad();
              break;
            case Hls.ErrorTypes.MEDIA_ERROR:
              console.log('Media error encountered, recovering...');
              hls.recoverMediaError();
              break;
            default:
              setError('Không thể phát video này. Nhấp vào đây để thử lại.');
              hls.destroy();
              break;
          }
        }
      });
    } else if (video.canPlayType('application/vnd.apple.mpegurl')) {
      // Native Safari HLS
      video.src = streamUrl;
      video.addEventListener('loadedmetadata', () => {
        setIsLoading(false);
        video.play().catch(() => {});
      });
      video.addEventListener('error', () => {
        setError('Không thể phát video này trên trình duyệt của bạn.');
      });
    }

    return () => {
      video.removeEventListener('loadeddata', onFirstFrame);
      if (hlsRef.current) {
        hlsRef.current.destroy();
        hlsRef.current = null;
      }
      try {
        video.pause();
      } catch {}
    };
  }, [videoId]);

  const setLevel = (levelId: number) => {
    if (!hlsRef.current) return;
    if (levelId === -1) {
      hlsRef.current.currentLevel = -1; // Auto
      setCurrentLevel(-1);
      try {
        localStorage.setItem('puretube_preferred_quality', 'auto');
      } catch {}
    } else {
      hlsRef.current.currentLevel = levelId;
      setCurrentLevel(levelId);
      try {
        const selected = levels.find(l => l.id === levelId);
        if (selected && selected.height) {
          localStorage.setItem('puretube_preferred_quality', `${selected.height}p`);
        }
      } catch {}
    }
  };

  const setAudioTrack = (trackId: number) => {
    if (!hlsRef.current) return;
    hlsRef.current.audioTrack = trackId;
    setCurrentAudioTrack(trackId);
  };

  const retry = () => {
    setError(null);
    if (videoRef.current && videoId) {
      const streamUrl = `/api/stream/master.m3u8?v=${encodeURIComponent(videoId)}`;
      if (hlsRef.current) {
        hlsRef.current.loadSource(streamUrl);
        hlsRef.current.startLoad();
      }
    }
  };

  return {
    hls: hlsRef.current,
    levels,
    currentLevel,
    setLevel,
    audioTracks,
    currentAudioTrack,
    setAudioTrack,
    hasVietnameseDub,
    error,
    isLoading,
    retry
  };
}
