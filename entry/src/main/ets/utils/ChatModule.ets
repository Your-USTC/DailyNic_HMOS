import { fileIo } from '@kit.CoreFileKit';
import { hostContext } from '../constants/BasicConstants';
import { aiChatStore, CHAT_TABLES, ChatArchive, ChatFile, ChatStep } from './AIChatStore';
import type { ChatImage } from './ChatImages';
import type { DataModuleHandler } from './DataModules';

const ATTACHMENT = /^chat-[a-f0-9-]{36}\.(jpg|pdf)$/i;

function localAttachments(): string[] {
  return fileIo.listFileSync(hostContext().filesDir).filter((name: string) => ATTACHMENT.test(name));
}

// 分支对话可能引用同一附件。只根据记录中的标识构造文件名。
function attachments(data: ChatArchive): Set<string> {
  const names = new Set<string>();
  for (const turn of data.turns) {
    const images = JSON.parse(turn.images as string) as ChatImage[];
    const files = JSON.parse(turn.files as string) as ChatFile[];
    const steps = JSON.parse(turn.steps as string) as ChatStep[];
    if (!Array.isArray(images) || !Array.isArray(files) || !Array.isArray(steps)) {
      throw new Error('AI 对话记录格式错误');
    }
    for (const image of images) {
      if (typeof image.id !== 'string' || typeof image.thumbnail !== 'string') throw new Error('图片格式错误');
      names.add(`chat-${image.id}.jpg`);
    }
    for (const file of files) {
      if (typeof file.name !== 'string' || typeof file.text !== 'string') throw new Error('文件格式错误');
      if (file.pdfId !== undefined) {
        if (typeof file.pdfId !== 'string') throw new Error('PDF 标识错误');
        names.add(`chat-${file.pdfId}.pdf`);
      }
    }
    for (const step of steps) {
      if (typeof step.kind !== 'string' || typeof step.text !== 'string' ||
        (step.args !== undefined && typeof step.args !== 'string') ||
        (step.result !== undefined && typeof step.result !== 'string')) throw new Error('工具记录格式错误');
    }
  }
  for (const name of names) {
    if (!ATTACHMENT.test(name)) throw new Error('AI 对话附件标识错误');
  }
  return names;
}

export class ChatModule implements DataModuleHandler {
  key: string = 'chat';
  label: ResourceStr = $r('app.string.data_module_chat');

  async collect(stagingDir: string): Promise<object> {
    const data = await aiChatStore.exportData();
    const dir = `${stagingDir}/chat`;
    fileIo.mkdirSync(dir);
    for (const name of attachments(data)) {
      await fileIo.copyFile(`${hostContext().filesDir}/${name}`, `${dir}/${name}`);
    }
    return data;
  }

  validate(raw: object, archiveRoot: string): string {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return 'AI 对话数据必须是对象';
    const data = raw as ChatArchive;
    const chats = new Set<string>();
    for (const table of CHAT_TABLES) {
      const rows = data[table.name];
      if (!Array.isArray(rows)) return `AI 对话缺少 ${table.name} 数据`;
      const ids = new Set<string>();
      for (const row of rows) {
        if (!row || typeof row !== 'object' || Array.isArray(row) ||
          Object.keys(row).length !== table.strings.length + table.numbers.length ||
          !table.strings.every((key: string) => typeof row[key] === 'string') ||
          !table.numbers.every((key: string) => Number.isSafeInteger(row[key] as number))) {
          return `AI 对话 ${table.name} 字段无效`;
        }
        const id = table.name === 'turns' ? String(row.seq) : row.id as string;
        if (!id || ids.has(id)) return `AI 对话 ${table.name} 标识无效或重复`;
        ids.add(id);
        if (table.name === 'chats') chats.add(id);
        if (table.name === 'turns' && (!chats.has(row.chat as string) || (row.seq as number) <= 0)) {
          return 'AI 对话消息关联无效';
        }
      }
    }
    try {
      for (const name of attachments(data)) {
        if (!fileIo.statSync(`${archiveRoot}/chat/${name}`).isFile()) return 'AI 对话附件无效';
      }
    } catch {
      return 'AI 对话记录格式错误或附件缺失';
    }
    return '';
  }

  async apply(raw: object, archiveRoot: string): Promise<void> {
    const data = raw as ChatArchive;
    const names = attachments(data);
    const dir = hostContext().filesDir;
    const old = localAttachments();
    const backup = fileIo.mkdtempSync(`${hostContext().cacheDir}/chat_XXXXXX`);
    const copied: string[] = [];
    try {
      // 保留同名旧附件，直到数据库事务提交。
      for (const name of names) {
        const target = `${dir}/${name}`;
        if (fileIo.accessSync(target)) fileIo.renameSync(target, `${backup}/${name}`);
        copied.push(name);
        await fileIo.copyFile(`${archiveRoot}/chat/${name}`, target);
      }
      await aiChatStore.replaceData(data);
    } catch (error) {
      for (const name of copied) {
        const target = `${dir}/${name}`;
        if (fileIo.accessSync(target)) fileIo.unlinkSync(target);
        if (fileIo.accessSync(`${backup}/${name}`)) fileIo.renameSync(`${backup}/${name}`, target);
      }
      fileIo.rmdirSync(backup);
      throw error as Error;
    }
    fileIo.rmdirSync(backup);
    for (const name of old) {
      if (!names.has(name)) fileIo.unlinkSync(`${dir}/${name}`);
    }
  }

  async clear(): Promise<void> {
    await aiChatStore.clearData();
    for (const name of localAttachments()) {
      fileIo.unlinkSync(`${hostContext().filesDir}/${name}`);
    }
  }
}
