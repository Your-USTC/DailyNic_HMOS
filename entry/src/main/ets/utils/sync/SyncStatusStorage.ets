import { fileIo } from '@kit.CoreFileKit';

import { SourceStatus, SourceStatusMap, SyncSourceId, SyncState, SyncStatusSnapshot } from './SyncTypes';

const SYNC_STATES: SyncState[] = ['idle', 'running', 'ok', 'skipped', 'need_login', 'need_fallback', 'failed',
  'interrupted'];

let statusFilePath: string = '';
let statusCache: SyncStatusSnapshot | null = null;

function emptySourceStatus(): SourceStatus {
  return { lastAttemptAt: 0, lastSuccessAt: 0, state: 'idle', changed: 0, message: '' };
}

function emptySnapshot(): SyncStatusSnapshot {
  return {
    lastRunAt: 0,
    sources: {
      schedule: emptySourceStatus(),
      exam: emptySourceStatus(),
      library: emptySourceStatus(),
      secondClass: emptySourceStatus()
    }
  };
}

function normalizeSource(raw: SourceStatus | null | undefined): SourceStatus {
  if (raw === null || raw === undefined) {
    return emptySourceStatus();
  }
  return {
    lastAttemptAt: typeof raw.lastAttemptAt === 'number' ? raw.lastAttemptAt : 0,
    lastSuccessAt: typeof raw.lastSuccessAt === 'number' ? raw.lastSuccessAt : 0,
    state: SYNC_STATES.includes(raw.state) ? raw.state : 'idle',
    changed: typeof raw.changed === 'number' ? raw.changed : 0,
    message: typeof raw.message === 'string' ? raw.message : ''
  };
}

/** 文件结构可能来自旧版本或是半截写入，逐字段回退到默认值，不因单个字段异常丢弃整份状态 */
function parseStatus(text: string): SyncStatusSnapshot | null {
  try {
    const parsed = JSON.parse(text) as SyncStatusSnapshot;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return null;
    }
    const snapshot = emptySnapshot();
    if (typeof parsed.lastRunAt === 'number' && parsed.lastRunAt > 0) {
      snapshot.lastRunAt = parsed.lastRunAt;
    }
    const sources = parsed.sources;
    if (sources !== undefined && sources !== null) {
      snapshot.sources.schedule = normalizeSource(sources.schedule);
      snapshot.sources.exam = normalizeSource(sources.exam);
      snapshot.sources.library = normalizeSource(sources.library);
      snapshot.sources.secondClass = normalizeSource(sources.secondClass);
    }
    return snapshot;
  } catch (e) {
    console.error('SyncStatusStorage: status file is not valid JSON:', JSON.stringify(e));
    return null;
  }
}

function loadStatus(): SyncStatusSnapshot {
  if (statusCache !== null) {
    return statusCache;
  }
  if (statusFilePath !== '') {
    try {
      if (fileIo.accessSync(statusFilePath)) {
        const parsed = parseStatus(fileIo.readTextSync(statusFilePath));
        if (parsed !== null) {
          statusCache = parsed;
        }
      }
    } catch (e) {
      console.error('SyncStatusStorage: failed to read status file:', JSON.stringify(e));
    }
  }
  if (statusCache === null) {
    statusCache = emptySnapshot();
  }
  return statusCache;
}

function flushStatus(): void {
  if (statusFilePath === '') {
    return;
  }
  try {
    const file = fileIo.openSync(statusFilePath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, JSON.stringify(statusCache ?? emptySnapshot()));
    fileIo.closeSync(file);
  } catch (e) {
    console.error('SyncStatusStorage: failed to save status file:', JSON.stringify(e));
  }
}

/**
 * 初始化自动更新状态存储。必须在任何读写之前调用一次（EntryAbility.onCreate 中调用）。
 * @param context 应用上下文
 * @param forceReload 丢弃内存缓存并从文件重读
 */
export function init(context: Context, forceReload: boolean = false): void {
  statusFilePath = `${context.filesDir}/syncStatus.json`;
  if (forceReload) {
    statusCache = null;
  }
  loadStatus();
}

export function getStatus(): SyncStatusSnapshot {
  return loadStatus();
}

/** 单个来源最近一次状态；节流判定与设置页展示共用 */
export function getSourceStatus(id: SyncSourceId): SourceStatus {
  return sourceStatusOf(loadStatus().sources, id);
}

function sourceStatusOf(sources: SourceStatusMap, id: SyncSourceId): SourceStatus {
  switch (id) {
    case 'schedule':
      return sources.schedule;
    case 'exam':
      return sources.exam;
    case 'library':
      return sources.library;
    case 'secondClass':
      return sources.secondClass;
    default:
      return emptySourceStatus();
  }
}

function assignSourceStatus(sources: SourceStatusMap, id: SyncSourceId, status: SourceStatus): void {
  switch (id) {
    case 'schedule':
      sources.schedule = status;
      return;
    case 'exam':
      sources.exam = status;
      return;
    case 'library':
      sources.library = status;
      return;
    case 'secondClass':
      sources.secondClass = status;
      return;
    default:
      return;
  }
}

/**
 * 记录一次数据源执行结果。成功（ok）时刷新 lastSuccessAt，其余状态保留上一次成功时间。
 * @param id 数据源
 * @param state 本次状态
 * @param changed 本地实际变更条数
 * @param message 设置页展示文案，不得包含账号、密码或 TGC
 */
export function recordSource(id: SyncSourceId, state: SyncState, changed: number, message: string,
  now: number = Date.now()): SourceStatus {
  const snapshot = loadStatus();
  const status: SourceStatus = {
    lastAttemptAt: now,
    lastSuccessAt: state === 'ok' ? now : sourceStatusOf(snapshot.sources, id).lastSuccessAt,
    state: state,
    changed: changed,
    message: message
  };
  assignSourceStatus(snapshot.sources, id, status);
  statusCache = snapshot;
  flushStatus();
  return status;
}

/** 一轮队列结束后记录整轮时间，供设置页展示「上次更新」 */
export function markRunFinished(now: number = Date.now()): void {
  const snapshot = loadStatus();
  snapshot.lastRunAt = now;
  statusCache = snapshot;
  flushStatus();
}

