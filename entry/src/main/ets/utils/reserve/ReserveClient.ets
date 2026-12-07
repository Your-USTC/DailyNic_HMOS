import { rcp } from '@kit.RemoteCommunicationKit';
import { url } from '@kit.ArkTS';

import { CAS_HOST, CasSession, hostOf, SyncError, SyncErrorKind } from '../sync/CasSession';
import { IcAccount, IcMember, IcProfileStats, IcReservation, IcRoom, parseAccountInfo, parseCountData,
  parseMembers, parseRecordList, parseReservations, parseRooms, ReserveProtocolError, ResvCancelBody,
  ResvPayload } from './ReserveTypes';
import { formatQueryDate, myReservations as filterMyReservations, ReservationQueryRange, reservationQueryRange,
  RESV_MAX_PAGES, RESV_PAGE_GAP_MS, RESV_PAGE_SIZE, shouldStopPaging, assertRoomTimes } from './ReserveLogic';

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
/** 身份/信用面板三个接口之间的间隔，避免触发站内频控 */
const PROFILE_GAP_MS = 300;

/** 验证码兜底：返回 true 表示用户已在网页完成登录并回填 Cookie */
export type ReserveChallengeHandler = () => Promise<boolean>;

/** 业务码非 0 且已排除未登录/频繁：消息原样交给 UI，不改写服务端口径 */
export class ReserveApiError extends Error {
  readonly code: number;

  constructor(code: number, message: string) {
    super(message);
    this.name = 'ReserveApiError';
    this.code = code;
  }
}

/** 写请求已发出但网络中断/超时：服务端是否受理未知，页面须先刷新确认，不能自动重试 */
export class ReserveOutcomeUnknownError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ReserveOutcomeUnknownError';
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
    const rooms = parseRooms(envelope.data);
    for (let i = 0; i < rooms.length; i++) {
      assertRoomTimes(rooms[i]);
    }
    return rooms;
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

