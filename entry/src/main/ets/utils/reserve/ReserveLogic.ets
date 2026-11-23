/**
 * 西区图书馆「学习空间预约」的领域逻辑（纯函数，不依赖系统 kit）。
 * 页面、表单与提交前复核共用这里的计算；时间一律按 UTC+8，不看设备时区。
 */

import {
  IcMember,
  IcReservation,
  IcRoom,
  IcResvRule,
  ResvPayload,
  ReserveProtocolError
} from './ReserveTypes';

export const MINUTES_PER_DAY = 1440;
/** 起止时间的前端刻度 */
export const BOOKING_STEP_MINUTES = 10;
/** 空闲块的可约下限 */
export const MIN_FREE_MINUTES = 30;
export const MAX_MEMO_CODE_POINTS = 50;

export const RESV_PAGE_SIZE = 100;
export const RESV_MAX_PAGES = 20;
export const RESV_PAGE_GAP_MS = 400;
/** 「全部」范围的起点，与 xtcli 一致 */
const RESERVATION_HISTORY_BEGIN = '2019-01-01';
const RESERVATION_FUTURE_DAYS = 2;

const CAMPUS_OFFSET_MINUTES = 8 * 60;
const MS_PER_MINUTE = 60000;
const MS_PER_DAY = 86400000;

function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

/** UTC+8 的「第几天」（自 1970-01-01 起），与设备时区无关 */
export function campusDayNumber(nowMs: number = Date.now()): number {
  return Math.floor((nowMs + CAMPUS_OFFSET_MINUTES * MS_PER_MINUTE) / MS_PER_DAY);
}

/** UTC+8 当天已过的分钟数；有秒则向上取整到下一分钟，23:59:30 会得到 1440 */
export function campusMinuteOfDay(nowMs: number = Date.now()): number {
  const shifted = nowMs + CAMPUS_OFFSET_MINUTES * MS_PER_MINUTE;
  const minute = Math.floor(shifted / MS_PER_MINUTE) % MINUTES_PER_DAY;
  return shifted % MS_PER_MINUTE > 0 ? minute + 1 : minute;
}

export function dayNumberOfDate(year: number, month: number, day: number): number {
  const stamp = Date.UTC(year, month - 1, day);
  const date = new Date(stamp);
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) {
    throw new ReserveProtocolError(`无法识别的日期：${year}-${month}-${day}`);
  }
  return Math.floor(stamp / MS_PER_DAY);
}

/** query 参数 resvDates：YYYYMMDD */
export function formatQueryDate(day: number): string {
  const date = new Date(day * MS_PER_DAY);
  return `${date.getUTCFullYear()}${pad2(date.getUTCMonth() + 1)}${pad2(date.getUTCDate())}`;
}

/** YYYY-MM-DD（列表查询与提交时间共用） */
export function formatDate(day: number): string {
  const date = new Date(day * MS_PER_DAY);
  return `${date.getUTCFullYear()}-${pad2(date.getUTCMonth() + 1)}-${pad2(date.getUTCDate())}`;
}

/** 分钟数转 HH:mm；1440 显示为 24:00 */
export function formatClock(minute: number): string {
  const clamped = Math.max(0, Math.min(MINUTES_PER_DAY, minute));
  return `${pad2(Math.floor(clamped / 60))}:${pad2(clamped % 60)}`;
}

/** 毫秒时间戳按 UTC+8 格式化为 YYYY-MM-DD HH:mm，与设备时区无关 */
export function formatCampusStamp(ms: number): string {
  const shifted = ms + CAMPUS_OFFSET_MINUTES * MS_PER_MINUTE;
  const day = Math.floor(shifted / MS_PER_DAY);
  const minute = Math.floor((shifted - day * MS_PER_DAY) / MS_PER_MINUTE);
  return `${formatDate(day)} ${formatClock(minute)}`;
}

