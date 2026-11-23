import { rcp } from '@kit.RemoteCommunicationKit';
import { url } from '@kit.ArkTS';

import { CAS_HOST, CasSession, hostOf, SyncError, SyncErrorKind } from '../sync/CasSession';
import { IcAccount, parseAccountInfo, ReserveProtocolError } from './ReserveTypes';

/** 西区图书馆「学习空间预约」站点；https 已实测可用 */
export const IC_HOST = 'ic.lib.ustc.edu.cn';
export const IC_ORIGIN = `https://${IC_HOST}`;
const IC_API = `${IC_ORIGIN}/ic-web`;

const IC_OK = 0;
const IC_THROTTLE = 1;
const IC_NOT_LOGIN = 300;
const THROTTLE_RETRIES = 3;

/** 统一信封：{code, message, data, count}，code=0 为成功 */
interface IcEnvelope {
  code: number;
  message?: string;
  data?: Object;
  count?: number;
}

function envelopeOf(response: rcp.Response): IcEnvelope {
  const raw = response.toJSON();
  if (raw === null) {
    throw new SyncError(SyncErrorKind.Protocol, '学习空间响应无法解析');
  }
  const envelope = raw as IcEnvelope;
  if (typeof envelope.code !== 'number') {
    throw new SyncError(SyncErrorKind.Protocol, '学习空间响应缺少 code');
  }
  return envelope;
}

function envelopeMessage(envelope: IcEnvelope): string {
  const message = envelope.message;
  return typeof message === 'string' && message !== '' ? message : `code=${envelope.code}`;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}

function finalUrlOf(response: rcp.Response): string {
  const effective = response.effectiveUrl;
  return effective !== undefined ? effective.toString() : response.request.url.toString();
}

function isCasLoginPage(urlString: string): boolean {
  if (hostOf(urlString) !== CAS_HOST) {
    return false;
  }
  try {
    return new url.URL(urlString).pathname.startsWith('/cas/login');
  } catch (error) {
    return false;
  }
}

function parseAccount(envelope: IcEnvelope): IcAccount {
  try {
    return parseAccountInfo(envelope.data);
  } catch (error) {
    if (error instanceof ReserveProtocolError) {
      throw new SyncError(SyncErrorKind.Protocol, error.message);
    }
    const detail = error as Error;
    throw new SyncError(SyncErrorKind.Protocol,
      typeof detail.message === 'string' ? detail.message : '学习空间账号信息格式异常');
  }
}

/**
 * 学习空间预约站客户端：组合共享 CasSession，负责 ic-web 自己的 authcenter 握手
 * 与统一信封。房间/预约等业务接口在后续阶段接入。
 */
export class ReserveClient {
  private readonly cas: CasSession;
  private icReady: boolean = false;
  private account: IcAccount | null = null;

  constructor(cas: CasSession) {
    this.cas = cas;
  }

  /** ensureIc 成功后的身份；未建立会话为 null */
  currentAccount(): IcAccount | null {
    return this.account;
  }

  /**
   * 登录握手（对应 xtcli 的 Session.login）：
   * auth/address → 跟随 authcenter 链路 → 需要时 CAS 取票 → 重新取地址 → account/info。
   * Cookie 由共享仓库落盘，再次进入一般无需密码。
   */
  async ensureIc(): Promise<void> {
    if (this.icReady) {
      return;
    }
    this.account = null;
    await this.loginSite();
    const envelope = await this.request('account/info');
    if (envelope.code === IC_NOT_LOGIN) {
      // 站点会话可能已残留失效：清掉 ic Cookie 后整段重来一次
      await this.cas.clearSiteCookies(IC_HOST);
      await this.loginSite();
      const retry = await this.request('account/info');
      if (retry.code !== IC_OK) {
        throw new SyncError(SyncErrorKind.Session, `学习空间会话建立失败：${envelopeMessage(retry)}`);
      }
      this.account = parseAccount(retry);
    } else if (envelope.code === IC_OK) {
      this.account = parseAccount(envelope);
    } else {
      throw new SyncError(SyncErrorKind.Session, `学习空间会话建立失败：${envelopeMessage(envelope)}`);
    }
    this.icReady = true;
  }

  private async loginSite(): Promise<void> {
    const address = await this.loadAddress();
    if (!(await this.followAddress(address))) {
      return;
    }
    // 地址里的 token/uuid 一次性，取票后必须重新取一次再跟随
    await this.cas.ensureCas();
    const retryAddress = await this.loadAddress();
    if (await this.followAddress(retryAddress)) {
      throw new SyncError(SyncErrorKind.Session, '学习空间登录未完成（仍停留在 CAS 登录页）');
    }
  }

  private async loadAddress(): Promise<string> {
    const query = `finalAddress=${encodeURIComponent(`${IC_ORIGIN}/#/`)}` +
      `&errPageUrl=${encodeURIComponent(`${IC_ORIGIN}/#/error`)}` +
      `&manager=false&consoleType=16`;
    const envelope = await this.request('auth/address', query);
    if (envelope.code !== IC_OK) {
      throw new SyncError(SyncErrorKind.Session, `学习空间登录地址获取失败：${envelopeMessage(envelope)}`);
    }
    const data = envelope.data;
    if (typeof data !== 'string' || data === '') {
      throw new SyncError(SyncErrorKind.Protocol, '学习空间登录地址为空');
    }
    return data;
  }

  /** 地址按服务端返回原样请求（可能是 http）；返回 true 表示仍停在 CAS 登录页 */
  private async followAddress(address: string): Promise<boolean> {
    const response = await this.cas.fetch(address, {
      autoRedirect: true,
      maxRedirects: 10,
      timeoutMs: 20000
    });
    const finalUrl = finalUrlOf(response);
    if (isCasLoginPage(finalUrl)) {
      return true;
    }
    if (hostOf(finalUrl) !== IC_HOST) {
      throw new SyncError(SyncErrorKind.Session, `学习空间登录停留在 ${hostOf(finalUrl) || '未知地址'}`);
    }
    return false;
  }

  /** ic-web GET 的统一信封；只对「请求频繁」退避，300 由调用方决定是否重登 */
  private async request(path: string, query: string = '', throttle: number = 0): Promise<IcEnvelope> {
    const target = query === '' ? `${IC_API}/${path}` : `${IC_API}/${path}?${query}`;
    const response = await this.cas.fetch(target, { autoRedirect: false, timeoutMs: 20000 });
    const envelope = envelopeOf(response);
    if (envelope.code === IC_THROTTLE && envelopeMessage(envelope).includes('频繁') &&
      throttle < THROTTLE_RETRIES) {
      await sleep(1500 * (throttle + 1));
      return this.request(path, query, throttle + 1);
    }
    return envelope;
  }
}