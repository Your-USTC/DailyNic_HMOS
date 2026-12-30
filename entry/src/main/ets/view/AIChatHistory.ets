import BackgroundImage from '../utils/BgImageManager';
import { chatAccent, onChatAccent } from './ChatTheme';
import { hostContext } from '../constants/BasicConstants';
import { aiChatStore, CHAT_CHANGED, ChatListPage, ChatSortOrder, ChatSummary } from '../utils/AIChatStore';

const PAGE_SIZE = 20;
const SEARCH_DEBOUNCE_MS = 300;

export interface ChatSortOption {
  label: string;
  order: ChatSortOrder;
  icon: Resource;
}

export const SORT_OPTIONS: ChatSortOption[] = [
  { label: '最近更新', order: 'recent', icon: $r('app.media.time_sort_down') },
  { label: '最早更新', order: 'oldest', icon: $r('app.media.time_sort_up') },
  { label: '按标题', order: 'title', icon: $r('app.media.files_name_drive') }
];

/** 对话历史数据源：配合 LazyForEach 按页懒创建卡片 */
class ChatHistorySource implements IDataSource {
  private list: ChatSummary[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.list.length;
  }

  getData(index: number): ChatSummary {
    return this.list[index];
  }

  /** 整表替换：首次加载、搜索、排序与变更刷新时调用 */
  reload(list: ChatSummary[]): void {
    this.list = list;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  /** 追加下一页，只通知新增条目，避免重建已加载的卡片 */
  append(items: ChatSummary[]): void {
    if (items.length === 0) return;
    const start = this.list.length;
    this.list = this.list.concat(items);
    for (let i = 0; i < this.listeners.length; i++) {
      for (let j = 0; j < items.length; j++) {
        this.listeners[i].onDataAdd(start + j);
      }
    }
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }
}

@Component
export struct AIChatHistory {
  openChat: (id: string) => void = () => {};
  /** 搜索词与排序下标由标题栏单向传入，变化时重新查询 */
  @Prop @Watch('onSearchTextChange') searchText: string = '';
  @Prop @Watch('onSortIndexChange') sortIndex: number = 0;
  @State private loading: boolean = true;
  @State private loadingMore: boolean = false;
  @State private failed: boolean = false;
  @State private hasMore: boolean = false;
  @State private count: number = 0;
  private source: ChatHistorySource = new ChatHistorySource();
  private scroller: Scroller = new Scroller();
  private request: number = 0;
  private searchTimer: number = -1;
  private onChanged = (): void => {
    this.refreshLoaded();
  };

  aboutToAppear(): void {
    hostContext().eventHub.on(CHAT_CHANGED, this.onChanged);
    this.reload(false, true);
  }

  aboutToDisappear(): void {
    hostContext().eventHub.off(CHAT_CHANGED, this.onChanged);
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    this.request++;
  }

  private query(offset: number, limit: number): Promise<ChatListPage> {
    return aiChatStore.list({
      keyword: this.searchText.trim(),
      sort: SORT_OPTIONS[this.sortIndex].order,
      offset: offset,
      limit: limit
    });
  }

  /** 从头加载第一页；搜索或排序变化时由 resetScroll 回到顶部 */
  private async reload(resetScroll: boolean, initial: boolean = false): Promise<void> {
    const request = ++this.request;
    if (initial) {
      this.loading = true;
    }
    this.loadingMore = false;
    this.failed = false;
    if (resetScroll && this.count > 0) {
      this.scroller.scrollEdge(Edge.Top);
    }
    try {
      const page = await this.query(0, PAGE_SIZE);
      if (request !== this.request) return;
      this.source.reload(page.chats);
      this.count = page.chats.length;
      this.hasMore = page.hasMore;
    } catch {
      if (request === this.request) {
        this.failed = true;
      }
    } finally {
      if (request === this.request) {
        this.loading = false;
      }
    }
  }

  /** 对话增删改后重读已加载范围，保持滚动位置与已加载页数 */
  private async refreshLoaded(): Promise<void> {
    const loaded = this.source.totalCount();
    if (loaded === 0) {
      this.reload(false, this.loading);
      return;
    }
    const request = ++this.request;
    this.loadingMore = false;
    try {
      const page = await this.query(0, loaded);
      if (request !== this.request) return;
      this.source.reload(page.chats);
      this.count = page.chats.length;
      this.hasMore = page.hasMore;
      this.failed = false;
    } catch {
      if (request === this.request) {
        this.failed = true;
      }
    }
  }

  private async loadMore(): Promise<void> {
    if (this.loading || this.loadingMore || !this.hasMore || this.failed) return;
    const request = this.request;
    const offset = this.source.totalCount();
    this.loadingMore = true;
    try {
      const page = await this.query(offset, PAGE_SIZE);
      if (request !== this.request) return;
      this.source.append(page.chats);
      this.count = this.source.totalCount();
      this.hasMore = page.hasMore;
    } catch {
      if (request === this.request) {
        this.getUIContext().getPromptAction().showToast({ message: '历史记录读取失败，请重试' });
      }
    } finally {
      if (request === this.request) {
        this.loadingMore = false;
      }
    }
  }

  onSearchTextChange(): void {
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
    }
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      this.reload(true);
    }, SEARCH_DEBOUNCE_MS);
  }

  onSortIndexChange(): void {
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    this.reload(true);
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

  @Builder
  chatCard(chat: ChatSummary) {
    Row() {
      Column({ space: 6 }) {
        Text(chat.title).fontSize(16).fontColor($r('app.color.normal_text'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (chat.snippet !== undefined && chat.snippet !== '') {
          Text(chat.snippet)
            .fontSize(13).fontColor($r('app.color.transparent_text'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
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

  build() {
    Column() {
      if (this.loading) {
        Column() {
          LoadingProgress().width(32).height(32)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.failed) {
        Column() {
          Button('历史记录读取失败，点击重试').backgroundColor(chatAccent()).fontColor(onChatAccent())
            .onClick(() => this.reload(false, true))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.count === 0) {
        Text(this.searchText.trim() === '' ? '发送第一条消息后，对话会保存在这里' : '没有找到匹配的对话')
          .fontColor($r('app.color.transparent_text')).fontSize(14).padding(12)
      } else {
        List({ space: 8, scroller: this.scroller }) {
          LazyForEach(this.source, (chat: ChatSummary) => {
            ListItem() {
              this.chatCard(chat)
            }
          }, (chat: ChatSummary) => `${chat.id}-${chat.count}-${chat.title}-${chat.updatedAt}-${chat.snippet ?? ''}`)

          if (this.loadingMore) {
            ListItem() {
              Row({ space: 8 }) {
                LoadingProgress().width(20).height(20)
                Text('加载中…').fontSize(13).fontColor($r('app.color.transparent_text'))
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(8)
            }
          } else if (this.hasMore) {
            ListItem() {
              Text('加载更多')
                .fontSize(13).fontColor(chatAccent())
                .padding(8)
                .onClick(() => this.loadMore())
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .contentEndOffset(80)
        .onReachEnd(() => this.loadMore())
        .clip(false) // 不裁剪越界内容，使上滑时列表穿到标题栏下方
        .cachedCount(3, true) // 缓存移出屏幕的列表项，穿透到标题栏下方时不消失
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }
    }
    .width('100%').height('100%').padding({ left: 12, right: 12 })
  }
}
