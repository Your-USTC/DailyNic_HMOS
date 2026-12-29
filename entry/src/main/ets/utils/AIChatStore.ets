import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { hostContext } from '../constants/BasicConstants';

export interface ChatTurn {
  question: string;
  answer: string;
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

  async append(id: string, turn: ChatTurn): Promise<string> {
    const chat = id || util.generateRandomUUID();
    await this.write(async (tx: relationalStore.Transaction) => {
      const created = Date.now();
      const seq = await tx.insert('turns', {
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
    return chat;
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

  async load(id: string): Promise<ChatTurn[]> {
    const db = await this.database();
    const rows = await db.querySql('SELECT question, answer FROM turns WHERE chat = ? ORDER BY seq', [id]);
    const result: ChatTurn[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push({ question: rows.getString(0), answer: rows.getString(1) });
      }
      return result;
    } finally {
      rows.close();
    }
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
