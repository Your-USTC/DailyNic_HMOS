import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { FrameCallback } from '@kit.ArkUI';

const SWIPE_THRESHOLD: number = 72;

// 待办私有目录中的文件没有后缀，从文件内容识别格式，保留原图和元数据。
async function readImageInfo(fd: number): Promise<image.ImageInfo> {
  const source = image.createImageSource(fd);
  try {
    return await source.getImageInfo();
  } finally {
    await source.release();
  }
}

async function saveOriginal(context: Context, uri: string): Promise<void> {
  const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const info = await readImageInfo(input.fd);
    const extension = info.mimeType === 'image/jpeg' ? 'jpg' : info.mimeType.split('/')[1];
    if (!extension) {
      throw new Error('Unknown image format');
    }
    const helper = photoAccessHelper.getPhotoAccessHelper(context);
    const asset = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, extension);
    const output = await fileIo.open(asset, fileIo.OpenMode.WRITE_ONLY);
    try {
      await fileIo.copyFile(input.fd, output.fd);
    } finally {
      await fileIo.close(output);
    }
  } finally {
    await fileIo.close(input);
  }
}

class GlideFrame extends FrameCallback {
  private advance: (time: number) => void;

  constructor(advance: (time: number) => void) {
    super();
    this.advance = advance;
  }

  onFrame(time: number): void {
    this.advance(time / 1e6);
  }
}

export class ImageViewerController {
  close?: () => void;

  onWillDismiss(action: DismissContentCoverAction): void {
    if (this.close) {
      this.close();
    } else {
      action.dismiss();
    }
  }
}

@Component
export default struct ImageViewer {
  @Require controller: ImageViewerController;
  @State private viewerOpacity: number = 0;
  private closing: boolean = false;
  @Require onClose: () => void;
  uris: string[] = [];
  startIndex: number = 0;
  private pager: SwiperController = new SwiperController();
  @State private current: number = 0;
  @State private locked: boolean = false;
  @State private saving: boolean = false;
  @State private showDetails: boolean = false;
  @State private resolution: string = '';
  @State private format: string = '';
  @State private fileSize: string = '';
  private detailsRequest: number = 0;
  private swipeStart?: TouchObject;
  @State private swipeY: number = 0;
  private verticalSwipe: boolean = false;

  @State private zoom: number = 1;
  @State private dx: number = 0;
  @State private dy: number = 0;
  @State private failed: boolean[] = [];
  private widthVp: number = 0;
  private heightVp: number = 0;
  private aspects: number[] = [];
  private fingers: number = 0;
  private lastX: number = 0;
  private lastY: number = 0;
  private pinchScale: number = 1;
  private lastTime: number = 0;
  private vx: number = 0;
  private vy: number = 0;
  private glide?: GlideFrame;
  private paging: boolean = false;
  private overflowX: number = 0;

  aboutToAppear(): void {
    this.current = this.startIndex;
    this.controller.close = () => this.fadeOut();
  }

  private fadeOut(): void {
    if (this.closing) {
      return;
    }
    this.closing = true;
    this.glide = undefined;
    this.getUIContext().animateTo({
      duration: 200,
      curve: Curve.Friction,
      onFinish: () => this.onClose()
    }, () => {
      this.viewerOpacity = 0;
    });
  }

  aboutToDisappear(): void {
    this.controller.close = undefined;
    this.detailsRequest++;
    this.glide = undefined;
    this.endPaging();
  }

  private resetPage(index: number): void {
    if (index === this.current) {
      return;
    }
    this.glide = undefined;
    this.fingers = 0;
    this.swipeStart = undefined;
    this.swipeY = 0;
    this.detailsRequest++;
    this.showDetails = false;
    this.endPaging();
    this.locked = false;
    this.zoom = 1;
    this.dx = 0;
    this.dy = 0;
    this.current = index;
  }

  private endPaging(): void {
    this.overflowX = 0;
    if (this.paging) {
      this.paging = false;
      this.pager.stopFakeDrag();
    }
  }

