import { webview } from '@kit.ArkWeb';

@Component
export struct WebErrorHint {
  @Link message: string;
  @Prop code: number;
  @Require controller?: webview.WebviewController;
  autoDarkMode: boolean = true;
  @Require onExit: () => void = () => {};
  dismissible: boolean = true;
  passThrough: boolean = false;

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Stack() {
          Image($r('app.media.error_board'))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .interpolation(ImageInterpolation.Medium)
            .draggable(false)
          // 木牌中心在原图宽度的 45%、高度的 75% 处。
          Text(this.code.toString())
            .width('34%')
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .minFontSize(10)
            .maxFontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .position({ x: '28%', y: '75%' })
            .translate({ y: '-50%' })
        }
        .width('60%')
        .constraintSize({ maxWidth: 240 })
        .aspectRatio(1)

        Text($r('app.string.network_error'))
          .fontWeight(FontWeight.Bold)
          .fontSize(23)
          .textAlign(TextAlign.Center)
          .fontColor($r('app.color.red'))
        Text($r('app.string.network_error_explain', this.message))
          .textAlign(TextAlign.Center)
          .fontColor(this.autoDarkMode ? $r('app.color.normal_text') : Color.Black)
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          Button($r('app.string.back_to_last_page'))
            .margin(4)
            .onClick(() => {
              if (this.dismissible && this.controller?.accessBackward()) {
                this.controller?.backward();
              } else {
                this.onExit();
              }
            })
          Button($r('app.string.refresh'))
            .margin(4)
            .onClick(() => {
              if (!this.dismissible) {
                this.message = '';
              }
              this.controller?.refresh();
            })
          if (this.dismissible) {
            Button($r('app.string.close_this_hint'))
              .margin(4)
              .onClick(() => {
                this.message = '';
                this.getUIContext().getPromptAction().showToast({ message: $r('app.string.after_close') });
              })
          }
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxWidth: 520 })
      .padding(12)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Center)
    .hitTestBehavior(this.passThrough ? HitTestMode.Transparent : HitTestMode.Default)
  }
}
