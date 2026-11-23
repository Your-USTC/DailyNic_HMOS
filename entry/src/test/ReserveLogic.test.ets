import { describe, it, expect } from '@ohos/hypium';

import {
  IcBusyInfo,
  IcMember,
  IcReservation,
  IcRoom,
  IcResvRule,
  parseAccountInfo,
  parseCountData,
  parseMembers,
  parseRecordList,
  parseReservations,
  parseRooms,
  RESERVE_KIND_SMALL,
  ReserveProtocolError
} from '../main/ets/utils/reserve/ReserveTypes';
import {
  BOOKING_STEP_MINUTES,
  assertRoomTimes,
  busyBlocks,
  buildResvPayload,
  campusDayNumber,
  campusMinuteOfDay,
  canCancel,
  dayNumberOfDate,
  dedupeReservations,
  formatClock,
  formatCampusStamp,
  formatDate,
  formatQueryDate,
  formatSubmitTime,
  freeBlocks,
  groupReservations,
  myReservations,
  pickMember,
  recordFields,
  reservationPhase,
  reservationQueryRange,
  reservationRelation,
  ReservationPhase,
  ReservationRelation,
  ReserveBlock,
  ReserveBookingInput,
  shouldStopPaging,
  uniqueMembers,
  validateBooking,
  validateWindow
} from '../main/ets/utils/reserve/ReserveLogic';

/** 2026-11-20 */
const DAY_A = dayNumberOfDate(2026, 11, 20);
/** 2026-11-20 07:00 +8，早于开放时间 */
const NOW_A = Date.UTC(2026, 10, 19, 23, 0, 0);

function busy(startTime: string, endTime: string, status: number = 1): IcBusyInfo {
  return { startTime: startTime, endTime: endTime, status: status };
}

function makeRoom(busyList: IcBusyInfo[], openStart: string = '08:00', openEnd: string = '22:00',
  rule: IcResvRule = {}): IcRoom {
  return {
    devId: 11,
    devName: '101',
    labName: '一楼',
    openStart: openStart,
    openEnd: openEnd,
    rule: rule,
    busy: busyList
  };
}

function withUsers(room: IcRoom, minUser: number, maxUser: number): IcRoom {
  room.minUser = minUser;
  room.maxUser = maxUser;
  return room;
}

function labels(blocks: ReserveBlock[]): string {
  const parts: string[] = [];
  for (let i = 0; i < blocks.length; i++) {
    parts.push(blocks[i].label);
  }
  return parts.join(',');
}

function booking(room: IcRoom, begin: number, end: number, day: number = DAY_A,
  members: number[] = [], title: string = '小组讨论', memo: string = ''): ReserveBookingInput {
  return {
    room: room,
    day: day,
    begin: begin,
    end: end,
    title: title,
    memo: memo,
    selfAccNo: 1,
    members: members
  };
}

function errorMessage(action: () => void): string {
  try {
    action();
  } catch (error) {
    return (error as Error).message;
  }
  return '';
}

function reservationRaw(id: number, appAccNo: number, beginMs: number, endMs: number,
  memberAccNos: number[]): string {
  const members: string[] = [];
  for (let i = 0; i < memberAccNos.length; i++) {
    members.push(`{"accNo":${memberAccNos[i]},"logonName":"s${memberAccNos[i]}","trueName":"同学${memberAccNos[i]}"}`);
  }
  return `{"resvId":${id},"uuid":"u${id}","appAccNo":${appAccNo},"testName":"主题${id}",` +
    `"resvBeginTime":${beginMs},"resvEndTime":${endMs},"resvStatus":1,` +
    `"resvMemberInfoList":[${members.join(',')}],` +
    `"resvDevInfoList":[{"devId":11,"devName":"101","labName":"一楼"}]}`;
}

function parseRows(rows: string[]): IcReservation[] {
  return parseReservations(JSON.parse(`[${rows.join(',')}]`));
}

