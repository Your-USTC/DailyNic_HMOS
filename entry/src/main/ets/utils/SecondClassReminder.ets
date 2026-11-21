import { fileIo } from '@kit.CoreFileKit';
import { SecondClassActivity, SecondClassActivityStatus, SecondClassSnapshot } from './SecondClassStorage';

/**
 * 第二课堂未报名项目的自动筛选与提醒（设计 §7.4.4）。
 * 规则是若干子句的析取，子句是若干原子条件的合取；候选集只包含未报名且未结束的活动。
 * 已提醒集合按 activityId + ruleId 去重，写入 filesDir/secondClassReminderState.json。
 */

export interface SecondClassWeekWindow {
  /** 0=周日…6=周六，与本地 weekTranslate 口径一致 */
  weekday: number;
  /** 'HH:mm'，左闭右开 */
  start: string;
  end: string;
}

export interface SecondClassClause {
  /** 与：为空表示不限模块；匹配 SecondClassActivity.moduleKey */
  moduleKeys?: string[];
  /** 与：提醒地平线（天）；省略时，仅当配置了 weekWindows 才按默认 14 天 */
  withinDays?: number;
  /** 与：单个原子，内部语义为「命中任一窗口」 */
  weekWindows?: SecondClassWeekWindow[];
  /** 与：关键词，任一命中标题或地点即匹配（不区分大小写） */
  keywords?: string[];
  /** 与：为空表示不限状态 */
  statuses?: SecondClassActivityStatus[];
}

export interface SecondClassRule {
  id: string;
  name: string;
  enabled: boolean;
  /** 或：命中任一子句即命中 */
  clauses: SecondClassClause[];
}

export interface SecondClassHit {
  ruleId: string;
  ruleName: string;
  activity: SecondClassActivity;
}

export interface SecondClassRuleGroup {
  ruleId: string;
  ruleName: string;
  activities: SecondClassActivity[];
}

export interface SecondClassEvaluation {
  hits: SecondClassHit[];
  /** 命中的未报名项目，按活动去重并按开始时间升序 */
  activities: SecondClassActivity[];
  /** 尚未在详情页确认过的项目数量，供首页提示条与卡片角标使用 */
  unacknowledged: number;
}

export interface SecondClassTimeOption {
  id: string;
  label: string;
}

/** 提醒开关或规则变化后，首页与卡片需要重算命中集 */
export const SECOND_CLASS_REMIND_UPDATED_EVENT = 'secondClassRemindUpdated';

/** 配置了星期窗口但未指定地平线时的默认值 */
export const DEFAULT_WITHIN_DAYS = 14;

const DAY_MS = 24 * 60 * 60 * 1000;
/** 已提醒记录保留时长；活动结束或规则变化后不会无限增长 */
const ACK_TTL_MS = 30 * DAY_MS;
const MAX_ACK = 200;

interface AckRecord {
  /** activityId + '\u0000' + ruleId */
  key: string;
  at: number;
}

interface ReminderStateFile {
  rules: SecondClassRule[];
  acknowledged: AckRecord[];
}

let stateFilePath: string = '';
let stateCache: ReminderStateFile | null = null;

function emptyState(): ReminderStateFile {
  return { rules: [], acknowledged: [] };
}

export function init(context: Context, forceReload: boolean = false): void {
  stateFilePath = `${context.filesDir}/secondClassReminderState.json`;
  if (forceReload) {
    stateCache = null;
  }
  loadState();
}

function sanitizeState(parsed: ReminderStateFile): ReminderStateFile {
  const rules: SecondClassRule[] = [];
  for (let i = 0; i < parsed.rules.length; i++) {
    const rule = parsed.rules[i];
    if (rule === null || typeof rule !== 'object' || typeof rule.id !== 'string' ||
      typeof rule.name !== 'string' || !Array.isArray(rule.clauses)) {
      continue;
    }
    const clauses: SecondClassClause[] = [];
    for (let j = 0; j < rule.clauses.length; j++) {
      const clause = rule.clauses[j];
      if (clause !== null && typeof clause === 'object') {
        clauses.push(clause);
      }
    }
    rules.push({ id: rule.id, name: rule.name, enabled: rule.enabled !== false, clauses: clauses });
  }
  const acknowledged: AckRecord[] = [];
  for (let i = 0; i < parsed.acknowledged.length; i++) {
    const record = parsed.acknowledged[i];
    if (record !== null && typeof record === 'object' && typeof record.key === 'string' &&
      typeof record.at === 'number') {
      acknowledged.push({ key: record.key, at: record.at });
    }
  }
  return { rules: rules, acknowledged: acknowledged };
}