  private pan(deltaX: number, deltaY: number, elapsed: number): void {
    // 使用窗口坐标的增量，翻页时子组件的原点会随 Swiper 移动。
    if (this.paging) {
      this.pager.fakeDragBy(deltaX);
      return;
    }
    const nextX = this.dx + deltaX;
    this.applyZoom(this.zoom, nextX, this.dy + deltaY);
    const excess = nextX - this.dx;
    if (((excess < 0 && this.current < this.uris.length - 1) || (excess > 0 && this.current > 0)) &&
      Math.abs(deltaX) > Math.abs(deltaY)) {
      this.overflowX += excess;
      if (Math.abs(this.overflowX) >= 6 && this.pager.startFakeDrag()) {
        this.paging = true;
        this.pager.fakeDragBy(this.overflowX);
        return;
      }
    } else {
      this.overflowX = 0;
    }
    // 对最近约 35ms 的速度做平滑，单位 vp/ms。
    const dt = Math.max(1, elapsed);
    const weight = 1 - Math.exp(-dt / 35);
    this.vx += (deltaX / dt - this.vx) * weight;
    this.vy += (deltaY / dt - this.vy) * weight;
  }

  private fling(): void {
    const ui = this.getUIContext();
    let previous = 0;
    const frame: GlideFrame = new GlideFrame((now: number) => {
      if (this.glide !== frame) {
        return;
      }
      // 按实际帧间隔积分指数衰减，两个方向分别在边界停止。
      const dt = previous ? Math.min(50, now - previous) : 16;
      previous = now;
      const decay = Math.exp(-dt / 230);
      const distance = 230 * (1 - decay);
      const x = this.dx + this.vx * distance;
      const y = this.dy + this.vy * distance;
      this.applyZoom(this.zoom, x, y);
      this.vx = this.dx === x ? this.vx * decay : 0;
      this.vy = this.dy === y ? this.vy * decay : 0;
      if (Math.hypot(this.vx, this.vy) > 0.015) {
        ui.postFrameCallback(frame);
      } else {
        this.glide = undefined;
      }
    });
    this.glide = frame;
    ui.postFrameCallback(frame);
  }

  private applyZoom(scale: number, x: number, y: number): void {
    const ratio = this.aspects[this.current] || this.widthVp / this.heightVp;
    const limitX = Math.max(0, (Math.min(this.widthVp, this.heightVp * ratio) * scale - this.widthVp) / 2);
    const limitY = Math.max(0, (Math.min(this.heightVp, this.widthVp / ratio) * scale - this.heightVp) / 2);
    this.dx = Math.max(-limitX, Math.min(limitX, x));
    this.dy = Math.max(-limitY, Math.min(limitY, y));
    this.zoom = scale;
  }

  private swipeOffsetY(): number {
    if (this.swipeY >= 0) {
      return this.swipeY;
    }
    // 只对上滑的显示位移施加阻尼，触发详情仍按手指实际滑动距离判断。
    const limit = this.heightVp * 0.3;
    const distance = -this.swipeY;
    return -limit * distance / (limit + distance);
  }

  private dismissProgress(): number {
    // 上滑只移动图片，下拉返回时才缩小图片并淡出背景。
    return Math.min(1, Math.max(0, this.swipeY) / Math.max(SWIPE_THRESHOLD * 3, this.heightVp * 0.45));
  }

  private rebound(): void {
    if (this.swipeY !== 0) {
      this.getUIContext().animateTo({ duration: 240, curve: Curve.EaseOut }, () => {
        this.swipeY = 0;
      });
    }
  }

  // 双指由原生识别器处理，单指拖动保留速度采样和边缘翻页。
  private touch(event: TouchEvent): void {
    const time = event.timestamp / 1e6;
    if (event.type === TouchType.Cancel || event.type === TouchType.Up) {
      const swipe = event.type === TouchType.Up && this.swipeStart && this.zoom === 1 ? this.swipeY : 0;
      this.swipeStart = undefined;
      if (event.type === TouchType.Up && this.fingers === 1 && !this.paging && this.zoom > 1 &&
        time - this.lastTime < 75 && Math.hypot(this.vx, this.vy) > 0.08) {
        this.fling();
      }
      this.endPaging();
      this.fingers = 0;
      this.locked = this.zoom > 1;
      if (swipe >= SWIPE_THRESHOLD) {
        this.fadeOut();
        return;
      }
      this.rebound();
      if (swipe <= -SWIPE_THRESHOLD) {
        this.openDetails();
      }
      return;
    }
    if (event.type === TouchType.Down) {
      this.glide = undefined;
      this.endPaging();
      this.swipeStart = this.zoom === 1 && event.touches.length === 1 ? event.touches[0] : undefined;
      this.swipeY = 0;
      this.verticalSwipe = false;
    }
    if (event.touches.length >= 2) {
      this.swipeStart = undefined;
      this.rebound();
      this.locked = true;
      this.fingers = 2;
      return;
    }
    // 横向起滑交给 Swiper，一旦切图或加入第二指，本次触摸不再触发上下滑。
    if (this.swipeStart && event.type === TouchType.Move && event.touches.length === 1) {
      const x = Math.abs(event.touches[0].windowX - this.swipeStart.windowX);
      const y = event.touches[0].windowY - this.swipeStart.windowY;
      if (!this.verticalSwipe) {
        if (x >= 12 && x >= Math.abs(y)) {
          this.swipeStart = undefined;
          return;
        }
        if (Math.abs(y) < 8 || Math.abs(y) <= x * 1.5) {
          return;
        }
        this.verticalSwipe = true;
        this.locked = true;
      }
      this.swipeY = y;
    }
    if (event.touches.length !== 1 || this.zoom <= 1 || this.failed[this.current]) {
      return;
    }
    const point = event.touches[0];
    if (this.fingers === 1 && event.type === TouchType.Move) {
      this.pan(point.windowX - this.lastX, point.windowY - this.lastY, time - this.lastTime);
    } else {
      this.vx = 0;
      this.vy = 0;
    }
    this.fingers = 1;
    this.lastX = point.windowX;
    this.lastY = point.windowY;
    this.lastTime = time;
  }

