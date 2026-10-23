export interface MemoryCacheOptions<T = any> {
  maxItems?: number;
  maxBytes?: number;
  defaultTtlMs?: number;
  sizeCalculator?: (value: T) => number;
}

interface CacheEntry<T> {
  value: T;
  expiresAt: number;
  size: number;
}

export class MemoryCache<T> {
  private readonly maxItems: number;
  private readonly maxBytes: number;
  private readonly defaultTtlMs: number;
  private readonly sizeCalculator?: (value: T) => number;
  private readonly map = new Map<string, CacheEntry<T>>();
  private totalBytes: number = 0;

  constructor(options: MemoryCacheOptions<T> = {}) {
    this.maxItems = Math.max(1, options.maxItems ?? 1000);
    this.maxBytes = options.maxBytes ?? Infinity;
    this.defaultTtlMs = options.defaultTtlMs ?? 60 * 60 * 1000; // default 1 hour
    this.sizeCalculator = options.sizeCalculator;
  }

  get currentBytes(): number {
    return this.totalBytes;
  }

  get(key: string): T | undefined {
    const entry = this.map.get(key);
    if (!entry) {
      return undefined;
    }

    if (Date.now() > entry.expiresAt) {
      this.delete(key);
      return undefined;
    }

    // Refresh access order for LRU (re-insert)
    this.map.delete(key);
    this.map.set(key, entry);
    return entry.value;
  }

  has(key: string): boolean {
    const entry = this.map.get(key);
    if (!entry) {
      return false;
    }

    if (Date.now() > entry.expiresAt) {
      this.delete(key);
      return false;
    }

    return true;
  }

  set(key: string, value: T, ttlMs?: number): void {
    const itemSize = this.sizeCalculator ? this.sizeCalculator(value) : 0;

    // If key already exists, subtract its size before updating
    if (this.map.has(key)) {
      const existing = this.map.get(key)!;
      this.totalBytes = Math.max(0, this.totalBytes - existing.size);
      this.map.delete(key);
    }

    // Evict items if item count limit reached
    while (this.map.size >= this.maxItems) {
      const oldestKey = this.map.keys().next().value;
      if (oldestKey === undefined) break;
      this.delete(oldestKey);
    }

    // Evict items if byte limit would be exceeded
    if (this.maxBytes !== Infinity) {
      while (this.map.size > 0 && this.totalBytes + itemSize > this.maxBytes) {
        const oldestKey = this.map.keys().next().value;
        if (oldestKey === undefined) break;
        this.delete(oldestKey);
      }
    }

    const ttl = ttlMs ?? this.defaultTtlMs;
    const expiresAt = ttl === Infinity ? Infinity : Date.now() + ttl;

    this.map.set(key, { value, expiresAt, size: itemSize });
    this.totalBytes += itemSize;
  }

  delete(key: string): boolean {
    const entry = this.map.get(key);
    if (!entry) {
      return false;
    }
    this.totalBytes = Math.max(0, this.totalBytes - entry.size);
    return this.map.delete(key);
  }

  clear(): void {
    this.map.clear();
    this.totalBytes = 0;
  }

  get size(): number {
    return this.map.size;
  }
}
