import * as ExamStorage from '../../ExamStorage';
import { parseJsJson } from '../../tools';
import { SyncError, SyncErrorKind } from '../CasSession';
import { extractCells, extractDataRows, extractTableById, htmlToText, normalizeWhitespace } from './HtmlTable';

const EXAM_DATE_PATTERN = /^(\d{4})-(\d{1,2})-(\d{1,2}) (\d{1,2}):(\d{2})~(\d{1,2}):(\d{2})$/;

/** 服务端渲染表格与兜底脚本共用的中间结构 */
export interface RemoteExam {
  id: string;
  type: string;
  name: string;
  date: string;
  classroom: string;
  building: string;
  campus: string;
  info: string;
}

interface ScriptExam {
  id?: string;
  type?: string;
  name?: string;
  date?: string;
  classroom?: string;
  building?: string;
  campus?: string;
  info?: string;
}

function clean(value: string | undefined): string {
  return normalizeWhitespace(value ?? '');
}

function normalizeExam(exam: ScriptExam): RemoteExam | null {
  const id = clean(exam.id);
  const date = clean(exam.date);
  if (id === '' && date === '' && clean(exam.name) === '') {
    return null;
  }
  if (id === '' || !EXAM_DATE_PATTERN.test(date)) {
    throw new SyncError(SyncErrorKind.Protocol, '考试日期或课堂号格式已变化');
  }
  return {
    id: id,
    type: clean(exam.type),
    name: clean(exam.name),
    date: date,
    classroom: clean(exam.classroom),
    building: clean(exam.building),
    campus: clean(exam.campus),
    info: clean(exam.info)
  };
}

/** 八列表格：课堂号 | 类型 | 课程 | 日期时间 | 考场 | 教学楼 | 校区 | 说明 */
export function parseExamHtml(html: string): RemoteExam[] {
  const table = extractTableById(html, 'exams');
  if (table === '') {
    throw new SyncError(SyncErrorKind.Protocol, '考试页缺少 #exams 表格');
  }
  const rows = extractDataRows(table);
  const exams: RemoteExam[] = [];
  for (let i = 0; i < rows.length; i++) {
    const cells = extractCells(rows[i]);
    if (cells.length < 8) {
      throw new SyncError(SyncErrorKind.Protocol, '考试表格列数已变化');
    }
    const values: string[] = [];
    for (let j = 0; j < cells.length; j++) {
      values.push(htmlToText(cells[j]));
    }
    const exam = normalizeExam({
      id: values[0],
      type: values[1],
      name: values[2],
      date: values[3],
      classroom: values[4],
      building: values[5],
      campus: values[6],
      info: values[7]
    });
    if (exam !== null) {
      exams.push(exam);
    }
  }
  return exams;
}

/** 兜底页面执行 examInfoQueryJS 后返回的 JSON 文本 */
export function parseExamFallback(raw: string): RemoteExam[] {
  const parsed = parseJsJson<ScriptExam[]>(raw);
  if (parsed === null || !Array.isArray(parsed)) {
    throw new SyncError(SyncErrorKind.Protocol, '兜底脚本未返回考试列表');
  }
  const exams: RemoteExam[] = [];
  for (let i = 0; i < parsed.length; i++) {
    const exam = normalizeExam(parsed[i]);
    if (exam !== null) {
      exams.push(exam);
    }
  }
  return exams;
}

/**
 * 考试日期单独解析，不依赖 Date 对 "yyyy-MM-dd HH:mm" 的宽松解析，
 * 避免不同引擎对空格分隔格式处理不一致。
 */
export function toExamAttribute(exam: RemoteExam): ExamStorage.examAttribute {
  const match = EXAM_DATE_PATTERN.exec(exam.date);
  if (match === null) {
    throw new SyncError(SyncErrorKind.Protocol, '考试日期无法解析');
  }
  const beginTimeStamp = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]),
    Number(match[4]), Number(match[5])).getTime();
  const endTimeStamp = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]),
    Number(match[6]), Number(match[7])).getTime();
  if (Number.isNaN(beginTimeStamp) || Number.isNaN(endTimeStamp) || endTimeStamp < beginTimeStamp) {
    throw new SyncError(SyncErrorKind.Protocol, '考试日期无法解析');
  }
  return {
    id: exam.id,
    type: exam.type,
    name: exam.name,
    date: exam.date,
    classroom: exam.classroom,
    building: exam.building,
    campus: exam.campus,
    info: exam.info,
    beginTimeStamp: beginTimeStamp,
    endTimeStamp: endTimeStamp,
    importance: 5,
    source: 'online'
  };
}