/** 提交格式 YYYY-MM-DD HH:mm:00；分钟超过 1440 时顺延到次日 */
export function formatSubmitTime(day: number, minute: number): string {
  const total = day * MINUTES_PER_DAY + minute;
  const targetDay = Math.floor(total / MINUTES_PER_DAY);
  const targetMinute = total - targetDay * MINUTES_PER_DAY;
  return `${formatDate(targetDay)} ${formatClock(targetMinute)}:00`;
}

export interface ReserveBlock {
  begin: number;
  end: number;
  /** 展示文本，如 10:00-12:00 */
  label: string;
}

function blockOf(begin: number, end: number): ReserveBlock {
  return { begin: begin, end: end, label: `${formatClock(begin)}-${formatClock(end)}` };
}

function parseClockText(value: string, allowMidnight: boolean): number {
  const match = /^(\d{1,2}):(\d{2})(?::\d{2})?$/.exec(value.trim());
  if (match === null) {
    throw new ReserveProtocolError(`无法识别的时间：${value}`);
  }
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  if (minute >= 60 || hour > 24) {
    throw new ReserveProtocolError(`无法识别的时间：${value}`);
  }
  if (hour === 24) {
    if (allowMidnight && minute === 0) {
      return MINUTES_PER_DAY;
    }
    throw new ReserveProtocolError(`无法识别的时间：${value}`);
  }
  return hour * 60 + minute;
}

/** 占用时间既可能是 HH:mm，也可能是 YYYY-MM-DD HH:mm:ss；后者按日期差偏移 */
function occupancyMinute(value: string, day: number): number {
  const text = value.trim();
  const dateMatch = /^(\d{4})-(\d{2})-(\d{2})[ T]/.exec(text);
  if (dateMatch === null) {
    return parseClockText(text, true);
  }
  const recordDay = dayNumberOfDate(Number(dateMatch[1]), Number(dateMatch[2]), Number(dateMatch[3]));
  return (recordDay - day) * MINUTES_PER_DAY + parseClockText(text.slice(11), true);
}

/**
 * 已占块：跳过「已结束且不在使用中」（128 且无 4）的释放记录，
 * 跨日记录裁剪到 [0, 1440]，按开始时间排序。
 */
export function busyBlocks(room: IcRoom, day: number): ReserveBlock[] {
  const blocks: ReserveBlock[] = [];
  for (let i = 0; i < room.busy.length; i++) {
    const info = room.busy[i];
    if ((info.status & 128) !== 0 && (info.status & 4) === 0) {
      continue;
    }
    const begin = Math.max(0, Math.min(MINUTES_PER_DAY, occupancyMinute(info.startTime, day)));
    const end = Math.max(0, Math.min(MINUTES_PER_DAY, occupancyMinute(info.endTime, day)));
    if (begin < end) {
      blocks.push(blockOf(begin, end));
    }
  }
  blocks.sort((a, b) => a.begin - b.begin);
  return blocks;
}

export interface RoomHours {
  start: number;
  end: number;
}

/** 开放区间；任一端缺失或区间非法都视为当天未开放，不猜默认值 */
export function roomHours(room: IcRoom): RoomHours | null {
  if (room.openStart === '' || room.openEnd === '') {
    return null;
  }
  const start = parseClockText(room.openStart, false);
  const end = parseClockText(room.openEnd, true);
  return start < end ? { start: start, end: end } : null;
}

export function isRoomClosed(room: IcRoom): boolean {
  return roomHours(room) === null;
}

export interface FreeBlockOptions {
  nowMs?: number;
  minMinutes?: number;
}

