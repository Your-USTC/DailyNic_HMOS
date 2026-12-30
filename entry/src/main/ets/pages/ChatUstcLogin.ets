import { chatInk, chatAccent } from '../view/ChatTheme';
import { ExceptionPrompt, MarginType } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import BackgroundImage from '../utils/BgImageManager';
import { SimpleLink } from '../constants/Links';
import { chatProviders } from '../utils/ChatProviders';
import { Provider } from '../utils/ChatProtocol';
import PasswordDialog from '../view/PasswordDialog';
import accountInfoProvider from '../utils/Encryption';
import { fillInformationJS } from '../utils/tools';
import UnifiedPreferences, { PASSWORD_KEY, REMIND_KEY, UID_KEY } from '../utils/UnifyPreference';
import {
  builtinProvider, keyStateLabel, parseDelivery, parseKeyPayload, usableKey, ustcChatModels,
  USTC_CONSOLE_KEYS_URL, USTC_CONSOLE_ORIGIN, UstcKeyRow
} from '../utils/UstcPlatform';

@Builder
export function ChatUstcLoginBuilder(name: string, param?: string) {
  ChatUstcLogin()
}

class UstcBridge {
  onKeys: (text: string) => void = (text: string): void => {
  };
  onDeliver: (text: string) => void = (text: string): void => {
  };

  keys(text: string): void {
    this.onKeys(text);
  }

  deliver(text: string): void {
    this.onDeliver(text);
  }
}

const PROBE_SCRIPT: string = `(async () => {
  if (location.origin !== '${USTC_CONSOLE_ORIGIN}') return;
  try {
    const me = await fetch('/api/auth/me', { headers: { Accept: 'application/json' } });
    if (!me.ok) { window.ustcBridge.keys(JSON.stringify({ authed: false, rows: [] })); return; }
    const issued = await (await fetch('/api/api-keys/issued', { headers: { Accept: 'application/json' } })).json();
    const source = issued && issued.keys && Array.isArray(issued.keys.rows) ? issued.keys.rows : [];
    const rows = source.map((k) => ({
      id: k.id, name: k.name || '', status: k.status || '', state: k.credential_state || '',
      reveal: k.can_reveal !== false, expires: k.expires_at || ''
    }));
    window.ustcBridge.keys(JSON.stringify({ authed: true, rows: rows }));
  } catch (error) {
    window.ustcBridge.keys(JSON.stringify({ authed: false, rows: [] }));
  }
})();`;

function deliverScript(id: string): string {
  return `(async () => {
  if (location.origin !== '${USTC_CONSOLE_ORIGIN}') return;
  try {
    const secret = await (await fetch('/api/api-keys/' + encodeURIComponent(${JSON.stringify(id)}) + '/secret',
      { cache: 'no-store' })).json();
    const models = await (await fetch('/api/models', { headers: { Accept: 'application/json' } })).json();
    const modes = (Array.isArray(models) ? models : []).map((m) => ({ call: m.litellm_model_name || '', mode: m.mode || '' }));
    window.ustcBridge.deliver(JSON.stringify({ id: secret.api_key_id || '', key: secret.secret_key || '', modes: modes }));
  } catch (error) {
    window.ustcBridge.deliver(JSON.stringify({ id: '', key: '', modes: [] }));
  }
})();`;
}

@Component
struct ChatUstcLogin {
  private pathStack: NavPathStack = new NavPathStack();
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: UstcBridge = new UstcBridge();
  private pendingId: string = '';
  private disposed: boolean = false;
  private haveTriedLogin: boolean = false;
  private manual: boolean = false;
  private dialogController: CustomDialogController = new CustomDialogController({
    builder: PasswordDialog({
      isFromSetting: false,
      onConfirm: () => {
        this.haveTriedLogin = true;
        this.controller.runJavaScript(fillInformationJS);
      }
    }),
    autoCancel: false
  })
  @State private rows: UstcKeyRow[] = [];
  @State private choosing: boolean = false;
  @State private syncing: boolean = false;
  @State private guideShown: boolean = true;
  @State private promptShown: boolean = false;
  @State private promptText: string = '';

