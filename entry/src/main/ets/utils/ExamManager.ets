import * as ExamStorage from './ExamStorage';

export function areExamAttributesEqual(a: ExamStorage.examAttribute, b: ExamStorage.examAttribute): boolean {
  // 基本类型直接比较
  if (a.id !== b.id) return false;
  if (a.type !== b.type) return false;
  if (a.name !== b.name) return false;
  if (a.date !== b.date) return false;
  if (a.classroom !== b.classroom) return false;
  if (a.building !== b.building) return false;
  if (a.campus !== b.campus) return false;
  if (a.info !== b.info) return false;
  if (a.importance !== b.importance) return false;
  // 所有字段都相同
  return true;
}

/** 线上考试合并结果，用于同步状态展示 */
export interface ExamMergeResult {
  /** 远程新增 */
  added: number;
  /** 本地已有、被远程覆盖 */
  updated: number;
  /** 本地保留（手动考试或远程已移除但尚未过期） */
  kept: number;
  /** 本地被丢弃（远程已移除且已过期） */
  removed: number;
  /** 本次合并是否真正写盘（无变化时为 false） */
  written: boolean;
}

function areExamListsEqual(a: ExamStorage.examAttribute[], b: ExamStorage.examAttribute[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const left = a[i];
    const right = b[i];
    if (left.id !== right.id || left.type !== right.type || left.name !== right.name ||
      left.date !== right.date || left.classroom !== right.classroom || left.building !== right.building ||
      left.campus !== right.campus || left.info !== right.info) {
      return false;
    }
    if (left.beginTimeStamp !== right.beginTimeStamp || left.endTimeStamp !== right.endTimeStamp) {
      return false;
    }
    if (left.importance !== right.importance) {
      return false;
    }
    if ((left.source ?? '') !== (right.source ?? '')) {
      return false;
    }
  }
  return true;
}

const DAY_MS = 24 * 60 * 60 * 1000;

class examManager {
  allExamInfo: ExamStorage.examAttribute[] = [];

  readStoredExam() {
    this.allExamInfo = ExamStorage.getExams();
  }

  storeExam(data: ExamStorage.examAttribute[]) {
    for (let i = 0; i < data.length; i++) {
      data[i].beginTimeStamp = new Date(data[i].date.slice(0, 16)).getTime();
      data[i].endTimeStamp = new Date(data[i].date.slice(0, 11) + data[i].date.slice(17, 22)).getTime();
      data[i].source = 'online';
      if (data[i].importance == undefined)
        data[i].importance = 5;
    }
    data.sort((a, b) => {
      if (a.importance !== b.importance) {
        return b.importance - a.importance;
      }
      return a.beginTimeStamp - b.beginTimeStamp;
    });
    ExamStorage.setExams(data);
  }

  /** 补齐线上考试的时间戳与默认重要度，并复制成独立对象 */
  private prepareOnlineExam(exam: ExamStorage.examAttribute): ExamStorage.examAttribute {
    const copy: ExamStorage.examAttribute = {
      id: exam.id,
      type: exam.type,
      name: exam.name,
      date: exam.date,
      classroom: exam.classroom,
      building: exam.building,
      campus: exam.campus,
      info: exam.info,
      beginTimeStamp: new Date(exam.date.slice(0, 16)).getTime(),
      endTimeStamp: new Date(exam.date.slice(0, 11) + exam.date.slice(17, 22)).getTime(),
      importance: exam.importance === undefined ? 5 : exam.importance,
      source: 'online'
    };
    return copy;
  }

  /**
   * 合并线上考试到本地，替代整表覆盖。
   * - 本地手动考试（source 非 online）始终保留；
   * - 本地已有同 id 的考试用远程字段覆盖，但保留本地重要度；
   * - 远程已移除、但尚未过期的本地考试暂时保留（可能刚被取消或改期）；
   * - 远程已移除且已过期的线上考试丢弃。
   * @param remote 本次从教务页解析到的考试列表
   * @param beforeWrite 确认有变化、写盘前调用（自动路径用来创建 .autobak 备份）
   * @returns 各类变更数量
   */
  mergeOnlineExam(remote: ExamStorage.examAttribute[], beforeWrite?: () => void): ExamMergeResult {
    this.readStoredExam();
    const now = Date.now();
    const remoteById: Map<string, ExamStorage.examAttribute> = new Map<string, ExamStorage.examAttribute>();
    remote.forEach((exam: ExamStorage.examAttribute): void => {
      const prepared = this.prepareOnlineExam(exam);
      remoteById.set(prepared.id, prepared);
    });
    const next: ExamStorage.examAttribute[] = [];
    const result: ExamMergeResult = { added: 0, updated: 0, kept: 0, removed: 0, written: false };
    this.allExamInfo.forEach((local: ExamStorage.examAttribute): void => {
      if (local.source !== 'online') {
        if (local.importance === undefined) {
          local.importance = 5;
        }
        next.push(local);
        result.kept++;
        return;
      }
      const online = remoteById.get(local.id);
      if (online !== undefined) {
        online.importance = local.importance === undefined ? 5 : local.importance;
        next.push(online);
        remoteById.delete(local.id);
        if (!areExamAttributesEqual(local, online)) {
          result.updated++;
        }
        return;
      }
      if (local.beginTimeStamp >= now - DAY_MS) {
        if (local.importance === undefined) {
          local.importance = 5;
        }
        next.push(local);
        result.kept++;
      } else {
        result.removed++;
      }
    });
    remoteById.forEach((exam: ExamStorage.examAttribute): void => {
      next.push(exam);
      result.added++;
    });
    next.sort((a, b) => {
      if (a.importance !== b.importance) {
        return b.importance - a.importance;
      }
      return a.beginTimeStamp - b.beginTimeStamp;
    });
    const changed = !areExamListsEqual(this.allExamInfo, next);
    this.allExamInfo = next;
    if (changed) {
      if (beforeWrite !== undefined) {
        beforeWrite();
      }
      ExamStorage.setExams(next);
      result.written = true;
    }
    return result;
  }

  addExam(newExam: ExamStorage.examAttribute) {
    newExam.beginTimeStamp = new Date(newExam.date.slice(0, 16)).getTime();
    newExam.endTimeStamp = new Date(newExam.date.slice(0, 11) + newExam.date.slice(17, 22)).getTime();
    this.allExamInfo.push(newExam);
    this.allExamInfo.sort((a, b) => {
      if (a.importance !== b.importance) {
        return b.importance - a.importance;
      }
      return a.beginTimeStamp - b.beginTimeStamp;
    });
    ExamStorage.setExams(this.allExamInfo);
  }

  deleteExam(deletedExam: ExamStorage.examAttribute) {
    for (let i = this.allExamInfo.length - 1; i >= 0; i--)
      if (areExamAttributesEqual(deletedExam, this.allExamInfo[i])) {
        this.allExamInfo.splice(i, 1);
        break;
      }
    ExamStorage.setExams(this.allExamInfo);
  }
}

export default new examManager();