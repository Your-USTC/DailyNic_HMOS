
import { preferences } from '@kit.ArkData';

export const PREF_NAME = 'unified_preference';
export const CHAT_AUTO_TITLE_KEY = 'chatAutoTitle';
export const CHAT_SEND_ON_ENTER_KEY = 'chatSendOnEnter';
/** 单次回复中 AI 调用工具的次数上限 */
export const CHAT_TOOL_LIMIT_KEY = 'chatToolLimit';

export const LAST_DAY_KEY = 'lastDay';
export const TOTAL_DAYS_KEY = 'totalDays';
export const CONSECUTIVE_DAYS_KEY = 'consecutiveDays';
export const CONTENT_KEY = 'content';

export const millisecondsPerWeek = 604800000;

export const UID_KEY = 'studentUID';
export const PASSWORD_KEY = 'password';
export const REMIND_KEY = 'remindSetUID';
/** 用户昵称，仅用于首页标题栏问候语展示；未设置时为空 */
export const NICKNAME_KEY = 'nickname';
/** TGC 最近一次保存时间，仅用于设置页展示；TGC 本体在 ASSET 中 */
export const CAS_TGC_SAVED_AT_KEY = 'casTgcSavedAt';

/** 自动更新总开关，默认关闭 */
export const AUTO_SYNC_ENABLED_KEY = 'autoSyncEnabled';
export const AUTO_SYNC_SCHEDULE_KEY = 'autoSyncSchedule';
/** 自动更新课表的目标学期（semesterAttribute.createTime）；0 表示未指定 */
export const AUTO_SYNC_SEMESTER_KEY = 'autoSyncSemesterCreateTime';
/** 各数据源独立的更新间隔（毫秒），只接受 SyncIntervals 中的预设值 */
export const AUTO_SYNC_INTERVAL_SCHEDULE_KEY = 'autoSyncIntervalScheduleMs';
export const AUTO_SYNC_INTERVAL_EXAM_KEY = 'autoSyncIntervalExamMs';
export const AUTO_SYNC_INTERVAL_LIBRARY_KEY = 'autoSyncIntervalLibraryMs';
export const AUTO_SYNC_INTERVAL_SECOND_CLASS_KEY = 'autoSyncIntervalSecondClassMs';
export const AUTO_SYNC_EXAM_KEY = 'autoSyncExam';
export const AUTO_SYNC_LIBRARY_KEY = 'autoSyncLibrary';
export const AUTO_SYNC_SECOND_CLASS_KEY = 'autoSyncSecondClass';
export const SHOW_SECOND_CLASS_KEY = 'showSecondClass';
/** 第二课堂应用内提醒总开关，默认关闭；关闭时不求值、不显示提示条 */
export const SECOND_CLASS_REMIND_KEY = 'secondClassRemindEnabled';
export const AUTO_SYNC_ALLOW_FALLBACK_KEY = 'autoSyncAllowFallback';
/** 首页标题栏通知收件箱（条目与已处理记录），随本机状态变化，不参与备份导入导出 */
export const NOTICE_STORE_KEY = 'noticeStore';

class UnifiedPreferences {
  private preferences: preferences.Preferences | null = null;

  init(context: Context) {
    if (!this.preferences) {
      const options: preferences.Options = { name: PREF_NAME };
      try {
        this.preferences = preferences.getPreferencesSync(context, options);
      } catch (error) {
        console.error(`getPreferencesSync ERROR: [${error.name}] ${error.message}`);
      }
    }
  }

  putSync(key: string, value: string | number | boolean, flush: boolean = true) {
    try {
      this.preferences?.putSync(key, value);
    } catch (error) {
      console.error(`putSync ERROR: [${error.name}] ${error.message}`);
    }
    if (flush)
      this.flush();    // 可选：立即持久化
  }

  getSync(key: string, defaultValue: string = ''): string {
    try {
      return (this.preferences?.getSync(key, defaultValue) ?? defaultValue) as string;
    } catch (error) {
      console.error(`getSync ERROR: [${error.name}] ${error.message}`);
      return '';
    }
  }

  getBoolSync(key: string, defaultValue: boolean): boolean {
    try {
      return (this.preferences?.getSync(key, defaultValue) ?? defaultValue) as boolean;
    } catch (error) {
      console.error(`getSync ERROR: [${error.name}] ${error.message}`);
      return defaultValue;
    }
  }

  getNumberSync(key: string, defaultValue: number): number {
    try {
      return (this.preferences?.getSync(key, defaultValue) ?? defaultValue) as number;
    } catch (error) {
      console.error(`getSync ERROR: [${error.name}] ${error.message}`);
      return defaultValue;
    }
  }

  hasSync(key: string): boolean {
    try {
      return this.preferences?.hasSync(key) as boolean;
    } catch (error) {
      console.error(`hasSync ERROR: [${error.name}] ${error.message}`);
      return false;
    }
  }

  /** 全部键值快照，用于导入导出；未初始化或读取失败时返回空对象 */
  getAllSync(): Record<string, Object> {
    try {
      return (this.preferences?.getAllSync() ?? {}) as Record<string, Object>;
    } catch (error) {
      console.error(`getAllSync ERROR: [${error.name}] ${error.message}`);
      return {};
    }
  }

  flush() {
    this.preferences?.flush()
      .catch((error: Error) => {
        console.error(`preferences flush ERROR: [${error.name}] ${error.message}`)
      })
  }

  clear() {
    this.preferences?.clearSync();
    this.flush();
  }

  deleteSync(key: string) {
    this.preferences?.deleteSync(key);
    this.flush();
  }

  preferenceInstance(): preferences.Preferences | null {
    return this.preferences;
  }
}

export default new UnifiedPreferences();
