import { rcp } from '@kit.RemoteCommunicationKit';
import { CasSession } from './CasSession';

/** 四个自动更新数据源，与设计文档 §6.5 一致 */
export type SyncSourceId = 'schedule' | 'exam' | 'library' | 'secondClass';

export type SyncState = 'idle' | 'running' | 'ok' | 'skipped' | 'need_login'
  | 'need_fallback' | 'failed' | 'interrupted';

export interface SyncResult {
  changed: number;
  /** 需要用户确认的后续动作，例如远程学期与用户指定的目标学期不一致 */
  pending?: 'semesterMismatch' | 'login' | null;
  /** 本次任务按设计条件跳过，未发起对应数据请求 */
  skipped?: boolean;
  detail?: string;
}

export interface SyncContext {
  session: CasSession;
  now: number;
  isCancelled(): boolean;
}

/** 单个数据源最近一次执行结果，持久化在 syncStatus.json，供设置页展示 */
export interface SourceStatus {
  lastAttemptAt: number;
  lastSuccessAt: number;
  state: SyncState;
  changed: number;
  /** 仅用于设置页展示，不含账号密码/TGC */
  message: string;
}

/** ArkTS 不允许对象字面量对应 Record，这里用显式接口承载四个来源 */
export interface SourceStatusMap {
  schedule: SourceStatus;
  exam: SourceStatus;
  library: SourceStatus;
  secondClass: SourceStatus;
}

export interface SyncStatusSnapshot {
  lastRunAt: number;
  sources: SourceStatusMap;
}

export type FallbackKind = 'login' | 'source';

export interface FallbackRequest {
  requestId: string;
  kind: FallbackKind;
  sourceId?: SyncSourceId;
  entryUrl: string;
  /** 到达此前缀视为成功 */
  targetPrefix: string;
  /** kind='source' 时到达目标后执行，返回字符串 */
  extractScript?: string;
  /** 可选页面标题；缺省按 kind 使用自动更新文案 */
  title?: string;
}

export interface FallbackResult {
  requestId: string;
  ok: boolean;
  raw?: string;
  cookies?: rcp.ResponseCookie[];
  detail?: string;
}

export interface SyncFallbackHost {
  run(request: FallbackRequest): Promise<FallbackResult>;
}

export interface SyncFallbackSpec<R> {
  request: FallbackRequest;
  parse: (raw: string) => R;
}

/** 每个数据源一个适配器：声明需要哪种会话、如何取数、如何幂等入库、HTTP 失败时如何兜底 */
export interface SyncTask<R> {
  readonly id: SyncSourceId;
  /** 需要哪种站点会话；null 表示仅需 TGC */
  readonly service: 'eams' | 'opac' | 'young' | null;
  fetch(ctx: SyncContext): Promise<R>;
  /** 解析并写库，必须幂等 */
  apply(raw: R): SyncResult;
  /** HTTP 不可用时的兜底；不设置表示不兜底 */
  fallback?: SyncFallbackSpec<R>;
}