function loadState(): ReminderStateFile {
  if (stateCache !== null) {
    return stateCache;
  }
  if (stateFilePath !== '') {
    let text: string | null = null;
    try {
      if (fileIo.accessSync(stateFilePath)) {
        text = fileIo.readTextSync(stateFilePath);
      }
    } catch (e) {
      // 临时 IO 错误：保留文件，下次启动重试
      console.error('SecondClassReminder: failed to read state file:', JSON.stringify(e));
    }
    if (text !== null) {
      try {
        const parsed = JSON.parse(text) as ReminderStateFile;
        if (parsed !== null && typeof parsed === 'object' && Array.isArray(parsed.rules) &&
          Array.isArray(parsed.acknowledged)) {
          stateCache = sanitizeState(parsed);
          return stateCache;
        }
      } catch (e) {
        console.error('SecondClassReminder: state file is not valid JSON:', JSON.stringify(e));
      }
      // 损坏的状态无法修复：删除以免每次启动都重复解析失败
      try {
        fileIo.unlinkSync(stateFilePath);
      } catch (e) {
        console.error('SecondClassReminder: failed to remove corrupt state:', JSON.stringify(e));
      }
    }
  }
  stateCache = emptyState();
  return stateCache;
}

function flushState(): void {
  if (stateFilePath === '') {
    return;
  }
  try {
    const file = fileIo.openSync(stateFilePath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, JSON.stringify(stateCache ?? emptyState()));
    fileIo.closeSync(file);
  } catch (e) {
    console.error('SecondClassReminder: failed to save state:', JSON.stringify(e));
  }
}

export function getRules(): SecondClassRule[] {
  return loadState().rules;
}

/** 规则变更后清空已提醒集合，让新规则下的命中重新提示 */
export function setRules(rules: SecondClassRule[]): void {
  const state = loadState();
  state.rules = rules;
  state.acknowledged = [];
  flushState();
}

export function clearRules(): void {
  setRules([]);
}

export function clearReminderState(): void {
  stateCache = emptyState();
  flushState();
}

function parseClock(text: string): number {
  const match = /^(\d{1,2}):(\d{2})$/.exec(text);
  if (match === null) {
    return -1;
  }
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  if (hour > 23 || minute > 59) {
    return -1;
  }
  return hour * 60 + minute;
}

function moduleKeyOf(activity: SecondClassActivity): string {
  const key = activity.moduleKey;
  return key !== undefined && key !== '' ? key : activity.category;
}

/** 活动区间与某个星期时段重叠；跨度超过 24 小时的长周期活动不参与窗口匹配 */
function matchesWeekWindows(activity: SecondClassActivity, windows: SecondClassWeekWindow[],
  now: number, horizonDays: number): boolean {
  if (activity.endTime - activity.startTime > DAY_MS) {
    return false;
  }
  const horizonEnd = now + horizonDays * DAY_MS;
  const dayStart = new Date(now);
  dayStart.setHours(0, 0, 0, 0);
  for (let day = dayStart.getTime(); day <= horizonEnd; day += DAY_MS) {
    const weekday = new Date(day).getDay();
    for (let i = 0; i < windows.length; i++) {
      const window = windows[i];
      if (window.weekday !== weekday) {
        continue;
      }
      const startMinute = parseClock(window.start);
      const endMinute = parseClock(window.end);
      if (startMinute < 0 || endMinute < 0) {
        continue;
      }
      const windowStart = day + startMinute * 60000;
      let windowEnd = day + endMinute * 60000;
      if (windowEnd <= windowStart) {
        // 跨零点窗口：结束时间顺延到次日
        windowEnd += DAY_MS;
      }
      if (windowEnd <= now || windowStart > horizonEnd) {
        continue;
      }
      if (activity.startTime < windowEnd && activity.endTime > windowStart) {
        return true;
      }
    }
  }
  return false;
}

