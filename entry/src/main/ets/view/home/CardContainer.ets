import BackgroundImage from '../../utils/BgImageManager'

/**
 * 首页卡片外壳：统一圆角、裁剪与模糊/纯色底。
 * 内容通过尾随闭包传入，避免每张卡片重复同一组样式属性。
 */
@Component
export struct CardContainer {
  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  emptyContent() {
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .borderRadius(20)
    .clip(true)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
  }
}
