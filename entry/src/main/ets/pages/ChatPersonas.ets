import { chatAccent, chatInk, ChatActiveBadge } from '../view/ChatTheme';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import BackgroundImage from '../utils/BgImageManager';
import { aiChatStore, DEFAULT_PERSONA, Persona } from '../utils/AIChatStore';

async function thumbnail(uri: string): Promise<string> {
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  let source: image.ImageSource | undefined;
  let pixels: image.PixelMap | undefined;
  let packer: image.ImagePacker | undefined;
  try {
    source = image.createImageSource(file.fd);
    const size = (await source.getImageInfo()).size;
    const side = Math.min(size.width, size.height);
    pixels = await source.createPixelMap({
      desiredRegion: { x: Math.floor((size.width - side) / 2), y: Math.floor((size.height - side) / 2),
        size: { width: side, height: side } },
      desiredSize: { width: 192, height: 192 },
      cropAndScaleStrategy: image.CropAndScaleStrategy.CROP_FIRST
    });
    packer = image.createImagePacker();
    const bytes = await packer.packToData(pixels, { format: 'image/jpeg', quality: 88 });
    return 'data:image/jpeg;base64,' + new util.Base64Helper().encodeToStringSync(new Uint8Array(bytes));
  } finally {
    await packer?.release();
    await pixels?.release();
    await source?.release();
    await fileIo.close(file);
  }
}

@Builder
export function ChatPersonasBuilder(name: string, param?: string) {
  ChatPersonas()
}

