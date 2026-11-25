import UnifiedPreferences, {
  AUTO_SYNC_ALLOW_FALLBACK_KEY, AUTO_SYNC_ENABLED_KEY, AUTO_SYNC_EXAM_KEY, AUTO_SYNC_LIBRARY_KEY,
  AUTO_SYNC_SCHEDULE_KEY, AUTO_SYNC_SECOND_CLASS_KEY, AUTO_SYNC_SEMESTER_KEY, SECOND_CLASS_REMIND_KEY
} from '../utils/UnifyPreference';
import ScheduleManager from '../utils/Classes/ScheduleManager';
import AutoSyncManager from '../utils/sync/AutoSyncManager';
import * as SyncStatusStorage from '../utils/sync/SyncStatusStorage';
import { SourceStatus, SyncSourceId } from '../utils/sync/SyncTypes';
import { intervalLabelFor, intervalMsFor, intervalOptionsFor, setIntervalMsFor } from '../utils/sync/SyncIntervals';
import TgcStore from '../utils/sync/TgcStore';
import { clearAllLoginState } from '../utils/sync/CookieBridge';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import accountInfoProvider from '../utils/Encryption';
import * as SecondClassReminder from '../utils/SecondClassReminder';
import { SECOND_CLASS_REMIND_UPDATED_EVENT } from '../utils/SecondClassReminder';
import { hostContext } from '../constants/BasicConstants';

const DAY_MS = 24 * 60 * 60 * 1000;

@Builder
export function SyncSettingsBuilder(name: string, param?: Object) {
  SyncSettings();
}

function emptySourceStatus(): SourceStatus {
  return { lastAttemptAt: 0, lastSuccessAt: 0, state: 'idle', changed: 0, message: '' };
}

@Entry
@Component
struct SyncSettings {
  @State autoSyncEnabled: boolean = false;
  @State hasCredentials: boolean = false;
  @State scheduleOn: boolean = true;
  @State examOn: boolean = true;
  @State libraryOn: boolean = true;
  @State secondClassOn: boolean = false;
  @State secondClassRemind: boolean = false;
  @State remindRuleLabel: string = '不筛选';
  @State allowFallback: boolean = true;
  @State semesterLabel: string = '未设置';
  @State scheduleIntervalLabel: string = '1 天';
  @State examIntervalLabel: string = '1 天';
  @State libraryIntervalLabel: string = '6 小时';
  @State secondClassIntervalLabel: string = '6 小时';
  @State running: boolean = false;
  @State lastRunAt: number = 0;
  @State tgcSavedAt: number = 0;
  @State scheduleStatus: SourceStatus = emptySourceStatus();
  @State examStatus: SourceStatus = emptySourceStatus();
  @State libraryStatus: SourceStatus = emptySourceStatus();
  @State secondClassStatus: SourceStatus = emptySourceStatus();
  private alive: boolean = true;
  private pathStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.reload();
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private accentColor(): string {
    const index: number = Math.min(presetColor.length - 1, Math.max(0, Math.trunc(BackgroundImage.themeColor)));
    return presetColor[index].accentColor;
  }

  private reload(): void {
    this.autoSyncEnabled = UnifiedPreferences.getBoolSync(AUTO_SYNC_ENABLED_KEY, false);
    this.refreshAccountState();
    this.scheduleOn = UnifiedPreferences.getBoolSync(AUTO_SYNC_SCHEDULE_KEY, true);
    this.examOn = UnifiedPreferences.getBoolSync(AUTO_SYNC_EXAM_KEY, true);
    this.libraryOn = UnifiedPreferences.getBoolSync(AUTO_SYNC_LIBRARY_KEY, true);
    this.secondClassOn = UnifiedPreferences.getBoolSync(AUTO_SYNC_SECOND_CLASS_KEY, false);
    this.secondClassRemind = UnifiedPreferences.getBoolSync(SECOND_CLASS_REMIND_KEY, false);
    this.allowFallback = UnifiedPreferences.getBoolSync(AUTO_SYNC_ALLOW_FALLBACK_KEY, true);
    this.refreshSemesterLabel();
    this.refreshIntervalLabels();
    this.refreshRemindRuleLabel();
    this.refreshStatuses();
    this.tgcSavedAt = TgcStore.savedAt();
  }

