/**
 * HTTP 路径的 HTML 表格解析工具。
 *
 * WebView 的 innerText 会自动解码实体，HTTP 响应不会：OPAC 的书名就是
 * &#x7535;… 这样的数字实体，因此去标签后必须解码实体，否则书名不可读。
 */

const NAMED_ENTITIES: Record<string, string> = {
  'nbsp': ' ',
  'ensp': ' ',
  'emsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': '\'',
  'middot': '·',
  'hellip': '…'
};

function codePointToString(code: number): string {
  if (code <= 0xFFFF) {
    return String.fromCharCode(code);
  }
  const offset = code - 0x10000;
  return String.fromCharCode(0xD800 + (offset >> 10), 0xDC00 + (offset & 0x3FF));
}

/** 解码 &#xNNNN; / &#NNNN; / &nbsp; 等常见 HTML 实体 */
export function decodeHtmlEntities(text: string): string {
  if (text.indexOf('&') < 0) {
    return text;
  }
  let result = text.replace(/&#x([0-9a-fA-F]+);?/g,
    (match: string, hex: string): string => {
      const code = parseInt(hex, 16);
      return Number.isNaN(code) ? match : codePointToString(code);
    });
  result = result.replace(/&#(\d+);?/g, (match: string, dec: string): string => {
    const code = parseInt(dec, 10);
    return Number.isNaN(code) ? match : codePointToString(code);
  });
  result = result.replace(/&([a-zA-Z]+);/g, (match: string, name: string): string => {
    const decoded = NAMED_ENTITIES[name.toLowerCase()];
    return decoded === undefined ? match : decoded;
  });
  return result;
}

/** 去掉标签与注释，保留文本；<br> 与块级结束标签按 innerText 语义换成空格 */
export function stripTags(html: string): string {
  return html.replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<br\s*\/?>/gi, ' ')
    .replace(/<\/(p|div|li|tr|h[1-6])>/gi, ' ')
    .replace(/<[^>]*>/g, '');
}

/** 折叠空白（含 &nbsp; 与全角空格） */
export function normalizeWhitespace(text: string): string {
  return text.replace(/[\s\u00a0\u3000]+/g, ' ').trim();
}

/** 单元格/片段 HTML → 纯文本：先去掉标签，再解码实体，最后归一化空白 */
export function htmlToText(html: string): string {
  return normalizeWhitespace(decodeHtmlEntities(stripTags(html)));
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function hasIdAttribute(tag: string, id: string): boolean {
  const escaped = escapeRegExp(id);
  // 属性名前必须是行首或空白：\b 在 data-|id 处也成立，挡不住 data-id
  const pattern = new RegExp(`(?:^|\\s)id\\s*=\\s*("${escaped}"|'${escaped}'|${escaped})(?=\\s|/?>)`, 'i');
  return pattern.test(tag);
}

/**
 * 按 id 取出整个 <table>…</table> 片段；找不到返回空串。
 * 逐个子串 `<table …>` 核对 id 属性，避免 data-id 之类的前缀误命中。
 * 表格内不嵌套表格，因此取第一个 '</table>' 即可。
 */
export function extractTableById(html: string, id: string): string {
  const tagPattern = /<table\b[^>]*>/gi;
  let match = tagPattern.exec(html);
  while (match !== null) {
    if (hasIdAttribute(match[0], id)) {
      const start = match.index;
      // 开标签匹配不区分大小写，闭标签也必须一致
      const closePattern = /<\/table>/gi;
      closePattern.lastIndex = start + match[0].length;
      const close = closePattern.exec(html);
      if (close === null) {
        return '';
      }
      return html.substring(start, close.index + close[0].length);
    }
    match = tagPattern.exec(html);
  }
  return '';
}

/** 拆分出所有 <tr> 内部 HTML */
export function extractRows(tableHtml: string): string[] {
  const rows: string[] = [];
  const pattern = /<tr\b[^>]*>([\s\S]*?)<\/tr>/gi;
  let match = pattern.exec(tableHtml);
  while (match !== null) {
    rows.push(match[1]);
    match = pattern.exec(tableHtml);
  }
  return rows;
}

/** 只保留数据行：跳过含 <th> 的表头行 */
export function extractDataRows(tableHtml: string): string[] {
  const rows = extractRows(tableHtml);
  const result: string[] = [];
  for (let i = 0; i < rows.length; i++) {
    if (rows[i].indexOf('<th') < 0 && rows[i].indexOf('<TH') < 0) {
      result.push(rows[i]);
    }
  }
  return result;
}

/** 拆分一行内的单元格内部 HTML */
export function extractCells(rowHtml: string): string[] {
  const cells: string[] = [];
  const pattern = /<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/gi;
  let match = pattern.exec(rowHtml);
  while (match !== null) {
    cells.push(match[1]);
    match = pattern.exec(rowHtml);
  }
  return cells;
}

/** 取第一个 <a> 标签的内部 HTML；没有链接时返回空串 */
export function extractFirstAnchorHtml(html: string): string {
  const match = /<a\b[^>]*>([\s\S]*?)<\/a>/i.exec(html);
  return match === null ? '' : match[1];
}

/** 取 URL 去掉 query/hash 后的最后一段（用于识别 studentId） */
export function lastPathSegment(value: string): string {
  const clean = value.split('#')[0].split('?')[0];
  const index = clean.lastIndexOf('/');
  return index >= 0 ? clean.substring(index + 1) : clean;
}
