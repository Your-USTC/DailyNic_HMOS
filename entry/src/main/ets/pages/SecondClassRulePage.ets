import { SecondClassModule } from '../utils/SecondClassStorage';
import * as SecondClassStorage from '../utils/SecondClassStorage';
import * as SecondClassReminder from '../utils/SecondClassReminder';
import {
  SecondClassClause, SecondClassRule, SecondClassWeekWindow, SECOND_CLASS_REMIND_UPDATED_EVENT,
  TIME_OPTION_ANY, TIME_OPTION_CUSTOM
} from '../utils/SecondClassReminder';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import { hostContext } from '../constants/BasicConstants';

const WEEKDAY_LABELS: string[] = ['日', '一', '二', '三', '四', '五', '六'];

@Builder
export function SecondClassRuleBuilder(name: string, param?: Object) {
  SecondClassRulePage();
}

/**
 * 第二课堂提醒规则编辑（设计 §7.4.4）：
 * 用户逐条组合「时间 + 模块 + 关键词」；规则之间取或，命中项按规则名分组展示。
 */
@Entry
@Component
struct SecondClassRulePage {
  @State rules: SecondClassRule[] = [];
  @State modules: SecondClassModule[] = [];
  @State showEditor: boolean = false;
  @State editingId: string = '';
  @State keywordText: string = '';
  @State timeOptionId: string = TIME_OPTION_ANY;
  @State customWeekdays: number[] = [];
  @State customStart: string = '18:00';
  @State customEnd: string = '22:00';
  @State selectedModuleKeys: string[] = [];

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    this.rules = SecondClassReminder.getRules().slice();
    this.modules = SecondClassStorage.getSnapshot().modules;
  }

  private accentColor(): string {
    const index: number = Math.min(presetColor.length - 1, Math.max(0, Math.trunc(BackgroundImage.themeColor)));
    return presetColor[index].accentColor;
  }

  private toast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private persist(rules: SecondClassRule[]): void {
    SecondClassReminder.setRules(rules);
    this.rules = rules;
    hostContext().eventHub.emit(SECOND_CLASS_REMIND_UPDATED_EVENT);
  }

  private clauseOf(rule: SecondClassRule): SecondClassClause {
    return rule.clauses.length > 0 ? rule.clauses[0] : {};
  }

  private containsKey(keys: string[], key: string): boolean {
    for (let i = 0; i < keys.length; i++) {
      if (keys[i] === key) {
        return true;
      }
    }
    return false;
  }

  private containsDay(days: number[], day: number): boolean {
    for (let i = 0; i < days.length; i++) {
      if (days[i] === day) {
        return true;
      }
    }
    return false;
  }

  private toggleModule(key: string): void {
    const next: string[] = [];
    let found = false;
    for (let i = 0; i < this.selectedModuleKeys.length; i++) {
      if (this.selectedModuleKeys[i] === key) {
        found = true;
      } else {
        next.push(this.selectedModuleKeys[i]);
      }
    }
    if (!found) {
      next.push(key);
    }
    this.selectedModuleKeys = next;
  }

  private toggleWeekday(day: number): void {
    const next: number[] = [];
    let found = false;
    for (let i = 0; i < this.customWeekdays.length; i++) {
      if (this.customWeekdays[i] === day) {
        found = true;
      } else {
        next.push(this.customWeekdays[i]);
      }
    }
    if (!found) {
      next.push(day);
    }
    next.sort((a: number, b: number): number => a - b);
    this.customWeekdays = next;
  }

  private setEnabled(rule: SecondClassRule, enabled: boolean): void {
    const next: SecondClassRule[] = [];
    for (let i = 0; i < this.rules.length; i++) {
      const item = this.rules[i];
      if (item.id === rule.id) {
        next.push({ id: item.id, name: item.name, enabled: enabled, clauses: item.clauses });
      } else {
        next.push(item);
      }
    }
    this.persist(next);
  }

  private confirmDelete(rule: SecondClassRule): void {
    this.getUIContext().showAlertDialog({
      title: '删除提醒规则',
      message: `确定删除「${rule.name}」？`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      gridCount: 4,
      primaryButton: {
        value: $r('app.string.cancel'),
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        style: DialogButtonStyle.HIGHLIGHT,
        action: () => {
          const next: SecondClassRule[] = [];
          for (let i = 0; i < this.rules.length; i++) {
            if (this.rules[i].id !== rule.id) {
              next.push(this.rules[i]);
            }
          }
          this.persist(next);
        }
      }
    });
  }

  private openNew(): void {
    this.editingId = '';
    this.keywordText = '';
    this.timeOptionId = TIME_OPTION_ANY;
    this.customWeekdays = [];
    this.customStart = '18:00';
    this.customEnd = '22:00';
    this.selectedModuleKeys = [];
    this.showEditor = true;
  }

  private openEdit(rule: SecondClassRule): void {
    const clause = this.clauseOf(rule);
    this.editingId = rule.id;
    this.keywordText = clause.keywords !== undefined ? clause.keywords.join(' ') : '';
    this.selectedModuleKeys = clause.moduleKeys !== undefined ? clause.moduleKeys.slice() : [];
    this.timeOptionId = SecondClassReminder.timeOptionOfClause(clause);
    this.customWeekdays = [];
    this.customStart = '18:00';
    this.customEnd = '22:00';
    const windows = clause.weekWindows;
    if (this.timeOptionId === TIME_OPTION_CUSTOM && windows !== undefined && windows.length > 0) {
      const days: number[] = [];
      for (let i = 0; i < windows.length; i++) {
        const weekday = windows[i].weekday;
        if (!this.containsDay(days, weekday)) {
          days.push(weekday);
        }
      }
      days.sort((a: number, b: number): number => a - b);
      this.customWeekdays = days;
      this.customStart = windows[0].start;
      this.customEnd = windows[0].end;
    }
    this.showEditor = true;
  }

  private usesWeekWindows(): boolean {
    return this.timeOptionId === TIME_OPTION_CUSTOM ||
      SecondClassReminder.windowsOfOption(this.timeOptionId).length > 0;
  }

  private pickTimeOption(): void {
    const options = SecondClassReminder.timeOptions();
    const labels: string[] = [];
    let selected = 0;
    for (let i = 0; i < options.length; i++) {
      labels.push(options[i].label);
      if (options[i].id === this.timeOptionId) {
        selected = i;
      }
    }
    this.getUIContext().showTextPickerDialog({
      range: labels,
      selected: selected,
      canLoop: false,
      onAccept: (value: TextPickerResult) => {
        const index: number = typeof value.index === 'number' ? value.index : value.index[0];
        this.timeOptionId = options[index].id;
        if (this.timeOptionId === TIME_OPTION_CUSTOM && this.customWeekdays.length === 0) {
          this.customWeekdays = [1, 2, 3, 4, 5];
        }
      }
    });
  }

  private pickClock(isStart: boolean): void {
    const current = isStart ? this.customStart : this.customEnd;
    const parts = current.split(':');
    const selected = new Date();
    selected.setHours(Number(parts[0]), Number(parts[1]), 0, 0);
    this.getUIContext().showTimePickerDialog({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const text = `${value.hour.toString().padStart(2, '0')}:${value.minute.toString().padStart(2, '0')}`;
        if (isStart) {
          this.customStart = text;
        } else {
          this.customEnd = text;
        }
      }
    });
  }

  private buildClause(): SecondClassClause | null {
    const clause: SecondClassClause = {};
    const keywords = SecondClassReminder.parseKeywords(this.keywordText);
    if (keywords.length > 0) {
      clause.keywords = keywords;
    }
    if (this.selectedModuleKeys.length > 0) {
      clause.moduleKeys = this.selectedModuleKeys.slice();
    }
    const withinDays = SecondClassReminder.withinDaysOfOption(this.timeOptionId);
    if (withinDays > 0) {
      clause.withinDays = withinDays;
    }
    if (this.timeOptionId === TIME_OPTION_CUSTOM) {
      if (this.customWeekdays.length === 0) {
        this.toast('请至少选择一个星期');
        return null;
      }
      const windows: SecondClassWeekWindow[] = [];
      for (let i = 0; i < this.customWeekdays.length; i++) {
        windows.push({ weekday: this.customWeekdays[i], start: this.customStart, end: this.customEnd });
      }
      clause.weekWindows = windows;
    } else {
      const windows = SecondClassReminder.windowsOfOption(this.timeOptionId);
      if (windows.length > 0) {
        clause.weekWindows = windows;
      }
    }
    return clause;
  }

  private buildRuleName(clause: SecondClassClause): string {
    const parts: string[] = [];
    const keys = clause.moduleKeys;
    if (keys !== undefined && keys.length > 0) {
      const names: string[] = [];
      for (let i = 0; i < keys.length; i++) {
        let label = keys[i];
        for (let j = 0; j < this.modules.length; j++) {
          if (this.modules[j].key === keys[i]) {
            label = this.modules[j].name;
            break;
          }
        }
        names.push(label);
      }
      parts.push(names.join('、'));
    }
    parts.push(SecondClassReminder.describeTime(clause));
    const keywords = clause.keywords;
    if (keywords !== undefined && keywords.length > 0) {
      parts.push(`含“${keywords.join('、')}”`);
    }
    if (parts.length === 1 && parts[0] === '不限时间') {
      return '全部未报名项目';
    }
    return parts.join(' · ');
  }

  private saveRule(): void {
    const clause = this.buildClause();
    if (clause === null) {
      return;
    }
    const name = this.buildRuleName(clause);
    if (this.editingId === '') {
      this.persist(this.rules.concat([SecondClassReminder.createRule(name, clause)]));
    } else {
      const next: SecondClassRule[] = [];
      for (let i = 0; i < this.rules.length; i++) {
        const item = this.rules[i];
        if (item.id === this.editingId) {
          next.push({ id: item.id, name: name, enabled: item.enabled, clauses: [clause] });
        } else {
          next.push(item);
        }
      }
      this.persist(next);
    }
    this.showEditor = false;
  }

  private cardBackground(): ResourceColor {
    return BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : '#0000';
  }

  @Builder
  ruleRow(rule: SecondClassRule) {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        Text(rule.name)
          .fontSize(16)
          .fontColor($r('app.color.normal_text'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(rule.enabled ? '已启用 · 点击编辑' : '已停用 · 点击编辑')
          .fontSize(12)
          .fontColor($r('app.color.transparent_text'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => this.openEdit(rule))

      Toggle({ type: ToggleType.Switch, isOn: rule.enabled })
        .selectedColor(this.accentColor())
        .onChange((value: boolean) => this.setEnabled(rule, value))

      Text('删除')
        .fontSize(13)
        .fontColor($r('app.color.red'))
        .padding({ left: 6, right: 4, top: 8, bottom: 8 })
        .onClick(() => this.confirmDelete(rule))
    }
    .width('100%')
    .padding({ left: 16, right: 12, top: 12, bottom: 12 })
  }

  @Builder
  timeOptionRow() {
    Row({ space: 8 }) {
      Text('时间')
        .fontSize(15)
        .fontColor($r('app.color.normal_text'))
        .layoutWeight(1)
      Text(SecondClassReminder.timeOptionLabel(this.timeOptionId))
        .fontSize(14)
        .fontColor($r('app.color.transparent_text'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '60%' })
      Image($r('app.media.right_arrow'))
        .width('12vp')
        .height('12vp')
        .draggable(false)
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .onClick(() => this.pickTimeOption())
  }

  @Builder
  clockRow(title: string, isStart: boolean) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(15)
        .fontColor($r('app.color.normal_text'))
        .layoutWeight(1)
      Text(isStart ? this.customStart : this.customEnd)
        .fontSize(14)
        .fontColor($r('app.color.transparent_text'))
      Image($r('app.media.right_arrow'))
        .width('12vp')
        .height('12vp')
        .draggable(false)
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .onClick(() => this.pickClock(isStart))
  }

  @Builder
  weekdayChip(day: number) {
    Text(WEEKDAY_LABELS[day])
      .fontSize(14)
      .fontColor(this.containsDay(this.customWeekdays, day) ? Color.White : $r('app.color.normal_text'))
      .width(36)
      .height(36)
      .textAlign(TextAlign.Center)
      .borderRadius(18)
      .backgroundColor(this.containsDay(this.customWeekdays, day) ?
        this.accentColor() : $r('app.color.list_item_count_background'))
      .margin({ right: 6, top: 4 })
      .onClick(() => this.toggleWeekday(day))
  }

  @Builder
  moduleChip(module: SecondClassModule) {
    Text(module.name)
      .fontSize(14)
      .fontColor(this.containsKey(this.selectedModuleKeys, module.key) ?
        Color.White : $r('app.color.normal_text'))
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .borderRadius(16)
      .backgroundColor(this.containsKey(this.selectedModuleKeys, module.key) ?
        this.accentColor() : $r('app.color.list_item_count_background'))
      .margin({ right: 8, top: 6 })
      .onClick(() => this.toggleModule(module.key))
  }

  @Builder
  editorSheet() {
    Column({ space: 12 }) {
      Row() {
        Text(this.editingId === '' ? '添加提醒规则' : '编辑提醒规则')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.normal_text'))
          .layoutWeight(1)
        Text('取消')
          .fontSize(14)
          .fontColor($r('app.color.transparent_text'))
          .padding(6)
          .onClick(() => {
            this.showEditor = false;
          })
      }
      .width('100%')

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 6 }) {
            Text('关键词')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
            TextInput({ text: this.keywordText, placeholder: '标题或地点包含的词，多个用空格或逗号分隔' })
              .fontSize(15)
              .backgroundColor($r('app.color.list_item_count_background'))
              .borderRadius(12)
              .onChange((value: string) => {
                this.keywordText = value;
              })
            Text('命中标题或地点中的任意一个关键词即可；留空表示不限制')
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
          }
          .width('100%')
          .padding(12)
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(this.cardBackground())
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .borderRadius(16)

          Column() {
            this.timeOptionRow()
            if (this.timeOptionId === TIME_OPTION_CUSTOM) {
              Divider()
                .strokeWidth('0.6vp')
                .color($r('sys.color.comp_divider'))
              Text('星期')
                .fontSize(13)
                .fontColor($r('app.color.transparent_text'))
                .width('100%')
                .margin({ top: 8 })
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach([0, 1, 2, 3, 4, 5, 6], (day: number) => {
                  this.weekdayChip(day)
                }, (day: number) => `${day}`)
              }
              .width('100%')
              this.clockRow('开始时间', true)
              this.clockRow('结束时间', false)
              Text('结束时间不晚于开始时间时按跨零点处理')
                .fontSize(12)
                .fontColor($r('app.color.transparent_text'))
                .width('100%')
                .padding({ bottom: 6 })
            }
            if (this.usesWeekWindows()) {
              Text('星期时段只在未来 14 天内匹配')
                .fontSize(12)
                .fontColor($r('app.color.transparent_text'))
                .width('100%')
                .padding({ bottom: 6 })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(this.cardBackground())
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .borderRadius(16)

          Column({ space: 4 }) {
            Text('模块')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
            if (this.modules.length === 0) {
              Text('暂无可选模块，请先在设置页同步第二课堂快照')
                .fontSize(12)
                .fontColor($r('app.color.transparent_text'))
                .width('100%')
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.modules, (module: SecondClassModule) => {
                  this.moduleChip(module)
                }, (module: SecondClassModule) => module.key)
              }
              .width('100%')
            }
            Text('不选表示不限模块')
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
          }
          .width('100%')
          .padding(12)
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(this.cardBackground())
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .borderRadius(16)

          Text('规则之间取或：命中任一规则都会在首页提示；只筛选未报名且未结束的项目。')
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
            .width('100%')
            .padding({ left: 4, right: 4 })
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)

      Button('保存规则', { buttonStyle: ButtonStyleMode.NORMAL })
        .width('100%')
        .height(40)
        .fontSize(16)
        .fontColor(Color.White)
        .backgroundColor(this.accentColor())
        .onClick(() => this.saveRule())
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    .backgroundColor($r('app.color.normal_background'))
  }

  build() {
    NavDestination() {
      List({ space: 10 }) {
        ListItem() {
          Text('规则决定首页提醒哪些未报名项目；可添加多条，命中结果按规则名分组。')
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
            .width('100%')
            .padding({ left: 4, right: 4, top: 4 })
        }

        if (this.rules.length === 0) {
          ListItem() {
            Text('暂无提醒规则，添加后将按「时间 + 模块 + 关键词」筛选未报名项目。')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(16)
              .backgroundColor(this.cardBackground())
              .backgroundBlurStyle(BackgroundImage.blurLevel)
              .borderRadius(16)
          }
        }

        ForEach(this.rules, (rule: SecondClassRule) => {
          ListItem() {
            this.ruleRow(rule)
          }
          .backgroundColor(this.cardBackground())
          .backgroundBlurStyle(BackgroundImage.blurLevel)
          .borderRadius(16)
        }, (rule: SecondClassRule) => rule.id)

        ListItem() {
          Button('添加规则', { buttonStyle: ButtonStyleMode.NORMAL })
            .width('100%')
            .height(40)
            .fontSize(16)
            .fontColor(Color.White)
            .backgroundColor(this.accentColor())
            .onClick(() => this.openNew())
        }
        .margin({ top: 4 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .padding({ left: 12, right: 12 })
      .contentStartOffset(4)
      .contentEndOffset(16)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .bindSheet($$this.showEditor, this.editorSheet(), {
        detents: [SheetSize.LARGE],
        preferType: SheetType.CENTER,
        backgroundColor: Color.Transparent,
        blurStyle: BlurStyle.Regular,
        showClose: false,
        enableOutsideInteractive: false,
        enableFloatingDragBar: true,
        mode: SheetMode.OVERLAY
      })
    }
    .title('提醒规则', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : '#0000')
    })
    .backButtonIcon($r('app.media.close'))
    .backgroundColor(BackgroundImage.showImage ? '#0000' : $r('app.color.normal_background'))
  }
}
