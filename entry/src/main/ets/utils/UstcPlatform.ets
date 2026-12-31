import { http } from '@kit.NetworkKit';
import { DEFAULT_CONTEXT_TOKENS, Provider, ThinkingMode } from './ChatProtocol';

export const USTC_ENDPOINT: string = 'https://api.llm.ustc.edu.cn/v1/chat/completions';
export const USTC_MODELS_URL: string = 'https://api.llm.ustc.edu.cn/v1/models';
export const USTC_KEY_INFO_URL: string = 'https://api.llm.ustc.edu.cn/key/info';
export const USTC_CONSOLE_ORIGIN: string = 'https://llm.ustc.edu.cn';
export const USTC_CONSOLE_KEYS_URL: string = 'https://llm.ustc.edu.cn/?workspace=keys&keyTab=issued';
export const USTC_ID_PREFIX: string = 'ustc:';

const SECRET_PATTERN: RegExp = /^sk-[!-~]{13,}$/;
const ID_PATTERN: RegExp = /^[A-Za-z0-9-]{1,64}$/;
const MODEL_PATTERN: RegExp = /^[A-Za-z0-9._/-]{1,64}$/;

export interface UstcKeyRow {
  id: string;
  name: string;
  status: string;
  state: string;
  reveal: boolean;
  expires: string;
}

export interface UstcKeyPayload {
  authed: boolean;
  rows: UstcKeyRow[];
}

export interface UstcMode {
  call: string;
  mode: string;
}

export interface UstcDelivery {
  id: string;
  key: string;
  modes: UstcMode[];
}

export interface UstcKeyUsage {
  spend: number;
  maxBudget: number | null;
  resetAt: string;
  rpmLimit: number | null;
  maxParallelRequests: number | null;
  blocked: boolean;
}

interface RawKeyUsage {
  spend?: number;
  max_budget?: number | null;
  budget_reset_at?: string;
  rpm_limit?: number | null;
  max_parallel_requests?: number | null;
  blocked?: boolean;
}

interface RawKeyInfo {
  info?: RawKeyUsage;
}

interface RawKeyRow {
  id?: string;
  name?: string;
  status?: string;
  state?: string;
  reveal?: boolean;
  expires?: string;
}

interface RawKeyPayload {
  authed?: boolean;
  rows?: RawKeyRow[];
}

interface RawMode {
  call?: string;
  mode?: string;
}

interface RawDelivery {
  id?: string;
  key?: string;
  modes?: RawMode[];
}

interface RawModel {
  id?: string;
  mode?: string;
}

interface RawModelList {
  data?: RawModel[];
}

export function isBuiltin(item: Provider): boolean {
  return item.id.startsWith(USTC_ID_PREFIX);
}

export function builtinProvider(model: string): Provider {
  return { id: USTC_ID_PREFIX + model, name: 'USTC/' + model, endpoint: USTC_ENDPOINT, model: model,
    contextTurns: 0, contextTokens: DEFAULT_CONTEXT_TOKENS, thinkingMode: ThinkingMode.Unset, multimodal: true };
}

export function usableKey(row: UstcKeyRow): boolean {
  return row.status === 'active' && row.state === 'available' && row.reveal;
}

export function keyStateLabel(row: UstcKeyRow): string {
  if (row.status !== 'active') return '\udb80\udd0a 已停用或已过期，无法使用';
  if (row.state !== 'available') return '\udb80\udd0a 网页没有记录完整密钥，无法自动获取';
  if (!row.reveal) return '\udb80\udd0a 不被允许查看完整密钥';
  return row.expires ? `\udb80\udc0f 有效期至 ${row.expires.slice(0, 10)}` : '\udb80\udc0f 可以使用';
}

export function parseKeyPayload(text: string): UstcKeyPayload {
  const rows: UstcKeyRow[] = [];
  let authed = false;
  try {
    const payload = JSON.parse(text) as RawKeyPayload;
    authed = payload.authed === true;
    for (const row of payload.rows ?? []) {
      const id: string = typeof row.id === 'string' ? row.id : '';
      if (!ID_PATTERN.test(id) || rows.some((item: UstcKeyRow) => item.id === id)) continue;
      rows.push({ id: id, name: typeof row.name === 'string' ? row.name : '',
        status: typeof row.status === 'string' ? row.status : '',
        state: typeof row.state === 'string' ? row.state : '',
        reveal: row.reveal === true, expires: typeof row.expires === 'string' ? row.expires : '' });
    }
  } catch {
    return { authed: false, rows: [] };
  }
  return { authed: authed, rows: rows };
}

