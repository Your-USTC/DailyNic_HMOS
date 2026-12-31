import { fileIo } from '@kit.CoreFileKit';
import { ChatModule } from './ChatModule';
import * as ScheduleStorage from './ScheduleStorage';
import * as ExamStorage from './ExamStorage';
import * as TodoStorage from './TodoStorage';
import BackgroundImage from './BgImageManager';
import UnifiedPreferences, {
  CAS_TGC_SAVED_AT_KEY, NOTICE_STORE_KEY, PASSWORD_KEY, REMIND_KEY, UID_KEY
} from './UnifyPreference';
import { exportSemester, exportedData, validateExportedData } from '../constants/ScheduleSources';
import { currentScheduleVersion } from '../constants/BasicConstants';

/**
 * 数据模块清单：故障恢复页的删除、导入、导出都以这一份清单为准。
 * 每个模块自带采集、校验、写入、清空四个动作，页面只负责交互。
 */

/** 归档中待办附图所在目录 */
const IMAGE_DIR: string = 'images';

/** 待办条目在归档中的形态：附图以归档内相对文件名记录，与本机沙箱绝对路径解耦 */
interface TodoArchiveItem {
  type: number,
  text: string,
  description?: string,
  course?: string,
  beginTime?: number,
  endTime?: number,
  ddl?: number,
  done: boolean,
  submitted: boolean,
  channels: number[],
  priority?: number,
  /** 归档 images/ 目录下的文件名 */
  images: string[]
}

export interface DataModuleHandler {
  /** 模块标识，同时是归档内的数据文件名（不含扩展名） */
  key: string,
  /** 界面显示名 */
  label: ResourceStr,
  /**
   * 采集本地数据用于导出。
   * @param stagingDir 本次导出的暂存目录，需要附带文件时写入其中
   */
  collect(stagingDir: string): object | Promise<object>,
  /**
   * 校验归档中该模块的数据。
   * @param raw JSON.parse 得到的原始值
   * @returns 空串表示通过，否则为错误原因
   */
  validate(raw: object, archiveRoot: string): string,
  /**
   * 用归档数据覆盖本地数据。
   * @param raw 已通过 validate 的数据
   * @param archiveRoot 归档解压根目录
   */
  apply(raw: object, archiveRoot: string): void | Promise<void>,
  /** 清空本地数据 */
  clear(): void | Promise<void>
}

const EXAM_DATE_PATTERN: RegExp = /^\d{4}-\d{2}-\d{2}\s\d{2}:\d{2}~\d{2}:\d{2}$/;

function validateExams(raw: object): string {
  if (!Array.isArray(raw)) {
    return '考试数据必须是数组';
  }
  const exams = raw as ExamStorage.examAttribute[];
  for (let i = 0; i < exams.length; i++) {
    const exam = exams[i];
    const path = `exams[${i}]`;
    if (typeof exam !== 'object' || exam === null) {
      return `${path} 必须是对象`;
    }
    if (typeof exam.id !== 'string' || typeof exam.type !== 'string' || typeof exam.name !== 'string' ||
      typeof exam.date !== 'string' || typeof exam.classroom !== 'string' || typeof exam.building !== 'string' ||
      typeof exam.campus !== 'string' || typeof exam.info !== 'string') {
      return `${path} 的文本字段缺失或类型错误`;
    }
    if (!EXAM_DATE_PATTERN.test(exam.date)) {
      return `${path}.date 应为 yyyy-MM-dd HH:mm~HH:mm`;
    }
    if (typeof exam.beginTimeStamp !== 'number' || typeof exam.endTimeStamp !== 'number' ||
      exam.beginTimeStamp > exam.endTimeStamp) {
      return `${path} 的时间戳无效`;
    }
    if (exam.importance !== undefined && typeof exam.importance !== 'number') {
      return `${path}.importance 必须是 number`;
    }
    if (exam.source !== undefined && exam.source !== 'online' && exam.source !== 'manual') {
      return `${path}.source 只能是 online 或 manual`;
    }
  }
  return '';
}

