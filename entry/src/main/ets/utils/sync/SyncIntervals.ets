import UnifiedPreferences, {
  AUTO_SYNC_INTERVAL_EXAM_KEY, AUTO_SYNC_INTERVAL_LIBRARY_KEY,
  AUTO_SYNC_INTERVAL_SCHEDULE_KEY, AUTO_SYNC_INTERVAL_SECOND_CLASS_KEY
} from '../UnifyPreference';
import { SyncSourceId } from './SyncTypes';

export interface SyncIntervalOption {
  label: string;
  valueMs: number;
}

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;

/** 课表与考试共用一组间隔预设 */
export const ACADEMIC_INTERVAL_OPTIONS: SyncIntervalOption[] = [
  { label: '12 小时', valueMs: 12 * HOUR_MS },
  { label: '1 天', valueMs: DAY_MS },
  { label: '3 天', valueMs: 3 * DAY_MS },
  { label: '7 天', valueMs: 7 * DAY_MS },
  { label: '30 天', valueMs: 30 * DAY_MS }
];

/** 图书借阅专属间隔预设 */
export const LIBRARY_INTERVAL_OPTIONS: SyncIntervalOption[] = [
  { label: '6 小时', valueMs: 6 * HOUR_MS },
  { label: '12 小时', valueMs: 12 * HOUR_MS },
  { label: '1 天', valueMs: DAY_MS },
  { label: '2 天', valueMs: 2 * DAY_MS },
  { label: '7 天', valueMs: 7 * DAY_MS }
];

/** 第二课堂间隔预设：项目更新较频繁，提供小时级选项 */
export const SECOND_CLASS_INTERVAL_OPTIONS: SyncIntervalOption[] = [
  { label: '20 分钟', valueMs: 20 * 60 * 1000 },
  { label: '1 小时', valueMs: HOUR_MS },
  { label: '3 小时', valueMs: 3 * HOUR_MS },
  { label: '6 小时', valueMs: 6 * HOUR_MS },
  { label: '12 小时', valueMs: 12 * HOUR_MS },
  { label: '1 天', valueMs: DAY_MS },
  { label: '2 天', valueMs: 2 * DAY_MS }
];

export const DEFAULT_ACADEMIC_INTERVAL_MS = DAY_MS;
export const DEFAULT_LIBRARY_INTERVAL_MS = 6 * HOUR_MS;
export const DEFAULT_SECOND_CLASS_INTERVAL_MS = 6 * HOUR_MS;

function isAcademic(id: SyncSourceId): boolean {
  return id === 'schedule' || id === 'exam';
}

export function intervalKeyFor(id: SyncSourceId): string {
  switch (id) {
    case 'schedule':
      return AUTO_SYNC_INTERVAL_SCHEDULE_KEY;
    case 'exam':
      return AUTO_SYNC_INTERVAL_EXAM_KEY;
    case 'library':
      return AUTO_SYNC_INTERVAL_LIBRARY_KEY;
    default:
      return AUTO_SYNC_INTERVAL_SECOND_CLASS_KEY;
  }
}

export function intervalOptionsFor(id: SyncSourceId): SyncIntervalOption[] {
  if (isAcademic(id)) {
    return ACADEMIC_INTERVAL_OPTIONS;
  }
  return id === 'secondClass' ? SECOND_CLASS_INTERVAL_OPTIONS : LIBRARY_INTERVAL_OPTIONS;
}

export function defaultIntervalMsFor(id: SyncSourceId): number {
  if (isAcademic(id)) {
    return DEFAULT_ACADEMIC_INTERVAL_MS;
  }
  return id === 'secondClass' ? DEFAULT_SECOND_CLASS_INTERVAL_MS : DEFAULT_LIBRARY_INTERVAL_MS;
}

/** 只接受预设值：历史值或脏数据回退默认，避免把任意毫秒数写进偏好 */
export function intervalMsFor(id: SyncSourceId): number {
  const fallback = defaultIntervalMsFor(id);
  const stored = UnifiedPreferences.getNumberSync(intervalKeyFor(id), fallback);
  const options = intervalOptionsFor(id);
  for (let i = 0; i < options.length; i++) {
    if (options[i].valueMs === stored) {
      return stored;
    }
  }
  return fallback;
}

/** 设置间隔；不在预设列表内时拒绝写入并返回 false */
export function setIntervalMsFor(id: SyncSourceId, valueMs: number): boolean {
  const options = intervalOptionsFor(id);
  for (let i = 0; i < options.length; i++) {
    if (options[i].valueMs === valueMs) {
      UnifiedPreferences.putSync(intervalKeyFor(id), valueMs);
      return true;
    }
  }
  return false;
}

export function intervalLabelFor(id: SyncSourceId): string {
  const current = intervalMsFor(id);
  const options = intervalOptionsFor(id);
  for (let i = 0; i < options.length; i++) {
    if (options[i].valueMs === current) {
      return options[i].label;
    }
  }
  return options[0].label;
}
