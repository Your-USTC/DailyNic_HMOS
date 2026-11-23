import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import { CasSession, SyncError, SyncErrorKind } from '../utils/sync/CasSession';
import { FallbackRequest, FallbackResult } from '../utils/sync/SyncTypes';
import { IC_ORIGIN, ReserveApiError, ReserveClient, ReserveOutcomeUnknownError } from '../utils/reserve/ReserveClient';
import { IcMember, IcProfileStats, IcReservation, IcRoom, RESERVE_KINDS, ResvPayload } from '../utils/reserve/ReserveTypes';
import {
  BOOKING_STEP_MINUTES,
  buildResvPayload,
  busyBlocks,
  campusDayNumber,
  campusMinuteOfDay,
  canCancel,
  codePointLength,
  formatCampusStamp,
  formatClock,
  formatDate,
  freeBlocks,
  groupReservations,
  isRoomClosed,
  MAX_MEMO_CODE_POINTS,
  pickMember,
  RecordField,
  recordFields,
  ReservationGroup,
  reservationKey,
  reservationRelation,
  ReservationRelation,
  ReserveBlock,
  ReserveBookingInput,
  roomHours,
  validateBooking,
  validateWindow
} from '../utils/reserve/ReserveLogic';

/** 分段按钮的短名，完整名称见 RESERVE_KINDS */
const KIND_SHORT: string[] = ['小型', '中型', '云面试'];
const DAY_MS = 86400000;
const CAMPUS_OFFSET_MS = 8 * 3600000;
/** 「近 N 天」的 N */
const NEAR_DAYS = 7;
/** 打开预约表单时默认选中的时长 */
const DEFAULT_DURATION_MINUTES = 60;

interface TimelineSection {
  key: string;
  weight: number;
  busy: boolean;
  past: boolean;
}

/** 时间轴按开放区间与占用边界切段，今天另在「当前分钟」处切开以便淡化已过时段 */
function timelineSections(room: IcRoom, day: number, nowMs: number): TimelineSection[] {
  const hours = roomHours(room);
  if (hours === null) {
    return [];
  }
  const points: number[] = [hours.start, hours.end];
  const busy = busyBlocks(room, day);
  for (let i = 0; i < busy.length; i++) {
    if (busy[i].begin > hours.start && busy[i].begin < hours.end) {
      points.push(busy[i].begin);
    }
    if (busy[i].end > hours.start && busy[i].end < hours.end) {
      points.push(busy[i].end);
    }
  }
  const today = campusDayNumber(nowMs);
  let nowMinute = hours.end;
  if (day === today) {
    nowMinute = Math.min(hours.end, Math.max(hours.start, campusMinuteOfDay(nowMs)));
    if (nowMinute > hours.start && nowMinute < hours.end) {
      points.push(nowMinute);
    }
  }
  points.sort((a: number, b: number) => a - b);
  const sections: TimelineSection[] = [];
  for (let i = 0; i + 1 < points.length; i++) {
    const begin = points[i];
    const end = points[i + 1];
    if (end <= begin) {
      continue;
    }
    let busyHere = false;
    for (let j = 0; j < busy.length; j++) {
      if (busy[j].begin < end && busy[j].end > begin) {
        busyHere = true;
        break;
      }
    }
    const past = day < today || (day === today && end <= nowMinute);
    sections.push({ key: `${begin}-${end}`, weight: end - begin, busy: busyHere, past: past });
  }
  return sections;
}

function campusDayLabel(day: number, nowMs: number): string {
  const today = campusDayNumber(nowMs);
  if (day === today) {
    return '今天';
  }
  if (day === today + 1) {
    return '明天';
  }
  return formatDate(day);
}

function describeError(error: Error, fallback: string): string {
  if (error instanceof ReserveApiError) {
    return error.message;
  }
  if (error instanceof SyncError) {
    if (error.kind === SyncErrorKind.Challenge) {
      return '登录需要验证码：请在网页登录中完成验证后重试';
    }
    if (error.kind === SyncErrorKind.NeedLogin) {
      return `${error.message}（请先在设置中填写统一身份认证账号）`;
    }
    if (error.kind === SyncErrorKind.Network) {
      return '网络请求失败，请检查网络后重试';
    }
    if (error.kind === SyncErrorKind.Cancelled) {
      return '请求已取消';
    }
  }
  return error.message !== '' ? error.message : fallback;
}

@Builder
export function ReserveBuilder(name: string, param?: Object) {
  ReservePage();
}

/**
 * 西图研讨室预约（设计 §6）：房间分布与我的预约两个 Tab，
 * 预约表单为半模态。会话随页面创建/关闭，Cookie 走共享仓库。
 */
@Entry
@Component
struct ReservePage {
  pathStack: NavPathStack = new NavPathStack();

  @State selectedTab: number = 0;
  @State nowMs: number = Date.now();

  @State dayOffset: number = 0;
  @State kindIndex: number = 0;
  @State rooms: IcRoom[] = [];
  /** 当前列表对应的日期与室型；打开表单与复核都以此为基准 */
  @State roomsDay: number = campusDayNumber();
  @State roomsKindId: number = RESERVE_KINDS[0].id;
  @State roomsLoading: boolean = false;
  @State roomsRefreshing: boolean = false;
  @State roomsError: string = '';

  @State nearOnly: boolean = true;
  @State onlyMine: boolean = false;
  @State myRows: IcReservation[] = [];
  @State mineLoading: boolean = false;
  @State mineRefreshing: boolean = false;
  @State mineError: string = '';
  @State mineLoaded: boolean = false;
  @State expandedKey: string = '';
  @State meAccNo: number = 0;
  @State meName: string = '';
  @State meLogonName: string = '';
  @State meCardNo: string = '';

  @State profileOpen: boolean = false;
  @State profileLoading: boolean = false;
  @State profileError: string = '';
  @State profileLoaded: boolean = false;
  /** -1 表示服务端未给出计数 */
  @State profileCount: number = -1;
  @State profilePunishments: Object[] = [];
  @State profileCredits: Object[] = [];

