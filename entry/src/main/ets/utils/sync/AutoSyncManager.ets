import { common } from '@kit.AbilityKit';

import UnifiedPreferences, {
  AUTO_SYNC_EXAM_KEY, AUTO_SYNC_LIBRARY_KEY, AUTO_SYNC_SCHEDULE_KEY, AUTO_SYNC_SECOND_CLASS_KEY
} from '../UnifyPreference';
import { CasSession, SyncError, SyncErrorKind } from './CasSession';
import * as SyncStatusStorage from './SyncStatusStorage';
import { SourceStatus, SyncContext, SyncResult, SyncSourceId, SyncState } from './SyncTypes';
import { intervalMsFor } from './SyncIntervals';
import scheduleSyncTask from './tasks/ScheduleSyncTask';
import examSyncTask from './tasks/ExamSyncTask';
import librarySyncTask from './tasks/LibrarySyncTask';
import secondClassSyncTask from './tasks/SecondClassSyncTask';

export type SyncRunReason = 'coldStart' | 'manual';

export interface SyncRunSummary {
  reason: SyncRunReason;
  /** 已有一轮在跑，本次直接返回 */
  alreadyRunning: boolean;
  cancelled: boolean;
  /** 本轮实际执行（或尝试）过的数据源 */
  results: SourceStatus[];
  /** 因未到用户选择的更新间隔而跳过的来源；不写状态文件 */
  throttled: SyncSourceId[];
}

/** 写库后广播的数据变更事件，参数为 SyncSourceId */
export const AUTO_SYNC_UPDATED_EVENT = 'autoSyncUpdated';

const SOURCE_ORDER: SyncSourceId[] = ['schedule', 'exam', 'library', 'secondClass'];

/** 单任务上限，与设计 §6.3 一致 */
function taskTimeoutMs(id: SyncSourceId): number {
  switch (id) {
    case 'schedule':
      return 30000;
    case 'exam':
      return 20000;
    case 'library':
      return 20000;
    case 'secondClass':
      return 20000;
    default:
      return 20000;
  }
}

/** 一轮队列的总时长上限：超时后剩余来源记 skipped，下次启动再跑 */
const TOTAL_QUEUE_LIMIT_MS = 90000;

/** 失败后的最短重试间隔：避免连续冷启动反复提交密码，与用户选择的更新间隔无关 */
const FAILURE_RETRY_MS = 10 * 60 * 1000;

interface StatusUpdate {
  state: SyncState;
  changed: number;
  message: string;
}

/** 看门狗超时：被放弃的尝试可能仍有在途请求，不能与后续任务共用同一会话 */
class TaskTimeoutError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'TaskTimeoutError';
  }
}

/** ArkTS 不允许在对象字面量里写方法，用类实现 SyncContext */
class TaskSyncContext implements SyncContext {
  readonly session: CasSession;
  readonly now: number;
  private readonly cancelledCheck: () => boolean;
  private abandoned: boolean = false;

  constructor(session: CasSession, cancelledCheck: () => boolean) {
    this.session = session;
    this.now = Date.now();
    this.cancelledCheck = cancelledCheck;
  }

  isCancelled(): boolean {
    return this.abandoned || this.cancelledCheck();
  }

  /** 超时后作废本次尝试：迟到的 fetch 结果不会再进入 apply */
  abandon(): void {
    this.abandoned = true;
  }
}

/**
 * 冷启动是否应执行该来源：
 * - 距上次成功未满用户选择的间隔 → 跳过；
 * - 上次是失败/需登录/需兜底且未满 10 分钟 → 跳过，避免连续冷启动反复尝试；
 * - skipped / interrupted 不算失败，下次冷启动直接重跑。
 */
function isDue(id: SyncSourceId, now: number): boolean {
  const status = SyncStatusStorage.getSourceStatus(id);
  const failed = status.state === 'failed' || status.state === 'need_login' || status.state === 'need_fallback';
  if (failed && status.lastAttemptAt > 0 && now - status.lastAttemptAt < FAILURE_RETRY_MS) {
    return false;
  }
  if (status.lastSuccessAt > 0 && now - status.lastSuccessAt < intervalMsFor(id)) {
    return false;
  }
  return true;
}

