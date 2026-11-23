import { webview } from '@kit.ArkWeb';
import { rcp } from '@kit.RemoteCommunicationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import accountInfoProvider from '../utils/Encryption';
import BackgroundImage from '../utils/BgImageManager';
import UnifiedPreferences, { PASSWORD_KEY, UID_KEY } from '../utils/UnifyPreference';
import { fillInformationJS } from '../utils/tools';
import { CAS_ORIGIN } from '../utils/sync/CasSession';
import { toResponseCookies, WebCookieImportOptions } from '../utils/sync/CookieBridge';
import { FallbackRequest, FallbackResult } from '../utils/sync/SyncTypes';

/** 设计 §6.4：抓取型兜底超时 30s */
const SOURCE_TIMEOUT_MS = 30000;
/** 登录兜底要等用户手动输入验证码，30s 不够用 */
const LOGIN_TIMEOUT_MS = 5 * 60 * 1000;
/** 设计 §5.2：Cookie 仓库以 expires 判过期，TGC 必须显式 maxAge 才能跨重启复用 */
const CAS_COOKIE_MAX_AGE_SECONDS = 30 * 24 * 3600;
const CAS_LOGIN_PREFIX = `${CAS_ORIGIN}/cas/login`;

@Builder
export function SyncFallbackBuilder(name: string, param?: FallbackRequest) {
  SyncFallbackPage({ request: param });
}

/**
 * 自动更新的可见兜底页：加载入口 URL，CAS 登录页自动填充，
 * 到达 targetPrefix 后执行提取脚本或直接回传 Cookie，结束后销毁渲染进程。
 * 结果通过 pathStack.pop(FallbackResult) 交给宿主。
 */
@Entry
@Component
struct SyncFallbackPage {
  request: FallbackRequest | undefined = undefined;
  webviewController: webview.WebviewController = new webview.WebviewController();
  pathStack: NavPathStack = new NavPathStack();
  webAutoDarkMode: boolean = UnifiedPreferences.getBoolSync('webAutoDarkMode', true);
  haveTriedLogin: boolean = false;
  extracting: boolean = false;
  finished: boolean = false;
  timeoutId: number = -1;
  @State loadingProgress: number = 0;
  @State loadError: string = '';

  aboutToDisappear(): void {
    this.clearTimeout();
  }

  private clearTimeout(): void {
    if (this.timeoutId !== -1) {
      clearTimeout(this.timeoutId);
      this.timeoutId = -1;
    }
  }

  private currentUrl(): string {
    try {
      return this.webviewController.getUrl();
    } catch (error) {
      return '';
    }
  }

  private finish(ok: boolean, raw?: string, detail?: string): void {
    if (this.finished) {
      return;
    }
    this.finished = true;
    this.clearTimeout();
    const request = this.request;
    const result: FallbackResult = {
      requestId: request === undefined ? '' : request.requestId,
      ok: ok,
      raw: raw,
      cookies: ok ? this.collectCookies(this.currentUrl()) : undefined,
      detail: detail
    };
    try {
      this.webviewController.terminateRenderProcess();
    } catch (error) {
      // 渲染进程未启动时忽略
    }
    this.pathStack.pop(result);
  }

  /** 导出 CAS 域与当前目标站的 Cookie；TGC 带 maxAge 以便写入 Cookie 仓库 */
  private collectCookies(targetUrl: string): rcp.ResponseCookie[] {
    const cookies: rcp.ResponseCookie[] = [];
    const seen: Set<string> = new Set();
    this.appendCookies(cookies, seen, `${CAS_ORIGIN}/cas/`, { maxAgeSeconds: CAS_COOKIE_MAX_AGE_SECONDS });
    if (targetUrl !== '') {
      this.appendCookies(cookies, seen, targetUrl, {});
    }
    return cookies;
  }

  private appendCookies(out: rcp.ResponseCookie[], seen: Set<string>, urlString: string,
    options: WebCookieImportOptions): void {
    let text = '';
    try {
      text = webview.WebCookieManager.fetchCookieSync(urlString);
    } catch (error) {
      return;
    }
    const list = toResponseCookies(text, urlString, options);
    for (let i = 0; i < list.length; i++) {
      const cookie = list[i];
      const key = `${cookie.name}|${cookie.domain}|${cookie.path}`;
      if (!seen.has(key)) {
        seen.add(key);
        out.push(cookie);
      }
    }
  }

  /** 与手动页面一致：CAS 登录页出现后自动填充账号密码并提交 */
  private tryAutoFill(url: string): void {
    if (this.haveTriedLogin || !url.startsWith(CAS_LOGIN_PREFIX)) {
      return;
    }
    if (!UnifiedPreferences.hasSync(UID_KEY) || !UnifiedPreferences.hasSync(PASSWORD_KEY)) {
      return;
    }
    this.haveTriedLogin = true;
    this.webviewController.runJavaScript(fillInformationJS);
  }

