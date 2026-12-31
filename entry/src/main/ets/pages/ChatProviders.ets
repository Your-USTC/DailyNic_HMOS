import { chatAccent, onChatAccent, ChatActiveBadge } from '../view/ChatTheme';
import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { chatProviders } from '../utils/ChatProviders';
import BackgroundImage from '../utils/BgImageManager';
import { chatEndpoint, contextLabel, DEFAULT_CONTEXT_TOKENS, Provider, ThinkingMode } from '../utils/ChatProtocol';
import { isBuiltin, UstcKeyUsage } from '../utils/UstcPlatform';
import { UstcUsageCard } from '../view/UstcUsageCard';

@Builder
export function ChatProvidersBuilder(name: string, param?: string) {
  ChatProviders()
}

const EMPTY_PROVIDER: Provider = { id: '', name: '', endpoint: '', model: '', contextTurns: 0, contextTokens: DEFAULT_CONTEXT_TOKENS,
  thinkingMode: ThinkingMode.Unset, multimodal: false };

interface ThinkingOption extends SelectOption {
  mode: ThinkingMode;
}

const THINKING_OPTIONS: ThinkingOption[] = [
  { value: 'DeepSeek · 开启', mode: ThinkingMode.DeepSeekOn },
  { value: 'DeepSeek · 关闭', mode: ThinkingMode.DeepSeekOff },
  { value: '千问 · 开启', mode: ThinkingMode.QwenOn },
  { value: '千问 · 关闭', mode: ThinkingMode.QwenOff },
  { value: 'OpenAI · 开启', mode: ThinkingMode.OpenAIOn },
  { value: 'OpenAI · 关闭', mode: ThinkingMode.OpenAIOff }
];

function thinkingIndex(mode: ThinkingMode): number {
  return THINKING_OPTIONS.findIndex((option: ThinkingOption) => option.mode === mode);
}