function isSourceEnabled(id: SyncSourceId): boolean {
  switch (id) {
    case 'schedule':
      return UnifiedPreferences.getBoolSync(AUTO_SYNC_SCHEDULE_KEY, true);
    case 'exam':
      return UnifiedPreferences.getBoolSync(AUTO_SYNC_EXAM_KEY, true);
    case 'library':
      return UnifiedPreferences.getBoolSync(AUTO_SYNC_LIBRARY_KEY, true);
    case 'secondClass':
      return UnifiedPreferences.getBoolSync(AUTO_SYNC_SECOND_CLASS_KEY, false);
    default:
      return false;
  }
}

function sourceLabel(id: SyncSourceId): string {
  switch (id) {
    case 'schedule':
      return '课表';
    case 'exam':
      return '考试';
    case 'library':
      return '图书借阅';
    case 'secondClass':
      return '第二课堂';
    default:
      return id;
  }
}

function cancelledError(): SyncError {
  return new SyncError(SyncErrorKind.Cancelled, '同步已取消');
}

/** fetch 完成后、apply 之前再确认一次取消，避免写半成品 */
function throwIfCancelled(context: SyncContext): void {
  if (context.isCancelled()) {
    throw cancelledError();
  }
}

async function runSource(id: SyncSourceId, context: SyncContext): Promise<SyncResult> {
  if (id === 'schedule') {
    const raw = await scheduleSyncTask.fetch(context);
    throwIfCancelled(context);
    return scheduleSyncTask.apply(raw);
  }
  if (id === 'exam') {
    const raw = await examSyncTask.fetch(context);
    throwIfCancelled(context);
    return examSyncTask.apply(raw);
  }
  if (id === 'library') {
    const raw = await librarySyncTask.fetch(context);
    throwIfCancelled(context);
    return librarySyncTask.apply(raw);
  }
  const raw = await secondClassSyncTask.fetch(context);
  throwIfCancelled(context);
  return secondClassSyncTask.apply(raw);
}

/** 普通 Error 没有 kind 字段，读不到就按未知错误处理 */
function syncErrorKind(error: Error): SyncErrorKind | null {
  const kind = (error as SyncError).kind;
  return typeof kind === 'string' ? kind : null;
}

function messageOf(error: Error): string {
  return error.message !== undefined && error.message !== '' ? error.message : '自动更新失败';
}

function toUpdate(result: SyncResult): StatusUpdate {
  if (result.skipped === true) {
    return { state: 'skipped', changed: 0, message: result.detail ?? '' };
  }
  if (result.pending === 'login') {
    return { state: 'need_login', changed: 0, message: result.detail ?? '需要重新登录' };
  }
  // 远程学期与指定目标不一致：未写库，等待用户确认，不算成功也不算失败
  if (result.pending === 'semesterMismatch') {
    return { state: 'skipped', changed: 0, message: result.detail ?? '远程学期与目标学期不一致' };
  }
  return { state: 'ok', changed: result.changed, message: result.detail ?? '' };
}

function toErrorUpdate(error: Error): StatusUpdate {
  const message = messageOf(error);
  const kind = syncErrorKind(error);
  if (kind === SyncErrorKind.NeedLogin) {
    return { state: 'need_login', changed: 0, message: message };
  }
  if (kind === SyncErrorKind.Challenge) {
    return { state: 'need_fallback', changed: 0, message: message };
  }
  if (kind === SyncErrorKind.Cancelled) {
    return { state: 'interrupted', changed: 0, message: message };
  }
  return { state: 'failed', changed: 0, message: message };
}

/**
 * 自动更新执行器：串行跑四个数据源，共享一个 CAS 会话，把 fetch 结果交给各任务的
 * apply 落盘，并把状态写入 SyncStatusStorage、在有变更时广播 autoSyncUpdated。
 * 总开关与冷启动条件由触发层判断，这里只按各来源开关执行。
 */
class AutoSyncManager {
  private context: common.Context | null = null;
  private session: CasSession | null = null;
  private running: boolean = false;
  private cancelled: boolean = false;

  init(context: common.Context): void {
    this.context = context;
  }

  isRunning(): boolean {
    return this.running;
  }

  /** 冷启动是否至少有一个来源已到更新间隔（触发层据此决定是否调用 runNow） */
  hasDueSource(now: number = Date.now()): boolean {
    return this.dueSources(now).length > 0;
  }

