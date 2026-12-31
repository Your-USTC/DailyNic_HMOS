import { SecondClassActivity, SecondClassModule, SecondClassSnapshot } from '../utils/SecondClassStorage';
import * as SecondClassStorage from '../utils/SecondClassStorage';
import * as SecondClassReminder from '../utils/SecondClassReminder';
import { SecondClassRuleGroup, SECOND_CLASS_REMIND_UPDATED_EVENT } from '../utils/SecondClassReminder';
import BackgroundImage from '../utils/BgImageManager';
import { FULL_TIME_FORMAT, hostContext } from '../constants/BasicConstants';
import UnifiedPreferences, { SECOND_CLASS_REMIND_KEY } from '../utils/UnifyPreference';
import { AUTO_SYNC_UPDATED_EVENT } from '../utils/sync/AutoSyncManager';
import { LengthMetrics } from '@kit.ArkUI';
import { SimpleLink } from '../constants/Links';

@Extend(ListItemGroup)
function activityGroupStyle() {
  .divider({ strokeWidth: 0.6, color: $r('sys.color.comp_divider'), startMargin: 12, endMargin: 12 })
  .borderRadius(20)
  .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
  .backgroundBlurStyle(BackgroundImage.blurLevel)
  .clip(true)
}

const YOUNG_URL = 'https://id.ustc.edu.cn/cas/login?service=https:%2F%2Fyoung.ustc.edu.cn%2Flogin%2Fustc-h5-product%2Fpages%2Flogtransit%2Flogtransit';
/** 报名截止进入 24 小时内才标红 */
const DEADLINE_URGENT_MS = 24 * 60 * 60 * 1000;

/** 可报名列表的一行：规则标题行或一条活动；「全部可报名」模式下只有活动行 */
interface GroupRow {
  key: string;
  /** null 表示规则标题行 */
  activity: SecondClassActivity | null;
  ruleName: string;
  /** 标题行统计的活动数 */
  count: number;
}

/** 可报名列表数据源：配合 LazyForEach 按需创建行，避免一次建满上百个卡片而卡顿 */
class ActivitySource implements IDataSource {
  private list: GroupRow[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.list.length;
  }

  getData(index: number): GroupRow {
    return this.list[index];
  }

