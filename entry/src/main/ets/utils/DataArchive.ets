import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { currentAppVersion, currentDataVersion } from '../constants/BasicConstants';
import { DATA_MODULES, DataModuleHandler } from './DataModules';

/**
 * 数据备份归档：一次导出是一个 zip，内含 manifest.json、各模块数据文件与待办附图。
 * 导入时先整体校验，再按模块覆盖写入，任何一步失败都不会留下半份数据。
 */

export const ARCHIVE_FORMAT: string = 'YourUSTC-DataArchive';
export const ARCHIVE_FORMAT_VERSION: number = 1;

const MANIFEST_FILE: string = 'manifest.json';
const ZIP_SUFFIX_CHOICE: string = '数据备份|.zip';

const ZIP_OPTIONS: zlib.Options = {
  level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
  memLevel: zlib.MemLevel.MEM_LEVEL_DEFAULT,
  strategy: zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY
};

export interface ArchiveManifest {
  format: string,
  formatVersion: number,
  appVersion: string,
  dataVersion: string,
  exportTime: number,
  /** 本次归档包含的模块 key */
  modules: string[]
}

export enum ArchiveStatus {
  Success,
  Cancelled,
  Failed
}

export interface ArchiveOutcome {
  status: ArchiveStatus,
  /** 失败原因；成功或取消时为空串 */
  detail: string,
  /** 本次实际写入的模块 key */
  modules: string[]
}

function backupFileName(): string {
  const now = new Date();
  const pad = (value: number): string => (value < 10 ? '0' + value : '' + value);
  return `DailyNic_Backup_${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}` +
    `_${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}.zip`;
}

function writeText(path: string, text: string): void {
  const file = fileIo.openSync(path, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
  try {
    fileIo.writeSync(file.fd, text);
  } finally {
    fileIo.closeSync(file);
  }
}

function removeDirQuietly(path: string): void {
  try {
    if (fileIo.accessSync(path)) {
      fileIo.rmdirSync(path);
    }
  } catch (e) {
    console.error('DataArchive: failed to remove dir:', JSON.stringify(e));
  }
}

function removeFileQuietly(path: string): void {
  try {
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
  } catch (e) {
    console.error('DataArchive: failed to remove file:', JSON.stringify(e));
  }
}

async function pickSaveUri(context: common.UIAbilityContext, fileName: string): Promise<string> {
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [fileName];
  options.defaultFilePathUri = 'file://docs/storage/Users/currentUser/';
  options.fileSuffixChoices = [ZIP_SUFFIX_CHOICE];
  const viewPicker = new picker.DocumentViewPicker(context);
  const result: string[] = await viewPicker.save(options);
  return result.length > 0 ? result[0] : '';
}

async function pickOpenUri(context: common.UIAbilityContext): Promise<string> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  options.fileSuffixFilters = [ZIP_SUFFIX_CHOICE];
  const viewPicker = new picker.DocumentViewPicker(context);
  const result: string[] = await viewPicker.select(options);
  return result.length > 0 ? result[0] : '';
}

/** 压缩目录时条目可能带上一层目录名，因此逐层查找 manifest 所在目录 */
function resolveArchiveRoot(extractDir: string): string {
  if (fileIo.accessSync(`${extractDir}/${MANIFEST_FILE}`)) {
    return extractDir;
  }
  const entries: string[] = fileIo.listFileSync(extractDir);
  for (let i = 0; i < entries.length; i++) {
    const candidate = `${extractDir}/${entries[i]}`;
    if (fileIo.accessSync(`${candidate}/${MANIFEST_FILE}`)) {
      return candidate;
    }
  }
  return '';
}

function readManifest(root: string): ArchiveManifest | null {
  let parsed: ArchiveManifest | null = null;
  try {
    parsed = JSON.parse(fileIo.readTextSync(`${root}/${MANIFEST_FILE}`)) as ArchiveManifest;
  } catch (e) {
    console.error('DataArchive: manifest is not valid JSON:', JSON.stringify(e));
    return null;
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
    return null;
  }
  if (parsed.format !== ARCHIVE_FORMAT || !Array.isArray(parsed.modules)) {
    return null;
  }
  if (typeof parsed.formatVersion !== 'number' || parsed.formatVersion < 1 ||
    parsed.formatVersion > ARCHIVE_FORMAT_VERSION) {
    return null;
  }
  return parsed;
}

function failed(detail: string): ArchiveOutcome {
  return { status: ArchiveStatus.Failed, detail: detail, modules: [] };
}

/**
 * 把指定模块导出为 zip 并交给用户选择保存位置。
 * @param modules 要导出的模块
 */