  @State showSheet: boolean = false;
  @State bookingRoom: IcRoom | null = null;
  @State bookingDay: number = 0;
  @State bookingKindId: number = 0;
  @State bookingBlocks: ReserveBlock[] = [];
  @State blockIndex: number = 0;
  @State beginMinute: number = 0;
  @State endMinute: number = 0;
  @State titleText: string = '';
  @State memoText: string = '';
  @State memberKeyword: string = '';
  @State memberChips: IcMember[] = [];
  @State memberMessage: string = '';
  @State memberLooking: boolean = false;
  @State previewing: boolean = false;
  @State submitting: boolean = false;

  private cas: CasSession | null = null;
  private client: ReserveClient | null = null;
  private clientPending: Promise<ReserveClient> | null = null;
  private challengePrompt: Promise<boolean> | null = null;
  private disposed: boolean = false;
  private roomsSeq: number = 0;
  private mineSeq: number = 0;
  private ticker: number = -1;

  aboutToAppear(): void {
    this.disposed = false;
    this.nowMs = Date.now();
    this.loadRooms(false);
    this.ticker = setInterval(() => {
      this.nowMs = Date.now();
    }, 60000);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    if (this.ticker !== -1) {
      clearInterval(this.ticker);
      this.ticker = -1;
    }
    const cas = this.cas;
    this.cas = null;
    this.client = null;
    this.clientPending = null;
    if (cas !== null) {
      cas.close();
    }
  }

  private accentColor(): string {
    const index: number = Math.min(presetColor.length - 1, Math.max(0, Math.trunc(BackgroundImage.themeColor)));
    return presetColor[index].accentColor;
  }

  private toast(message: string, duration: number = 2000): void {
    this.getUIContext().getPromptAction().showToast({ message: message, duration: duration });
  }

