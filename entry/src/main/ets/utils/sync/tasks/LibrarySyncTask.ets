import * as TodoStorage from '../../TodoStorage';
import { applyBorrowedBooks, LibraryBookInfo } from '../../LibrarySync';
import { parseJsJson } from '../../tools';
import { OPAC_URL, SyncError, SyncErrorKind, responseText } from '../CasSession';
import { SyncContext, SyncFallbackSpec, SyncResult, SyncTask } from '../SyncTypes';
import {
  extractCells, extractDataRows, extractFirstAnchorHtml, extractTableById, htmlToText, normalizeWhitespace
} from '../parsers/HtmlTable';
import { borrowQueryJS } from '../extractors';

const BOOK_LIST_PATTERN = /^https:\/\/opac\.lib\.ustc\.edu\.cn\/reader\/book_lst\.php([?#]|$)/;

interface ScriptBook {
  title?: string;
  author?: string;
  borrowDate?: string;
  dueTime?: number | null;
  location?: string;
  barcode?: string;
}

function clean(value: string | undefined): string {
  return normalizeWhitespace(value ?? '');
}

/** 应还日期取当天 23:59，与手动导入脚本一致 */
function parseDueTime(text: string): number | null {
  const match = /(\d{4})-(\d{1,2})-(\d{1,2})/.exec(text);
  if (match === null) {
    return null;
  }
  return new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]), 23, 59).getTime();
}

/**
 * 列序：条码号 | 题名/责任者 | 借阅日期 | 应还日期 | 续借量 | 馆藏地 | 附件 | 续借。
 * HTTP 路径下题名是数字 HTML 实体，htmlToText 已负责解码。
 */
function parseBorrowHtml(html: string): LibraryBookInfo[] {
  const table = extractTableById(html, 'tableSort');
  if (table === '') {
    throw new SyncError(SyncErrorKind.Protocol, '借阅页缺少 #tableSort 表格');
  }
  const rows = extractDataRows(table);
  const books: LibraryBookInfo[] = [];
  for (let i = 0; i < rows.length; i++) {
    const cells = extractCells(rows[i]);
    if (cells.length < 6) {
      continue;
    }
    const values: string[] = [];
    for (let j = 0; j < cells.length; j++) {
      values.push(htmlToText(cells[j]));
    }
    const titleAuthor = values[1];
    if (titleAuthor === '') {
      continue;
    }
    const slash = titleAuthor.lastIndexOf(' / ');
    // 与 borrowQueryJS 一致取题名链接文本；书名含「 / 」时按分隔符切分会截断
    const linkTitle = htmlToText(extractFirstAnchorHtml(cells[1]));
    const title = linkTitle !== '' ? linkTitle : (slash >= 0 ? titleAuthor.substring(0, slash) : titleAuthor).trim();
    if (title === '') {
      continue;
    }
    const author = slash >= 0 ? titleAuthor.substring(slash + 3).trim() : '';
    books.push({
      title: title,
      author: author,
      borrowDate: values[2],
      dueTime: parseDueTime(values[3]),
      location: values[5],
      barcode: values[0]
    });
  }
  if (rows.length > 0 && books.length === 0) {
    throw new SyncError(SyncErrorKind.Protocol, '借阅表格列序已变化，未解析出图书');
  }
  return books;
}

function parseFallback(raw: string): LibraryBookInfo[] {
  const parsed = parseJsJson<ScriptBook[]>(raw);
  if (parsed === null || !Array.isArray(parsed)) {
    throw new SyncError(SyncErrorKind.Protocol, '兜底脚本未返回借阅列表');
  }
  const books: LibraryBookInfo[] = [];
  for (let i = 0; i < parsed.length; i++) {
    const title = clean(parsed[i].title);
    if (title === '') {
      continue;
    }
    const dueTime = parsed[i].dueTime;
    books.push({
      title: title,
      author: clean(parsed[i].author),
      borrowDate: clean(parsed[i].borrowDate),
      dueTime: typeof dueTime === 'number' ? dueTime : null,
      location: clean(parsed[i].location),
      barcode: clean(parsed[i].barcode)
    });
  }
  return books;
}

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
    parse: (raw: string): LibraryBookInfo[] => parseFallback(raw)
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
