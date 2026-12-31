import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { hostContext } from '../constants/BasicConstants';

import { discardFiles } from './ChatFiles';
import { ChatImage, discardImages } from './ChatImages';

interface RemovedAttachments {
  images: ChatImage[];
  files: ChatFile[];
}

export interface ChatFile {
  pdfId?: string;
  name: string;
  text: string;
}

export interface ChatStep {
  kind: string;
  text: string;
  args?: string;
  result?: string;
}

export interface ChatTurn {
  promptTokens?: number;
  contextKey?: number;
  // Summary of the conversation through this turn, inclusive.
  contextSummary?: string;
  steps?: ChatStep[];
  files?: ChatFile[];
  images?: ChatImage[];
  question: string;
  answer: string;
  reasoning?: string;
}

export interface SavedTurn extends ChatTurn {
  // Only a marker is loaded with history. Tool data can include large PDF images.
  retry?: string;
  seq: number;
  nickname: string;
  avatar: string;
}

export interface Persona {
  id: string;
  nickname: string;
  avatarId: string;
  avatar: string;
  prompt: string;
}

export const DEFAULT_PERSONA: Persona = { id: '', nickname: 'AI 助手', avatarId: '', avatar: '', prompt: '' };

interface LoadedChat {
  turns: SavedTurn[];
  avatars: Record<string, string>;
}

export interface ChatBranch {
  id: string;
  turns: SavedTurn[];
}

interface AppendedTurn {
  id: string;
  turn: SavedTurn;
}

export interface ChatSummary {
  id: string;
  title: string;
  updatedAt: number;
  count: number;
  /** 搜索命中消息内容时的摘录；仅标题命中或未搜索时缺省 */
  snippet?: string;
}

export type ChatSortOrder = 'recent' | 'oldest' | 'title';

export interface ChatListQuery {
  /** 空串表示不筛选；非空时匹配标题、提问与回答，忽略 ASCII 大小写 */
  keyword: string;
  sort: ChatSortOrder;
  offset: number;
  limit: number;
}

export interface ChatListPage {
  chats: ChatSummary[];
  hasMore: boolean;
}

export const CHAT_CHANGED = 'aiChatChanged';

function chatListOrder(sort: ChatSortOrder): string {
  switch (sort) {
    case 'oldest':
      return 'ORDER BY updatedAt ASC, lastSeq ASC';
    case 'title':
      return 'ORDER BY title COLLATE NOCASE ASC, updatedAt DESC';
    default:
      return 'ORDER BY updatedAt DESC, lastSeq DESC';
  }
}

function chatSnippet(text: string, keyword: string): string {
  const at = text.toLowerCase().indexOf(keyword);
  if (at < 0) return '';
  const from = Math.max(0, at - 18);
  const to = Math.min(text.length, at + keyword.length + 42);
  let result = text.slice(from, to).replace(/\s+/g, ' ').trim();
  if (from > 0) result = '…' + result;
  if (to < text.length) result = result + '…';
  return result;
}

export interface ChatTable {
  name: string;
  strings: string[];
  numbers: string[];
}

export const CHAT_TABLES: ChatTable[] = [
  { name: 'avatars', strings: ['id', 'data'], numbers: [] },
  { name: 'personas', strings: ['id', 'nickname', 'avatar', 'prompt'], numbers: ['active'] },
  { name: 'chats', strings: ['id', 'title'], numbers: ['updatedAt', 'count', 'lastSeq', 'manualTitle'] },
  { name: 'turns', strings: ['chat', 'question', 'answer', 'reasoning', 'nickname', 'avatar', 'images', 'files',
    'steps', 'contextSummary', 'retry'], numbers: ['seq', 'created', 'promptTokens', 'contextKey'] }
];

export type ChatArchive = Record<string, relationalStore.ValuesBucket[]>;
const CHAT_DB = 'ai_chat.db';

class AIChatStore {
  private opening?: Promise<relationalStore.RdbStore>;