function clauseMatches(clause: SecondClassClause, activity: SecondClassActivity, now: number): boolean {
  const moduleKeys = clause.moduleKeys;
  if (moduleKeys !== undefined && moduleKeys.length > 0) {
    const key = moduleKeyOf(activity);
    let matched = false;
    for (let i = 0; i < moduleKeys.length; i++) {
      if (moduleKeys[i] === key) {
        matched = true;
        break;
      }
    }
    if (!matched) {
      return false;
    }
  }
  const keywords = clause.keywords;
  if (keywords !== undefined && keywords.length > 0) {
    const title = activity.title.toLowerCase();
    const location = activity.location.toLowerCase();
    let matched = false;
    for (let i = 0; i < keywords.length; i++) {
      const word = keywords[i].trim().toLowerCase();
      if (word !== '' && (title.includes(word) || location.includes(word))) {
        matched = true;
        break;
      }
    }
    if (!matched) {
      return false;
    }
  }
  const statuses = clause.statuses;
  if (statuses !== undefined && statuses.length > 0) {
    let matched = false;
    for (let i = 0; i < statuses.length; i++) {
      if (statuses[i] === activity.status) {
        matched = true;
        break;
      }
    }
    if (!matched) {
      return false;
    }
  }
  const windows = clause.weekWindows;
  if (windows !== undefined && windows.length > 0) {
    const horizon = clause.withinDays !== undefined && clause.withinDays > 0 ?
      clause.withinDays : DEFAULT_WITHIN_DAYS;
    return matchesWeekWindows(activity, windows, now, horizon);
  }
  if (clause.withinDays !== undefined && clause.withinDays > 0) {
    // 候选集已保证未结束，这里只要求活动在提醒地平线内开始
    return activity.startTime <= now + clause.withinDays * DAY_MS;
  }
  return true;
}

function ruleMatches(rule: SecondClassRule, activity: SecondClassActivity, now: number): boolean {
  for (let i = 0; i < rule.clauses.length; i++) {
    if (clauseMatches(rule.clauses[i], activity, now)) {
      return true;
    }
  }
  return false;
}

function ackKey(ruleId: string, activityId: string): string {
  return `${activityId}\u0000${ruleId}`;
}

/**
 * 按当前快照求值：候选集 = 未报名且未结束的活动。
 * 纯计算，不写状态；unacknowledged 用于提示条与角标。
 */
export function evaluate(snapshot: SecondClassSnapshot, now: number): SecondClassEvaluation {
  const state = loadState();
  const acknowledged: Set<string> = new Set<string>();
  for (let i = 0; i < state.acknowledged.length; i++) {
    acknowledged.add(state.acknowledged[i].key);
  }
  const hits: SecondClassHit[] = [];
  const seenHit: Set<string> = new Set<string>();
  const unacknowledged: Set<string> = new Set<string>();
  for (let r = 0; r < state.rules.length; r++) {
    const rule = state.rules[r];
    if (!rule.enabled) {
      continue;
    }
    for (let i = 0; i < snapshot.activities.length; i++) {
      const activity = snapshot.activities[i];
      if (activity.applied || activity.endTime <= now) {
        continue;
      }
      if (!ruleMatches(rule, activity, now)) {
        continue;
      }
      const key = ackKey(rule.id, activity.id);
      if (!seenHit.has(key)) {
        seenHit.add(key);
        hits.push({ ruleId: rule.id, ruleName: rule.name, activity: activity });
      }
      if (!acknowledged.has(key)) {
        unacknowledged.add(activity.id);
      }
    }
  }
  const seenActivity: Set<string> = new Set<string>();
  const activities: SecondClassActivity[] = [];
  for (let i = 0; i < hits.length; i++) {
    const activity = hits[i].activity;
    if (!seenActivity.has(activity.id)) {
      seenActivity.add(activity.id);
      activities.push(activity);
    }
  }
  activities.sort((a: SecondClassActivity, b: SecondClassActivity): number => a.startTime - b.startTime);
  return { hits: hits, activities: activities, unacknowledged: unacknowledged.size };
}

