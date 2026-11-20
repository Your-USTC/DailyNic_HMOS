import examManager from '../../ExamManager';
import * as ExamStorage from '../../ExamStorage';
import { EAMS_ORIGIN, SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncFallbackSpec, SyncResult, SyncTask } from '../SyncTypes';
import { examInfoQueryJS } from '../extractors';
import { parseExamFallback, parseExamHtml, RemoteExam, toExamAttribute } from '../parsers/ExamParser';

const EXAM_URL = `${EAMS_ORIGIN}/for-std/exam-arrange`;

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
    parse: (raw: string): RemoteExam[] => parseExamFallback(raw)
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