  /** 账号密码是自动更新的前提；被清空时同步把总开关关闭，避免留下无法工作的开启态 */
  private refreshAccountState(): void {
    this.hasCredentials = accountInfoProvider.getUID() !== '' && accountInfoProvider.getPassword() !== '';
    if (!this.hasCredentials && this.autoSyncEnabled) {
      this.autoSyncEnabled = false;
      UnifiedPreferences.putSync(AUTO_SYNC_ENABLED_KEY, false);
      AutoSyncManager.cancel();
    }
  }

  private refreshStatuses(): void {
    this.scheduleStatus = SyncStatusStorage.getSourceStatus('schedule');
    this.examStatus = SyncStatusStorage.getSourceStatus('exam');
    this.libraryStatus = SyncStatusStorage.getSourceStatus('library');
    this.secondClassStatus = SyncStatusStorage.getSourceStatus('secondClass');
    this.lastRunAt = SyncStatusStorage.getStatus().lastRunAt;
  }

  private refreshSemesterLabel(): void {
    const target: number = UnifiedPreferences.getNumberSync(AUTO_SYNC_SEMESTER_KEY, 0);
    const semesters = ScheduleManager.semesters;
    for (let i = 0; i < semesters.length; i++) {
      if (semesters[i].createTime === target) {
        this.semesterLabel = semesters[i].name;
        return;
      }
    }
    this.semesterLabel = '未设置';
  }

  private refreshIntervalLabels(): void {
    this.scheduleIntervalLabel = intervalLabelFor('schedule');
    this.examIntervalLabel = intervalLabelFor('exam');
    this.libraryIntervalLabel = intervalLabelFor('library');
    this.secondClassIntervalLabel = intervalLabelFor('secondClass');
  }

  private refreshRemindRuleLabel(): void {
    const rules = SecondClassReminder.getRules();
    this.remindRuleLabel = `${rules.length} 条规则`;
  }

  private notifyRemindChanged(): void {
    hostContext().eventHub.emit(SECOND_CLASS_REMIND_UPDATED_EVENT);
  }

  private pickSemester(): void {
    const semesters = ScheduleManager.semesters;
    const range: string[] = ['未设置'];
    for (let i = 0; i < semesters.length; i++) {
      range.push(semesters[i].name);
    }
    const target: number = UnifiedPreferences.getNumberSync(AUTO_SYNC_SEMESTER_KEY, 0);
    let selected: number = 0;
    for (let i = 0; i < semesters.length; i++) {
      if (semesters[i].createTime === target) {
        selected = i + 1;
        break;
      }
    }
    this.getUIContext().showTextPickerDialog({
      range: range,
      selected: selected,
      canLoop: false,
      onAccept: (value: TextPickerResult) => {
        const index: number = typeof value.index === 'number' ? value.index : value.index[0];
        const createTime: number = index === 0 ? 0 : semesters[index - 1].createTime;
        UnifiedPreferences.putSync(AUTO_SYNC_SEMESTER_KEY, createTime);
        this.refreshSemesterLabel();
      }
    });
  }

  private pickInterval(id: SyncSourceId): void {
    const options = intervalOptionsFor(id);
    const labels: string[] = [];
    const current: number = intervalMsFor(id);
    let selected: number = 0;
    for (let i = 0; i < options.length; i++) {
      labels.push(options[i].label);
      if (options[i].valueMs === current) {
        selected = i;
      }
    }
    this.getUIContext().showTextPickerDialog({
      range: labels,
      selected: selected,
      canLoop: false,
      onAccept: (value: TextPickerResult) => {
        const index: number = typeof value.index === 'number' ? value.index : value.index[0];
        setIntervalMsFor(id, options[index].valueMs);
        this.refreshIntervalLabels();
      }
    });
  }