  /** 手动更新不受节流限制 */
  private selectSources(reason: SyncRunReason, now: number, summary: SyncRunSummary): SyncSourceId[] {
    const enabled = this.enabledSources();
    if (reason === 'manual') {
      return enabled;
    }
    const due: SyncSourceId[] = [];
    for (let i = 0; i < enabled.length; i++) {
      if (isDue(enabled[i], now)) {
        due.push(enabled[i]);
      } else {
        summary.throttled.push(enabled[i]);
      }
    }
    return due;
  }

  private dueSources(now: number): SyncSourceId[] {
    const enabled = this.enabledSources();
    const due: SyncSourceId[] = [];
    for (let i = 0; i < enabled.length; i++) {
      if (isDue(enabled[i], now)) {
        due.push(enabled[i]);
      }
    }
    return due;
  }

  /** App 进入后台或用户取消时调用：终止在途请求，剩余来源不再执行 */
  cancel(): void {
    this.cancelled = true;
    const session = this.session;
    if (session !== null) {
      session.cancel();
    }
  }

  async runNow(reason: SyncRunReason = 'manual'): Promise<SyncRunSummary> {
    const summary: SyncRunSummary = {
      reason: reason,
      alreadyRunning: false,
      cancelled: false,
      results: [],
      throttled: []
    };
    if (this.running) {
      summary.alreadyRunning = true;
      return summary;
    }
    const sources = this.selectSources(reason, Date.now(), summary);
    this.running = true;
    this.cancelled = false;
    this.session = new CasSession();
    try {
      await this.runQueue(summary, sources);
    } finally {
      const session = this.session;
      this.session = null;
      this.running = false;
      if (session !== null) {
        session.close();
      }
    }
    return summary;
  }

  private async runQueue(summary: SyncRunSummary, sources: SyncSourceId[]): Promise<void> {
    const startedAt = Date.now();
    if (sources.length === 0) {
      // 全部被节流时不刷新整轮时间，避免「上次更新」显示成本次
      if (summary.throttled.length === 0) {
        SyncStatusStorage.markRunFinished(startedAt);
      }
      return;
    }
    const session = this.session;
    if (session === null) {
      this.recordAll(sources, 'failed', '网络会话未初始化', summary);
      SyncStatusStorage.markRunFinished(Date.now());
      return;
    }
    try {
      await session.open();
    } catch (error) {
      this.recordAll(sources, 'failed', messageOf(error as Error), summary);
      SyncStatusStorage.markRunFinished(Date.now());
      return;
    }
    // 无凭据预检：既无 TGC 也无账号密码时不发起任何请求
    if (!session.hasStoredCredentials() && !session.hasTgc()) {
      this.recordAll(sources, 'need_login', '未设置统一身份认证账号', summary);
      SyncStatusStorage.markRunFinished(Date.now());
      return;
    }
    const deadline = startedAt + TOTAL_QUEUE_LIMIT_MS;
    let stop: 'need_login' | 'need_fallback' | 'cancelled' | '' = '';
    for (let i = 0; i < sources.length; i++) {
      const sourceId = sources[i];
      if (this.cancelled && stop === '') {
        stop = 'cancelled';
      }
      if (stop === 'cancelled') {
        this.record(sourceId, 'interrupted', 0, '同步已取消', summary);
        continue;
      }
      if (stop === 'need_login') {
        this.record(sourceId, 'skipped', 0, '账号或密码错误，本次已终止', summary);
        continue;
      }
      // 需要验证码时本轮无法继续，剩余来源同样等待兜底登录
      if (stop === 'need_fallback') {
        this.record(sourceId, 'need_fallback', 0, '等待完成登录验证', summary);
        continue;
      }
      if (Date.now() > deadline) {
        this.record(sourceId, 'skipped', 0, '超出本次更新总时长上限', summary);
        continue;
      }
      const update = await this.execute(sourceId, deadline);
      this.persist(sourceId, update, summary);
      if (update.state === 'need_login') {
        stop = 'need_login';
      } else if (update.state === 'need_fallback') {
        stop = 'need_fallback';
      } else if (update.state === 'interrupted') {
        stop = 'cancelled';
      } else if (update.state === 'ok' && update.changed > 0) {
        this.emitUpdated(sourceId);
      }
    }
    summary.cancelled = stop === 'cancelled' || this.cancelled;
    SyncStatusStorage.markRunFinished(Date.now());
  }