  private alert(title: string, message: string): void {
    this.getUIContext().showAlertDialog({
      title: title,
      message: message,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '知道了',
        action: () => {
        }
      }
    });
  }

  // ---------- 会话与数据 ----------

  private ensureClient(): Promise<ReserveClient> {
    const ready = this.client;
    if (ready !== null) {
      return Promise.resolve(ready);
    }
    const pending = this.clientPending;
    if (pending !== null) {
      return pending;
    }
    const created = this.createClient();
    this.clientPending = created;
    return created;
  }

  private async createClient(): Promise<ReserveClient> {
    const cas = new CasSession();
    this.cas = cas;
    try {
      await cas.open();
    } catch (error) {
      this.cas = null;
      this.clientPending = null;
      cas.close();
      throw error as Error;
    }
    if (this.disposed) {
      cas.close();
      this.cas = null;
      this.clientPending = null;
      throw new SyncError(SyncErrorKind.Cancelled, '页面已关闭');
    }
    const client = new ReserveClient(cas, () => this.handleChallenge());
    this.client = client;
    this.clientPending = null;
    return client;
  }

  private selectedDay(): number {
    return campusDayNumber(Date.now()) + this.dayOffset;
  }

  // ---------- 验证码兜底 ----------

  /** CAS 要求验证码时只弹一次：网页完成登录后回填 Cookie，由客户端重试握手 */
  private async handleChallenge(): Promise<boolean> {
    if (this.challengePrompt !== null) {
      return this.challengePrompt;
    }
    const pending = this.runChallengeFlow();
    this.challengePrompt = pending;
    try {
      return await pending;
    } finally {
      this.challengePrompt = null;
    }
  }

  private async runChallengeFlow(): Promise<boolean> {
    if (this.disposed) {
      return false;
    }
    const confirmed = await this.confirmChallenge();
    if (!confirmed || this.disposed) {
      return false;
    }
    const client = this.client;
    if (client === null) {
      return false;
    }
    let entryUrl = '';
    try {
      entryUrl = await client.loginAddress();
    } catch (error) {
      if (!this.disposed) {
        this.toast(describeError(error as Error, '获取登录地址失败'), 2500);
      }
      return false;
    }
    const result = await this.openLoginFallback(entryUrl);
    if (this.disposed) {
      return false;
    }
    if (!result.ok) {
      this.toast(result.detail !== undefined && result.detail !== '' ? result.detail : '网页登录未完成', 2500);
      return false;
    }
    const cas = this.cas;
    if (cas === null) {
      return false;
    }
    await cas.importCookies(result.cookies ?? []);
    return true;
  }

  private confirmChallenge(): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      this.getUIContext().showAlertDialog({
        title: '登录需要验证码',
        message: '统一身份认证要求输入验证码。可以打开网页登录一次，完成后会自动带回登录状态。',
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          action: () => resolve(false)
        },
        secondaryButton: {
          value: '打开网页登录',
          style: DialogButtonStyle.HIGHLIGHT,
          action: () => resolve(true)
        },
        cancel: () => resolve(false)
      });
    });
  }

  /** 入口用服务端生成的 auth/address 地址；登录成功后落在站点根 hash 路由 */
  private openLoginFallback(entryUrl: string): Promise<FallbackResult> {
    const request: FallbackRequest = {
      requestId: `reserve-login-${Date.now()}`,
      kind: 'login',
      entryUrl: entryUrl,
      targetPrefix: `${IC_ORIGIN}/#`,
      title: '研讨室：完成网页登录'
    };
    return new Promise<FallbackResult>((resolve) => {
      this.pathStack.pushPath({
        name: 'SyncFallback',
        param: request,
        onPop: (popInfo: PopInfo) => {
          const result = popInfo.result;
          if (result === undefined || result === null) {
            resolve({ requestId: request.requestId, ok: false, detail: '网页登录未完成' });
            return;
          }
          resolve(result as FallbackResult);
        }
      });
    });
  }

  private currentKindId(): number {
    const index = Math.max(0, Math.min(RESERVE_KINDS.length - 1, this.kindIndex));
    return RESERVE_KINDS[index].id;
  }

  private rememberAccount(client: ReserveClient): void {
    const account = client.currentAccount();
    if (account !== null) {
      this.meAccNo = account.accNo;
      this.meName = account.trueName;
      this.meLogonName = account.logonName;
      this.meCardNo = account.cardNo;
    }
  }

  /** refreshing 为 true 时保留旧列表（下拉刷新）；切换日期/室型则清空，避免拿旧数据误开表单 */
  private async loadRooms(refreshing: boolean): Promise<void> {
    const seq = ++this.roomsSeq;
    const day = this.selectedDay();
    const kindId = this.currentKindId();
    this.roomsLoading = true;
    this.roomsError = '';
    if (!refreshing) {
      this.rooms = [];
    }
    try {
      const client = await this.ensureClient();
      const rooms = await client.fetchRooms(kindId, day);
      if (this.disposed || seq !== this.roomsSeq) {
        return;
      }
      this.rooms = rooms;
      this.roomsDay = day;
      this.roomsKindId = kindId;
      this.rememberAccount(client);
      this.nowMs = Date.now();
    } catch (error) {
      if (this.disposed || seq !== this.roomsSeq) {
        return;
      }
      this.rooms = [];
      this.roomsError = describeError(error as Error, '查询房间失败');
    } finally {
      if (seq === this.roomsSeq) {
        this.roomsLoading = false;
        this.roomsRefreshing = false;
      }
    }
  }

  private async loadMine(): Promise<void> {
    const seq = ++this.mineSeq;
    this.mineLoading = true;
    this.mineError = '';
    try {
      const client = await this.ensureClient();
      const rows = await client.myReservations(this.nearOnly ? NEAR_DAYS : null, this.onlyMine);
      if (this.disposed || seq !== this.mineSeq) {
        return;
      }
      this.myRows = rows;
      this.mineLoaded = true;
      this.rememberAccount(client);
      this.nowMs = Date.now();
    } catch (error) {
      if (this.disposed || seq !== this.mineSeq) {
        return;
      }
      this.myRows = [];
      this.mineError = describeError(error as Error, '查询预约失败');
    } finally {
      if (seq === this.mineSeq) {
        this.mineLoading = false;
        this.mineRefreshing = false;
      }
    }
  }

  private selectTab(index: number): void {
    if (this.selectedTab === index) {
      return;
    }
    this.selectedTab = index;
    if (index === 1 && !this.mineLoaded && !this.mineLoading) {
      this.loadMine();
    }
  }

  private selectDay(offset: number): void {
    if (this.dayOffset === offset) {
      return;
    }
    this.dayOffset = offset;
    this.loadRooms(false);
  }

  private selectKind(index: number): void {
    if (this.kindIndex === index) {
      return;
    }
    this.kindIndex = index;
    this.loadRooms(false);
  }

  private selectNear(onlyNear: boolean): void {
    if (this.nearOnly === onlyNear) {
      return;
    }
    this.nearOnly = onlyNear;
    this.loadMine();
  }

  // ---------- 房间显示 ----------

  private roomCapacity(room: IcRoom): string {
    const minUser = room.minUser;
    const maxUser = room.maxUser;
    if (minUser !== undefined && maxUser !== undefined) {
      return `${minUser}-${maxUser} 人`;
    }
    if (maxUser !== undefined) {
      return `最多 ${maxUser} 人`;
    }
    if (minUser !== undefined) {
      return `至少 ${minUser} 人`;
    }
    return '';
  }

  private roomLabel(room: IcRoom): string {
    return room.labName === '' ? room.devName : `${room.labName} ${room.devName}`;
  }

  private roomFreeBlocks(room: IcRoom): ReserveBlock[] {
    return freeBlocks(room, this.roomsDay, { nowMs: this.nowMs });
  }

  private openStartText(room: IcRoom): string {
    const hours = roomHours(room);
    return hours === null ? '' : formatClock(hours.start);
  }

  private openEndText(room: IcRoom): string {
    const hours = roomHours(room);
    return hours === null ? '' : formatClock(hours.end);
  }

  private emptyFreeText(): string {
    return this.roomsDay === campusDayNumber(this.nowMs) ? '今天已无可约时段' : '当天已约满';
  }

  // ---------- 预约表单 ----------

  private activeBlock(): ReserveBlock | null {
    if (this.blockIndex < 0 || this.blockIndex >= this.bookingBlocks.length) {
      return null;
    }
    return this.bookingBlocks[this.blockIndex];
  }

  private snappedBegin(value: number): number {
    return Math.ceil(value / BOOKING_STEP_MINUTES) * BOOKING_STEP_MINUTES;
  }

  private snappedEnd(value: number): number {
    return Math.floor(value / BOOKING_STEP_MINUTES) * BOOKING_STEP_MINUTES;
  }

  /** 可约块的起止要先落到 10 分钟刻度上 */
  private blockMin(): number {
    const block = this.activeBlock();
    return block === null ? 0 : this.snappedBegin(block.begin);
  }

  private blockMax(): number {
    const block = this.activeBlock();
    return block === null ? 0 : this.snappedEnd(block.end);
  }

  private beginSliderMax(): number {
    return Math.max(this.blockMin(), this.blockMax() - BOOKING_STEP_MINUTES);
  }

  private endSliderMin(): number {
    return Math.min(this.blockMax(), this.beginMinute + BOOKING_STEP_MINUTES);
  }

  private openBooking(room: IcRoom): void {
    const blocks = freeBlocks(room, this.roomsDay, { nowMs: Date.now() });
    if (blocks.length === 0) {
      this.toast(this.emptyFreeText());
      return;
    }
    this.bookingRoom = room;
    this.bookingDay = this.roomsDay;
    this.bookingKindId = this.roomsKindId;
    this.bookingBlocks = blocks;
    this.titleText = '';
    this.memoText = '';
    this.memberKeyword = '';
    this.memberChips = [];
    this.memberMessage = '';
    this.memberLooking = false;
    this.previewing = false;
    this.submitting = false;
    this.selectBlock(0);
    this.showSheet = true;
  }

  private selectBlock(index: number): void {
    if (index < 0 || index >= this.bookingBlocks.length) {
      return;
    }
    this.blockIndex = index;
    const min = this.blockMin();
    const max = this.blockMax();
    this.beginMinute = min;
    let end = Math.min(max, min + DEFAULT_DURATION_MINUTES);
    const room = this.bookingRoom;
    if (room !== null && room.rule.maxResvTime !== undefined && room.rule.maxResvTime > 0) {
      end = Math.min(end, min + room.rule.maxResvTime);
    }
    if (end <= min) {
      end = Math.min(max, min + BOOKING_STEP_MINUTES);
    }
    this.endMinute = end;
  }

  private onBeginChange(value: number): void {
    const min = this.blockMin();
    const max = this.blockMax();
    let begin = Math.round(value / BOOKING_STEP_MINUTES) * BOOKING_STEP_MINUTES;
    begin = Math.min(Math.max(begin, min), Math.max(min, max - BOOKING_STEP_MINUTES));
    this.beginMinute = begin;
    if (this.endMinute <= begin) {
      this.endMinute = Math.min(max, begin + BOOKING_STEP_MINUTES);
    }
  }

  private onEndChange(value: number): void {
    let end = Math.round(value / BOOKING_STEP_MINUTES) * BOOKING_STEP_MINUTES;
    end = Math.max(end, this.beginMinute + BOOKING_STEP_MINUTES);
    this.endMinute = Math.min(end, this.blockMax());
  }

  private durationMinutes(): number {
    return Math.max(0, this.endMinute - this.beginMinute);
  }

  private windowIssue(): string {
    const room = this.bookingRoom;
    if (room === null) {
      return '';
    }
    const issue = validateWindow(room, this.bookingDay, this.beginMinute, this.endMinute, Date.now());
    return issue === null ? '' : issue;
  }

  private ruleHint(): string {
    const room = this.bookingRoom;
    if (room === null) {
      return '';
    }
    const parts: string[] = [];
    if (room.rule.minResvTime !== undefined) {
      parts.push(`最短 ${room.rule.minResvTime} 分钟`);
    }
    if (room.rule.maxResvTime !== undefined) {
      parts.push(`最长 ${room.rule.maxResvTime} 分钟`);
    }
    return parts.join('，');
  }

  private memberRequirement(room: IcRoom): string {
    const minUser = room.minUser;
    const maxUser = room.maxUser;
    if (minUser !== undefined && maxUser !== undefined) {
      return `需 ${minUser}-${maxUser} 人（含发起人）`;
    }
    if (minUser !== undefined) {
      return `至少 ${minUser} 人（含发起人）`;
    }
    if (maxUser !== undefined) {
      return `最多 ${maxUser} 人（含发起人）`;
    }
    return '';
  }

  private memberCountText(): string {
    const total = this.memberChips.length + 1;
    const room = this.bookingRoom;
    const requirement = room === null ? '' : this.memberRequirement(room);
    return requirement === '' ? `已选 ${total} 人（含发起人）` : `已选 ${total} 人 / ${requirement}`;
  }

  private memberLabel(member: IcMember): string {
    const name = member.trueName === '' ? `#${member.accNo}` : member.trueName;
    return member.logonName === '' ? name : `${name} ${member.logonName}`;
  }

  private bookingSummaryText(): string {
    const room = this.bookingRoom;
    if (room === null) {
      return '';
    }
    const hours = roomHours(room);
    const open = hours === null ? '' : ` 开放 ${formatClock(hours.start)}-${formatClock(hours.end)}`;
    return `${formatDate(this.bookingDay)}（${campusDayLabel(this.bookingDay, Date.now())}）${open}`;
  }

  private currentInput(room: IcRoom): ReserveBookingInput | null {
    if (this.meAccNo <= 0) {
      return null;
    }
    const members: number[] = [];
    for (let i = 0; i < this.memberChips.length; i++) {
      members.push(this.memberChips[i].accNo);
    }
    return {
      room: room,
      day: this.bookingDay,
      begin: this.beginMinute,
      end: this.endMinute,
      title: this.titleText.trim(),
      memo: this.memoText,
      selfAccNo: this.meAccNo,
      members: members
    };
  }

  private async searchMember(): Promise<void> {
    if (this.memberLooking) {
      return;
    }
    const keyword = this.memberKeyword.trim().toUpperCase();
    if (keyword === '') {
      this.memberMessage = '请输入完整学号';
      return;
    }
    this.memberLooking = true;
    this.memberMessage = '';
    try {
      const client = await this.ensureClient();
      const hits = await client.searchMember(keyword);
      if (this.disposed) {
        return;
      }
      const pick = pickMember(hits, keyword);
      if (pick.member === null) {
        this.memberMessage = pick.message;
        return;
      }
      const member = pick.member;
      if (member.accNo === this.meAccNo) {
        this.memberMessage = '发起人无需加入成员列表';
        return;
      }
      for (let i = 0; i < this.memberChips.length; i++) {
        if (this.memberChips[i].accNo === member.accNo) {
          this.memberMessage = '该成员已在列表中';
          return;
        }
      }
      this.memberChips = this.memberChips.concat([member]);
      this.memberKeyword = '';
    } catch (error) {
      if (this.disposed) {
        return;
      }
      this.memberMessage = describeError(error as Error, '查询成员失败');
    } finally {
      this.memberLooking = false;
    }
  }

  private removeMember(accNo: number): void {
    this.memberChips = this.memberChips.filter((member: IcMember) => member.accNo !== accNo);
  }

  /** 预览：重新拉当天房间、重建输入、再跑一次完整校验，确认框默认取消 */
  private async previewBooking(): Promise<void> {
    if (this.previewing || this.submitting) {
      return;
    }
    const room = this.bookingRoom;
    if (room === null) {
      return;
    }
    const input = this.currentInput(room);
    if (input === null) {
      this.toast('登录身份未就绪，请稍后重试');
      return;
    }
    const localIssue = validateBooking(input, Date.now());
    if (localIssue !== null) {
      this.toast(localIssue, 2500);
      return;
    }
    this.previewing = true;
    try {
      const client = await this.ensureClient();
      const rooms = await client.fetchRooms(this.bookingKindId, this.bookingDay);
      if (this.disposed) {
        return;
      }
      let fresh: IcRoom | null = null;
      for (let i = 0; i < rooms.length; i++) {
        if (rooms[i].devId === room.devId) {
          fresh = rooms[i];
          break;
        }
      }
      if (fresh === null) {
        this.alert('无法复核', '房间列表已变化，请关闭表单、刷新后重试');
        return;
      }
      const freshInput = this.currentInput(fresh);
      if (freshInput === null) {
        this.alert('无法复核', '登录身份未就绪，请稍后重试');
        return;
      }
      const issue = validateBooking(freshInput, Date.now());
      if (issue !== null) {
        this.alert('时段已不可用', `${issue}。请刷新房间列表后重新选择。`);
        return;
      }
      this.confirmBooking(fresh, freshInput);
    } catch (error) {
      if (this.disposed) {
        return;
      }
      this.alert('复核失败', describeError(error as Error, '房间复核失败'));
    } finally {
      this.previewing = false;
    }
  }

  private confirmBooking(room: IcRoom, input: ReserveBookingInput): void {
    const time = `${formatDate(this.bookingDay)} ${formatClock(this.beginMinute)}-${formatClock(this.endMinute)}`;
    const message = `房间：${this.roomLabel(room)}\n` +
      `时间：${time}\n` +
      `主题：${input.title}\n` +
      `成员：${this.memberChips.length + 1} 人（含发起人）`;
    this.getUIContext().showAlertDialog({
      title: '确认预约',
      message: message,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '提交预约',
        style: DialogButtonStyle.HIGHLIGHT,
        action: () => {
          this.submitBooking(input);
        }
      },
      cancel: () => {
      }
    });
  }

  private async submitBooking(input: ReserveBookingInput): Promise<void> {
    if (this.submitting) {
      return;
    }
    this.submitting = true;
    try {
      const client = await this.ensureClient();
      const payload: ResvPayload = buildResvPayload(input);
      await client.book(payload);
      if (this.disposed) {
        return;
      }
      this.toast('预约成功');
      this.showSheet = false;
      this.nowMs = Date.now();
      await this.loadRooms(true);
      await this.loadMine();
    } catch (error) {
      if (this.disposed) {
        return;
      }
      const message = error instanceof ReserveOutcomeUnknownError
        ? '提交结果未知：请求可能已被受理，请先刷新「我的预约」确认，再决定是否重试'
        : describeError(error as Error, '提交预约失败');
      this.alert('提交失败', message);
    } finally {
      this.submitting = false;
    }
  }

  // ---------- 身份与信用 ----------

  private toggleProfile(): void {
    this.profileOpen = !this.profileOpen;
    if (this.profileOpen && !this.profileLoaded && !this.profileLoading) {
      this.loadProfile();
    }
  }

  private async loadProfile(): Promise<void> {
    if (this.profileLoading) {
      return;
    }
    this.profileLoading = true;
    this.profileError = '';
    try {
      const client = await this.ensureClient();
      const stats: IcProfileStats = await client.stats();
      if (this.disposed) {
        return;
      }
      this.profileCount = stats.activeCount === null ? -1 : stats.activeCount;
      this.profilePunishments = stats.punishments;
      this.profileCredits = stats.credits;
      this.profileLoaded = true;
      this.rememberAccount(client);
    } catch (error) {
      if (this.disposed) {
        return;
      }
      this.profileError = describeError(error as Error, '查询身份与信用失败');
    } finally {
      this.profileLoading = false;
    }
  }

  private profileCountText(): string {
    return this.profileCount < 0 ? '—' : `${this.profileCount} 条`;
  }

  // ---------- 我的预约 ----------

  private rowKey(row: IcReservation): string {
    const key = reservationKey(row);
    return key === null ? `${row.beginTime}-${row.appAccNo}` : key;
  }

  private roleLabel(row: IcReservation): string {
    return reservationRelation(row, this.meAccNo) === ReservationRelation.Host ? '我发起' : '我参与';
  }

  private roomTextOf(row: IcReservation): string {
    const names: string[] = [];
    for (let i = 0; i < row.devices.length; i++) {
      if (row.devices[i].devName !== '') {
        names.push(row.devices[i].devName);
      }
    }
    return names.length === 0 ? '房间未知' : names.join('、');
  }

  private reservationTime(row: IcReservation): string {
    const beginText = formatCampusStamp(row.beginTime);
    const endText = formatCampusStamp(row.endTime);
    if (beginText.substring(0, 10) === endText.substring(0, 10)) {
      return `${beginText}-${endText.substring(11)}`;
    }
    return `${beginText} ~ ${endText}`;
  }

  private membersText(row: IcReservation): string {
    if (row.members.length === 0) {
      return '成员：—';
    }
    const parts: string[] = [];
    for (let i = 0; i < row.members.length; i++) {
      const member = row.members[i];
      const name = member.trueName === '' ? `#${member.accNo}` : member.trueName;
      parts.push(member.logonName === '' ? name : `${name}（${member.logonName}）`);
    }
    return `成员：${parts.join('、')}`;
  }

  private visibleGroups(): ReservationGroup[] {
    const groups = groupReservations(this.myRows, this.nowMs);
    const visible: ReservationGroup[] = [];
    for (let i = 0; i < groups.length; i++) {
      if (groups[i].rows.length > 0) {
        visible.push(groups[i]);
      }
    }
    return visible;
  }

  private requestCancel(row: IcReservation): void {
    if (row.uuid === '') {
      this.toast('该预约缺少 uuid，无法取消');
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '取消预约',
      message: `确定取消「${row.testName}」${this.reservationTime(row)} 的预约吗？`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '保留',
        action: () => {
        }
      },
      secondaryButton: {
        value: '取消预约',
        style: DialogButtonStyle.HIGHLIGHT,
        backgroundColor: $r('app.color.red'),
        action: () => {
          this.cancelReservation(row);
        }
      },
      cancel: () => {
      }
    });
  }

  private async cancelReservation(row: IcReservation): Promise<void> {
    try {
      const client = await this.ensureClient();
      await client.cancel(row.uuid);
      if (this.disposed) {
        return;
      }
      this.toast('已取消预约');
      this.expandedKey = '';
      this.nowMs = Date.now();
      await this.loadMine();
      await this.loadRooms(true);
    } catch (error) {
      if (this.disposed) {
        return;
      }
      const message = error instanceof ReserveOutcomeUnknownError
        ? '取消结果未知：请刷新「我的预约」确认当前状态'
        : describeError(error as Error, '取消预约失败');
      this.alert('取消失败', message);
    }
  }

  // ---------- UI ----------

  @Builder
  paneTab(title: string, index: number) {
    Column({ space: 4 }) {
      Text(title)
        .fontSize(15)
        .fontWeight(this.selectedTab === index ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.selectedTab === index ? this.accentColor() : $r('app.color.transparent_text'))
      Row()
        .width(24)
        .height(3)
        .borderRadius(2)
        .backgroundColor(this.selectedTab === index ? this.accentColor() : Color.Transparent)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.selectTab(index))
  }

  @Builder
  dayChip(label: string, offset: number) {
    Text(label)
      .fontSize(13)
      .fontColor(this.dayOffset === offset ? Color.White : $r('app.color.normal_text'))
      .padding({ left: 14, right: 14, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.dayOffset === offset ? this.accentColor() : $r('app.color.list_item_count_background'))
      .onClick(() => this.selectDay(offset))
  }

  @Builder
  kindChip(index: number) {
    Text(KIND_SHORT[index])
      .fontSize(13)
      .fontColor(this.kindIndex === index ? Color.White : $r('app.color.normal_text'))
      .padding({ left: 14, right: 14, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.kindIndex === index ? this.accentColor() : $r('app.color.list_item_count_background'))
      .onClick(() => this.selectKind(index))
  }

  @Builder
  nearChip(label: string, onlyNear: boolean) {
    Text(label)
      .fontSize(13)
      .fontColor(this.nearOnly === onlyNear ? Color.White : $r('app.color.normal_text'))
      .padding({ left: 14, right: 14, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.nearOnly === onlyNear ? this.accentColor() : $r('app.color.list_item_count_background'))
      .onClick(() => this.selectNear(onlyNear))
  }

  @Builder
  timeline(room: IcRoom) {
    Column({ space: 3 }) {
      Row() {
        ForEach(timelineSections(room, this.roomsDay, this.nowMs), (section: TimelineSection) => {
          Row()
            .layoutWeight(section.weight)
            .height(8)
            .backgroundColor(section.past ? $r('app.color.grid_border') :
              (section.busy ? $r('app.color.red') : $r('app.color.green')))
            .opacity(section.past ? 0.5 : (section.busy ? 0.8 : 0.65))
        }, (section: TimelineSection) => section.key)
      }
      .width('100%')
      .height(8)
      .borderRadius(4)
      .clip(true)

      Row() {
        Text(this.openStartText(room))
          .fontSize(10)
          .fontColor($r('app.color.transparent_text'))
        Blank()
        Text(this.openEndText(room))
          .fontSize(10)
          .fontColor($r('app.color.transparent_text'))
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  roomCard(room: IcRoom) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Text(room.devName)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.normal_text'))
        if (room.labName !== '') {
          Text(room.labName)
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
        }
        Blank()
        if (this.roomCapacity(room) !== '') {
          Text(this.roomCapacity(room))
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
        }
      }
      .width('100%')

      if (isRoomClosed(room)) {
        Text('当天未开放')
          .fontSize(13)
          .fontColor($r('app.color.transparent_text'))
      } else {
        this.timeline(room)
        if (this.roomFreeBlocks(room).length === 0) {
          Text(this.emptyFreeText())
            .fontSize(12)
            .fontColor($r('app.color.red'))
        } else {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.roomFreeBlocks(room), (block: ReserveBlock) => {
              Text(block.label)
                .fontSize(12)
                .fontColor(this.accentColor())
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .margin({ right: 6, top: 4 })
                .borderRadius(10)
                .border({ width: 1, color: this.accentColor() })
                .backgroundColor($r('app.color.list_item_count_background'))
            }, (block: ReserveBlock) => block.label)
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(16)
    .onClick(() => this.openBooking(room))
  }

  @Builder
  roomsPane() {
    Column({ space: 10 }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          this.dayChip('今天', 0)
          this.dayChip('明天', 1)
          Blank()
          if (this.roomsLoading) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color(this.accentColor())
          }
          Text('刷新')
            .fontSize(13)
            .fontColor(this.accentColor())
            .onClick(() => this.loadRooms(true))
        }
        .width('100%')

        Row({ space: 8 }) {
          this.kindChip(0)
          this.kindChip(1)
          this.kindChip(2)
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(20)
      .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
      .backgroundBlurStyle(BackgroundImage.blurLevel)

      Refresh({ refreshing: $$this.roomsRefreshing }) {
        Column() {
          if (this.roomsError !== '') {
            Column({ space: 10 }) {
              Text(this.roomsError)
                .fontSize(14)
                .fontColor($r('app.color.transparent_text'))
                .textAlign(TextAlign.Center)
              Button('重试')
                .fontSize(14)
                .height(34)
                .backgroundColor(this.accentColor())
                .onClick(() => this.loadRooms(false))
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.roomsLoading && this.rooms.length === 0) {
            Column() {
              LoadingProgress()
                .width(40)
                .height(40)
                .color(this.accentColor())
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.rooms.length === 0) {
            Column() {
              Text('该室型暂无房间数据')
                .fontSize(14)
                .fontColor($r('app.color.transparent_text'))
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 10 }) {
              ForEach(this.rooms, (room: IcRoom) => {
                ListItem() {
                  this.roomCard(room)
                }
              }, (room: IcRoom) => `${room.devId}`)
            }
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Auto)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
            .contentEndOffset(12)
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
          }
        }
        .width('100%')
        .height('100%')
      }
      .layoutWeight(1)
      .onRefreshing(() => {
        this.loadRooms(true);
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  phaseHeader(group: ReservationGroup) {
    Row({ space: 6 }) {
      Text(group.phase)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.normal_text'))
      Text(`${group.rows.length} 项`)
        .fontSize(12)
        .fontColor($r('app.color.transparent_text'))
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(16)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
  }

  @Builder
  reservationCard(row: IcReservation) {
    Column({ space: 5 }) {
      Column({ space: 5 }) {
        Row({ space: 6 }) {
          Text(row.testName === '' ? '未命名预约' : row.testName)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.normal_text'))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.roleLabel(row))
            .fontSize(11)
            .fontColor(this.accentColor())
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .borderRadius(10)
            .border({ width: 1, color: this.accentColor() })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Text(`\udb80\uddb8 ${this.roomTextOf(row)}`)
          .fontSize(13)
          .fontColor($r('app.color.normal_text'))
        Text(`\udb80\udfdc ${this.reservationTime(row)}`)
          .fontSize(13)
          .fontColor($r('app.color.normal_text'))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        const key = this.rowKey(row);
        this.expandedKey = this.expandedKey === key ? '' : key;
      })

      if (this.expandedKey === this.rowKey(row)) {
        if (row.memo !== '') {
          Text(`备注：${row.memo}`)
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
        }
        Text(this.membersText(row))
          .fontSize(12)
          .fontColor($r('app.color.normal_text'))
        if (canCancel(row, this.meAccNo, this.nowMs)) {
          Button('取消预约')
            .fontSize(13)
            .height(32)
            .backgroundColor($r('app.color.red'))
            .margin({ top: 4 })
            .onClick(() => this.requestCancel(row))
        }
      }
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(16)
  }

  private identityText(): string {
    const parts: string[] = [];
    if (this.meName !== '') {
      parts.push(this.meName);
    }
    if (this.meLogonName !== '') {
      parts.push(this.meLogonName);
    }
    if (this.meCardNo !== '') {
      parts.push(`卡号 ${this.meCardNo}`);
    }
    return parts.length === 0 ? '身份信息未加载' : parts.join(' · ');
  }

  private profileSummary(): string {
    if (!this.profileLoaded) {
      return '查看未结束预约、违约与信用记录';
    }
    return `未结束 ${this.profileCountText()} · 违约/处罚 ${this.profilePunishments.length} 条`;
  }

  @Builder
  recordBlock(item: Object, index: number) {
    Column({ space: 3 }) {
      Text(`#${index + 1}`)
        .fontSize(11)
        .fontColor($r('app.color.transparent_text'))
      ForEach(recordFields(item), (field: RecordField) => {
        Text(`${field.name}：${field.value}`)
          .fontSize(12)
          .fontColor($r('app.color.normal_text'))
          .width('100%')
      }, (field: RecordField) => field.name)
    }
    .width('100%')
    .padding(10)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(12)
    .backgroundColor($r('app.color.list_item_count_background'))
  }

  @Builder
  recordSection(title: string, items: Object[], emptyText: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(13)
        .fontColor($r('app.color.transparent_text'))
        .width('100%')
      if (items.length === 0) {
        Text(emptyText)
          .fontSize(12)
          .fontColor($r('app.color.transparent_text'))
          .width('100%')
      } else {
        ForEach(items, (item: Object, index: number) => {
          this.recordBlock(item, index)
        }, (item: Object, index: number) => `${index}`)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  profileCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('身份与信用')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.normal_text'))
          Text(this.profileSummary())
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.profileOpen ? '收起' : '查看')
          .fontSize(13)
          .fontColor(this.accentColor())
      }
      .width('100%')
      .onClick(() => this.toggleProfile())

      if (this.profileOpen) {
        if (this.profileLoading && !this.profileLoaded) {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color(this.accentColor())
            Text('正在读取身份与信用…')
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
          }
          .width('100%')
        } else if (this.profileError !== '') {
          Column({ space: 8 }) {
            Text(this.profileError)
              .fontSize(12)
              .fontColor($r('app.color.red'))
              .width('100%')
            Button('重试')
              .fontSize(13)
              .height(32)
              .backgroundColor(this.accentColor())
              .onClick(() => this.loadProfile())
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        } else {
          Text(this.identityText())
            .fontSize(13)
            .fontColor($r('app.color.normal_text'))
            .width('100%')
          Text(`未结束预约：${this.profileCountText()}`)
            .fontSize(13)
            .fontColor($r('app.color.normal_text'))
            .width('100%')

          this.recordSection('违约/处罚', this.profilePunishments, '暂无违约/处罚记录')
          this.recordSection('信用明细（最近 10 条）', this.profileCredits, '暂无信用记录')
        }
      }
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(20)
  }

  @Builder
  minePane() {
    Column({ space: 10 }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          this.nearChip('近 7 天', true)
          this.nearChip('全部', false)
          Blank()
          Text('仅我发起')
            .fontSize(13)
            .fontColor($r('app.color.transparent_text'))
          Toggle({ type: ToggleType.Switch, isOn: this.onlyMine })
            .selectedColor(this.accentColor())
            .onChange((isOn: boolean) => {
              if (this.onlyMine === isOn) {
                return;
              }
              this.onlyMine = isOn;
              this.loadMine();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(20)
      .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
      .backgroundBlurStyle(BackgroundImage.blurLevel)

      this.profileCard()

      Refresh({ refreshing: $$this.mineRefreshing }) {
        Column() {
          if (this.mineError !== '') {
            Column({ space: 10 }) {
              Text(this.mineError)
                .fontSize(14)
                .fontColor($r('app.color.transparent_text'))
                .textAlign(TextAlign.Center)
              Button('重试')
                .fontSize(14)
                .height(34)
                .backgroundColor(this.accentColor())
                .onClick(() => this.loadMine())
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.mineLoading && this.myRows.length === 0) {
            Column() {
              LoadingProgress()
                .width(40)
                .height(40)
                .color(this.accentColor())
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.myRows.length === 0) {
            Column() {
              Text(this.nearOnly ? '近 7 天没有预约记录' : '还没有预约记录')
                .fontSize(14)
                .fontColor($r('app.color.transparent_text'))
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 10 }) {
              ForEach(this.visibleGroups(), (group: ReservationGroup) => {
                ListItemGroup({ header: this.phaseHeader(group), space: 10 }) {
                  ForEach(group.rows, (row: IcReservation) => {
                    ListItem() {
                      this.reservationCard(row)
                    }
                  }, (row: IcReservation) => this.rowKey(row))
                }
              }, (group: ReservationGroup) => group.phase)
            }
            .width('100%')
            .height('100%')
            .sticky(StickyStyle.Header)
            .scrollBar(BarState.Auto)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
            .contentEndOffset(12)
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
          }
        }
        .width('100%')
        .height('100%')
      }
      .layoutWeight(1)
      .onRefreshing(() => {
        this.loadMine();
        if (this.profileOpen && this.profileLoaded) {
          this.loadProfile();
        }
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  bookingSheet() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('预约房间')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
          Text(this.bookingRoom === null ? '' : this.roomLabel(this.bookingRoom))
            .fontSize(13)
            .fontColor($r('app.color.transparent_text'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.close'))
            .width(22)
            .height(22)
            .draggable(false)
        }
        .width(40)
        .height(40)
        .onClick(() => {
          this.showSheet = false;
        })
      }
      .width('100%')

      Scroll() {
        Column({ space: 12 }) {
          Text(this.bookingSummaryText())
            .fontSize(13)
            .fontColor($r('app.color.normal_text'))
            .width('100%')
            .padding(10)
            .borderRadius(12)
            .backgroundColor($r('app.color.list_item_count_background'))

          Text('可约时段')
            .fontSize(13)
            .fontColor($r('app.color.transparent_text'))
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.bookingBlocks, (block: ReserveBlock, index: number) => {
              Text(block.label)
                .fontSize(13)
                .fontColor(this.blockIndex === index ? Color.White : this.accentColor())
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .margin({ right: 8, top: 4 })
                .borderRadius(12)
                .backgroundColor(this.blockIndex === index ? this.accentColor() :
                  $r('app.color.list_item_count_background'))
                .onClick(() => this.selectBlock(index))
            }, (block: ReserveBlock) => `${block.begin}-${block.end}`)
          }
          .width('100%')

          Row({ space: 8 }) {
            Text('开始')
              .fontSize(13)
              .width(32)
            Slider({
              value: this.beginMinute,
              min: this.blockMin(),
              max: this.beginSliderMax(),
              step: BOOKING_STEP_MINUTES,
              style: SliderStyle.InSet
            })
              .selectedColor(this.accentColor())
              .layoutWeight(1)
              .onChange((value: number) => this.onBeginChange(value))
            Text(formatClock(this.beginMinute))
              .fontSize(13)
              .width(44)
              .textAlign(TextAlign.End)
          }
          .width('100%')

          Row({ space: 8 }) {
            Text('结束')
              .fontSize(13)
              .width(32)
            Slider({
              value: this.endMinute,
              min: this.endSliderMin(),
              max: this.blockMax(),
              step: BOOKING_STEP_MINUTES,
              style: SliderStyle.InSet
            })
              .selectedColor(this.accentColor())
              .layoutWeight(1)
              .onChange((value: number) => this.onEndChange(value))
            Text(formatClock(this.endMinute))
              .fontSize(13)
              .width(44)
              .textAlign(TextAlign.End)
          }
          .width('100%')

          Row() {
            Text(`时长 ${this.durationMinutes()} 分钟`)
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
            Blank()
            if (this.ruleHint() !== '') {
              Text(this.ruleHint())
                .fontSize(12)
                .fontColor($r('app.color.transparent_text'))
            }
          }
          .width('100%')

          if (this.windowIssue() !== '') {
            Text(this.windowIssue())
              .fontSize(12)
              .fontColor($r('app.color.red'))
              .width('100%')
          }

          TextInput({ text: $$this.titleText, placeholder: '主题（必填），如：小组讨论' })
            .width('100%')
            .height(40)

          TextArea({ text: $$this.memoText, placeholder: '备注（选填，最多 50 字）' })
            .width('100%')
            .height(72)
          Text(`${codePointLength(this.memoText)}/${MAX_MEMO_CODE_POINTS}`)
            .fontSize(11)
            .fontColor(codePointLength(this.memoText) > MAX_MEMO_CODE_POINTS ?
              $r('app.color.red') : $r('app.color.transparent_text'))
            .width('100%')
            .textAlign(TextAlign.End)

          Text('成员')
            .fontSize(13)
            .fontColor($r('app.color.transparent_text'))
          Row({ space: 8 }) {
            TextInput({ text: $$this.memberKeyword, placeholder: '输入完整学号' })
              .height(38)
              .layoutWeight(1)
            Button(this.memberLooking ? '查询中' : '查询')
              .fontSize(13)
              .height(38)
              .enabled(!this.memberLooking)
              .backgroundColor(this.accentColor())
              .onClick(() => this.searchMember())
          }
          .width('100%')

          Flex({ wrap: FlexWrap.Wrap }) {
            Row({ space: 4 }) {
              Text(this.meName === '' ? '我' : `我 ${this.meName}`)
                .fontSize(12)
                .fontColor(this.accentColor())
            }
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .margin({ right: 6, top: 4 })
            .borderRadius(10)
            .border({ width: 1, color: this.accentColor() })

            ForEach(this.memberChips, (member: IcMember) => {
              Row({ space: 6 }) {
                Text(this.memberLabel(member))
                  .fontSize(12)
                  .fontColor(Color.White)
                Text('×')
                  .fontSize(13)
                  .fontColor(Color.White)
                  .onClick(() => this.removeMember(member.accNo))
              }
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .margin({ right: 6, top: 4 })
              .borderRadius(10)
              .backgroundColor(this.accentColor())
            }, (member: IcMember) => `${member.accNo}`)
          }
          .width('100%')

          Text(this.memberCountText())
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
            .width('100%')

          if (this.memberMessage !== '') {
            Text(this.memberMessage)
              .fontSize(12)
              .fontColor($r('app.color.red'))
              .width('100%')
          }

          Button(this.previewing ? '复核中…' : (this.submitting ? '提交中…' : '预览并提交'))
            .fontSize(15)
            .width('100%')
            .height(44)
            .enabled(!this.previewing && !this.submitting)
            .backgroundColor(this.accentColor())
            .onClick(() => this.previewBooking())
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 8 })
  }

  build() {
    NavDestination() {
      Column({ space: 10 }) {
        Row() {
          this.paneTab('预约房间', 0)
          this.paneTab('我的预约', 1)
        }
        .width('100%')
        .height(44)
        .padding({ left: 8, right: 8 })
        .borderRadius(20)
        .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
        .backgroundBlurStyle(BackgroundImage.blurLevel)

        if (this.selectedTab === 0) {
          this.roomsPane()
        } else {
          this.minePane()
        }
      }
      .padding({ left: 12, right: 12, top: 10 })
      .width('100%')
      .height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .bindSheet($$this.showSheet, this.bookingSheet(), {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: SheetType.CENTER,
        showClose: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        backgroundColor: Color.Transparent,
        blurStyle: BlurStyle.Regular
      })
    }
    .title('西图研讨室', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .backButtonIcon($r('app.media.close'))
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
  }
}