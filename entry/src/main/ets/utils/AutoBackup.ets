import { fileIo } from '@kit.CoreFileKit';

/**
 * 自动更新写盘前把数据文件复制为 <filePath>.autobak（只保留一份）。
 * 文件尚不存在或复制失败时静默跳过：备份是尽力而为的保险，不应阻断写入。
 * @param filePath 数据文件绝对路径
 * @param label 日志前缀，用于区分来源模块
 */
export function createAutoBackup(filePath: string, label: string): void {
  try {
    if (filePath === '' || !fileIo.accessSync(filePath)) {
      return;
    }
    const backupPath = `${filePath}.autobak`;
    if (fileIo.accessSync(backupPath)) {
      fileIo.unlinkSync(backupPath);
    }
    fileIo.copyFileSync(filePath, backupPath);
  } catch (e) {
    console.error(`${label}: failed to create auto backup:`, JSON.stringify(e));
  }
}

/**
 * 删除数据文件对应的 .autobak。
 * 清空数据时必须一并删除，否则将来从备份恢复时会把已清空的旧数据带回来。
 * @param filePath 数据文件绝对路径
 * @param label 日志前缀，用于区分来源模块
 */
export function removeAutoBackup(filePath: string, label: string): void {
  try {
    if (filePath === '') {
      return;
    }
    const backupPath = `${filePath}.autobak`;
    if (fileIo.accessSync(backupPath)) {
      fileIo.unlinkSync(backupPath);
    }
  } catch (e) {
    console.error(`${label}: failed to remove auto backup:`, JSON.stringify(e));
  }
}