/** 空闲块：开放区间被已占块切分，今天从当前分钟起算，只保留 ≥ minMinutes 的块 */
export function freeBlocks(room: IcRoom, day: number, options?: FreeBlockOptions): ReserveBlock[] {
  const hours = roomHours(room);
  if (hours === null) {
    return [];
  }
  const nowMs = options?.nowMs ?? Date.now();
  const today = campusDayNumber(nowMs);
  if (day < today) {
    return [];
  }
  let cursor = hours.start;
  if (day === today) {
    cursor = Math.max(cursor, Math.min(hours.end, campusMinuteOfDay(nowMs)));
  }
  const blocks: ReserveBlock[] = [];
  const busy = busyBlocks(room, day);
  for (let i = 0; i < busy.length; i++) {
    const block = busy[i];
    if (block.begin >= hours.end) {
      break;
    }
    if (block.begin > cursor) {
      blocks.push(blockOf(cursor, Math.min(block.begin, hours.end)));
    }
    cursor = Math.max(cursor, Math.min(block.end, hours.end));
  }
  if (cursor < hours.end) {
    blocks.push(blockOf(cursor, hours.end));
  }
  const minMinutes = options?.minMinutes ?? MIN_FREE_MINUTES;
  return blocks.filter((block: ReserveBlock) => block.end - block.begin >= minMinutes);
}

/**
 * 加载时预演渲染所需的解析：时间格式异常在这里转成协议错误，
 * 避免 build 里抛异常导致整页渲染失败。
 */
export function assertRoomTimes(room: IcRoom): void {
  try {
    roomHours(room);
    busyBlocks(room, 0);
  } catch (error) {
    throw new ReserveProtocolError(`房间「${room.devName}」时间数据异常：${(error as Error).message}`);
  }
}

export interface ReserveBookingInput {
  room: IcRoom;
  /** UTC+8 第几天 */
  day: number;
  begin: number;
  end: number;
  title: string;
  memo: string;
  selfAccNo: number;
  members: number[];
}

/** 按码点计数；Array.from 在 ArkTS 运行时按 UTF-16 单元拆分，不能用来数 emoji */
export function codePointLength(text: string): number {
  let count = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
      const next = text.charCodeAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        i++;
      }
    }
    count++;
  }
  return count;
}

/** 自己在前、成员去重 */
export function uniqueMembers(selfAccNo: number, members: number[]): number[] {
  const seen = new Set<number>();
  const result: number[] = [];
  const all: number[] = [selfAccNo];
  for (let i = 0; i < members.length; i++) {
    all.push(members[i]);
  }
  for (let i = 0; i < all.length; i++) {
    const accNo = all[i];
    if (seen.has(accNo)) {
      continue;
    }
    seen.add(accNo);
    result.push(accNo);
  }
  return result;
}

/**
 * 只校验时段：开放区间、刻度、时长规则、过去时间与占用冲突。
 * 表单的实时提示与提交前复核共用；未涉及主题/备注/人数。
 */
export function validateWindow(room: IcRoom, day: number, begin: number, end: number,
  nowMs: number = Date.now()): string | null {
  const hours = roomHours(room);
  if (hours === null) {
    return '该房间当天未开放，请换一间';
  }
  const duration = end - begin;
  if (duration <= 0) {
    return '结束时间须晚于开始时间';
  }
  if (begin % BOOKING_STEP_MINUTES !== 0 || end % BOOKING_STEP_MINUTES !== 0) {
    return `起止时间须在 ${BOOKING_STEP_MINUTES} 分钟刻度上`;
  }
  const rule: IcResvRule = room.rule;
  if (rule.minResvTime !== undefined && duration < rule.minResvTime) {
    return `单次最短 ${rule.minResvTime} 分钟`;
  }
  if (rule.maxResvTime !== undefined && duration > rule.maxResvTime) {
    return `单次最长 ${rule.maxResvTime} 分钟，当前 ${duration} 分钟`;
  }
  if (begin < hours.start || end > hours.end) {
    return `超出开放时间 ${formatClock(hours.start)}-${formatClock(hours.end)}`;
  }
  const today = campusDayNumber(nowMs);
  if (day < today || (day === today && begin < campusMinuteOfDay(nowMs))) {
    return '开始时间已过，请调整时段';
  }
  const busy = busyBlocks(room, day);
  for (let i = 0; i < busy.length; i++) {
    if (busy[i].begin < end && busy[i].end > begin) {
      return `与已有预约冲突：${busy[i].label}，请选择可用时段`;
    }
  }
  return null;
}

