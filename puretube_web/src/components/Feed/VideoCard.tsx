import { useState, useRef, useEffect } from 'preact/hooks';
import Hls from 'hls.js';
import type { VideoItem } from '../../types';
import { thumbnailObserver } from '../../services/imageObserver';
import { CardActionMenu } from './CardActionMenu';
import { startPageLoading } from '../../services/store';
import { getPlayerConfig } from '../../services/playerConfig';
import './VideoCard.css';

interface VideoCardProps {
  video: VideoItem;
  onSelect: (videoId: string, title?: string, author?: string, thumbnail?: string) => void;
  onSelectChannel?: (channelName: string) => void;
  onHideVideo?: (videoId: string) => void;
  onHideChannel?: (channelName: string) => void;
}

export interface PrefetchRecord {
  status: 'in-flight' | 'success' | 'failure';
  timestamp: number;
  promise?: Promise<void>;
}

export const PREFETCH_TTL_MS = 5 * 60 * 1000; // 5 minutes
export const RETRY_COOLDOWN_MS = 30 * 1000; // 30 seconds

export const prefetchStateMap = new Map<string, PrefetchRecord>();

let globalActivePreviewId: string | null = null;
const previewListeners = new Set<(id: string | null) => void>();

function setActivePreview(id: string | null) {
  globalActivePreviewId = id;
  for (const fn of previewListeners) {
    try {
      fn(id);
    } catch {}
  }
}

export function prefetchVideo(id: string): Promise<void> | undefined {
  if (!id || !getPlayerConfig().hoverPreloadEnabled) return;

  const now = Date.now();
  const existing = prefetchStateMap.get(id);

  if (existing) {
    if (existing.status === 'in-flight') {
      return existing.promise;
    }
    if (existing.status === 'success' && now - existing.timestamp < PREFETCH_TTL_MS) {
      return;
    }
    if (existing.status === 'failure' && now - existing.timestamp < RETRY_COOLDOWN_MS) {
      return;
    }
  }

  const record: PrefetchRecord = {
    status: 'in-flight',
    timestamp: now
  };

  const p = Promise.all([
    fetch(`/api/info?v=${encodeURIComponent(id)}`, { priority: 'low' } as any).then(res => {
      if (!res.ok) throw new Error(`Info fetch failed: ${res.status}`);
    }),
    fetch(`/api/stream/master.m3u8?v=${encodeURIComponent(id)}`, { priority: 'low' } as any).then(res => {
      if (!res.ok) throw new Error(`Master fetch failed: ${res.status}`);
    })
  ]).then(() => {
    record.status = 'success';
    record.timestamp = Date.now();
    delete record.promise;
  }).catch(() => {
    record.status = 'failure';
    record.timestamp = Date.now();
    delete record.promise;
  });

  record.promise = p;
  prefetchStateMap.set(id, record);

  if (typeof window !== 'undefined') {
    (window as any).__preloadedVideos = prefetchStateMap;
  }

  return p;
}

