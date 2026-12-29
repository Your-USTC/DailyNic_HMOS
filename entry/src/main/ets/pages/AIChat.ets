import { webview } from '@kit.ArkWeb';
import { hostContext } from '../constants/BasicConstants';
import { aiChatStore, CHAT_CHANGED, ChatTurn } from '../utils/AIChatStore';

@Builder
export function AIChatBuilder(name: string, param?: string) {
  AIChat({ chatId: param ?? '' })
}

const EXAMPLES: ChatTurn[] = [
  {
    question: '用直觉解释一下什么是导数',
    answer: '想象你正在骑车。全程距离除以用时，得到平均速度。如果只看某一秒，再缩短到这一秒中的一小段，平均速度就越来越接近车速表上的读数。\n\n这个**瞬时速度**就是路程 $s(t)$ 对时间的导数：\n\n$$\nv(t)=\\lim_{h\\to 0}\\frac{s(t+h)-s(t)}{h}\n$$'
  },
  {
    question: '帮我安排两小时的高数复习',
    answer: '1. **前 20 分钟**，合上书默写本章的定义和定理。\n2. 接着用 **60 分钟**限时做题，给卡住的题做标记。\n3. 休息 10 分钟。\n4. **最后 30 分钟**，核对答案并独立重做一道错题。'
  },
  {
    question: '怎么写一封预约答疑的邮件？',
    answer: '主题：预约本周高数答疑\n\n老师您好！我是您高数课上的学生。关于这周作业的第三题，我在判断能否交换积分次序时遇到了困难。请问周三下午方便占用您十分钟请教一下吗？我会带上自己的解题过程。\n\n谢谢老师！'
  }
];

@Component
struct AIChat {
  @State private draft: string = '';
  chatId: string = '';
  @State private messages: ChatTurn[] = [];
  @State private loading: boolean = false;
  @State private loadFailed: boolean = false;
  @State private saving: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private ready: boolean = false;
  @State private renderFailed: boolean = false;

  private onChanged = (deletedId: string): void => {
    if (deletedId && deletedId === this.chatId) {
      this.newChat();
    }
  };

  aboutToAppear(): void {
    hostContext().eventHub.on(CHAT_CHANGED, this.onChanged);
    if (this.chatId) {
      this.restore();
    }
  }

  aboutToDisappear(): void {
    hostContext().eventHub.off(CHAT_CHANGED, this.onChanged);
  }

  private newChat(): void {
    this.chatId = '';
    this.loading = false;
    this.loadFailed = false;
    this.messages = [];
    this.render([], true);
    this.draft = '';
    this.input.stopEditing();
  }

  private async restore(): Promise<void> {
    const id = this.chatId;
    this.loading = true;
    this.loadFailed = false;
    try {
      const turns = await aiChatStore.load(id);
      if (id !== this.chatId) return;
      this.messages = turns;
      this.render(turns, true);
    } catch {
      if (id === this.chatId) this.loadFailed = true;
    } finally {
      this.loading = false;
    }
  }

  private render(turns: ChatTurn[], reset: boolean): void {
    if (!this.ready) {
      return;
    }
    this.controller.runJavaScript(`window.renderChat(${JSON.stringify(turns)}, ${reset})`)
      .catch(() => {
        this.renderFailed = true;
      });
  }

  private input: TextAreaController = new TextAreaController();

  private async send(text: string): Promise<void> {
    const question = text.trim();
    if (!question || this.saving || this.loading || this.loadFailed) {
      return;
    }
    const example = EXAMPLES.find((item: ChatTurn) => item.question === question);
    const turn: ChatTurn = {
      question: question,
      answer: example?.answer ?? '当前是本地演示，暂时只能回答首页的三个示例问题。'
    };
    const id = this.chatId;
    this.saving = true;
    try {
      const savedId = await aiChatStore.append(id, turn);
      if (id !== this.chatId) return;
      this.chatId = savedId;
      this.messages.push(turn);
      this.render([turn], false);
      this.draft = '';
      this.input.stopEditing();
    } catch {
      this.draft = question;
      this.getUIContext().getPromptAction().showToast({ message: '对话保存失败，请重试' });
    } finally {
      this.saving = false;
    }
  }

  @Builder
  welcome() {
    Column({ space: 12 }) {
      Image($r('app.media.AIZhuShou'))
        .width(64).height(64).borderRadius(18)
      Text('今天想学点什么？')
        .fontSize(24).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.normal_text'))
      Text('选一个问题，体验示例对话')
        .fontSize(14).fontColor($r('app.color.transparent_text'))
        .margin({ bottom: 12 })
      ForEach(EXAMPLES, (item: ChatTurn) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            Text(item.question)
              .layoutWeight(1).fontSize(16).fontColor($r('app.color.normal_text'))
            Image($r('sys.media.ohos_ic_public_arrow_right'))
              .width(16).height(16).fillColor($r('app.color.active_text'))
          }
          .padding(16)
        }
        .width('100%').borderRadius(16)
        .backgroundColor($r('app.color.grid_background'))
        .onClick(() => this.send(item.question))
      }, (item: ChatTurn) => item.question)
    }
    .width('100%').constraintSize({ maxWidth: 480 })
    .padding({ top: 36, bottom: 16 })
  }

  build() {
    NavDestination() {
      Column({ space: 10 }) {
        Stack() {
          Web({ src: $rawfile('chat/index.html'), controller: this.controller })
            .width('100%').height('100%')
            .javaScriptAccess(true)
            .darkMode(WebDarkMode.Auto)
            .backgroundColor($r('app.color.normal_background'))
            .visibility(this.messages.length > 0 ? Visibility.Visible : Visibility.Hidden)
            .onPageBegin(() => this.ready = false)
            .onPageEnd(() => {
              this.ready = true;
              this.renderFailed = false;
              this.render(this.messages, true);
            })
          if (this.loading) {
            LoadingProgress().width(36).height(36)
          } else if (this.loadFailed) {
            Button('读取失败，点击重试').onClick(() => this.restore())
          } else if (this.messages.length === 0) {
            Scroll() {
              this.welcome()
            }
            .width('100%').height('100%').align(Alignment.Top)
          } else if (this.renderFailed) {
            Button('对话加载失败，点击重试')
              .onClick(() => this.controller.refresh())
          }
        }
        .layoutWeight(1).width('100%')
        Row({ space: 8 }) {
          TextArea({ text: this.draft, controller: this.input, placeholder: '输入问题…' })
            .layoutWeight(1).maxLines(5).fontSize(16)
            .backgroundColor(Color.Transparent)
            .onChange((value: string) => this.draft = value)
          Button('发送')
            .height(40).fontSize(15).fontColor(Color.White)
            .backgroundColor('#2459CA')
            .enabled(this.draft.trim().length > 0)
            .onClick(() => this.send(this.draft))
        }
        .width('100%').padding(8).borderRadius(24)
        .enabled(!this.saving && !this.loading && !this.loadFailed)
        .backgroundColor($r('app.color.grid_background'))
        .alignItems(VerticalAlign.Bottom)
        Text('本地演示 · 未连接 AI 服务 · 对话保存在本机')
          .fontSize(12).fontColor($r('app.color.transparent_text'))
      }
      .width('100%').constraintSize({ maxWidth: 760 }).height('100%')
      .padding({ left: 16, right: 16, bottom: 12 })
    }
    .title('AI 对话')
    .menus([{ value: '新对话', icon: $r('app.media.doc_plaintext_and_pencil'), action: () => {
      if (!this.saving) this.newChat();
    } }])
    .backgroundColor($r('app.color.normal_background'))
  }
}