  aboutToAppear(): void {
    this.bridge.onKeys = (text: string): void => {
      this.receiveKeys(text);
    };
    this.bridge.onDeliver = (text: string): void => {
      this.receiveDelivery(text).catch(() => this.fail('同步失败，请重试'));
    };
  }

  aboutToDisappear(): void {
    this.disposed = true;
  }

  private onConsole(): boolean {
    try {
      const url = this.controller.getUrl();
      return url === USTC_CONSOLE_ORIGIN || url.startsWith(USTC_CONSOLE_ORIGIN + '/');
    } catch {
      return false;
    }
  }

  private tryAutoFill(): void {
    if (this.haveTriedLogin || this.disposed) return;
    if (!this.controller.getUrl().startsWith('https://id.ustc.edu.cn/cas/login')) return;
    if (UnifiedPreferences.hasSync(UID_KEY) && UnifiedPreferences.hasSync(PASSWORD_KEY)) {
      this.haveTriedLogin = true;
      this.controller.runJavaScript(fillInformationJS);
    } else if (UnifiedPreferences.getBoolSync(REMIND_KEY, true)) {
      this.dialogController.open();
    }
  }

  private probe(manual: boolean = false): void {
    if (this.disposed) return;
    if (this.syncing) {
      if (manual) this.toast('正在同步，请稍候');
      return;
    }
    if (manual) {
      if (!this.onConsole()) {
        this.error('请先在网页登录并进入 llm.ustc.edu.cn 控制台');
        return;
      }
      this.promptShown = false;
      this.manual = true;
    }
    try {
      this.controller.runJavaScript(PROBE_SCRIPT).catch(() => this.probeFailed(manual));
    } catch {
      this.probeFailed(manual);
    }
  }

  private probeFailed(manual: boolean): void {
    this.manual = false;
    if (manual) this.error('网页尚未就绪，请稍后重试');
  }