/**
 * 提交前校验；通过返回 null，否则返回给 UI 的提示。
 * resvRule / minUser / maxUser 缺失时跳过对应规则，交给服务端报错，不与官方规则悄悄偏离。
 */
export function validateBooking(input: ReserveBookingInput, nowMs: number = Date.now()): string | null {
  const windowIssue = validateWindow(input.room, input.day, input.begin, input.end, nowMs);
  if (windowIssue !== null) {
    return windowIssue;
  }
  if (input.title.trim() === '') {
    return '主题必填';
  }
  const memoLength = codePointLength(input.memo);
  if (memoLength > MAX_MEMO_CODE_POINTS) {
    return `备注最多 ${MAX_MEMO_CODE_POINTS} 字，当前 ${memoLength} 字`;
  }
  const total = uniqueMembers(input.selfAccNo, input.members).length;
  if (input.room.minUser !== undefined && total < input.room.minUser) {
    return `该房间至少需要 ${input.room.minUser} 人（含发起人），当前 ${total} 人`;
  }
  if (input.room.maxUser !== undefined && total > input.room.maxUser) {
    return `该房间最多 ${input.room.maxUser} 人，当前 ${total} 人`;
  }
  return null;
}

export function buildResvPayload(input: ReserveBookingInput): ResvPayload {
  return {
    sysKind: 1,
    appAccNo: input.selfAccNo,
    memberKind: 1,
    resvMember: uniqueMembers(input.selfAccNo, input.members),
    resvBeginTime: formatSubmitTime(input.day, input.begin),
    resvEndTime: formatSubmitTime(input.day, input.end),
    testName: input.title,
    appUrl: '',
    captcha: '',
    resvProperty: 0,
    resvDev: [input.room.devId],
    memo: input.memo
  };
}

export interface MemberPick {
  member: IcMember | null;
  /** 成功时为空串 */
  message: string;
}

/** 成员搜索结果必须唯一且可用（status/localstatus 不能是 2） */
export function pickMember(hits: IcMember[], keyword: string): MemberPick {
  const usable: IcMember[] = hits.filter((hit: IcMember) =>
    hit.accNo > 0 && hit.status !== 2 && hit.localstatus !== 2);
  if (usable.length === 0) {
    return { member: null, message: `查不到可用成员：${keyword}，请填写完整学号` };
  }
  if (usable.length > 1) {
    return { member: null, message: `成员 ${keyword} 匹配多条记录，请填写完整学号` };
  }
  return { member: usable[0], message: '' };
}

export enum ReservationPhase {
  Ongoing = '使用中',
  Upcoming = '未开始',
  Ended = '已结束'
}

export enum ReservationRelation {
  Host = '发起',
  Member = '参与',
  None = ''
}

export interface ReservationGroup {
  phase: ReservationPhase;
  rows: IcReservation[];
}

export interface ReservationQueryRange {
  beginDate: string;
  endDate: string;
}

/** 「近 N 天」= 今天-N 到今天+2；days 为 null 表示全部历史 */
export function reservationQueryRange(days: number | null, nowMs: number = Date.now()): ReservationQueryRange {
  const today = campusDayNumber(nowMs);
  return {
    beginDate: days === null ? RESERVATION_HISTORY_BEGIN : formatDate(today - days),
    endDate: formatDate(today + RESERVATION_FUTURE_DAYS)
  };
}

/** 空页、已凑够 count、或本页不足一页时停止翻页 */
export function shouldStopPaging(collected: number, total: number | null, batchLength: number,
  pageSize: number = RESV_PAGE_SIZE): boolean {
  if (batchLength === 0) {
    return true;
  }
  if (total !== null && collected >= total) {
    return true;
  }
  return batchLength < pageSize;
}

export function reservationKey(row: IcReservation): string | null {
  if (row.resvId !== '') {
    return `id:${row.resvId}`;
  }
  if (row.uuid !== '') {
    return `uuid:${row.uuid}`;
  }
  return null;
}

