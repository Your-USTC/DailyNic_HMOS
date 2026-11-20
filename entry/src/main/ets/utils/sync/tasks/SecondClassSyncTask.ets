import * as SecondClassStorage from '../../SecondClassStorage';
import { SecondClassActivity, SecondClassModule, SecondClassSnapshot } from '../../SecondClassStorage';
import { SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncResult, SyncTask } from '../SyncTypes';
import {
  buildSecondClassSnapshot, parseModuleItems, parseParticipatePage, YoungModuleItem, YoungParticipateRecord
} from '../parsers/SecondClassParser';

const PAGE_SIZE = 100;
/** 防御性上限：接口 total 异常时不无限翻页 */
const MAX_PAGES = 20;

async function fetchModules(ctx: SyncContext): Promise<YoungModuleItem[]> {
  const response = await ctx.session.youngGet('sys/dict/getDictItems/item_module', {});
  if (response.statusCode !== 200) {
    throw new SyncError(SyncErrorKind.Network, `第二课堂模块字典返回 ${response.statusCode}`);
  }
  return parseModuleItems(responseText(response));
}

async function fetchParticipated(ctx: SyncContext): Promise<YoungParticipateRecord[]> {
  const all: YoungParticipateRecord[] = [];
  let declaredTotal = 0;
  for (let pageNo = 1; pageNo <= MAX_PAGES; pageNo++) {
    if (ctx.isCancelled()) {
      throw new SyncError(SyncErrorKind.Cancelled, '同步已取消');
    }
    const response = await ctx.session.youngGet('item/scParticipateItem/list', {
      'pageNo': String(pageNo),
      'pageSize': String(PAGE_SIZE)
    });
    if (response.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Network, `第二课堂列表返回 ${response.statusCode}`);
    }
    const page = parseParticipatePage(responseText(response));
    if (pageNo === 1) {
      declaredTotal = page.total;
    }
    if (page.records.length === 0) {
      break;
    }
    for (let i = 0; i < page.records.length; i++) {
      all.push(page.records[i]);
    }
    const total = page.total > 0 ? page.total : all.length;
    if (all.length >= total || page.records.length < PAGE_SIZE) {
      break;
    }
  }
  if (declaredTotal > 0 && all.length === 0) {
    throw new SyncError(SyncErrorKind.Protocol, `第二课堂列表 total=${declaredTotal} 但未取到记录`);
  }
  return all;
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
    return buildSecondClassSnapshot(modules, records, now);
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
