import { KeyCode } from '@kit.InputKit';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import { chatAccent, chatInk, onChatAccent } from '../view/ChatTheme';
import { enabledTools } from '../ai_tools/Registry';
import { discardFiles, FILE_LIMIT, importFiles, pickFiles } from '../utils/ChatFiles';
import ImageViewer, { ImageViewerController } from '../view/ImageViewer';
import { ChatImage, discardImages, IMAGE_LIMIT, imageUri, importImages, pickImages } from '../utils/ChatImages';
import { unifiedDataChannel, uniformDataStruct, uniformTypeDescriptor } from '@kit.ArkData';
import { fileUri } from '@kit.CoreFileKit';
import { formulaIcons } from '../utils/FormulaIcons';
import RenameDialog from '../view/RenameDialog';
import UnifiedPreferences, { CHAT_AUTO_TITLE_KEY, CHAT_SEND_ON_ENTER_KEY } from '../utils/UnifyPreference';
import { ChatGeneration, chatProviders, historyTokens } from '../utils/ChatProviders';
import { ChatReply, draftTokens, HistoryUsage, Provider, summarizedCount, withFiles } from '../utils/ChatProtocol';
import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { FrameCallback } from '@kit.ArkUI';
import { hostContext } from '../constants/BasicConstants';
import { aiChatStore, CHAT_CHANGED, ChatFile, ChatTurn, DEFAULT_PERSONA, Persona, SavedTurn } from '../utils/AIChatStore';
import {
  FORMAT_SECTION, FORMULA_SECTIONS, formulaAt, FormulaKey, FormulaRange, FormulaSection, insertFormula, shiftFields
} from '../utils/ChatFormula';
import { isBuiltin, UstcKeyUsage } from '../utils/UstcPlatform';
import { UstcUsageCard } from '../view/UstcUsageCard';

@Builder
export function AIChatBuilder(name: string, param?: string) {
  AIChat({ chatId: param ?? '' })
}

const KEY_HEIGHT = 46;
const KEY_GAP = 6;
const GRID_HEIGHT = KEY_HEIGHT * 2.6 + KEY_GAP * 2;

// Keep document contents out of the WebView.
function displayTurn(turn: SavedTurn): SavedTurn {
  return {
    retry: turn.retry,
    seq: turn.seq, question: turn.question, answer: turn.answer, reasoning: turn.reasoning, steps: turn.steps,
    nickname: turn.nickname, avatar: turn.avatar, images: turn.images,
    files: turn.files?.map((file: ChatFile): ChatFile => {
      return { name: file.name, text: '' };
    })
  };
}

class SelectionFrame extends FrameCallback {
  private apply: () => void;

  constructor(apply: () => void) {
    super();
    this.apply = apply;
  }

  onIdle(): void {
    this.apply();
  }
}

class ChatActions {
  private handle: (action: string, seq: number) => void;

  constructor(handle: (action: string, seq: number) => void) {
    this.handle = handle;
  }

  perform(action: string, seq: number): void {
    this.handle(action, seq);
  }
}

@Component
struct AIChat {
  @State private draft: string = '';
  @State private sendOnEnter: boolean = false;
  @State private attachments: ChatImage[] = [];
  @State @Watch('refreshHistoryTokens') private files: ChatFile[] = [];
  @State private picking: boolean = false;
  @State private showViewer: boolean = false;
  private viewerController: ImageViewerController = new ImageViewerController();
  private viewerUris: string[] = [];
  private viewerIndex: number = 0;
  private draftVersion: number = 0;
  private disposed: boolean = false;

  private async dropFiles(event: DragEvent): Promise<void> {
    if (this.picking || this.saving || this.loading || this.loadFailed || this.disposed) {
      event.setResult(DragResult.DRAG_FAILED);
      return;
    }
    const version = this.draftVersion;
    this.picking = true;
    let files: ChatFile[] = [];
    let images: ChatImage[] = [];
    try {
      const documents: string[] = [];
      const photos: string[] = [];
      const types = uniformTypeDescriptor.UniformDataType;
      for (const record of event.getData().getRecords()) {
        let uri = '';
        if (record.getTypes().includes(types.FILE_URI)) {
          const value = record.getEntry(types.FILE_URI);
          uri = typeof value === 'string' ? value : (value as uniformDataStruct.FileUri)?.oriUri;
        } else if (record instanceof unifiedDataChannel.Image) {
          uri = record.imageUri;
        } else if (record instanceof unifiedDataChannel.File) {
          uri = record.uri;
        } else if (record.getType() === types.FILE || record.getType() === types.IMAGE) {
          const value = record.getValue();
          if (typeof value === 'string') uri = value;
        } else if (record.getType() === types.PLAIN_TEXT || record.getType() === types.HTML ||
          record.getType() === types.HYPERLINK) {
          continue;
        }
        if (!uri?.startsWith('file://')) throw new Error('请从文件管理器或图库拖入文件');
        if (record.getType() === types.IMAGE ||
          /\.(jpe?g|png|webp|heic|heif|bmp|gif)$/i.test(new fileUri.FileUri(uri).name)) {
          photos.push(uri);
        } else {
          documents.push(uri);
        }
      }
      if (!documents.length && !photos.length) return;
      if (photos.length && !this.provider?.multimodal) throw new Error('当前模型不支持图片');
      if (photos.length + this.attachments.length > IMAGE_LIMIT) throw new Error(`每条消息最多添加 ${IMAGE_LIMIT} 张图片`);
      files = await importFiles(documents, this.files);
      images = await importImages(photos);
      if (version !== this.draftVersion || this.disposed) return;
      if (files.length) this.files = this.files.concat(files);
      if (images.length) this.attachments = this.attachments.concat(images);
      files = [];
      images = [];
    } catch (error) {
      if (!this.disposed && version === this.draftVersion) {
        const message = (error as Error).message;
        this.getUIContext().getPromptAction().showToast({
          message: /^[\u4e00-\u9fa5]/.test(message) ? message : '文件读取失败，请尝试手动添加'
        });
      }
    } finally {
      discardFiles(files);
      discardImages(images);
      this.picking = false;
    }
  }

