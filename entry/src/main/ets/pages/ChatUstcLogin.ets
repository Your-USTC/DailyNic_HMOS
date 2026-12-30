import { webview } from '@kit.ArkWeb';
import BackgroundImage from '../utils/BgImageManager';
import { SimpleLink } from '../constants/Links';
import { chatProviders } from '../utils/ChatProviders';
import { Provider } from '../utils/ChatProtocol';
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
  @State private rows: UstcKeyRow[] = [];
  @State private choosing: boolean = false;
  @State private syncing: boolean = false;
  @State private hint: string = '在下方网页完成统一身份认证登录后，账号下的 API Key 会自动列出。';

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

  private probe(): void {
    if (this.syncing || this.disposed) return;
    try {
      this.controller.runJavaScript(PROBE_SCRIPT).catch(() => {
        this.hint = '网页尚未就绪，请稍后重试。';
      });
    } catch {
      this.hint = '网页尚未就绪，请稍后重试。';
    }
  }

  private receiveKeys(text: string): void {
    if (this.disposed || this.syncing || !this.onConsole()) return;
    const payload = parseKeyPayload(text);
    if (!payload.authed) {
      this.hint = '尚未登录，请在下方网页完成统一身份认证。';
      return;
    }
    if (!payload.rows.length) {
      this.hint = '这个账号下没有 API Key，请先在控制台「API Key 管理」里申请。';
      return;
    }
    this.rows = payload.rows;
    this.choosing = true;
    this.hint = '已登录，请选择要使用的 API Key。';
  }

  private choose(row: UstcKeyRow): void {
    if (this.syncing) return;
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
    this.hint = message;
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
      .fontColor($r('app.color.active_text'))
      .padding({ top: 4, bottom: 4, right: 14 })
      .onClick(() => this.pathStack.pushPath({ name: 'Webview', param: { title: label, url: url } as SimpleLink }))
  }

  @Builder
  guide() {
    Column({ space: 6 }) {
      Text('API 操作指引')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
      Text('1. 在下方网页用统一身份认证登录 llm.ustc.edu.cn，校外请先连接校园 VPN。')
      Text('2. 进入控制台「API Key 管理」，确认有一把「可查看」的 Key；没有就先申请。')
      Text('3. 点右上角刷新，登录后会自动列出账号下的 Key，选中一把即写入内置提供商。')
      Text('内置提供商固定使用 https://api.llm.ustc.edu.cn/v1/chat/completions，模型取这把 Key 授权的对话模型。')
      Row() {
        this.guideLink('API 使用', 'https://llm.ustc.edu.cn/guide/api-usage/')
        this.guideLink('模型服务', 'https://llm.ustc.edu.cn/guide/models/')
        this.guideLink('申请流程', 'https://llm.ustc.edu.cn/guide/application/')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.grid_background'))
  }

  @Builder
  keyRow(row: UstcKeyRow) {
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
    .borderRadius(16)
    .backgroundColor($r('app.color.grid_background'))
    .opacity(usableKey(row) ? 1 : 0.5)
    .enabled(usableKey(row))
    .onClick(() => this.choose(row))
  }

  @Builder
  keySheet() {
    Column({ space: 12 }) {
      Text('选择 API Key')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .margin({ left: 8 })
      Text('只有状态正常且可查看完整密钥的 Key 能自动写入。')
        .fontSize(14)
        .fontColor($r('app.color.transparent_text'))
        .margin({ left: 8 })
      ForEach(this.rows, (row: UstcKeyRow) => {
        this.keyRow(row)
      }, (row: UstcKeyRow) => row.id + row.status + row.state + (row.reveal ? '1' : '0'))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 16, left: 16, right: 16, bottom: 24 })
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        this.guide()
        Text(this.hint)
          .fontSize(14)
          .fontColor($r('app.color.transparent_text'))
          .width('100%')
        if (this.syncing) {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(24)
              .height(24)
              .color($r('app.color.pink'))
            Text('正在读取 Key 并同步模型…')
              .fontSize(14)
          }
          .width('100%')
        }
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
          .layoutWeight(1)
          .onPageEnd(() => this.probe())
      }
      .width('100%')
      .height('100%')
      .padding({ top: 12, left: 16, right: 16, bottom: 12 })
      .bindSheet($$this.choosing, this.keySheet(), {
        height: SheetSize.MEDIUM,
        showClose: true
      })
    }
    .title('USTC 大模型平台', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .menus([{ value: '刷新', icon: $r('app.media.refresh'), action: () => this.probe() }])
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
