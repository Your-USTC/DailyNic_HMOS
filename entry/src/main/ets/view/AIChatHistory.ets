import BackgroundImage from '../utils/BgImageManager';
import { chatAccent, onChatAccent } from './ChatTheme';
import { hostContext } from '../constants/BasicConstants';
import { aiChatStore, CHAT_CHANGED, ChatSummary } from '../utils/AIChatStore';

@Component
export struct AIChatHistory {
  openChat: (id: string) => void = () => {};
  @State private chats: ChatSummary[] = [];
  @State private loading: boolean = true;
  @State private failed: boolean = false;
  private request: number = 0;
  private onChanged = (): void => {
    this.refresh();
  };

  aboutToAppear(): void {
    hostContext().eventHub.on(CHAT_CHANGED, this.onChanged);
    this.refresh();
  }

  aboutToDisappear(): void {
    hostContext().eventHub.off(CHAT_CHANGED, this.onChanged);
    this.request++;
  }

  private async refresh(): Promise<void> {
    const request = ++this.request;
    try {
      const chats = await aiChatStore.list();
      if (request !== this.request) return;
      this.chats = chats;
      this.failed = false;
    } catch {
      if (request === this.request) this.failed = true;
    } finally {
      if (request === this.request) this.loading = false;
    }
  }

  private confirmDelete(chat: ChatSummary): void {
    this.getUIContext().showAlertDialog({
      title: '删除对话？',
      message: `“${chat.title}”中的全部消息将从本机删除，无法恢复。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除', fontColor: $r('app.color.red'),
        action: () => {
          aiChatStore.remove(chat.id).catch(() => {
            this.getUIContext().getPromptAction().showToast({ message: '删除失败，请重试' });
          });
        }
      }
    });
  }

  private timestamp(time: number): string {
    const date = new Date(time);
    return `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()} ` +
      `${date.getHours()}:${date.getMinutes().toString().padStart(2, '0')}`;
  }

  build() {
    List({ space: 12 }) {
      ListItem() {
        Text('对话历史').fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.normal_text')).margin({ top: 12, left: 4 })
      }
      if (this.loading) {
        ListItem() {
          LoadingProgress().width(32).height(32)
        }
      } else if (this.failed) {
        ListItem() {
          Button('历史记录读取失败，点击重试').backgroundColor(chatAccent()).fontColor(onChatAccent())
            .onClick(() => this.refresh())
        }
      } else if (this.chats.length === 0) {
        ListItem() {
          Text('发送第一条消息后，对话会保存在这里')
            .fontColor($r('app.color.transparent_text')).fontSize(14).padding(12)
        }
      } else {
        ForEach(this.chats, (chat: ChatSummary) => {
          ListItem() {
            Row() {
              Column({ space: 6 }) {
                Text(chat.title).fontSize(16).fontColor($r('app.color.normal_text'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${this.timestamp(chat.updatedAt)}  ·  ${chat.count} 轮对话`)
                  .fontSize(13).fontColor($r('app.color.transparent_text'))
              }
              .alignItems(HorizontalAlign.Start).layoutWeight(1).padding(16)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                clicked: { .backgroundColor($r('app.color.press_background')) }
              })
              .onClick(() => this.openChat(chat.id))
              Button({ type: ButtonType.Circle }) {
                Image($r('app.media.trash_red')).width(18).height(18)
              }
              .width(44).height(44).backgroundColor(Color.Transparent)
              .accessibilityText('删除对话').onClick(() => this.confirmDelete(chat))
            }
            .padding({ right: 6 }).borderRadius(20)
            .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
            .backgroundBlurStyle(BackgroundImage.blurLevel)
            .clip(true)
          }
        }, (chat: ChatSummary) => `${chat.id}-${chat.count}-${chat.title}`)
      }
    }
    .width('100%').height('100%').padding({ left: 12, right: 12 })
    .contentStartOffset(8).contentEndOffset(80)
  }
}
