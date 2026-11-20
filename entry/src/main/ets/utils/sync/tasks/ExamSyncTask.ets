import examManager from '../../ExamManager';
import * as ExamStorage from '../../ExamStorage';
import { parseJsJson } from '../../tools';
import { EAMS_ORIGIN, SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncFallbackSpec, SyncResult, SyncTask } from '../SyncTypes';
import { extractCells, extractDataRows, extractTableById, htmlToText, normalizeWhitespace } from '../parsers/HtmlTable';
import { examInfoQueryJS } from '../extractors';

const EXAM_URL = `${EAMS_ORIGIN}/for-std/exam-arrange`;

/** 服务端渲染的考试表格与兜底脚本共用的中间结构 */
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

const EXAM_DATE_PATTERN = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}~\d{2}:\d{2}$/;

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
function parseExamHtml(html: string): RemoteExam[] {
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

function toExamAttribute(exam: RemoteExam): ExamStorage.examAttribute {
  const beginTimeStamp = new Date(exam.date.slice(0, 16)).getTime();
  const endTimeStamp = new Date(exam.date.slice(0, 11) + exam.date.slice(17, 22)).getTime();
  if (Number.isNaN(beginTimeStamp) || Number.isNaN(endTimeStamp)) {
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

function parseFallback(raw: string): RemoteExam[] {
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

class ExamSyncTask implements SyncTask<RemoteExam[]> {
  readonly id = 'exam';
  readonly service = 'eams';
  readonly fallback: SyncFallbackSpec<RemoteExam[]> = {
    request: {
      requestId: 'exam-source',
      kind: 'source',
      sourceId: 'exam',
      entryUrl: EXAM_URL,
      targetPrefix: EXAM_URL,
      extractScript: examInfoQueryJS
    },
    parse: (raw: string): RemoteExam[] => parseFallback(raw)
  };

  async fetch(ctx: SyncContext): Promise<RemoteExam[]> {
    await ctx.session.ensureEams();
    if (ctx.isCancelled()) {
      throw new SyncError(SyncErrorKind.Cancelled, '同步已取消');
    }
    const response = await ctx.session.fetch(EXAM_URL, {
      autoRedirect: true,
      maxRedirects: 10,
      timeoutMs: 20000
    });
    const effectiveUrl = response.effectiveUrl !== undefined
      ? response.effectiveUrl.toString()
      : response.request.url.toString();
    if (effectiveUrl.indexOf('/cas/login') >= 0) {
      throw new SyncError(SyncErrorKind.Session, '考试页被重定向到登录页');
    }
    if (response.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Network, `考试页返回 ${response.statusCode}`);
    }
    return parseExamHtml(responseText(response));
  }

  apply(raw: RemoteExam[]): SyncResult {
    if (raw.length === 0) {
      return { changed: 0, detail: '未获取到考试数据，保留本地记录' };
    }
    const remote: ExamStorage.examAttribute[] = [];
    for (let i = 0; i < raw.length; i++) {
      remote.push(toExamAttribute(raw[i]));
    }
    const merge = examManager.mergeOnlineExam(remote, (): void => ExamStorage.backupAutoBak());
    if (!merge.written) {
      return { changed: 0, detail: '考试已是最新' };
    }
    return {
      changed: merge.added + merge.updated + merge.removed,
      detail: `新增 ${merge.added}，更新 ${merge.updated}，移除 ${merge.removed}`
    };
  }
}

export default new ExamSyncTask();
