import { fileIo } from '@kit.CoreFileKit';
import { classAttribute, semesterAttribute, exportSemester } from '../constants/ScheduleSources';
import { createAutoBackup, removeAutoBackup } from './AutoBackup';

interface storedSchedule {
  defaultSemester: number,
  semesters: exportSemester[]
}

let scheduleFilePath: string = '';
let scheduleCache: storedSchedule | null = null;
let fileReady: boolean = false;

/**
 * 初始化 ScheduleStorage。必须在任何读写操作之前调用一次（EntryAbility.onCreate 中调用）。
 * @param context 应用上下文
 * @param forceReload 是否强制丢弃内存缓存并重新从文件读取。用于服务卡片等独立进程，
 *                    避免因进程内缓存陈旧而读到旧数据、并在回写时覆盖其他进程的最新保存。
 */
export function init(context: Context, forceReload: boolean = false): void {
  scheduleFilePath = `${context.filesDir}/scheduleData.json`;
  fileReady = true;
  if (forceReload) {
    scheduleCache = null;
  }
  loadSchedule();
}

export function isReady(): boolean {
  return scheduleFilePath !== '' && fileReady;
}

function loadSchedule(): storedSchedule {
  if (scheduleCache !== null) {
    return scheduleCache;
  }
  try {
    if (fileIo.accessSync(scheduleFilePath)) {
      scheduleCache = JSON.parse(fileIo.readTextSync(scheduleFilePath)) as storedSchedule;
    }
  } catch (e) {
    console.error('ScheduleStorage: failed to load schedule file:', JSON.stringify(e));
  }
  if (scheduleCache === null) {
    scheduleCache = { defaultSemester: 0, semesters: [] };
  }
  return scheduleCache;
}

function flushSchedule(): void {
  try {
    const file = fileIo.openSync(scheduleFilePath, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, JSON.stringify(scheduleCache ?? { defaultSemester: 0, semesters: [] }));
    fileIo.closeSync(file);
    fileReady = true;
  } catch (e) {
    console.error('ScheduleStorage: failed to save schedule file:', JSON.stringify(e));
  }
}

/** 自动更新写盘前把当前文件备份为 scheduleData.json.autobak（只保留一份） */
export function backupAutoBak(): void {
  createAutoBackup(scheduleFilePath, 'ScheduleStorage');
}

export function getDefaultSemester(): number {
  return loadSchedule().defaultSemester;
}

export function setDefaultSemester(index: number): void {
  const data = loadSchedule();
  if (data.defaultSemester === index) return; // 值未变，不写盘
  data.defaultSemester = index;
  scheduleCache = data;
  flushSchedule();
}

export function getSemesters(): semesterAttribute[] {
  return loadSchedule().semesters.map(entry => entry.attribute);
}

export function setSemesters(attributes: semesterAttribute[]): void {
  const data = loadSchedule();
  data.semesters = attributes.map(attribute => {
    const existing = data.semesters.find(entry => entry.attribute.createTime === attribute.createTime);
    const entry: exportSemester = {
      attribute: attribute,
      courses: existing ? existing.courses : []
    };
    return entry;
  });
  scheduleCache = data;
  flushSchedule();
}

export function getCourses(createTime: number): classAttribute[] {
  const data = loadSchedule();
  const entry = data.semesters.find(item => item.attribute.createTime === createTime);
  return entry ? entry.courses : [];
}

export function setCourses(createTime: number, courses: classAttribute[]): void {
  const data = loadSchedule();
  const entry = data.semesters.find(item => item.attribute.createTime === createTime);
  if (entry) {
    entry.courses = courses;
  } else {
    data.semesters.push({ attribute: { name: '', source: '', createTime: createTime, beginTime: 0, totalWeekNum: 0 }, courses: courses });
  }
  scheduleCache = data;
  flushSchedule();
}

export function deleteSemesterData(createTime: number): void {
  const data = loadSchedule();
  data.semesters = data.semesters.filter(item => item.attribute.createTime !== createTime);
  scheduleCache = data;
  flushSchedule();
}

/**
 * 用整份数据覆盖本地课表（用于导入）。defaultSemester 越界时回落到第一个学期。
 * @param defaultSemester 默认学期的下标
 * @param semesters 学期及其课程
 */
export function replaceAll(defaultSemester: number, semesters: exportSemester[]): void {
  scheduleCache = {
    defaultSemester: defaultSemester >= 0 && defaultSemester < semesters.length ? defaultSemester : 0,
    semesters: semesters
  };
  flushSchedule();
}

/**
 * 清除全部课表数据及自动备份（用于故障恢复页面）。
 */
export function clearScheduleData(): void {
  scheduleCache = { defaultSemester: 0, semesters: [] };
  flushSchedule();
  removeAutoBackup(scheduleFilePath, 'ScheduleStorage');
}

/**
 * 将旧版（2.1.1 及以前）保存在 UnifyPreference 中的课表数据导入本地 JSON 文件。
 * @param defaultSemester 旧版默认学期编号
 * @param attributes 旧版学期属性列表
 * @param coursesByCreateTime 旧版各学期课程数据（键为 createTime）
 */
export function importLegacyData(defaultSemester: number, attributes: semesterAttribute[], coursesByCreateTime: Record<string, classAttribute[]>): void {
  const data = loadSchedule();
  data.semesters = attributes.map(attribute => {
    const entry: exportSemester = {
      attribute: attribute,
      courses: coursesByCreateTime[String(attribute.createTime)] || []
    };
    return entry;
  });
  if (attributes.length > 0) {
    data.defaultSemester = defaultSemester >= 0 && defaultSemester < attributes.length ? defaultSemester : 0;
  }
  scheduleCache = data;
  if (data.semesters.length > 0) {
    flushSchedule();
  }
}