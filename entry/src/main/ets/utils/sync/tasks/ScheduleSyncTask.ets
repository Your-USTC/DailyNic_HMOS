import { rcp } from '@kit.RemoteCommunicationKit';

import { classAttribute, COVER_MODE, semesterAttribute } from '../../../constants/ScheduleSources';
import ScheduleManager, { areClassAttributesEqual } from '../../Classes/ScheduleManager';
import * as ScheduleStorage from '../../ScheduleStorage';
import UnifiedPreferences, { AUTO_SYNC_SEMESTER_KEY } from '../../UnifyPreference';
import { EAMS_ORIGIN, SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncResult, SyncTask } from '../SyncTypes';
import { htmlToText, lastPathSegment } from '../parsers/HtmlTable';

const COURSE_TABLE_URL = `${EAMS_ORIGIN}/for-std/course-table`;
const DAY_MS = 24 * 60 * 60 * 1000;
/** 远程开始日期与本地 beginTime 的允许误差 */
const START_DATE_TOLERANCE_MS = 14 * DAY_MS;
/** 学期开始时间早于该窗口视为异常页面（防止把历史页面当成本学期写入） */
const STALE_SEMESTER_MS = 365 * DAY_MS;

interface EamsTeacherVm {
  person?: EamsTeacherPerson;
}

interface EamsTeacherPerson {
  nameZh?: string;
}

interface EamsActivity {
  lessonCode?: string;
  courseName?: string;
  weekday?: number;
  startUnit?: number;
  endUnit?: number;
  room?: string | null;
  customPlace?: string | null;
  building?: string | null;
  weeksArray?: number[];
  weeksStr?: string;
  credits?: number | string | null;
  teacherDeepVms?: EamsTeacherVm[];
}

interface EamsStudentTableVm {
  activities?: EamsActivity[];
}

interface EamsPrintData {
  studentTableVm?: EamsStudentTableVm;
}

/** 课表页内嵌的学期记录（JSON 里同时有 nameZh 与 name） */
interface EmbeddedSemester {
  id?: number | string;
  name?: string;
  nameZh?: string;
  startDate?: string;
}

/** 远程当前学期信息，仅用于与用户指定的目标学期做一次校验 */
export interface RemoteSemester {
  id: string;
  name: string;
  startDate: number;
}

export type ScheduleSyncStatus = 'ok' | 'skipped' | 'mismatch';

export interface ScheduleSyncRaw {
  status: ScheduleSyncStatus;
  /** 用户指定的目标学期（createTime），apply 时再次按它定位 */
  targetCreateTime: number;
  reason: string;
  remoteName: string;
  remoteStartDate: number;
  courses: classAttribute[];
}

interface NameGroup {
  local: classAttribute[];
  remote: classAttribute[];
}

interface ParsedSemesterPage {
  studentId: string;
  semesters: EmbeddedSemester[];
  currentId: string;
  currentName: string;
}

function toInt(value: number | string | null | undefined, fallback: number): number {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return Math.floor(value);
  }
  if (typeof value === 'string') {
    const parsed = parseInt(value, 10);
    return Number.isNaN(parsed) ? fallback : parsed;
  }
  return fallback;
}

function textOf(value: string | null | undefined): string {
  return typeof value === 'string' ? value.trim() : '';
}

function parseDateOnly(value: string): number {
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(value);
  if (match === null) {
    return 0;
  }
  return new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3])).getTime();
}

/** 教务的 weeksStr 是 "3-5,7-18"；仅在缺 weeksArray 时兜底 */
function parseWeeksStr(value: string): number[] {
  const weeks: number[] = [];
  const parts = value.replace(/[^0-9,-]/g, '').split(',');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === '') {
      continue;
    }
    const dash = parts[i].indexOf('-');
    if (dash > 0) {
      const start = parseInt(parts[i].substring(0, dash), 10);
      const end = parseInt(parts[i].substring(dash + 1), 10);
      if (Number.isNaN(start) || Number.isNaN(end) || end < start) {
        continue;
      }
      for (let week = start; week <= end; week++) {
        weeks.push(week);
      }
    } else {
      const week = parseInt(parts[i], 10);
      if (!Number.isNaN(week)) {
        weeks.push(week);
      }
    }
  }
  return weeks;
}

function expandRange(start: number, end: number): number[] {
  const result: number[] = [];
  for (let unit = start; unit <= end; unit++) {
    result.push(unit);
  }
  return result;
}

function formatCredits(value: number | string | null | undefined): string {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return String(value);
  }
  if (typeof value === 'string' && value.trim() !== '') {
    return value.trim();
  }
  return '0';
}

