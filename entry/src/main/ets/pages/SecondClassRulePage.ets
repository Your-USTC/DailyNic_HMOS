import { SecondClassModule } from '../utils/SecondClassStorage';
import * as SecondClassStorage from '../utils/SecondClassStorage';
import * as SecondClassReminder from '../utils/SecondClassReminder';
import {
  SecondClassClause, SecondClassRule, SecondClassWeekWindow, SECOND_CLASS_REMIND_UPDATED_EVENT
} from '../utils/SecondClassReminder';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import { hostContext } from '../constants/BasicConstants';
import MessageDialog from '../view/MessageDialog';

const WEEKDAY_LABELS: string[] = ['日', '一', '二', '三', '四', '五', '六'];
const WEEKDAY_CHECKBOX_GROUP: string = 'second_class_weekday';
const MODULE_CHECKBOX_GROUP: string = 'second_class_module';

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
  @State withinDaysText: string = '';
  @State customWeekdays: number[] = [];
  @State customStart: string = '18:00';
  @State customEnd: string = '22:00';
  @State selectedModuleKeys: string[] = [];
  msgDialogController?: CustomDialogController;
  private editorBaseline: string = '';
  menuItems: Array<NavigationMenuItem> = [
    {
      value: '添加规则',
      icon: $r('app.media.plus_square'),
      action: () => {
        this.openNew();
      }
    },
    {
      value: '规则说明',
      icon: $r('app.media.info_circle'),
      action: () => {
        this.showRulesNotice = true;
      }
    }
  ];
  @State showRulesNotice: boolean = false;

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

  private moduleLabel(key: string): string {
    for (let i = 0; i < this.modules.length; i++) {
      if (this.modules[i].key === key) {
        return this.modules[i].name;
      }
    }
    return key;
  }

  /** 规则主体逐行展示原子条件；与编辑器中「时间 + 模块 + 关键词」的合取语义一致 */
  private clauseLines(rule: SecondClassRule): string[] {
    const clause = this.clauseOf(rule);
    const lines: string[] = [];
    const keys = clause.moduleKeys;
    if (keys !== undefined && keys.length > 0) {
      const names: string[] = [];
      for (let i = 0; i < keys.length; i++) {
        names.push(this.moduleLabel(keys[i]));
      }
      lines.push(`模块=${names.join('、')}`);
    }
    lines.push(`时间=${SecondClassReminder.describeTime(clause)}`);
    const keywords = clause.keywords;
    if (keywords !== undefined && keywords.length > 0) {
      lines.push(`关键词包含「${keywords.join('」「')}」`);
    }
    return lines;
  }

  /**
   * 列表 key 必须随展示内容变化：ForEach 对相同 key 直接复用旧组件，
   * 编辑规则后 id 不变会导致列表停留在旧内容。
   */
  private ruleKey(rule: SecondClassRule): string {
    return `${rule.id}|${this.clauseLines(rule).join('\n')}`;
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

  /**
   * 回填 select 时框架会在重建阶段补发 onChange，所以按上报值写入而非取反；
   * 值未变化时直接返回，避免在渲染期修改 @State 造成重渲染振荡。
   */
  private setModuleSelected(key: string, isOn: boolean): void {
    if (this.containsKey(this.selectedModuleKeys, key) === isOn) {
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.selectedModuleKeys.length; i++) {
      if (this.selectedModuleKeys[i] !== key) {
        next.push(this.selectedModuleKeys[i]);
      }
    }
    if (isOn) {
      next.push(key);
    }
    this.selectedModuleKeys = next;
  }

  private setWeekdaySelected(day: number, isOn: boolean): void {
    if (this.containsDay(this.customWeekdays, day) === isOn) {
      return;
    }
    const next: number[] = [];
    for (let i = 0; i < this.customWeekdays.length; i++) {
      if (this.customWeekdays[i] !== day) {
        next.push(this.customWeekdays[i]);
      }
    }
    if (isOn) {
      next.push(day);
    }
    next.sort((a: number, b: number): number => a - b);
    this.customWeekdays = next;
  }

  /**
   * 组的勾选状态由组内 Checkbox 派生；只在整组全选/全不选时批量回写。
   * 部分选中交给各 Checkbox 的 onChange 合并，避免重建期补发的整组结果覆盖已恢复的选项。
   */
  private applyWeekdayGroup(result: CheckboxGroupResult): void {
    if (result.status === SelectStatus.Part) {
      return;
    }
    const all = result.status === SelectStatus.All;
    if (all === (this.customWeekdays.length === WEEKDAY_LABELS.length)) {
      return;
    }
    this.customWeekdays = all ? [0, 1, 2, 3, 4, 5, 6] : [];
  }

  private applyModuleGroup(result: CheckboxGroupResult): void {
    if (result.status === SelectStatus.Part) {
      return;
    }
    const all = result.status === SelectStatus.All;
    if (all === (this.selectedModuleKeys.length === this.modules.length)) {
      return;
    }
    if (!all) {
      this.selectedModuleKeys = [];
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.modules.length; i++) {
      next.push(this.modules[i].key);
    }
    this.selectedModuleKeys = next;
  }

  private setEnabled(rule: SecondClassRule, enabled: boolean): void {
    if (rule.enabled === enabled) {
      return;
    }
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

  private confirmDeleteEditing(): void {
    const id = this.editingId;
    let target: SecondClassRule | null = null;
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === id) {
        target = this.rules[i];
        break;
      }
    }
    if (target === null) {
      return;
    }
    const rule = target;
    this.msgDialogController = new CustomDialogController({
      builder: MessageDialog({
        message: `确定删除「${rule.name}」？`,
        onConfirm: () => {
          const next: SecondClassRule[] = [];
          for (let i = 0; i < this.rules.length; i++) {
            if (this.rules[i].id !== id) {
              next.push(this.rules[i]);
            }
          }
          this.persist(next);
          this.showEditor = false;
        }
      }),
      autoCancel: true,
      gridCount: 4
    });
    this.msgDialogController.open();
  }

  /** 复制当前编辑中的规则：按值克隆子句后生成新规则并关闭弹窗，与课表/考试的复制按钮行为一致 */
  private copyEditing(): void {
    let source: SecondClassRule | null = null;
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === this.editingId) {
        source = this.rules[i];
        break;
      }
    }
    if (source === null) {
      return;
    }
    const rule = source;
    const clause = this.clauseOf(rule);
    const copy: SecondClassClause = {};
    if (clause.keywords !== undefined) {
      copy.keywords = clause.keywords.slice();
    }
    if (clause.moduleKeys !== undefined) {
      copy.moduleKeys = clause.moduleKeys.slice();
    }
    if (clause.withinDays !== undefined) {
      copy.withinDays = clause.withinDays;
    }
    if (clause.statuses !== undefined) {
      copy.statuses = clause.statuses.slice();
    }
    if (clause.weekWindows !== undefined) {
      const windows: SecondClassWeekWindow[] = [];
      for (let i = 0; i < clause.weekWindows.length; i++) {
        const window = clause.weekWindows[i];
        windows.push({ weekday: window.weekday, start: window.start, end: window.end });
      }
      copy.weekWindows = windows;
    }
    this.persist(this.rules.concat([SecondClassReminder.createRule(`${rule.name}_副本`, copy)]));
    this.showEditor = false;
  }

  private openNew(): void {
    this.editingId = '';
    this.keywordText = '';
    this.withinDaysText = '';
    this.customWeekdays = [];
    this.customStart = '18:00';
    this.customEnd = '22:00';
    this.selectedModuleKeys = [];
    this.editorBaseline = this.editorSnapshot();
    this.showEditor = true;
  }

  private openEdit(rule: SecondClassRule): void {
    const clause = this.clauseOf(rule);
    this.editingId = rule.id;
    this.keywordText = clause.keywords !== undefined ? clause.keywords.join(' ') : '';
    this.selectedModuleKeys = clause.moduleKeys !== undefined ? clause.moduleKeys.slice() : [];
    const withinDays = clause.withinDays;
    this.withinDaysText = withinDays !== undefined && withinDays > 0 ? `${withinDays}` : '';
    this.customWeekdays = [];
    this.customStart = '18:00';
    this.customEnd = '22:00';
    const windows = clause.weekWindows;
    if (windows !== undefined && windows.length > 0) {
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
    this.editorBaseline = this.editorSnapshot();
    this.showEditor = true;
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
    const withinText = this.withinDaysText.trim();
    if (withinText !== '') {
      if (!/^\d+$/.test(withinText) || Number(withinText) <= 0) {
        this.toast('天数需为正整数');
        return null;
      }
      clause.withinDays = Number(withinText);
    }
    if (this.customWeekdays.length > 0) {
      const windows: SecondClassWeekWindow[] = [];
      for (let i = 0; i < this.customWeekdays.length; i++) {
        windows.push({ weekday: this.customWeekdays[i], start: this.customStart, end: this.customEnd });
      }
      clause.weekWindows = windows;
    }
    return clause;
  }

  private buildRuleName(clause: SecondClassClause): string {
    const parts: string[] = [];
    const keys = clause.moduleKeys;
    if (keys !== undefined && keys.length > 0) {
      const names: string[] = [];
      for (let i = 0; i < keys.length; i++) {
        names.push(this.moduleLabel(keys[i]));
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

  private editorSnapshot(): string {
    return [
      this.keywordText,
      this.withinDaysText,
      this.customWeekdays.join(','),
      this.customStart,
      this.customEnd,
      this.selectedModuleKeys.join(',')
    ].join('|');
  }

  /** 请求关闭编辑弹窗；有未保存的更改时先确认，dismissSheet 来自 bindSheet 的交互关闭拦截 */
  private requestCloseEditor(dismissSheet?: DismissSheetAction): void {
    const close = (): void => {
      if (dismissSheet !== undefined) {
        dismissSheet.dismiss();
      } else {
        this.showEditor = false;
      }
    };
    if (this.editorSnapshot() === this.editorBaseline) {
      close();
      return;
    }
    this.msgDialogController = new CustomDialogController({
      builder: MessageDialog({
        message: '更改尚未保存，确定退出吗？',
        onConfirm: () => close()
      }),
      autoCancel: true,
      gridCount: 4
    });
    this.msgDialogController.open();
  }

  private cardBackground(): ResourceColor {
    return BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent;
  }

  @Builder
  ruleRow(rule: SecondClassRule, index: number) {
    Row({ space: 10 }) {
      Row({ space: 10 }) {
        Column() {
          Text() {
            Span('规则\n')
              .fontSize(12)
              .fontColor($r('app.color.transparent_text'))
            Span((index + 1).toString())
              .fontSize(30)
              .fontWeight(FontWeight.Bolder)
              .fontColor($r('app.color.normal_text'))
          }
          .textAlign(TextAlign.Center)
        }
        .width(56)
        .justifyContent(FlexAlign.Center)

        Column({ space: 2 }) {
          ForEach(this.clauseLines(rule), (line: string, idx: number) => {
            Text() {
              Span(idx > 0 ? '且  ' : '')
                .fontColor(idx > 0 ? this.accentColor() : $r('app.color.normal_text'))
                .fontWeight(idx > 0 ? FontWeight.Medium : FontWeight.Normal)
              Span(line)
            }
            .fontSize(16)
            .lineHeight(23)
            .fontColor($r('app.color.normal_text'))
          }, (line: string, idx: number) => `${idx}#${line}`)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .onClick(() => this.openEdit(rule))

      Toggle({ type: ToggleType.Switch, isOn: rule.enabled })
        .selectedColor(this.accentColor())
        .onChange((value: boolean) => this.setEnabled(rule, value))
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 10, right: 12, top: 10, bottom: 10 })
  }

  @Builder
  editorSheet() {
    Column() {
      Row({ space: 5 }) {
        Text(this.editingId === '' ? '添加提醒规则' : '编辑提醒规则')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
          .margin({ left: 8 })

        if (this.editingId !== '') {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.trash_red'))
              .width(24)
              .height(24)
              .draggable(false)
          }
          .width(42)
          .height(42)
          .onClick(() => this.confirmDeleteEditing())

          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.copy'))
              .width(24)
              .height(24)
              .draggable(false)
          }
          .width(42)
          .height(42)
          .onClick(() => this.copyEditing())
        }

        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.close'))
            .width(24)
            .height(24)
            .draggable(false)
        }
        .width(42)
        .height(42)
        .onClick(() => {
          this.requestCloseEditor();
        })

        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image(this.editingId === '' ? $r('app.media.checkmark') : $r('app.media.save'))
            .width(24)
            .height(24)
            .draggable(false)
        }
        .width(42)
        .height(42)
        .onClick(() => this.saveRule())
      }
      .width('100%')
      .margin({ bottom: 10 })

      Scroll() {
        Column() {
          Row() {
            Text('关键词：')
            TextInput({ text: this.keywordText, placeholder: '标题或地点 空格/逗号分隔' })
              .layoutWeight(1)
              .textOverflow(TextOverflow.Ellipsis)
              .cancelButton({ style: CancelButtonStyle.INPUT })
              .onChange((value: string) => {
                this.keywordText = value;
              })
          }
          .width('100%')
          .margin({ bottom: 8 })

          Row() {
            Text('在')
              .layoutWeight(1)
            TextInput({ text: this.withinDaysText, placeholder: '不限' })
              .type(InputType.Number)
              .width(72)
              .textAlign(TextAlign.Center)
              .onChange((value: string) => {
                this.withinDaysText = value;
              })
            Text('天内开始')
              .margin({ left: 6 })
          }
          .width('100%')
          .margin({ bottom: 5 })

          Column() {
            Row() {
              Text('在每周')
              CheckboxGroup({ group: WEEKDAY_CHECKBOX_GROUP })
                .checkboxShape(CheckBoxShape.ROUNDED_SQUARE)
                .selectedColor(this.accentColor())
                .onChange((result: CheckboxGroupResult) => this.applyWeekdayGroup(result))
              Text() {
                Span('全选')
                  .fontSize(14)
                Span(' 的')
              }
              .layoutWeight(1)
              Text(this.customStart)
                .fontSize(14)
                .fontColor(this.accentColor())
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(16)
                .backgroundColor($r('app.color.list_item_count_background'))
                .border({ width: 1, color: this.accentColor() })
                .onClick(() => this.pickClock(true))
              Text(' ~ ')
              Text(this.customEnd)
                .fontSize(14)
                .fontColor(this.accentColor())
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(16)
                .backgroundColor($r('app.color.list_item_count_background'))
                .border({ width: 1, color: this.accentColor() })
                .onClick(() => this.pickClock(false))
            }
            .width('100%')
            .margin({ bottom: 5 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach([0, 1, 2, 3, 4, 5, 6], (day: number) => {
                Row() {
                  Checkbox({ name: `second_class_weekday_${day}`, group: WEEKDAY_CHECKBOX_GROUP })
                    .shape(CheckBoxShape.ROUNDED_SQUARE)
                    .select(this.containsDay(this.customWeekdays, day))
                    .selectedColor(this.accentColor())
                    .onChange((isOn: boolean) => this.setWeekdaySelected(day, isOn))
                  Text(WEEKDAY_LABELS[day])
                    .fontSize(14)
                }
                .margin({ right: 8, bottom: 4 })
              }, (day: number) => `${day}`)
            }
            .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .margin({ bottom: 8 })

          Column() {
            Row() {
              Text('模块')
                .layoutWeight(1)
              if (this.modules.length > 0) {
                Row() {
                  CheckboxGroup({ group: MODULE_CHECKBOX_GROUP })
                    .checkboxShape(CheckBoxShape.ROUNDED_SQUARE)
                    .selectedColor(this.accentColor())
                    .onChange((result: CheckboxGroupResult) => this.applyModuleGroup(result))
                  Text('全选')
                    .fontSize(14)
                }
              }
            }
            .width('100%')
            .margin({ bottom: 5 })
            if (this.modules.length === 0) {
              Text('暂无可选模块，请先在设置页同步第二课堂快照')
                .fontSize(12)
                .fontColor($r('app.color.transparent_text'))
                .width('100%')
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.modules, (module: SecondClassModule) => {
                  Row() {
                    Checkbox({ name: `second_class_module_${module.key}`, group: MODULE_CHECKBOX_GROUP })
                      .shape(CheckBoxShape.ROUNDED_SQUARE)
                      .select(this.containsKey(this.selectedModuleKeys, module.key))
                      .selectedColor(this.accentColor())
                      .onChange((isOn: boolean) => this.setModuleSelected(module.key, isOn))
                    Text(module.name)
                      .fontSize(14)
                  }
                  .margin({ right: 8, bottom: 4 })
                }, (module: SecondClassModule) => module.key)
              }
              .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .margin({ bottom: 8 })
        }
        .width('90%')
        .margin({ bottom: 16 })
        .alignItems(HorizontalAlign.Start)
      }
      .fadingEdge(true)
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .height('100%')
    .padding({ top: 16, left: 16, right: 16 })
  }

  @Builder
  noticeTitle(title: string) {
    Text(title)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .margin({ top: 12, bottom: 4 })
  }

  @Builder
  noticeBody(text: string) {
    Text(text)
      .fontSize(12)
      .lineHeight(19)
      .opacity(0.85)
  }

  @Builder
  rulesNotice() {
    Column() {
      this.noticeTitle('〓规则用途〓')
      this.noticeBody('1. 命中此处规则的第二课堂项目将会出现在首页提醒。\n2. 整体逻辑按照与或式判断：单个规则内部全部满足，且满足规则列表中的任一条目即可。\n3. 可添加多条规则，命中结果按规则名分组。\n4. 此外，只筛选未报名且未结束的项目。')

      this.noticeTitle('〓关键词〓')
      this.noticeBody('1. 命中标题或地点中的任意一个关键词即可。\n2. 留空表示不限制。')

      this.noticeTitle('〓时间与模块〓')
      this.noticeBody('1. 不选模块表示不限模块。\n2. 天数与星期时段互相独立，留空表示不限制；同时填写时需同时满足。\n3. 只填星期时段时不限活动远近。\n4. 结束时间不晚于开始时间时，自动视为跨天。')
    }
    .padding({ left: 16, right: 16, bottom: 16 })
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    NavDestination() {
      Column() {
        if (this.rules.length === 0) {
          Column() {
            Column() {
              Image($r('app.media.thinking'))
                .width(128)
                .interpolation(ImageInterpolation.Medium)
                .draggable(false)
                .margin({ bottom: 6 })
              Text('还没有提醒规则')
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
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 12 }) {
            ForEach(this.rules, (rule: SecondClassRule, index: number) => {
              ListItem() {
                this.ruleRow(rule, index)
              }
              .backgroundColor(this.cardBackground())
              .backgroundBlurStyle(BackgroundImage.blurLevel)
              .borderRadius(20)
            }, (rule: SecondClassRule) => this.ruleKey(rule))
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
          .padding({ left: 12, right: 12 })
          .contentStartOffset(12)
          .contentEndOffset(12)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.showEditor, this.editorSheet(), {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: SheetType.CENTER,
        showClose: false,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        backgroundColor: Color.Transparent,
        blurStyle: BlurStyle.Regular,
        onWillDismiss: (dismissAction: DismissSheetAction) => {
          this.requestCloseEditor(dismissAction);
        }
      })
    }
    .bindSheet($$this.showRulesNotice, this.rulesNotice(), {
      title: { title: '规则说明' },
      detents: [SheetSize.FIT_CONTENT],
      preferType: SheetType.CENTER,
      backgroundColor: Color.Transparent,
      blurStyle: BlurStyle.Regular,
      showClose: true,
      enableOutsideInteractive: false,
      enableFloatingDragBar: true,
      mode: SheetMode.OVERLAY
    })
    .title('提醒规则', {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .backButtonIcon($r('app.media.close'))
    .menus(this.menuItems)
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
  }
}