  private pinch(event: GestureEvent, start: boolean): void {
    if (this.failed[this.current] || !this.widthVp || !this.heightVp || event.scale <= 0) {
      return;
    }
    const x = event.pinchCenterX - this.widthVp / 2;
    const y = event.pinchCenterY - this.heightVp / 2;
    if (start) {
      this.glide = undefined;
      this.endPaging();
      this.locked = true;
      this.fingers = 2;
      this.lastX = x;
      this.lastY = y;
      this.pinchScale = 1;
    }
    const scale = Math.max(1, Math.min(6, this.zoom * event.scale / this.pinchScale));
    // 保持两指中点下的像素不变，同时允许双指平移。
    this.applyZoom(scale, x + (this.dx - this.lastX) * scale / this.zoom,
      y + (this.dy - this.lastY) * scale / this.zoom);
    this.pinchScale = event.scale;
    this.lastX = x;
    this.lastY = y;
  }

  private finishPinch(): void {
    this.fingers = 0;
    this.locked = this.zoom > 1;
  }

  @Builder
  imagePage(uri: string, index: number) {
    Stack() {
      if (this.failed[index]) {
        Text('图片加载失败').fontColor(Color.White)
      } else {
        Image(uri)
          .width('100%').height('100%')
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .onComplete(info => {
            if (info && info.contentHeight > 0) {
              this.aspects[index] = info.contentWidth / info.contentHeight;
            }
          })
          .onError(() => {
            this.failed[index] = true;
          })
          .scale({ x: index === this.current ? this.zoom : 1, y: index === this.current ? this.zoom : 1 })
          .translate({ x: index === this.current ? this.dx : 0, y: index === this.current ? this.dy : 0 })
      }
    }
    .width('100%').height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .clip(true)
  }

  private async openDetails(): Promise<void> {
    this.glide = undefined;
    const request = ++this.detailsRequest;
    // detailRow 按值接收字符串，在首次构建面板前准备好本次读取结果。
    try {
      const input = await fileIo.open(this.uris[this.current], fileIo.OpenMode.READ_ONLY);
      try {
        const size = (await fileIo.stat(input.fd)).size;
        const info = await readImageInfo(input.fd);
        if (request === this.detailsRequest) {
          this.resolution = `${info.size.width} × ${info.size.height} 像素`;
          this.format = info.mimeType.split('/')[1]?.toUpperCase() || '未知';
          this.fileSize = size < 1024 ? `${size} B` : size < 1048576 ?
            `${(size / 1024).toFixed(1)} KB` : `${(size / 1048576).toFixed(2)} MB`;
        }
      } finally {
        await fileIo.close(input);
      }
    } catch {
      if (request === this.detailsRequest) {
        this.resolution = this.format = this.fileSize = '无法读取';
      }
    }
    if (request === this.detailsRequest) {
      this.showDetails = true;
    }
  }

  @Builder
  detailRow(label: string, value: string) {
    Row() {
      Text(label).fontColor($r('sys.color.font_secondary'))
      Blank()
      Text(value).fontColor($r('sys.color.font_primary'))
    }.width('100%')
  }

