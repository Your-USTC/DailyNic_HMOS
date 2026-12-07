import * as TodoStorage from '../../TodoStorage';
import { applyBorrowedBooks, LibraryBookInfo } from '../../LibrarySync';
import { OPAC_URL, SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncFallbackSpec, SyncResult, SyncTask } from '../SyncTypes';
import { borrowQueryJS } from '../extractors';
import { parseBorrowFallback, parseBorrowHtml } from '../parsers/LibraryParser';

const BOOK_LIST_PATTERN = /^https:\/\/opac\.lib\.ustc\.edu\.cn\/reader\/book_lst\.php([?#]|$)/;

class LibrarySyncTask implements SyncTask<LibraryBookInfo[]> {
  readonly id = 'library';
  readonly service = 'opac';
  readonly fallback: SyncFallbackSpec<LibraryBookInfo[]> = {
    request: {
      requestId: 'library-source',
      kind: 'source',
      sourceId: 'library',
      entryUrl: OPAC_URL,
      targetPrefix: OPAC_URL,
      extractScript: borrowQueryJS
    },
    parse: (raw: string): LibraryBookInfo[] => parseBorrowFallback(raw)
  };

  async fetch(ctx: SyncContext): Promise<LibraryBookInfo[]> {
    // ensureOpac 允许跟随整条 OAuth2 授权码链，返回的已经是 book_lst.php
    const response = await ctx.session.ensureOpac();
    const effectiveUrl = response.effectiveUrl !== undefined
      ? response.effectiveUrl.toString()
      : response.request.url.toString();
    if (!BOOK_LIST_PATTERN.test(effectiveUrl)) {
      throw new SyncError(SyncErrorKind.Session, '图书馆登录态已失效');
    }
    if (response.statusCode !== 200) {
      throw new SyncError(SyncErrorKind.Network, `借阅页返回 ${response.statusCode}`);
    }
    return parseBorrowHtml(responseText(response));
  }

  apply(raw: LibraryBookInfo[]): SyncResult {
    if (raw.length === 0) {
      return { changed: 0, detail: '当前没有在借图书，保留本地记录' };
    }
    const result = applyBorrowedBooks(raw, {
      staleMode: 'autoDone',
      beforeWrite: (): void => TodoStorage.backupAutoBak()
    });
    const changed = result.added + result.updated + result.markedDone;
    if (changed === 0) {
      return { changed: 0, detail: '借阅待办已是最新' };
    }
    return {
      changed: changed,
      detail: `新增 ${result.added}，更新 ${result.updated}，标记归还 ${result.markedDone}`
    };
  }
}

export default new LibrarySyncTask();