@Component
struct ChatProviders {
  private pathStack: NavPathStack = new NavPathStack();
  @State private items: Provider[] = [];
  @State private active: string = '';
  @State private loadFailed: boolean = false;
  @State private busy: boolean = false;
  @State private editing: boolean = false;
  @State private original: Provider = EMPTY_PROVIDER;
  @State private label: string = '';
  @State private address: string = '';
  @State private model: string = '';
  @State private multimodal: boolean = false;
  @State private thinkingMode: ThinkingMode = ThinkingMode.Unset;
  @State private showThinkingHint: boolean = false;
  @State private contextTokens: string = '';
  @State private contextTurns: string = '';
  @State private apiKey: string = '';
  @State private visibleKey: boolean = false;
  @State private authenticating: boolean = false;
  private authenticated: boolean = false;
  private session: number = 0;
  private prefilled: boolean = false;
  @State private error: string = '';
  @State private usage: UstcKeyUsage | undefined = undefined;
  @State private usageLoading: boolean = false;
  @State private usageError: string = '';
  private usageSession: number = 0;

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
      this.loadFailed = false;
      this.items = list.items;
      this.active = list.active?.id ?? '';
      this.loadUsage();
    } catch {
      this.loadFailed = true;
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
      if (item.id && !isBuiltin(item)) {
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
    this.label = item.name;
    this.address = item.endpoint;
    this.model = item.model;
    this.multimodal = item.multimodal;
    this.thinkingMode = item.thinkingMode;
    this.contextTokens = String(item.contextTokens);
    this.contextTurns = item.contextTurns ? String(item.contextTurns) : '';
    this.error = '';
    this.editing = true;
  }

  private resetUsage(): void {
    this.usageSession++;
    this.usage = undefined;
    this.usageLoading = false;
    this.usageError = '';
  }

  private async loadUsage(): Promise<void> {
    const item = this.items.find((provider: Provider) => isBuiltin(provider));
    if (!item) {
      this.resetUsage();
      return;
    }
    const session = ++this.usageSession;
    this.usage = undefined;
    this.usageError = '';
    this.usageLoading = true;
    try {
      const usage = await chatProviders.keyUsage(item);
      if (session === this.usageSession) this.usage = usage;
    } catch (error) {
      if (session === this.usageSession) this.usageError = (error as Error).message || '获取用量失败，请重试';
    } finally {
      if (session === this.usageSession) this.usageLoading = false;
    }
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
    const limit = this.contextTokens.trim();
    const contextTokens = limit ? Number(limit) : DEFAULT_CONTEXT_TOKENS;
    if (!/^\d*$/.test(limit) || !Number.isSafeInteger(contextTokens) || contextTokens < 1) {
      this.error = '最长上下文请填写正整数或留空';
      return;
    }
    const turns = this.contextTurns.trim();
    if (!/^\d*$/.test(turns) || !Number.isSafeInteger(Number(turns))) {
      this.error = '上下文轮数请填写非负整数或留空';
      return;
    }
    if (isBuiltin(this.original)) {
      const builtin: Provider = { id: this.original.id, name: this.original.name, endpoint: this.original.endpoint,
        model: this.original.model, contextTurns: Number(turns), contextTokens, thinkingMode: this.thinkingMode,
        multimodal: this.multimodal };
      this.refresh(() => chatProviders.updateBuiltin(builtin));
      return;
    }
    if (this.thinkingMode === ThinkingMode.Unset) {
      this.error = '请选择思考模式';
      return;
    }
    const item: Provider = { id: this.original.id, name: this.label.trim(),
      endpoint: chatEndpoint(this.address), model: this.model.trim(), contextTurns: Number(turns), contextTokens,
      thinkingMode: this.thinkingMode, multimodal: this.multimodal };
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
      message: '将删除配置和密钥，保留历史对话。' + (item.id === this.active ? '删除后需重新选择提供商才能发送消息。' : ''),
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

  private openUstc(): void {
    if (this.busy) return;
    this.pathStack.pushPath({ name: 'ChatUstcLogin', onPop: () => {
      this.refresh();
    } });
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
        Text(isBuiltin(this.original) ? '内置提供商' : (this.original.id ? '编辑提供商' : '添加提供商'))
          .fontSize(24).fontWeight(FontWeight.Bold).layoutWeight(1).margin({ left: 8 })
        if (this.original.id) {
          this.actionButton($r('app.media.trash_red'), '删除提供商', () => this.remove(this.original))
        }
        this.actionButton($r('app.media.close'), '取消', () => {
          this.editing = false;
        })
        this.actionButton(this.original.id ? $r('app.media.save') : $r('app.media.checkmark'),
          '保存提供商', () => this.save(),
          () => isBuiltin(this.original) || (!!this.label.trim() && !!this.address.trim() && !!this.model.trim() && !!this.apiKey.trim()))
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
        if (isBuiltin(this.original)) {
          Text('名称')
          Text(this.original.name)
          Text('接口地址（OpenAI 兼容）')
          Text(this.original.endpoint)
          Text('模型 ID')
          Text(this.original.model)
          Text('内置提供商的名称、接口地址、模型和 API Key 由平台登录自动写入，不能手动修改。')
            .fontSize(13).fontColor($r('app.color.transparent_text'))
        } else {
          Text('名称')
          TextInput({ text: this.label, placeholder: '例如 DeepSeek' }).maxLength(40)
            .onChange((value: string) => this.label = value)
          Text('接口地址（OpenAI 兼容）')
          TextInput({ text: this.address, placeholder: 'https://api.example.com/v1/chat/completions' })
            .onChange((value: string) => {
              this.address = value;
              if (this.prefilled && chatEndpoint(value) !== this.original.endpoint) {
                this.resetKey();
                this.error = '更改地址后请重新输入 API Key';
              }
            })
          Text('模型 ID')
          TextInput({ text: this.model, placeholder: '填写提供商指定的模型 ID' })
            .onChange((value: string) => this.model = value)
        }
        Row() {
          Text('多模态（图片输入）').layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.multimodal })
            .selectedColor(chatAccent())
            .onChange((value: boolean) => this.multimodal = value)
        }.width('100%')
        Text('开启后，当前消息及上下文中的图片会发送给此模型。请确认接口支持 image_url。')
          .fontSize(13).fontColor($r('app.color.transparent_text'))
        Row({ space: 6 }) {
          Text('思考模式')
          Image($r('app.media.info_circle'))
            .width(20).height(20).draggable(false)
            .responseRegion({ x: -6, y: -10, width: 40, height: 40 })
            .accessibilityText('查看思考模式的参数区别')
            .onClick(() => this.showThinkingHint = !this.showThinkingHint)
            .bindPopup(this.showThinkingHint, {
              message: '请按接口支持的参数选择。\nDeepSeek 用 thinking.type 控制开关，开启传 "enabled"，关闭传 "disabled"。\n千问用 enable_thinking 控制开关，开启传 true，关闭传 false。\nOpenAI 用 reasoning_effort 调节推理强度，开启传 "medium"（中等），关闭传 "none"。',
              placement: Placement.Top,
              onStateChange: (status) => {
                this.showThinkingHint = status.isVisible;
              }
            })
        }
        Select(THINKING_OPTIONS)
          .selected(thinkingIndex(this.thinkingMode))
          .value(THINKING_OPTIONS[thinkingIndex(this.thinkingMode)]?.value ?? '请选择思考模式')
          .onSelect((index: number) => {
            this.thinkingMode = THINKING_OPTIONS[index].mode;
            this.error = '';
          })
        Text('最长上下文（Token）')
        TextInput({ text: this.contextTokens, placeholder: '默认 100,000' })
          .type(InputType.Number)
          .onChange((value: string) => this.contextTokens = value)
        Text('优先按 API 返回的输入用量校准，新增内容在本地估算。请为模型回复预留空间。')
          .fontSize(13).fontColor($r('app.color.transparent_text'))
        Text('历史问答轮数')
        TextInput({ text: this.contextTurns, placeholder: '默认携带完整对话历史' })
          .type(InputType.Number)
          .onChange((value: string) => this.contextTurns = value)
        Text('留空或填 0 发送全部历史。填写正整数只发送最近相应轮数，每轮包含一次提问和回答。')
          .fontSize(13).fontColor($r('app.color.transparent_text'))
        if (!isBuiltin(this.original)) {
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
      Row({ space: 6 }) {
        Column() {
          Text(item.name + (isBuiltin(item) ? '（学校）' : '')).fontSize(17).fontWeight(FontWeight.Medium)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ bottom: 3 })
          Text(item.model + (item.multimodal ? '，多模态' : '') + '，' + item.contextTokens + ' Token，' + contextLabel(item.contextTurns))
            .fontSize(14).fontColor($r('app.color.transparent_text'))
          Text('思考模式：' + (THINKING_OPTIONS[thinkingIndex(item.thinkingMode)]?.value ?? '未设置'))
            .fontSize(14).fontColor($r('app.color.transparent_text'))
          Text(item.endpoint).fontSize(12).fontColor($r('app.color.transparent_text'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      if (item.id === this.active) {
        Column({ space: 6 }) {
          this.actionButton($r('app.media.edit'), '编辑' + item.name, () => this.edit(item))
          ChatActiveBadge()
        }
        .alignItems(HorizontalAlign.End)
      } else {
        this.actionButton($r('app.media.edit'), '编辑' + item.name, () => this.edit(item))
      }
    }
    .width('100%')
    .padding(item.id === this.active ? 13 : 16)
    .borderRadius(20)
    .borderColor(item.id === this.active ? BackgroundImage.accentForegroundColor : undefined)
    .borderWidth(item.id === this.active ? 3 : undefined)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .clip(true)
    .onClick(() => this.selectProvider(item))
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 8 }) {
          Row() {
            Column() {
              Text('前往 USTC 大模型公共服务平台').fontSize(17).fontWeight(FontWeight.Medium).width('100%')
              Text('登录 llm.ustc.edu.cn，自动获取 API Key 和这把 Key 可用的对话模型，即可使用学校提供的模型，每天一亿 tokens。需要校园网环境，或者连接 iWAN（如果你在非校园网环境打开此页面，会显示教程）。')
                .fontSize(13).fontColor($r('app.color.transparent_text')).width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Image($r('app.media.right_arrow')).height(36)
          }
          .padding(16)
          .borderRadius(20)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .onClick(() => this.openUstc())

          if (this.items.some((item: Provider) => isBuiltin(item))) {
            UstcUsageCard({ usage: this.usage, loading: this.usageLoading, error: this.usageError,
              onRefresh: () => { this.loadUsage(); } })
          }
          ForEach(this.items, (item: Provider) => {
            this.providerRow(item)
          }, (item: Provider) => JSON.stringify(item))
          if (this.loadFailed && !this.busy) {
            Button('重新加载').backgroundColor(chatAccent()).fontColor(onChatAccent())
              .onClick(() => this.refresh())
          } else if (!this.items.length && !this.busy) {
            Button('添加提供商').backgroundColor(chatAccent()).fontColor(onChatAccent())
              .onClick(() => this.edit(EMPTY_PROVIDER))
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: 8, left: 12, right: 12, bottom: 24 })
      }.height('100%').width('100%').align(Alignment.Top).enabled(!this.busy)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .bindSheet($$this.editing, this.editorSheet(), {
        height: SheetSize.LARGE, preferType: SheetType.CENTER, showClose: false,
        enableOutsideInteractive: false, onDisappear: () => {
          this.showThinkingHint = false;
          this.resetKey();
        }
      })
    }
    .title({ main: '模型提供商', sub: '点按提供商即可切换，对所有对话生效' }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .menus([{ value: '添加提供商', icon: $r('app.media.plus_square'), action: () => {
      if (!this.busy) this.edit(EMPTY_PROVIDER);
    } }])
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
