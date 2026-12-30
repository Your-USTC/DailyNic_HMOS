import { chatAccent } from '../view/ChatTheme';
import BackgroundImage from '../utils/BgImageManager';
import UnifiedPreferences, { CHAT_AUTO_TITLE_KEY } from '../utils/UnifyPreference';

@Builder
export function ChatSettingsBuilder(name: string, param?: string) {
  ChatSettings()
}

@Component
struct ChatSettings {
  private pathStack: NavPathStack = new NavPathStack();
  @State private autoTitle: boolean = UnifiedPreferences.getBoolSync(CHAT_AUTO_TITLE_KEY, false);

  @Builder
  link(label: string, route: string) {
    ListItem() {
      Row() {
        Text(label).fontSize(16).fontColor($r('app.color.normal_text')).layoutWeight(1)
        Image($r('app.media.chevron_right')).width(16).height(16).fillColor($r('app.color.transparent_text'))
      }
      .width('100%').padding({ left: 16, right: 16 })
    }
    .height(48)
    .stateStyles({
      normal: { .backgroundColor(Color.Transparent) },
      clicked: { .backgroundColor($r('app.color.press_background')) }
    })
    .onClick(() => this.pathStack.pushPath({ name: route }))
  }

  build() {
    NavDestination() {
      List({ space: 16 }) {
        ListItemGroup() {
          this.link('模型提供商', 'ChatProviders')
          this.link('人设管理', 'ChatPersonas')
          this.link('工具管理', 'ChatTools')
        }
        .divider({ strokeWidth: 0.6, color: $r('sys.color.comp_divider'), startMargin: 12, endMargin: 12 })
        .borderRadius(20)
        .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
        .backgroundBlurStyle(BackgroundImage.blurLevel)
        .clip(true)
        ListItem() {
          Row({ space: 12 }) {
            Column({ space: 6 }) {
              Text('自动总结标题').fontSize(16).fontColor($r('app.color.normal_text'))
              Text('新对话首轮完成后，额外调用一次当前模型生成标题，可能产生费用。关闭时使用首条提问作为标题。')
                .fontSize(13).fontColor($r('app.color.transparent_text'))
            }
            .alignItems(HorizontalAlign.Start).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoTitle })
              .selectedColor(chatAccent())
              .accessibilityText('自动总结标题')
              .onChange((enabled: boolean) => {
                this.autoTitle = enabled;
                UnifiedPreferences.putSync(CHAT_AUTO_TITLE_KEY, enabled);
              })
          }
          .width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .clip(true)
        }
      }
      .width('100%').height('100%').padding({ left: 12, right: 12, top: 8, bottom: 24 })
    }
    .title('AI 对话设置', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