function joinTeachers(teachers: EamsTeacherVm[] | undefined): string {
  if (teachers === undefined || teachers.length === 0) {
    return '';
  }
  const names: string[] = [];
  for (let i = 0; i < teachers.length; i++) {
    const name = textOf(teachers[i].person?.nameZh);
    if (name !== '') {
      names.push(name);
    }
  }
  return names.join(', ');
}

/**
 * room 优先；纯教室号（如 2621 / 3B102）补上楼名，实验室名等已含地点的直接使用。
 * room 为空时依次退回 customPlace、building。
 */
function buildLocation(activity: EamsActivity): string {
  const room = textOf(activity.room);
  const customPlace = textOf(activity.customPlace);
  const building = textOf(activity.building);
  if (room !== '') {
    if (building !== '' && room.indexOf(building) < 0 && /^[0-9A-Za-z-]+$/.test(room)) {
      return `${building}${room}`;
    }
    return room;
  }
  if (customPlace !== '') {
    return customPlace;
  }
  return building;
}

function mapActivity(activity: EamsActivity): classAttribute | null {
  const name = textOf(activity.courseName);
  const lessonCode = textOf(activity.lessonCode);
  if (name === '' || lessonCode === '') {
    return null;
  }
  let weeks: number[] = [];
  if (activity.weeksArray !== undefined && activity.weeksArray.length > 0) {
    weeks = activity.weeksArray.slice();
  } else {
    weeks = parseWeeksStr(textOf(activity.weeksStr));
  }
  if (weeks.length === 0) {
    return null;
  }
  weeks.sort((a: number, b: number): number => a - b);
  const weekday = toInt(activity.weekday, 0);
  const startUnit = toInt(activity.startUnit, 0);
  const endUnit = toInt(activity.endUnit, startUnit);
  if (weekday < 1 || weekday > 7 || startUnit <= 0 || endUnit < startUnit) {
    return null;
  }
  const credits = formatCredits(activity.credits);
  return {
    name: name,
    teacher: joinTeachers(activity.teacherDeepVms),
    weekOfTerm: weeks,
    timeSpan: expandRange(startUnit, endUnit),
    // 教务 1=周一…7=周日，本地 0=周日；与 DOM 路径的 (d+1)%7 不同
    dayOfWeek: weekday % 7,
    location: buildLocation(activity),
    id: `${lessonCode} [${credits}]`,
    color: '',
    priority: 5,
    credits: credits
  };
}

/**
 * 解码内嵌单引号字面量的转义：还原 \\ \' \"，其余 \X（如 \u5E74）原样留给 JSON.parse。
 * 单遍扫描，避免链路式 replace 时前一步把后一步的前缀反斜杠吃掉。
 */
function unescapeJsonLiteral(text: string): string {
  return text.replace(/\\([\s\S])/g, (match: string, escaped: string): string => {
    if (escaped === '\\' || escaped === '\'' || escaped === '"') {
      return escaped;
    }
    return match;
  });
}

/** 解析课表页内嵌 `var semesters = JSON.parse('[{\"id\":461,...}]');` */
function parseEmbeddedSemesters(html: string): EmbeddedSemester[] {
  const match = /var\s+semesters\s*=\s*JSON\.parse\(\s*'([\s\S]*?)'\s*\)/.exec(html);
  if (match === null) {
    return [];
  }
  const jsonText = unescapeJsonLiteral(match[1]);
  try {
    const parsed = JSON.parse(jsonText) as EmbeddedSemester[];
    return Array.isArray(parsed) ? parsed : [];
  } catch (error) {
    return [];
  }
}

function findEmbeddedSemester(list: EmbeddedSemester[], id: string): EmbeddedSemester | null {
  for (let i = 0; i < list.length; i++) {
    if (String(list[i].id ?? '') === id) {
      return list[i];
    }
  }
  return null;
}

/** 取当前选中学期的 id 与名称 */
function parseSelectedSemester(html: string): string[] {
  const optionPattern = /<option([^>]*)>([\s\S]*?)<\/option>/gi;
  let match = optionPattern.exec(html);
  while (match !== null) {
    const attributes = match[1];
    if (attributes.indexOf('selected') >= 0) {
      const valueMatch = /value\s*=\s*["']([^"']+)["']/.exec(attributes);
      if (valueMatch !== null) {
        return [valueMatch[1].trim(), htmlToText(match[2])];
      }
    }
    match = optionPattern.exec(html);
  }
  return [];
}