function validateTodoItems(raw: object): string {
  if (!Array.isArray(raw)) {
    return '待办数据必须是数组';
  }
  const items = raw as TodoArchiveItem[];
  for (let i = 0; i < items.length; i++) {
    const item = items[i];
    const path = `todo[${i}]`;
    if (typeof item !== 'object' || item === null) {
      return `${path} 必须是对象`;
    }
    if (typeof item.type !== 'number' || typeof item.text !== 'string' ||
      typeof item.done !== 'boolean' || typeof item.submitted !== 'boolean') {
      return `${path} 的基础字段缺失或类型错误`;
    }
    if (!Array.isArray(item.channels) || !item.channels.every((channel: number) => typeof channel === 'number')) {
      return `${path}.channels 必须是 number 数组`;
    }
    if (!Array.isArray(item.images) || !item.images.every((image: string) => typeof image === 'string')) {
      return `${path}.images 必须是 string 数组`;
    }
    if (item.description !== undefined && typeof item.description !== 'string') {
      return `${path}.description 必须是 string`;
    }
    if (item.course !== undefined && typeof item.course !== 'string') {
      return `${path}.course 必须是 string`;
    }
    if (item.beginTime !== undefined && typeof item.beginTime !== 'number') {
      return `${path}.beginTime 必须是 number`;
    }
    if (item.endTime !== undefined && typeof item.endTime !== 'number') {
      return `${path}.endTime 必须是 number`;
    }
    if (item.ddl !== undefined && typeof item.ddl !== 'number') {
      return `${path}.ddl 必须是 number`;
    }
    if (item.priority !== undefined && typeof item.priority !== 'number') {
      return `${path}.priority 必须是 number`;
    }
  }
  return '';
}

/** 归档来自外部文件，附图名只允许纯文件名，避免拼出归档外的路径 */
function isSafeImageName(name: string): boolean {
  return /^[A-Za-z0-9_.-]+$/.test(name) && !name.includes('..');
}

/**
 * 不参与标量导入导出的首选项键：
 * 凭据与会话、安装与运行状态、已被迁移清理的旧版键，
 * 以及沙箱图片路径键（图片文件随归档单独搬运，见 PREFERENCE_IMAGES）。
 */
const EXCLUDED_PREFERENCE_KEYS: string[] = [
  UID_KEY, PASSWORD_KEY, REMIND_KEY, CAS_TGC_SAVED_AT_KEY,
  'ImagePath', 'AvatarPath',
  'FaultOccurred', 'RecoveryMode', 'InitialLaunch', 'AppVersion',
  'SemestersData', 'DefaultSemester', 'examInfo', 'maxRecord', NOTICE_STORE_KEY
];

const EXCLUDED_PREFERENCE_PREFIXES: string[] = ['CardType_id', 'SemesterDataAt'];

function isExcludedPreferenceKey(key: string): boolean {
  if (EXCLUDED_PREFERENCE_KEYS.includes(key)) {
    return true;
  }
  return EXCLUDED_PREFERENCE_PREFIXES.some((prefix: string) => key.startsWith(prefix));
}

function isScalarPreferenceValue(value: Object): boolean {
  return typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean';
}

class ScheduleModule implements DataModuleHandler {
  key: string = 'schedule';
  label: ResourceStr = $r('app.string.data_module_schedule');

  collect(stagingDir: string): object {
    const semesters: exportSemester[] = ScheduleStorage.getSemesters().map((attribute) => {
      const entry: exportSemester = {
        attribute: attribute,
        courses: ScheduleStorage.getCourses(attribute.createTime)
      };
      return entry;
    });
    const data: exportedData = {
      exportTime: Math.trunc(Date.now() / 1000),
      scheduleVersion: currentScheduleVersion,
      defaultSemester: ScheduleStorage.getDefaultSemester(),
      semesters: semesters
    };
    return data;
  }

  validate(raw: object): string {
    return validateExportedData(raw);
  }

  apply(raw: object, archiveRoot: string): void {
    const data = raw as exportedData;
    ScheduleStorage.replaceAll(data.defaultSemester, data.semesters);
  }

