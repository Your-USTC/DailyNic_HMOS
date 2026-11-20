import { webview } from '@kit.ArkWeb';
import { rcp } from '@kit.RemoteCommunicationKit';
import { url } from '@kit.ArkTS';

import TgcStore from './TgcStore';
import { CAS_ORIGIN, COOKIE_REPOSITORY_ID, TGC_COOKIE_NAME } from './CasSession';

export interface WebCookieImportOptions {
  /** 导入 Cookie 的 path，默认 '/'；TGC 应传 '/cas/' */
  path?: string;
  maxAgeSeconds?: number;
  httpOnly?: boolean;
}

function hostOf(urlString: string): string {
  try {
    return new url.URL(urlString).hostname;
  } catch (error) {
    return '';
  }
}

/** 把 WebCookieManager 导出的 "a=1; b=2" 转成 Cookie 仓库可接受的条目 */
export function toResponseCookies(cookieText: string, urlString: string,
  options: WebCookieImportOptions = {}): rcp.ResponseCookie[] {
  const host = hostOf(urlString);
  if (host === '' || cookieText === '') {
    return [];
  }
  const result: rcp.ResponseCookie[] = [];
  const pairs = cookieText.split(';');
  for (let i = 0; i < pairs.length; i++) {
    const pair = pairs[i].trim();
    const eq = pair.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const cookie: rcp.ResponseCookie = {
      name: pair.substring(0, eq).trim(),
      value: pair.substring(eq + 1).trim(),
      domain: host,
      path: options.path ?? '/'
    };
    if (options.maxAgeSeconds !== undefined) {
      cookie.maxAge = options.maxAgeSeconds;
    }
    if (options.httpOnly === true) {
      cookie.httpOnly = true;
    }
    result.push(cookie);
  }
  return result;
}

/** 兜底完成后单向桥接：WebView Cookie → RCP Cookie 仓库 */
export async function importWebCookies(repository: rcp.CookieRepository, urlString: string,
  options: WebCookieImportOptions = {}): Promise<rcp.ResponseCookie[]> {
  let cookieText = '';
  try {
    cookieText = webview.WebCookieManager.fetchCookieSync(urlString);
  } catch (error) {
    return [];
  }
  const cookies = toResponseCookies(cookieText, urlString, options);
  if (cookies.length === 0) {
    return [];
  }
  try {
    await repository.setCookies(cookies);
  } catch (error) {
    return [];
  }
  return cookies;
}

/** 让手动页面复用自动更新的登录态；默认不调用，避免凭据扩散到渲染进程 */
export function syncTgcToWebView(tgc: string): void {
  if (tgc === '') {
    return;
  }
  try {
    webview.WebCookieManager.configCookieSync(`${CAS_ORIGIN}/cas/`, `${TGC_COOKIE_NAME}=${tgc}`);
  } catch (error) {
    // 渲染进程未启动时忽略
  }
}

export function clearWebCookies(): void {
  try {
    webview.WebCookieManager.clearAllCookiesSync();
  } catch (error) {
    // 无 Web 存储时忽略
  }
}

/** 设置页「清除网页登录状态」：RCP Cookie 仓库 + WebView Cookie + ASSET 中的 TGC 一起清理 */
export async function clearAllLoginState(): Promise<void> {
  try {
    const repository = rcp.CookieRepository.create(COOKIE_REPOSITORY_ID);
    await repository.deleteCookies();
  } catch (error) {
    // 仓库不存在或系统错误时继续清其余部分
  }
  TgcStore.delete();
  clearWebCookies();
}