function parseSemesterPage(html: string, effectiveUrl: string): ParsedSemesterPage | null {
  const semesters = parseEmbeddedSemesters(html);
  const selected = parseSelectedSemester(html);
  if (selected.length < 2 || selected[0] === '') {
    return null;
  }
  const currentId = selected[0];
  const record = findEmbeddedSemester(semesters, currentId);
  let currentName = selected[1];
  if (record !== null) {
    const embeddedName = textOf(record.name);
    const embeddedNameZh = textOf(record.nameZh);
    if (embeddedName !== '') {
      currentName = embeddedName;
    } else if (embeddedNameZh !== '') {
      currentName = embeddedNameZh;
    }
  }
  // studentId 优先取最终 URL 末段，页面里通常还有 /for-std/course-table/info/{id}
  let studentId = lastPathSegment(effectiveUrl);
  if (!/^\d+$/.test(studentId)) {
    const idMatch = /\/for-std\/course-table\/info\/(\d+)/.exec(html);
    studentId = idMatch === null ? '' : idMatch[1];
  }
  if (!/^\d+$/.test(studentId)) {
    return null;
  }
  return {
    studentId: studentId,
    semesters: semesters,
    currentId: currentId,
    currentName: currentName
  };
}

function effectiveUrlOf(response: rcp.Response): string {
  return response.effectiveUrl !== undefined
    ? response.effectiveUrl.toString()
    : response.request.url.toString();
}

/** 会话中途失效时教务会把请求重定向到 CAS 登录页 */
function isLoginPage(effectiveUrl: string): boolean {
  return effectiveUrl.indexOf('/cas/login') >= 0;
}

function findTargetSemester(createTime: number): semesterAttribute | null {
  const semesters = ScheduleStorage.getSemesters();
  for (let i = 0; i < semesters.length; i++) {
    if (semesters[i].createTime === createTime) {
      return semesters[i];
    }
  }
  return null;
}

function findManagerIndex(createTime: number): number {
  let semesters = ScheduleManager.semesters;
  if (semesters.length === 0) {
    ScheduleManager.init();
    semesters = ScheduleManager.semesters;
  }
  for (let i = 0; i < semesters.length; i++) {
    if (semesters[i].createTime === createTime) {
      return i;
    }
  }
  return -1;
}

/**
 * 与 COVER_DUPLICATE 语义对齐的差异计算：
 * 远程课程必须能在本地找到等价项；本地同名但远程已没有的课程会被覆盖，计入变化；
 * 本地独有的课程名会被保留，不计入变化。
 */
function countScheduleChanges(local: classAttribute[], remote: classAttribute[]): number {
  const groups: Map<string, NameGroup> = new Map<string, NameGroup>();
  const ensureGroup = (name: string): NameGroup => {
    let group = groups.get(name);
    if (group === undefined) {
      group = { local: [], remote: [] };
      groups.set(name, group);
    }
    return group;
  };
  for (let i = 0; i < local.length; i++) {
    ensureGroup(local[i].name).local.push(local[i]);
  }
  for (let i = 0; i < remote.length; i++) {
    ensureGroup(remote[i].name).remote.push(remote[i]);
  }
  let changed = 0;
  groups.forEach((group: NameGroup): void => {
    if (group.remote.length === 0) {
      return;
    }
    if (group.local.length === 0) {
      changed += group.remote.length;
      return;
    }
    const used: boolean[] = [];
    for (let i = 0; i < group.local.length; i++) {
      used.push(false);
    }
    let matchedLocal = 0;
    let unmatchedRemote = 0;
    for (let i = 0; i < group.remote.length; i++) {
      let found = false;
      for (let j = 0; j < group.local.length; j++) {
        if (!used[j] && areClassAttributesEqual(group.local[j], group.remote[i], false)) {
          used[j] = true;
          found = true;
          matchedLocal++;
          break;
        }
      }
      if (!found) {
        unmatchedRemote++;
      }
    }
    // 同名但属性变化（换教室/教师等）时，远程未匹配项与本地被覆盖项是同一门课，
    // 取两边较大值，避免一门课被计成“新增 + 覆盖”两条
    changed += Math.max(unmatchedRemote, group.local.length - matchedLocal);
  });
  return changed;
}

class ScheduleSyncTask implements SyncTask<ScheduleSyncRaw> {
  readonly id = 'schedule';
  readonly service = 'eams';