  private error(message: string): void {
    this.promptText = message;
    this.promptShown = true;
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private goBack(): void {
    if (this.controller.accessBackward()) {
      this.controller.backward();
    } else {
      this.toast($r('app.string.already_first_page'));
    }
  }

  private receiveKeys(text: string): void {
    if (this.disposed || this.syncing || !this.onConsole()) return;
    const manual: boolean = this.manual;
    this.manual = false;
    const payload = parseKeyPayload(text);
    if (!payload.authed) {
      if (manual) this.error('尚未登录，请先在网页完成统一身份认证');
      return;
    }
    if (!payload.rows.length) {
      if (manual) this.error('这个账号下没有 API Key，请先在控制台「API Key 管理」里申请');
      return;
    }
    this.promptShown = false;
    this.rows = payload.rows;
    this.choosing = true;
  }

  private choose(row: UstcKeyRow): void {
    if (this.syncing) return;
    this.promptShown = false;
    this.choosing = false;
    this.syncing = true;
    this.pendingId = row.id;
    try {
      this.controller.runJavaScript(deliverScript(row.id)).catch(() => this.fail('无法读取 API Key，请重试'));
    } catch {
      this.fail('无法读取 API Key，请重试');
    }
  }

  private fail(message: string): void {
    this.syncing = false;
    this.error(message);
  }

  private async receiveDelivery(text: string): Promise<void> {
    if (this.disposed || !this.syncing) return;
    if (!this.onConsole()) {
      this.fail('读取 API Key 失败，请重试');
      return;
    }
    const delivery = parseDelivery(text);
    if (!delivery || delivery.id !== this.pendingId) {
      this.fail('读取 API Key 失败，请重试');
      return;
    }
    try {
      const models = await ustcChatModels(delivery.key, delivery.modes);
      if (!models.length) {
        this.fail('这把 Key 没有授权任何对话模型');
        return;
      }
      const items: Provider[] = models.map((model: string) => builtinProvider(model));
      await chatProviders.syncBuiltin(items, delivery.key);
      if (this.disposed) return;
      this.syncing = false;
      this.getUIContext().getPromptAction().showToast({ message: '已同步 ' + items.length + ' 个内置提供商' });
      this.pathStack.pop();
    } catch (error) {
      this.fail((error as Error).message || '同步失败，请重试');
    }
  }

  @Builder
  guideLink(label: string, url: string) {
    Text(label)
      .fontSize(14)
      .fontColor(chatInk())
      .padding({ top: 4, bottom: 4, right: 14 })
      .onClick(() => this.pathStack.pushPath({ name: 'Webview', param: { title: label, url: url } as SimpleLink }))
  }

  @Builder
  guide() {
    Column({ space: 6 }) {
      Row() {
        Text('API 操作指引')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
        Image($r('app.media.close'))
          .width(28)
          .height(28)
          .padding(4)
          .draggable(false)
          .onClick(() => {
            this.guideShown = false;
          })
      }
      .width('100%')
      Text('1. 在上方网页用统一身份认证登录，校外请先连接校园 VPN\n2. 进入控制台「API Key 管理」，确认有「可查看」的 Key，没有就先申请\n3. 会自动尝试获取 Key，如果没有弹窗，请点击右上角按钮手动获取\n密钥仅加密保存在本地，这一点你可以前往开源仓库查证。')
      Row() {
        this.guideLink('API 使用', 'https://llm.ustc.edu.cn/guide/api-usage/')
        this.guideLink('模型服务', 'https://llm.ustc.edu.cn/guide/models/')
        this.guideLink('申请流程', 'https://llm.ustc.edu.cn/guide/application/')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .clip(true)
  }

  @Builder
  keySheet() {
    Column({ space: 12 }) {
      ForEach(this.rows, (row: UstcKeyRow) => {
        Column({ space: 5 }) {
          Text(row.name || '未命名 Key')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(keyStateLabel(row))
            .fontSize(14)
            .fontColor($r('app.color.transparent_text'))
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(16)
        .borderRadius(20)
        .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
        .backgroundBlurStyle(BackgroundImage.blurLevel)
        .clip(true)
        .opacity(usableKey(row) ? 1 : 0.5)
        .enabled(usableKey(row))
        .onClick(() => this.choose(row))
      }, (row: UstcKeyRow) => row.id + row.status + row.state + (row.reveal ? '1' : '0'))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 8, left: 12, right: 12, bottom: 24 })
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ExceptionPrompt({
          options: {
            icon: $r('app.media.exclamationmark_circle'),
            tip: this.promptText,
            marginType: MarginType.DEFAULT_MARGIN,
            marginTop: 7,
            isShown: this.promptShown
          },
          onTipClick: () => this.promptShown = false
        })
        if (this.syncing) {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(24)
              .height(24)
              .color(chatAccent())
            Text('正在读取 Key 并同步模型…')
              .fontSize(14)
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }
        Stack({ alignContent: Alignment.Bottom }) {
          Web({ src: USTC_CONSOLE_KEYS_URL, controller: this.controller })
            .javaScriptProxy({
              object: this.bridge,
              name: 'ustcBridge',
              methodList: ['keys', 'deliver'],
              controller: this.controller,
              asyncMethodList: []
            })
            .domStorageAccess(true)
            .javaScriptAccess(true)
            .width('100%')
            .height('100%')
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
            .onControllerAttached(() => {
              this.controller.registerJavaScriptProxy(accountInfoProvider, 'infoProvider', ['getUID', 'getPassword'], []);
            })
            .onPageEnd(() => {
              this.tryAutoFill();
              this.probe();
            })
          if (this.guideShown) {
            Column() {
              this.guide()
            }
            .width('100%')
            .padding({ left: 12, right: 12, bottom: 12 })
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.choosing, this.keySheet(), {
        title: { title: '选择一个 API Key', subtitle: '获取成功啦！' },
        height: SheetSize.MEDIUM,
        preferType: SheetType.SIDE,
        showClose: true
      })
    }
    .title('USTC 大模型平台', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .menus([
      { value: $r('app.string.back_to_last_page'), icon: $r('app.media.back'), action: () => this.goBack() },
      { value: '手动获取', icon: $r('app.media.cloud_download'), action: () => this.probe(true) },
      {
        value: '指引',
        icon: $r('app.media.questionmark_circle'),
        action: () => {
          this.guideShown = true;
        }
      }
    ])
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
