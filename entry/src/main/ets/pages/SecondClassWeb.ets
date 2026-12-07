import { webview } from '@kit.ArkWeb';
import { BusinessError } from '@kit.BasicServicesKit';
import accountInfoProvider from '../utils/Encryption';
import { fillInformationJS } from '../utils/tools';
import UnifiedPreferences, { PASSWORD_KEY, UID_KEY } from '../utils/UnifyPreference';
import { DESKTOP_UA, MOBILE_UA, TABLET_UA } from '../constants/UserAgent';
import { deviceType, hostContext } from '../constants/BasicConstants';
import BackgroundImage from '../utils/BgImageManager';
import TgcStore from '../utils/sync/TgcStore';
import { syncTgcToWebView } from '../utils/sync/CookieBridge';
import { CAS_ORIGIN, TGC_COOKIE_NAME } from '../utils/sync/CasSession';
import { SimpleLink } from '../constants/Links';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';

const YOUNG_LOGIN_URL = 'https://id.ustc.edu.cn/cas/login?service=https:%2F%2Fyoung.ustc.edu.cn%2Flogin%2Fustc-h5-product%2Fpages%2Flogtransit%2Flogtransit';
/** 登录结束后落的站点根路径：index 是随后由前端路由改写的，getUrl 只能看到文档地址 */
const YOUNG_LANDING = 'https://young.ustc.edu.cn/login/ustc-h5-product';
/** 轮询间隔：站点 SPA 路由切换无事件，实测 400ms 能稳定捕捉到根路径文档落地 */
const POLL_INTERVAL_MS = 400;
/** 距上一次 URL 变化/文档加载超过该时长仍未落地则停止轮询 */
const POLL_IDLE_LIMIT_MS = 180000;

/** 本次进程内站点登录是否已建立；登录态在 Web 存储里跨组件共享，应用重启后丢失 */
let sessionReady: boolean = false;

@Builder
export function SecondClassWebBuilder(name: string, param?: SimpleLink) {
  if (param) {
    SecondClassWeb({ title: param.title as string, targetUrl: param.url as string });
  }
}

function bareUrl(url: string): string {
  let bare: string = url;
  const q: number = bare.indexOf('?');
  if (q !== -1) {
    bare = bare.substring(0, q);
  }
  const h: number = bare.indexOf('#');
  if (h !== -1) {
    bare = bare.substring(0, h);
  }
  if (bare.endsWith('/')) {
    bare = bare.substring(0, bare.length - 1);
  }
  return bare;
}

function cookieValue(cookieText: string, name: string): string {
  const pairs: string[] = cookieText.split(';');
  for (let i = 0; i < pairs.length; i++) {
    const pair: string = pairs[i].trim();
    const eq: number = pair.indexOf('=');
    if (eq > 0 && pair.substring(0, eq).trim() === name) {
      return pair.substring(eq + 1).trim();
    }
  }
  return '';
}

/**
 * 青春科大活动详情：登录前站点会把深链改写成首页，所以先完成站点登录，再打开深链。
 * 登录走 CAS 页（注入已存 TGC、有账号密码时自动填写），落地根路径后跳到深链；
 * 同一进程内后续打开直接进深链；登录过期被踢回 CAS 时重登一次再跳。
 */
@Entry
@Component
struct SecondClassWeb {
  controller: webview.WebviewController = new webview.WebviewController();
  title: string = '';
  targetUrl: string = '';
  menuItems: Array<NavigationMenuItem> = [
    {
      value: '分享',
      icon: $r('app.media.share'),
      action: () => this.share()
    }
  ];
  private startUrl: string = '';
  @State loadingProgress: number = 0;
  private disposed: boolean = false;
  private jumped: boolean = false;
  private arrived: boolean = false;
  private triedLogin: boolean = false;
  private timer: number = -1;
  private lastUrl: string = '';
  private lastActivity: number = 0;

  aboutToAppear(): void {
    this.startUrl = sessionReady ? this.targetUrl : YOUNG_LOGIN_URL;
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.stopWatch();
  }

  private isAuthBounce(url: string): boolean {
    return url.startsWith('https://passport.ustc.edu.cn') || url.startsWith('https://id.ustc.edu.cn');
  }

  private currentUrl(): string {
    try {
      return this.controller.getUrl();
    } catch (error) {
      return '';
    }
  }

  /** 已登录但站点把请求踢回登录页：标记失效，重走一次登录流程 */
  private reloadLogin(): void {
    sessionReady = false;
    this.jumped = false;
    this.arrived = false;
    this.triedLogin = false;
    console.info('[scweb] session expired, relogin');
    try {
      this.controller.loadUrl(YOUNG_LOGIN_URL);
    } catch (error) {
      console.error(`[scweb] loadUrl failed: ${(error as BusinessError).message}`);
    }
  }

  private jumpIfLanding(): void {
    if (this.disposed) {
      return;
    }
    const current = this.currentUrl();
    if (current !== this.lastUrl) {
      this.lastUrl = current;
      this.lastActivity = Date.now();
      console.info(`[scweb] url ${current}`);
    }
    if (sessionReady && this.isAuthBounce(current)) {
      this.reloadLogin();
      return;
    }
    if (this.targetUrl !== '' && bareUrl(current) === bareUrl(this.targetUrl)) {
      this.arrived = true;
      this.stopWatch();
      return;
    }
    if (bareUrl(current) !== YOUNG_LANDING) {
      return;
    }
    sessionReady = true;
    this.persistLogin();
    if (this.jumped || this.targetUrl === '') {
      return;
    }
    this.jumped = true;
    console.info('[scweb] landing at root, open target');
    try {
      this.controller.loadUrl(this.targetUrl);
    } catch (error) {
      console.error(`[scweb] loadUrl failed: ${(error as BusinessError).message}`);
    }
  }

