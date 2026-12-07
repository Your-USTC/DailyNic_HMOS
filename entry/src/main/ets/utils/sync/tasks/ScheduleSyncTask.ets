import { rcp } from '@kit.RemoteCommunicationKit';

import { classAttribute, COVER_MODE, semesterAttribute } from '../../../constants/ScheduleSources';
import ScheduleManager, { areClassAttributesEqual } from '../../Classes/ScheduleManager';
import * as ScheduleStorage from '../../ScheduleStorage';
import UnifiedPreferences, { AUTO_SYNC_SEMESTER_KEY } from '../../UnifyPreference';
import { EAMS_ORIGIN, SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncResult, SyncTask } from '../SyncTypes';
import { parseCourseTablePage, parsePrintData } from '../parsers/ScheduleParser';

const COURSE_TABLE_URL = `${EAMS_ORIGIN}/for-std/course-table`;
const DAY_MS = 24 * 60 * 60 * 1000;
/** 远程开始日期与本地 beginTime 的允许误差 */
const START_DATE_TOLERANCE_MS = 14 * DAY_MS;
/** 学期开始时间早于该窗口视为异常页面（防止把历史页面当成本学期写入） */
const STALE_SEMESTER_MS = 365 * DAY_MS;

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
    const page = parseCourseTablePage(responseText(response), effectiveUrl);
    if (page === null) {
      throw new SyncError(SyncErrorKind.Protocol, '课表页学期信息结构已变化');
    }
    const nameMatched = page.semesterName.trim() === target.name.trim();
    const startMatched = page.startDate > 0 &&
      Math.abs(page.startDate - target.beginTime) <= START_DATE_TOLERANCE_MS;
    if (!nameMatched && !startMatched) {
      return {
        status: 'mismatch',
        targetCreateTime: targetCreateTime,
        reason: `远程学期「${page.semesterName}」与目标学期「${target.name}」不一致`,
        remoteName: page.semesterName,
        remoteStartDate: page.startDate,
        courses: []
      };
    }
    const now = ctx.now > 0 ? ctx.now : Date.now();
    if (page.startDate > 0 && page.startDate < now - STALE_SEMESTER_MS) {
      throw new SyncError(SyncErrorKind.Protocol, '远程学期开始时间早于一年前，疑似历史页面');
    }
    const printUrl = `${EAMS_ORIGIN}/for-std/course-table/semester/${encodeURIComponent(page.semesterId)}` +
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
    const courses = parsePrintData(responseText(dataResponse));
    return {
      status: 'ok',
      targetCreateTime: targetCreateTime,
      reason: '',
      remoteName: page.semesterName,
      remoteStartDate: page.startDate,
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
