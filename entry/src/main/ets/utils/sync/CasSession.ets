import { rcp } from '@kit.RemoteCommunicationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util, url } from '@kit.ArkTS';

import accountInfoProvider from '../Encryption';
import TgcStore from './TgcStore';
import { aesCbcEncrypt, aesEcbEncrypt, decodeBase64, encodeUtf8 } from './CryptoAes';

/** 同一标识的 CookieRepository 共享系统落盘的 Cookie 存储（约 30s 周期落盘） */
export const COOKIE_REPOSITORY_ID = 'ustc_auto_sync';

export const CAS_HOST = 'id.ustc.edu.cn';
export const CAS_ORIGIN = `https://${CAS_HOST}`;
export const CAS_LOGIN_URL = CAS_ORIGIN + '/cas/login';
export const EAMS_ORIGIN = 'https://jw.ustc.edu.cn';
export const EAMS_SERVICE = EAMS_ORIGIN + '/ucas-sso/login';
export const OPAC_URL = 'https://opac.lib.ustc.edu.cn/reader/book_lst.php';
export const YOUNG_ORIGIN = 'https://young.ustc.edu.cn';
export const YOUNG_SERVICE = YOUNG_ORIGIN + '/login/sc-wisdom-group-learning/';
export const YOUNG_API_PREFIX = YOUNG_ORIGIN + '/login/wisdom-group-learning-bg/';

export const TGC_COOKIE_NAME = 'SOURCEID_TGC';
export const TGC_COOKIE_DOMAIN = CAS_HOST;
/** 实测 TGC 的 path 为 /cas/，注入时保持一致，保证 CAS 各端点都能带上 */
export const TGC_COOKIE_PATH = '/cas/';
const TGC_MAX_AGE_SECONDS = 30 * 24 * 3600;

const DEFAULT_CONNECT_TIMEOUT_MS = 5000;
const DEFAULT_TRANSFER_TIMEOUT_MS = 10000;

const DESKTOP_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

/** 只允许访问校内白名单站点；启动 URL 与重定向后的最终 URL 都要校验 */
const ALLOWED_HOSTS: string[] = [
  CAS_HOST,
  'passport.ustc.edu.cn',
  'ic.lib.ustc.edu.cn',
  'jw.ustc.edu.cn',
  'opac.lib.ustc.edu.cn',
  'young.ustc.edu.cn',
  'www.bb.ustc.edu.cn'
];

export enum SyncErrorKind {
  /** 网络/超时等可重试错误 */
  Network = 'network',
  /** 账号或密码错误，不再重试，后续需要登录的任务一并终止 */
  NeedLogin = 'need_login',
  /** CAS 要求验证码或风控，需转可见页面兜底 */
  Challenge = 'challenge',
  /** 登录态建立失败（如 EAMS 未落在 /home、OPAC 停在登录页） */
  Session = 'session',
  /** 页面结构与预期不符（登录页缺字段、缺少 TGC 等） */
  Protocol = 'protocol',
  Cancelled = 'cancelled'
}

export class SyncError extends Error {
  readonly kind: SyncErrorKind;

  constructor(kind: SyncErrorKind, message: string) {
    super(message);
    this.name = 'SyncError';
    this.kind = kind;
  }
}

export interface SyncRequestOptions {
  method?: string;
  /** 默认 false；只有登录后跟随站点跳转（EAMS/OPAC）时打开 */
  autoRedirect?: boolean;
  maxRedirects?: number;
  timeoutMs?: number;
  headers?: rcp.RequestHeaders;
  body?: string;
  contentType?: string;
}

interface YoungLoginResponse {
  success?: boolean;
  message?: string;
  result?: YoungLoginResult;
}

interface YoungLoginResult {
  token?: string;
}

/** 青春科大登录前没有 access token，使用站点内置的固定回退 token 签名 */
const YOUNG_FALLBACK_TOKEN = 'kPBNkx0sSO3aIBaKDt9d2GJURVJfzFuP';

function headerText(value: string | string[] | undefined): string {
  if (value === undefined) {
    return '';
  }
  if (typeof value === 'string') {
    return value;
  }
  return value.length > 0 ? value[0] : '';
}