  /** 整表替换并通知重建；刷新与切换筛选时调用 */
  refresh(list: GroupRow[]): void {
    this.list = list;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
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

@Builder
export function SecondClassBuilder(name: string, param?: Object) {
  SecondClassPage();
}

/**
 * 第二课堂详情（设计 §7.4.3）：
 * 已报名活动默认全部展示且不参与筛选；未报名活动默认按规则筛选并分组展示，可切换为查看全部可报名。
 * 打开页面即视为已知晓命中项，首页提示条随之清除。
 */
@Entry
@Component
struct SecondClassPage {
  @State snapshot: SecondClassSnapshot = SecondClassStorage.getSnapshot();
  @State now: number = Date.now();
  @State applied: SecondClassActivity[] = [];
  @State openActivities: SecondClassActivity[] = [];
  @State filtered: SecondClassActivity[] = [];
  private groups: SecondClassRuleGroup[] = [];
  @State showAllOpen: boolean = false;
  @State ruleCount: number = 0;
  private openSource: ActivitySource = new ActivitySource();
  pathStack: NavPathStack = new NavPathStack();
  private autoSyncListener: ((sourceId: string) => void) | null = null;

  aboutToAppear(): void {
    this.ruleCount = SecondClassReminder.getRules().length;
    this.showAllOpen = this.ruleCount === 0;
    this.reload();
    this.autoSyncListener = (_sourceId: string): void => {
      this.reload();
    };
    hostContext().eventHub.on(AUTO_SYNC_UPDATED_EVENT, this.autoSyncListener);
  }

  aboutToDisappear(): void {
    const listener = this.autoSyncListener;
    if (listener !== null) {
      hostContext().eventHub.off(AUTO_SYNC_UPDATED_EVENT, listener);
      this.autoSyncListener = null;
    }
  }

  private reload(): void {
    this.now = Date.now();
    this.snapshot = SecondClassStorage.getSnapshot();
    this.ruleCount = SecondClassReminder.getRules().length;
    const evaluation = SecondClassReminder.evaluate(this.snapshot, this.now);
    this.groups = SecondClassReminder.groupHits(evaluation.hits);
    this.filtered = evaluation.activities;
    const applied: SecondClassActivity[] = [];
    const open: SecondClassActivity[] = [];
    for (let i = 0; i < this.snapshot.activities.length; i++) {
      const activity = this.snapshot.activities[i];
      // 快照可能过期：已结束项目一律不展示
      if (activity.endTime <= this.now) {
        continue;
      }
      if (activity.applied) {
        applied.push(activity);
      } else if (activity.applyEndTime === undefined || activity.applyEndTime > this.now) {
        open.push(activity);
      }
    }
    this.applied = applied;
    this.openActivities = open;
    this.refreshOpenSource();
    if (this.ruleCount > 0 && UnifiedPreferences.getBoolSync(SECOND_CLASS_REMIND_KEY, false) &&
      evaluation.hits.length > 0) {
      SecondClassReminder.acknowledge(evaluation.hits, this.now);
      hostContext().eventHub.emit(SECOND_CLASS_REMIND_UPDATED_EVENT);
    }
  }

  private refreshOpenSource(): void {
    this.openSource.refresh(this.showAllOpen ? this.allOpenRows() : this.groupedRows());
  }

  /** 全部可报名：纯活动行，无规则标题 */
  private allOpenRows(): GroupRow[] {
    const rows: GroupRow[] = [];
    for (let i = 0; i < this.openActivities.length; i++) {
      const activity = this.openActivities[i];
      rows.push({ key: activity.id, activity: activity, ruleName: '', count: 0 });
    }
    return rows;
  }

  /** 筛选视图：按规则分组，规则标题行后接命中活动 */
  private groupedRows(): GroupRow[] {
    const rows: GroupRow[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      const group = this.groups[i];
      rows.push({ key: `header-${group.ruleId}`, activity: null, ruleName: group.ruleName,
        count: group.activities.length });
      for (let j = 0; j < group.activities.length; j++) {
        const activity = group.activities[j];
        rows.push({ key: `${group.ruleId}-${activity.id}`, activity: activity, ruleName: group.ruleName, count: 0 });
      }
    }
    return rows;
  }

  private pad(value: number): string {
    return value.toString().padStart(2, '0');
  }

  private formatRange(activity: SecondClassActivity): string {
    const start = new Date(activity.startTime);
    const end = new Date(activity.endTime);
    const sameDay = start.getFullYear() === end.getFullYear() && start.getMonth() === end.getMonth() &&
      start.getDate() === end.getDate();
    const startText = `${start.getMonth() + 1}月${start.getDate()}日 ${this.pad(start.getHours())}:${this.pad(start.getMinutes())}`;
    if (sameDay) {
      return `${startText}~${this.pad(end.getHours())}:${this.pad(end.getMinutes())}`;
    }
    return `${startText} ~ ${end.getMonth() + 1}月${end.getDate()}日 ${this.pad(end.getHours())}:${this.pad(end.getMinutes())}`;
  }

  private statusLabel(activity: SecondClassActivity): string {
    if (activity.status === 'checked_in') {
      return '已签到';
    }
    if (activity.applied || activity.status === 'registered') {
      return '已报名';
    }
    return '报名中';
  }

  private applyDeadline(activity: SecondClassActivity): string {
    const deadline = activity.applyEndTime;
    if (activity.applied || deadline === undefined) {
      return '';
    }
    const date = new Date(deadline);
    return `报名截止 ${date.getMonth() + 1}月${date.getDate()}日 ${this.pad(date.getHours())}:${this.pad(date.getMinutes())}`;
  }

  private deadlineUrgent(activity: SecondClassActivity): boolean {
    const deadline = activity.applyEndTime;
    return deadline !== undefined && deadline > this.now && deadline - this.now <= DEADLINE_URGENT_MS;
  }

  private moduleSummary(module: SecondClassModule): string {
    if (module.required !== undefined && module.required > 0) {
      return `${module.name} ${module.earned}/${module.required}`;
    }
    return `${module.name} ${module.earned}`;
  }

  /** 活动详情深链；登录态由功能页「青春科大」登录后留在 Web 存储里，这里直接打开 */
  private projectUrl(activity: SecondClassActivity): string {
    return `https://young.ustc.edu.cn/login/ustc-h5-product/pagesA/projectdt/projectdt?id=${encodeURIComponent(activity.id)}&come=active&status=26`;
  }

  @Builder
  activityCard(activity: SecondClassActivity) {
    Column({ space: 3 }) {
      Row({ space: 6 }) {
        Text(activity.title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.normal_text'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.statusLabel(activity))
          .fontSize(11)
          .fontColor(BackgroundImage.accentForegroundColor)
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .borderRadius(10)
          .border({ width: 1, color: BackgroundImage.accentForegroundColor })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (activity.category !== '') {
        Text(`\udb81\ude5a ${activity.category}`)
          .fontSize(13)
          .fontColor($r('app.color.transparent_text'))
      }
      Text(`\udb80\udfdc ${this.formatRange(activity)}`)
        .fontSize(13)
      if (activity.location !== '') {
        Text(`\udb80\uddb8 ${activity.location}`)
          .fontSize(13)
      }
      if (this.applyDeadline(activity) !== '') {
        Text(this.applyDeadline(activity))
          .fontSize(12)
          .fontColor(this.deadlineUrgent(activity) ? $r('app.color.red') : $r('app.color.transparent_text'))
      }
    }
    .width('100%')
    .padding(12)
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      this.pathStack.pushPath({
        name: 'SecondClassWeb',
        param: { title: "项目详情", url: this.projectUrl(activity) } as SimpleLink
      });
    })
  }

  @Builder
  summaryCard() {
    Column({ space: 6 }) {
      Row() {
        Text('已获学时')
          .fontSize(15)
          .fontColor($r('app.color.normal_text'))
          .layoutWeight(1)
        Text(this.snapshot.totalEarned.toString())
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(BackgroundImage.accentForegroundColor)
      }
      .width('100%')

      if (this.snapshot.modules.length > 0) {
        Flex({ wrap: FlexWrap.Wrap, space: {main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6)}, alignItems: ItemAlign.Center }) {
          ForEach(this.snapshot.modules, (module: SecondClassModule) => {
            Text(this.moduleSummary(module))
              .fontSize(12)
              .fontColor($r('app.color.normal_text'))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(12)
              .backgroundColor($r('app.color.list_item_count_background'))
          })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(20)
  }

  @Builder
  groupRow(row: GroupRow) {
    if (row.activity !== null) {
      this.activityCard(row.activity)
    } else {
      Row({ space: 6 }) {
        Text(row.ruleName)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(BackgroundImage.accentForegroundColor)
        Text(`${row.count} 项`)
          .fontSize(12)
          .fontColor($r('app.color.transparent_text'))
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    }
  }

  /** 分组吸顶标题：需要自带底色/磨砂，否则吸顶时下方滚动内容会从文字间透出 */
  @Builder
  sectionHeader(title: string, countText: string, toggle: boolean, hasItems: boolean) {
    Row() {
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.normal_text'))
        .layoutWeight(1)
      Text(countText)
        .fontSize(12)
        .fontColor($r('app.color.transparent_text'))
      if (toggle) {
        Text(this.showAllOpen ? '只看筛选' : '查看全部')
          .fontSize(13)
          .fontColor(BackgroundImage.accentForegroundColor)
          .margin({ left: 10 })
          .onClick(() => {
            this.showAllOpen = !this.showAllOpen;
            this.refreshOpenSource();
          })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderWidth({ bottom: hasItems ? 0.6 : 0 })
    .borderColor($r('sys.color.comp_divider'))
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
  }

  private visibleOpen(): SecondClassActivity[] {
    return this.showAllOpen ? this.openActivities : this.filtered;
  }

  menuItems: Array<NavigationMenuItem> = [
    {
      value: '提醒规则',
      icon: $r('app.media.bell'),
      action: () => this.pathStack.pushPath({ name: 'SecondClassRulePage' })
    },
    {
      value: '打开青春科大',
      icon: $r('app.media.route_plan'),
      action: () => this.pathStack.pushPath({ name: "Webview", param: { title: '青春科大', url: YOUNG_URL } as SimpleLink })
    }
  ]

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        this.summaryCard()
        List({ space: 12 }) {
          ListItemGroup({
            header: this.sectionHeader('已报名活动',
              this.applied.length > 0 ? `共 ${this.applied.length} 项` : '暂无未结束的已报名活动', false, this.applied.length > 0)
          }) {
            ForEach(this.applied, (activity: SecondClassActivity) => {
              ListItem() {
                this.activityCard(activity)
              }
            }, (activity: SecondClassActivity) => activity.id)
          }
          .activityGroupStyle()

          // 两种视图共用同一数据源：筛选为规则分组行，全部为纯活动行
          ListItemGroup({
            header: this.sectionHeader(this.showAllOpen ? '全部可报名项目' : '符合筛选的未报名项目',
              `共 ${this.visibleOpen().length} 项`, this.ruleCount > 0, this.visibleOpen().length > 0)
          }) {
            LazyForEach(this.openSource, (row: GroupRow) => {
              ListItem() {
                this.groupRow(row)
              }
            }, (row: GroupRow) => row.key)
          }
          .activityGroupStyle()

          if (this.visibleOpen().length === 0) {
            ListItem() {
              Column() {
                Column() {
                  Image($r('app.media.finding'))
                    .width(128)
                    .interpolation(ImageInterpolation.Medium)
                    .draggable(false)
                    .margin({ bottom: 6 })
                  Text(this.ruleCount === 0 ? '暂无可报名项目——\n是因为没开自动更新\n还是筛选条件太严？' : '当前规则没有命中可报名项目')
                    .fontSize(18)
                    .textAlign(TextAlign.Center)
                }
                .justifyContent(FlexAlign.Center)
                .backgroundBlurStyle(BackgroundImage.blurLevel)
                .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.normal_background') : undefined)
                .padding({
                  top: 5,
                  left: 10,
                  right: 10,
                  bottom: 10
                })
                .borderRadius(12)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .sticky(StickyStyle.Header)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .borderRadius({ topLeft: 20, topRight: 20 })
        .contentEndOffset(12)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      }
      .padding({ left: 12, right: 12, top: 12 })
      .width('100%')
      .height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({
      main: '第二课堂',
      sub: this.snapshot.fetchedAt > 0
        ? `\udb80\udfd5 ${new Date(this.snapshot.fetchedAt).toLocaleString('zh-cn', FULL_TIME_FORMAT)}`
        : undefined
    }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .backButtonIcon($r('app.media.close'))
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
    .menus(this.menuItems)
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
  }
}