/** 按规则分组，组内活动去重并按开始时间升序 */
export function groupHits(hits: SecondClassHit[]): SecondClassRuleGroup[] {
  const groups: SecondClassRuleGroup[] = [];
  const groupIndex: Map<string, number> = new Map<string, number>();
  for (let i = 0; i < hits.length; i++) {
    const hit = hits[i];
    let at = groupIndex.get(hit.ruleId);
    if (at === undefined) {
      at = groups.length;
      groupIndex.set(hit.ruleId, at);
      const group: SecondClassRuleGroup = { ruleId: hit.ruleId, ruleName: hit.ruleName, activities: [] };
      groups.push(group);
    }
    const activities = groups[at].activities;
    let exists = false;
    for (let j = 0; j < activities.length; j++) {
      if (activities[j].id === hit.activity.id) {
        exists = true;
        break;
      }
    }
    if (!exists) {
      activities.push(hit.activity);
    }
  }
  for (let i = 0; i < groups.length; i++) {
    groups[i].activities.sort((a: SecondClassActivity, b: SecondClassActivity): number => a.startTime - b.startTime);
  }
  return groups;
}

/** 记录已提醒项；再次冷启动时不再计入未确认数量 */
export function acknowledge(hits: SecondClassHit[], now: number): void {
  if (hits.length === 0) {
    return;
  }
  const state = loadState();
  const existing: Set<string> = new Set<string>();
  for (let i = 0; i < state.acknowledged.length; i++) {
    existing.add(state.acknowledged[i].key);
  }
  for (let i = 0; i < hits.length; i++) {
    const key = ackKey(hits[i].ruleId, hits[i].activity.id);
    if (!existing.has(key)) {
      existing.add(key);
      state.acknowledged.push({ key: key, at: now });
    }
  }
  let kept: AckRecord[] = [];
  for (let i = 0; i < state.acknowledged.length; i++) {
    if (state.acknowledged[i].at >= now - ACK_TTL_MS) {
      kept.push(state.acknowledged[i]);
    }
  }
  if (kept.length > MAX_ACK) {
    kept = kept.slice(kept.length - MAX_ACK);
  }
  state.acknowledged = kept;
  flushState();
}

export const TIME_OPTION_ANY = 'any';
export const TIME_OPTION_WEEKDAY_EVENING = 'weekday-evening';
export const TIME_OPTION_WEEKEND_DAY = 'weekend-day';
export const TIME_OPTION_CUSTOM = 'custom';

const WEEKDAY_LABELS: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

let ruleSeq: number = 0;

/** 关键词按空白、英文/中文逗号、顿号、分号切分并去重，保留用户原始大小写用于展示 */
export function parseKeywords(text: string): string[] {
  const parts = text.split(/[\s,，、;；]+/);
  const keywords: string[] = [];
  const seen: Set<string> = new Set<string>();
  for (let i = 0; i < parts.length; i++) {
    const word = parts[i].trim();
    if (word === '') {
      continue;
    }
    const lower = word.toLowerCase();
    if (!seen.has(lower)) {
      seen.add(lower);
      keywords.push(word);
    }
  }
  return keywords;
}

export function createRule(name: string, clause: SecondClassClause): SecondClassRule {
  ruleSeq += 1;
  return { id: `rule-${Date.now().toString(36)}-${ruleSeq}`, name: name, enabled: true, clauses: [clause] };
}

export function weekdayEveningWindows(): SecondClassWeekWindow[] {
  const windows: SecondClassWeekWindow[] = [];
  for (let weekday = 1; weekday <= 5; weekday++) {
    windows.push({ weekday: weekday, start: '18:00', end: '22:00' });
  }
  return windows;
}

export function weekendDayWindows(): SecondClassWeekWindow[] {
  return [
    { weekday: 6, start: '08:00', end: '18:00' },
    { weekday: 0, start: '08:00', end: '18:00' }
  ];
}

export function timeOptions(): SecondClassTimeOption[] {
  return [
    { id: TIME_OPTION_ANY, label: '不限时间' },
    { id: 'within-3', label: '3 天内开始' },
    { id: 'within-7', label: '7 天内开始' },
    { id: 'within-14', label: '14 天内开始' },
    { id: 'within-30', label: '30 天内开始' },
    { id: TIME_OPTION_WEEKDAY_EVENING, label: '工作日晚上 18:00–22:00' },
    { id: TIME_OPTION_WEEKEND_DAY, label: '周末白天 08:00–18:00' },
    { id: TIME_OPTION_CUSTOM, label: '自定义星期时段' }
  ];
}