function charsetOf(contentType: string): string {
  const match = /charset\s*=\s*"?([^";\s]+)/i.exec(contentType);
  return match === null ? 'utf-8' : match[1].toLowerCase();
}

/** 按响应头 charset 解码（OPAC 曾出现非 utf-8 的可能，不能假定） */
export function responseText(response: rcp.Response): string {
  const body = response.body;
  if (body === undefined) {
    return response.toString() ?? '';
  }
  const bytes = new Uint8Array(body);
  try {
    return util.TextDecoder.create(charsetOf(headerText(response.headers['content-type']))).decodeToString(bytes);
  } catch (error) {
    return util.TextDecoder.create('utf-8').decodeToString(bytes);
  }
}

function parseUrl(value: string): url.URL | null {
  try {
    return new url.URL(value);
  } catch (error) {
    return null;
  }
}

export function hostOf(value: string): string {
  const parsed = parseUrl(value);
  return parsed === null ? '' : parsed.hostname;
}

function pathnameOf(value: string): string {
  const parsed = parseUrl(value);
  return parsed === null ? '' : parsed.pathname;
}

export function isAllowedUrl(value: string): boolean {
  return ALLOWED_HOSTS.includes(hostOf(value));
}

function isRedirect(statusCode: number): boolean {
  return statusCode >= 300 && statusCode < 400;
}

function firstGroup(pattern: RegExp, text: string): string {
  const match = pattern.exec(text);
  return match === null ? '' : match[1].trim();
}

function extractLoginCroypto(html: string): string {
  return firstGroup(/<p[^>]*id="login-croypto"[^>]*>([\s\S]*?)<\/p>/, html);
}

function extractLoginFlowKey(html: string): string {
  return firstGroup(/<p[^>]*id="login-page-flowkey"[^>]*>([\s\S]*?)<\/p>/, html);
}

function parseLoginError(html: string): string {
  const block = firstGroup(/<div[^>]*id="login-error-msg"[^>]*>([\s\S]*?)<\/div>/, html);
  const text = block.replace(/<[^>]+>/g, '').trim();
  return text === '' ? '账号或密码错误' : text;
}

function extractQueryParam(urlString: string, name: string): string {
  const queryIndex = urlString.indexOf('?');
  if (queryIndex < 0) {
    return '';
  }
  const hashIndex = urlString.indexOf('#', queryIndex);
  const query = hashIndex < 0
    ? urlString.substring(queryIndex + 1)
    : urlString.substring(queryIndex + 1, hashIndex);
  const pairs = query.split('&');
  for (let i = 0; i < pairs.length; i++) {
    const eq = pairs[i].indexOf('=');
    if (eq <= 0 || pairs[i].substring(0, eq) !== name) {
      continue;
    }
    try {
      return decodeURIComponent(pairs[i].substring(eq + 1));
    } catch (error) {
      return '';
    }
  }
  return '';
}

/** 青春科大签名：JSON 化（含 _t）后 AES-128-CBC，key 取 token 末 16 字符，iv 取倒数第 32~17 字符 */
export function signYoungParams(params: Record<string, string>, token: string, timestamp: number): string {
  const merged: Record<string, string | number> = {};
  const keys = Object.keys(params);
  for (let i = 0; i < keys.length; i++) {
    merged[keys[i]] = params[keys[i]];
  }
  merged['_t'] = timestamp;
  const key = encodeUtf8(token.slice(-16));
  const iv = encodeUtf8(token.slice(-32, -16));
  return aesCbcEncrypt(key, iv, JSON.stringify(merged));
}

/**
 * 一次自动更新唯一的 CAS 会话：持有 RCP Session 与 CookieRepository，
 * 负责 TGC 注入/保存、取票、各站点建会话。业务任务不直接拼登录参数。
 */
export class CasSession {
  private session: rcp.Session | null = null;
  private repository: rcp.CookieRepository | null = null;
  private inflight: Map<string, rcp.Request> = new Map();
  private cancelled: boolean = false;
  private closed: boolean = false;
  private tgc: string = '';
  private casReady: boolean = false;
  private passwordAttempted: boolean = false;
  private eamsReady: boolean = false;
  private youngToken: string = '';