  private formatDate(timestamp: number): string {
    if (timestamp <= 0) {
      return '未设置';
    }
    const date = new Date(timestamp);
    return `${date.getFullYear()}年${date.getMonth() + 1}月${date.getDate()}日`;
  }

  private formatTime(timestamp: number): string {
    const date = new Date(timestamp);
    const now = new Date();
    const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const hh = date.getHours().toString().padStart(2, '0');
    const mm = date.getMinutes().toString().padStart(2, '0');
    if (timestamp >= todayStart) {
      return `今天 ${hh}:${mm}`;
    }
    if (timestamp >= todayStart - DAY_MS) {
      return `昨天 ${hh}:${mm}`;
    }
    if (date.getFullYear() === now.getFullYear()) {
      return `${date.getMonth() + 1}月${date.getDate()}日 ${hh}:${mm}`;
    }
    return `${date.getFullYear()}年${date.getMonth() + 1}月${date.getDate()}日`;
  }

  private masterDesc(): string {
    if (!this.hasCredentials) {
      return '请先在设置页的 \udb81\udc9b 处填写统一身份认证账号才能继续';
    }
    if (!this.autoSyncEnabled) {
      return '已关闭，冷启动不会发起任何自动更新请求';
    }
    return this.lastRunAt > 0 ? `上次运行：${this.formatTime(this.lastRunAt)}` : '尚未运行';
  }

  private sourceDesc(id: SyncSourceId, enabled: boolean, status: SourceStatus): string {
    if (!enabled) {
      return id === 'secondClass' ? '默认关闭，开启后同步第二课堂快照' : '已关闭，仍可手动导入';
    }
    if (id === 'schedule' && UnifiedPreferences.getNumberSync(AUTO_SYNC_SEMESTER_KEY, 0) <= 0) {
      return '未指定目标学期，课表不会自动更新';
    }
    if (status.state === 'running') {
      return '正在更新…';
    }
    if (status.state === 'failed') {
      return status.message !== '' ? `更新失败：${status.message}` : '更新失败';
    }
    if (status.state === 'need_login') {
      return '账号或密码可能已变更，需要重新设置账号';
    }
    if (status.state === 'need_fallback') {
      return '等待在可见页面完成登录验证';
    }
    if (status.state === 'interrupted') {
      return '上次更新被中断';
    }
    if (status.lastSuccessAt <= 0) {
      return status.message !== '' ? status.message : '从未成功更新';
    }
    const lastSuccess: string = `上次成功：${this.formatTime(status.lastSuccessAt)}`;
    return status.message !== '' ? `${lastSuccess} · ${status.message}` : lastSuccess;
  }

  private onRunTap(): void {
    if (this.running) {
      AutoSyncManager.cancel();
      this.toast('正在取消更新…');
      return;
    }
    if (AutoSyncManager.isRunning()) {
      this.toast('正在更新，请稍候');
      return;
    }
    this.startManualRun();
  }

  private async startManualRun(): Promise<void> {
    this.running = true;
    try {
      const summary = await AutoSyncManager.runNow('manual');
      if (!this.alive) {
        return;
      }
      if (summary.alreadyRunning) {
        this.toast('正在更新，请稍候');
      } else if (summary.cancelled) {
        this.toast('更新已取消');
      } else {
        let changed: number = 0;
        for (let i = 0; i < summary.results.length; i++) {
          changed += summary.results[i].changed;
        }
        this.toast(changed > 0 ? `更新完成，共更新 ${changed} 项` : '更新完成');
      }
    } catch (error) {
      if (!this.alive) {
        return;
      }
      this.toast(`更新失败：${(error as Error).message}`);
    } finally {
      if (this.alive) {
        this.running = false;
        this.refreshStatuses();
      }
    }
  }

