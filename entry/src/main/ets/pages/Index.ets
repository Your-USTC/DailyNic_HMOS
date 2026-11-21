
import { common } from '@kit.AbilityKit'
import { LengthUnit } from '@kit.ArkUI'

import * as ScheduleSources from '../constants/ScheduleSources'
import SettingsData, { SettingId, toggleConfigOf } from '../constants/SettingsSources'

import { CheckInTools } from '../utils/CheckIn'
import { examAttribute } from '../utils/ExamStorage';
import examManager from '../utils/ExamManager'
import * as FunctionOrder from '../utils/FunctionOrder'
import ScheduleManager from '../utils/Classes/ScheduleManager'
import * as tools from '../utils/tools'
import UnifiedPreferences, {
  AUTO_SYNC_ENABLED_KEY, millisecondsPerWeek, SECOND_CLASS_REMIND_KEY, SHOW_SECOND_CLASS_KEY
} from '../utils/UnifyPreference'
import AutoSyncManager, { AUTO_SYNC_UPDATED_EVENT } from '../utils/sync/AutoSyncManager'
import WriteCalendar from '../utils/WriteCalendar'
import { TodoItem, TodoType, IndexedTodoItem, filterItems, getEffectiveTime, todoTimeDescription } from '../utils/TodoStorage'
import * as SecondClassStorage from '../utils/SecondClassStorage';
import { SecondClassActivity } from '../utils/SecondClassStorage';
import * as SecondClassReminder from '../utils/SecondClassReminder';
import { SECOND_CLASS_REMIND_UPDATED_EVENT } from '../utils/SecondClassReminder';

import BackgroundImage, { presetColor } from '../utils/BgImageManager'
import { GridComponent, MostRecentComponent } from '../view/GridComponent'
import { CardContainer } from '../view/home/CardContainer'
import PasswordDialog from '../view/PasswordDialog'
import ItemData from '../view/SettingsComponent'

import display from '@ohos.display'
import { WantAbility } from '../utils/WantAbility'
import { currentAppVersion, initHostContext, deviceType, hostContext } from '../constants/BasicConstants'
import { hdsMaterial, HdsTabs, HdsTabsController } from '@kit.UIDesignKit'
import accountInfoProvider from '../utils/Encryption'
import { LinkSet, LINK, MultiLink } from '../constants/Links'
import { pushIndexPage, pushNewUrl } from '../utils/PageRouter'
import { SearchResultItem, doSearch, SearchResultComponent } from '../view/FunctionSearch'
// import { SplitPlaceholder } from '../view/SplitPlaceholder'

function secondClassTimeText(timestamp: number): string {
  const date = new Date(timestamp);
  const now = new Date();
  const hh = date.getHours().toString().padStart(2, '0');
  const mm = date.getMinutes().toString().padStart(2, '0');
  if (date.getFullYear() === now.getFullYear()) {
    return `${date.getMonth() + 1}月${date.getDate()}日 ${hh}:${mm}`;
  }
  return `${date.getFullYear()}年${date.getMonth() + 1}月${date.getDate()}日 ${hh}:${mm}`;
}

function secondClassCountdown(start: number, now: number): string {
  const diff = start - now;
  if (diff <= 0) {
    return '进行中';
  }
  const days = Math.floor(diff / 86400000);
  const hours = Math.floor((diff % 86400000) / 3600000);
  const minutes = Math.floor((diff % 3600000) / 60000);
  if (days > 0) {
    return `${days} 天 ${hours} 时后`;
  }
  if (hours > 0) {
    return `${hours} 时 ${minutes} 分后`;
  }
  return `${minutes} 分后`;
}

// 滚动条参数
enum ScrollPosition {
  start = 0,
  center = 1,
  end = 2
}

// 主界面UI
@Entry
@Component
struct Index {
  private windowRect: display.Display = display.getDefaultDisplaySync();

  @State currentIndex: number = 0; // 当前标签索引 (从0开始), 初始值即为默认标签索引
  private tabsController: HdsTabsController = new HdsTabsController();

  @Provide displayUsername: string = accountInfoProvider.getUID();
  dialogController: CustomDialogController = new CustomDialogController({
    builder: PasswordDialog({
      isFromSetting: true,
    }),
    autoCancel: false,
    gridCount: 4
  });

