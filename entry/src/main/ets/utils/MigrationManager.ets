import UnifiedPreferences from './UnifyPreference';
import * as FunctionOrder from './FunctionOrder';
import * as ScheduleStorage from './ScheduleStorage';
import * as ExamStorage from './ExamStorage';
import { classAttribute, semesterAttribute } from '../constants/ScheduleSources';
import { LINK } from '../constants/Links';
import { currentDataVersion } from '../constants/BasicConstants';

const DATA_VERSION_KEY = 'DataVersion';

/** 2.2.0 之前没有数据版本号：按最低版本处理，让首次安装与旧安装共用同一套判断 */
const UNVERSIONED = '0.0.0';

interface MigrationStep {
  /** 该步骤完成后数据应达到的版本 */
  version: string;
  run: () => void;
}

function versionParts(version: string): number[] {
  const parts: string[] = version.split('.');
  const result: number[] = [];
  for (let i = 0; i < parts.length; i++) {
    const value: number = parseInt(parts[i], 10);
    result.push(isNaN(value) ? 0 : value);
  }
  return result;
}

function compareVersion(left: string, right: string): number {
  const a: number[] = versionParts(left);
  const b: number[] = versionParts(right);
  const length: number = Math.max(a.length, b.length);
  for (let i = 0; i < length; i++) {
    const diff: number = (a[i] ?? 0) - (b[i] ?? 0);
    if (diff !== 0) {
      return diff;
    }
  }
  return 0;
}

/**
 * 旧版「最近使用」存在 UnifyPreference：键为 "{grid}.{index}" 的点击次数与 maxRecord。
 * 迁入 functionOrder.json 后再删除旧键。
 */
function migrateFunctionOrder(): void {
  const legacyData: Record<string, number> = {};
  for (let gridIndex = 0; gridIndex < LINK.length; gridIndex++) {
    const setLen: number = LINK[gridIndex].set.length;
    for (let index = 0; index < setLen; index++) {
      const key = `${gridIndex}.${index}`;
      if (UnifiedPreferences.hasSync(key)) {
        legacyData[key] = UnifiedPreferences.getNumberSync(key, 0);
      }
    }
  }
  const legacyKeys: string[] = Object.keys(legacyData);
  if (legacyKeys.length > 0 || UnifiedPreferences.hasSync('maxRecord')) {
    FunctionOrder.importLegacyData(legacyData, UnifiedPreferences.getNumberSync('maxRecord', 8));
  }
  for (let i = 0; i < legacyKeys.length; i++) {
    UnifiedPreferences.deleteSync(legacyKeys[i]);
  }
  if (UnifiedPreferences.hasSync('maxRecord')) {
    UnifiedPreferences.deleteSync('maxRecord');
  }
}

/**
 * 旧版课表存在 UnifyPreference：SemestersData / SemesterDataAt* / DefaultSemester。
 * 全部解析成功后一次性迁入 scheduleData.json，再清理旧键；解析失败则保留旧键，避免误删。
 */
function migrateSchedule(): void {
  if (!UnifiedPreferences.hasSync('SemestersData')) {
    return;
  }
  let attributes: semesterAttribute[] | null = null;
  try {
    const parsed = JSON.parse(UnifiedPreferences.getSync('SemestersData', '[]')) as semesterAttribute[];
    if (Array.isArray(parsed)) {
      attributes = parsed;
    }
  } catch (e) {
    console.error('MigrationManager: failed to parse legacy semesters:', JSON.stringify(e));
  }
  if (attributes === null) {
    return;
  }

  const coursesByCreateTime: Record<string, classAttribute[]> = {};
  const legacyCourseKeys: string[] = [];
  for (let i = 0; i < attributes.length; i++) {
    const key = 'SemesterDataAt' + String(attributes[i].createTime);
    if (!UnifiedPreferences.hasSync(key)) {
      continue;
    }
    legacyCourseKeys.push(key);
    try {
      const courses = JSON.parse(UnifiedPreferences.getSync(key, '[]')) as classAttribute[];
      if (Array.isArray(courses)) {
        coursesByCreateTime[String(attributes[i].createTime)] = courses;
      }
    } catch (e) {
      console.error('MigrationManager: failed to parse legacy schedule:', JSON.stringify(e));
    }
  }

  ScheduleStorage.importLegacyData(
    UnifiedPreferences.getNumberSync('DefaultSemester', 0), attributes, coursesByCreateTime);
  for (let i = 0; i < legacyCourseKeys.length; i++) {
    UnifiedPreferences.deleteSync(legacyCourseKeys[i]);
  }
  UnifiedPreferences.deleteSync('SemestersData');
  UnifiedPreferences.deleteSync('DefaultSemester');
}

/** 旧版考试存在 UnifyPreference 的 examInfo 中，迁入 examData.json 后删除旧键 */
function migrateExam(): void {
  if (!UnifiedPreferences.hasSync('examInfo')) {
    return;
  }
  try {
    const legacyExam = JSON.parse(UnifiedPreferences.getSync('examInfo', '[]')) as ExamStorage.examAttribute[];
    if (Array.isArray(legacyExam)) {
      ExamStorage.importLegacyData(legacyExam);
    }
  } catch (e) {
    console.error('MigrationManager: failed to parse legacy exam:', JSON.stringify(e));
  }
  UnifiedPreferences.deleteSync('examInfo');
}

/** 2.1.1 -> 2.2.0：搬出 UnifyPreference 中的旧存储 */
function migrateLegacyPreferences(): void {
  migrateFunctionOrder();
  migrateSchedule();
  migrateExam();
  // 2.2.0 起重新展示一次双指缩放提示
  UnifiedPreferences.putSync('ShowPinchHint', true);
}

/**
 * 3.0.0：考试来源以 source 字段为准。旧数据没有该字段，按当时的约定推断：
 * 手动新建的考试 id 为空，线上导入的带有教务编号。
 */
function migrateExamSource(): void {
  const exams: ExamStorage.examAttribute[] = ExamStorage.getExams();
  let changed = false;
  for (let i = 0; i < exams.length; i++) {
    if (exams[i].source !== undefined) {
      continue;
    }
    exams[i].source = exams[i].id === '' ? 'manual' : 'online';
    changed = true;
  }
  if (changed) {
    ExamStorage.setExams(exams);
  }
}

/** 按 version 升序登记迁移步骤；新增迁移只需在末尾追加一项 */
const MIGRATION_STEPS: MigrationStep[] = [
  { version: '2.2.0', run: migrateLegacyPreferences },
  { version: '3.0.0', run: migrateExamSource }
];

/**
 * 统一迁移入口：只执行版本号高于已存版本的步骤，全部成功后写入 currentDataVersion。
 * 步骤必须可重复执行——任一步骤抛错时不写入版本号，下次启动会重跑。
 */
export function migrate(): void {
  const storedVersion: string = UnifiedPreferences.getSync(DATA_VERSION_KEY, '');
  if (storedVersion === currentDataVersion) {
    return;
  }
  const fromVersion: string = storedVersion === '' ? UNVERSIONED : storedVersion;
  try {
    for (let i = 0; i < MIGRATION_STEPS.length; i++) {
      const step: MigrationStep = MIGRATION_STEPS[i];
      if (compareVersion(fromVersion, step.version) >= 0) {
        continue;
      }
      step.run();
    }
    UnifiedPreferences.putSync(DATA_VERSION_KEY, currentDataVersion);
  } catch (e) {
    console.error('MigrationManager: migration failed:', JSON.stringify(e));
  }
}