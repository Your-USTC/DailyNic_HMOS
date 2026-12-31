import { util } from '@kit.ArkTS';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { hostContext } from '../constants/BasicConstants';
import type { ChatFile } from './AIChatStore';

export const FILE_LIMIT = 4;
const TEXT_LIMIT = 32000;

export function pdfPath(id: string): string {
  if (!/^[a-f0-9-]{36}$/i.test(id)) throw new Error('文件标识无效');
  return hostContext().filesDir + '/chat-' + id + '.pdf';
}

export function discardFiles(items: ChatFile[]): void {
  for (const item of items) {
    if (item.pdfId) fileIo.unlink(pdfPath(item.pdfId)).catch(() => {});
  }
}

async function prepareFile(uri: string, name: string, pdf: boolean): Promise<ChatFile> {
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const size = (await fileIo.stat(file.fd)).size;
    if (size <= 0) throw new Error('文件内容为空');
    if (pdf) {
      if (size > 10 * 1024 * 1024) throw new Error('单个 PDF 不能超过 10 MB');
      const pdfId = util.generateRandomUUID();
      const path = pdfPath(pdfId);
      try {
        await fileIo.copyFile(file.fd, path);
        return { name, pdfId, text: '' };
      } catch (error) {
        await fileIo.unlink(path).catch(() => {});
        throw error as Error;
      }
    }
    if (size > TEXT_LIMIT * 4) throw new Error('文本文件过大，请分段上传');
    const buffer = new ArrayBuffer(size);
    const bytes = await fileIo.read(file.fd, buffer);
    if (bytes !== size) throw new Error('文件读取不完整，请重新选择');
    const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(buffer));
    if (text.includes('\u0000')) throw new Error('请选择 UTF-8 文本文件');
    if (!text.trim()) throw new Error('文件内容为空');
    return { name, text };
  } finally {
    await fileIo.close(file);
  }
}

export async function pickFiles(current: ChatFile[]): Promise<ChatFile[]> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = FILE_LIMIT - current.length;
  const uris = await new picker.DocumentViewPicker(hostContext()).select(options);
  return importFiles(uris, current);
}

export async function importFiles(uris: string[], current: ChatFile[]): Promise<ChatFile[]> {
  if (uris.length + current.length > FILE_LIMIT) throw new Error(`每条消息最多添加 ${FILE_LIMIT} 个文件`);
  const items: ChatFile[] = [];
  let length = current.reduce((sum: number, item: ChatFile) => sum + item.text.length, 0);
  try {
    for (const uri of uris) {
      const name = new fileUri.FileUri(uri).name;
      const pdf = /\.pdf$/i.test(name);
      if (!pdf && !/\.(txt|md|markdown|csv|tsv|json|jsonl|xml|html|css|js|ts|ets|py|java|c|cpp|h|go|rs|sql|yaml|yml|log|tex)$/i.test(name)) {
        throw new Error('支持 PDF、TXT、Markdown、CSV 和常见代码文件');
      }
      const item = await prepareFile(uri, name, pdf);
      items.push(item);
      length += item.text.length;
      if (length > TEXT_LIMIT) throw new Error('每条消息的文本附件合计不能超过 32000 字符');
    }
    return items;
  } catch (error) {
    discardFiles(items);
    throw error as Error;
  }
}
