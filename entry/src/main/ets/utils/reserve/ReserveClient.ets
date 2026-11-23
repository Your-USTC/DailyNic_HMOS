import { rcp } from '@kit.RemoteCommunicationKit';
import { url } from '@kit.ArkTS';

import { CAS_HOST, CasSession, hostOf, SyncError, SyncErrorKind } from '../sync/CasSession';
import { IcAccount, IcMember, IcReservation, IcRoom, parseAccountInfo, parseMembers, parseReservations,
  parseRooms, ReserveProtocolError } from './ReserveTypes';
import { formatQueryDate, myReservations as filterMyReservations, ReservationQueryRange, reservationQueryRange,
  RESV_MAX_PAGES, RESV_PAGE_GAP_MS, RESV_PAGE_SIZE, shouldStopPaging } from './ReserveLogic';

/** 西区图书馆「学习空间预约」站点；https 已实测可用 */
export const IC_HOST = 'ic.lib.ustc.edu.cn';
export const IC_ORIGIN = `https://${IC_HOST}`;
const IC_API = `${IC_ORIGIN}/ic-web`;

const IC_OK = 0;
const IC_THROTTLE = 1;
const IC_NOT_LOGIN = 300;
const THROTTLE_RETRIES = 3;
/** 我的预约查询的状态过滤，与网页端一致 */
const RESV_NEED_STATUS = 8582;

/** 业务码非 0 且已排除未登录/频繁：消息原样交给 UI，不改写服务端口径 */
export class ReserveApiError extends Error {
  readonly code: number;

  constructor(code: number, message: string) {
    super(message);
    this.name = 'ReserveApiError';
    this.code = code;
  }
}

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

function protocolSyncError(error: Error): SyncError {
  if (error instanceof ReserveProtocolError) {
    return new SyncError(SyncErrorKind.Protocol, error.message);
  }
  return new SyncError(SyncErrorKind.Protocol,
    error.message !== '' ? error.message : '学习空间数据格式异常');
}

function parseAccount(envelope: IcEnvelope): IcAccount {
  try {
    return parseAccountInfo(envelope.data);
  } catch (error) {
    throw protocolSyncError(error as Error);
  }
}

function parseRoomList(envelope: IcEnvelope): IcRoom[] {
  try {
    return parseRooms(envelope.data);
  } catch (error) {
    throw protocolSyncError(error as Error);
  }
}

function parseMemberHits(envelope: IcEnvelope): IcMember[] {
  try {
    return parseMembers(envelope.data);
  } catch (error) {
    throw protocolSyncError(error as Error);
  }
}

function parseReservationList(envelope: IcEnvelope): IcReservation[] {
  try {
    return parseReservations(envelope.data);
  } catch (error) {
    throw protocolSyncError(error as Error);
  }
}

/** 分页终止用的总数；字段缺失或非数字按未知处理 */
function totalOf(envelope: IcEnvelope): number | null {
  const count = envelope.count;
  return typeof count === 'number' && Number.isFinite(count) ? count : null;
}

/**
 * 学习空间预约站客户端：组合共享 CasSession，负责 ic-web 自己的 authcenter 握手
 * 与统一信封。本阶段接入只读接口（房间 / 成员 / 我的预约）。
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

  /** 某天某室型的房间、预约规则与占用；labId 为空表示不按楼层过滤 */
  async fetchRooms(kindId: number, day: number, labId: string = ''): Promise<IcRoom[]> {
    const query = `sysKind=1&resvDates=${formatQueryDate(day)}&page=1&pageSize=100` +
      `&kindIds=${kindId}&labId=${encodeURIComponent(labId)}`;
    return parseRoomList(await this.icGet('reserve', query, '查询房间失败'));
  }

  /** 成员工号搜索；命中过滤与唯一性判断由 ReserveLogic.pickMember 负责 */
  async searchMember(keyword: string): Promise<IcMember[]> {
    const key = keyword.trim().toUpperCase();
    const query = `key=${encodeURIComponent(key)}&page=1&pageNum=10`;
    return parseMemberHits(await this.icGet('account/getMembers', query, '查询成员失败'));
  }

  /**
   * 我的预约：按天范围翻页拉取，去重后只保留我发起的与我参与的。
   * days 为 null 表示全部历史；onlyMine 为 true 时排除「参与」。
   */
  async myReservations(days: number | null, onlyMine: boolean = false): Promise<IcReservation[]> {
    const account = await this.requireAccount();
    const rows = await this.fetchReservationPages(reservationQueryRange(days));
    return filterMyReservations(rows, account.accNo, !onlyMine);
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

  /** 幂等读：300 时清 ic Cookie 重登一次；其余非 0 抛业务错误，消息原样保留 */
  private async icGet(path: string, query: string, failure: string): Promise<IcEnvelope> {
    await this.ensureIc();
    let envelope = await this.request(path, query);
    if (envelope.code === IC_NOT_LOGIN) {
      await this.cas.clearSiteCookies(IC_HOST);
      this.icReady = false;
      await this.ensureIc();
      envelope = await this.request(path, query);
      if (envelope.code === IC_NOT_LOGIN) {
        throw new SyncError(SyncErrorKind.Session, `${failure}：登录态已失效，请重新登录`);
      }
    }
    if (envelope.code !== IC_OK) {
      throw new ReserveApiError(envelope.code, `${failure}：${envelopeMessage(envelope)}`);
    }
    return envelope;
  }

  private async requireAccount(): Promise<IcAccount> {
    await this.ensureIc();
    const account = this.account;
    if (account === null) {
      throw new SyncError(SyncErrorKind.Session, '学习空间身份未就绪');
    }
    return account;
  }

  /** 每页 100，页间 400ms；空页、已满 count 或不足一页时停止，超过 20 页视为读取上限 */
  private async fetchReservationPages(range: ReservationQueryRange): Promise<IcReservation[]> {
    const rows: IcReservation[] = [];
    for (let page = 1; page <= RESV_MAX_PAGES; page++) {
      if (page > 1) {
        await sleep(RESV_PAGE_GAP_MS);
      }
      const query = `beginDate=${range.beginDate}&endDate=${range.endDate}` +
        `&needStatus=${RESV_NEED_STATUS}&page=${page}&pageNum=${RESV_PAGE_SIZE}` +
        `&orderKey=gmt_create&orderModel=desc`;
      const envelope = await this.icGet('reserve/resvInfo', query, '查询预约失败');
      const batch = parseReservationList(envelope);
      for (let i = 0; i < batch.length; i++) {
        rows.push(batch[i]);
      }
      if (shouldStopPaging(rows.length, totalOf(envelope), batch.length)) {
        return rows;
      }
    }
    throw new SyncError(SyncErrorKind.Protocol, '预约记录超过单次读取上限，未能完整查询');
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