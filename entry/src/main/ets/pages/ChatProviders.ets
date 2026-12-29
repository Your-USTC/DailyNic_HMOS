import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { chatProviders } from '../utils/ChatProviders';
import BackgroundImage from '../utils/BgImageManager';
import { chatEndpoint, LOCAL, Provider } from '../utils/ChatProtocol';

@Builder
export function ChatProvidersBuilder(name: string, param?: string) {
  ChatProviders()
}

@Component
struct ChatProviders {
  private pathStack: NavPathStack = new NavPathStack();
  @State private items: Provider[] = [];
  @State private active: string = '';
  @State private busy: boolean = false;
  @State private editing: boolean = false;
  @State private original: Provider = LOCAL;
  @State private label: string = '';
  @State private address: string = '';
  @State private model: string = '';
  @State private apiKey: string = '';
  @State private visibleKey: boolean = false;
  @State private authenticating: boolean = false;
  private authenticated: boolean = false;
  private session: number = 0;
  private prefilled: boolean = false;
  @State private error: string = '';

  aboutToAppear(): void {
    this.refresh();
  }

  private async refresh(action?: () => Promise<void>): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      if (action) await action();
      this.editing = false;
      this.apiKey = '';
      const list = await chatProviders.list();
      this.items = list.items;
      this.active = list.active.id;
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '提供商配置操作失败，请重试' });
    } finally {
      this.busy = false;
    }
  }

  private async edit(item: Provider): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.resetKey();
    try {
      if (item.id) {
        this.apiKey = await chatProviders.credential(item, false);
        if (!this.apiKey) throw new Error('Missing credential');
        this.prefilled = true;
      }
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '读取 API Key 失败，请重试' });
      return;
    } finally {
      this.busy = false;
    }
    this.original = item;
    this.label = item.id ? item.name : '';
    this.address = item.endpoint;
    this.model = item.model;
    this.error = '';
    this.editing = true;
  }

  private resetKey(): void {
    this.session++;
    this.apiKey = '';
    this.prefilled = false;
    this.visibleKey = false;
    this.authenticated = false;
    this.authenticating = false;
  }

  private toggleKey(): void {
    if (this.visibleKey || this.authenticated) {
      this.visibleKey = !this.visibleKey;
      return;
    }
    if (this.authenticating) return;
    const session = this.session;
    this.authenticating = true;
    try {
      const auth = userAuth.getUserAuthInstance({
        challenge: cryptoFramework.createRandom().generateRandomSync(16).data,
        authType: [userAuth.UserAuthType.PIN, userAuth.UserAuthType.FACE],
        authTrustLevel: userAuth.AuthTrustLevel.ATL3
      }, { title: '验证身份以查看 API Key' });
      auth.on('result', {
        onResult: (result: userAuth.UserAuthResult) => {
          if (this.editing && session === this.session) {
            this.authenticating = false;
            this.authenticated = result.result === userAuth.UserAuthResultCode.SUCCESS;
            this.visibleKey = this.authenticated;
          }
          auth.off('result');
        }
      });
      auth.start();
    } catch {
      this.authenticating = false;
      this.error = '无法启动身份验证，请检查锁屏设置';
    }
  }

  private save(): void {
    const item: Provider = { id: this.original.id, name: this.label.trim(),
      endpoint: chatEndpoint(this.address), model: this.model.trim() };
    const secret = this.apiKey.trim();
    if (!item.name || !item.model) {
      this.error = '请填写提供商名称和模型 ID';
    } else if (this.items.some((p: Provider) => p.id !== item.id && p.name === item.name)) {
      this.error = '名称已使用，请换一个名称';
    } else if (!item.endpoint) {
      this.error = '请输入 HTTPS 地址，请勿包含参数或密钥';
    } else if (!secret) {
      this.error = item.id && item.endpoint !== this.original.endpoint ? '更改地址后请重新输入 API Key' : '请输入 API Key';
    } else if (/[^!-~]/.test(secret)) {
      this.error = '请检查 API Key 是否包含空格或非法字符';
    } else {
      this.refresh(() => chatProviders.save(item, secret));
    }
  }

  private remove(item: Provider): void {
    this.getUIContext().showAlertDialog({
      title: '删除“' + item.name + '”？',
      message: '将删除配置和密钥，保留历史对话。' + (item.id === this.active ? '删除后将切换到本地演示。' : ''),
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.red'),
        action: () => this.refresh(() => chatProviders.remove(item.id)) }
    });
  }

  private async selectProvider(item: Provider): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await chatProviders.select(item.id);
      this.active = item.id;
      this.pathStack.pop();
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '切换提供商失败，请重试' });
    } finally {
      this.busy = false;
    }
  }

  @Builder
  actionButton(icon: Resource, label: string, action: () => void, isEnabled: () => boolean = () => true) {
    Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
      Image(icon).width(24).height(24).draggable(false)
    }
    .width(42)
    .height(42)
    .accessibilityText(label)
    .enabled(isEnabled())
    .onClick(() => action())
  }

  @Builder
  editorSheet() {
    Column() {
      Row({ space: 5 }) {
        Text(this.original.id ? '编辑提供商' : '添加提供商')
          .fontSize(24).fontWeight(FontWeight.Bold).layoutWeight(1).margin({ left: 8 })
        if (this.original.id) {
          this.actionButton($r('app.media.trash_red'), '删除提供商', () => this.remove(this.original))
        }
        this.actionButton($r('app.media.close'), '取消', () => {
          this.editing = false;
        })
        this.actionButton(this.original.id ? $r('app.media.save') : $r('app.media.checkmark'),
          '保存提供商', () => this.save(),
          () => !!this.label.trim() && !!this.address.trim() && !!this.model.trim() && !!this.apiKey.trim())
      }
      .width('100%')
      .margin({ bottom: 10 })

      this.editor()
    }
    .width('100%')
    .height('100%')
    .padding({ top: 16, left: 16, right: 16 })
    .enabled(!this.busy)
  }

  @Builder
  editor() {
    Scroll() {
      Column({ space: 12 }) {
        Text('名称')
        TextInput({ text: this.label, placeholder: '例如 DeepSeek' }).maxLength(40)
          .onChange((value: string) => this.label = value)
        Text('接口地址（OpenAI 兼容）')
        TextInput({ text: this.address, placeholder: 'https://api.example.com/v1' })
          .onChange((value: string) => {
            this.address = value;
            if (this.prefilled && chatEndpoint(value) !== this.original.endpoint) {
              this.resetKey();
              this.error = '更改地址后请重新输入 API Key';
            }
          })
        Text('自动补全 /chat/completions，也可填写完整地址。')
          .fontSize(13).fontColor($r('app.color.transparent_text'))
        Text('模型 ID')
        TextInput({ text: this.model, placeholder: '填写提供商指定的模型 ID' })
          .onChange((value: string) => this.model = value)
        Text('API Key')
        Row({ space: 3 }) {
          TextInput({ text: this.apiKey, placeholder: '仅在本机加密保存' })
            .type(InputType.Password).showPasswordIcon(false).showPassword(this.visibleKey)
            .enableAutoFill(false).layoutWeight(1)
            .onChange((value: string) => {
              this.apiKey = value;
              this.error = '';
            })
          Button({ buttonStyle: ButtonStyleMode.NORMAL, type: ButtonType.Circle }) {
            Image(this.visibleKey ? $r('app.media.eye') : $r('app.media.eye_slash')).height(27)
          }
          .width(40).height(40).enabled(!this.authenticating && !!this.apiKey)
          .accessibilityText(this.visibleKey ? '隐藏 API Key' : '查看 API Key')
          .onClick(() => this.toggleKey())
        }
        if (this.error) {
          Text(this.error).fontSize(14).fontColor($r('app.color.red'))
        }
      }
      .alignItems(HorizontalAlign.Start).width('90%').padding({ top: 8, bottom: 24 })
    }
    .fadingEdge(true)
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
  }

  @Builder
  providerRow(item: Provider) {
    Row({ space: 8 }) {
      Row({ space: 12 }) {
        Column({ space: 5 }) {
          Text(item.name).fontSize(17).fontWeight(FontWeight.Medium)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.model || '仅回答示例问题').fontSize(14).fontColor($r('app.color.transparent_text'))
          if (item.id) {
            Text(item.endpoint).fontSize(12).fontColor($r('app.color.transparent_text'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (item.id === this.active) {
          Text('使用中').fontColor($r('app.color.active_text')).fontSize(13)
        }
      }
      .layoutWeight(1)
      .padding({ top: 14, bottom: 14 })
      .onClick(() => this.selectProvider(item))
      if (item.id) {
        this.actionButton($r('app.media.edit'), '编辑' + item.name, () => this.edit(item))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
    .borderRadius(16)
    .backgroundColor($r('app.color.grid_background'))
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          Text('点按提供商即可切换，对所有对话生效。发送时，所选提供商将收到当前问题、人设提示词和本次对话最近 10 轮问答，包括切换前的内容。请仅使用可信服务。')
            .fontSize(14).fontColor($r('app.color.transparent_text'))
            .margin({ left: 8, right: 8 })
          ForEach(this.items, (item: Provider) => {
            this.providerRow(item)
          }, (item: Provider) => JSON.stringify(item))
          if (!this.items.length && !this.busy) {
            Button('重新加载').onClick(() => this.refresh())
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: 12, left: 16, right: 16, bottom: 24 })
      }.height('100%').width('100%').align(Alignment.Top).enabled(!this.busy)
      .bindSheet($$this.editing, this.editorSheet(), {
        height: SheetSize.LARGE, preferType: SheetType.CENTER, showClose: false,
        enableOutsideInteractive: false, onDisappear: () => this.resetKey()
      })
    }
    .title('模型提供商', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .menus([{ value: '添加提供商', icon: $r('app.media.plus_square'), action: () => {
      if (!this.busy) this.edit(LOCAL);
    } }])
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