function parseRecordEnvelope(envelope: IcEnvelope, label: string): Object[] {
  try {
    return parseRecordList(envelope.data, label);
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
 * 与统一信封。房间 / 成员 / 我的预约只读，预约与取消为写接口。
 */
export class ReserveClient {
  private readonly cas: CasSession;
  private readonly onChallenge: ReserveChallengeHandler | undefined;
  private icReady: boolean = false;
  private account: IcAccount | null = null;

  constructor(cas: CasSession, onChallenge?: ReserveChallengeHandler) {
    this.cas = cas;
    this.onChallenge = onChallenge;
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
   * 身份/信用面板：未结束预约数、违约/处罚、最近 10 条信用明细。
   * 三者串行请求并留间隔；任一接口非 0 直接按服务端 message 抛错。
   */
  async stats(): Promise<IcProfileStats> {
    const countEnvelope = await this.icGet('reserve/count', '', '查询预约计数失败');
    await sleep(PROFILE_GAP_MS);
    const punishEnvelope = await this.icGet('reserve/punishInfo', '', '查询违约记录失败');
    await sleep(PROFILE_GAP_MS);
    const creditEnvelope = await this.icGet('creditRec/getOwn', 'page=1&pageNum=10', '查询信用记录失败');
    return {
      activeCount: parseCountData(countEnvelope.data),
      punishments: parseRecordEnvelope(punishEnvelope, '学习空间违约记录'),
      credits: parseRecordEnvelope(creditEnvelope, '学习空间信用记录')
    };
  }

  /**
   * 提交预约。网络错误若发生在请求发出后，抛 ReserveOutcomeUnknownError：
   * 请求可能已被受理，页面须提示「结果未知」，先刷新我的预约再决定是否重提；
   * 登录等发送前阶段的失败原样抛出。
   */
  async book(payload: ResvPayload): Promise<void> {
    await this.icPostJson('reserve', JSON.stringify(payload), '提交预约失败');
  }

  /** 取消我发起的预约；body 只有 uuid，是否已过截止由服务端裁决 */
  async cancel(uuid: string): Promise<void> {
    const body: ResvCancelBody = { uuid: uuid };
    await this.icPostJson('reserve/delete', JSON.stringify(body), '取消预约失败');
  }

  /**
   * 登录握手（对应 xtcli 的 Session.login）：
   * auth/address → 跟随 authcenter 链路 → 需要时 CAS 取票 → 重新取地址 → account/info。
   * Cookie 由共享仓库落盘，再次进入一般无需密码。CAS 要求验证码时交给页面的
   * 兜底回调完成网页登录，回填 Cookie 后整段重试一次。
   */
  async ensureIc(): Promise<void> {
    if (this.icReady) {
      return;
    }
    this.account = null;
    try {
      await this.establishIc();
    } catch (error) {
      if (!(error instanceof SyncError) || error.kind !== SyncErrorKind.Challenge) {
        throw error as Error;
      }
      const handler = this.onChallenge;
      if (handler === undefined || !(await handler())) {
        throw error;
      }
      await this.establishIc();
    }
  }

  private async establishIc(): Promise<void> {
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

  /** 验证码兜底页面的入口：服务端生成的 auth/address 地址，按原样加载 */
  async loginAddress(): Promise<string> {
    return this.loadAddress();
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
    return this.icSend(path, query, '', failure);
  }

  /** 写接口：与读共用 300 重登与频繁退避；网络错误不重试，直接交给调用方 */
  private async icPostJson(path: string, body: string, failure: string): Promise<IcEnvelope> {
    return this.icSend(path, '', body, failure);
  }

  private async icSend(path: string, query: string, body: string, failure: string): Promise<IcEnvelope> {
    await this.ensureIc();
    // 只有写请求发出后的网络错误才是「结果未知」；登录阶段的失败按普通网络错误抛出
    let dispatched = false;
    try {
      dispatched = body !== '';
      let envelope = await this.sendEnvelope(path, query, body);
      if (envelope.code === IC_NOT_LOGIN) {
        await this.cas.clearSiteCookies(IC_HOST);
        this.icReady = false;
        dispatched = false;
        await this.ensureIc();
        dispatched = body !== '';
        envelope = await this.sendEnvelope(path, query, body);
        if (envelope.code === IC_NOT_LOGIN) {
          throw new SyncError(SyncErrorKind.Session, `${failure}：登录态已失效，请重新登录`);
        }
      }
      if (envelope.code !== IC_OK) {
        throw new ReserveApiError(envelope.code, `${failure}：${envelopeMessage(envelope)}`);
      }
      return envelope;
    } catch (error) {
      if (dispatched && error instanceof SyncError && error.kind === SyncErrorKind.Network) {
        throw new ReserveOutcomeUnknownError(error.message);
      }
      throw error as Error;
    }
  }

  /** body 为空走 GET；写请求遇到 300 说明未被受理，与读一样可重登后重试一次 */
  private async sendEnvelope(path: string, query: string, body: string): Promise<IcEnvelope> {
    return body === '' ? await this.request(path, query) : await this.requestPost(path, body);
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
    return this.retryIfThrottled(path, '', query, envelopeOf(response), throttle);
  }

  /** POST JSON body；网络错误不做任何重试，避免重复预约 */
  private async requestPost(path: string, body: string, throttle: number = 0): Promise<IcEnvelope> {
    const response = await this.cas.fetch(`${IC_API}/${path}`, {
      method: 'POST',
      body: body,
      contentType: 'application/json',
      autoRedirect: false,
      timeoutMs: 20000
    });
    return this.retryIfThrottled(path, body, '', envelopeOf(response), throttle);
  }

  /** 服务端明确回「请求频繁」说明请求未被受理，可以退避后重发，最多 3 次 */
  private async retryIfThrottled(path: string, body: string, query: string, envelope: IcEnvelope,
    throttle: number): Promise<IcEnvelope> {
    if (envelope.code === IC_THROTTLE && envelopeMessage(envelope).includes('频繁') &&
      throttle < THROTTLE_RETRIES) {
      await sleep(1500 * (throttle + 1));
      return body === '' ? this.request(path, query, throttle + 1) : this.requestPost(path, body, throttle + 1);
    }
    return envelope;
  }
}