import {
  SecondClassActivity, SecondClassActivityStatus, SecondClassModule, SecondClassSnapshot
} from '../../SecondClassStorage';
import { SyncError, SyncErrorKind } from '../CasSession';
import { normalizeWhitespace } from './HtmlTable';

/** 学时审核通过 / 已结项，计入已获学时（pyustc Status 34/40） */
const TERMINAL_STATUS_HOUR_APPROVED = 34;
const TERMINAL_STATUS_FINISHED = 40;

export interface YoungModuleItem {
  value?: string;
  text?: string;
}

export interface YoungParticipateRecord {
  id?: string | number;
  itemName?: string;
  itemStatus?: number | string;
  st?: string;
  et?: string;
  validHour?: number | string;
  booleanRegistration?: number | string;
  module?: string;
  moduleName?: string;
  address?: string;
  itemPlace?: string;
  place?: string;
  placeName?: string;
}

interface YoungModuleEnvelope {
  success?: boolean;
  message?: string;
  result?: YoungModuleItem[];
}

interface YoungPageResult {
  records?: YoungParticipateRecord[];
  total?: number | string;
}

interface YoungPageEnvelope {
  success?: boolean;
  message?: string;
  result?: YoungPageResult;
}

/** 一页参与记录：records 可能为空，total 是后端声明的总数 */
export interface YoungParticipatePage {
  records: YoungParticipateRecord[];
  total: number;
}

function clean(value: string | undefined): string {
  return normalizeWhitespace(value ?? '');
}

function toNumber(value: number | string | undefined, fallback: number): number {
  if (typeof value === 'number') {
    return Number.isFinite(value) ? value : fallback;
  }
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : fallback;
  }
  return fallback;
}

/** 后端时间格式 "yyyy-MM-dd HH:mm:ss" */
function parseBackendTime(value: string | undefined): number {
  if (value === undefined) {
    return 0;
  }
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?/.exec(value);
  if (match === null) {
    return 0;
  }
  const seconds = match[6] === undefined ? 0 : Number(match[6]);
  return new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]),
    Number(match[4]), Number(match[5]), seconds).getTime();
}

function activityLocation(record: YoungParticipateRecord): string {
  const candidates: (string | undefined)[] = [record.address, record.itemPlace, record.place, record.placeName];
  for (let i = 0; i < candidates.length; i++) {
    const value = clean(candidates[i]);
    if (value !== '') {
      return value;
    }
  }
  return '';
}

function isTerminalStatus(itemStatus: number): boolean {
  return itemStatus === TERMINAL_STATUS_HOUR_APPROVED || itemStatus === TERMINAL_STATUS_FINISHED;
}

function activityStatus(record: YoungParticipateRecord, itemStatus: number): SecondClassActivityStatus {
  if (isTerminalStatus(itemStatus)) {
    return 'finished';
  }
  if (toNumber(record.booleanRegistration, 0) === 1) {
    return 'registered';
  }
  return 'other';
}

/** 解析模块字典 `sys/dict/getDictItems/item_module`；结构不符或为空按协议错误抛出 */
export function parseModuleItems(text: string): YoungModuleItem[] {
  let envelope: YoungModuleEnvelope;
  try {
    envelope = JSON.parse(text) as YoungModuleEnvelope;
  } catch (error) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂模块字典解析失败');
  }
  if (envelope.success !== true) {
    throw new SyncError(SyncErrorKind.Session, envelope.message ?? '第二课堂模块字典请求失败');
  }
  const modules = envelope.result;
  if (modules === undefined || !Array.isArray(modules) || modules.length === 0) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂模块字典为空');
  }
  return modules;
}

/** 解析参与记录分页；success=false 视为登录态失效 */
export function parseParticipatePage(text: string): YoungParticipatePage {
  let envelope: YoungPageEnvelope;
  try {
    envelope = JSON.parse(text) as YoungPageEnvelope;
  } catch (error) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂列表解析失败');
  }
  if (envelope.success !== true) {
    throw new SyncError(SyncErrorKind.Session, envelope.message ?? '第二课堂列表请求失败');
  }
  const result = envelope.result;
  if (result === undefined) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂列表结构已变化');
  }
  if (result.records !== undefined && !Array.isArray(result.records)) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂列表结构已变化');
  }
  const records = result.records === undefined ? [] : result.records;
  return { records: records, total: toNumber(result.total, 0) };
}

/**
 * 模块以字典项为骨架，再用参与列表补齐已获学时；activities 只保留尚未结束的活动。
 * 模块“要求学时”接口未确认，required 保持 undefined。
 */
export function buildSecondClassSnapshot(modules: YoungModuleItem[], records: YoungParticipateRecord[],
  now: number): SecondClassSnapshot {
  const moduleMap: Map<string, SecondClassModule> = new Map<string, SecondClassModule>();
  const moduleOrder: string[] = [];
  const ensureModule = (key: string, name: string): SecondClassModule => {
    let module = moduleMap.get(key);
    if (module === undefined) {
      module = { key: key, name: name !== '' ? name : key, earned: 0 };
      moduleMap.set(key, module);
      moduleOrder.push(key);
    } else if (module.name === '' && name !== '') {
      module.name = name;
    }
    return module;
  };
  for (let i = 0; i < modules.length; i++) {
    const value = clean(modules[i].value);
    const text = clean(modules[i].text);
    const key = value !== '' ? value : text;
    if (key !== '') {
      ensureModule(key, text);
    }
  }
  let totalEarned = 0;
  const activities: SecondClassActivity[] = [];
  for (let i = 0; i < records.length; i++) {
    const record = records[i];
    const moduleKey = clean(record.module);
    const moduleName = clean(record.moduleName);
    const key = moduleKey !== '' ? moduleKey : moduleName;
    const itemStatus = toNumber(record.itemStatus, -1);
    const validHour = toNumber(record.validHour, 0);
    const terminal = isTerminalStatus(itemStatus);
    if (key !== '') {
      const module = ensureModule(key, moduleName);
      if (terminal) {
        module.earned += validHour;
      }
    }
    if (terminal) {
      totalEarned += validHour;
    }
    const startTime = parseBackendTime(record.st);
    const endTime = parseBackendTime(record.et);
    const title = clean(record.itemName);
    if (endTime > 0 && endTime >= now && startTime > 0 && title !== '') {
      activities.push({
        id: String(record.id ?? `${startTime}-${title}`),
        title: title,
        category: moduleName,
        // 规则筛选按稳定键匹配，不能只看展示名
        moduleKey: moduleKey !== '' ? moduleKey : undefined,
        credit: validHour,
        startTime: startTime,
        endTime: endTime,
        location: activityLocation(record),
        status: activityStatus(record, itemStatus)
      });
    }
  }
  activities.sort((a: SecondClassActivity, b: SecondClassActivity): number => a.startTime - b.startTime);
  const resultModules: SecondClassModule[] = [];
  for (let i = 0; i < moduleOrder.length; i++) {
    const module = moduleMap.get(moduleOrder[i]);
    if (module !== undefined) {
      resultModules.push(module);
    }
  }
  return {
    fetchedAt: now,
    totalEarned: totalEarned,
    modules: resultModules,
    activities: activities
  };
}
