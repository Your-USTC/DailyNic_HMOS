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

export interface ChatTurn {
  files?: ChatFile[];
  images?: ChatImage[];
  question: string;
  answer: string;
  reasoning?: string;
}

export interface SavedTurn extends ChatTurn {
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
}

export const CHAT_CHANGED = 'aiChatChanged';

class AIChatStore {
  private opening?: Promise<relationalStore.RdbStore>;

  private async open(): Promise<relationalStore.RdbStore> {
    const db = await relationalStore.getRdbStore(hostContext(), {
      name: 'ai_chat.db', securityLevel: relationalStore.SecurityLevel.S3
    });
    await db.executeSql(`CREATE TABLE IF NOT EXISTS turns (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, chat TEXT NOT NULL,
      question TEXT NOT NULL, answer TEXT NOT NULL, reasoning TEXT NOT NULL DEFAULT '', created INTEGER NOT NULL,
      nickname TEXT NOT NULL DEFAULT 'AI 助手', avatar TEXT NOT NULL DEFAULT '')`);
    const columns = await db.querySql('SELECT * FROM turns LIMIT 0');
    const migrate = !columns.columnNames.includes('images');
    const addFiles = !columns.columnNames.includes('files');
    columns.close();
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

  async append(id: string, turn: ChatTurn, persona: Persona, initialTitle: string = ''): Promise<AppendedTurn> {
    const chat = id || util.generateRandomUUID();
    let seq = 0;
    await this.write(async (tx: relationalStore.Transaction) => {
      const created = Date.now();
      seq = await tx.insert('turns', {
        chat: chat, question: turn.question, answer: turn.answer, reasoning: turn.reasoning ?? '', created: created,
        nickname: persona.nickname, avatar: persona.avatarId, images: JSON.stringify(turn.images ?? []),
        files: JSON.stringify(turn.files ?? [])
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
    return { id: chat, turn: { seq: seq, question: turn.question, answer: turn.answer, reasoning: turn.reasoning,
      nickname: persona.nickname, avatar: persona.avatarId, images: turn.images, files: turn.files } };
  }

  async updateAnswer(id: string, turn: SavedTurn): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      const changed = await tx.execute(
        'UPDATE turns SET answer = ?, reasoning = ?, nickname = ?, avatar = ? WHERE chat = ? AND seq = ?',
        [turn.answer, turn.reasoning ?? '', turn.nickname, turn.avatar, id, turn.seq]);
      if (changed !== 1) throw new Error('该轮对话已不存在');
      await this.pruneAvatars(tx);
    });
  }

  async list(): Promise<ChatSummary[]> {
    const db = await this.database();
    const rows = await db.querySql('SELECT id, title, updatedAt, count FROM chats ORDER BY lastSeq DESC');
    const result: ChatSummary[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push({ id: rows.getString(0), title: rows.getString(1),
          updatedAt: rows.getLong(2), count: rows.getLong(3) });
      }
      return result;
    } finally {
      rows.close();
    }
  }

  private async readTurns(db: relationalStore.RdbStore | relationalStore.Transaction, id: string): Promise<SavedTurn[]> {
    const rows = await db.querySql('SELECT seq, question, answer, nickname, avatar, reasoning, images, files ' +
      'FROM turns WHERE chat = ? ORDER BY seq', [id]);
    const result: SavedTurn[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push({ seq: rows.getLong(0), question: rows.getString(1), answer: rows.getString(2),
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
      await tx.execute(`INSERT INTO turns (chat, question, answer, created, nickname, avatar, reasoning, images, files)
        SELECT ?, question, answer, created, nickname, avatar, reasoning, images, files FROM turns WHERE chat = ? AND seq <= ?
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
