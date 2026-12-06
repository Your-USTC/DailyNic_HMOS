import { common } from '@kit.AbilityKit';
import { updateManager } from '@kit.AppGalleryKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { currentAppVersion } from '../constants/BasicConstants';
import * as NoticeStore from './NoticeStore';
import { WantAbility } from './WantAbility';

export const APP_UPDATE_NOTICE_KEY: string = 'appUpdate';

const APP_GALLERY_DETAIL_URL: string = 'https://appgallery.huawei.com/app/detail?id=com.nic.dailynic';

/** 有新版本时推一条一次性通知并 resolve(true)；已知有更新、无更新或任何失败一律 resolve(false) */
export function checkAppUpdate(context: common.UIAbilityContext): Promise<boolean> {
  // 本地已知道有新版本（条目还在，或用户已处理过）：不再调用应用市场
  if (NoticeStore.hasInstance(APP_UPDATE_NOTICE_KEY, currentAppVersion)) {
    return Promise.resolve(false);
  }
  return updateManager.checkAppUpdate(context)
    .then((result: updateManager.CheckUpdateResult): boolean => {
      if (result.updateAvailable !== updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
        return false;
      }
      // 应用场景拿不到远端版本号，指纹取本地版本：同一本地版本只提示一次，升级后指纹变化可再次提示
      NoticeStore.push({
        key: APP_UPDATE_NOTICE_KEY,
        fingerprint: currentAppVersion,
        target: 'About',
        title: '发现新版本',
        detail: '应用市场已发布新版本，点击前往更新',
        meta: `当前版本：${currentAppVersion}`,
        at: Date.now()
      });
      return true;
    })
    .catch((error: BusinessError): boolean => {
      console.error(`AppUpdate check ERROR: [${error.code}] ${error.message}`);
      return false;
    });
}

/** 点击通知：优先官方更新弹窗，失败降级为应用市场详情页 */
export function showAppUpdateDialog(context: common.UIAbilityContext): void {
  updateManager.showUpdateDialog(context)
    .then((code: updateManager.ShowUpdateResultCode): void => {
      if (code !== updateManager.ShowUpdateResultCode.SHOW_DIALOG_SUCCESS) {
        WantAbility.StartBrowser(context, APP_GALLERY_DETAIL_URL);
      }
    })
    .catch((error: BusinessError): void => {
      console.error(`AppUpdate dialog ERROR: [${error.code}] ${error.message}`);
      WantAbility.StartBrowser(context, APP_GALLERY_DETAIL_URL);
    });
}
