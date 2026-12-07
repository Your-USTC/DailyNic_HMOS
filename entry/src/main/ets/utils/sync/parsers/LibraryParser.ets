import { LibraryBookInfo } from '../../LibrarySync';
import { parseJsJson } from '../../tools';
import { SyncError, SyncErrorKind } from '../CasSession';
import {
  extractCells, extractDataRows, extractFirstAnchorHtml, extractTableById, htmlToText, normalizeWhitespace
} from './HtmlTable';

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
export function parseBorrowHtml(html: string): LibraryBookInfo[] {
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

/** 兜底页面执行 borrowQueryJS 后返回的 JSON 文本 */
export function parseBorrowFallback(raw: string): LibraryBookInfo[] {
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