export async function exportArchive(context: common.UIAbilityContext,
  modules: DataModuleHandler[]): Promise<ArchiveOutcome> {
  let stagingDir = '';
  let zipPath = '';
  try {
    stagingDir = fileIo.mkdtempSync(`${context.cacheDir}/export_XXXXXX`);
    const fileName = backupFileName();
    zipPath = `${context.cacheDir}/${fileName}`;
    const moduleKeys: string[] = [];
    for (let i = 0; i < modules.length; i++) {
      const module = modules[i];
      writeText(`${stagingDir}/${module.key}.json`, JSON.stringify(await module.collect(stagingDir)));
      moduleKeys.push(module.key);
    }
    const manifest: ArchiveManifest = {
      format: ARCHIVE_FORMAT,
      formatVersion: ARCHIVE_FORMAT_VERSION,
      appVersion: currentAppVersion,
      dataVersion: currentDataVersion,
      exportTime: Date.now(),
      modules: moduleKeys
    };
    writeText(`${stagingDir}/${MANIFEST_FILE}`, JSON.stringify(manifest));
    await zlib.compressFile(stagingDir, zipPath, ZIP_OPTIONS);

    const targetUri = await pickSaveUri(context, fileName);
    if (targetUri === '') {
      return { status: ArchiveStatus.Cancelled, detail: '', modules: [] };
    }
    const target = fileIo.openSync(targetUri, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      fileIo.copyFileSync(zipPath, target.fd);
    } finally {
      fileIo.closeSync(target);
    }
    return { status: ArchiveStatus.Success, detail: '', modules: moduleKeys };
  } catch (e) {
    const error = e as BusinessError;
    console.error('DataArchive: export failed:', JSON.stringify(e));
    return failed(error.message ?? '');
  } finally {
    if (stagingDir !== '') {
      removeDirQuietly(stagingDir);
    }
    if (zipPath !== '') {
      removeFileQuietly(zipPath);
    }
  }
}

/**
 * 让用户选择一个备份归档，校验通过后覆盖写入本地数据。
 * @param only 只导入这些模块；不传则导入归档中包含的全部模块
 */
export async function importArchive(context: common.UIAbilityContext,
  only?: DataModuleHandler[]): Promise<ArchiveOutcome> {
  let workDir = '';
  try {
    const sourceUri = await pickOpenUri(context);
    if (sourceUri === '') {
      return { status: ArchiveStatus.Cancelled, detail: '', modules: [] };
    }
    workDir = fileIo.mkdtempSync(`${context.cacheDir}/import_XXXXXX`);
    const zipPath = `${workDir}/archive.zip`;
    const extractDir = `${workDir}/extracted`;
    const source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
    try {
      fileIo.copyFileSync(source.fd, zipPath);
    } finally {
      fileIo.closeSync(source);
    }
    fileIo.mkdirSync(extractDir, true);
    await zlib.decompressFile(zipPath, extractDir);

    const root = resolveArchiveRoot(extractDir);
    if (root === '') {
      return failed('文件中没有备份清单 manifest.json');
    }
    const manifest = readManifest(root);
    if (manifest === null) {
      return failed('不是本应用的备份文件，或版本不受支持');
    }

    const selected: DataModuleHandler[] = [];
    const payloads: object[] = [];
    for (let i = 0; i < DATA_MODULES.length; i++) {
      const module = DATA_MODULES[i];
      if (!manifest.modules.includes(module.key)) {
        continue;
      }
      if (only !== undefined && !only.includes(module)) {
        continue;
      }
      const dataPath = `${root}/${module.key}.json`;
      if (!fileIo.accessSync(dataPath)) {
        return failed(`备份缺少 ${module.key}.json`);
      }
      let parsed: object;
      try {
        parsed = JSON.parse(fileIo.readTextSync(dataPath)) as object;
      } catch (e) {
        return failed(`${module.key}.json 不是合法的 JSON`);
      }
      const problem = module.validate(parsed, root);
      if (problem !== '') {
        return failed(problem);
      }
      selected.push(module);
      payloads.push(parsed);
    }
    if (selected.length === 0) {
      return failed('备份中没有所选的数据');
    }
    for (let i = 0; i < selected.length; i++) {
      await selected[i].apply(payloads[i], root);
    }
    return {
      status: ArchiveStatus.Success,
      detail: '',
      modules: selected.map((module: DataModuleHandler): string => module.key)
    };
  } catch (e) {
    const error = e as BusinessError;
    console.error('DataArchive: import failed:', JSON.stringify(e));
    return failed(error.message ?? '');
  } finally {
    if (workDir !== '') {
      removeDirQuietly(workDir);
    }
  }
}