  /**
   * 函数: 构建 Tab 按钮
   * @param title 按钮文字
   * @param index 标签索引 (从0开始)
   * @param selectedImg 按钮图片 (选中时)
   * @param normalImg 按钮图片 (未选中时)
   */
  @Builder tabBuilder(title: string | Resource, index: number, selectedImg: Resource, normalImg: Resource) {
    Column() {
      // 按钮图片
      Image(this.currentIndex === index ? selectedImg : normalImg)
        .width(28)
        .height(28)
        .objectFit(ImageFit.Contain)
        .draggable(false)
      // 按钮文字
      Text(title)
        .fontSize(10)
        .fontColor(this.currentIndex === index ? $r('app.color.active_text') : $r('app.color.normal_text'))
    }
    .justifyContent(FlexAlign.Center)
    .height('52vp')
    .width('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    .onClick(() => {
      this.currentIndex = index
      this.tabsController.changeIndex(this.currentIndex);
    })
  }

  /**
   * 全局资源: 首页
   */
  @State checkInTotal: number = 0;
  @State checkInConsecutive: number = 0;
  @State checkedInToday: boolean = false;
  @State checkInContent: string = ''; // 签到后展示的随机内容

  @State todayCourse: ScheduleSources.classAttribute[] = [];
  @State tomorrowCourse: ScheduleSources.classAttribute[] = [];
  @State exams: examAttribute[] = [];

  @State showCheckIn: boolean = UnifiedPreferences.getBoolSync('showCheckIn', true);
  @State showRecentCourse: boolean = UnifiedPreferences.getBoolSync('showRecentCourse', true);
  @State showExamDetail: boolean = UnifiedPreferences.getBoolSync('showExamDetail', true);
  @State showTodo: boolean = UnifiedPreferences.getBoolSync('showTodo', true);
  @State showSecondClass: boolean = UnifiedPreferences.getBoolSync(SHOW_SECOND_CLASS_KEY, false);
  @State secondClassRemindEnabled: boolean = UnifiedPreferences.getBoolSync(SECOND_CLASS_REMIND_KEY, false);
  @State secondClassHitCount: number = 0;
  @State secondClassEarned: number = 0;
  @State secondClassNextTitle: string = '';
  @State secondClassNextStart: number = 0;
  @State secondClassNextLocation: string = '';
  @State secondClassFetchedAt: number = 0;
  @State webAutoDarkMode: boolean = UnifiedPreferences.getBoolSync('webAutoDarkMode', true);
  @State webBackPress: boolean = UnifiedPreferences.getBoolSync('webBackPress', true);
  @State currentTime: Date = new Date();
  private autoRefreshTimer: number = -1;
  private autoRefreshAlignTimer: number = -1;
  private autoSyncTimer: number = -1;
  private secondClassTimer: number = -1;
  private autoSyncListener: ((sourceId: string) => void) | null = null;
  private secondClassListener: (() => void) | null = null;
  private navigationListener: ((path: string) => void) | null = null;

  onPageShow(): void { // 切后台回来时也执行，即使不在当前页面
    console.log('test!!!')
    this.refreshInfo(); // 立即刷新，然后计划刷新
    this.refreshTodo(); // 待办独立刷新，不随每分钟自动刷新
    this.scheduleAutoRefresh();
  }

  onPageHide(): void {
    console.log('test!!!')
    this.clearAutoRefreshTimers();
  }

  private clearAutoRefreshTimers(): void {
    if (this.autoRefreshAlignTimer !== -1) {
      clearTimeout(this.autoRefreshAlignTimer);
      this.autoRefreshAlignTimer = -1;
    }
    if (this.autoRefreshTimer !== -1) {
      clearInterval(this.autoRefreshTimer);
      this.autoRefreshTimer = -1;
    }
  }

  private scheduleAutoRefresh(): void {
    // 先清掉上一次排定的定时器，避免 onPageShow 多次触发时叠加
    this.clearAutoRefreshTimers();
    // 计算到下一个整分钟（0秒）的延迟
    console.log('test!!!')
    const now = new Date();
    const delay = (60 - now.getSeconds()) * 1000 - now.getMilliseconds();
    this.autoRefreshAlignTimer = setTimeout(() => {
      console.log('test!!!')
      this.autoRefreshAlignTimer = -1;
      this.refreshInfo();
      // 之后每60秒刷新一次
      this.autoRefreshTimer = setInterval(() => {
        this.refreshInfo();
      }, 60000);
    }, delay);
  }

  /** 延后到首帧之后，避免与首页渲染、协议弹窗和版本更新提示竞争 */
  private scheduleAutoSync(): void {
    this.autoSyncTimer = setTimeout(() => {
      this.autoSyncTimer = -1;
      this.requestAutoSync();
    }, 2000);
  }

  /** 第二课堂提示条与卡片：自动更新关闭或失败时也用本地快照求值，仅纯本地计算 */
  private scheduleSecondClass(): void {
    this.secondClassTimer = setTimeout(() => {
      this.secondClassTimer = -1;
      this.refreshSecondClass();
    }, 1200);
  }

  private refreshSecondClass(): void {
    this.showSecondClass = UnifiedPreferences.getBoolSync(SHOW_SECOND_CLASS_KEY, false);
    this.secondClassRemindEnabled = UnifiedPreferences.getBoolSync(SECOND_CLASS_REMIND_KEY, false);
    const snapshot = SecondClassStorage.getSnapshot();
    const now = Date.now();
    this.secondClassEarned = snapshot.totalEarned;
    this.secondClassFetchedAt = snapshot.fetchedAt;
    let next: SecondClassActivity | null = null;
    for (let i = 0; i < snapshot.activities.length; i++) {
      const activity = snapshot.activities[i];
      if (activity.applied && activity.endTime > now) {
        next = activity;
        break;
      }
    }
    this.secondClassNextTitle = next === null ? '暂无未结束的已报名活动' : next.title;
    this.secondClassNextStart = next === null ? 0 : next.startTime;
    this.secondClassNextLocation = next === null ? '' : next.location;
    this.secondClassHitCount = this.secondClassRemindEnabled ?
      SecondClassReminder.evaluate(snapshot, now).unacknowledged : 0;
  }

  private requestAutoSync(): void {
    // 总开关默认关闭：未开启时不发起任何自动更新请求
    if (!UnifiedPreferences.getBoolSync(AUTO_SYNC_ENABLED_KEY, false)) {
      return;
    }
    // 首次启动由《用户协议》页面接管，不在本次冷启动触发
    if (UnifiedPreferences.getBoolSync('InitialLaunch', true)) {
      return;
    }
    // FaultOccurred 在进入后台/进程结束时置 false：启动后立刻切走时不发起请求
    if (!UnifiedPreferences.getBoolSync('FaultOccurred', false)) {
      return;
    }
    // 所有来源都未到更新间隔时不创建会话
    if (!AutoSyncManager.hasDueSource()) {
      return;
    }
    AutoSyncManager.runNow('coldStart').catch((err: Error) => {
      console.error(`AutoSync ERROR: [${err.name}] ${err.message}`);
    });
  }

  aboutToAppear(): void { // 仅在 app 启动时执行
    // 保存 hostContext
    initHostContext(this.getUIContext().getHostContext() as common.UIAbilityContext);
    // 自动更新写库后刷新首页课程、考试与待办
    this.autoSyncListener = (_sourceId: string): void => {
      this.refreshInfo();
      this.refreshTodo();
      if (_sourceId === 'secondClass') {
        this.refreshSecondClass();
      }
    };
    hostContext().eventHub.on(AUTO_SYNC_UPDATED_EVENT, this.autoSyncListener);
    // 详情页确认命中项或设置页切换提醒后，重算提示条与角标
    this.secondClassListener = (): void => {
      this.refreshSecondClass();
    };
    hostContext().eventHub.on(SECOND_CLASS_REMIND_UPDATED_EVENT, this.secondClassListener);
    // 快捷方式跳转
    this.navigationListener = (path: string): void => {
      let paths = this.pageInfo.getAllPathName();
      if (paths.slice().pop() === path) {
        return;
      }
      this.pageInfo.pushPath({ name: path }, false);
    };
    hostContext().eventHub.on('navigation', this.navigationListener);
    // 刷新点击次数显示
    FunctionOrder.refreshFunc();
    this.copyMostUsedFunc = FunctionOrder.mostUsedFunc;
    // 获取签到和课表
    ScheduleSources.initSchedulePre();
    const GeneratedDestructArray_1 = CheckInTools.loadCheckInOnStartup();
    this.checkInTotal = GeneratedDestructArray_1[0];
    this.checkInConsecutive = GeneratedDestructArray_1[1];
    this.checkedInToday = GeneratedDestructArray_1[2];
    this.checkInContent = this.checkedInToday ? GeneratedDestructArray_1[3] : '';
    this.refreshInfo();
    this.refreshTodo();
    // 初始化导航模式偏好（热更新时经AppStorage('adaptSplit')同步到.mode()）
    this.adaptSplit = UnifiedPreferences.getNumberSync('AdaptSplit', NavigationMode.Auto);
    // 初始化背景
    BackgroundImage.init(hostContext());
    this.avatar = BackgroundImage.avatar;
    // 初始化日历
    WriteCalendar.initializeCalendar(this.getUIContext());
    // 首次启动提示
    if (UnifiedPreferences.getBoolSync('InitialLaunch', true)) {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/Declaration' })
        .catch((err: Error) => { console.error(`Router ERROR: [${err.name}] ${err.message}`) });
    } else if (UnifiedPreferences.getSync('AppVersion') !== currentAppVersion) {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/UpdateLog' })
        .catch((err: Error) => { console.error(`Router ERROR: [${err.name}] ${err.message}`) });
    }
    this.scheduleAutoSync();
    this.scheduleSecondClass();
  }

  aboutToDisappear(): void {
    this.clearAutoRefreshTimers();
    if (this.autoSyncTimer !== -1) {
      clearTimeout(this.autoSyncTimer);
      this.autoSyncTimer = -1;
    }
    if (this.secondClassTimer !== -1) {
      clearTimeout(this.secondClassTimer);
      this.secondClassTimer = -1;
    }
    const listener = this.autoSyncListener;
    if (listener !== null) {
      hostContext().eventHub.off(AUTO_SYNC_UPDATED_EVENT, listener);
      this.autoSyncListener = null;
    }
    const secondClassListener = this.secondClassListener;
    if (secondClassListener !== null) {
      hostContext().eventHub.off(SECOND_CLASS_REMIND_UPDATED_EVENT, secondClassListener);
      this.secondClassListener = null;
    }
    const navListener = this.navigationListener;
    if (navListener !== null) {
      hostContext().eventHub.off('navigation', navListener);
      this.navigationListener = null;
    }
  }

  /**
   * 全局资源: 功能
   */
  @State listPosition: number = ScrollPosition.start;
  @State scrollPosition: number = ScrollPosition.start;
  @State currentListIndex: number = 0;
  private scrollerForScroll: Scroller = new Scroller();
  private scrollerForList: Scroller = new Scroller();
  private scrollerForTitle: Scroller = new Scroller();

  @Builder listBuilder() {
    Row() {
      List({ space: 16, scroller: this.scrollerForTitle }) {
        ForEach(LINK, (item: LinkSet, index) => {
          ListItem() {
            Column() {
              Text(item.title)
                .fontColor(this.currentListIndex === index ? presetColor[BackgroundImage.themeColor].accentColor : $r('app.color.normal_text'))
                .fontSize('16fp')
                .fontWeight(this.currentListIndex === index ? FontWeight.Bold : FontWeight.Normal)
                .margin({ top: '15vp' })

              Divider()
                .color(presetColor[BackgroundImage.themeColor].accentColor)
                .strokeWidth(2)
                .width(this.getUIContext().getMeasureUtils().measureText({ textContent: item.title, fontSize: '16fp' }).toString() + 'px')
                .margin({ top: '4vp' })
                .visibility(this.currentListIndex === index ? Visibility.Visible : Visibility.Hidden)
            }
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              this.scrollerForList.scrollToIndex(index);
              this.scrollerForScroll.scrollEdge(Edge.Bottom);
              this.scrollerForTitle.scrollToIndex(index);
              this.currentListIndex = index;
            })
          }
        })//, (item: string, index: number) => index + JSON.stringify(item))
      }
      .width('100%')
      .height('51vp')
      .listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off)
      .fadingEdge(true)
      .contentStartOffset(6)
      .contentEndOffset(6)
    }
    .margin({ bottom: '8vp' })
    .padding({ left: '10vp', right: '10vp' })
    .backgroundColor(BackgroundImage.showImage
      ? (BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000')
      : $r('app.color.normal_background'))
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(20)
  }

  @State copyMostUsedFunc: MultiLink[] = FunctionOrder.mostUsedFunc;

  /**
   * 全局资源: 功能搜索
   * 拼音与别名字段定义在 constants/Links.ets 的 MultiLink（pinyin / alias），数据待补充
   */
  @State searchText: string = '';
  @State searchResults: SearchResultItem[] = [];

  /**
   * 全局资源: 设置
   */
  @Builder settingCell(item: ItemData) {
    Row() {
      Row() {
        Image(item.img)
          .height('22vp')
          .margin({ left: '16vp', right: '12vp' })
          .draggable(false)
        Text(item.title)
          .fontSize('16fp')
          .fontColor($r('app.color.normal_text'))
      }

      if (item.others === undefined) {
        Image($r('app.media.right_arrow'))
          .width('12vp')
          .height('12vp')
          .draggable(false)
      } else if (item.id === SettingId.ShowCheckIn) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.showCheckIn })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => this.saveToggle(SettingId.ShowCheckIn, value));
      } else if (item.id === SettingId.ShowRecentCourse) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.showRecentCourse })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => this.saveToggle(SettingId.ShowRecentCourse, value));
      } else if (item.id === SettingId.ShowExamDetail) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.showExamDetail })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => this.saveToggle(SettingId.ShowExamDetail, value));
      } else if (item.id === SettingId.ShowTodo) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.showTodo })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => this.saveToggle(SettingId.ShowTodo, value));
      } else if (item.id === SettingId.ShowSecondClass) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.showSecondClass })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => {
            this.saveToggle(SettingId.ShowSecondClass, value);
            this.refreshSecondClass();
          });
      } else if (item.id === SettingId.WebAutoDarkMode) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.webAutoDarkMode })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => this.saveToggle(SettingId.WebAutoDarkMode, value));
      } else if (item.id === SettingId.WebBackPress) {
        Toggle({ type: ToggleType.Switch, isOn: $$this.webBackPress })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => this.saveToggle(SettingId.WebBackPress, value));
      }
    }
    .justifyContent(FlexAlign.SpaceBetween)
    .width('100%')
    .padding({
      left: '8vp',
      right: '22vp'
    })
  }

  private saveToggle(id: SettingId, value: boolean) {
    const config = toggleConfigOf(id);
    if (config !== undefined) {
      UnifiedPreferences.putSync(config.prefKey, value);
    }
  }

  /*
   * 常用功能
   */
  @State termState: number = 0; // 0：未开始，1：进行中，2: 进行中但今天无课程，3: 进行中但今天的课都上完了，4：已结束
  private currentWeek: number = 1;
  private todayBeginTime: number = 0;
  refreshInfo() {
    console.log('test!!!')
    this.currentTime = new Date();
    const termStartTime: number = ScheduleManager.semesters[ScheduleManager.defaultSemester].beginTime;
    this.todayBeginTime = new Date(this.currentTime).setHours(0, 0, 0, 0);
    if (this.currentTime.getTime() < termStartTime) {
      this.termState = 0;
      this.currentWeek = 1;
      this.todayCourse = [];
      this.tomorrowCourse = [];
    } else if (this.currentTime.getTime() > termStartTime + ScheduleManager.semesters[ScheduleManager.defaultSemester].totalWeekNum * millisecondsPerWeek) {
      this.termState = 4;
      this.currentWeek = 1;
      this.todayCourse = [];
      this.tomorrowCourse = [];
    } else {
      this.currentWeek = Math.ceil((this.currentTime.getTime() - termStartTime) / millisecondsPerWeek);
      this.todayCourse = ScheduleManager.getDefaultClassByDay(this.currentWeek, this.currentTime.getDay(), true);
      this.tomorrowCourse = ScheduleManager.getDefaultClassByDay(this.currentWeek + (this.currentTime.getDay() === 6 ? 1 : 0), (this.currentTime.getDay() + 1) % 7, true);
      if (this.todayCourse.length === 0)
        this.termState = 2;
      else if (this.currentTime.getTime() > this.todayBeginTime + ScheduleSources.commonClassStamp[this.todayCourse[this.todayCourse.length - 1].timeSpan[this.todayCourse[this.todayCourse.length - 1].timeSpan.length - 1]][1])
        this.termState = 3;
      else
        this.termState = 1;
    }

    examManager.readStoredExam();
    this.exams = examManager.allExamInfo.filter(item => this.currentTime.getTime() <= item.endTimeStamp);
  }

  /**
   * 刷新首页待办事项。独立于 refreshInfo，不随每分钟自动刷新，
   * 仅在页面显示、返回首页以及用户手动点击刷新按钮时调用。
   */
  @State todoList: IndexedTodoItem[] = [];
  refreshTodo(): void {
    const list = filterItems((item: TodoItem): boolean => !item.done && !item.submitted);
    list.sort((a: IndexedTodoItem, b: IndexedTodoItem): number =>
      getEffectiveTime(a.item) - getEffectiveTime(b.item));
    this.todoList = list;
  }

  showMessage(message: string | ResourceStr, duration?: number) {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: duration
      });
    } catch (error) {
      console.error(`ShowToast ERROR: [${error.name}] ${error.message}`);
    }
  }

  /*
   * 日历权限相关
   */

  /** 首页卡片通用头部：居中标题 + 右箭头 + 整行按压高亮；传入 onRefresh 时左侧显示刷新按钮 */
  @Builder
  cardHeader(title: ResourceStr, onTap: () => void, onRefresh?: () => void, refreshVisible: boolean = true,
    badgeCount: number = 0) {
    Row() {
      if (onRefresh !== undefined) {
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.refresh'))
            .height(20)
            .width(20)
            .draggable(false)
        }
        .height(36)
        .width(36)
        .visibility(refreshVisible ? Visibility.Visible : Visibility.Hidden)
        .onClick(() => onRefresh())
      }

      Text(title)
        .textAlign(TextAlign.Center)
        .margin({ left: onRefresh === undefined ? 36 : 0 })
        .layoutWeight(1)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.normal_text'))

      if (badgeCount > 0) {
        Text(badgeCount > 99 ? '99+' : badgeCount.toString())
          .fontSize(11)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.red'))
          .borderRadius(9)
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .margin({ left: 6 })
      }

      Image($r('app.media.right_arrow'))
        .height(28)
        .width(28)
        .margin({ left: 8 })
        .objectFit(ImageFit.Contain)
        .draggable(false)
    }
    .height(52)
    .width('100%')
    .padding(8)
    .justifyContent(FlexAlign.SpaceBetween)
    .stateStyles({
      normal: { .backgroundColor(Color.Transparent) },
      clicked: { .backgroundColor($r('app.color.press_background')) }
    })
    .onClick(() => onTap())
  }

  /** 首页卡片通用空态：图片 + 文案 */
  @Builder
  emptyHint(image: Resource, text: ResourceStr) {
    Column() {
      Image(image)
        .height(100)
        .draggable(false)

      Text(text)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .margin({ top: 12, bottom: 12 })
  }

  /**
   * 页面: 首页
   */
  @Builder pageStart() {
    List({ space: 10 }) {
      // 第二课堂应用内提醒：多项命中合并为一条，点击进入详情
      if (this.secondClassRemindEnabled && this.secondClassHitCount > 0) {
        ListItem() {
          CardContainer() {
            Row({ space: 8 }) {
              Text('第二课堂')
                .fontSize(13)
                .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(10)
                .border({ width: 1, color: presetColor[BackgroundImage.themeColor].accentColor })

              Text(`有 ${this.secondClassHitCount} 个未报名项目符合筛选条件`)
                .fontSize(15)
                .fontColor($r('app.color.normal_text'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Image($r('app.media.right_arrow'))
                .height(20)
                .width(20)
                .draggable(false)
            }
            .width('100%')
            .padding(12)
            .onClick(() => pushIndexPage(this.pageInfo, 'SecondClassPage'))
          }
        }
        .width('100%');
      }

      // 每日签到
      if (this.showCheckIn) {
        ListItem() {
          CardContainer() {
            Column() {
              Row() {
                Text($r('app.string.archive'))
                  .fontSize(13)
                  .visibility(Visibility.Hidden)
                  .margin({ left: 20 })

                Text($r('app.string.daily_checkin'))
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.normal_text'))
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)

                Text($r('app.string.archive'))
                  .fontSize(13)

                Image($r('app.media.right_arrow'))
                  .height(28)
                  .width(20)
                  .objectFit(ImageFit.Contain)
                  .draggable(false)
              }
              .width('100%')
              .padding(8)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                clicked: { .backgroundColor($r('app.color.press_background')) }
              })
              .onClick(() => pushIndexPage(this.pageInfo, 'CheckinCollection'))

              Row() {
                Text(this.checkInContent)
                  .fontColor($r('app.color.active_text'))
                  .fontSize(20)
                  .textShadow({ radius: 1 })
                  .lineSpacing({ value: 10, unit: LengthUnit.FP })
                  .wordBreak(WordBreak.BREAK_ALL)
              }
              .width('80%')
              .margin({ bottom: 10 })
              .justifyContent(FlexAlign.Center)

              Row() {
                Button(this.checkedInToday ? $r('app.string.checked_in') : $r('app.string.check_in'))
                  .buttonStyle(this.checkedInToday ? ButtonStyleMode.NORMAL : ButtonStyleMode.EMPHASIZED)
                  .enabled(!this.checkedInToday)
                  .onClick(() => {
                    const GeneratedDestructArray_1 = CheckInTools.doCheckIn();
                    this.checkInTotal = GeneratedDestructArray_1[0];
                    this.checkedInToday = true;
                    this.checkInConsecutive = GeneratedDestructArray_1[1];
                    this.checkInContent = GeneratedDestructArray_1[2];
                  })
              }
              .width('90%')
              .margin({ bottom: 10 })
              .justifyContent(FlexAlign.Center)

              Row() {
                Text($r('app.string.checkin_count_d', this.checkInTotal))
                  .fontSize(12)
                  .align(Alignment.Start)

                Blank()

                Text($r('app.string.checkin_consecutive_d', this.checkInConsecutive))
                  .fontSize(12)
                  .align(Alignment.End)
              }
              .width('80%')
              .margin({ bottom: 10 })
            }
            .justifyContent(FlexAlign.Center)
          }
        }
        .width('100%');
      }

      // 你的课表
      ListItem() {
        CardContainer() {
          Column() {
            this.cardHeader($r('app.string.local_schedule'), (): void => {
              pushIndexPage(this.pageInfo, 'Schedule',
                UnifiedPreferences.getNumberSync('GridHeight', px2vp(this.windowRect.height) - 75));
            })

            if (this.showRecentCourse) {
              Divider();

              if (this.termState === 0) {
                this.emptyHint($r('app.media.no_course_term_not_start'), $r('app.string.no_class_term_not_start'));
              } else if (this.termState === 2) {
                this.emptyHint($r('app.media.no_course_today'), $r('app.string.no_class_today'));
              } else if (this.termState === 4) {
                this.emptyHint($r('app.media.no_course_term_end'), $r('app.string.no_class_term_end'));
              } else {
                ForEach(this.todayCourse, (course: ScheduleSources.classAttribute, index: number) => {
                  if (this.currentTime.getTime() < this.todayBeginTime +
                  ScheduleSources.commonClassStamp[course.timeSpan[course.timeSpan.length - 1]][1] + 1800000) {
                    Row() {
                      Column() {
                        Line()
                          .stroke((course.color.length === 9) ? `#${course.color.slice(3)}` :
                            ((course.color.length === 5) ? `#${course.color.slice(2)}` : course.color))
                          .width(6)
                          .height(20)
                          .strokeLineCap(LineCapStyle.Round)
                          .strokeWidth(6)
                          .startPoint([3, 0])
                          .endPoint([3, 20])
                          .margin({ right: 4 });
                      }
                      .alignItems(HorizontalAlign.End)
                      .width('5%');

                      Column() {
                        Text(course.name)
                          .textAlign(TextAlign.Start)
                          .fontSize(17)
                          .fontWeight(FontWeight.Bold)
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis });

                        if (this.currentTime.getTime() <
                          this.todayBeginTime + ScheduleSources.commonClassStamp[course.timeSpan[0]][0] &&
                          this.currentTime.getTime() >
                            this.todayBeginTime + ScheduleSources.commonClassStamp[course.timeSpan[0]][0] - 1800000) {
                          Text($r('app.string.class_soon',
                            Math.ceil((this.todayBeginTime +
                              ScheduleSources.commonClassStamp[course.timeSpan[0]][0] - this.currentTime.getTime()) / 60000)))
                            .fontSize(14)
                            .fontColor($r('app.color.green'));
                        } else if (this.currentTime.getTime() >
                          this.todayBeginTime + ScheduleSources.commonClassStamp[course.timeSpan[0]][0] &&
                          this.currentTime.getTime() < this.todayBeginTime +
                          ScheduleSources.commonClassStamp[course.timeSpan[course.timeSpan.length - 1]][1]) {
                          Text($r('app.string.class_in_session'))
                            .fontColor($r('app.color.bright_blue'));
                        } else if (this.currentTime.getTime() >
                          this.todayBeginTime + ScheduleSources.commonClassStamp[course.timeSpan[course.timeSpan.length - 1]][1]) {
                          Text($r('app.string.class_end'))
                            .fontColor($r('app.color.red'));
                        } else {
                          Text($r('app.string.class_not_start'))
                            .fontColor($r('app.color.green'));
                        }
                      }
                      .width('50%')
                      .alignItems(HorizontalAlign.Start)
                      .padding({ right: 10 });

                      Column() {
                        Text(`\udb81\uddf3 ${course.teacher}`)
                          .fontSize(14)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .visibility(course.teacher === '' ? Visibility.None : Visibility.Visible);

                        Text(`\udb80\uddb8 ${course.location}`)
                          .fontSize(14)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .visibility(course.location === '' ? Visibility.None : Visibility.Visible);

                        Text(`\udb80\udfdc ${ScheduleSources.commonClassTime[course.timeSpan[0]][0]}~${ScheduleSources.commonClassTime[course.timeSpan[course.timeSpan.length -
                          1]][1]}`)
                          .fontSize(14)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis });
                      }
                      .width('40%')
                      .alignItems(HorizontalAlign.Start);
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.Start)
                    .margin({ top: 7, bottom: 7 });

                    if (index < this.todayCourse.length - 1) {
                      Divider()
                        .width('90%');
                    }
                  }
                });
                if (this.termState === 3) {
                  this.emptyHint($r('app.media.course_finish_today'), $r('app.string.class_finish_today'));
                }
              }

              if (this.tomorrowCourse.length > 0) {
                Row() {
                  Text($r('app.string.tomorrow_class'))
                    .fontSize(15)
                    .margin({left: 10, right: 10})
                    .fontColor($r('app.color.pink'));
                  Divider();
                }

                ForEach(this.tomorrowCourse, (course: ScheduleSources.classAttribute, index) => {
                  if (index > 0) {
                    Divider()
                      .width('90%');
                  }
                  Row() {
                    Column() {
                      Text(course.name)
                        .textAlign(TextAlign.Start)
                        .fontSize(17)
                        .fontWeight(FontWeight.Bold)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis });
                    }
                    .width('55%')
                    .alignItems(HorizontalAlign.Start)
                    .padding({ right: 10 });

                    Column() {
                      Text(`\udb81\uddf3 ${course.teacher}`)
                        .fontSize(14)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .visibility(course.teacher === '' ? Visibility.None : Visibility.Visible);

                      Text(`\udb80\uddb8 ${course.location}`)
                        .fontSize(14)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .visibility(course.location === '' ? Visibility.None : Visibility.Visible);

                      Text(`\udb80\udfdc ${ScheduleSources.commonClassTime[course.timeSpan[0]][0]}~${ScheduleSources.commonClassTime[course.timeSpan[course.timeSpan.length - 1]][1]}`)
                        .fontSize(14)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .width('45%')
                    .alignItems(HorizontalAlign.Start);
                  }
                  .width('90%')
                  .margin({ top: 7, bottom: 7 })
                });
              }
            }
          }
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .margin({ top: 5 });

      // 考试信息
      ListItem() {
        CardContainer() {
          Column() {
            this.cardHeader($r('app.string.exam_detail'), (): void => {
              pushIndexPage(this.pageInfo, 'ExamDetail');
            })

            if (this.showExamDetail) {
              Divider();
              if (this.exams.length === 0) {
                this.emptyHint($r('app.media.no_exam1'), $r('app.string.no_exam_info1'));
              } else {
                ForEach(this.exams, (singleExam: examAttribute, index: number) => {
                  Column() {
                    Row() {
                      Text(singleExam.name)
                        .layoutWeight(1)
                        .fontSize(18)
                        .fontWeight(FontWeight.Bold)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .margin({ right: 5 })

                      if (this.currentTime.getTime() < singleExam.beginTimeStamp) {
                        Text() {
                          Span(tools.formatTimeDiff(this.currentTime.getTime(), singleExam.beginTimeStamp, 0).toString())
                            .fontColor($r('app.color.green'))
                            .fontSize(22)
                          Span('天')
                          Span(tools.formatTimeDiff(this.currentTime.getTime(), singleExam.beginTimeStamp, 1).toString())
                            .fontColor($r('app.color.hour'))
                            .fontSize(22)
                          Span('时')
                          Span(tools.formatTimeDiff(this.currentTime.getTime(), singleExam.beginTimeStamp, 2).toString())
                            .fontColor($r('app.color.minute'))
                            .fontSize(22)
                          Span('分')
                        }
                        .fontSize(14)
                        .fontColor($r('app.color.transparent_text'))
                      } else {
                        Text($r('app.string.exam_processing'))
                          .layoutWeight(1)
                          .fontSize(18)
                          .margin({ bottom: 4 })
                          .fontColor($r('app.color.transparent_text'))
                          .textAlign(TextAlign.End);
                      }
                    }
                    .alignItems(VerticalAlign.Top)
                    .width('100%')

                    Text('\udb81\ude5a ' + singleExam.type)
                      .fontSize(15)
                    Text('\udb80\udfdc ' + singleExam.date)
                      .fontSize(15)
                      .visibility(singleExam.date === '' ? Visibility.None : Visibility.Visible);
                    Text('\udb80\uddb8 ' + singleExam.campus + singleExam.building + singleExam.classroom)
                      .fontSize(15)
                      .visibility(singleExam.campus + singleExam.building + singleExam.classroom === '' ? Visibility.None : Visibility.Visible);
                  }
                  .padding({ left: 15, right: 15 })
                  .margin({ top: 7, bottom: 7 })
                  .alignItems(HorizontalAlign.Start)
                  .borderRadius(20);

                  if (index < this.exams.length - 1) {
                    Divider().padding({ left: 15, right: 15 });
                  }
                })
              }
            }
          }
        }
      }
      .width('100%')
      .margin({ top: 5 });


      ListItem() {
        CardContainer() {
          Column() {
            this.cardHeader($r('app.string.todo_card_title'), (): void => {
              pushIndexPage(this.pageInfo, 'Todo');
            }, (): void => this.refreshTodo(), this.showTodo)

            if (this.showTodo) {
              Divider();
              if (this.todoList.length === 0) {
                this.emptyHint($r('app.media.lying_on_lounge'), $r('app.string.no_todo_info1'));
              } else {
                ForEach(this.todoList, (entry: IndexedTodoItem, index: number) => {
                  Column() {
                    Row() {
                      Text((entry.item.course ? entry.item.course + '：' : '') + entry.item.text)
                        .layoutWeight(1)
                        .fontSize(16)
                        .fontWeight(FontWeight.Bold)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .decoration({ type: entry.item.done ? TextDecorationType.LineThrough : TextDecorationType.None })

                      if (entry.item.type === TodoType.Assignment) {
                        Text('作业')
                          .fontSize(12)
                          .fontColor($r('app.color.bright_blue'))
                          .margin({ left: 6 })
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)

                    if (todoTimeDescription(entry.item, 'DDL') !== '') {
                      Text(todoTimeDescription(entry.item, 'DDL'))
                        .fontSize(13)
                        .fontColor(getEffectiveTime(entry.item) < this.currentTime.getTime()
                          ? $r('app.color.red') : $r('app.color.transparent_text'))
                        .margin({ top: 2 })
                    }
                  }
                  .padding({ left: 15, right: 15 })
                  .margin({ top: 7, bottom: 7 })
                  .alignItems(HorizontalAlign.Start)

                  if (index < this.todoList.length - 1) {
                    Divider().padding({ left: 15, right: 15 });
                  }
                })
              }
            }
          }
        }
      }
      .width('100%')
      .margin({ top: 5 });

      if (this.showSecondClass) {
        ListItem() {
          CardContainer() {
            Column() {
              this.cardHeader('第二课堂', (): void => {
                pushIndexPage(this.pageInfo, 'SecondClassPage');
              }, undefined, true, this.secondClassHitCount)

              Divider();

              Column({ space: 6 }) {
                Row() {
                  Text('已获学时')
                    .fontSize(14)
                    .fontColor($r('app.color.transparent_text'))
                  Blank()
                  Text(`${this.secondClassEarned} 学时`)
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
                }
                .width('100%')

                Text(this.secondClassNextTitle)
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.normal_text'))
                  .width('100%')
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                if (this.secondClassNextStart > 0) {
                  Text(secondClassCountdown(this.secondClassNextStart, this.currentTime.getTime()))
                    .fontSize(13)
                    .fontColor($r('app.color.green'))
                    .width('100%')

                  Text(`${secondClassTimeText(this.secondClassNextStart)} ${this.secondClassNextLocation}`)
                    .fontSize(13)
                    .fontColor($r('app.color.transparent_text'))
                    .width('100%')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }

                if (this.secondClassRemindEnabled && this.secondClassHitCount > 0) {
                  Text(`有 ${this.secondClassHitCount} 个未报名项目符合筛选条件`)
                    .fontSize(12)
                    .fontColor($r('app.color.red'))
                    .width('100%')
                }

                if (this.secondClassFetchedAt > 0) {
                  Text(`更新于 ${secondClassTimeText(this.secondClassFetchedAt)}`)
                    .fontSize(11)
                    .fontColor($r('app.color.transparent_text'))
                    .width('100%')
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 8, bottom: 12 })
              .alignItems(HorizontalAlign.Start)
            }
          }
        }
        .width('100%')
        .margin({ top: 5 });
      }

      ListItem() {
        Text($r('app.string.not_newest'))
          .fontColor($r('app.color.transparent_text'))
          .fontSize(12)
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Auto)
    .padding({ left: 12, right: 12 })
    .margin({ top: 8 })
    .contentEndOffset(90)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  /**
   * 页面: 功能
   */
  @Builder pageFunction() {
    Column() {
      // 搜索框
      Search({ value: this.searchText, placeholder: $r('app.string.search_function_placeholder') })
        .width('100%')
        .height(40)
        .borderRadius(20)
        .margin({ bottom: 8 })
        .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000')
        .backgroundBlurStyle(BackgroundImage.blurLevel)
        .onChange((value: string) => {
          this.searchText = value;
          this.searchResults = doSearch(value);
        })

      Scroll(this.scrollerForScroll) {
        Column() {
          if (this.searchText.trim() !== '') {
            // 搜索结果
            SearchResultComponent({
              searchResults: this.searchResults,
              pageInfo: this.pageInfo,
              copyMostUsedFunc: this.copyMostUsedFunc
            })

            Blank().height(80)
          } else {
            // 常用区 Grid
            MostRecentComponent({ gridData: this.copyMostUsedFunc, pageInfo: this.pageInfo, copyMostUsedFunc: this.copyMostUsedFunc })
            // 常用区下面的所有功能区 GridComponent
            this.listBuilder();
            List({ scroller: this.scrollerForList }) {
              ForEach(LINK, (item: LinkSet, index: number) => {
                GridComponent({
                  gridData: item,
                  gridIndex: index,
                  pageInfo: this.pageInfo,
                  copyMostUsedFunc: this.copyMostUsedFunc
                })
              })//, (item: GridData,index:number) => index + JSON.stringify(item))

              ListItem().height('100%')
            }
            // .padding({ bottom: '40vp' })
            .borderRadius({ topLeft: 20, topRight: 20 })
            .edgeEffect(EdgeEffect.Spring)
            .scrollBar(BarState.Off)
            .onReachStart(() => {
              this.listPosition = ScrollPosition.start;
            })
            .onReachEnd(() => {
              this.listPosition = ScrollPosition.end;
            })
            .onScrollIndex((start: number) => {
              this.currentListIndex = start
              this.scrollerForTitle.scrollToIndex(this.currentListIndex);
            })
            .onScrollFrameBegin((offset: number) => {
              if (this.currentListIndex === LINK.length - 1 && offset > 0) {
                return { offsetRemain: 0 }
              }
              if (!((this.listPosition === ScrollPosition.start && offset < 0) ||
                (this.listPosition === ScrollPosition.end && offset > 0))) {
                this.listPosition = ScrollPosition.center;
              }
              if (this.scrollPosition === ScrollPosition.end &&
                (this.listPosition != ScrollPosition.start || offset > 0)) {
                return { offsetRemain: offset };
              } else {
                this.scrollerForScroll.scrollBy(0, offset)
                return { offsetRemain: offset };
              }
            })
            .width('100%')
            .height("calc(100% - 59vp)") // this.listBuilder的高度：51 + 8 = 59
          }
        }
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .borderRadius({ topLeft: 20, topRight: 20 })
      .width('100%')
      .layoutWeight(1) // 顶部搜索框占位，占满剩余高度
      .edgeEffect(EdgeEffect.None)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .onWillScroll((yOffset: number) => {
        if (!((this.scrollPosition === ScrollPosition.start && yOffset < 0) || (this.scrollPosition === ScrollPosition.end && yOffset > 0))) {
          this.scrollPosition = ScrollPosition.center;
        }
      })
      .onScrollEdge((side: Edge) => {
        if (side === Edge.Top) {
          this.scrollPosition = ScrollPosition.start;
        } else if (side === Edge.Bottom) {
          this.scrollPosition = ScrollPosition.end;
        }
      })
      .onScrollFrameBegin(offset => {
        if (this.scrollPosition === ScrollPosition.end) {
          return { offsetRemain: 0 };
        } else {
          return { offsetRemain: offset };
        }
      })
    }
    .width('100%')
    .height('100%')
    .margin({ top: 8 })
    .padding({ left: '12vp', right: '12vp' })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  /**
   * 页面: 设置
   */
  @State avatar: ResourceStr | undefined = undefined;
  @Builder pageSettings() {
    List({ space: 12 }) {
      ListItemGroup() {
        ListItem() {
          // new ItemData(0, $r('app.string.set_account_info'), $r('app.media.key_horizontal'))
          Row({ space: 6 }) {
            Image(this.avatar)
              .width(60)
              .height(60)
              .borderRadius(30)
              .autoResize(true)
              .onClick(() => BackgroundImage.pickAvatar().then(() => {
                this.avatar = BackgroundImage.avatar;
              }))
            Text(this.displayUsername || $r('app.string.welcome_to_app'))
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .layoutWeight(1)
              .wordBreak(WordBreak.BREAK_ALL)

            Button({ buttonStyle: ButtonStyleMode.NORMAL, type: ButtonType.Circle }) {
              Image($r('app.media.person'))
                .height(20)
                .width(20)
            }
            .width(36)
            .height(36)
            .onClick(() => {
              pushNewUrl($r('app.string.GeRenZhongXin'),
                'https://id.ustc.edu.cn/gate/cas-success/personal-center-home-page', this.pageInfo);
            })
          }
          .width('100%')
          .padding(12)
        }

        ListItem() {
          this.settingCell(new ItemData(SettingId.OAuthAccount, $r('app.string.set_account_info'), $r('app.media.key_horizontal')))
        }
        .height('48vp')
        .stateStyles({
          normal: { .backgroundColor(Color.Transparent) },
          clicked: { .backgroundColor($r('app.color.press_background')) }
        })
        .onClick(() => this.dialogController.open())

        ListItem() {
          this.settingCell(new ItemData(SettingId.AutoSync, $r('app.string.auto_update'), $r('app.media.cloud_sync')))
        }
        .height('48vp')
        .stateStyles({
          normal: { .backgroundColor(Color.Transparent) },
          clicked: { .backgroundColor($r('app.color.press_background')) }
        })
        .onClick(() => this.settingAction(SettingId.AutoSync))
      }
      .width('100%')
      .divider({
        strokeWidth: '0.6vp',
        color: $r('sys.color.comp_divider'),
        startMargin: '12vp',
        endMargin: '12vp'
      })
      .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000')
      .backgroundBlurStyle(BackgroundImage.blurLevel)
      .borderRadius(20)
      .clip(true)

      ForEach(SettingsData.getSettingListData(), (item: ItemData[], _index: number) => {
        ListItemGroup() {
          ForEach(item, (cell: ItemData, _cellIndex) => {
            if (cell.others === undefined) { // 仅带箭头的跳转行加按压高亮（开关行点击无效果）
              ListItem() {
                this.settingCell(cell)
              }
              .height('48vp')
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                clicked: { .backgroundColor($r('app.color.press_background')) }
              })
              .onClick(() => this.settingAction(cell.id))
            } else {
              ListItem() {
                this.settingCell(cell)
              }
              .height('48vp')
              .onClick(() => this.settingAction(cell.id))
            }
          })
        }
        .divider({
          strokeWidth: '0.6vp',
          color: $r('sys.color.comp_divider'),
          startMargin: '12vp',
          endMargin: '12vp'
        })
        .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000')
        .backgroundBlurStyle(BackgroundImage.blurLevel)
        .borderRadius(20)
        .clip(true)

      }/*, (item: ItemData) => JSON.stringify(item)*/)
    }
    .height('100%')
    .width('100%')
    .padding({ left: 12, right: 12 })
    .margin({ top: 8 })
    .scrollBar(BarState.Auto)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .contentEndOffset(80)
  }

  settingAction(cellID: number) {
    switch (cellID) {
      case SettingId.ShowCheckIn:
      case SettingId.ShowRecentCourse:
      case SettingId.ShowExamDetail:
      case SettingId.WebAutoDarkMode:
      case SettingId.WebBackPress:
      case SettingId.ShowTodo:
      case SettingId.ShowSecondClass:
        break;

      case SettingId.ThemeSetting:
        pushIndexPage(this.pageInfo, 'ThemeSetting', [this.windowRect.width, this.windowRect.height]);
        break;

      case SettingId.AutoSync:
        pushIndexPage(this.pageInfo, 'SyncSettings');
        break;

      case SettingId.AddDesktopForm:
        pushIndexPage(this.pageInfo, 'AddCard');
        break;

      case SettingId.DefaultUA:
        this.getUIContext().showTextPickerDialog({
          range: ['电脑端', '手机端', '平板端'],
          selected: UnifiedPreferences.getNumberSync('UAMode', deviceType === 'phone' ? 1 : (deviceType === 'tablet' ? 2 : 0)),
          canLoop: false,
          onAccept: (value: TextPickerResult) => {
            if (typeof value.index === "number")
              UnifiedPreferences.putSync('UAMode', value.index);
            else
              UnifiedPreferences.putSync('UAMode', value.index[0]);
            this.showMessage(`已更改为 ${value.value}`);
          }
        });
        break;

      case SettingId.ClearCalendar:
        if (WriteCalendar.askForCalendar(1)) {
          WriteCalendar.deleteCalendar();
        }
        break;

      case SettingId.AddClassNotification:
        if (WriteCalendar.askForCalendar(2)) {
          WriteCalendar.setClassCalendar();
        }
        break;

      case SettingId.AddExamNotification:
        if (WriteCalendar.askForCalendar(3)) {
          WriteCalendar.setExamCalendar();
        }
        break;

      case SettingId.StorageStat:
        pushIndexPage(this.pageInfo, 'CleanStorage');
        break;

      case SettingId.Help:
        pushIndexPage(this.pageInfo, 'Help');
        break;

      case SettingId.About:
        pushIndexPage(this.pageInfo, 'About');
        break;

      case SettingId.ExitApp:
        WantAbility.quit(hostContext());

      default:
        this.showMessage($r('app.string.under_construction'));
        break;
    }
  }

  /**
   * Tabs 主控程序
   */
  // defPlaceholder = new ComponentContent(this.getUIContext(), wrapBuilder(SplitPlaceholder));
  pageInfo: NavPathStack = new NavPathStack();
  // 分栏模式偏好（自适应/强制单栏），.mode()绑定此值才能保持自适应；
  // isSplit存onNavigationModeChange回报的实际模式，供Webview等页面判断
  @StorageLink('adaptSplit') adaptSplit: NavigationMode = NavigationMode.Auto;
  @StorageLink('isSplit') isSplit: NavigationMode = NavigationMode.Auto;

  build() {
    Stack() {
      if (BackgroundImage.showImage)
        Image(BackgroundImage.pic)
          .height('100%')
          .width('100%')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .autoResize(true)
          .opacity(BackgroundImage.effectiveBrightness)

      Navigation(this.pageInfo) {
        HdsTabs({ controller: this.tabsController }) {
          /**
           * Tab: 首页
           */
          TabContent() {
            this.pageStart()
          }
          .padding({ left: 7, right: 7 })
          .backgroundColor(BackgroundImage.showImage ? undefined : $r('app.color.normal_background'))
          .tabBar(this.tabBuilder($r('app.string.page_start'), 0, $r('app.media.tab0_selected'), $r('app.media.tab0_unselected')))
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

          /**
           * Tab: 功能
           */
          TabContent() {
            this.pageFunction()
          }
          .padding({ left: 7, right: 7 })
          .backgroundColor(BackgroundImage.showImage ? undefined : $r('app.color.normal_background'))
          .tabBar(this.tabBuilder($r('app.string.page_function'), 1, $r('app.media.tab1_selected'), $r('app.media.tab1_unselected')))
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

          /**
           * Tab: 设置
           */
          TabContent() {
            this.pageSettings()
          }
          .padding({ left: 7, right: 7 })
          .backgroundColor(BackgroundImage.showImage ? undefined : $r('app.color.normal_background'))
          .tabBar(this.tabBuilder($r('app.string.page_settings'), 2, $r('app.media.tab2_selected'),
            $r('app.media.tab2_unselected')))
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

        }
        .vertical(false)
        .barPosition(BarPosition.End)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onAnimationStart((_index: number, targetIndex: number) => {
          this.currentIndex = targetIndex;
        })
        .barOverlap(true)
        .barFloatingStyle({
          barBottomMargin: 5,
          systemMaterialEffect: {
            materialType: hdsMaterial.MaterialType.ADAPTIVE,
            materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
          }
        })
      }
      .enableDragBar(true)
      .navBarWidth('360vp')
      .navBarWidthRange(['336vp', '50%'])
      .hideTitleBar(true)
      .hideToolBar(true)
      .mode(this.adaptSplit)
      .onNavigationModeChange((mode: NavigationMode) => {
        this.isSplit = mode;
      })
      // .splitPlaceholder(this.defPlaceholder)

      if (BackgroundImage.opacityLevel !== 1)
        Image(BackgroundImage.pic)
          .height('100%')
          .width('100%')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .autoResize(true)
          .opacity((1 - BackgroundImage.opacityLevel) * BackgroundImage.effectiveBrightness)
          .hitTestBehavior(HitTestMode.None)
    }
    .height('100%')
    .width('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .backgroundColor(BackgroundImage.showImage ? $r('app.color.pure_white_or_black') : $r('app.color.normal_background'))
  }
}
