import { fileIo } from '@kit.CoreFileKit';

/**
 * 第二课堂只读快照。接口未公开、学时口径仍待确认，因此只保存最近一次成功抓取的结果；
 * 抓取失败时保留旧快照，不清空。
 */

export interface SecondClassModule {
  /** 稳定键：优先后端模块 id，其次模块名 */
  key: string;
  /** 五育模块：德、智、体、美、劳（字典 value 如 "d"） */
  name: string;
  /** 要求学时；接口未确认前为 undefined，UI 不显示进度条 */
  required?: number;
  /** 已获学时 */
  earned: number;
}

export type SecondClassActivityStatus = 'registered' | 'finished' | 'other';

export interface SecondClassActivity {
  id: string;
  title: string;
  /** 模块显示名（moduleName），仅用于展示 */
  category: string;
  /** 模块稳定键（字典 value），规则匹配用；旧快照可能没有 */
  moduleKey?: string;
  credit: number;
  startTime: number;
  endTime: number;
  location: string;
  status: SecondClassActivityStatus;
}

export interface SecondClassSnapshot {
  fetchedAt: number;
  totalRequired?: number;
  totalEarned: number;
  modules: SecondClassModule[];
  /** 已报名/即将开始的活动，按 startTime 升序 */
  activities: SecondClassActivity[];
}

let secondClassFilePath: string = '';
let secondClassCache: SecondClassSnapshot | null = null;

function emptySnapshot(): SecondClassSnapshot {
  return {
    fetchedAt: 0,
    totalEarned: 0,
    modules: [],
    activities: []
  };
}

export function init(context: Context, forceReload: boolean = false): void {
  secondClassFilePath = `${context.filesDir}/secondClassData.json`;
  if (forceReload) {
    secondClassCache = null;
  }
  loadSnapshot();
}

function parseSnapshot(text: string): SecondClassSnapshot | null {
  try {
    const parsed = JSON.parse(text) as SecondClassSnapshot;
    if (parsed !== null && typeof parsed === 'object' &&
      Array.isArray(parsed.modules) && Array.isArray(parsed.activities)) {
      return parsed;
    }
  } catch (e) {
    console.error('SecondClassStorage: snapshot file is not valid JSON:', JSON.stringify(e));
  }
  return null;
}

/** 损坏的快照无法修复，删除以免每次启动都重复解析失败 */
function removeSnapshotFile(): void {
  try {
    if (fileIo.accessSync(secondClassFilePath)) {
      fileIo.unlinkSync(secondClassFilePath);
    }
  } catch (e) {
    console.error('SecondClassStorage: failed to remove corrupt snapshot:', JSON.stringify(e));
  }
}

function loadSnapshot(): SecondClassSnapshot {
  if (secondClassCache !== null) {
    return secondClassCache;
  }
  if (secondClassFilePath !== '') {
    let text: string | null = null;
    try {
      if (fileIo.accessSync(secondClassFilePath)) {
        text = fileIo.readTextSync(secondClassFilePath);
      }
    } catch (e) {
      // 读取失败可能只是临时 IO 错误，保留文件等下次启动重试
      console.error('SecondClassStorage: failed to read snapshot file:', JSON.stringify(e));
    }
    if (text !== null) {
      const parsed = parseSnapshot(text);
      if (parsed !== null) {
        secondClassCache = parsed;
      } else {
        removeSnapshotFile();
      }
    }
  }
  if (secondClassCache === null) {
    secondClassCache = emptySnapshot();
  }
  return secondClassCache;
}

function flushSnapshot(): void {
  try {
    const file = fileIo.openSync(secondClassFilePath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, JSON.stringify(secondClassCache ?? emptySnapshot()));
    fileIo.closeSync(file);
  } catch (e) {
    console.error('SecondClassStorage: failed to save snapshot:', JSON.stringify(e));
  }
}

export function getSnapshot(): SecondClassSnapshot {
  return loadSnapshot();
}

export function setSnapshot(snapshot: SecondClassSnapshot): void {
  secondClassCache = snapshot;
  flushSnapshot();
}

/** 清除第二课堂快照（用于故障恢复页面） */
export function clearSecondClassData(): void {
  secondClassCache = emptySnapshot();
  flushSnapshot();
}