export function withinDaysOfOption(optionId: string): number {
  const match = /^within-(\d+)$/.exec(optionId);
  if (match === null) {
    return 0;
  }
  const days = Number(match[1]);
  return days > 0 ? days : 0;
}

export function timeOptionLabel(optionId: string): string {
  const options = timeOptions();
  for (let i = 0; i < options.length; i++) {
    if (options[i].id === optionId) {
      return options[i].label;
    }
  }
  const days = withinDaysOfOption(optionId);
  return days > 0 ? `${days} 天内开始` : '不限时间';
}

export function windowsOfOption(optionId: string): SecondClassWeekWindow[] {
  if (optionId === TIME_OPTION_WEEKDAY_EVENING) {
    return weekdayEveningWindows();
  }
  if (optionId === TIME_OPTION_WEEKEND_DAY) {
    return weekendDayWindows();
  }
  return [];
}

function sameWindows(left: SecondClassWeekWindow[], right: SecondClassWeekWindow[]): boolean {
  if (left.length !== right.length) {
    return false;
  }
  for (let i = 0; i < left.length; i++) {
    let found = false;
    for (let j = 0; j < right.length; j++) {
      if (left[i].weekday === right[j].weekday && left[i].start === right[j].start &&
        left[i].end === right[j].end) {
        found = true;
        break;
      }
    }
    if (!found) {
      return false;
    }
  }
  return true;
}

export function timeOptionOfClause(clause: SecondClassClause): string {
  const windows = clause.weekWindows;
  if (windows !== undefined && windows.length > 0) {
    if (sameWindows(windows, weekdayEveningWindows())) {
      return TIME_OPTION_WEEKDAY_EVENING;
    }
    if (sameWindows(windows, weekendDayWindows())) {
      return TIME_OPTION_WEEKEND_DAY;
    }
    return TIME_OPTION_CUSTOM;
  }
  const days = clause.withinDays;
  if (days !== undefined && days > 0) {
    return `within-${days}`;
  }
  return TIME_OPTION_ANY;
}

interface WindowGroup {
  start: string;
  end: string;
  weekdays: number[];
}

/** 星期窗口的可读描述；命中内置预设时用简称 */
export function describeWeekWindows(windows: SecondClassWeekWindow[]): string {
  if (sameWindows(windows, weekdayEveningWindows())) {
    return '工作日晚上';
  }
  if (sameWindows(windows, weekendDayWindows())) {
    return '周末白天';
  }
  const groups: WindowGroup[] = [];
  for (let i = 0; i < windows.length; i++) {
    const window = windows[i];
    let group: WindowGroup | null = null;
    for (let j = 0; j < groups.length; j++) {
      if (groups[j].start === window.start && groups[j].end === window.end) {
        group = groups[j];
        break;
      }
    }
    if (group === null) {
      group = { start: window.start, end: window.end, weekdays: [] };
      groups.push(group);
    }
    group.weekdays.push(window.weekday);
  }
  const parts: string[] = [];
  for (let i = 0; i < groups.length; i++) {
    const group = groups[i];
    group.weekdays.sort((a: number, b: number): number => a - b);
    const labels: string[] = [];
    for (let j = 0; j < group.weekdays.length; j++) {
      const weekday = group.weekdays[j];
      labels.push(weekday >= 0 && weekday <= 6 ? WEEKDAY_LABELS[weekday] : `${weekday}`);
    }
    parts.push(`${labels.join('、')} ${group.start}–${group.end}`);
  }
  return parts.join('；');
}

/** 时间条件的可读描述，用于规则名与设置页摘要 */
export function describeTime(clause: SecondClassClause): string {
  const parts: string[] = [];
  const days = clause.withinDays;
  if (days !== undefined && days > 0) {
    parts.push(`${days} 天内开始`);
  }
  const windows = clause.weekWindows;
  if (windows !== undefined && windows.length > 0) {
    parts.push(describeWeekWindows(windows));
  }
  return parts.length > 0 ? parts.join('，') : '不限时间';
}