  private onPageEnd(): void {
    const request = this.request;
    if (request === undefined || this.finished) {
      return;
    }
    const url = this.currentUrl();
    if (url === '') {
      return;
    }
    this.tryAutoFill(url);
    if (!url.startsWith(request.targetPrefix)) {
      return;
    }
    if (request.kind === 'source') {
      this.runExtract(request);
    } else {
      this.finish(true);
    }
  }

  private runExtract(request: FallbackRequest): void {
    if (this.extracting) {
      return;
    }
    const script = request.extractScript;
    if (script === undefined || script === '') {
      this.finish(false, undefined, '缺少页面提取脚本');
      return;
    }
    this.extracting = true;
    this.webviewController.runJavaScript(script, (error: BusinessError, result: string) => {
      if (this.finished) {
        return;
      }
      if (error) {
        this.finish(false, undefined, error.message !== '' ? error.message : '页面脚本执行失败');
        return;
      }
      if (result === undefined || result === null || result === '' || result === 'null') {
        this.finish(false, undefined, '页面未返回可用数据');
        return;
      }
      this.finish(true, result);
    });
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        Web({
          src: this.request === undefined ? 'about:blank' : this.request.entryUrl,
          controller: this.webviewController
        })
          .javaScriptProxy({
            object: accountInfoProvider,
            name: 'infoProvider',
            methodList: ['getUID', 'getPassword'],
            controller: this.webviewController,
            asyncMethodList: []
          })
          .domStorageAccess(true)
          .javaScriptAccess(true)
          .width('100%')
          .height('100%')
          .darkMode(this.webAutoDarkMode ? WebDarkMode.Auto : WebDarkMode.Off)
          .forceDarkAccess(this.webAutoDarkMode)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
          .backgroundColor(BackgroundImage.blurLevel === undefined ? undefined : Color.Transparent)
          .onErrorReceive((event) => {
            this.loadError = event.error.getErrorInfo();
          })
          .onProgressChange((event) => {
            this.loadingProgress = event.newProgress;
          })
          .onPageBegin(() => {
            this.loadError = '';
          })
          .onPageEnd(() => {
            this.onPageEnd();
          })

        if (this.loadError !== '') {
          Column() {
            Column() {
              Text($r('app.string.network_error'))
                .fontWeight(FontWeight.Bold)
                .fontSize(24)
                .fontColor($r('app.color.red'))
              Text($r('app.string.network_error_explain', this.loadError))
                .textAlign(TextAlign.Center)
                .margin({ top: 6, bottom: 10 })
                .fontColor(this.webAutoDarkMode ? $r('app.color.normal_text') : '#000000')
              Row({ space: 6 }) {
                Button($r('app.string.refresh'))
                  .onClick(() => {
                    this.loadError = '';
                    this.webviewController.refresh();
                  })
                Button($r('app.string.back_to_last_page'))
                  .onClick(() => this.finish(false, undefined, '页面加载失败'))
              }
            }
            .padding({ left: 12, right: 12 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }

        Line()
          .visibility(this.loadingProgress === 100 ? Visibility.None : Visibility.Visible)
          .width(`${this.loadingProgress}%`)
          .height(5)
          .startPoint([0, 0])
          .backgroundColor($r('app.color.pink'));
        Row({ space: 5 }) {
          LoadingProgress()
            .width(45)
            .height(45)
            .color($r('app.color.pink'));
          Text($r('app.string.loading'))
            .fontColor($r('app.color.pink'));
        }
        .padding({ left: 5, top: 5 })
        .visibility(this.loadingProgress === 100 ? Visibility.None : Visibility.Visible);
      }
      .height('100%')
      .width('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title(this.customTitle(), {
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .hideBackButton(true)
    .backgroundColor(Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
      const request = this.request;
      if (request === undefined) {
        this.finish(false, undefined, '缺少兜底请求参数');
        return;
      }
      const timeoutMs = request.kind === 'login' ? LOGIN_TIMEOUT_MS : SOURCE_TIMEOUT_MS;
      this.timeoutId = setTimeout(() => {
        this.timeoutId = -1;
        this.finish(false, undefined, '兜底页面超时');
      }, timeoutMs);
    })
    .onBackPressed(() => {
      this.finish(false, undefined, '用户关闭兜底页面');
      return true;
    })
  }

  private titleText(): string {
    const request = this.request;
    if (request !== undefined && request.title !== undefined && request.title !== '') {
      return request.title;
    }
    return request !== undefined && request.kind === 'login' ? '自动更新：完成登录' : '自动更新：获取数据';
  }

  @Builder customTitle() {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.close'))
          .height(22)
          .draggable(false)
      }
      .height(40)
      .width(40)
      .onClick(() => this.finish(false, undefined, '用户关闭兜底页面'))

      Text(this.titleText())
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.refresh'))
          .height(22)
          .draggable(false)
      }
      .height(40)
      .width(40)
      .onClick(() => {
        this.loadError = '';
        this.webviewController.refresh();
      })
    }
    .padding({ left: 12, right: 12 })
    .alignItems(VerticalAlign.Center)
    .height(56)
    .width('100%')
  }
}