  @Builder
  detailsSheet() {
    Column({ space: 18 }) {
      this.detailRow('分辨率', this.resolution)
      this.detailRow('格式', this.format)
      this.detailRow('文件大小', this.fileSize)
    }.width('100%').padding({ left: 24, right: 24, top: 12, bottom: 32 })
  }

  private async save(result: SaveButtonOnClickResult): Promise<void> {
    if (this.saving) {
      return;
    }
    const ui = this.getUIContext();
    const prompt = ui.getPromptAction();
    const context = ui.getHostContext();
    if (result !== SaveButtonOnClickResult.SUCCESS || !context) {
      prompt.showToast({ message: '未获得图库保存授权' });
      return;
    }
    this.saving = true;
    try {
      await saveOriginal(context, this.uris[this.current]);
      prompt.showToast({ message: $r('app.string.save_image_success') });
    } catch {
      prompt.showToast({ message: $r('app.string.save_image_fail') });
    } finally {
      this.saving = false;
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // 由外层容器处理安全区，Swiper 按父容器的实际尺寸测量图片页。
      Stack() {
        Swiper(this.pager) {
          ForEach(this.uris, (uri: string, index: number) => {
            this.imagePage(uri, index)
          }, (uri: string, index: number) => index.toString())
        }
        .width('100%').height('100%')
        .index(this.current)
        .loop(false)
        .indicator(false)
        .disableSwipe(this.locked || this.uris.length === 1)
        .scale({ x: 1 - 0.35 * this.dismissProgress(), y: 1 - 0.35 * this.dismissProgress() })
        .translate({ y: this.swipeOffsetY() })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onChange((index: number) => this.resetPage(index))
      }
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .width('100%').height('100%')
      .clip(true)
      .onSizeChange((_, size) => {
        this.widthVp = Number(size.width);
        this.heightVp = Number(size.height);
        if (this.widthVp && this.heightVp) {
          this.applyZoom(this.zoom, this.dx, this.dy);
        }
      })
      .onTouch((event: TouchEvent) => this.touch(event))
      .parallelGesture(GestureGroup(GestureMode.Parallel,
        PinchGesture({ fingers: 2, distance: 2 })
          .onActionStart((event: GestureEvent) => this.pinch(event, true))
          .onActionUpdate((event: GestureEvent) => this.pinch(event, false))
          .onActionEnd(() => this.finishPinch())
          .onActionCancel(() => this.finishPinch()),
        TapGesture({ count: 2 }).onAction((event: GestureEvent) => {
          if (!this.failed[this.current] && event.fingerList.length > 0) {
            this.glide = undefined;
            const finger = event.fingerList[0];
            const scale = this.zoom > 1 ? 1 : 2;
            this.locked = scale > 1;
            this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
              this.applyZoom(scale, this.widthVp / 2 - finger.localX, this.heightVp / 2 - finger.localY);
            });
          }
        })
      ))

      Row() {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(20).fontColor([Color.White])
        }
        .width(44).height(44)
        .backgroundColor('#99000000')
        .accessibilityText('关闭预览')
        .onClick(() => this.fadeOut())
        .margin({ right: 52 })
        Blank()
        if (this.uris.length > 1) {
          Text(`${this.current + 1} / ${this.uris.length}`)
            .fontSize(15).fontColor(Color.White)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor('#99000000').borderRadius(16)
        }
        Blank()
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.info_circle')).width(22).height(22).fillColor(Color.White)
        }
        .width(44).height(44)
        .backgroundColor('#99000000')
        .margin({ right: 8 })
        .accessibilityText('图片详情')
        .onClick(() => this.openDetails())
        SaveButton({ icon: SaveIconStyle.FULL_FILLED })
          .width(44).height(44).iconSize(22)
          .onClick((_: ClickEvent, result: SaveButtonOnClickResult) => this.save(result))
      }
      .width('100%').padding(16)
    }
    .width('100%').height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .backgroundColor(`rgba(0, 0, 0, ${1 - this.dismissProgress()})`)
    .opacity(this.viewerOpacity)
    .enabled(!this.closing)
    .onAppear(() => {
      if (!this.closing) {
        this.getUIContext().animateTo({ duration: 200, curve: Curve.Friction }, () => {
          this.viewerOpacity = 1;
        });
      }
    })
    .bindSheet($$this.showDetails, this.detailsSheet(), {
      title: { title: '图片详情' },
      detents: [SheetSize.FIT_CONTENT],
      showClose: true,
      enableOutsideInteractive: false
    })
  }
}