  private async open(): Promise<relationalStore.RdbStore> {
    const db = await relationalStore.getRdbStore(hostContext(), {
      name: CHAT_DB, securityLevel: relationalStore.SecurityLevel.S3
    });
    await db.executeSql(`CREATE TABLE IF NOT EXISTS turns (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, chat TEXT NOT NULL,
      question TEXT NOT NULL, answer TEXT NOT NULL, reasoning TEXT NOT NULL DEFAULT '', created INTEGER NOT NULL,
      nickname TEXT NOT NULL DEFAULT 'AI 助手', avatar TEXT NOT NULL DEFAULT '')`);
    const columns = await db.querySql('SELECT * FROM turns LIMIT 0');
    const migrate = !columns.columnNames.includes('images');
    const addFiles = !columns.columnNames.includes('files');
    const addRetry = !columns.columnNames.includes('retry');
    const addSteps = !columns.columnNames.includes('steps');
    const addUsage = !columns.columnNames.includes('promptTokens');
    const addKey = !columns.columnNames.includes('contextKey');
    const addSummary = !columns.columnNames.includes('contextSummary');
    columns.close();
    if (addUsage) await db.executeSql('ALTER TABLE turns ADD COLUMN promptTokens INTEGER NOT NULL DEFAULT 0');
    if (addKey) await db.executeSql('ALTER TABLE turns ADD COLUMN contextKey INTEGER NOT NULL DEFAULT 0');
    if (addSummary) await db.executeSql("ALTER TABLE turns ADD COLUMN contextSummary TEXT NOT NULL DEFAULT ''");
    if (addSteps) await db.executeSql("ALTER TABLE turns ADD COLUMN steps TEXT NOT NULL DEFAULT '[]'");
    if (addRetry) await db.executeSql("ALTER TABLE turns ADD COLUMN retry TEXT NOT NULL DEFAULT ''");
    if (addFiles) await db.executeSql("ALTER TABLE turns ADD COLUMN files TEXT NOT NULL DEFAULT '[]'");
    if (migrate) await db.executeSql("ALTER TABLE turns ADD COLUMN images TEXT NOT NULL DEFAULT '[]'");
    await db.executeSql('CREATE INDEX IF NOT EXISTS chat_order ON turns(chat, seq)');
    // Both persona and turn avatar columns reference immutable local thumbnails.
    await db.executeSql('CREATE TABLE IF NOT EXISTS avatars (id TEXT PRIMARY KEY NOT NULL, data TEXT NOT NULL)');
    await db.executeSql(`CREATE TABLE IF NOT EXISTS personas (
      id TEXT PRIMARY KEY NOT NULL, nickname TEXT NOT NULL, avatar TEXT NOT NULL,
      prompt TEXT NOT NULL, active INTEGER NOT NULL)`);
    await db.executeSql(`CREATE TABLE IF NOT EXISTS chats (
      id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, updatedAt INTEGER NOT NULL,
      count INTEGER NOT NULL, lastSeq INTEGER NOT NULL, manualTitle INTEGER NOT NULL DEFAULT 0)`);
    return db;
  }

  private async database(): Promise<relationalStore.RdbStore> {
    if (!this.opening) {
      this.opening = this.open();
    }
    try {
      return await this.opening;
    } catch (error) {
      this.opening = undefined;
      throw error as Error;
    }
  }

  private async write(action: (tx: relationalStore.Transaction) => Promise<void>): Promise<void> {
    const db = await this.database();
    const tx = await db.createTransaction();
    try {
      await action(tx);
      await tx.commit();
    } catch (error) {
      await tx.rollback();
      throw error as Error;
    }
  }

  async exportData(): Promise<ChatArchive> {
    const db = await this.database();
    const data: ChatArchive = {};
    for (const table of CHAT_TABLES) {
      const entries: relationalStore.ValuesBucket[] = [];
      // 工具重试记录可能超过结果集单行限制，沿用分块读取逻辑。
      const fields = table.strings.concat(table.numbers).map((key: string) =>
        key === 'retry' ? "CASE WHEN retry = '' THEN '' ELSE 'tools' END AS retry" : key);
      const rows = await db.querySql(`SELECT ${fields.join(',')} FROM ${table.name} ORDER BY rowid`);
      try {
        while (rows.goToNextRow()) {
          entries.push(rows.getRow());
        }
      } finally {
        rows.close();
      }
      if (table.name === 'turns') {
        for (const entry of entries) {
          if (entry.retry) entry.retry = await this.retryData(entry.chat as string, entry.seq as number);
        }
      }
      data[table.name] = entries;
    }
    return data;
  }

