import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import UnifiedPreferences, { CAS_TGC_SAVED_AT_KEY } from '../UnifyPreference';

/** ASSET 中的 TGC 别名，见设计文档 §5.2 */
export const TGC_ALIAS = 'ustc_cas_tgc';

const ASSET_NOT_FOUND = 24000002;

function toBytes(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

function fromBytes(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}

/**
 * CAS 的 SOURCEID_TGC 等价于登录态，由 ASSET 以系统密钥密文存储。
 * 未设置 IS_PERSISTENT，卸载应用即随资产库删除；不写日志、不进状态文件。
 */
class TgcStore {
  /** 写入 TGC（同别名覆盖）；返回是否落库成功，失败不抛给调用方 */
  save(tgc: string): boolean {
    if (tgc === '') {
      return false;
    }
    const attrs: asset.AssetMap = new Map();
    attrs.set(asset.Tag.SECRET, toBytes(tgc));
    attrs.set(asset.Tag.ALIAS, toBytes(TGC_ALIAS));
    attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    try {
      asset.addSync(attrs);
      UnifiedPreferences.putSync(CAS_TGC_SAVED_AT_KEY, Date.now());
      return true;
    } catch (error) {
      const err = error as BusinessError;
      console.warn(`TGC save failed: ${err.code}`);
      return false;
    }
  }

  /** 读取 TGC；不存在、读取失败或数据损坏一律返回空串，由调用方回退密码登录 */
  load(): string {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, toBytes(TGC_ALIAS));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results = asset.querySync(query);
      if (results.length === 0) {
        return '';
      }
      const secret = results[0].get(asset.Tag.SECRET);
      return secret instanceof Uint8Array ? fromBytes(secret) : '';
    } catch (error) {
      const err = error as BusinessError;
      if (err.code !== ASSET_NOT_FOUND) {
        console.warn(`TGC load failed: ${err.code}`);
      }
      return '';
    }
  }

  /** 清除登录态时调用；不存在视为成功 */
  delete(): void {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, toBytes(TGC_ALIAS));
    try {
      asset.removeSync(query);
    } catch (error) {
      const err = error as BusinessError;
      if (err.code !== ASSET_NOT_FOUND) {
        console.warn(`TGC delete failed: ${err.code}`);
      }
    }
    UnifiedPreferences.deleteSync(CAS_TGC_SAVED_AT_KEY);
  }

  /** 最近一次保存时间（毫秒），0 表示没有记录；仅用于展示 */
  savedAt(): number {
    return UnifiedPreferences.getNumberSync(CAS_TGC_SAVED_AT_KEY, 0);
  }
}

export default new TgcStore();
