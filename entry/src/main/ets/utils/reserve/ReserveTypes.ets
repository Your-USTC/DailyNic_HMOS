/**
 * 西区图书馆「学习空间预约」的类型与运行时校验。
 *
 * ArkTS 的 `as` 只在编译期生效，服务端 JSON 必须逐个字段判断。解析入口只接受
 * JSON.parse 之后的 Object；结构不符统一抛 ReserveProtocolError，由客户端转成
 * SyncError(Protocol)，避免把拿错的数据带进 UI。
 */

export class ReserveProtocolError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ReserveProtocolError';
  }
}

export const RESERVE_KIND_SMALL = 100482305;
export const RESERVE_KIND_MEDIUM = 100482307;
export const RESERVE_KIND_CLOUD = 103974787;

export interface ReserveKind {
  id: number;
  name: string;
}

export const RESERVE_KINDS: ReserveKind[] = [
  { id: RESERVE_KIND_SMALL, name: '小型讨论室' },
  { id: RESERVE_KIND_MEDIUM, name: '中型讨论室' },
  { id: RESERVE_KIND_CLOUD, name: '云面试间' }
];

/** account/info 中本功能要用的身份字段；accNo 在预约 payload 里按数字使用 */
export interface IcAccount {
  accNo: number;
  cardNo: string;
  trueName: string;
  /** 学号/登录名；服务端未返回时为空串 */
  logonName: string;
}

/** 我的 Tab「身份与信用」面板的数据；计数缺失为 null，列表缺失为空 */
export interface IcProfileStats {
  activeCount: number | null;
  punishments: Object[];
  credits: Object[];
}

export interface IcResvRule {
  minResvTime?: number;
  maxResvTime?: number;
  timeInterval?: number;
  cancelTime?: number;
  earlyInTime?: number;
  earliestResvTime?: number;
  latestResvTime?: number;
  limit?: number;
}

export interface IcBusyInfo {
  startTime: string;
  endTime: string;
  /** 位掩码；128 已结束且无 4 使用中时视为释放 */
  status: number;
}

export interface IcRoom {
  devId: number;
  devName: string;
  labName: string;
  minUser?: number;
  maxUser?: number;
  /** 服务端没给就是空串；任一端为空即视为当天未开放，不做默认值兜底 */
  openStart: string;
  openEnd: string;
  rule: IcResvRule;
  busy: IcBusyInfo[];
}

export interface IcMember {
  accNo: number;
  logonName: string;
  trueName: string;
  /** 2 表示账号不可用；成员搜索结果需要按此过滤 */
  status: number;
  localstatus: number;
}

export interface IcDevInfo {
  devId: number;
  devName: string;
  labName: string;
}

export interface IcReservation {
  /** 服务端可能给数字或字符串，统一存字符串；没有就是空串 */
  resvId: string;
  uuid: string;
  appAccNo: number;
  testName: string;
  memo: string;
  /** 毫秒时间戳 */
  beginTime: number;
  endTime: number;
  status: number;
  members: IcMember[];
  devices: IcDevInfo[];
}

/** POST reserve/delete 的请求体：只认 uuid */
export interface ResvCancelBody {
  uuid: string;
}

/** POST reserve 的请求体，字段顺序与网页端一致 */
export interface ResvPayload {
  sysKind: number;
  appAccNo: number;
  memberKind: number;
  resvMember: number[];
  resvBeginTime: string;
  resvEndTime: string;
  testName: string;
  appUrl: string;
  captcha: string;
  resvProperty: number;
  resvDev: number[];
  memo: string;
}

interface RawAccount {
  accNo?: string | number;
  cardNo?: string | number;
  trueName?: string;
  logonName?: string;
}

interface RawResvRule {
  minResvTime?: string | number;
  maxResvTime?: string | number;
  timeInterval?: string | number;
  cancelTime?: string | number;
  earlyInTime?: string | number;
  earliestResvTime?: string | number;
  latestResvTime?: string | number;
  limit?: string | number;
}

interface RawBusyInfo {
  startTime?: string;
  endTime?: string;
  resvStatus?: string | number;
}

interface RawRoom {
  devId?: string | number;
  devName?: string;
  labName?: string;
  minUser?: string | number;
  maxUser?: string | number;
  openStart?: string;
  openEnd?: string;
  resvRule?: RawResvRule;
  resvInfo?: Object;
}

interface RawMember {
  accNo?: string | number;
  logonName?: string;
  trueName?: string;
  status?: string | number;
  localstatus?: string | number;
}

interface RawDevInfo {
  devId?: string | number;
  devName?: string;
  labName?: string;
}