export function VideoCard({
  video,
  onSelect,
  onSelectChannel,
  onHideVideo,
  onHideChannel
}: VideoCardProps) {
  const [isPreviewing, setIsPreviewing] = useState(false);
  const [isDismissed, setIsDismissed] = useState(false);
  const hoverTimer = useRef<any>(null);
  const imgRef = useRef<HTMLImageElement>(null);
  const previewVideoRef = useRef<HTMLVideoElement>(null);

  // Sync with global active preview singleton so only 1 preview can ever exist
  useEffect(() => {
    const listener = (activeId: string | null) => {
      if (activeId !== video.id) {
        if (hoverTimer.current) {
          clearTimeout(hoverTimer.current);
          hoverTimer.current = null;
        }
        setIsPreviewing(false);
      }
    };
    previewListeners.add(listener);
    return () => {
      previewListeners.delete(listener);
    };
  }, [video.id]);

  // Centralized batch thumbnail observer
  useEffect(() => {
    const img = imgRef.current;
    if (!img || !thumbnailObserver) return;

    thumbnailObserver.observe(img);
    return () => {
      thumbnailObserver?.unobserve(img);
    };
  }, [video.thumbnail]);

  // Hover Preview lifecycle with Hls.js
  useEffect(() => {
    if (!isPreviewing || !previewVideoRef.current) return;
    const vidEl = previewVideoRef.current;
    let hls: Hls | null = null;
    const streamUrl = `/api/stream/master.m3u8?v=${encodeURIComponent(video.id)}`;

    if (Hls.isSupported()) {
      hls = new Hls({
        capLevelToPlayerSize: true,
        maxBufferLength: 6,
        maxMaxBufferLength: 10,
        autoStartLoad: true,
        startLevel: 0 // Lowest bitrate (240p/360p) for ultra-fast, lightweight preview
      });
      hls.loadSource(streamUrl);
      hls.attachMedia(vidEl);
      hls.on(Hls.Events.MANIFEST_PARSED, () => {
        vidEl.play().catch(() => {});
      });
    } else if (vidEl.canPlayType('application/vnd.apple.mpegurl')) {
      vidEl.src = streamUrl;
      vidEl.play().catch(() => {});
    }

    return () => {
      if (hls) {
        hls.destroy();
        hls = null;
      }
      vidEl.pause();
      vidEl.removeAttribute('src');
      vidEl.load();
    };
  }, [isPreviewing, video.id]);

  const handleMouseEnter = () => {
    if (!getPlayerConfig().hoverPreloadEnabled) return;
    prefetchVideo(video.id);
    if (hoverTimer.current) clearTimeout(hoverTimer.current);
    // 400ms debounce before starting video preview
    hoverTimer.current = setTimeout(() => {
      setActivePreview(video.id);
      setIsPreviewing(true);
    }, 400);
  };

  const handleMouseLeave = () => {
    if (hoverTimer.current) {
      clearTimeout(hoverTimer.current);
      hoverTimer.current = null;
    }
    setActivePreview(null);
    setIsPreviewing(false);
  };

  const handleTouchStart = () => {
    prefetchVideo(video.id);
  };

  const handleChannelClick = (e: MouseEvent) => {
    e.stopPropagation();
    setActivePreview(null);
    setIsPreviewing(false);
    if (onSelectChannel && video.author) {
      onSelectChannel(video.author);
    }
  };

  const handleCardClick = () => {
    const attemptId = 'pa_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7);
    try {
      if (typeof sessionStorage !== 'undefined') {
        sessionStorage.setItem('puretube_attempt_id', attemptId);
      }
      performance.clearMarks('puretube:play-requested');
      performance.clearMarks('puretube:first-frame');
      performance.clearMeasures('puretube:ttff');
      performance.mark('puretube:play-requested');
    } catch {}
    startPageLoading();
    if (hoverTimer.current) {
      clearTimeout(hoverTimer.current);
      hoverTimer.current = null;
    }
    setActivePreview(null);
    setIsPreviewing(false);
    onSelect(video.id, video.title, video.author, video.thumbnail);
  };

  if (isDismissed) {
    return <div className="video-card dismissed" />;
  }

  return (
    <div
      className={`video-card ${isPreviewing ? 'previewing' : ''}`}
      onClick={handleCardClick}
      onMouseEnter={handleMouseEnter}
      onMouseLeave={handleMouseLeave}
      onTouchStart={handleTouchStart}
    >
      <div className="thumbnail-container">
        <img
          ref={imgRef}
          className="thumbnail-img yt-lazy-thumb"
          data-src={video.thumbnail || 'https://via.placeholder.com/640x360?text=YouTube'}
          src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 9'%3E%3C/svg%3E"
          alt={video.title}
        />
        {isPreviewing && (
          <div className="hover-preview-wrapper">
            <video
              ref={previewVideoRef}
              className="hover-preview-video"
              muted
              autoPlay
              playsInline
              loop
            />
            <div className="hover-preview-progress" />
          </div>
        )}
        {video.duration && <span className="duration-badge">{video.duration}</span>}
      </div>

      <div className="card-details">
        <div
          className="channel-avatar-wrapper"
          onClick={handleChannelClick}
          title={`Xem kênh: ${video.author}`}
        >
          {video.authorAvatar ? (
            <img className="channel-avatar" src={video.authorAvatar} alt={video.author} loading="lazy" />
          ) : (
            <div className="channel-avatar-fallback">
              {(video.author || 'Y').charAt(0).toUpperCase()}
            </div>
          )}
        </div>

        <div className="meta-content">
          <h3 className="video-card-title" title={video.title}>
            {video.title}
          </h3>
          <span
            className="video-card-channel"
            title={video.author}
            onClick={handleChannelClick}
          >
            {video.author}
          </span>
          <div className="video-card-stats">
            {video.views && <span>{video.views}</span>}
            {video.views && video.published && <span>•</span>}
            {video.published && <span>{video.published}</span>}
          </div>
        </div>

        <CardActionMenu
          videoId={video.id}
          channelName={video.author}
          onHideVideo={() => {
            setIsDismissed(true);
            setTimeout(() => {
              if (onHideVideo) onHideVideo(video.id);
            }, 250);
          }}
          onHideChannel={() => {
            setIsDismissed(true);
            setTimeout(() => {
              if (onHideChannel) onHideChannel(video.author);
            }, 250);
          }}
        />
      </div>
    </div>
  );
}