  async open(): Promise<void> {
    if (this.closed) {
      throw new SyncError(SyncErrorKind.Cancelled, '会话已关闭');
    }
    if (this.session !== null) {
      return;
    }
    try {
      this.repository = rcp.CookieRepository.create(COOKIE_REPOSITORY_ID);
      const configuration: rcp.SessionConfiguration = {
        cookieRepository: this.repository,
        requestConfiguration: {
          transfer: {
            autoRedirect: false,
            timeout: { connectMs: DEFAULT_CONNECT_TIMEOUT_MS, transferMs: DEFAULT_TRANSFER_TIMEOUT_MS }
          }
        }
      };
      this.session = rcp.createSession(configuration);
    } catch (error) {
      const err = error as BusinessError;
      throw new SyncError(SyncErrorKind.Network, `创建网络会话失败(${err.code})`);
    }
    await this.restoreTgc();
  }

  /** 设置页判断是否还需要密码；TGC 是否可用单独看 hasTgc() */
  hasStoredCredentials(): boolean {
    return accountInfoProvider.getUID() !== '' && accountInfoProvider.getPassword() !== '';
  }

  hasTgc(): boolean {
    return this.tgc !== '' || TgcStore.load() !== '';
  }

  isCancelled(): boolean {
    return this.cancelled || this.closed;
  }

  cookieRepository(): rcp.CookieRepository | null {
    return this.repository;
  }

  /** 取票：TGC 无票时提交一次密码；密码错误不重试 */
  async getTicket(service: string): Promise<string> {
    this.throwIfCancelled();
    const ticket = await this.tryGetTicket(service);
    if (ticket !== '') {
      this.casReady = true;
      return ticket;
    }
    if (this.passwordAttempted) {
      throw new SyncError(SyncErrorKind.Session, '已有登录态但无法取票');
    }
    this.passwordAttempted = true;
    await this.loginWithPassword();
    const retry = await this.tryGetTicket(service);
    if (retry === '') {
      throw new SyncError(SyncErrorKind.Session, '登录后仍无法取票');
    }
    this.casReady = true;
    return retry;
  }

  /** 仅确认 TGC 可用；service 取已注册的教务 SSO，不访问教务页面 */
  async ensureCas(): Promise<void> {
    this.throwIfCancelled();
    await this.getTicket(EAMS_SERVICE);
  }

  async ensureEams(): Promise<void> {
    this.throwIfCancelled();
    if (this.eamsReady) {
      return;
    }
    const ticket = await this.getTicket(EAMS_SERVICE);
    const response = await this.fetch(`${EAMS_SERVICE}?ticket=${encodeURIComponent(ticket)}`, {
      autoRedirect: true,
      maxRedirects: 10,
      timeoutMs: 20000
    });
    const finalPath = pathnameOf(this.finalUrlOf(response));
    if (response.statusCode !== 200 || !finalPath.endsWith('/home')) {
      throw new SyncError(SyncErrorKind.Session, '教务系统登录未到达首页');
    }
    this.eamsReady = true;
  }

  /**
   * 建立 OPAC 会话：TGC 有效时允许跟随整条 OAuth2 授权码链，
   * 返回的响应就是最终的 book_lst.php 页面，调用方直接解析，避免重复请求。
   */
  async ensureOpac(): Promise<rcp.Response> {
    this.throwIfCancelled();
    if (!this.casReady) {
      await this.getTicket(EAMS_SERVICE);
    }
    const response = await this.fetch(OPAC_URL, {
      autoRedirect: true,
      maxRedirects: 15,
      timeoutMs: 20000
    });
    const finalUrl = this.finalUrlOf(response);
    if (hostOf(finalUrl) === CAS_HOST && pathnameOf(finalUrl).startsWith('/cas/login')) {
      throw new SyncError(SyncErrorKind.Session, '图书馆登录态已失效');
    }
    return response;
  }