export function dedupeReservations(rows: IcReservation[]): IcReservation[] {
  const seen = new Set<string>();
  const result: IcReservation[] = [];
  for (let i = 0; i < rows.length; i++) {
    const key = reservationKey(rows[i]);
    if (key !== null) {
      if (seen.has(key)) {
        continue;
      }
      seen.add(key);
    }
    result.push(rows[i]);
  }
  return result;
}

export function reservationRelation(row: IcReservation, meAccNo: number): ReservationRelation {
  if (row.appAccNo === meAccNo) {
    return ReservationRelation.Host;
  }
  for (let i = 0; i < row.members.length; i++) {
    if (row.members[i].accNo === meAccNo) {
      return ReservationRelation.Member;
    }
  }
  return ReservationRelation.None;
}

/** 按时间判阶段，不用位掩码 */
export function reservationPhase(row: IcReservation, nowMs: number = Date.now()): ReservationPhase {
  if (nowMs < row.beginTime) {
    return ReservationPhase.Upcoming;
  }
  if (nowMs < row.endTime) {
    return ReservationPhase.Ongoing;
  }
  return ReservationPhase.Ended;
}

/** 归属过滤 + 去重 + 按开始时间倒序；includeMember=false 时只看我发起的 */
export function myReservations(rows: IcReservation[], meAccNo: number,
  includeMember: boolean): IcReservation[] {
  const uniqueRows = dedupeReservations(rows);
  const mine: IcReservation[] = [];
  for (let i = 0; i < uniqueRows.length; i++) {
    const relation = reservationRelation(uniqueRows[i], meAccNo);
    if (relation === ReservationRelation.None) {
      continue;
    }
    if (relation === ReservationRelation.Member && !includeMember) {
      continue;
    }
    mine.push(uniqueRows[i]);
  }
  mine.sort((a, b) => b.beginTime - a.beginTime);
  return mine;
}

/** 使用中 / 未开始 / 已结束，组内保持输入顺序 */
export function groupReservations(rows: IcReservation[], nowMs: number = Date.now()): ReservationGroup[] {
  const ongoing: IcReservation[] = [];
  const upcoming: IcReservation[] = [];
  const ended: IcReservation[] = [];
  for (let i = 0; i < rows.length; i++) {
    const phase = reservationPhase(rows[i], nowMs);
    if (phase === ReservationPhase.Ongoing) {
      ongoing.push(rows[i]);
    } else if (phase === ReservationPhase.Upcoming) {
      upcoming.push(rows[i]);
    } else {
      ended.push(rows[i]);
    }
  }
  return [
    { phase: ReservationPhase.Ongoing, rows: ongoing },
    { phase: ReservationPhase.Upcoming, rows: upcoming },
    { phase: ReservationPhase.Ended, rows: ended }
  ];
}

/** 只允许取消我发起且尚未开始的预约；是否已过取消截止由服务端裁决 */
export function canCancel(row: IcReservation, meAccNo: number, nowMs: number = Date.now()): boolean {
  return reservationRelation(row, meAccNo) === ReservationRelation.Host && row.beginTime > nowMs;
}

export interface RecordField {
  name: string;
  value: string;
}

function fieldText(value: Object | number | string | boolean | undefined | null): string {
  if (value === undefined || value === null) {
    return '—';
  }
  if (typeof value === 'string') {
    return value;
  }
  if (typeof value === 'number' || typeof value === 'boolean') {
    return `${value}`;
  }
  try {
    return JSON.stringify(value);
  } catch (error) {
    return '';
  }
}

/**
 * 违约/信用记录的字段契约未在文档中固定，按原样键值展示，
 * 不做字段名猜测；嵌套结构保留 JSON 文本。
 */
export function recordFields(item: Object): RecordField[] {
  const map = item as Record<string, Object>;
  const keys = Object.keys(map);
  const fields: RecordField[] = [];
  for (let i = 0; i < keys.length; i++) {
    fields.push({ name: keys[i], value: fieldText(map[keys[i]]) });
  }
  return fields;
}
