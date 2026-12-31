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

function chatDate(date: Date): string {
  return `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()}`;
}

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

class ChatGroup {
  date: string;
  source: ChatHistorySource;
  collapsed: boolean;

  constructor(date: string, source: ChatHistorySource, collapsed: boolean = false) {
    this.date = date;
    this.source = source;
    this.collapsed = collapsed;
  }
}

function chatKey(chat: ChatSummary): string {
  return `${chat.id}-${chat.count}-${chat.title}-${chat.updatedAt}-${chat.snippet ?? ''}`;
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
  @State private groups: ChatGroup[] = [];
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

  private toggleGroup(date: string): void {
    this.groups = this.groups.map((group: ChatGroup) =>
      group.date === date ? new ChatGroup(date, group.source, !group.collapsed) : group);
  }

  /** 每个日期复用独立数据源，跨页时只追加尾组。返回是否新增了可见内容。 */
  private applyPage(page: ChatListPage, append: boolean, resetGroups: boolean = false): boolean {
    this.count = (append ? this.count : 0) + page.chats.length;
    this.hasMore = page.hasMore && page.chats.length > 0;
    if (SORT_OPTIONS[this.sortIndex].order === 'title') {
      this.groups = [];
      if (append) {
        this.source.append(page.chats);
      } else {
        this.source.reload(page.chats);
      }
      return true;
    }

    const byDate = new Map<string, ChatSummary[]>();
    for (const chat of page.chats) {
      const date = chatDate(new Date(chat.updatedAt));
      const items = byDate.get(date);
      if (items) {
        items.push(chat);
      } else {
        byDate.set(date, [chat]);
      }
    }

    const previous = new Map<string, ChatGroup>();
    for (const group of this.groups) {
      previous.set(group.date, group);
    }
    const groups: ChatGroup[] = append ? this.groups.slice() : [];
    let visible = false;
    byDate.forEach((items: ChatSummary[], date: string) => {
      const existing = previous.get(date);
      if (append && existing) {
        existing.source.append(items);
        if (!existing.collapsed) visible = true;
      } else {
        const source = existing?.source ?? new ChatHistorySource();
        source.reload(items);
        groups.push(new ChatGroup(date, source, !resetGroups && (existing?.collapsed ?? false)));
        visible = true;
      }
    });
    this.groups = groups;
    return visible;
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
      this.applyPage(page, false, resetScroll);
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
    const loaded = this.count;
    if (loaded === 0) {
      this.reload(false, this.loading);
      return;
    }
    const request = ++this.request;
    this.loadingMore = false;
    try {
      const page = await this.query(0, loaded);
      if (request !== this.request) return;
      this.applyPage(page, false);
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
    let visible = false;
    this.loadingMore = true;
    try {
      // 整页都属于已折叠的日期时，继续寻找下一组。
      do {
        const page = await this.query(this.count, PAGE_SIZE);
        if (request !== this.request) return;
        visible = this.applyPage(page, true);
      } while (this.hasMore && !visible);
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
    return `${chatDate(date)} ` +
      `${date.getHours()}:${date.getMinutes().toString().padStart(2, '0')}`;
  }

  @Builder
  dateHeader(header: ChatGroup) {
    Row({ space: 8 }) {
      Text(header.date).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.normal_text')).layoutWeight(1)
      Image($r('sys.media.ohos_ic_public_arrow_right'))
        .width(16).height(16).fillColor($r('app.color.transparent_text'))
        .rotate({ angle: header.collapsed ? 0 : 90 })
    }
    .width('100%').height(44).padding({ left: 16, right: 16 })
    .backgroundColor($r('app.color.grid_background'))
    .accessibilityText(`${header.collapsed ? '展开' : '折叠'}${header.date}的对话`)
    .onClick(() => this.toggleGroup(header.date))
  }

  @Builder
  chatCard(chat: ChatSummary) {
    Row({ space: 8 }) {
      Column({ space: 6 }) {
        Text(chat.title).fontSize(16).fontColor($r('app.color.normal_text'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (chat.snippet !== undefined && chat.snippet !== '') {
          Text(chat.snippet)
            .fontSize(13).fontColor($r('app.color.transparent_text'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text(`${this.timestamp(chat.updatedAt)}  |  ${chat.count} 轮对话`)
          .fontSize(13).fontColor($r('app.color.transparent_text'))
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.trash_red')).width(22).height(22)
      }
      .width(40).height(40)
      .accessibilityText('删除对话').onClick(() => this.confirmDelete(chat))
    }
    .padding(16)
    .onClick(() => this.openChat(chat.id))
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
      } else if (this.failed || this.count === 0) {
        Scroll() {
          Column({ space: 12 }) {
            Image(this.failed ? $r('app.media.error_board') :
              (this.searchText.trim() ? $r('app.media.dizzy') : $r('app.media.lying_on_lounge')))
              .width(150)
              .height(this.failed || !this.searchText.trim() ? 100 : 150)
              .objectFit(ImageFit.Contain)
              .interpolation(ImageInterpolation.Medium)
              .draggable(false)
            if (this.failed) {
              Button('历史记录读取失败，点击重试').backgroundColor(chatAccent()).fontColor(onChatAccent())
                .onClick(() => this.reload(false, true))
            } else {
              Text(this.searchText.trim() === '' ? '发送第一条消息后，对话会保存在这里' : '没有找到匹配的对话')
                .fontColor($r('app.color.transparent_text')).fontSize(14)
                .textAlign(TextAlign.Center)
            }
          }
          .width('100%')
          .padding({ top: 15, bottom: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(this.failed ? Alignment.Center : Alignment.Top)
        .scrollBar(BarState.Off)
      } else {
        List({ space: 8, scroller: this.scroller }) {
          if (this.groups.length > 0) {
            ForEach(this.groups, (group: ChatGroup) => {
              ListItemGroup({ header: this.dateHeader(group) }) {
                if (!group.collapsed) {
                  LazyForEach(group.source, (chat: ChatSummary) => {
                    ListItem() {
                      this.chatCard(chat)
                    }
                  }, chatKey)
                }
              }
              .divider({ strokeWidth: 0.6, color: $r('sys.color.comp_divider'), startMargin: 16, endMargin: 16 })
              .backgroundColor($r('app.color.grid_background'))
              .borderRadius(20)
              .clip(true)
            }, (group: ChatGroup) => `${group.date}-${group.collapsed}`)
          } else {
            LazyForEach(this.source, (chat: ChatSummary) => {
              ListItem() {
                this.chatCard(chat)
              }
              .borderRadius(20)
              .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
              .backgroundBlurStyle(BackgroundImage.blurLevel)
              .clip(true)
            }, chatKey)
          }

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
                .fontSize(13).fontColor(BackgroundImage.accentForegroundColor)
                .padding(8)
                .onClick(() => this.loadMore())
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .sticky(StickyStyle.Header)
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
