import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { hostContext } from '../constants/BasicConstants';

export interface ChatTurn {
  question: string;
  answer: string;
}

export interface SavedTurn extends ChatTurn {
  seq: number;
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
      question TEXT NOT NULL, answer TEXT NOT NULL, created INTEGER NOT NULL)`);
    await db.executeSql('CREATE INDEX IF NOT EXISTS chat_order ON turns(chat, seq)');
    await db.executeSql(`CREATE TABLE IF NOT EXISTS chats (
      id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, updatedAt INTEGER NOT NULL,
      count INTEGER NOT NULL, lastSeq INTEGER NOT NULL)`);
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

  async append(id: string, turn: ChatTurn): Promise<AppendedTurn> {
    const chat = id || util.generateRandomUUID();
    let seq = 0;
    await this.write(async (tx: relationalStore.Transaction) => {
      const created = Date.now();
      seq = await tx.insert('turns', {
        chat: chat, question: turn.question, answer: turn.answer, created: created
      });
      if (!id) {
        await tx.execute(`INSERT INTO chats (id, title, updatedAt, count, lastSeq)
          VALUES (?, substr(?, 1, 80), ?, 1, ?)`, [chat, turn.question, created, seq]);
      } else {
        const changed = await tx.execute(`UPDATE chats SET updatedAt = ?, count = count + 1,
          lastSeq = ? WHERE id = ?`, [created, seq, chat]);
        if (changed !== 1) {
          throw new Error('对话已不存在');
        }
      }
    });
    hostContext().eventHub.emit(CHAT_CHANGED, '');
    return { id: chat, turn: { seq: seq, question: turn.question, answer: turn.answer } };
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
    const rows = await db.querySql('SELECT seq, question, answer FROM turns WHERE chat = ? ORDER BY seq', [id]);
    const result: SavedTurn[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push({ seq: rows.getLong(0), question: rows.getString(1), answer: rows.getString(2) });
      }
      return result;
    } finally {
      rows.close();
    }
  }

  async load(id: string): Promise<SavedTurn[]> {
    return this.readTurns(await this.database(), id);
  }

  async branch(id: string, seq: number): Promise<ChatBranch> {
    const branch: ChatBranch = { id: 'branch-' + util.generateRandomUUID(), turns: [] };
    await this.write(async (tx: relationalStore.Transaction) => {
      await tx.execute(`INSERT INTO turns (chat, question, answer, created)
        SELECT ?, question, answer, created FROM turns WHERE chat = ? AND seq <= ?
        AND EXISTS (SELECT 1 FROM turns WHERE chat = ? AND seq = ?) ORDER BY seq`,
        [branch.id, id, seq, id, seq]);
      branch.turns = await this.readTurns(tx, branch.id);
      const count = branch.turns.length;
      if (!count) throw new Error('该轮对话已不存在');
      await tx.execute(`INSERT INTO chats (id, title, updatedAt, count, lastSeq)
        VALUES (?, '分支 · ' || substr(?, 1, 80), ?, ?, ?)`,
        [branch.id, branch.turns[0].question, Date.now(), count, branch.turns[count - 1].seq]);
    });
    hostContext().eventHub.emit(CHAT_CHANGED, '');
    return branch;
  }

  async removeTurn(id: string, seq: number): Promise<void> {
    let empty = false;
    await this.write(async (tx: relationalStore.Transaction) => {
      const removed = await tx.delete(new relationalStore.RdbPredicates('turns')
        .equalTo('chat', id).equalTo('seq', seq));
      if (removed !== 1) throw new Error('该轮对话已不存在');
      const changed = await tx.execute(`UPDATE chats SET count = count - 1,
        lastSeq = (SELECT MAX(seq) FROM turns WHERE chat = ?),
        updatedAt = ?,
        title = CASE WHEN id LIKE 'branch-%' THEN '分支 · ' ELSE '' END ||
          (SELECT substr(question, 1, 80) FROM turns WHERE chat = ? ORDER BY seq LIMIT 1)
        WHERE id = ? AND count > 1`, [id, Date.now(), id, id]);
      if (changed !== 1) {
        empty = true;
        await tx.delete(new relationalStore.RdbPredicates('chats').equalTo('id', id));
      }
    });
    hostContext().eventHub.emit(CHAT_CHANGED, empty ? id : '');
  }

  async remove(id: string): Promise<void> {
    await this.write(async (tx: relationalStore.Transaction) => {
      await tx.delete(new relationalStore.RdbPredicates('turns').equalTo('chat', id));
      await tx.delete(new relationalStore.RdbPredicates('chats').equalTo('id', id));
    });
    hostContext().eventHub.emit(CHAT_CHANGED, id);
  }
}

export const aiChatStore = new AIChatStore();
