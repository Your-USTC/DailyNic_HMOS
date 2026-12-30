import { chatAccent } from '../view/ChatTheme';
import BackgroundImage from '../utils/BgImageManager';
import UnifiedPreferences from '../utils/UnifyPreference';
import { ChatTool } from '../ai_tools/ChatTool';
import { chatTools, enabledTools, toolKey } from '../ai_tools/Registry';

@Builder
export function ChatToolsBuilder(name: string, param?: string) {
  ChatTools()
}

@Component
struct ChatTools {
  @State active: string[] = enabledTools().map((tool: ChatTool) => tool.definition.name);

  build() {
    NavDestination() {
      List({ space: 12 }) {
        ListItem() {
          Column({ space: 6 }) {
            Text('已启用 ' + this.active.length + ' / ' + chatTools.length)
              .fontSize(16).fontColor($r('app.color.normal_text'))
            Text('开关对所有对话生效，从下次提问起使用。支持工具调用的模型可自动调用已启用的工具，结果会发送给当前模型提供商，可能产生额外费用。')
              .fontSize(13).fontColor($r('app.color.transparent_text'))
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(4)
        }
        ForEach(chatTools, (tool: ChatTool) => {
          ListItem() {
            Row({ space: 12 }) {
              Column({ space: 6 }) {
                Text(tool.title).fontSize(16).fontColor($r('app.color.normal_text'))
                Text(tool.definition.description).fontSize(13).fontColor($r('app.color.transparent_text'))
              }
              .alignItems(HorizontalAlign.Start).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.active.includes(tool.definition.name) })
                .selectedColor(chatAccent())
                .accessibilityText(tool.title)
                .onChange((enabled: boolean) => {
                  UnifiedPreferences.putSync(toolKey(tool), enabled);
                  this.active = enabledTools().map((item: ChatTool) => item.definition.name);
                })
            }
            .width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
            .borderRadius(20)
            .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
            .backgroundBlurStyle(BackgroundImage.blurLevel)
            .clip(true)
          }
        }, (tool: ChatTool) => tool.definition.name)
      }
      .width('100%').height('100%').padding({ left: 12, right: 12, top: 8, bottom: 24 })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title('工具管理', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