export function parseDelivery(text: string): UstcDelivery | undefined {
  try {
    const raw = JSON.parse(text) as RawDelivery;
    const id: string = typeof raw.id === 'string' ? raw.id : '';
    const key: string = typeof raw.key === 'string' ? raw.key : '';
    if (!ID_PATTERN.test(id) || !SECRET_PATTERN.test(key)) return undefined;
    const modes: UstcMode[] = [];
    for (const item of raw.modes ?? []) {
      const call: string = typeof item.call === 'string' ? item.call : '';
      if (!MODEL_PATTERN.test(call)) continue;
      modes.push({ call: call, mode: typeof item.mode === 'string' ? item.mode : '' });
    }
    return { id: id, key: key, modes: modes };
  } catch {
    return undefined;
  }
}

/** 网关按密钥过滤后的模型列表，只保留两侧都未标记为非对话的模型 */
export async function ustcChatModels(key: string, modes: UstcMode[]): Promise<string[]> {
  const request = http.createHttp();
  try {
    const response = await request.request(USTC_MODELS_URL, {
      method: http.RequestMethod.GET,
      header: { 'Authorization': 'Bearer ' + key, 'Accept': 'application/json' },
      usingCache: false, connectTimeout: 15000, readTimeout: 30000
    });
    if (response.responseCode === 401 || response.responseCode === 403) throw new Error('这把 Key 已失效或没有调用权限');
    if (response.responseCode !== 200) throw new Error('获取模型列表失败（' + response.responseCode + '）');
    const text: string = typeof response.result === 'string' ? String(response.result) : JSON.stringify(response.result);
    const list = JSON.parse(text) as RawModelList;
    const consoleModes: Map<string, string> = new Map<string, string>();
    for (const item of modes) consoleModes.set(item.call, item.mode);
    const ids: string[] = [];
    for (const item of list.data ?? []) {
      const id: string = typeof item.id === 'string' ? item.id : '';
      if (!MODEL_PATTERN.test(id) || ids.includes(id)) continue;
      const gatewayMode: string = typeof item.mode === 'string' ? item.mode : '';
      const consoleMode: string = consoleModes.get(id) ?? '';
      if ((gatewayMode && gatewayMode !== 'chat') || (consoleMode && consoleMode !== 'chat')) continue;
      ids.push(id);
    }
    return ids;
  } finally {
    request.destroy();
  }
}

export function parseKeyUsage(text: string): UstcKeyUsage | undefined {
  try {
    const raw = JSON.parse(text) as RawKeyInfo;
    const info = raw.info;
    if (!info || typeof info.spend !== 'number') return undefined;
    return {
      spend: info.spend,
      maxBudget: typeof info.max_budget === 'number' ? info.max_budget : null,
      resetAt: typeof info.budget_reset_at === 'string' ? info.budget_reset_at : '',
      rpmLimit: typeof info.rpm_limit === 'number' ? info.rpm_limit : null,
      maxParallelRequests: typeof info.max_parallel_requests === 'number' ? info.max_parallel_requests : null,
      blocked: info.blocked === true
    };
  } catch {
    return undefined;
  }
}

/** 网关 key/info 是 API Key 身份唯一可读的用量与额度接口，spend 为当前日额度窗口内的花费 */
export async function ustcKeyUsage(key: string): Promise<UstcKeyUsage> {
  const request = http.createHttp();
  try {
    let response: http.HttpResponse;
    try {
      response = await request.request(USTC_KEY_INFO_URL, {
        method: http.RequestMethod.GET,
        header: { 'Authorization': 'Bearer ' + key, 'Accept': 'application/json' },
        usingCache: false, connectTimeout: 15000, readTimeout: 30000
      });
    } catch {
      throw new Error('无法连接学校平台，请检查网络或 iWAN');
    }
    if (response.responseCode === 401 || response.responseCode === 403) throw new Error('这把 Key 已失效或没有调用权限');
    if (response.responseCode !== 200) throw new Error('获取用量失败（' + response.responseCode + '）');
    const text: string = typeof response.result === 'string' ? String(response.result) : JSON.stringify(response.result);
    const usage = parseKeyUsage(text);
    if (!usage) throw new Error('获取用量失败，请稍后重试');
    return usage;
  } finally {
    request.destroy();
  }
}

export function yuanLabel(value: number): string {
  const digits: string = Math.abs(value).toFixed(4).replace(/\.?0+$/, '');
  return (value < 0 ? '-¥' : '¥') + digits;
}

/** 平台重置时间按北京时间展示 */
export function resetTimeLabel(resetAt: string): string {
  const time = Date.parse(resetAt);
  if (!Number.isFinite(time)) return '';
  const date = new Date(time + 8 * 3600 * 1000);
  const pad = (value: number): string => String(value).padStart(2, '0');
  return `${date.getUTCFullYear()}-${pad(date.getUTCMonth() + 1)}-${pad(date.getUTCDate())} ` +
    `${pad(date.getUTCHours())}:${pad(date.getUTCMinutes())}`;
}
