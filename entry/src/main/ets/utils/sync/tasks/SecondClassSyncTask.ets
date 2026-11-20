import { rcp } from '@kit.RemoteCommunicationKit';
import * as SecondClassStorage from '../../SecondClassStorage';
import {
  SecondClassActivity, SecondClassModule, SecondClassSnapshot
} from '../../SecondClassStorage';
import { normalizeWhitespace } from '../parsers/HtmlTable';
import { SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncResult, SyncTask } from '../SyncTypes';

const PAGE_SIZE = 100;
/** 防御性上限：接口 total 异常时不无限翻页 */
const MAX_PAGES = 20;
/** 学时审核通过 / 已结项，计入已获学时 */
const TERMINAL_STATUS_HOUR_APPROVED = 34;
const TERMINAL_STATUS_FINISHED = 40;

interface YoungModuleItem {
  value?: string;
  text?: string;
}

interface YoungModuleEnvelope {
  success?: boolean;
  message?: string;
  result?: YoungModuleItem[];
}

interface YoungParticipateRecord {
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

interface YoungPageResult {
  records?: YoungParticipateRecord[];
  total?: number | string;
}

interface YoungPageEnvelope {
  success?: boolean;
  message?: string;
  result?: YoungPageResult;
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

function activityStatus(record: YoungParticipateRecord, itemStatus: number): SecondClassStorage.SecondClassActivityStatus {
  if (itemStatus === TERMINAL_STATUS_HOUR_APPROVED || itemStatus === TERMINAL_STATUS_FINISHED) {
    return 'finished';
  }
  if (toNumber(record.booleanRegistration, 0) === 1) {
    return 'registered';
  }
  return 'other';
}

function parseModuleEnvelope(response: rcp.Response): YoungModuleEnvelope {
  if (response.statusCode !== 200) {
    throw new SyncError(SyncErrorKind.Network, `第二课堂模块字典返回 ${response.statusCode}`);
  }
  let envelope: YoungModuleEnvelope;
  try {
    envelope = JSON.parse(responseText(response)) as YoungModuleEnvelope;
  } catch (error) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂模块字典解析失败');
  }
  if (envelope.success !== true) {
    throw new SyncError(SyncErrorKind.Session, envelope.message ?? '第二课堂模块字典请求失败');
  }
  return envelope;
}

function parsePageEnvelope(response: rcp.Response): YoungPageEnvelope {
  if (response.statusCode !== 200) {
    throw new SyncError(SyncErrorKind.Network, `第二课堂列表返回 ${response.statusCode}`);
  }
  let envelope: YoungPageEnvelope;
  try {
    envelope = JSON.parse(responseText(response)) as YoungPageEnvelope;
  } catch (error) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂列表解析失败');
  }
  if (envelope.success !== true) {
    throw new SyncError(SyncErrorKind.Session, envelope.message ?? '第二课堂列表请求失败');
  }
  return envelope;
}

async function fetchModules(ctx: SyncContext): Promise<YoungModuleItem[]> {
  const response = await ctx.session.youngGet('sys/dict/getDictItems/item_module', {});
  const modules = parseModuleEnvelope(response).result;
  if (modules === undefined || !Array.isArray(modules) || modules.length === 0) {
    throw new SyncError(SyncErrorKind.Protocol, '第二课堂模块字典为空');
  }
  return modules;
}