  private async execute(id: SyncSourceId, deadline: number): Promise<StatusUpdate> {
    const label = sourceLabel(id);
    let lastError: Error | null = null;
    // 首次尝试 + 一次重试；每次发起前都重新检查总时长上限
    for (let attempt = 0; attempt < 2; attempt++) {
      if (Date.now() >= deadline) {
        break;
      }
      const session = this.session;
      if (session === null) {
        lastError = new Error('网络会话不可用');
        break;
      }
      // 单任务上限与整轮剩余时间取较小值，避免最后一个任务拖过总时长上限
      const timeoutMs = Math.min(taskTimeoutMs(id), deadline - Date.now());
      try {
        return await this.runAttempt(id, session, timeoutMs, label);
      } catch (error) {
        const err = error as Error;
        lastError = err;
        if (this.cancelled || session.isCancelled()) {
          break;
        }
        if (err instanceof TaskTimeoutError) {
          // 看门狗放弃的尝试可能仍有在途请求，换会话后再重试
          const recycled = await this.recycleSession();
          if (!recycled) {
            if (this.cancelled) {
              return { state: 'interrupted', changed: 0, message: '同步已取消' };
            }
            break;
          }
        } else if (syncErrorKind(err) !== SyncErrorKind.Network) {
          break;
        }
      }
    }
    if (lastError === null) {
      return { state: 'skipped', changed: 0, message: '超出本次更新总时长上限' };
    }
    return toErrorUpdate(lastError);
  }

  /**
   * 看门狗超时后旧会话可能仍有未被取消的请求：关闭旧会话并换新会话，
   * 避免残留请求与后续来源并发修改同一份会话状态。
   * @return 新会话是否就绪
   */
  private async recycleSession(): Promise<boolean> {
    const previous = this.session;
    this.session = null;
    if (previous !== null) {
      previous.close();
    }
    if (this.cancelled) {
      return false;
    }
    const next = new CasSession();
    this.session = next;
    try {
      await next.open();
      return true;
    } catch (error) {
      next.close();
      if (this.session === next) {
        this.session = null;
      }
      return false;
    }
  }

  private runAttempt(id: SyncSourceId, session: CasSession, timeoutMs: number,
    label: string): Promise<StatusUpdate> {
    const context = new TaskSyncContext(session, (): boolean => {
      return this.cancelled || session.isCancelled();
    });
    return new Promise<StatusUpdate>((resolve, reject) => {
      let settled = false;
      const timer = setTimeout(() => {
        if (settled) {
          return;
        }
        settled = true;
        // 作废本次尝试，迟到的结果不会再 apply 写盘；会话由 execute 负责更换
        context.abandon();
        reject(new TaskTimeoutError(`${label}超时`));
      }, timeoutMs);
      runSource(id, context).then((result: SyncResult) => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        resolve(toUpdate(result));
      }).catch((error: Error) => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        reject(error);
      });
    });
  }

  private persist(id: SyncSourceId, update: StatusUpdate, summary: SyncRunSummary): SourceStatus {
    const status = SyncStatusStorage.recordSource(id, update.state, update.changed, update.message);
    summary.results.push(status);
    return status;
  }

  private record(id: SyncSourceId, state: SyncState, changed: number, message: string,
    summary: SyncRunSummary): void {
    summary.results.push(SyncStatusStorage.recordSource(id, state, changed, message));
  }

  private recordAll(sources: SyncSourceId[], state: SyncState, message: string, summary: SyncRunSummary): void {
    for (let i = 0; i < sources.length; i++) {
      this.record(sources[i], state, 0, message, summary);
    }
  }

  private emitUpdated(id: SyncSourceId): void {
    const context = this.context;
    if (context !== null) {
      context.eventHub.emit(AUTO_SYNC_UPDATED_EVENT, id);
    }
  }

  private enabledSources(): SyncSourceId[] {
    const result: SyncSourceId[] = [];
    for (let i = 0; i < SOURCE_ORDER.length; i++) {
      if (isSourceEnabled(SOURCE_ORDER[i])) {
        result.push(SOURCE_ORDER[i]);
      }
    }
    return result;
  }
}

export default new AutoSyncManager();