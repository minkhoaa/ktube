export interface PlayerExperimentConfig {
  hoverPreloadEnabled: boolean;
  reuseHlsInstance: boolean;
  startupLadder: 'hd-first' | 'auto' | 'low-first';
  overlayOptimization: boolean;
}

const STORAGE_KEY = 'puretube_experiment_config';

export const DEFAULT_PLAYER_CONFIG: PlayerExperimentConfig = {
  hoverPreloadEnabled: true,
  reuseHlsInstance: false,
  startupLadder: 'hd-first',
  overlayOptimization: true
};

let inMemoryConfig: PlayerExperimentConfig = { ...DEFAULT_PLAYER_CONFIG };

export function getPlayerConfig(): PlayerExperimentConfig {
  if (typeof localStorage === 'undefined') {
    return { ...inMemoryConfig };
  }
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return { ...inMemoryConfig };
    const parsed = JSON.parse(raw);
    return {
      ...DEFAULT_PLAYER_CONFIG,
      ...parsed
    };
  } catch {
    return { ...inMemoryConfig };
  }
}

export function updatePlayerConfig(updates: Partial<PlayerExperimentConfig>): PlayerExperimentConfig {
  const current = getPlayerConfig();
  const next: PlayerExperimentConfig = {
    ...current,
    ...updates
  };
  inMemoryConfig = { ...next };

  if (typeof localStorage !== 'undefined') {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(next));
    } catch {}
  }
  return next;
}

export function resetPlayerConfig(): PlayerExperimentConfig {
  inMemoryConfig = { ...DEFAULT_PLAYER_CONFIG };
  if (typeof localStorage !== 'undefined') {
    try {
      localStorage.removeItem(STORAGE_KEY);
    } catch {}
  }
  return { ...DEFAULT_PLAYER_CONFIG };
}