  clear(): void {
    ScheduleStorage.clearScheduleData();
  }
}

class ExamModule implements DataModuleHandler {
  key: string = 'exam';
  label: ResourceStr = $r('app.string.data_module_exam');

  collect(stagingDir: string): object {
    return ExamStorage.getExams();
  }

  validate(raw: object): string {
    return validateExams(raw);
  }

  apply(raw: object, archiveRoot: string): void {
    ExamStorage.setExams(raw as ExamStorage.examAttribute[]);
  }

  clear(): void {
    ExamStorage.clearExamData();
  }
}

class TodoModule implements DataModuleHandler {
  key: string = 'todo';
  label: ResourceStr = $r('app.string.data_module_todo');

  collect(stagingDir: string): object {
    fileIo.mkdirSync(`${stagingDir}/${IMAGE_DIR}`, true);
    const items = TodoStorage.getItems();
    const archived: TodoArchiveItem[] = [];
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      const images: string[] = [];
      const paths = item.imagePaths ?? [];
      for (let j = 0; j < paths.length; j++) {
        const path = paths[j];
        if (path === '' || !fileIo.accessSync(path)) {
          continue;
        }
        const name = `${i}_${j}_${path.substring(path.lastIndexOf('/') + 1)}`;
        fileIo.copyFileSync(path, `${stagingDir}/${IMAGE_DIR}/${name}`);
        images.push(name);
      }
      const entry: TodoArchiveItem = {
        type: item.type,
        text: item.text,
        done: item.done,
        submitted: item.submitted,
        channels: item.channels.map((channel: TodoStorage.SubmitChannel): number => channel),
        images: images
      };
      if (item.description !== undefined) {
        entry.description = item.description;
      }
      if (item.course !== undefined) {
        entry.course = item.course;
      }
      if (item.beginTime !== undefined) {
        entry.beginTime = item.beginTime;
      }
      if (item.endTime !== undefined) {
        entry.endTime = item.endTime;
      }
      if (item.ddl !== undefined) {
        entry.ddl = item.ddl;
      }
      if (item.priority !== undefined) {
        entry.priority = item.priority;
      }
      archived.push(entry);
    }
    return archived;
  }

  validate(raw: object): string {
    return validateTodoItems(raw);
  }

  apply(raw: object, archiveRoot: string): void {
    const archived = raw as TodoArchiveItem[];
    const items: TodoStorage.TodoItem[] = [];
    for (let i = 0; i < archived.length; i++) {
      const entry = archived[i];
      const imagePaths: string[] = [];
      for (let j = 0; j < entry.images.length; j++) {
        const name = entry.images[j];
        if (!isSafeImageName(name)) {
          continue;
        }
        const source = `${archiveRoot}/${IMAGE_DIR}/${name}`;
        if (!fileIo.accessSync(source)) {
          continue;
        }
        const imported = TodoStorage.importImage(source);
        if (imported !== '') {
          imagePaths.push(imported);
        }
      }
      const item: TodoStorage.TodoItem = {
        type: entry.type as TodoStorage.TodoType,
        text: entry.text,
        done: entry.done,
        submitted: entry.submitted,
        channels: entry.channels.map((channel: number): TodoStorage.SubmitChannel =>
          channel as TodoStorage.SubmitChannel),
        imagePaths: imagePaths
      };
      if (entry.description !== undefined) {
        item.description = entry.description;
      }
      if (entry.course !== undefined) {
        item.course = entry.course;
      }
      if (entry.beginTime !== undefined) {
        item.beginTime = entry.beginTime;
      }
      if (entry.endTime !== undefined) {
        item.endTime = entry.endTime;
      }
      if (entry.ddl !== undefined) {
        item.ddl = entry.ddl;
      }
      if (entry.priority !== undefined) {
        item.priority = entry.priority;
      }
      items.push(item);
    }
    TodoStorage.clearTodoData();
    TodoStorage.setItems(items);
  }

  clear(): void {
    TodoStorage.clearTodoData();
  }
}

/** 首选项模块随归档携带的图片：本机路径键、归档内文件名、沙箱内文件名前缀 */
interface PreferenceImage {
  key: string,
  archiveName: string,
  localPrefix: string
}