  async replaceData(data: ChatArchive): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      for (const table of CHAT_TABLES) {
        await tx.execute(`DELETE FROM ${table.name}`);
        for (const row of data[table.name]) {
          await tx.insert(table.name, row);
        }
      }
    });
  }

  async clearData(): Promise<void> {
    // 故障恢复时数据库可能已损坏，清空无需先打开或迁移。
    if (this.opening) {
      await (await this.opening).close();
      this.opening = undefined;
    }
    await relationalStore.deleteRdbStore(hostContext(), CHAT_DB);
  }

  async personas(): Promise<Persona[]> {
    const db = await this.database();
    const rows = await db.querySql(`SELECT p.id, p.nickname, COALESCE(a.data, ''), p.prompt, p.active, COALESCE(a.id, '')
      FROM personas p LEFT JOIN avatars a ON p.avatar = a.id ORDER BY p.rowid`);
    const result: Persona[] = [DEFAULT_PERSONA];
    try {
      while (rows.goToNextRow()) {
        const item: Persona = { id: rows.getString(0), nickname: rows.getString(1),
          avatar: rows.getString(2), prompt: rows.getString(3), avatarId: rows.getString(5) };
        if (rows.getLong(4)) result.unshift(item);
        else result.push(item);
      }
      return result;
    } finally {
      rows.close();
    }
  }

  private async pruneAvatars(tx: relationalStore.Transaction): Promise<void> {
    await tx.execute(`DELETE FROM avatars WHERE id NOT IN (SELECT avatar FROM personas)
      AND id NOT IN (SELECT avatar FROM turns)`);
  }

  async savePersona(item: Persona): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      if (item.avatarId) {
        await tx.execute('INSERT OR IGNORE INTO avatars (id, data) VALUES (?, ?)', [item.avatarId, item.avatar]);
      }
      await tx.execute(`INSERT INTO personas (id, nickname, avatar, prompt, active) VALUES (?, ?, ?, ?, 0)
        ON CONFLICT(id) DO UPDATE SET nickname = excluded.nickname, avatar = excluded.avatar, prompt = excluded.prompt`,
        [item.id, item.nickname, item.avatarId, item.prompt]);
      await this.pruneAvatars(tx);
    });
  }

  async activatePersona(id: string): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      await tx.execute('UPDATE personas SET active = 0 WHERE active = 1');
      if (id) {
        await tx.execute('UPDATE personas SET active = 1 WHERE id = ?', [id]);
      }
    });
  }

  async deletePersona(id: string): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      await tx.delete(new relationalStore.RdbPredicates('personas').equalTo('id', id));
      await this.pruneAvatars(tx);
    });
  }

  async append(id: string, turn: ChatTurn, persona: Persona, initialTitle: string = '',
    retry: string = ''): Promise<AppendedTurn> {
    const chat = id || util.generateRandomUUID();
    let seq = 0;
    await this.write(async (tx: relationalStore.Transaction) => {
      const created = Date.now();
      seq = await tx.insert('turns', {
        steps: JSON.stringify(turn.steps ?? []), chat: chat, question: turn.question, answer: turn.answer, reasoning: turn.reasoning ?? '', created: created,
        nickname: persona.nickname, avatar: persona.avatarId, images: JSON.stringify(turn.images ?? []),
        promptTokens: turn.promptTokens ?? 0, contextKey: turn.contextKey ?? 0,
        files: JSON.stringify(turn.files ?? []), retry: retry
      });
      if (!id) {
        await tx.execute(`INSERT INTO chats (id, title, updatedAt, count, lastSeq, manualTitle)
          VALUES (?, COALESCE(NULLIF(?, ''), substr(?, 1, 80)), ?, 1, ?, ?)`,
          [chat, initialTitle, turn.question || turn.files?.[0]?.name || '[图片]', created, seq, initialTitle ? 1 : 0]);
      } else {
        const changed = await tx.execute(`UPDATE chats SET updatedAt = ?, count = count + 1,
          lastSeq = ? WHERE id = ?`, [created, seq, chat]);
        if (changed !== 1) {
          throw new Error('对话已不存在');
        }
      }
    });
    hostContext().eventHub.emit(CHAT_CHANGED, '');
    return { id: chat, turn: { seq: seq, retry: retry && retry !== 'start' ? 'tools' : retry,
      promptTokens: turn.promptTokens, contextKey: turn.contextKey,
      question: turn.question, answer: turn.answer, reasoning: turn.reasoning, steps: turn.steps,
      nickname: persona.nickname, avatar: persona.avatarId, images: turn.images, files: turn.files } };
  }

  async setContextSummary(id: string, seq: number, summary: string): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      await tx.execute("UPDATE turns SET contextSummary = '' WHERE chat = ? AND contextSummary <> ''", [id]);
      if (summary) {
        const changed = await tx.execute('UPDATE turns SET contextSummary = ? WHERE chat = ? AND seq = ?',
          [summary, id, seq]);
        if (changed !== 1) throw new Error('该轮对话已不存在');
      }
    });
  }

  private async invalidateSummary(tx: relationalStore.Transaction, id: string, seq: number): Promise<void> {
    await tx.execute("UPDATE turns SET contextSummary = '' WHERE chat = ? AND seq >= ? AND contextSummary <> ''", [id, seq]);
  }

  async updateAnswer(id: string, turn: SavedTurn, retry: string = ''): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      const changed = await tx.execute(
        'UPDATE turns SET steps = ?, answer = ?, reasoning = ?, nickname = ?, avatar = ?, retry = ?, promptTokens = ?, contextKey = ? WHERE chat = ? AND seq = ?',
        [JSON.stringify(turn.steps ?? []), turn.answer, turn.reasoning ?? '', turn.nickname, turn.avatar, retry,
          turn.promptTokens ?? 0, turn.contextKey ?? 0, id, turn.seq]);
      if (changed !== 1) throw new Error('该轮对话已不存在');
      await this.invalidateSummary(tx, id, turn.seq);
      await this.pruneAvatars(tx);
    });
  }

  /**
   * 分页查询对话摘要：按标题、提问或回答筛选，按指定顺序排序。
   * 多取一条用来判断是否还有下一页，避免额外 COUNT 查询。
   */
  async list(query: ChatListQuery): Promise<ChatListPage> {
    const db = await this.database();
    const keyword = query.keyword.trim().toLowerCase();
    const limit = Math.max(1, Math.floor(query.limit));
    const offset = Math.max(0, Math.floor(query.offset));
    const order = chatListOrder(query.sort);
    let sql = '';
    let args: relationalStore.ValueType[] = [];
    if (keyword === '') {
      sql = `SELECT id, title, updatedAt, count FROM chats ${order} LIMIT ? OFFSET ?`;
      args = [limit + 1, offset];
    } else {
      sql = `SELECT c.id, c.title, c.updatedAt, c.count,
        COALESCE((SELECT CASE WHEN instr(lower(t.question), ?) > 0 THEN t.question ELSE t.answer END
          FROM turns t WHERE t.chat = c.id
            AND (instr(lower(t.question), ?) > 0 OR instr(lower(t.answer), ?) > 0)
          ORDER BY t.seq DESC LIMIT 1), '')
        FROM chats c
        WHERE instr(lower(c.title), ?) > 0
          OR EXISTS (SELECT 1 FROM turns t WHERE t.chat = c.id
            AND (instr(lower(t.question), ?) > 0 OR instr(lower(t.answer), ?) > 0))
        ${order} LIMIT ? OFFSET ?`;
      args = [keyword, keyword, keyword, keyword, keyword, keyword, limit + 1, offset];
    }
    const rows = await db.querySql(sql, args);
    const result: ChatSummary[] = [];
    try {
      while (rows.goToNextRow()) {
        const summary: ChatSummary = {
          id: rows.getString(0), title: rows.getString(1),
          updatedAt: rows.getLong(2), count: rows.getLong(3)
        };
        if (keyword !== '') {
          const snippet = chatSnippet(rows.getString(4), keyword);
          if (snippet !== '') summary.snippet = snippet;
        }
        result.push(summary);
      }
    } finally {
      rows.close();
    }
    const hasMore = result.length > limit;
    if (hasMore) result.splice(limit);
    return { chats: result, hasMore: hasMore };
  }

  async retryData(id: string, seq: number): Promise<string> {
    const db = await this.database();
    // Keep each result row below the RDB shared buffer limit.
    const rows = await db.querySql(`WITH RECURSIVE chunks(pos) AS (
      SELECT 1 UNION ALL SELECT pos + 200000 FROM chunks
      WHERE pos + 200000 <= (SELECT length(retry) FROM turns WHERE chat = ? AND seq = ?)
    ) SELECT substr(retry, pos, 200000) FROM turns, chunks WHERE chat = ? AND seq = ? ORDER BY pos`,
      [id, seq, id, seq]);
    try {
      const parts: string[] = [];
      while (rows.goToNextRow()) parts.push(rows.getString(0));
      if (!parts.length || !parts[0]) throw new Error('重试记录已失效，请重新生成');
      return parts.join('');
    } finally {
      rows.close();
    }
  }

  private async readTurns(db: relationalStore.RdbStore | relationalStore.Transaction, id: string): Promise<SavedTurn[]> {
    const rows = await db.querySql('SELECT seq, question, answer, nickname, avatar, reasoning, images, files, ' +
      "CASE WHEN retry = '' THEN '' WHEN retry = 'start' THEN 'start' ELSE 'tools' END, steps, contextSummary, promptTokens, contextKey " +
      'FROM turns WHERE chat = ? ORDER BY seq', [id]);
    const result: SavedTurn[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push({ promptTokens: rows.getLong(11), contextKey: rows.getLong(12),
          contextSummary: rows.getString(10), steps: JSON.parse(rows.getString(9)) as ChatStep[],
          seq: rows.getLong(0), retry: rows.getString(8), question: rows.getString(1), answer: rows.getString(2),
          nickname: rows.getString(3), avatar: rows.getString(4), reasoning: rows.getString(5),
          images: JSON.parse(rows.getString(6)) as ChatImage[], files: JSON.parse(rows.getString(7)) as ChatFile[] });
      }
      return result;
    } finally {
      rows.close();
    }
  }

  async load(id: string): Promise<LoadedChat> {
    const db = await this.database();
    const turns = await this.readTurns(db, id);
    const avatars: Record<string, string> = {};
    const rows = await db.querySql('SELECT id, data FROM avatars WHERE id IN (SELECT avatar FROM turns WHERE chat = ?)', [id]);
    try {
      while (rows.goToNextRow()) {
        avatars[rows.getString(0)] = rows.getString(1);
      }
      return { turns: turns, avatars: avatars };
    } finally {
      rows.close();
    }
  }

  async branch(id: string, seq: number): Promise<ChatBranch> {
    const branch: ChatBranch = { id: 'branch-' + util.generateRandomUUID(), turns: [] };
    await this.write(async (tx: relationalStore.Transaction) => {
      await tx.execute(`INSERT INTO turns (chat, question, answer, created, nickname, avatar, reasoning, images, files, steps, retry, contextSummary, promptTokens, contextKey)
        SELECT ?, question, answer, created, nickname, avatar, reasoning, images, files, steps, retry, contextSummary, promptTokens, contextKey FROM turns WHERE chat = ? AND seq <= ?
        AND EXISTS (SELECT 1 FROM turns WHERE chat = ? AND seq = ?) ORDER BY seq`,
        [branch.id, id, seq, id, seq]);
      branch.turns = await this.readTurns(tx, branch.id);
      const count = branch.turns.length;
      if (!count) throw new Error('该轮对话已不存在');
      await tx.execute(`INSERT INTO chats (id, title, updatedAt, count, lastSeq)
        VALUES (?, '分支 · ' || substr(?, 1, 80), ?, ?, ?)`,
        [branch.id, branch.turns[0].question || branch.turns[0].files?.[0]?.name || '[图片]', Date.now(), count, branch.turns[count - 1].seq]);
    });
    hostContext().eventHub.emit(CHAT_CHANGED, '');
    return branch;
  }

  async getTitle(id: string): Promise<string> {
    const db = await this.database();
    const rows = await db.querySql('SELECT title FROM chats WHERE id = ?', [id]);
    try {
      return rows.goToNextRow() ? rows.getString(0) : '';
    } finally {
      rows.close();
    }
  }

  async rename(id: string, title: string): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      const changed = await tx.execute('UPDATE chats SET title = ?, manualTitle = 1 WHERE id = ?', [title, id]);
      if (changed !== 1) throw new Error('对话已不存在');
    });
    hostContext().eventHub.emit(CHAT_CHANGED, '', id);
  }

  async updateTitle(id: string, firstSeq: number, title: string): Promise<void> {
    let changed = false;
    await this.write(async (tx: relationalStore.Transaction) => {
      // 标题返回时，用户可能已删除该对话或首轮消息。
      changed = await tx.execute(`UPDATE chats SET title = ? WHERE id = ? AND manualTitle = 0
        AND (SELECT MIN(seq) FROM turns WHERE chat = ?) = ?`, [title, id, id, firstSeq]) === 1;
    });
    if (changed) hostContext().eventHub.emit(CHAT_CHANGED, '', id);
  }

  // Branches share immutable files. Only unlink after the last reference is committed away.
  private async deleteTurns(tx: relationalStore.Transaction, id: string, seq?: number): Promise<RemovedAttachments> {
    const filter = new relationalStore.RdbPredicates('turns').equalTo('chat', id);
    if (seq !== undefined) filter.equalTo('seq', seq);
    const rows = await tx.query(filter, ['images', 'files']);
    const documents: ChatFile[] = [];
    const candidates: ChatImage[] = [];
    try {
      while (rows.goToNextRow()) {
        candidates.push(...JSON.parse(rows.getString(0)) as ChatImage[]);
        documents.push(...JSON.parse(rows.getString(1)) as ChatFile[]);
      }
    } finally {
      rows.close();
    }
    const removed = await tx.delete(filter);
    if (seq !== undefined && removed !== 1) throw new Error('该轮对话已不存在');
    const unused: ChatImage[] = [];
    for (const item of candidates) {
      const refs = await tx.querySql('SELECT 1 FROM turns WHERE instr(images, ?) > 0 LIMIT 1', [item.id]);
      try {
        if (!refs.goToNextRow()) unused.push(item);
      } finally {
        refs.close();
      }
    }
    const files: ChatFile[] = [];
    for (const file of documents) {
      if (!file.pdfId) continue;
      const refs = await tx.querySql('SELECT 1 FROM turns WHERE instr(files, ?) > 0 LIMIT 1', [file.pdfId]);
      try {
        if (!refs.goToNextRow()) files.push(file);
      } finally {
        refs.close();
      }
    }
    return { images: unused, files };
  }

  async removeTurn(id: string, seq: number): Promise<void> {
    let unused: RemovedAttachments = { images: [], files: [] };
    let empty = false;
    await this.write(async (tx: relationalStore.Transaction) => {
      unused = await this.deleteTurns(tx, id, seq);
      await this.invalidateSummary(tx, id, seq);
      await this.pruneAvatars(tx);
      const changed = await tx.execute(`UPDATE chats SET count = count - 1,
        lastSeq = (SELECT MAX(seq) FROM turns WHERE chat = ?),
        updatedAt = ?
        WHERE id = ? AND count > 1`, [id, Date.now(), id]);
      if (changed !== 1) {
        empty = true;
        await tx.delete(new relationalStore.RdbPredicates('chats').equalTo('id', id));
      }
    });
    discardImages(unused.images);
    discardFiles(unused.files);
    hostContext().eventHub.emit(CHAT_CHANGED, empty ? id : '');
  }

  async remove(id: string): Promise<void> {
    let unused: RemovedAttachments = { images: [], files: [] };
    await this.write(async (tx: relationalStore.Transaction) => {
      unused = await this.deleteTurns(tx, id);
      await this.pruneAvatars(tx);
      await tx.delete(new relationalStore.RdbPredicates('chats').equalTo('id', id));
    });
    discardImages(unused.images);
    discardFiles(unused.files);
    hostContext().eventHub.emit(CHAT_CHANGED, id);
  }
}

export const aiChatStore = new AIChatStore();
