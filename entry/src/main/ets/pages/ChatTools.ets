import { chatAccent } from '../view/ChatTheme';
import BackgroundImage from '../utils/BgImageManager';
import UnifiedPreferences, { CHAT_TOOL_LIMIT_KEY } from '../utils/UnifyPreference';
import { ChatTool } from '../ai_tools/ChatTool';
import { chatTools, enabledTools, toolKey, clampToolLimit, toolCallLimit, TOOL_LIMIT_DEFAULT, TOOL_LIMIT_MAX } from '../ai_tools/Registry';

@Builder
export function ChatToolsBuilder(name: string, param?: string) {
  ChatTools()
}

@Component
struct ChatTools {
  @State active: string[] = enabledTools().map((tool: ChatTool) => tool.definition.name);
  @State private limitText: string = String(toolCallLimit());

  private saveLimit(value: string): void {
    this.limitText = value;
    const parsed = Number(value);
    if (clampToolLimit(parsed) === parsed) {
      UnifiedPreferences.putSync(CHAT_TOOL_LIMIT_KEY, parsed);
    }
  }

  build() {
    NavDestination() {
      List({ space: 12 }) {
        ListItem() {
          Row({ space: 12 }) {
            Column({ space: 6 }) {
              Text('工具调用次数上限').fontSize(16)
              Text(`单次回复中 AI 最多调用工具的次数，可填 1–${TOOL_LIMIT_MAX}，默认 ${TOOL_LIMIT_DEFAULT}。达到上限后仅根据已有结果回答。`)
                .fontSize(13).fontColor($r('app.color.transparent_text'))
            }
            .alignItems(HorizontalAlign.Start).layoutWeight(1)
            TextInput({ text: this.limitText })
              .type(InputType.Number)
              .maxLength(3)
              .width(60)
              .textAlign(TextAlign.Center)
              .accessibilityText('工具调用次数上限')
              .onChange((value: string) => this.saveLimit(value))
              .onBlur(() => this.limitText = String(toolCallLimit()))
          }
          .width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .clip(true)
        }
        ForEach(chatTools, (tool: ChatTool) => {
          ListItem() {
            Row({ space: 12 }) {
              Column({ space: 6 }) {
                Text(tool.title).fontSize(16)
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
    .title({ main: '工具管理', sub: `已启用 ${this.active.length}/${chatTools.length}，AI 能够调用这些工具` }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
