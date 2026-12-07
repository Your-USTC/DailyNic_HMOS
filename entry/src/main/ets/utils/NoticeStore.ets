import UnifiedPreferences, { NOTICE_STORE_KEY } from './UnifyPreference';

export interface IndexNotice {
  key: string;
  /** 条件实例身份：同一 key 下指纹不变即同一条，指纹变化才追加新条目 */
  fingerprint: string;
  target: string;
  title: string;
  detail: string;
  meta: string;
  at: number;
}

interface HandledNotice {
  key: string;
  fingerprint: string;
  at: number;
}

interface NoticeStoreFile {
  items: IndexNotice[];
  handled: HandledNotice[];
}

const DAY_MS = 24 * 60 * 60 * 1000;
const HANDLED_TTL_MS = 30 * DAY_MS;
const MAX_HANDLED = 200;
const MAX_ITEMS = 20;

let storeCache: NoticeStoreFile | null = null;

function emptyStore(): NoticeStoreFile {
  return { items: [], handled: [] };
}

function isNotice(raw: IndexNotice | null | undefined): boolean {
  return raw !== null && raw !== undefined && typeof raw === 'object' && typeof raw.key === 'string' &&
    typeof raw.fingerprint === 'string' && typeof raw.target === 'string' && typeof raw.title === 'string' &&
    typeof raw.detail === 'string' && typeof raw.meta === 'string' && typeof raw.at === 'number';
}

function isHandled(raw: HandledNotice | null | undefined): boolean {
  return raw !== null && raw !== undefined && typeof raw === 'object' && typeof raw.key === 'string' &&
    typeof raw.fingerprint === 'string' && typeof raw.at === 'number';
}

function parseStore(text: string): NoticeStoreFile | null {
  try {
    const parsed = JSON.parse(text) as NoticeStoreFile;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return null;
    }
    const items: IndexNotice[] = [];
    if (Array.isArray(parsed.items)) {
      for (let i = 0; i < parsed.items.length; i++) {
        const item = parsed.items[i];
        if (isNotice(item)) {
          items.push({
            key: item.key,
            fingerprint: item.fingerprint,
            target: item.target,
            title: item.title,
            detail: item.detail,
            meta: item.meta,
            at: item.at
          });
        }
      }
    }
    const handled: HandledNotice[] = [];
    if (Array.isArray(parsed.handled)) {
      for (let i = 0; i < parsed.handled.length; i++) {
        const record = parsed.handled[i];
        if (isHandled(record)) {
          handled.push({ key: record.key, fingerprint: record.fingerprint, at: record.at });
        }
      }
    }
    return { items: items, handled: handled };
  } catch (error) {
    console.error(`NoticeStore: store is not valid JSON: [${error.name}] ${error.message}`);
    return null;
  }
}

function loadStore(): NoticeStoreFile {
  if (storeCache !== null) {
    return storeCache;
  }
  const text = UnifiedPreferences.getSync(NOTICE_STORE_KEY, '');
  if (text === '') {
    storeCache = emptyStore();
    return storeCache;
  }
  const parsed = parseStore(text);
  storeCache = parsed === null ? emptyStore() : parsed;
  // 过期记录只在写入时清理会永久挡住同一实例的再次推送，这里在加载时补一次
  const pruned = pruneHandled(storeCache.handled, Date.now());
  if (pruned.length !== storeCache.handled.length || parsed === null) {
    storeCache.handled = pruned;
    flushStore();
  }
  return storeCache;
}

function flushStore(): void {
  UnifiedPreferences.putSync(NOTICE_STORE_KEY, JSON.stringify(storeCache ?? emptyStore()));
}

function pruneHandled(records: HandledNotice[], now: number): HandledNotice[] {
  let kept: HandledNotice[] = [];
  for (let i = 0; i < records.length; i++) {
    if (records[i].at >= now - HANDLED_TTL_MS) {
      kept.push(records[i]);
    }
  }
  if (kept.length > MAX_HANDLED) {
    kept = kept.slice(kept.length - MAX_HANDLED);
  }
  return kept;
}

function sameInstance(a: IndexNotice | HandledNotice, key: string, fingerprint: string): boolean {
  return a.key === key && a.fingerprint === fingerprint;
}

/** 同一实例是否已知：条目仍在面板，或用户已处理过 */
export function hasInstance(key: string, fingerprint: string): boolean {
  const store = loadStore();
  for (let i = 0; i < store.items.length; i++) {
    if (sameInstance(store.items[i], key, fingerprint)) {
      return true;
    }
  }
  for (let i = 0; i < store.handled.length; i++) {
    if (sameInstance(store.handled[i], key, fingerprint)) {
      return true;
    }
  }
  return false;
}

/** 按推送时间倒序，最新在上 */
export function list(): IndexNotice[] {
  return loadStore().items.slice().sort((a: IndexNotice, b: IndexNotice): number => b.at - a.at);
}

/** 同一实例（key + 指纹）只进一次；用户处理过的实例不再复活 */
export function push(notice: IndexNotice): void {
  const store = loadStore();
  for (let i = 0; i < store.items.length; i++) {
    if (sameInstance(store.items[i], notice.key, notice.fingerprint)) {
      return;
    }
  }
  for (let i = 0; i < store.handled.length; i++) {
    if (sameInstance(store.handled[i], notice.key, notice.fingerprint)) {
      return;
    }
  }
  store.items.push(notice);
  if (store.items.length > MAX_ITEMS) {
    // 超出上限丢弃最旧的；被淘汰的条目不算用户处理，条件仍成立时会重新推送
    store.items.sort((a: IndexNotice, b: IndexNotice): number => a.at - b.at);
    store.items = store.items.slice(store.items.length - MAX_ITEMS);
  }
  flushStore();
}

/** 用户已处理：点击或删除共用 */
export function resolve(notice: IndexNotice, now: number = Date.now()): void {
  const store = loadStore();
  const kept: IndexNotice[] = [];
  for (let i = 0; i < store.items.length; i++) {
    const item = store.items[i];
    if (sameInstance(item, notice.key, notice.fingerprint) && item.at === notice.at) {
      continue;
    }
    kept.push(item);
  }
  store.items = kept;
  store.handled.push({ key: notice.key, fingerprint: notice.fingerprint, at: now });
  store.handled = pruneHandled(store.handled, now);
  flushStore();
}

export function clear(now: number = Date.now()): void {
  const store = loadStore();
  for (let i = 0; i < store.items.length; i++) {
    store.handled.push({ key: store.items[i].key, fingerprint: store.items[i].fingerprint, at: now });
  }
  store.items = [];
  store.handled = pruneHandled(store.handled, now);
  flushStore();
}