export default function reserveLogicTest() {
  describe('reserveTime', () => {
    it('usesUtc8RegardlessOfDeviceZone', 0, () => {
      // 2026-11-23T16:30Z = 2026-11-24 00:30 +8
      const nowMs = Date.UTC(2026, 10, 23, 16, 30, 0);
      expect(campusDayNumber(nowMs)).assertEqual(dayNumberOfDate(2026, 11, 24));
      expect(campusMinuteOfDay(nowMs)).assertEqual(30);
      expect(formatQueryDate(campusDayNumber(nowMs))).assertEqual('20261124');
    });

    it('roundsMinuteUpWhenSecondsPresent', 0, () => {
      const nowMs = Date.UTC(2026, 10, 19, 23, 0, 30);
      expect(campusMinuteOfDay(nowMs)).assertEqual(7 * 60 + 1);
    });

    it('formatsDatesAndMidnight', 0, () => {
      expect(formatDate(DAY_A)).assertEqual('2026-11-20');
      expect(formatClock(1440)).assertEqual('24:00');
      expect(formatSubmitTime(DAY_A, 600)).assertEqual('2026-11-20 10:00:00');
      expect(formatSubmitTime(DAY_A, 1440)).assertEqual('2026-11-21 00:00:00');
    });

    it('rejectsInvalidCalendarDate', 0, () => {
      const message = errorMessage(() => dayNumberOfDate(2026, 2, 30));
      expect(message.length > 0).assertTrue();
    });
  });

  describe('reserveBusyBlocks', () => {
    it('parsesPlainClock', 0, () => {
      const room = makeRoom([busy('10:00', '11:30')]);
      expect(labels(busyBlocks(room, DAY_A))).assertEqual('10:00-11:30');
    });

    it('offsetsDatePrefixedTimesAcrossDays', 0, () => {
      const room = makeRoom([
        busy('2026-11-20T23:00:00', '2026-11-21T01:00:00'),
        busy('2026-11-19 23:00:00', '2026-11-20 01:00:00')
      ]);
      expect(labels(busyBlocks(room, DAY_A))).assertEqual('00:00-01:00,23:00-24:00');
    });

    it('accepts24AsEndOfDay', 0, () => {
      const room = makeRoom([busy('23:00', '24:00')]);
      expect(labels(busyBlocks(room, DAY_A))).assertEqual('23:00-24:00');
    });

    it('skipsReleasedStatusButKeepsInUse', 0, () => {
      const room = makeRoom([
        busy('09:00', '10:00', 128),
        busy('10:00', '11:00', 132),
        busy('11:00', '12:00', 64),
        busy('12:00', '13:00', 4)
      ]);
      expect(labels(busyBlocks(room, DAY_A))).assertEqual('10:00-11:00,11:00-12:00,12:00-13:00');
    });

    it('rejectsMalformedOccupancyTime', 0, () => {
      const room = makeRoom([busy('上午九点', '10:00')]);
      const message = errorMessage(() => busyBlocks(room, DAY_A));
      expect(message.length > 0).assertTrue();
    });
  });

  describe('reserveFreeBlocks', () => {
    it('splitsOpenRangeByBusyBlocks', 0, () => {
      const room = makeRoom([busy('10:00', '11:00'), busy('12:00', '13:30')]);
      const blocks = freeBlocks(room, DAY_A + 1, { nowMs: NOW_A });
      expect(labels(blocks)).assertEqual('08:00-10:00,11:00-12:00,13:30-22:00');
    });

    it('dropsGapsBelowThirtyMinutes', 0, () => {
      const room = makeRoom([busy('10:00', '11:00'), busy('11:20', '12:00')]);
      const blocks = freeBlocks(room, DAY_A + 1, { nowMs: NOW_A });
      expect(labels(blocks)).assertEqual('08:00-10:00,12:00-22:00');
    });

    it('startsTodayAtRoundedCurrentMinute', 0, () => {
      // 10:30:30 +8 → 10:31；到 11:00 只剩 29 分钟，默认下限会把它剔除
      const nowMs = Date.UTC(2026, 10, 20, 2, 30, 30);
      const room = makeRoom([busy('11:00', '12:00')]);
      const all = freeBlocks(room, DAY_A, { nowMs: nowMs, minMinutes: 1 });
      expect(labels(all)).assertEqual('10:31-11:00,12:00-22:00');
      const thirty = freeBlocks(room, DAY_A, { nowMs: nowMs });
      expect(labels(thirty)).assertEqual('12:00-22:00');
    });

    it('returnsNothingForPastDay', 0, () => {
      const room = makeRoom([]);
      expect(freeBlocks(room, DAY_A - 1, { nowMs: NOW_A }).length).assertEqual(0);
    });

    it('treatsMissingOpenHoursAsClosed', 0, () => {
      const room = makeRoom([], '', '22:00');
      expect(freeBlocks(room, DAY_A, { nowMs: NOW_A }).length).assertEqual(0);
    });

    it('supportsOpenUntil24', 0, () => {
      const room = makeRoom([busy('23:00', '24:00')], '08:00', '24:00');
      expect(labels(freeBlocks(room, DAY_A + 1, { nowMs: NOW_A }))).assertEqual('08:00-23:00');
    });

    it('mergesOverlappingBusyBlocks', 0, () => {
      const room = makeRoom([busy('10:00', '12:00'), busy('11:00', '13:00')]);
      expect(labels(freeBlocks(room, DAY_A + 1, { nowMs: NOW_A }))).assertEqual('08:00-10:00,13:00-22:00');
    });
  });

  describe('reserveValidation', () => {
    it('acceptsValidBooking', 0, () => {
      const room = withUsers(makeRoom([busy('10:00', '11:00')], '08:00', '22:00', {
        minResvTime: 30,
        maxResvTime: 120
      }), 2, 4);
      expect(validateBooking(booking(room, 660, 720, DAY_A, [2]), NOW_A) === null).assertTrue();
    });

    it('rejectsEndNotAfterBegin', 0, () => {
      const room = makeRoom([]);
      const message = validateBooking(booking(room, 660, 600), NOW_A);
      expect(message).assertEqual('结束时间须晚于开始时间');
    });

    it('requiresTenMinuteGrid', 0, () => {
      const room = makeRoom([]);
      const message = validateBooking(booking(room, 605, 660), NOW_A);
      expect(message).assertContain(`${BOOKING_STEP_MINUTES} 分钟刻度`);
    });

    it('enforcesRuleDurationsWhenPresent', 0, () => {
      const room = makeRoom([], '08:00', '22:00', { minResvTime: 30, maxResvTime: 60 });
      expect(validateBooking(booking(room, 600, 620), NOW_A)).assertContain('单次最短 30 分钟');
      expect(validateBooking(booking(room, 600, 720), NOW_A)).assertContain('单次最长 60 分钟');
    });

    it('skipsMissingRuleInsteadOfDefaulting', 0, () => {
      const room = makeRoom([]);
      expect(validateBooking(booking(room, 600, 620), NOW_A) === null).assertTrue();
    });

    it('rejectsOutsideOpenHours', 0, () => {
      const room = makeRoom([]);
      expect(validateBooking(booking(room, 420, 600), NOW_A)).assertContain('超出开放时间 08:00-22:00');
    });

    it('rejectsPastStartToday', 0, () => {
      const room = makeRoom([]);
      const nowMs = Date.UTC(2026, 10, 20, 3, 0, 0); // 11:00 +8
      expect(validateBooking(booking(room, 600, 660), nowMs)).assertContain('开始时间已过');
    });

    it('rejectsOverlapButAllowsTouching', 0, () => {
      const room = makeRoom([busy('10:00', '11:00')]);
      expect(validateBooking(booking(room, 630, 690), NOW_A)).assertContain('与已有预约冲突：10:00-11:00');
      expect(validateBooking(booking(room, 660, 720), NOW_A) === null).assertTrue();
    });

    it('requiresTitleAndLimitsMemoByCodePoint', 0, () => {
      const room = makeRoom([]);
      expect(validateBooking(booking(room, 600, 660, DAY_A, [], '  '), NOW_A)).assertEqual('主题必填');
      let emoji50 = '';
      for (let i = 0; i < 50; i++) {
        emoji50 += '😀';
      }
      expect(validateBooking(booking(room, 600, 660, DAY_A, [], '讨论', emoji50), NOW_A) === null).assertTrue();
      expect(validateBooking(booking(room, 600, 660, DAY_A, [], '讨论', `${emoji50}😀`), NOW_A))
        .assertContain('备注最多 50 字');
    });

    it('validatesMemberCountWithDedupe', 0, () => {
      const room = withUsers(makeRoom([]), 3, 4);
      expect(validateBooking(booking(room, 600, 660), NOW_A)).assertContain('至少需要 3 人');
      expect(validateBooking(booking(room, 600, 660, DAY_A, [2, 2]), NOW_A)).assertContain('当前 2 人');
      expect(validateBooking(booking(room, 600, 660, DAY_A, [2, 3]), NOW_A) === null).assertTrue();

      const small = withUsers(makeRoom([]), 1, 2);
      expect(validateBooking(booking(small, 600, 660, DAY_A, [2, 3]), NOW_A)).assertContain('最多 2 人');
    });
  });

  describe('reserveWindow', () => {
    it('checksOnlyTheTimeWindow', 0, () => {
      const room = makeRoom([]);
      // 主题为空、人数为 0 也不影响时段校验
      expect(validateWindow(room, DAY_A, 600, 660, NOW_A) === null).assertTrue();
      expect(validateWindow(room, DAY_A, 600, 600, NOW_A)).assertEqual('结束时间须晚于开始时间');
      expect(validateWindow(room, DAY_A, 605, 665, NOW_A)).assertContain('10 分钟刻度');
      expect(validateWindow(room, DAY_A, 480, 1330, NOW_A)).assertContain('超出开放时间');
    });

    it('rejectsPastAndConflictingWindows', 0, () => {
      const busyRoom = makeRoom([busy('10:00', '11:00')]);
      expect(validateWindow(busyRoom, DAY_A, 630, 690, NOW_A)).assertContain('与已有预约冲突');
      expect(validateWindow(busyRoom, DAY_A, 660, 720, NOW_A) === null).assertTrue();
      const nowInDay = Date.UTC(2026, 10, 20, 2, 30, 0);
      expect(validateWindow(busyRoom, DAY_A, 600, 660, nowInDay)).assertContain('开始时间已过');
    });

    it('formatsStampsInUtc8', 0, () => {
      // 2026-11-23T16:30Z = 2026-11-24 00:30 +8
      expect(formatCampusStamp(Date.UTC(2026, 10, 23, 16, 30, 0))).assertEqual('2026-11-24 00:30');
      expect(formatCampusStamp(Date.UTC(2026, 10, 20, 1, 5, 0))).assertEqual('2026-11-20 09:05');
    });
  });

  describe('reserveRoomTimes', () => {
    it('acceptsClosedRoomAndValidOccupancy', 0, () => {
      assertRoomTimes(makeRoom([], '', ''));
      assertRoomTimes(makeRoom([busy('2026-11-20T23:00:00', '2026-11-21T01:00:00')]));
    });

    it('rejectsMalformedOpenHours', 0, () => {
      const message = errorMessage(() => assertRoomTimes(makeRoom([], '上午八点', '22:00')));
      expect(message).assertContain('房间「101」时间数据异常');
    });

    it('rejectsMalformedOccupancyTime', 0, () => {
      const message = errorMessage(() => assertRoomTimes(makeRoom([busy('九点', '10:00')])));
      expect(message).assertContain('时间数据异常');
    });
  });

  describe('reservePayload', () => {
    it('dedupesMembersWithSelfFirst', 0, () => {
      expect(labels([])).assertEqual('');
      expect(JSON.stringify(uniqueMembers(1, [2, 3, 2]))).assertEqual('[1,2,3]');
      expect(JSON.stringify(uniqueMembers(1, [1, 2]))).assertEqual('[1,2]');
    });

    it('buildsPayloadMatchingWebFields', 0, () => {
      const room = makeRoom([]);
      const payload = buildResvPayload(booking(room, 600, 660, DAY_A, [2, 3, 2], '周会', '带电脑'));
      expect(payload.sysKind).assertEqual(1);
      expect(payload.appAccNo).assertEqual(1);
      expect(payload.memberKind).assertEqual(1);
      expect(JSON.stringify(payload.resvMember)).assertEqual('[1,2,3]');
      expect(payload.resvBeginTime).assertEqual('2026-11-20 10:00:00');
      expect(payload.resvEndTime).assertEqual('2026-11-20 11:00:00');
      expect(payload.testName).assertEqual('周会');
      expect(payload.appUrl).assertEqual('');
      expect(payload.captcha).assertEqual('');
      expect(payload.resvProperty).assertEqual(0);
      expect(JSON.stringify(payload.resvDev)).assertEqual('[11]');
      expect(payload.memo).assertEqual('带电脑');
    });

    it('rollsMidnightToNextDay', 0, () => {
      const payload = buildResvPayload(booking(makeRoom([], '08:00', '24:00'), 1380, 1440));
      expect(payload.resvBeginTime).assertEqual('2026-11-20 23:00:00');
      expect(payload.resvEndTime).assertEqual('2026-11-21 00:00:00');
    });
  });

  describe('reserveParsing', () => {
    it('parsesRoomsAndRulesWithRuntimeChecks', 0, () => {
      const data: Object = JSON.parse(`[{"devId":"100482306","devName":"研讨室 A","labName":"一楼",` +
        `"minUser":"2","maxUser":6,"openStart":"08:00","openEnd":"22:00",` +
        `"resvRule":{"maxResvTime":"240","minResvTime":30},` +
        `"resvInfo":[{"startTime":"09:00","endTime":"10:00","resvStatus":"1"}]}]`);
      const rooms = parseRooms(data);
      expect(rooms.length).assertEqual(1);
      expect(rooms[0].devId).assertEqual(100482306);
      expect(rooms[0].minUser).assertEqual(2);
      expect(rooms[0].maxUser).assertEqual(6);
      expect(rooms[0].rule.minResvTime).assertEqual(30);
      expect(rooms[0].rule.maxResvTime).assertEqual(240);
      expect(rooms[0].busy.length).assertEqual(1);
      expect(rooms[0].busy[0].status).assertEqual(1);
    });

    it('returnsEmptyRoomsForNullAndRejectsMissingFields', 0, () => {
      expect(parseRooms(null).length).assertEqual(0);
      const message = errorMessage(() => parseRooms(JSON.parse('[{"devId":1}]')));
      expect(message).assertContain('devName');
      expect(errorMessage(() => parseRooms(JSON.parse('{}'))).length > 0).assertTrue();
    });

    it('parsesAccountInfo', 0, () => {
      const account = parseAccountInfo(
        JSON.parse('{"accNo":"1234567","cardNo":9001,"trueName":"张三","logonName":"PB25151733"}'));
      expect(account.accNo).assertEqual(1234567);
      expect(account.cardNo).assertEqual('9001');
      expect(account.trueName).assertEqual('张三');
      expect(account.logonName).assertEqual('PB25151733');
      const message = errorMessage(() => parseAccountInfo(JSON.parse('{"trueName":"李四"}')));
      expect(message).assertContain('accNo');
    });

    it('filtersUnusableMembers', 0, () => {
      const hits = parseMembers(JSON.parse('[{"accNo":2,"logonName":"PB2","status":1},' +
        '{"accNo":5,"logonName":"PB5","status":1},' +
        '{"accNo":3,"logonName":"PB3","status":2},' +
        '{"accNo":4,"logonName":"PB4","localstatus":2}]'));
      const ambiguous = pickMember(hits, 'PB');
      expect(ambiguous.message).assertContain('匹配多条记录');
      const single = pickMember([hits[0]], 'PB2');
      expect(single.message).assertEqual('');
      expect(single.member?.accNo).assertEqual(2);
      const unusable: IcMember[] = [hits[2], hits[3]];
      expect(pickMember(unusable, 'PB3').message).assertContain('查不到可用成员');
    });

    it('parsesReservationsWithMembersAndDevices', 0, () => {
      const rows = parseRows([reservationRaw(1, 1, 1000, 2000, [2, 3])]);
      expect(rows.length).assertEqual(1);
      expect(rows[0].resvId).assertEqual('1');
      expect(rows[0].appAccNo).assertEqual(1);
      expect(rows[0].members.length).assertEqual(2);
      expect(rows[0].devices[0].devName).assertEqual('101');
      expect(parseReservations(null).length).assertEqual(0);
      expect(errorMessage(() => parseReservations(JSON.parse('[{"resvId":1}]'))).length > 0).assertTrue();
    });
  });

  describe('reserveMyReservations', () => {
    it('detectsRelationHostMemberNone', 0, () => {
      const rows = parseRows([
        reservationRaw(1, 7, 1000, 2000, [2]),
        reservationRaw(2, 8, 3000, 4000, [7])
      ]);
      expect(reservationRelation(rows[0], 7)).assertEqual(ReservationRelation.Host);
      expect(reservationRelation(rows[1], 7)).assertEqual(ReservationRelation.Member);
      expect(reservationRelation(rows[0], 9)).assertEqual(ReservationRelation.None);
    });

    it('phasesByTimeBoundaries', 0, () => {
      const rows = parseRows([reservationRaw(1, 7, 1000, 2000, [])]);
      expect(reservationPhase(rows[0], 999)).assertEqual(ReservationPhase.Upcoming);
      expect(reservationPhase(rows[0], 1000)).assertEqual(ReservationPhase.Ongoing);
      expect(reservationPhase(rows[0], 1999)).assertEqual(ReservationPhase.Ongoing);
      expect(reservationPhase(rows[0], 2000)).assertEqual(ReservationPhase.Ended);
    });

    it('dedupesByResvIdThenUuid', 0, () => {
      const rows = parseRows([
        reservationRaw(1, 7, 1000, 2000, []),
        reservationRaw(1, 7, 1000, 2000, []),
        '{"uuid":"only","appAccNo":7,"resvBeginTime":3000,"resvEndTime":4000}',
        '{"uuid":"only","appAccNo":7,"resvBeginTime":3000,"resvEndTime":4000}'
      ]);
      expect(rows.length).assertEqual(4);
      expect(dedupeReservations(rows).length).assertEqual(2);
    });

    it('filtersByRelationAndSortsDesc', 0, () => {
      const rows = parseRows([
        reservationRaw(1, 7, 1000, 2000, []),
        reservationRaw(2, 8, 5000, 6000, [7]),
        reservationRaw(3, 9, 9000, 10000, [])
      ]);
      expect(myReservations(rows, 7, false).length).assertEqual(1);
      const both = myReservations(rows, 7, true);
      expect(both.length).assertEqual(2);
      expect(both[0].resvId).assertEqual('2');
      expect(both[1].resvId).assertEqual('1');
    });

    it('groupsInPhaseOrder', 0, () => {
      const rows = parseRows([
        reservationRaw(1, 7, 1000, 2000, []),
        reservationRaw(2, 7, 3000, 5000, []),
        reservationRaw(3, 7, 6000, 7000, [])
      ]);
      const groups = groupReservations(rows, 3500);
      expect(groups.length).assertEqual(3);
      expect(groups[0].phase).assertEqual(ReservationPhase.Ongoing);
      expect(groups[0].rows[0].resvId).assertEqual('2');
      expect(groups[1].phase).assertEqual(ReservationPhase.Upcoming);
      expect(groups[1].rows[0].resvId).assertEqual('3');
      expect(groups[2].phase).assertEqual(ReservationPhase.Ended);
      expect(groups[2].rows[0].resvId).assertEqual('1');
    });

    it('computesQueryRange', 0, () => {
      const recent = reservationQueryRange(7, NOW_A);
      expect(recent.beginDate).assertEqual('2026-11-13');
      expect(recent.endDate).assertEqual('2026-11-22');
      const all = reservationQueryRange(null, NOW_A);
      expect(all.beginDate).assertEqual('2019-01-01');
      expect(all.endDate).assertEqual('2026-11-22');
    });

    it('stopsPagingOnEmptyOrCountOrShortPage', 0, () => {
      expect(shouldStopPaging(0, null, 0)).assertTrue();
      expect(shouldStopPaging(100, 100, 100)).assertTrue();
      expect(shouldStopPaging(120, 500, 30)).assertTrue();
      expect(shouldStopPaging(100, null, 100)).assertFalse();
      expect(shouldStopPaging(100, 250, 100)).assertFalse();
    });

    it('allowsCancelOnlyForHostBeforeStart', 0, () => {
      const rows = parseRows([
        reservationRaw(1, 7, 1000, 2000, []),
        reservationRaw(2, 8, 1000, 2000, [7])
      ]);
      expect(canCancel(rows[0], 7, 900)).assertTrue();
      expect(canCancel(rows[0], 7, 1000)).assertFalse();
      expect(canCancel(rows[0], 7, 1500)).assertFalse();
      expect(canCancel(rows[1], 7, 900)).assertFalse();
    });
  });

  describe('reserveProfile', () => {
    it('parsesCountAndRecordPayloads', 0, () => {
      expect(parseCountData(3)).assertEqual(3);
      expect(parseCountData('4')).assertEqual(4);
      expect(parseCountData('abc')).assertEqual(null);
      expect(parseCountData(null)).assertEqual(null);
      expect(parseRecordList(null, '记录').length).assertEqual(0);
      expect(parseRecordList(JSON.parse('[{"a":1}]'), '记录').length).assertEqual(1);
      expect(errorMessage(() => parseRecordList(JSON.parse('{}'), '记录'))).assertContain('记录格式异常');
      expect(errorMessage(() => parseRecordList(JSON.parse('[1]'), '记录'))).assertContain('记录格式异常');
    });

    it('formatsRecordFieldsWithoutGuessing', 0, () => {
      const fields = recordFields(JSON.parse('{"creditScore":100,"reason":"逾期","nested":{"a":1}}'));
      expect(fields.length).assertEqual(3);
      expect(fields[0].name).assertEqual('creditScore');
      expect(fields[0].value).assertEqual('100');
      expect(fields[1].value).assertEqual('逾期');
      expect(fields[2].value).assertEqual('{"a":1}');
    });
  });

  describe('reserveConstants', () => {
    it('keepsKindAndProtocolTypesSane', 0, () => {
      expect(RESERVE_KIND_SMALL).assertEqual(100482305);
      const member: IcMember = {
        accNo: 1,
        logonName: 'PB1',
        trueName: '甲',
        status: 1,
        localstatus: 1
      };
      expect(member.accNo).assertEqual(1);
      expect(new ReserveProtocolError('x').name).assertEqual('ReserveProtocolError');
    });
  });
}