/**
 * 背景图与头像：归档里只记文件名，导入时按本机前缀重新落盘并改写路径键，
 * 前缀与设置页保持一致，后续换图时的旧文件清理才能覆盖到。
 */
const PREFERENCE_IMAGES: PreferenceImage[] = [
  { key: 'ImagePath', archiveName: 'preference_background', localPrefix: 'backgroundImage_' },
  { key: 'AvatarPath', archiveName: 'preference_avatar', localPrefix: 'avatarImage_' }
];

class PreferenceModule implements DataModuleHandler {
  key: string = 'preference';
  label: ResourceStr = $r('app.string.data_module_preference');

  collect(stagingDir: string): object {
    const imageDir = `${stagingDir}/${IMAGE_DIR}`;
    if (!fileIo.accessSync(imageDir)) {
      fileIo.mkdirSync(imageDir, true);
    }
    const all = UnifiedPreferences.getAllSync();
    const exported: Record<string, Object> = {};
    const keys = Object.keys(all);
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i];
      if (isExcludedPreferenceKey(key) || !isScalarPreferenceValue(all[key])) {
        continue;
      }
      exported[key] = all[key];
    }
    for (let i = 0; i < PREFERENCE_IMAGES.length; i++) {
      const image = PREFERENCE_IMAGES[i];
      const path = UnifiedPreferences.getSync(image.key, '');
      if (path === '' || !fileIo.accessSync(path)) {
        continue;
      }
      fileIo.copyFileSync(path, `${imageDir}/${image.archiveName}`);
      exported[image.key] = image.archiveName;
    }
    return exported;
  }

  validate(raw: object): string {
    if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) {
      return '首选项数据必须是对象';
    }
    const entries = raw as Record<string, Object>;
    const keys = Object.keys(entries);
    for (let i = 0; i < keys.length; i++) {
      if (!isScalarPreferenceValue(entries[keys[i]])) {
        return `首选项 ${keys[i]} 的值只能是 string / number / boolean`;
      }
    }
    return '';
  }

  apply(raw: object, archiveRoot: string): void {
    const incoming = raw as Record<string, Object>;
    const localKeys = Object.keys(UnifiedPreferences.getAllSync());
    for (let i = 0; i < localKeys.length; i++) {
      if (!isExcludedPreferenceKey(localKeys[i])) {
        UnifiedPreferences.deleteSync(localKeys[i]);
      }
    }
    const incomingKeys = Object.keys(incoming);
    for (let i = 0; i < incomingKeys.length; i++) {
      const key = incomingKeys[i];
      const value = incoming[key];
      if (isExcludedPreferenceKey(key) || !isScalarPreferenceValue(value)) {
        continue;
      }
      if (typeof value === 'string') {
        UnifiedPreferences.putSync(key, value as string, false);
      } else if (typeof value === 'number') {
        UnifiedPreferences.putSync(key, value as number, false);
      } else {
        UnifiedPreferences.putSync(key, value as boolean, false);
      }
    }
    for (let i = 0; i < PREFERENCE_IMAGES.length; i++) {
      const image = PREFERENCE_IMAGES[i];
      const value = incoming[image.key];
      if (typeof value !== 'string') {
        continue;
      }
      const name = value as string;
      if (!isSafeImageName(name)) {
        continue;
      }
      const source = `${archiveRoot}/${IMAGE_DIR}/${name}`;
      if (!fileIo.accessSync(source)) {
        continue;
      }
      const target = `${BackgroundImage.basicDir}/${image.localPrefix}${Date.now()}`;
      fileIo.copyFileSync(source, target);
      UnifiedPreferences.putSync(image.key, target, false);
    }
    UnifiedPreferences.flush();
  }

  clear(): void {
    UnifiedPreferences.clear();
  }
}

/** 全部可导入导出的数据模块 */
export const DATA_MODULES: DataModuleHandler[] = [
  new ScheduleModule(), new ExamModule(), new TodoModule(), new ChatModule(), new PreferenceModule()
];