  async fetch(ctx: SyncContext): Promise<ScheduleSyncRaw> {
    const targetCreateTime = UnifiedPreferences.getNumberSync(AUTO_SYNC_SEMESTER_KEY, 0);
    if (targetCreateTime <= 0) {
      return this.result('skipped', 0, '未指定自动更新的目标学期');
    }
    const target = findTargetSemester(targetCreateTime);
    if (target === null) {
      return this.result('skipped', targetCreateTime, '目标学期已不存在，请重新指定');
    }
    await ctx.session.ensureEams();
    const response = await ctx.session.fetch(COURSE_TABLE_URL, {
      autoRedirect: true,
      maxRedirects: 10,
      timeoutMs: 30000
    });
    const effectiveUrl = effectiveUrlOf(response);
    if (isLoginPage(effectiveUrl)) {
      throw new SyncError(SyncErrorKind.Session, '课表页被重定向到登录页');
    }
    if (response.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Network, `课表页返回 ${response.statusCode}`);
    }
    const html = responseText(response);
    const page = parseSemesterPage(html, effectiveUrl);
    if (page === null) {
      throw new SyncError(SyncErrorKind.Protocol, '课表页学期信息结构已变化');
    }
    const record = findEmbeddedSemester(page.semesters, page.currentId);
    const remoteStartDate = record === null ? 0 : parseDateOnly(textOf(record.startDate));
    const nameMatched = page.currentName.trim() === target.name.trim();
    const startMatched = remoteStartDate > 0 &&
      Math.abs(remoteStartDate - target.beginTime) <= START_DATE_TOLERANCE_MS;
    if (!nameMatched && !startMatched) {
      return {
        status: 'mismatch',
        targetCreateTime: targetCreateTime,
        reason: `远程学期「${page.currentName}」与目标学期「${target.name}」不一致`,
        remoteName: page.currentName,
        remoteStartDate: remoteStartDate,
        courses: []
      };
    }
    const now = ctx.now > 0 ? ctx.now : Date.now();
    if (remoteStartDate > 0 && remoteStartDate < now - STALE_SEMESTER_MS) {
      throw new SyncError(SyncErrorKind.Protocol, '远程学期开始时间早于一年前，疑似历史页面');
    }
    const printUrl = `${EAMS_ORIGIN}/for-std/course-table/semester/${encodeURIComponent(page.currentId)}` +
      `/print-data/${encodeURIComponent(page.studentId)}?weekIndex=`;
    if (ctx.isCancelled()) {
      throw new SyncError(SyncErrorKind.Cancelled, '同步已取消');
    }
    const dataResponse = await ctx.session.fetch(printUrl, {
      autoRedirect: true,
      maxRedirects: 5,
      timeoutMs: 30000
    });
    if (isLoginPage(effectiveUrlOf(dataResponse))) {
      throw new SyncError(SyncErrorKind.Session, '课表数据请求被重定向到登录页');
    }
    if (dataResponse.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Network, `课表数据返回 ${dataResponse.statusCode}`);
    }
    let printData: EamsPrintData;
    try {
      printData = JSON.parse(responseText(dataResponse)) as EamsPrintData;
    } catch (error) {
      throw new SyncError(SyncErrorKind.Protocol, '课表 JSON 解析失败');
    }
    const activities = printData.studentTableVm?.activities;
    if (activities === undefined || activities.length === 0) {
      throw new SyncError(SyncErrorKind.Protocol, '课表数据为空，拒绝写入');
    }
    const courses: classAttribute[] = [];
    for (let i = 0; i < activities.length; i++) {
      const course = mapActivity(activities[i]);
      if (course !== null) {
        courses.push(course);
      }
    }
    if (courses.length === 0) {
      throw new SyncError(SyncErrorKind.Protocol, '课表字段结构已变化，未解析出课程');
    }
    return {
      status: 'ok',
      targetCreateTime: targetCreateTime,
      reason: '',
      remoteName: page.currentName,
      remoteStartDate: remoteStartDate,
      courses: courses
    };
  }

  apply(raw: ScheduleSyncRaw): SyncResult {
    if (raw.status === 'skipped') {
      return { changed: 0, skipped: true, detail: raw.reason };
    }
    if (raw.status === 'mismatch') {
      return { changed: 0, pending: 'semesterMismatch', detail: raw.reason };
    }
    const index = findManagerIndex(raw.targetCreateTime);
    if (index < 0) {
      return { changed: 0, skipped: true, detail: '目标学期已不存在，请重新指定' };
    }
    const local = ScheduleStorage.getCourses(raw.targetCreateTime);
    const changed = countScheduleChanges(local, raw.courses);
    if (changed === 0) {
      return { changed: 0, detail: '课表已是最新' };
    }
    ScheduleStorage.backupAutoBak();
    const error = ScheduleManager.coverExistSemester(index, raw.courses, COVER_MODE.COVER_DUPLICATE, true);
    if (error !== undefined) {
      throw new SyncError(SyncErrorKind.Protocol, `写入课表失败：${error}`);
    }
    return { changed: changed, detail: `更新 ${changed} 门课程` };
  }

  private result(status: ScheduleSyncStatus, targetCreateTime: number, reason: string): ScheduleSyncRaw {
    return {
      status: status,
      targetCreateTime: targetCreateTime,
      reason: reason,
      remoteName: '',
      remoteStartDate: 0,
      courses: []
    };
  }
}

export default new ScheduleSyncTask();