  private confirmClearLogin(): void {
    this.getUIContext().showAlertDialog({
      title: '清除网页登录状态',
      message: '将清除自动更新保存的登录凭据与网页 Cookie，之后需要重新登录才能继续自动更新。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      gridCount: 4,
      primaryButton: {
        value: $r('app.string.cancel'),
        action: () => {
        }
      },
      secondaryButton: {
        value: '清除',
        style: DialogButtonStyle.HIGHLIGHT,
        action: () => {
          this.clearLoginState();
        }
      }
    });
  }

  private async clearLoginState(): Promise<void> {
    try {
      await clearAllLoginState();
      if (!this.alive) {
        return;
      }
      this.tgcSavedAt = TgcStore.savedAt();
      this.toast('已清除登录状态');
    } catch (error) {
      if (!this.alive) {
        return;
      }
      this.toast('清除失败，请稍后重试');
    }
  }

  private toast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          // 总开关
          Column() {
            SyncToggleRow({
              title: '启动时自动更新',
              desc: this.masterDesc(),
              isOn: this.autoSyncEnabled,
              toggleEnabled: this.hasCredentials,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.autoSyncEnabled = value;
                UnifiedPreferences.putSync(AUTO_SYNC_ENABLED_KEY, value);
                // 关闭总开关时终止在途同步，下次冷启动也不再触发
                if (!value) {
                  AutoSyncManager.cancel();
                }
              }
            })
          }
          .width('100%')
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)

          // 更新来源
          Column() {
            Text('更新来源')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 4 })

            SyncToggleRow({
              title: '课表',
              desc: this.sourceDesc('schedule', this.scheduleOn, this.scheduleStatus),
              isOn: this.scheduleOn,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.scheduleOn = value;
                UnifiedPreferences.putSync(AUTO_SYNC_SCHEDULE_KEY, value);
              }
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncToggleRow({
              title: '考试',
              desc: this.sourceDesc('exam', this.examOn, this.examStatus),
              isOn: this.examOn,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.examOn = value;
                UnifiedPreferences.putSync(AUTO_SYNC_EXAM_KEY, value);
              }
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncToggleRow({
              title: '图书借阅',
              desc: this.sourceDesc('library', this.libraryOn, this.libraryStatus),
              isOn: this.libraryOn,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.libraryOn = value;
                UnifiedPreferences.putSync(AUTO_SYNC_LIBRARY_KEY, value);
              }
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncToggleRow({
              title: '第二课堂',
              desc: this.sourceDesc('secondClass', this.secondClassOn, this.secondClassStatus),
              isOn: this.secondClassOn,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.secondClassOn = value;
                UnifiedPreferences.putSync(AUTO_SYNC_SECOND_CLASS_KEY, value);
              }
            })
          }
          .width('100%')
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)

          // 目标学期
          Column() {
            SyncSelectRow({
              title: '目标学期',
              value: this.semesterLabel,
              desc: '课表只写入该学期；未指定时课表任务跳过',
              onTap: () => this.pickSemester()
            })
          }
          .width('100%')
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)

          // 更新间隔
          Column() {
            Text('更新间隔')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 4 })

            SyncSelectRow({
              title: '课表',
              value: this.scheduleIntervalLabel,
              desc: '',
              onTap: () => this.pickInterval('schedule')
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncSelectRow({
              title: '考试',
              value: this.examIntervalLabel,
              desc: '',
              onTap: () => this.pickInterval('exam')
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncSelectRow({
              title: '图书借阅',
              value: this.libraryIntervalLabel,
              desc: '',
              onTap: () => this.pickInterval('library')
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncSelectRow({
              title: '第二课堂',
              value: this.secondClassIntervalLabel,
              desc: '',
              onTap: () => this.pickInterval('secondClass')
            })
          }
          .width('100%')
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)

          // 第二课堂：提醒与展示入口
          Column() {
            Text('第二课堂')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 4 })

            SyncToggleRow({
              title: '第二课堂提醒',
              desc: '未报名项目命中规则时在首页提示。请注意，不会发送系统通知',
              isOn: this.secondClassRemind,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.secondClassRemind = value;
                UnifiedPreferences.putSync(SECOND_CLASS_REMIND_KEY, value);
                // 首次打开且未配置规则时，先写入「全部未报名项目」，用户可再进规则页细分
                if (value && SecondClassReminder.getRules().length === 0) {
                  SecondClassReminder.setRules([SecondClassReminder.createRule('全部未报名项目', {})]);
                  this.refreshRemindRuleLabel();
                }
                this.notifyRemindChanged();
              }
            })
            Divider()
              .strokeWidth('0.6vp')
              .color($r('sys.color.comp_divider'))
              .margin({ left: 16, right: 16 })

            SyncSelectRow({
              title: '提醒规则',
              value: this.remindRuleLabel,
              desc: '按「时间 + 模块 + 关键词」自由组合，可添加多条；不筛选时只在详情页查看全部可报名项目',
              onTap: () => this.pathStack.pushPath({ name: 'SecondClassRulePage' })
            })
          }
          .width('100%')
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)

          // 登录兜底
          Column() {
            SyncToggleRow({
              title: '需要验证码时弹出页面手动登录',
              desc: '仅在登录触发验证码或页面结构未确认时打开一次可见页面',
              isOn: this.allowFallback,
              accentColor: this.accentColor(),
              onToggle: (value: boolean) => {
                this.allowFallback = value;
                UnifiedPreferences.putSync(AUTO_SYNC_ALLOW_FALLBACK_KEY, value);
              }
            })
          }
          .width('100%')
          .borderRadius(20)
          .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
          .backgroundBlurStyle(BackgroundImage.blurLevel)

          // 操作
          Row() {
            Button(this.tgcSavedAt > 0 ? `清除登录状态（${this.formatTime(this.tgcSavedAt)}）` : '尚未尝试登录')
              .buttonStyle(ButtonStyleMode.TEXTUAL)
              .fontColor($r('app.color.red'))
              .layoutWeight(1)
              .onClick(() => this.confirmClearLogin())

            Button(this.running ? '取消更新' : '立即更新')
              .backgroundColor(this.running ? $r('app.color.red') : this.accentColor())
              .onClick(() => this.onRunTap())
          }
          .height(40)
        }
        .width('100%')
        .padding(12)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .align(Alignment.Top)
    }
    .title($r('app.string.auto_update'), {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .backButtonIcon($r('app.media.close'))
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .onShown(() => {
      this.refreshRemindRuleLabel();
      this.refreshAccountState();
    })
  }
}

@Component
struct SyncToggleRow {
  @Prop title: string = '';
  @Prop desc: string = '';
  @Prop isOn: boolean = false;
  @Prop toggleEnabled: boolean = true;
  @Prop accentColor: string = '#4A90E2';
  onToggle: (value: boolean) => void = () => {
  };

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(16)
          .fontColor($r('app.color.normal_text'))
        if (this.desc !== '') {
          Text(this.desc)
            .fontSize(12)
            .fontColor(this.toggleEnabled ? $r('app.color.transparent_text') : $r('app.color.red'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.isOn })
        .selectedColor(this.accentColor)
        .enabled(this.toggleEnabled)
        .onChange((value: boolean) => this.onToggle(value))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
  }
}

@Component
struct SyncSelectRow {
  @Prop title: string = '';
  @Prop value: string = '';
  @Prop desc: string = '';
  onTap: () => void = () => {
  };

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(16)
          .fontColor($r('app.color.normal_text'))
        if (this.desc !== '') {
          Text(this.desc)
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.value)
        .fontSize(14)
        .fontColor($r('app.color.transparent_text'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '45%' })

      Image($r('app.media.right_arrow'))
        .width('12vp')
        .height('12vp')
        .draggable(false)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .onClick(() => this.onTap())
  }
}