async function fetchParticipated(ctx: SyncContext): Promise<YoungParticipateRecord[]> {
  const all: YoungParticipateRecord[] = [];
  let declaredTotal = 0;
  for (let page = 1; page <= MAX_PAGES; page++) {
    if (ctx.isCancelled()) {
      throw new SyncError(SyncErrorKind.Cancelled, '同步已取消');
    }
    const response = await ctx.session.youngGet('item/scParticipateItem/list', {
      'pageNo': String(page),
      'pageSize': String(PAGE_SIZE)
    });
    const result = parsePageEnvelope(response).result;
    if (page === 1) {
      if (result === undefined || (result.records !== undefined && !Array.isArray(result.records))) {
        throw new SyncError(SyncErrorKind.Protocol, '第二课堂列表结构已变化');
      }
      declaredTotal = toNumber(result.total, 0);
    }
    const records = result !== undefined && Array.isArray(result.records) ? result.records : [];
    if (records.length === 0) {
      break;
    }
    for (let i = 0; i < records.length; i++) {
      all.push(records[i]);
    }
    const total = result !== undefined ? toNumber(result.total, all.length) : all.length;
    if (all.length >= total || records.length < PAGE_SIZE) {
      break;
    }
  }
  if (declaredTotal > 0 && all.length === 0) {
    throw new SyncError(SyncErrorKind.Protocol, `第二课堂列表 total=${declaredTotal} 但未取到记录`);
  }
  return all;
}

/**
 * 模块以字典项为骨架，再用参与列表补齐已获学时；activities 只保留尚未结束的活动。
 * 模块“要求学时”接口未确认，required 保持 undefined。
 */
function buildSnapshot(modules: YoungModuleItem[], records: YoungParticipateRecord[],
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
    const terminal = itemStatus === TERMINAL_STATUS_HOUR_APPROVED || itemStatus === TERMINAL_STATUS_FINISHED;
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

function moduleChanges(current: SecondClassModule[], next: SecondClassModule[]): number {
  const currentMap: Map<string, SecondClassModule> = new Map<string, SecondClassModule>();
  for (let i = 0; i < current.length; i++) {
    currentMap.set(current[i].key, current[i]);
  }
  let changed = 0;
  for (let i = 0; i < next.length; i++) {
    const module = next[i];
    const prev = currentMap.get(module.key);
    if (prev === undefined) {
      changed++;
      continue;
    }
    currentMap.delete(module.key);
    if (prev.earned !== module.earned || prev.name !== module.name || prev.required !== module.required) {
      changed++;
    }
  }
  return changed + currentMap.size;
}

function activityChanges(current: SecondClassActivity[], next: SecondClassActivity[]): number {
  const currentMap: Map<string, SecondClassActivity> = new Map<string, SecondClassActivity>();
  for (let i = 0; i < current.length; i++) {
    currentMap.set(current[i].id, current[i]);
  }
  let changed = 0;
  for (let i = 0; i < next.length; i++) {
    const activity = next[i];
    const prev = currentMap.get(activity.id);
    if (prev === undefined) {
      changed++;
      continue;
    }
    currentMap.delete(activity.id);
    if (JSON.stringify(prev) !== JSON.stringify(activity)) {
      changed++;
    }
  }
  return changed + currentMap.size;
}

class SecondClassSyncTask implements SyncTask<SecondClassSnapshot> {
  readonly id = 'secondClass';
  readonly service = 'young';

  async fetch(ctx: SyncContext): Promise<SecondClassSnapshot> {
    if (!ctx.session.hasStoredCredentials() && !ctx.session.hasTgc()) {
      throw new SyncError(SyncErrorKind.NeedLogin, '未设置统一身份认证账号');
    }
    const modules = await fetchModules(ctx);
    const records = await fetchParticipated(ctx);
    const now = ctx.now > 0 ? ctx.now : Date.now();
    return buildSnapshot(modules, records, now);
  }

  apply(raw: SecondClassSnapshot): SyncResult {
    const current = SecondClassStorage.getSnapshot();
    const changed = moduleChanges(current.modules, raw.modules) + activityChanges(current.activities, raw.activities);
    const totalsChanged = current.totalEarned !== raw.totalEarned || current.totalRequired !== raw.totalRequired;
    if (changed === 0 && !totalsChanged) {
      return { changed: 0, detail: '第二课堂快照无变化' };
    }
    SecondClassStorage.setSnapshot(raw);
    return {
      changed: changed > 0 ? changed : 1,
      detail: `已获 ${raw.totalEarned} 学时，活动 ${raw.activities.length} 项`
    };
  }
}

export default new SecondClassSyncTask();