  private startWatch(): void {
    if (this.timer !== -1) {
      return;
    }
    this.lastActivity = Date.now();
    this.timer = setInterval(() => {
      if (Date.now() - this.lastActivity > POLL_IDLE_LIMIT_MS) {
        console.info(`[scweb] watch idle timeout at ${this.currentUrl()}`);
        this.stopWatch();
        return;
      }
      this.jumpIfLanding();
    }, POLL_INTERVAL_MS);
  }

  private stopWatch(): void {
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  /** 分享当前页面；登录中地址可能是临时的，优先分享卡片对应的活动深链 */
  private share(): void {
    const webTitle = this.controller.getTitle() !== '' ? this.controller.getTitle() : this.title;
    const webUrl = this.targetUrl !== '' ? this.targetUrl : this.currentUrl();
    const shareData = new systemShare.SharedData({
      utd: uniformTypeDescriptor.UniformDataType.HYPERLINK,
      content: webUrl,
      title: webTitle,
      description: '分享链接'
    });
    shareData.addRecord({
      utd: uniformTypeDescriptor.UniformDataType.TEXT,
      content: `我通过妮可之记向你分享了一个网址：[${webTitle}](${webUrl})`,
      title: webTitle,
      description: '分享链接'
    });
    const shareController = new systemShare.ShareController(shareData);
    shareController.show(hostContext(), {
      selectionMode: systemShare.SelectionMode.SINGLE,
      previewMode: systemShare.SharePreviewMode.DETAIL,
    }).then(() => {
      console.info('ShareController show success.');
    }).catch((error: BusinessError) => {
      console.error(`ShareController show error. code: ${error.code}, message: ${error.message}`);
    });
  }

  private applyUserAgent(): void {
    try {
      switch (UnifiedPreferences.getNumberSync('UAMode', deviceType === 'phone' ? 1 : (deviceType === 'tablet' ? 2 : 0))) {
        case 0:
          this.controller.setCustomUserAgent(DESKTOP_UA);
          break;
        case 1:
          this.controller.setCustomUserAgent(MOBILE_UA);
          break;
        case 2:
          this.controller.setCustomUserAgent(TABLET_UA);
          break;
      }
    } catch (error) {
      console.warn(`[scweb] set UA failed: ${(error as BusinessError).message}`);
    }
  }

  /** 登录落地后把 Web 里的 TGC 存回 ASSET，并落盘 Cookie，供原生同步与下次启动自动登录 */
  private persistLogin(): void {
    try {
      const cookieText = webview.WebCookieManager.fetchCookieSync(`${CAS_ORIGIN}/cas/`);
      const tgc = cookieValue(cookieText, TGC_COOKIE_NAME);
      if (tgc !== '') {
        TgcStore.save(tgc);
        console.info('[scweb] tgc saved');
      } else {
        console.info('[scweb] tgc not found in web cookies');
      }
    } catch (error) {
      console.warn(`[scweb] read cookie failed: ${(error as BusinessError).code}`);
    }
    webview.WebCookieManager.saveCookieAsync()
      .then(() => {
      })
      .catch((error: BusinessError) => {
        console.warn(`[scweb] save cookie failed: ${error.code}`);
      });
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        Web({ src: this.startUrl, controller: this.controller })
          .javaScriptProxy({
            object: accountInfoProvider,
            name: 'infoProvider',
            methodList: ['getUID', 'getPassword'],
            controller: this.controller,
            asyncMethodList: []
          })
          .domStorageAccess(true)
          .javaScriptAccess(true)
          .width('100%')
          .height('100%')
          .onProgressChange((event) => {
            this.loadingProgress = event.newProgress;
          })
          .onPageBegin(() => {
            this.jumpIfLanding();
          })
          .onPageEnd(() => {
            this.lastActivity = Date.now();
            const url = this.currentUrl();
            console.info(`[scweb] pageEnd ${url}`);
            if (!this.triedLogin && url.startsWith('https://id.ustc.edu.cn/cas/login')) {
              this.triedLogin = true;
              if (UnifiedPreferences.hasSync(UID_KEY) && UnifiedPreferences.hasSync(PASSWORD_KEY)) {
                this.controller.runJavaScript(fillInformationJS, (error, result) => {});
              }
            }
            this.jumpIfLanding();
            if (!this.arrived) {
              this.startWatch();
            }
          })
          .onControllerAttached(() => {
            this.applyUserAgent();
            const tgc = TgcStore.load();
            if (tgc !== '') {
              syncTgcToWebView(tgc);
            }
            console.info(`[scweb] attach, ready=${sessionReady}, tgc=${tgc === '' ? 'none' : 'injected'}`);
            this.startWatch();
          })

        Line()
          .visibility(this.loadingProgress === 100 ? Visibility.None : Visibility.Visible)
          .width(`${this.loadingProgress}%`)
          .height(5)
          .startPoint([0, 0])
          .backgroundColor($r('app.color.pink'))

        Row({ space: 5 }) {
          LoadingProgress()
            .width(45)
            .height(45)
            .color($r('app.color.pink'))
          Text($r('app.string.loading'))
            .fontColor($r('app.color.pink'))
        }
        .visibility(this.loadingProgress === 100 ? Visibility.Hidden : Visibility.Visible)
        .padding({ left: 5, top: 5, right: 5 })
        .width('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }
      .layoutWeight(1)
    }
    .title(this.title, {
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .menus(this.menuItems)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? undefined : Color.Transparent)
  }
}