  /** 换取青春科大 access token；token 不落盘，每次自动更新重新获取 */
  async ensureYoung(): Promise<string> {
    this.throwIfCancelled();
    if (this.youngToken !== '') {
      return this.youngToken;
    }
    const ticket = await this.getTicket(YOUNG_SERVICE);
    const timestamp = Date.now();
    const signed = signYoungParams({}, YOUNG_FALLBACK_TOKEN, timestamp);
    const target = `${YOUNG_API_PREFIX}cas/client/checkSsoLogin` +
      `?ticket=${encodeURIComponent(ticket)}` +
      `&service=${encodeURIComponent(YOUNG_SERVICE)}` +
      `&requestParams=${encodeURIComponent(signed)}` +
      `&_t=${timestamp}`;
    const response = await this.fetch(target, { autoRedirect: false, timeoutMs: 20000 });
    if (response.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Session, `青春科大登录返回 ${response.statusCode}`);
    }
    const raw = response.toJSON();
    if (raw === null) {
      throw new SyncError(SyncErrorKind.Protocol, '青春科大登录响应无法解析');
    }
    const body = raw as YoungLoginResponse;
    if (body.success !== true) {
      throw new SyncError(SyncErrorKind.Session, body.message ?? '青春科大登录失败');
    }
    const token = body.result?.token ?? '';
    if (token.length < 32) {
      throw new SyncError(SyncErrorKind.Protocol, '青春科大未返回可用 token');
    }
    this.youngToken = token;
    return token;
  }

  /** 青春科大带签名的 GET，供第二课堂任务使用 */
  async youngGet(path: string, params: Record<string, string>): Promise<rcp.Response> {
    const token = await this.ensureYoung();
    this.throwIfCancelled();
    const timestamp = Date.now();
    const signed = signYoungParams(params, token, timestamp);
    const relative = path.replace(/^\/+/, '');
    const separator = relative.includes('?') ? '&' : '?';
    const target = `${YOUNG_API_PREFIX}${relative}${separator}` +
      `requestParams=${encodeURIComponent(signed)}&_t=${timestamp}`;
    return this.fetch(target, {
      autoRedirect: false,
      timeoutMs: 20000,
      headers: { 'X-Access-Token': token }
    });
  }

  /** 兜底页面导出的 Cookie 回填仓库；其中 TGC 按实测属性归一化并落 ASSET */
  async importCookies(cookies: rcp.ResponseCookie[]): Promise<void> {
    if (cookies.length === 0) {
      return;
    }
    const repository = this.repository;
    if (repository === null) {
      return;
    }
    const toStore: rcp.ResponseCookie[] = [];
    for (let i = 0; i < cookies.length; i++) {
      const cookie = cookies[i];
      const value = cookie.value;
      if (cookie.name === TGC_COOKIE_NAME && value !== undefined && value !== '') {
        this.tgc = value;
        TgcStore.save(value);
        toStore.push({
          name: TGC_COOKIE_NAME,
          value: value,
          domain: TGC_COOKIE_DOMAIN,
          path: TGC_COOKIE_PATH,
          maxAge: TGC_MAX_AGE_SECONDS,
          httpOnly: true
        });
      } else {
        toStore.push(cookie);
      }
    }
    try {
      await repository.setCookies(toStore);
    } catch (error) {
      const err = error as BusinessError;
      console.warn(`写入 Cookie 失败(${err.code})`);
    }
  }

  /**
   * 只清某个站点的 Cookie，不动 TGC。RCP 的 deleteCookies 需要具体条目，
   * 没有按域名整删的接口，这里按站点已知的分区根路径逐个删除。
   */
  async clearSiteCookies(domain: string): Promise<void> {
    const repository = this.repository;
    if (repository === null) {
      return;
    }
    const paths: string[] = ['/', '/ic-web/', '/authcenter/'];
    for (let i = 0; i < paths.length; i++) {
      try {
        await repository.deleteCookiesByUrl(new url.URL(`https://${domain}${paths[i]}`));
      } catch (error) {
        // 清不掉也继续，随后重新握手失败会暴露为会话错误
      }
    }
  }

  /** 后台切换或用户取消时调用：终止在途请求，不写半成品 */
  cancel(): void {
    if (this.cancelled) {
      return;
    }
    this.cancelled = true;
    this.cancelInflight();
  }

  close(): void {
    const session = this.session;
    this.cancel();
    this.closed = true;
    this.session = null;
    if (session === null) {
      return;
    }
    try {
      session.cancel();
    } catch (error) {
      // 已无在途请求时忽略
    }
    try {
      session.close();
    } catch (error) {
      // 会话已关闭
    }
  }

  /** 带白名单、固定 UA 与超时的请求入口；最终 URL 同样要命中白名单 */
  async fetch(urlString: string, options: SyncRequestOptions = {}): Promise<rcp.Response> {
    this.throwIfCancelled();
    const session = this.session;
    if (session === null) {
      throw new SyncError(SyncErrorKind.Network, '网络会话尚未初始化');
    }
    if (!isAllowedUrl(urlString)) {
      throw new SyncError(SyncErrorKind.Protocol, '请求域名不在白名单内');
    }
    const headers: rcp.RequestHeaders = { 'user-agent': DESKTOP_UA };
    const extraHeaders = options.headers;
    if (extraHeaders !== undefined) {
      const keys = Object.keys(extraHeaders);
      for (let i = 0; i < keys.length; i++) {
        headers[keys[i]] = extraHeaders[keys[i]];
      }
    }
    if (options.body !== undefined && options.contentType !== undefined) {
      headers['content-type'] = options.contentType;
    }
    const configuration: rcp.Configuration = {
      transfer: {
        autoRedirect: options.autoRedirect ?? false,
        maxAutoRedirects: options.maxRedirects ?? 10,
        timeout: {
          connectMs: DEFAULT_CONNECT_TIMEOUT_MS,
          transferMs: options.timeoutMs ?? DEFAULT_TRANSFER_TIMEOUT_MS
        }
      }
    };
    const request = new rcp.Request(urlString, options.method ?? 'GET', headers, options.body,
      undefined, undefined, configuration);
    const response = await this.send(session, request);
    const finalUrl = this.finalUrlOf(response);
    if (!isAllowedUrl(finalUrl)) {
      throw new SyncError(SyncErrorKind.Protocol, '重定向目标不在白名单内');
    }
    return response;
  }

  private async send(session: rcp.Session, request: rcp.Request): Promise<rcp.Response> {
    this.inflight.set(request.id, request);
    try {
      return await session.fetch(request);
    } catch (error) {
      if (this.cancelled || this.closed) {
        throw new SyncError(SyncErrorKind.Cancelled, '同步已取消');
      }
      const err = error as BusinessError;
      throw new SyncError(SyncErrorKind.Network, `网络请求失败(${err.code})`);
    } finally {
      this.inflight.delete(request.id);
    }
  }

  private async restoreTgc(): Promise<void> {
    this.tgc = TgcStore.load();
    if (this.tgc === '') {
      return;
    }
    const repository = this.repository;
    if (repository === null) {
      return;
    }
    try {
      await repository.setCookies({
        name: TGC_COOKIE_NAME,
        value: this.tgc,
        domain: TGC_COOKIE_DOMAIN,
        path: TGC_COOKIE_PATH,
        maxAge: TGC_MAX_AGE_SECONDS,
        httpOnly: true
      });
    } catch (error) {
      // 注入失败按无 TGC 处理，静默回退密码登录
      this.tgc = '';
    }
  }

  private async tryGetTicket(service: string): Promise<string> {
    const target = `${CAS_LOGIN_URL}?service=${encodeURIComponent(service)}`;
    const response = await this.fetch(target, { autoRedirect: false, timeoutMs: 15000 });
    if (!isRedirect(response.statusCode)) {
      return '';
    }
    return extractQueryParam(headerText(response.headers['location']), 'ticket');
  }

  private async loginWithPassword(): Promise<void> {
    const uid = accountInfoProvider.getUID();
    const password = accountInfoProvider.getPassword();
    if (uid === '' || password === '') {
      throw new SyncError(SyncErrorKind.NeedLogin, '未保存统一身份认证账号');
    }
    const html = await this.loadLoginPage();
    const croypto = extractLoginCroypto(html);
    const flowKey = extractLoginFlowKey(html);
    if (croypto === '' || flowKey === '') {
      throw new SyncError(SyncErrorKind.Protocol, 'CAS 登录页结构已变化');
    }
    let encryptedPassword = '';
    let encryptedCaptcha = '';
    try {
      const key = decodeBase64(croypto);
      encryptedPassword = aesEcbEncrypt(key, password);
      encryptedCaptcha = aesEcbEncrypt(key, '{}');
    } catch (error) {
      throw new SyncError(SyncErrorKind.Protocol, 'CAS 登录参数加密失败');
    }
    const body = [
      'type=UsernamePassword',
      '_eventId=submit',
      `croypto=${encodeURIComponent(croypto)}`,
      `username=${encodeURIComponent(uid)}`,
      `password=${encodeURIComponent(encryptedPassword)}`,
      `captcha_payload=${encodeURIComponent(encryptedCaptcha)}`,
      `execution=${encodeURIComponent(flowKey)}`
    ].join('&');
    const response = await this.fetch(CAS_LOGIN_URL, {
      method: 'POST',
      autoRedirect: false,
      body: body,
      contentType: 'application/x-www-form-urlencoded',
      timeoutMs: 15000
    });
    if (isRedirect(response.statusCode)) {
      const tgc = await this.readTgc(response);
      if (tgc === '') {
        throw new SyncError(SyncErrorKind.Protocol, '登录成功但未取得 TGC');
      }
      this.tgc = tgc;
      TgcStore.save(tgc);
      return;
    }
    const text = responseText(response);
    if (text.includes('login-error-msg')) {
      throw new SyncError(SyncErrorKind.NeedLogin, parseLoginError(text));
    }
    // 非重定向且没有错误文案：视为验证码/风控，交给可见页面兜底
    throw new SyncError(SyncErrorKind.Challenge, 'CAS 登录需要验证码或额外验证');
  }

  /** 残留的失效 TGC 会让 /cas/login 直接 302：清掉 Cookie 后再取一次登录页 */
  private async loadLoginPage(): Promise<string> {
    let response = await this.fetch(CAS_LOGIN_URL, { autoRedirect: false, timeoutMs: 15000 });
    if (isRedirect(response.statusCode)) {
      await this.deleteTgcCookie();
      response = await this.fetch(CAS_LOGIN_URL, { autoRedirect: false, timeoutMs: 15000 });
    }
    if (response.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Network, `CAS 登录页返回 ${response.statusCode}`);
    }
    return responseText(response);
  }

  private async deleteTgcCookie(): Promise<void> {
    const repository = this.repository;
    if (repository !== null) {
      try {
        await repository.deleteCookies({
          name: TGC_COOKIE_NAME,
          domain: TGC_COOKIE_DOMAIN,
          path: TGC_COOKIE_PATH
        });
      } catch (error) {
        // 清不掉也继续，下一次取票仍会失败并暴露为会话错误
      }
    }
    this.tgc = '';
  }

  private async readTgc(response: rcp.Response): Promise<string> {
    const cookies = response.cookies;
    if (cookies !== undefined) {
      for (let i = 0; i < cookies.length; i++) {
        const value = cookies[i].value;
        if (cookies[i].name === TGC_COOKIE_NAME && value !== undefined) {
          return value;
        }
      }
    }
    const repository = this.repository;
    if (repository === null) {
      return '';
    }
    try {
      const list = await repository.getCookiesByUrl(new url.URL(`${CAS_ORIGIN}/cas/login`));
      for (let i = 0; i < list.length; i++) {
        const value = list[i].value;
        if (list[i].name === TGC_COOKIE_NAME && value !== undefined) {
          return value;
        }
      }
    } catch (error) {
      // 读不到按未取得处理
    }
    return '';
  }

  private finalUrlOf(response: rcp.Response): string {
    const effective = response.effectiveUrl;
    return effective !== undefined ? effective.toString() : response.request.url.toString();
  }

  private throwIfCancelled(): void {
    if (this.cancelled || this.closed) {
      throw new SyncError(SyncErrorKind.Cancelled, '同步已取消');
    }
  }

  private cancelInflight(): void {
    const session = this.session;
    if (session === null || this.inflight.size === 0) {
      return;
    }
    const requests: rcp.Request[] = [];
    this.inflight.forEach((request: rcp.Request): void => {
      requests.push(request);
    });
    if (requests.length === 0) {
      return;
    }
    try {
      session.cancel(requests);
    } catch (error) {
      // 在途请求可能已结束
    }
  }
}