import { SecondClassActivity, SecondClassModule, SecondClassSnapshot } from '../utils/SecondClassStorage';
import * as SecondClassStorage from '../utils/SecondClassStorage';
import * as SecondClassReminder from '../utils/SecondClassReminder';
import { SecondClassRuleGroup, SECOND_CLASS_REMIND_UPDATED_EVENT } from '../utils/SecondClassReminder';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import { hostContext } from '../constants/BasicConstants';
import { pushNewUrl } from '../utils/PageRouter';
import UnifiedPreferences, { SECOND_CLASS_REMIND_KEY } from '../utils/UnifyPreference';
import { AUTO_SYNC_UPDATED_EVENT } from '../utils/sync/AutoSyncManager';

const YOUNG_URL = 'https://young.ustc.edu.cn/login';

/** 活动卡片数据源：配合 LazyForEach 按需创建卡片，避免一次建满上百个卡片而卡顿 */
class ActivitySource implements IDataSource {
  private list: SecondClassActivity[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.list.length;
  }

  getData(index: number): SecondClassActivity {
    return this.list[index];
  }

  /** 整表替换并通知重建；刷新与筛选切换时调用 */
  refresh(list: SecondClassActivity[]): void {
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

/** 规则分组区的一行：规则标题行或该规则命中的一条活动 */
interface GroupRow {
  key: string;
  /** null 表示规则标题行 */
  activity: SecondClassActivity | null;
  ruleName: string;
  /** 标题行统计的活动数 */
  count: number;
}

@Builder
export function SecondClassBuilder(name: string, param?: Object) {
  SecondClassPage();
}

/**
 * 第二课堂详情（设计 §7.4.3）：
 * 已报名活动默认全部展示且不参与筛选；未报名活动默认按规则筛选，可切换为查看全部可报名。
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
  @State groups: SecondClassRuleGroup[] = [];
  @State groupRows: GroupRow[] = [];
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
      } else {
        open.push(activity);
      }
    }
    this.applied = applied;
    this.openActivities = open;
    this.refreshOpenSource();
    this.refreshGroupRows();
    if (this.ruleCount > 0 && UnifiedPreferences.getBoolSync(SECOND_CLASS_REMIND_KEY, false) &&
      evaluation.hits.length > 0) {
      SecondClassReminder.acknowledge(evaluation.hits, this.now);
      hostContext().eventHub.emit(SECOND_CLASS_REMIND_UPDATED_EVENT);
    }
  }

  private refreshOpenSource(): void {
    this.openSource.refresh(this.showAllOpen ? this.openActivities : this.filtered);
  }

  private refreshGroupRows(): void {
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
    this.groupRows = rows;
  }

  private accentColor(): string {
    const index: number = Math.min(presetColor.length - 1, Math.max(0, Math.trunc(BackgroundImage.themeColor)));
    return presetColor[index].accentColor;
  }

  private pad(value: number): string {
    return value.toString().padStart(2, '0');
  }

  private formatDay(timestamp: number): string {
    const date = new Date(timestamp);
    return `${date.getMonth() + 1}月${date.getDate()}日`;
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

  private moduleSummary(module: SecondClassModule): string {
    if (module.required !== undefined && module.required > 0) {
      return `${module.name} ${module.earned}/${module.required}`;
    }
    return `${module.name} ${module.earned}`;
  }

  @Builder
  sectionTitle(title: string, desc: string) {
    Row() {
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.normal_text'))
        .layoutWeight(1)
      if (desc !== '') {
        Text(desc)
          .fontSize(12)
          .fontColor($r('app.color.transparent_text'))
      }
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 8, bottom: 2 })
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
          .fontColor(this.accentColor())
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .borderRadius(10)
          .border({ width: 1, color: this.accentColor() })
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
          .fontColor($r('app.color.red'))
      }
    }
    .width('100%')
    .padding(12)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000')
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(16)
  }

  @Builder
  summaryCard() {
    Column({ space: 6 }) {
      Row() {
        Text('已获学时')
          .fontSize(15)
          .fontColor($r('app.color.normal_text'))
        Blank()
        Text(this.snapshot.totalEarned.toString())
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.accentColor())
      }
      .width('100%')

      if (this.snapshot.modules.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.snapshot.modules, (module: SecondClassModule) => {
            Text(this.moduleSummary(module))
              .fontSize(12)
              .fontColor($r('app.color.normal_text'))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .margin({ right: 6, top: 4 })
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
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000')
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
          .fontColor(this.accentColor())
        Text(`${row.count} 项`)
          .fontSize(12)
          .fontColor($r('app.color.transparent_text'))
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6, bottom: 2 })
    }
  }

  private visibleOpen(): SecondClassActivity[] {
    return this.showAllOpen ? this.openActivities : this.filtered;
  }

  build() {
    NavDestination() {
      List({ space: 10 }) {
        ListItem() {
          this.summaryCard()
        }

        if (this.groups.length > 0) {
          ListItem() {
            this.sectionTitle('符合筛选条件', `共 ${this.filtered.length} 个未报名项目`)
          }
          ForEach(this.groupRows, (row: GroupRow) => {
            ListItem() {
              this.groupRow(row)
            }
          }, (row: GroupRow) => row.key)
        }

        ListItem() {
          this.sectionTitle('已报名活动', this.applied.length > 0 ? `共 ${this.applied.length} 项` : '暂无未结束的已报名活动')
        }
        ForEach(this.applied, (activity: SecondClassActivity) => {
          ListItem() {
            this.activityCard(activity)
          }
        }, (activity: SecondClassActivity) => activity.id)

        ListItem() {
          Row() {
            Text(this.showAllOpen ? '全部可报名项目' : '符合筛选的未报名项目')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .layoutWeight(1)
            Text(`共 ${this.visibleOpen().length} 项`)
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
            if (this.ruleCount > 0) {
              Text(this.showAllOpen ? '只看筛选' : '查看全部')
                .fontSize(13)
                .fontColor(this.accentColor())
                .margin({ left: 10 })
                .onClick(() => {
                  this.showAllOpen = !this.showAllOpen;
                  this.refreshOpenSource();
                })
            }
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 8, bottom: 2 })
        }
        // 一个 List 只对第一个 LazyForEach 生效，故仅「可报名项目」用懒加载，其余用 ForEach
        LazyForEach(this.openSource, (activity: SecondClassActivity) => {
          ListItem() {
            this.activityCard(activity)
          }
        }, (activity: SecondClassActivity) => activity.id)
        if (this.visibleOpen().length === 0) {
          ListItem() {
            Text(this.ruleCount === 0 ? '暂无可报名项目，可在设置页配置筛选规则' : '当前规则没有命中可报名项目')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(16)
          }
        }

        ListItem() {
          Button('打开青春科大', { buttonStyle: ButtonStyleMode.NORMAL })
            .width('100%')
            .height(40)
            .fontSize(16)
            .fontColor(Color.White)
            .backgroundColor(this.accentColor())
            .onClick(() => {
              pushNewUrl('青春科大', YOUNG_URL, this.pathStack);
            })
        }
        .margin({ top: 8 })

        if (this.snapshot.fetchedAt > 0) {
          ListItem() {
            Text(`数据更新于 ${this.formatDay(this.snapshot.fetchedAt)} ${this.pad(new Date(this.snapshot.fetchedAt).getHours())}:${this.pad(new Date(this.snapshot.fetchedAt).getMinutes())}`)
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .padding({ left: 12, right: 12 })
      .contentStartOffset(4)
      .contentEndOffset(16)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title('第二课堂', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : '#0000')
    })
    .backButtonIcon($r('app.media.close'))
    .backgroundColor(BackgroundImage.showImage ? '#0000' : $r('app.color.normal_background'))
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
  }
}