  private async chooseFiles(): Promise<void> {
    if (this.picking || this.saving || this.files.length >= FILE_LIMIT) return;
    const version = this.draftVersion;
    this.picking = true;
    try {
      const items = await pickFiles(this.files);
      if (version === this.draftVersion && !this.disposed) this.files = this.files.concat(items);
      else discardFiles(items);
    } catch (error) {
      if (!this.disposed && version === this.draftVersion) {
        const message = (error as Error).message;
        this.getUIContext().getPromptAction().showToast({
          message: /^[\u4e00-\u9fa5]/.test(message) ? message : '读取失败，请选择文字版 PDF 或 UTF-8 文本'
        });
      }
    } finally {
      this.picking = false;
    }
  }

  private async chooseImages(): Promise<void> {
    if (this.picking || this.saving || !this.provider?.multimodal || this.attachments.length >= IMAGE_LIMIT) return;
    const version = this.draftVersion;
    this.picking = true;
    try {
      const items = await pickImages(IMAGE_LIMIT - this.attachments.length);
      if (version === this.draftVersion && !this.disposed) this.attachments = this.attachments.concat(items);
      else discardImages(items);
    } catch {
      if (!this.disposed) this.getUIContext().getPromptAction().showToast({ message: '无法添加图片，请重新选择' });
    } finally {
      this.picking = false;
    }
  }

  private previewImages(items: ChatImage[], index: number): void {
    if (!Number.isInteger(index) || index < 0 || index >= items.length) return;
    this.viewerUris = items.map((item: ChatImage) => imageUri(item));
    this.viewerIndex = index;
    this.showViewer = true;
  }

  @Builder
  imageViewer() {
    Stack() {
      ImageViewer({
        controller: this.viewerController,
        uris: this.viewerUris, startIndex: this.viewerIndex, onClose: () => {
          this.showViewer = false;
        }
      })
    }
    .width('100%').height('100%')
  }

