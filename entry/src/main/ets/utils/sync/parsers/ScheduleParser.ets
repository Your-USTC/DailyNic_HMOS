import { classAttribute } from '../../../constants/ScheduleSources';
import { SyncError, SyncErrorKind } from '../CasSession';
import { htmlToText, lastPathSegment } from './HtmlTable';

/** 教务 print-data 的 activity 字段（P0 实测，见 docs/p0/实测记录.md §2.3） */
export interface EamsActivity {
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

interface EamsTeacherVm {
  person?: EamsTeacherPerson;
}

interface EamsTeacherPerson {
  nameZh?: string;
}

interface EamsPrintData {
  studentTableVm?: EamsStudentTableVm;
}

interface EamsStudentTableVm {
  activities?: EamsActivity[];
}

/** 课表页内嵌的学期记录（JSON 里同时有 nameZh 与 name） */
export interface EmbeddedSemester {
  id?: number | string;
  name?: string;
  nameZh?: string;
  startDate?: string;
}

/** 课表页解析结果：studentId 与当前选中学期，学期开始日期仅用于目标校验 */
export interface CourseTablePage {
  studentId: string;
  semesterId: string;
  semesterName: string;
  /** 学期开始日期（毫秒）；页面未提供时为 0 */
  startDate: number;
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
    // id 只保留课程编号；学分为独立字段，与手动导入经 extractCredits 拆分后的格式一致
    id: lessonCode,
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

/**
 * 解析 `/for-std/course-table`：课程页给出 studentId、当前学期 id/名称与开学日期。
 * 结构不符时返回 null，由调用方按协议错误处理。
 */
export function parseCourseTablePage(html: string, effectiveUrl: string): CourseTablePage | null {
  const semesters = parseEmbeddedSemesters(html);
  const selected = parseSelectedSemester(html);
  if (selected.length < 2 || selected[0] === '') {
    return null;
  }
  const semesterId = selected[0];
  const record = findEmbeddedSemester(semesters, semesterId);
  let semesterName = selected[1];
  if (record !== null) {
    const embeddedName = textOf(record.name);
    const embeddedNameZh = textOf(record.nameZh);
    if (embeddedName !== '') {
      semesterName = embeddedName;
    } else if (embeddedNameZh !== '') {
      semesterName = embeddedNameZh;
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
    semesterId: semesterId,
    semesterName: semesterName,
    startDate: record === null ? 0 : parseDateOnly(textOf(record.startDate))
  };
}

/** print-data JSON → 本地课程；空表或字段结构变化按协议错误抛出 */
export function parsePrintData(text: string): classAttribute[] {
  let printData: EamsPrintData;
  try {
    printData = JSON.parse(text) as EamsPrintData;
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
  return courses;
}