interface RawReservation {
  resvId?: string | number;
  uuid?: string;
  appAccNo?: string | number;
  testName?: string;
  memo?: string;
  resvBeginTime?: string | number;
  resvEndTime?: string | number;
  resvStatus?: string | number;
  resvMemberInfoList?: Object;
  resvDevInfoList?: Object;
}

function optionalInt(value: string | number | undefined): number | undefined {
  if (typeof value === 'number') {
    return Number.isFinite(value) ? Math.trunc(value) : undefined;
  }
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? Math.trunc(parsed) : undefined;
  }
  return undefined;
}

function requiredInt(value: string | number | undefined, message: string): number {
  const parsed = optionalInt(value);
  if (parsed === undefined) {
    throw new ReserveProtocolError(message);
  }
  return parsed;
}

function textOf(value: string | undefined): string {
  return typeof value === 'string' ? value : '';
}

function isPlainObject(value: Object): boolean {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function objectList(value: Object | undefined | null, message: string): Object[] {
  if (value === undefined || value === null) {
    return [];
  }
  if (!Array.isArray(value)) {
    throw new ReserveProtocolError(message);
  }
  const list = value as Object[];
  for (let i = 0; i < list.length; i++) {
    if (!isPlainObject(list[i])) {
      throw new ReserveProtocolError(`${message}（第 ${i + 1} 项不是对象）`);
    }
  }
  return list;
}

function parseRule(raw: RawResvRule | undefined): IcResvRule {
  const rule: IcResvRule = {};
  if (raw === undefined) {
    return rule;
  }
  rule.minResvTime = optionalInt(raw.minResvTime);
  rule.maxResvTime = optionalInt(raw.maxResvTime);
  rule.timeInterval = optionalInt(raw.timeInterval);
  rule.cancelTime = optionalInt(raw.cancelTime);
  rule.earlyInTime = optionalInt(raw.earlyInTime);
  rule.earliestResvTime = optionalInt(raw.earliestResvTime);
  rule.latestResvTime = optionalInt(raw.latestResvTime);
  rule.limit = optionalInt(raw.limit);
  return rule;
}

function parseBusyInfo(item: Object, index: number): IcBusyInfo {
  const raw = item as RawBusyInfo;
  const startTime = textOf(raw.startTime);
  const endTime = textOf(raw.endTime);
  if (startTime === '' || endTime === '') {
    throw new ReserveProtocolError(`学习空间占用信息缺少时间（第 ${index + 1} 条）`);
  }
  return {
    startTime: startTime,
    endTime: endTime,
    status: optionalInt(raw.resvStatus) ?? 0
  };
}

function parseRoom(item: Object, index: number): IcRoom {
  const raw = item as RawRoom;
  const devId = requiredInt(raw.devId, `学习空间房间数据缺少 devId（第 ${index + 1} 间）`);
  const devName = textOf(raw.devName);
  if (devName === '') {
    throw new ReserveProtocolError(`学习空间房间数据缺少 devName（第 ${index + 1} 间）`);
  }
  const busy: IcBusyInfo[] = [];
  const rawBusy = raw.resvInfo;
  if (rawBusy !== undefined && rawBusy !== null) {
    if (!Array.isArray(rawBusy)) {
      throw new ReserveProtocolError(`学习空间占用列表格式异常（房间 ${devName}）`);
    }
    const items = rawBusy as Object[];
    for (let i = 0; i < items.length; i++) {
      if (!isPlainObject(items[i])) {
        throw new ReserveProtocolError(`学习空间占用列表格式异常（房间 ${devName}）`);
      }
      busy.push(parseBusyInfo(items[i], i));
    }
  }
  const room: IcRoom = {
    devId: devId,
    devName: devName,
    labName: textOf(raw.labName),
    openStart: textOf(raw.openStart).trim(),
    openEnd: textOf(raw.openEnd).trim(),
    rule: parseRule(raw.resvRule),
    busy: busy
  };
  room.minUser = optionalInt(raw.minUser);
  room.maxUser = optionalInt(raw.maxUser);
  return room;
}

/** data 为 null/undefined 时返回空列表（服务端无数据就是空） */
export function parseRooms(data: Object | undefined | null): IcRoom[] {
  if (data === undefined || data === null) {
    return [];
  }
  if (!Array.isArray(data)) {
    throw new ReserveProtocolError('学习空间房间数据不是数组');
  }
  const items = data as Object[];
  const rooms: IcRoom[] = [];
  for (let i = 0; i < items.length; i++) {
    if (!isPlainObject(items[i])) {
      throw new ReserveProtocolError(`学习空间房间数据格式异常（第 ${i + 1} 项不是对象）`);
    }
    rooms.push(parseRoom(items[i], i));
  }
  return rooms;
}

function parseMember(item: Object): IcMember {
  const raw = item as RawMember;
  return {
    accNo: optionalInt(raw.accNo) ?? 0,
    logonName: textOf(raw.logonName),
    trueName: textOf(raw.trueName),
    status: optionalInt(raw.status) ?? 0,
    localstatus: optionalInt(raw.localstatus) ?? 0
  };
}

function parseMemberList(value: Object | undefined | null, message: string): IcMember[] {
  const items = objectList(value, message);
  const members: IcMember[] = [];
  for (let i = 0; i < items.length; i++) {
    members.push(parseMember(items[i]));
  }
  return members;
}

/** account/getMembers 的 data */
export function parseMembers(data: Object | undefined | null): IcMember[] {
  return parseMemberList(data, '学习空间成员列表格式异常');
}

function parseDevInfo(item: Object): IcDevInfo {
  const raw = item as RawDevInfo;
  return {
    devId: optionalInt(raw.devId) ?? 0,
    devName: textOf(raw.devName),
    labName: textOf(raw.labName)
  };
}

function parseReservation(item: Object, index: number): IcReservation {
  const raw = item as RawReservation;
  const beginTime = requiredInt(raw.resvBeginTime, `学习空间预约缺少开始时间（第 ${index + 1} 条）`);
  const endTime = requiredInt(raw.resvEndTime, `学习空间预约缺少结束时间（第 ${index + 1} 条）`);
  return {
    resvId: raw.resvId === undefined || raw.resvId === null ? '' : `${raw.resvId}`,
    uuid: textOf(raw.uuid),
    appAccNo: requiredInt(raw.appAccNo, `学习空间预约缺少 appAccNo（第 ${index + 1} 条）`),
    testName: textOf(raw.testName),
    memo: textOf(raw.memo),
    beginTime: beginTime,
    endTime: endTime,
    status: optionalInt(raw.resvStatus) ?? 0,
    members: parseMemberList(raw.resvMemberInfoList, `学习空间预约成员格式异常（第 ${index + 1} 条）`),
    devices: parseDevices(raw.resvDevInfoList, index)
  };
}

function parseDevices(value: Object | undefined | null, index: number): IcDevInfo[] {
  const items = objectList(value, `学习空间预约房间信息格式异常（第 ${index + 1} 条）`);
  const devices: IcDevInfo[] = [];
  for (let i = 0; i < items.length; i++) {
    devices.push(parseDevInfo(items[i]));
  }
  return devices;
}

/** reserve/resvInfo 的 data；data 为 null 时返回空列表 */
export function parseReservations(data: Object | undefined | null): IcReservation[] {
  if (data === undefined || data === null) {
    return [];
  }
  if (!Array.isArray(data)) {
    throw new ReserveProtocolError('学习空间预约列表不是数组');
  }
  const items = data as Object[];
  const rows: IcReservation[] = [];
  for (let i = 0; i < items.length; i++) {
    if (!isPlainObject(items[i])) {
      throw new ReserveProtocolError(`学习空间预约列表格式异常（第 ${i + 1} 项不是对象）`);
    }
    rows.push(parseReservation(items[i], i));
  }
  return rows;
}

/** account/info 的 data */
export function parseAccountInfo(data: Object | undefined | null): IcAccount {
  if (data === undefined || data === null) {
    throw new ReserveProtocolError('学习空间账号信息为空');
  }
  if (!isPlainObject(data)) {
    throw new ReserveProtocolError('学习空间账号信息格式异常');
  }
  const raw = data as RawAccount;
  const accNo = typeof raw.accNo === 'number' ? raw.accNo : Number(raw.accNo);
  if (!Number.isInteger(accNo) || accNo <= 0) {
    throw new ReserveProtocolError(
      `学习空间账号信息缺少 accNo（字段：${Object.keys(raw as Object).join(',')}）`);
  }
  return {
    accNo: accNo,
    cardNo: typeof raw.cardNo === 'string' ? raw.cardNo : typeof raw.cardNo === 'number' ? `${raw.cardNo}` : '',
    trueName: textOf(raw.trueName),
    logonName: textOf(raw.logonName)
  };
}

/** reserve/count 的 data：可能是数字或数字字符串；其他形态按未知处理 */
export function parseCountData(data: Object | number | string | undefined | null): number | null {
  if (typeof data === 'number') {
    return Number.isFinite(data) ? Math.trunc(data) : null;
  }
  if (typeof data === 'string' && data.trim() !== '') {
    const value = Number(data);
    return Number.isFinite(value) ? Math.trunc(value) : null;
  }
  return null;
}

/** punishInfo / creditRec 的 data：数组且每项为对象；null 视为空列表 */
export function parseRecordList(data: Object | undefined | null, label: string): Object[] {
  return objectList(data, `${label}格式异常`);
}