  @Builder
  attachmentBar() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.files, (item: ChatFile, index: number) => {
          Row({ space: 4 }) {
            Column({ space: 3 }) {
              Text(item.name).fontSize(14).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(item.pdfId ? 'PDF' : item.text.length + ' 字符').fontSize(12).fontColor($r('app.color.transparent_text'))
            }.width(124).alignItems(HorizontalAlign.Start)
            Button('×', { type: ButtonType.Circle }).width(26).height(26).padding(0)
              .backgroundColor('#99000000').fontColor(Color.White).accessibilityText('移除 ' + item.name)
              .onClick(() => {
                discardFiles([item]);
                this.files = this.files.filter((file: ChatFile, i: number) => i !== index);
              })
          }.padding(10).borderRadius(12).backgroundColor($r('app.color.press_background'))
        }, (item: ChatFile, index: number) => index + ':' + item.name + ':' + item.text.length)
        ForEach(this.attachments, (item: ChatImage, index: number) => {
          Stack({ alignContent: Alignment.TopEnd }) {
            Image(imageUri(item)).width(68).height(68).borderRadius(12).objectFit(ImageFit.Cover)
              .onClick(() => this.previewImages(this.attachments, index))
            Button('×', { type: ButtonType.Circle }).width(26).height(26).padding(0)
              .backgroundColor('#99000000').fontColor(Color.White).accessibilityText('移除图片')
              .onClick(() => {
                this.attachments = this.attachments.filter((other: ChatImage) => other.id !== item.id);
                discardImages([item]);
              })
          }
        }, (item: ChatImage, index: number) => item.id + ':' + index)
      }
    }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
    if (this.attachments.length && this.providerReady && !this.provider?.multimodal) {
      Text('请切换到多模态模型或移除图片').fontSize(13).fontColor($r('app.color.red'))
    }
  }
  @Builder
  attachMenu() {
    Menu() {
      MenuItem({ content: '可直接将图片或文件\n拖动到页面中以导入' })
        .contentFont({ size: 14 })
        .hitTestBehavior(HitTestMode.None)
      if (this.provider?.multimodal) {
        MenuItem({ content: '相册/拍照' })
          .enabled(this.attachments.length < IMAGE_LIMIT)
          .onClick(() => this.chooseImages())
      }
      MenuItem({ content: '文件' })
        .enabled(this.files.length < FILE_LIMIT)
        .onClick(() => this.chooseFiles())
    }
  }

  @State private formulaMode: boolean = false;
  @State private sectionIndex: number = 0;
  @State private hintText: string = '';
  @State private fields: FormulaRange[] = [];
  private pendingSelection?: FormulaRange;
  private editing: boolean = false;
  @State private icons: string[] = [];
  @State private iconsLoading: boolean = false;
  private iconRequest: number = 0;
  private keyScroller: Scroller = new Scroller();
  @State private selectionStart: number = 0;
  @State private selectionEnd: number = 0;
  chatId: string = '';
  @State private chatTitle: string = '';
  private titleRequest: number = 0;
  private renameController?: CustomDialogController;
  @State @Watch('refreshHistoryTokens') private messages: SavedTurn[] = [];
  private avatars: Record<string, string> = {};
  @State @Watch('refreshHistoryTokens') private personas: Persona[] = [DEFAULT_PERSONA];
  @State private personasReady: boolean = false;
  @State @Watch('refreshHistoryTokens') private provider: Provider | undefined = undefined;
  @State private providerReady: boolean = false;
  @State private contextSheet: boolean = false;
  @State private usage: UstcKeyUsage | undefined = undefined;
  @State private usageLoading: boolean = false;
  @State private usageError: string = '';
  private usageSession: number = 0;
  @State private asking: boolean = false;
  @State private compressing: boolean = false;
  private generation?: ChatGeneration;
  private pendingTurn?: SavedTurn;
  private pathStack: NavPathStack = new NavPathStack();
  @State private loading: boolean = false;
  @State private loadFailed: boolean = false;
  @State private saving: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private ready: boolean = false;
  @State private renderFailed: boolean = false;
  private actions: ChatActions = new ChatActions((action: string, seq: number) => {
    if (action.startsWith('preview:')) {
      const target = seq === -1 ? this.pendingTurn : this.messages.find((item: SavedTurn) => item.seq === seq);
      if (target?.images) this.previewImages(target.images, Number(action.slice(8)));
      return;
    }
    if (this.saving || this.loading || this.formulaMode || !this.ready) return;
    const turn = this.messages.find((item: SavedTurn) => item.seq === seq);
    if (!turn) return;
    const id = this.chatId;
    if (action === 'copyQuestion' || action === 'copyAnswer') {
      this.copyText(action === 'copyQuestion' ? turn.question : turn.answer);
    } else if (action === 'branch') {
      this.createBranch(id, seq);
    } else if (action === 'regenerate' || action === 'retry') {
      this.regenerate(id, seq, action === 'retry');
    } else if (action === 'delete') {
      this.getUIContext().showAlertDialog({
        title: '删除这轮对话？',
        message: '此问题和对应的回答将从当前对话中删除，无法恢复。其他轮次和已有分支不受影响。',
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: {
          value: '删除', fontColor: $r('app.color.red'),
          action: () => this.deleteTurn(id, seq)
        }
      });
    }
  });

  private async copyText(text: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      this.getUIContext().getPromptAction().showToast({ message: '已复制' });
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '复制失败，请重试' });
    }
  }

  private async createBranch(id: string, seq: number): Promise<void> {
    this.saving = true;
    try {
      const branch = await aiChatStore.branch(id, seq);
      if (id !== this.chatId) return;
      this.chatId = branch.id;
      this.chatTitle = '';
      this.refreshTitle();
      this.messages = branch.turns;
      this.render(this.messages, true);
      this.getUIContext().getPromptAction().showToast({ message: '已切换到新分支，原对话保留在历史记录中' });
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '创建分支失败，请重试' });
    } finally {
      this.saving = false;
    }
  }

  private clearSummaryFrom(seq: number): void {
    const boundary = this.messages[summarizedCount(this.messages) - 1];
    if (boundary && boundary.seq >= seq) boundary.contextSummary = '';
  }

  @State private historyUsage: HistoryUsage = { tokens: 0 };

  private refreshHistoryTokens(): void {
    this.historyUsage = this.provider ? historyTokens(this.provider, this.personas[0].prompt, this.messages,
      enabledTools(), this.files) : { tokens: 0 };
  }

  private usedTokens(): number {
    return this.historyUsage.tokens + draftTokens(withFiles(this.draft.trim(), this.files), this.attachments.length);
  }

  private openContext(): void {
    this.contextSheet = true;
    if (this.provider && isBuiltin(this.provider)) this.loadUsage();
    else this.resetUsage();
  }

  private resetUsage(): void {
    this.usageSession++;
    this.usage = undefined;
    this.usageLoading = false;
    this.usageError = '';
  }

  private async loadUsage(): Promise<void> {
    const provider = this.provider;
    if (!provider || !isBuiltin(provider)) return;
    const session = ++this.usageSession;
    this.usage = undefined;
    this.usageError = '';
    this.usageLoading = true;
    try {
      const usage = await chatProviders.keyUsage(provider);
      if (session === this.usageSession) this.usage = usage;
    } catch (error) {
      if (session === this.usageSession) this.usageError = (error as Error).message || '获取用量失败，请重试';
    } finally {
      if (session === this.usageSession) this.usageLoading = false;
    }
  }

  private contextUsedLine(): string {
    const limit = this.provider?.contextTokens;
    if (!limit) return '请先选择模型提供商';
    return `预计已用 ${this.usedTokens().toLocaleString()} / ${limit.toLocaleString()} Token`;
  }

  private contextRemainLine(): string {
    const limit = this.provider?.contextTokens;
    if (!limit) return '';
    const used = this.usedTokens();
    return used > limit ? `超出 ${(used - limit).toLocaleString()} Token，请压缩或缩短输入` :
      `剩余 ${(limit - used).toLocaleString()} Token`;
  }

  private contextHint(): string {
    return this.historyUsage.reported ?
      `上轮 API 返回的输入用量为 ${this.historyUsage.reported.toLocaleString()} Token。上轮回答和新增输入按本地估算。` :
      '当前按人设、历史、输入和工具定义在本地估算，每张图片按 1,024 Token 计。';
  }

  private canCompressContext(): boolean {
    return !!this.provider && this.messages.length > summarizedCount(this.messages) + 1;
  }

  private requestCompression(compress: boolean): void {
    this.contextSheet = false;
    this.confirmCompression(compress);
  }

  @Builder
  contextSheetContent() {
    Column({ space: 12 }) {
      Row({ space: 5 }) {
        Text('上下文用量').fontSize(24).fontWeight(FontWeight.Bold).layoutWeight(1).margin({ left: 8 })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.close')).width(24).height(24).draggable(false)
        }
        .width(42)
        .height(42)
        .accessibilityText('关闭')
        .onClick(() => this.contextSheet = false)
      }
      .width('100%')
      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 8 }) {
            Text(this.contextUsedLine()).fontSize(15).fontWeight(FontWeight.Medium)
            Progress({ value: Math.min(this.usedTokens(), this.provider?.contextTokens ?? 0),
              total: this.provider?.contextTokens ?? 1, type: ProgressType.Linear })
              .width('100%')
              .color(this.usedTokens() >= (this.provider?.contextTokens ?? Infinity) ? $r('app.color.red') : chatAccent())
            if (this.contextRemainLine()) {
              Text(this.contextRemainLine()).fontSize(14).fontColor($r('app.color.normal_text'))
            }
            Text(this.contextHint()).fontSize(13).fontColor($r('app.color.transparent_text'))
            if (summarizedCount(this.messages)) {
              Text(`已压缩前 ${summarizedCount(this.messages)} 轮问答。`)
                .fontSize(13).fontColor($r('app.color.transparent_text'))
            }
            if (!this.canCompressContext()) {
              Column({ space: 8 }) {
                Image($r('app.media.thinking'))
                  .width(100).height(100)
                  .objectFit(ImageFit.Contain)
                  .interpolation(ImageInterpolation.Medium)
                  .draggable(false)
                Text('压缩会保留最近一轮，暂无更多问答可压缩。')
                  .fontSize(13).fontColor($r('app.color.transparent_text'))
                  .textAlign(TextAlign.Center)
              }
              .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(16)
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .clip(true)
          if (this.provider && isBuiltin(this.provider)) {
            UstcUsageCard({ usage: this.usage, loading: this.usageLoading, error: this.usageError,
              onRefresh: () => { this.loadUsage(); } })
          }
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      if (summarizedCount(this.messages)) {
        Row({ space: 12 }) {
          Button('取消压缩')
            .buttonStyle(ButtonStyleMode.NORMAL)
            .layoutWeight(1)
            .onClick(() => this.requestCompression(false))
          Button('继续压缩')
            .layoutWeight(1)
            .backgroundColor(chatAccent())
            .fontColor(onChatAccent())
            .onClick(() => this.requestCompression(true))
        }
        .width('100%')
      } else {
        Button('压缩上下文')
          .width('100%')
          .enabled(this.canCompressContext())
          .backgroundColor(chatAccent())
          .fontColor(onChatAccent())
          .onClick(() => this.requestCompression(true))
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: 16, left: 16, right: 16, bottom: 24 })
  }

  @Builder
  contextButton() {
    Button({ type: ButtonType.Circle }) {
      if (this.compressing) {
        LoadingProgress().width(22).height(22).color(chatInk())
      } else {
        Progress({ value: Math.min(this.usedTokens(), this.provider?.contextTokens ?? 0),
          total: this.provider?.contextTokens ?? 1, type: ProgressType.Ring })
          .width(23).height(23).style({ strokeWidth: 3 })
          .color(this.usedTokens() >= (this.provider?.contextTokens ?? Infinity) ? $r('app.color.red') : chatAccent())
      }
    }
      .width(40).height(40).padding(0)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.compressing ? '正在压缩上下文' : `上下文预计已用 ${this.usedTokens()} Token`)
      .focusOnTouch(false)
      .enabled(!this.saving && !this.picking)
      .onClick(() => this.openContext())
  }

  private confirmCompression(compress: boolean): void {
    const id = this.chatId;
    if (!compress) {
      this.getUIContext().showAlertDialog({
        title: '取消上下文压缩？',
        message: '取消后将清除摘要，后续对话会按模型提供商设置的上下文轮数使用原始记录。',
        primaryButton: { value: '保持压缩', action: () => {} },
        secondaryButton: { value: '取消压缩', action: () => this.changeSummary(id, false) }
      });
      return;
    }
    const count = this.messages.length - 1;
    this.getUIContext().showAlertDialog({
      title: '压缩上下文？',
      message: `将前 ${count} 轮中的已有摘要、未压缩的文字和文件名发送给「${this.provider?.name}」生成摘要，` +
        '可能产生多次模型调用费用。最近一轮保留原文。压缩部分的图片和文件将不再随对话提供给模型，历史记录仍可查看。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '压缩', action: () => this.changeSummary(id, true) }
    });
  }

  private async changeSummary(id: string, compress: boolean): Promise<void> {
    const provider = this.provider;
    const through = this.messages.length - 1;
    if (this.saving || id !== this.chatId || (compress && (!provider || through <= summarizedCount(this.messages)))) return;
    this.saving = true;
    const generation = new ChatGeneration();
    this.generation = generation;
    try {
      let summary = '';
      if (compress && provider) {
        this.compressing = true;
        this.asking = true;
        summary = await chatProviders.compress(provider, this.messages.slice(0, through), generation);
        if (generation.cancelled || id !== this.chatId || this.disposed) return;
        this.asking = false;
      }
      const seq = compress ? this.messages[through - 1].seq : 0;
      await aiChatStore.setContextSummary(id, seq, summary);
      if (id !== this.chatId) return;
      this.clearSummaryFrom(0);
      if (compress) this.messages[through - 1].contextSummary = summary;
      this.messages = this.messages.slice();
      this.getUIContext().getPromptAction().showToast({ message: compress ? `已压缩前 ${through} 轮问答` : '已取消压缩' });
    } catch (error) {
      if (id === this.chatId && !this.disposed) {
        this.getUIContext().getPromptAction().showToast({ message: this.asking ? (error as Error).message : '摘要保存失败' });
      }
    } finally {
      if (this.disposed) this.discardDraftAttachments();
      this.generation = undefined;
      this.compressing = false;
      this.asking = false;
      this.saving = false;
    }
  }

  private async deleteTurn(id: string, seq: number): Promise<void> {
    if (id !== this.chatId || this.saving) return;
    this.saving = true;
    try {
      await aiChatStore.removeTurn(id, seq);
      if (id !== this.chatId) return;
      this.clearSummaryFrom(seq);
      this.messages = this.messages.filter((item: SavedTurn) => item.seq !== seq);
      this.controller.runJavaScript(`window.removeTurn(${seq})`).catch(() => this.renderFailed = true);
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '删除失败，请重试' });
    } finally {
      this.saving = false;
    }
  }

  private async regenerate(id: string, seq: number, retry: boolean): Promise<void> {
    const index = this.messages.findIndex((item: SavedTurn) => item.seq === seq);
    const turn = this.messages[index];
    const provider = this.provider;
    if (!turn || !provider || !this.personasReady) return;
    const persona = this.personas[0];
    this.saving = true;
    this.asking = true;
    const generation = new ChatGeneration();
    this.generation = generation;
    try {
      this.controller.runJavaScript(`window.startRegenerate(${seq}, ${JSON.stringify(persona.nickname)}, ` +
        `${JSON.stringify(persona.avatar)})`).catch(() => this.renderFailed = true);
      const resume = retry ? await aiChatStore.retryData(id, seq) : '';
      if (id !== this.chatId || generation.cancelled) return;
      const reply = await chatProviders.ask(provider, persona.prompt, this.messages.slice(0, index),
        turn.question, generation, (part: ChatReply) => {
          if (id !== this.chatId) return;
          this.controller.runJavaScript(`window.updateReply(${JSON.stringify(part)})`).catch(() => this.renderFailed = true);
        }, turn.images, enabledTools(), turn.files, resume);
      if (id !== this.chatId || !reply || (generation.interruption && !generation.checkpoint)) return;
      if (generation.interruption && !generation.cancelled) {
        this.getUIContext().getPromptAction().showToast({ message: generation.interruption });
      }
      this.asking = false;
      const data = generation.interruption ? generation.retryData() : '';
      if (generation.interruption && !reply.answer && !reply.reasoning && !reply.steps?.length && data === 'start') return;
      const updated: SavedTurn = {
        promptTokens: generation.promptTokens, contextKey: generation.contextKey,
        seq: turn.seq, question: turn.question, images: turn.images, files: turn.files, answer: reply.answer,
        retry: data && data !== 'start' ? 'tools' : data,
        steps: reply.steps, reasoning: reply.reasoning, nickname: persona.nickname, avatar: persona.avatarId
      };
      await aiChatStore.updateAnswer(id, updated, data);
      if (id !== this.chatId) return;
      if (persona.avatarId) this.avatars[persona.avatarId] = persona.avatar;
      this.clearSummaryFrom(seq);
      this.messages.splice(index, 1, updated);
    } catch (error) {
      if (id === this.chatId) this.getUIContext().getPromptAction().showToast({ message: (error as Error).message });
    } finally {
      if (this.disposed) this.discardDraftAttachments();
      const current = this.messages[index];
      if (id === this.chatId && this.ready && current) {
        this.controller.runJavaScript(`window.renderTurn(${JSON.stringify(displayTurn(current))}, ` +
          `${JSON.stringify(this.avatars[current.avatar] || '')})`).catch(() => this.renderFailed = true);
      }
      this.generation = undefined;
      this.asking = false;
      this.saving = false;
    }
  }

  private async refreshTitle(): Promise<void> {
    const id = this.chatId;
    const request = ++this.titleRequest;
    try {
      const title = await aiChatStore.getTitle(id);
      if (id === this.chatId && request === this.titleRequest) this.chatTitle = title;
    } catch {
      if (id === this.chatId && request === this.titleRequest) {
        this.getUIContext().getPromptAction().showToast({ message: '读取对话标题失败' });
      }
    }
  }

  private openRenameDialog(): void {
    const id = this.chatId;
    this.renameController = new CustomDialogController({
      builder: RenameDialog({
        name: this.chatTitle,
        message: '让我看看…你们在聊什么？',
        onConfirm: (name: string) => {
          if (id !== this.chatId) return;
          const title = name.trim();
          if (!title) {
            this.getUIContext().getPromptAction().showToast({ message: '对话标题不能为空' });
          } else if (!id) {
            this.chatTitle = title;
          } else {
            aiChatStore.rename(id, title).catch(() => {
              this.getUIContext().getPromptAction().showToast({ message: '修改标题失败，请重试' });
            });
          }
        }
      }),
      gridCount: 4
    });
    this.renameController.open();
  }

  private onChanged = (deletedId: string, titleId?: string): void => {
    if (deletedId && deletedId === this.chatId) {
      this.newChat(false);
    } else if (titleId && titleId === this.chatId) {
      this.refreshTitle();
    }
  };

  aboutToAppear(): void {
    this.disposed = false;
    hostContext().eventHub.on(CHAT_CHANGED, this.onChanged);
    if (this.chatId) {
      this.restore();
    }
  }

  aboutToDisappear(): void {
    this.disposed = true;
    if (this.compressing) this.generation?.stop();
    if (!this.generation) this.discardDraftAttachments();
    this.ready = false;
    this.iconRequest++;
    this.pendingSelection = undefined;
    hostContext().eventHub.off(CHAT_CHANGED, this.onChanged);
  }

  private newChat(clearDraft: boolean = true): void {
    this.pendingTurn = undefined;
    this.chatId = '';
    this.chatTitle = '';
    this.loading = false;
    this.loadFailed = false;
    this.messages = [];
    this.avatars = {};
    this.render([], true);
    if (clearDraft) this.clearInput();
  }

  private async restore(): Promise<void> {
    const id = this.chatId;
    this.refreshTitle();
    this.loading = true;
    this.loadFailed = false;
    try {
      const chat = await aiChatStore.load(id);
      if (id !== this.chatId) return;
      this.avatars = chat.avatars;
      this.messages = chat.turns;
      this.render(chat.turns, true);
    } catch {
      if (id === this.chatId) this.loadFailed = true;
    } finally {
      this.loading = false;
    }
  }

  private render(turns: SavedTurn[], reset: boolean): void {
    if (!this.ready) {
      return;
    }
    const images: Record<string, string> = {};
    turns.forEach((turn: SavedTurn) => {
      if (turn.avatar && this.avatars[turn.avatar]) images[turn.avatar] = this.avatars[turn.avatar];
    });
    this.controller.runJavaScript(`window.renderChat(${JSON.stringify(turns.map(displayTurn))}, ${reset}, ${JSON.stringify(images)})`)
      .catch(() => {
        this.renderFailed = true;
      });
  }

  private input: TextAreaController = new TextAreaController();

  private discardDraftAttachments(): void {
    discardImages(this.attachments);
    discardFiles(this.files);
  }

  private clearInput(): void {
    this.draftVersion++;
    this.discardDraftAttachments();
    this.attachments = [];
    this.files = [];
    this.draft = '';
    this.selectionStart = this.selectionEnd = 0;
    if (this.formulaMode) this.toggleFormula();
    this.input.stopEditing();
  }

  private preview(): void {
    if (!this.ready) return;
    const value = this.formulaMode ? JSON.stringify(this.draft) : 'null';
    this.controller.runJavaScript(`window.previewDraft(${value})`)
      .catch(() => this.renderFailed = true);
  }

  private toggleFormula(): void {
    this.formulaMode = !this.formulaMode;
    if (this.formulaMode) {
      this.loadIcons();
    } else {
      this.iconRequest++;
      this.hintText = '';
      this.fields = [];
      this.pendingSelection = undefined;
    }
    this.preview();
  }

  private selectSection(index: number): void {
    this.keyScroller.scrollEdge(Edge.Top);
    this.sectionIndex = index;
    this.loadIcons();
    this.hintText = '';
  }

  private activeSection(): FormulaSection {
    return FORMULA_SECTIONS[this.sectionIndex];
  }

  private addFormula(key: FormulaKey): void {
    const edit = insertFormula(this.draft, this.selectionStart, this.selectionEnd, key.tex, key.markdown);
    this.fields = edit.remaining.concat(shiftFields(this.draft, edit.text, this.fields));
    this.draft = edit.text;
    this.hintText = key.hint;
    this.preview();
    this.selectRange(edit.start, edit.end);
  }

  private advanceFormula(): void {
    const next = this.fields.shift();
    if (next) {
      this.selectRange(next.start, next.end);
      return;
    }
    const formula = formulaAt(this.draft, this.selectionStart, this.selectionEnd);
    if (formula) {
      this.selectRange(formula.after, formula.after);
      this.hintText = '';
    }
  }

  private selectRange(start: number, end: number): void {
    this.selectionStart = start;
    this.selectionEnd = end;
    this.pendingSelection = { start, end };
    if (this.editing) {
      this.applySelectionAfterLayout();
    } else {
      this.getUIContext().getFocusController().requestFocus('chatDraft');
    }
  }

  private applySelectionAfterLayout(): void {
    const range = this.pendingSelection;
    if (!range) return;
    // Wait until the focused TextArea has laid out the new draft.
    this.getUIContext().postFrameCallback(new SelectionFrame(() => {
      if (this.editing && this.pendingSelection === range) {
        this.pendingSelection = undefined;
        this.input.setTextSelection(range.start, range.end, { menuPolicy: MenuPolicy.HIDE });
      }
    }));
  }

  private async loadPersonas(): Promise<void> {
    this.personasReady = false;
    try {
      this.personas = await aiChatStore.personas();
      this.personasReady = true;
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '人设读取失败，点击人设重试' });
    }
  }

  private managePersonas(): void {
    if (this.saving) return;
    this.pathStack.pushPath({ name: 'ChatPersonas' });
  }

  private async loadProvider(): Promise<void> {
    this.providerReady = false;
    this.provider = undefined;
    try {
      this.provider = (await chatProviders.list()).active;
      this.providerReady = true;
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '模型配置读取失败，请进入提供商管理重试' });
    }
  }

  private renderPending(): void {
    if (!this.ready || !this.pendingTurn) return;
    const avatar = this.avatars[this.pendingTurn.avatar] || '';
    this.controller.runJavaScript(`window.startReply(${JSON.stringify(displayTurn(this.pendingTurn))}, ${JSON.stringify(avatar)})`)
      .catch(() => this.renderFailed = true);
  }

  private async send(text: string): Promise<void> {
    const question = text.trim();
    const images = this.attachments.slice();
    const files = this.files.slice();
    if ((!question && !images.length && !files.length) || this.picking || (images.length && !this.provider?.multimodal) ||
      this.saving || this.loading || this.loadFailed || !this.personasReady || !this.providerReady) {
      return;
    }
    const provider = this.provider;
    if (!provider) return;
    const used = this.usedTokens();
    if (used > provider.contextTokens) {
      this.openContext();
      return;
    }
    const id = this.chatId;
    const persona = this.personas[0];
    this.saving = true;
    this.asking = true;
    if (this.formulaMode) this.toggleFormula();
    if (persona.avatarId) this.avatars[persona.avatarId] = persona.avatar;
    this.pendingTurn = { seq: -1, question, images, files, answer: '', nickname: persona.nickname, avatar: persona.avatarId };
    this.renderPending();
    const generation = new ChatGeneration();
    this.generation = generation;
    try {
      const reply = await chatProviders.ask(provider, persona.prompt, this.messages, question, generation, (part: ChatReply) => {
        if (!this.pendingTurn || id !== this.chatId) return;
        this.pendingTurn.answer = part.answer;
        this.pendingTurn.reasoning = part.reasoning;
        this.pendingTurn.steps = part.steps;
        if (this.ready) {
          this.controller.runJavaScript(`window.updateReply(${JSON.stringify(part)})`)
            .catch(() => this.renderFailed = true);
        }
      }, images, enabledTools(), files);
      if (id !== this.chatId) return;
      this.asking = false;
      if (!reply) {
        this.clearReply();
        return;
      }
      if (generation.interruption && !generation.cancelled) {
        this.getUIContext().getPromptAction().showToast({ message: generation.interruption });
      }
      const turn: ChatTurn = { promptTokens: generation.promptTokens, contextKey: generation.contextKey,
        question: question, images, files, answer: reply.answer, steps: reply.steps, reasoning: reply.reasoning };
      const initialTitle = id ? '' : this.chatTitle;
      const saved = await aiChatStore.append(id, turn, persona, initialTitle,
        generation.interruption ? generation.retryData() : '');
      this.attachments = [];
      this.files = [];
      if (!id && !initialTitle && !generation.interruption && UnifiedPreferences.getBoolSync(CHAT_AUTO_TITLE_KEY, false)) {
        chatProviders.summarizeTitle(provider, turn)
          .then(async (title: string) => {
            if (title && UnifiedPreferences.getBoolSync(CHAT_AUTO_TITLE_KEY, false)) {
              await aiChatStore.updateTitle(saved.id, saved.turn.seq, title);
            }
          })
          .catch(() => { /* 保留首条提问作为标题 */ });
      }
      if (id !== this.chatId) return;
      this.chatId = saved.id;
      if (!id && !initialTitle) this.refreshTitle();
      this.messages.push(saved.turn);
      this.render([saved.turn], false);
      this.clearInput();
    } catch (error) {
      if (id !== this.chatId) return;
      this.clearReply();
      const message = this.asking ? (error as Error).message : '对话保存失败，请重试';
      this.getUIContext().getPromptAction().showToast({ message: message });
    } finally {
      if (this.disposed) this.discardDraftAttachments();
      this.generation = undefined;
      this.pendingTurn = undefined;
      this.asking = false;
      this.saving = false;
    }
  }

  private clearReply(): void {
    if (this.ready) this.controller.runJavaScript('window.clearReply()').catch(() => this.renderFailed = true);
  }

  @Builder
  welcome() {
    Column({ space: 12 }) {
      Image(this.personas[0].avatar || $r('app.media.AIZhuShou')).alt($r('app.media.AIZhuShou'))
        .width(64).height(64).borderRadius(32).objectFit(ImageFit.Cover)
        .onClick(() => this.managePersonas())
      Text(this.personas[0].nickname)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontSize(24).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.normal_text'))
      if (this.provider) {
        Text('由于系统限制后台运行\n对话时请勿离开此页面')
          .fontSize(14).fontColor($r('app.color.transparent_text'))
      } else if (this.providerReady) {
        Button('选择模型提供商').backgroundColor(chatAccent()).fontColor(onChatAccent())
          .onClick(() => this.pathStack.pushPath({ name: 'ChatProviders' }))
      }
    }
    .width('100%').constraintSize({ maxWidth: 480 })
    .padding({ top: BackgroundImage.showImage ? 16 : 36, bottom: 16, left: 12, right: 12 })
    .margin({ top: BackgroundImage.showImage ? 20 : 0 })
    .borderRadius(20)
    .backgroundColor(BackgroundImage.showImage && BackgroundImage.blurLevel === undefined ?
      $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .clip(true)
  }

  private syncWebTheme(): void {
    if (!this.ready) return;
    const theme = presetColor[BackgroundImage.themeColor] ?? presetColor[0];
    const colors = [chatAccent(), onChatAccent(), chatInk(false), chatInk(true), theme.lightBgColor, theme.darkBgColor];
    this.controller.runJavaScript(`window.setChatTheme(${JSON.stringify(colors)}, ${BackgroundImage.showImage})`)
      .catch(() => {}); // The local stylesheet also works while Web is reloading.
  }

  private async loadIcons(): Promise<void> {
    const id = ++this.iconRequest;
    if (this.activeSection() === FORMAT_SECTION) {
      this.icons = [];
      this.iconsLoading = false;
      return;
    }
    this.iconsLoading = true;
    if (!this.ready) {
      // onPageEnd starts a fresh request. Keep the keyboard usable if the Web page fails.
      setTimeout(() => {
        if (id === this.iconRequest) {
          this.icons = [];
          this.iconsLoading = false;
        }
      }, 3000);
      return;
    }
    try {
      const images = await formulaIcons(hostContext(), this.controller, this.activeSection(), id,
        () => id !== this.iconRequest);
      if (id === this.iconRequest) this.icons = images;
    } catch {
      if (id === this.iconRequest) this.icons = [];
    } finally {
      if (id === this.iconRequest) this.iconsLoading = false;
    }
  }

  @Builder
  formulaBar() {
    Column({ space: 6 }) {
      List({ space: 6 }) {
        ForEach(FORMULA_SECTIONS, (section: FormulaSection, index: number) => {
          ListItem() {
            Button(section.title, { type: ButtonType.Normal })
              .height(32).padding({ left: 12, right: 12 }).borderRadius(16)
              .fontSize(14)
              .fontColor(index === this.sectionIndex ? onChatAccent() : $r('app.color.normal_text'))
              .backgroundColor(index === this.sectionIndex ? chatAccent() : Color.Transparent)
              .focusOnTouch(false)
              .onClick(() => this.selectSection(index))
          }
        }, (section: FormulaSection) => section.title)
      }
      .width('100%').height(32)
      .listDirection(Axis.Horizontal).scrollBar(BarState.Off)
      .fadingEdge(true)

      Stack() {
        if (this.iconsLoading) {
          Row({ space: 8 }) {
            LoadingProgress().width(20).height(20)
            Text('加载中…').fontSize(14).fontColor($r('app.color.normal_text'))
          }
        } else {
          Grid(this.keyScroller) {
            ForEach(this.activeSection().keys, (key: FormulaKey, index: number) => {
              GridItem() {
                Button({ type: ButtonType.Normal }) {
                  if (this.icons[index]) {
                    Image(this.icons[index])
                      .width('96%').height(40).objectFit(ImageFit.Contain)
                      .onError(() => {
                        this.icons[index] = '';
                      })
                  } else {
                    Text(key.label).fontSize(18).fontColor($r('app.color.normal_text'))
                  }
                }
                .width('100%').height(KEY_HEIGHT).padding(0).borderRadius(10)
                .backgroundColor($r('app.color.normal_background'))
                .accessibilityText(key.label + '，' + key.hint)
                .focusOnTouch(false)
                .onClick(() => this.addFormula(key))
              }
            }, (key: FormulaKey) => key.label)
          }
          .width('100%').height('100%')
          .columnsTemplate(this.activeSection().columns === 4 ? '1fr 1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr 1fr')
          .columnsGap(KEY_GAP).rowsGap(KEY_GAP)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%').height(GRID_HEIGHT)
      Row() {
        Text(this.hintText || '高亮部分可编辑，选中文字后可套用模板')
          .fontSize(12).fontColor(chatInk())
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.fields.length || formulaAt(this.draft, this.selectionStart, this.selectionEnd)) {
          Button(this.fields.length ? '下一项' : '移出公式')
            .fontSize(13).height(30).padding({ left: 8, right: 8 })
            .fontColor(chatInk()).backgroundColor(Color.Transparent)
            .focusOnTouch(false)
            .onClick(() => this.advanceFormula())
        }
        Button('完成').fontSize(14).height(32)
          .focusOnTouch(false)
          .fontColor(chatInk()).backgroundColor(Color.Transparent)
          .onClick(() => this.toggleFormula())
      }
      .width('100%').height(30)
    }
    .width('100%').enabled(!this.saving)
    .padding(8)
    .borderRadius(20)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .clip(true)
  }

  build() {
    NavDestination() {
      Column({ space: 6 }) {
        Stack() {
          Web({ src: $rawfile('chat/index.html'), controller: this.controller })
            .onDrop((event: DragEvent) => this.dropFiles(event))
            .onLoadIntercept((event) => {
              // ArkWeb may also navigate to a dropped file after ArkUI imports it.
              if (!this.ready || !event?.data.isMainFrame()) return false;
              const url = event.data.getRequestUrl();
              return url.startsWith('file:') && url !== this.controller.getUrl();
            })
            .width('100%').height('100%').borderRadius({ bottomLeft: 18, bottomRight: 18})
            .javaScriptAccess(true)
            .javaScriptProxy({
              object: this.actions, name: 'chatActions', methodList: ['perform'], controller: this.controller
            })
            .darkMode(WebDarkMode.Auto)
            .backgroundColor(Color.Transparent)
            .visibility(this.messages.length > 0 || this.formulaMode || (this.saving && !!this.pendingTurn)
              ? Visibility.Visible : Visibility.Hidden)
            .onPageBegin(() => this.ready = false)
            .onPageEnd(() => {
              this.ready = true;
              this.syncWebTheme();
              this.renderFailed = false;
              this.render(this.messages, true);
              this.renderPending();
              if (this.formulaMode) {
                this.preview();
                this.loadIcons();
              }
            })
          if (this.loading) {
            LoadingProgress().width(36).height(36)
          } else if (this.loadFailed) {
            Button('读取失败，点击重试').backgroundColor(chatAccent()).fontColor(onChatAccent())
              .onClick(() => this.restore())
          } else if (this.messages.length === 0 && !this.formulaMode && !(this.saving && this.pendingTurn)) {
            Scroll() {
              this.welcome()
            }
            .width('100%').height('100%').align(Alignment.Top)
          } else if (this.renderFailed) {
            Button('对话加载失败，点击重试').backgroundColor(chatAccent()).fontColor(onChatAccent())
              .onClick(() => this.controller.refresh())
          }
        }
        .layoutWeight(1).width('100%')
        if (this.formulaMode) {
          this.formulaBar()
        }
        Column() {
          if ((this.attachments.length || this.files.length) && !this.saving) {
            this.attachmentBar()
          }
          TextArea({ text: this.draft, controller: this.input, placeholder: '输入问题…' })
            .id('chatDraft')
            .enterKeyType(this.sendOnEnter ? EnterKeyType.Send : EnterKeyType.NEW_LINE)
            .onKeyPreIme((event: KeyEvent): boolean => {
              if (event.type !== KeyType.Down ||
                (event.keyCode !== KeyCode.KEYCODE_ENTER && event.keyCode !== KeyCode.KEYCODE_NUMPAD_ENTER) ||
                !(event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Shift']))) return false;
              if (this.sendOnEnter) {
                this.input.addText('\n');
              } else {
                this.send(this.draft);
              }
              return true;
            })
            .onSubmit((key: EnterKeyType) => {
              if (this.sendOnEnter && key === EnterKeyType.Send) this.send(this.draft);
            })
            .allowDrop([
              uniformTypeDescriptor.UniformDataType.FILE_URI,
              uniformTypeDescriptor.UniformDataType.FILE,
              uniformTypeDescriptor.UniformDataType.IMAGE,
              uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
              uniformTypeDescriptor.UniformDataType.HTML,
              uniformTypeDescriptor.UniformDataType.HYPERLINK
            ])
            .onDrop((event: DragEvent) => this.dropFiles(event))
            .enabled(!this.saving)
            .maxLines(4)
            .width('100%')
            .fontSize(16)
            .borderRadius(0).padding(9)
            .backgroundColor(Color.Transparent)
            .onEditChange((editing: boolean) => {
              this.editing = editing;
              if (editing) this.applySelectionAfterLayout();
            })
            .onTextSelectionChange((start: number, end: number) => {
              if (this.pendingSelection) return;
              this.selectionStart = Math.min(start, end);
              this.selectionEnd = Math.max(start, end);
            })
            .onChange((value: string) => {
              if (value !== this.draft) {
                this.pendingSelection = undefined;
                if (this.fields.length) this.fields = shiftFields(this.draft, value, this.fields);
              }
              this.draft = value;
              if (this.formulaMode) this.preview();
            })
          Row({ space: 4 }) {
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.fx'))
                .width(23.5)
                .height(22)
                .fillColor(this.formulaMode ? onChatAccent() : chatInk())
            }
              .enabled(!this.saving)
              .width(40)
              .height(40)
              .padding(0)
              .accessibilityText(this.formulaMode ? '关闭输入预览' : '插入公式或格式')
              .backgroundColor(this.formulaMode ? chatAccent() : Color.Transparent)
              .focusOnTouch(false)
              .onClick(() => this.toggleFormula())
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.paperclip'))
                .fillColor(chatInk())
                .width(22)
                .height(22)
            }
              .enabled(!this.saving && !this.picking)
              .width(40)
              .height(40)
              .accessibilityText('添加图片或文件')
              .backgroundColor(Color.Transparent)
              .focusOnTouch(false)
              .bindMenu(this.attachMenu())
            Text(this.provider ? this.provider.name : '请先选择模型提供商')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontSize(13).fontColor(this.provider ? $r('app.color.normal_text') : $r('app.color.red'))
              .layoutWeight(1)
              .enabled(!this.saving)
              .onClick(() => this.pathStack.pushPath({ name: 'ChatProviders' }))
            if (this.provider || summarizedCount(this.messages)) {
              this.contextButton()
            }
            Button(this.asking ? '停止' : '发送')
              .height(40)
              .fontSize(15)
              .fontColor(onChatAccent())
              .backgroundColor(chatAccent())
              .enabled(this.asking || (!!this.provider && this.providerReady && this.personasReady && !this.picking &&
                (this.attachments.length > 0 ? this.provider.multimodal : this.files.length > 0 || this.draft.trim().length > 0)))
              .onClick(() => {
                if (this.asking) this.generation?.stop();
                else this.send(this.draft);
              })
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
        }
        .width('100%').padding(8).borderRadius(24)
        .enabled((!this.saving || this.asking) && !this.loading && !this.loadFailed)
        .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
        .backgroundBlurStyle(BackgroundImage.blurLevel)
        .clip(true)
      }
      .width('100%').constraintSize({ maxWidth: 760 }).height('100%')
      .onDrop((event: DragEvent) => this.dropFiles(event))
      .padding({ left: 16, right: 16, bottom: 12 })
      // 与 NavDestination 上的图片查看器分开绑定，避免关闭面板时误关预览。
      .bindSheet($$this.contextSheet, this.contextSheetContent(), {
        height: SheetSize.LARGE, preferType: SheetType.CENTER, showClose: false,
        onDisappear: () => {
          this.usageSession++;
        }
      })
    }
    .title({ main: this.chatTitle || '新对话', sub: `与 ${this.personas[0].nickname} 聊天` }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .bindContentCover($$this.showViewer, this.imageViewer(), {
      onWillDismiss: (action: DismissContentCoverAction) => this.viewerController.onWillDismiss(action),
      modalTransition: ModalTransition.NONE, backgroundColor: Color.Transparent, enableSafeArea: true
    })
    .onBackPressed(() => {
      if (!this.formulaMode) return false;
      this.toggleFormula();
      return true;
    })
    .menus([{ value: '编辑标题', icon: $r('app.media.rename'),
      isEnabled: !this.saving && !this.loading && !this.loadFailed,
      action: () => this.openRenameDialog()
    }, { value: '对话设置', icon: $r('app.media.setting'), action: () => {
      if (!this.saving) this.pathStack.pushPath({ name: 'ChatSettings' });
    } }, { value: '新对话', icon: $r('app.media.doc_plaintext_and_pencil'), action: () => {
      if (!this.saving) this.newChat();
    } }])
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .onShown(() => {
      this.sendOnEnter = UnifiedPreferences.getBoolSync(CHAT_SEND_ON_ENTER_KEY, false);
      this.syncWebTheme();
      this.loadProvider();
      this.loadPersonas();
    })
  }
}