@Component
struct ChatPersonas {
  @State private items: Persona[] = [DEFAULT_PERSONA];
  @State private showEditor: boolean = false;
  @State private busy: boolean = false;
  @State private editingId: string = '';
  @State private nickname: string = '';
  @State private avatar: string = '';
  private avatarId: string = '';
  @State private prompt: string = '';
  private pathStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    try {
      this.items = await aiChatStore.personas();
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '人设读取失败，请重试' });
    }
  }

  private edit(id?: string): void {
    const item = this.items.find((p: Persona) => p.id === id);
    this.editingId = item?.id ?? '';
    this.nickname = item?.nickname ?? '';
    this.avatar = item?.avatar ?? '';
    this.avatarId = item?.avatarId ?? '';
    this.prompt = item?.prompt ?? '';
    this.showEditor = true;
  }

  private async pickAvatar(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result = await new photoAccessHelper.PhotoViewPicker().select(options);
      if (!result.photoUris.length) return;
      this.avatar = await thumbnail(result.photoUris[0]);
      this.avatarId = util.generateRandomUUID();
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '无法读取头像，请重新选择图片' });
    } finally {
      this.busy = false;
    }
  }

  private async apply(item: Persona, action: 'save' | 'delete' | 'activate'): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      if (action === 'activate') {
        await aiChatStore.activatePersona(item.id);
        this.pathStack.pop();
        return;
      }
      if (action === 'delete') {
        await aiChatStore.deletePersona(item.id);
      } else {
        await aiChatStore.savePersona(item);
      }
      await this.load();
      this.showEditor = false;
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '人设保存失败，请重试' });
    } finally {
      this.busy = false;
    }
  }

  private confirmDelete(): void {
    const item = this.items.find((p: Persona) => p.id === this.editingId);
    if (!item) return;
    this.getUIContext().showAlertDialog({
      title: '删除人设？',
      message: '已有回复会保留原昵称和头像。删除当前人设后将使用默认助手。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.red'), action: () => this.apply(item, 'delete') }
    });
  }

  private saveEditor(): void {
    const nickname = this.nickname.trim();
    if (!nickname) return;
    this.apply({
      id: this.editingId || util.generateRandomUUID(),
      nickname: nickname,
      avatar: this.avatar,
      avatarId: this.avatarId,
      prompt: this.prompt.trim()
    }, 'save');
  }

  @Builder
  actionButton(icon: Resource, label: string, action: () => void, isEnabled: () => boolean = () => true) {
    Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
      Image(icon)
        .width(24)
        .height(24)
        .draggable(false)
    }
    .width(42)
    .height(42)
    .accessibilityText(label)
    .enabled(isEnabled())
    .onClick(() => action())
  }

  @Builder
  avatarImage(size: number, avatar?: string) {
    Image((avatar ?? this.avatar) || $r('app.media.AIZhuShou'))
      .alt($r('app.media.AIZhuShou'))
      .width(size)
      .height(size)
      .borderRadius(size / 2)
      .objectFit(ImageFit.Cover)
      .draggable(false)
  }

  @Builder
  editor() {
    Row({ space: 12 }) {
      Button({ type: ButtonType.Circle }) {
        this.avatarImage(64)
      }
      .padding(0)
      .width(64)
      .height(64)
      .backgroundColor(Color.Transparent)
      .accessibilityText('从图库选择头像')
      .onClick(() => this.pickAvatar())

      Column({ space: 4 }) {
        Text('头像')
          .fontWeight(FontWeight.Medium)
        Text('从图库选择')
          .fontSize(14)
          .fontColor(chatInk())
          .onClick(() => this.pickAvatar())
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.avatar) {
        Button('移除', { buttonStyle: ButtonStyleMode.TEXTUAL })
          .fontColor($r('app.color.red'))
          .onClick(() => {
            this.avatar = '';
            this.avatarId = '';
          })
      }
    }
    .width('100%')

    Row({ space: 12 }) {
      Text('昵称')
        .fontWeight(FontWeight.Medium)
      TextInput({ text: this.nickname, placeholder: '例如，高数助教' })
        .layoutWeight(1)
        .maxLength(32)
        .onChange((value: string) => this.nickname = value)
    }
    .width('100%')

    Column({ space: 8 }) {
      Row() {
        Text('系统提示词')
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
        Text(`${this.prompt.length}/8000`)
          .fontSize(13)
          .fontColor($r('app.color.transparent_text'))
      }
      .width('100%')
      TextArea({ text: this.prompt, placeholder: '例如，先给出提示，再逐步讲解解题思路。' })
        .width('100%')
        .height(160)
        .maxLength(8000)
        .onChange((value: string) => this.prompt = value)
      Text('使用此人设发送消息时，提示词会一同发送给所选模型提供商。')
        .fontSize(13)
        .fontColor($r('app.color.transparent_text'))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  editorSheet() {
    Column() {
      Row({ space: 5 }) {
        Text(this.editingId ? '编辑人设' : '新建人设')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
          .margin({ left: 8 })
        if (this.editingId) {
          this.actionButton($r('app.media.trash_red'), '删除人设', () => this.confirmDelete())
        }
        this.actionButton($r('app.media.close'), '取消', () => {
          this.showEditor = false;
        })
        this.actionButton(this.editingId ? $r('app.media.save') : $r('app.media.checkmark'),
          '保存人设', () => this.saveEditor(), () => !!this.nickname.trim())
      }
      .width('100%')
      .margin({ bottom: 10 })

      Scroll() {
        Column({ space: 16 }) {
          this.editor()
        }
        .width('90%')
        .padding({ top: 8, bottom: 24 })
      }
      .fadingEdge(true)
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .height('100%')
    .padding({ top: 16, left: 16, right: 16 })
    .enabled(!this.busy)
  }

  @Builder
  personaRow(item: Persona) {
    Row({ space: 8 }) {
      Row({ space: 12 }) {
        this.avatarImage(48, item.avatar)
        Text(item.nickname)
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.id === this.items[0].id) {
          ChatActiveBadge()
        }
      }
      .layoutWeight(1)
      .padding({ top: 14, bottom: 14 })
      .stateStyles({
        normal: { .backgroundColor(Color.Transparent) },
        clicked: { .backgroundColor($r('app.color.press_background')) }
      })
      .onClick(() => this.apply(item, 'activate'))
      if (item.id) {
        this.actionButton($r('app.media.edit'), '编辑' + item.nickname, () => this.edit(item.id))
      }
    }
    .width('100%')
    .padding({ left: item.id === this.items[0].id ? 13 : 16, right: item.id === this.items[0].id ? 13 : 16 })
    .borderRadius(20)
    .borderColor(item.id === this.items[0].id ? chatAccent() : undefined)
    .borderWidth(item.id === this.items[0].id ? 3 : undefined)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .clip(true)
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          ForEach(this.items, (item: Persona) => {
            this.personaRow(item)
          }, (item: Persona) => JSON.stringify([item.id, item.nickname, item.avatarId]))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: 8, left: 12, right: 12, bottom: 24 })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .enabled(!this.busy)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .bindSheet($$this.showEditor, this.editorSheet(), {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: SheetType.CENTER,
        showClose: false,
        enableOutsideInteractive: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        backgroundColor: Color.Transparent,
        blurStyle: BlurStyle.Regular
      })
    }
    .title({ main: '人设管理', sub: '点按人设即可切换。历史消息保留原昵称和头像' }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .menus([{ value: '新建人设', icon: $r('app.media.plus_square'), action: () => {
      if (!this.busy) this.edit();
    } }])
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
