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

enum RuleBlockType {
  KEYWORD,
  MODULE,
  DAYS,
  WINDOW
}

function blockTypeLabel(type: RuleBlockType): string {
  switch (type) {
    case RuleBlockType.KEYWORD:
      return '关键词';
    case RuleBlockType.MODULE:
      return '模块';
    case RuleBlockType.DAYS:
      return '天数';
    default:
      return '每周时段';
  }
}

/** 编辑器里的一个条件块；保存时同类块合并为数组，跨类取且 */
class RuleBlockDraft {
  readonly key: string;
  readonly type: RuleBlockType;
  keywordText: string = '';
  moduleKeys: string[] = [];
  daysText: string = '';
  weekdays: number[] = [];
  start: string = '18:00';
  end: string = '22:00';

  constructor(key: string, type: RuleBlockType) {
    this.key = key;
    this.type = type;
  }

  clone(): RuleBlockDraft {
    const copy = new RuleBlockDraft(this.key, this.type);
    copy.keywordText = this.keywordText;
    copy.moduleKeys = this.moduleKeys.slice();
    copy.daysText = this.daysText;
    copy.weekdays = this.weekdays.slice();
    copy.start = this.start;
    copy.end = this.end;
    return copy;
  }
}

@Builder
export function SecondClassRuleBuilder(name: string, param?: Object) {
  SecondClassRulePage();
}

/**
 * 第二课堂提醒规则编辑（设计 §7.4.4）：
 * 用户通过可增删的条件块组合关键词、模块、天数与每周时段；
 * 同类条件取或、跨类取且，规则之间取或，命中项按规则名分组展示。
 */
@Entry
@Component
struct SecondClassRulePage {
  @State rules: SecondClassRule[] = [];
  @State modules: SecondClassModule[] = [];
  @State showEditor: boolean = false;
  @State editingId: string = '';
  @State blocks: RuleBlockDraft[] = [];
  msgDialogController?: CustomDialogController;
  private editorBaseline: string = '';
  private blockSeq: number = 0;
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

  private blockOf(key: string): RuleBlockDraft | null {
    for (let i = 0; i < this.blocks.length; i++) {
      if (this.blocks[i].key === key) {
        return this.blocks[i];
      }
    }
    return null;
  }

  /** ForEach 按 key 复用节点，块内容必须经 this.blocks 读取，直接读旧对象不会触发刷新 */
  private blockKeywordText(key: string): string {
    const block = this.blockOf(key);
    return block === null ? '' : block.keywordText;
  }

  private blockDaysText(key: string): string {
    const block = this.blockOf(key);
    return block === null ? '' : block.daysText;
  }

  private blockStart(key: string): string {
    const block = this.blockOf(key);
    return block === null ? '18:00' : block.start;
  }

  private blockEnd(key: string): string {
    const block = this.blockOf(key);
    return block === null ? '22:00' : block.end;
  }

  private blockModuleSelected(key: string, moduleKey: string): boolean {
    const block = this.blockOf(key);
    return block !== null && this.containsKey(block.moduleKeys, moduleKey);
  }

  private blockWeekdaySelected(key: string, day: number): boolean {
    const block = this.blockOf(key);
    return block !== null && this.containsDay(block.weekdays, day);
  }

  private replaceBlock(next: RuleBlockDraft): void {
    const out: RuleBlockDraft[] = [];
    for (let i = 0; i < this.blocks.length; i++) {
      out.push(this.blocks[i].key === next.key ? next : this.blocks[i]);
    }
    this.blocks = out;
  }

  private makeBlock(type: RuleBlockType): RuleBlockDraft {
    this.blockSeq += 1;
    return new RuleBlockDraft(`block-${this.blockSeq}`, type);
  }

  private hasDaysBlock(): boolean {
    for (let i = 0; i < this.blocks.length; i++) {
      if (this.blocks[i].type === RuleBlockType.DAYS) {
        return true;
      }
    }
    return false;
  }

  private addBlock(type: RuleBlockType): void {
    if (type === RuleBlockType.DAYS && this.hasDaysBlock()) {
      this.toast('天数条件最多添加一条');
      return;
    }
    this.blocks = this.blocks.concat([this.makeBlock(type)]);
  }

  private removeBlock(key: string): void {
    const out: RuleBlockDraft[] = [];
    for (let i = 0; i < this.blocks.length; i++) {
      if (this.blocks[i].key !== key) {
        out.push(this.blocks[i]);
      }
    }
    this.blocks = out;
  }

  private updateKeyword(key: string, text: string): void {
    const block = this.blockOf(key);
    if (block === null) {
      return;
    }
    const next = block.clone();
    next.keywordText = text;
    this.replaceBlock(next);
  }

  private updateDays(key: string, text: string): void {
    const block = this.blockOf(key);
    if (block === null) {
      return;
    }
    const next = block.clone();
    next.daysText = text;
    this.replaceBlock(next);
  }

  /**
   * 回填 select 时框架会在重建阶段补发 onChange，所以按上报值写入而非取反；
   * 值未变化时直接返回，避免在渲染期修改 @State 造成重渲染振荡。
   */
  private toggleModule(key: string, moduleKey: string, isOn: boolean): void {
    const block = this.blockOf(key);
    if (block === null || this.containsKey(block.moduleKeys, moduleKey) === isOn) {
      return;
    }
    const next = block.clone();
    const keys: string[] = [];
    for (let i = 0; i < next.moduleKeys.length; i++) {
      if (next.moduleKeys[i] !== moduleKey) {
        keys.push(next.moduleKeys[i]);
      }
    }
    if (isOn) {
      keys.push(moduleKey);
    }
    next.moduleKeys = keys;
    this.replaceBlock(next);
  }

  private toggleWeekday(key: string, day: number, isOn: boolean): void {
    const block = this.blockOf(key);
    if (block === null || this.containsDay(block.weekdays, day) === isOn) {
      return;
    }
    const next = block.clone();
    const days: number[] = [];
    for (let i = 0; i < next.weekdays.length; i++) {
      if (next.weekdays[i] !== day) {
        days.push(next.weekdays[i]);
      }
    }
    if (isOn) {
      days.push(day);
    }
    days.sort((a: number, b: number): number => a - b);
    next.weekdays = days;
    this.replaceBlock(next);
  }

  /**
   * 组的勾选状态由组内 Checkbox 派生；只在整组全选/全不选时批量回写。
   * 部分选中交给各 Checkbox 的 onChange 合并，避免重建期补发的整组结果覆盖已恢复的选项。
   */
  private applyWeekdayGroup(key: string, result: CheckboxGroupResult): void {
    const block = this.blockOf(key);
    if (block === null || result.status === SelectStatus.Part) {
      return;
    }
    const all = result.status === SelectStatus.All;
    if (all === (block.weekdays.length === WEEKDAY_LABELS.length)) {
      return;
    }
    const next = block.clone();
    next.weekdays = all ? [0, 1, 2, 3, 4, 5, 6] : [];
    this.replaceBlock(next);
  }

  private applyModuleGroup(key: string, result: CheckboxGroupResult): void {
    const block = this.blockOf(key);
    if (block === null || result.status === SelectStatus.Part) {
      return;
    }
    const all = result.status === SelectStatus.All;
    if (all === (block.moduleKeys.length === this.modules.length)) {
      return;
    }
    const next = block.clone();
    if (!all) {
      next.moduleKeys = [];
    } else {
      const keys: string[] = [];
      for (let i = 0; i < this.modules.length; i++) {
        keys.push(this.modules[i].key);
      }
      next.moduleKeys = keys;
    }
    this.replaceBlock(next);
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
    this.blocks = [];
    this.editorBaseline = this.editorSnapshot();
    this.showEditor = true;
  }

  private openEdit(rule: SecondClassRule): void {
    this.editingId = rule.id;
    this.blocks = this.blocksOf(this.clauseOf(rule));
    this.editorBaseline = this.editorSnapshot();
    this.showEditor = true;
  }

  /** 子句回填为条件块：起止相同的窗口归入同一块，与 describeWeekWindows 的口径一致 */
  private blocksOf(clause: SecondClassClause): RuleBlockDraft[] {
    const blocks: RuleBlockDraft[] = [];
    const keywords = clause.keywords;
    if (keywords !== undefined) {
      for (let i = 0; i < keywords.length; i++) {
        const word = keywords[i].trim();
        if (word === '') {
          continue;
        }
        const block = this.makeBlock(RuleBlockType.KEYWORD);
        block.keywordText = word;
        blocks.push(block);
      }
    }
    const moduleKeys = clause.moduleKeys;
    if (moduleKeys !== undefined && moduleKeys.length > 0) {
      const block = this.makeBlock(RuleBlockType.MODULE);
      block.moduleKeys = moduleKeys.slice();
      blocks.push(block);
    }
    const withinDays = clause.withinDays;
    if (withinDays !== undefined && withinDays > 0) {
      const block = this.makeBlock(RuleBlockType.DAYS);
      block.daysText = `${withinDays}`;
      blocks.push(block);
    }
    const windows = clause.weekWindows;
    if (windows !== undefined) {
      for (let i = 0; i < windows.length; i++) {
        const window = windows[i];
        let block: RuleBlockDraft | null = null;
        for (let j = 0; j < blocks.length; j++) {
          const candidate = blocks[j];
          if (candidate.type === RuleBlockType.WINDOW &&
            candidate.start === window.start && candidate.end === window.end) {
            block = candidate;
            break;
          }
        }
        if (block === null) {
          block = this.makeBlock(RuleBlockType.WINDOW);
          block.start = window.start;
          block.end = window.end;
          blocks.push(block);
        }
        if (!this.containsDay(block.weekdays, window.weekday)) {
          block.weekdays.push(window.weekday);
        }
      }
      for (let i = 0; i < blocks.length; i++) {
        if (blocks[i].type === RuleBlockType.WINDOW) {
          blocks[i].weekdays.sort((a: number, b: number): number => a - b);
        }
      }
    }
    return blocks;
  }

  private pickClock(key: string, isStart: boolean): void {
    const block = this.blockOf(key);
    if (block === null) {
      return;
    }
    const current = isStart ? block.start : block.end;
    const parts = current.split(':');
    const selected = new Date();
    selected.setHours(Number(parts[0]), Number(parts[1]), 0, 0);
    this.getUIContext().showTimePickerDialog({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const latest = this.blockOf(key);
        if (latest === null) {
          return;
        }
        const text = `${value.hour.toString().padStart(2, '0')}:${value.minute.toString().padStart(2, '0')}`;
        const next = latest.clone();
        if (isStart) {
          next.start = text;
        } else {
          next.end = text;
        }
        this.replaceBlock(next);
      }
    });
  }

  /** 条件块合并为一个子句：同类取或（数组），跨类取且；天数条件只保留一条 */
  private buildClause(): SecondClassClause | null {
    const clause: SecondClassClause = {};
    const keywords: string[] = [];
    const moduleKeys: string[] = [];
    const windows: SecondClassWeekWindow[] = [];
    let withinDays: number = 0;
    for (let i = 0; i < this.blocks.length; i++) {
      const block = this.blocks[i];
      if (block.type === RuleBlockType.KEYWORD) {
        const word = block.keywordText.trim();
        if (word !== '') {
          this.pushKeyword(keywords, word);
        }
      } else if (block.type === RuleBlockType.MODULE) {
        for (let j = 0; j < block.moduleKeys.length; j++) {
          if (!this.containsKey(moduleKeys, block.moduleKeys[j])) {
            moduleKeys.push(block.moduleKeys[j]);
          }
        }
      } else if (block.type === RuleBlockType.DAYS) {
        const withinText = block.daysText.trim();
        if (withinText !== '') {
          if (!/^\d+$/.test(withinText) || Number(withinText) <= 0) {
            this.toast('天数需为正整数');
            return null;
          }
          withinDays = Number(withinText);
        }
      } else {
        if (block.weekdays.length === 0) {
          this.toast('请为时段条件选择星期');
          return null;
        }
        for (let j = 0; j < block.weekdays.length; j++) {
          windows.push({ weekday: block.weekdays[j], start: block.start, end: block.end });
        }
      }
    }
    if (keywords.length > 0) {
      clause.keywords = keywords;
    }
    if (moduleKeys.length > 0) {
      clause.moduleKeys = moduleKeys;
    }
    if (withinDays > 0) {
      clause.withinDays = withinDays;
    }
    if (windows.length > 0) {
      clause.weekWindows = windows;
    }
    return clause;
  }

  private pushKeyword(list: string[], word: string): void {
    const lower = word.toLowerCase();
    for (let i = 0; i < list.length; i++) {
      if (list[i].toLowerCase() === lower) {
        return;
      }
    }
    list.push(word);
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
    const parts: string[] = [];
    for (let i = 0; i < this.blocks.length; i++) {
      const block = this.blocks[i];
      parts.push([`${block.type}`, block.keywordText, block.moduleKeys.join(','),
        block.daysText, block.weekdays.join(','), block.start, block.end].join('~'));
    }
    return parts.join('|');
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
        Text(this.editingId === '' ? '添加规则' : '编辑规则')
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
          if (this.blocks.length === 0) {
            Text('未添加条件，将匹配所有未报名且未结束的项目')
              .fontSize(13)
              .fontColor($r('app.color.transparent_text'))
              .width('90%')
              .margin({ bottom: 8 })
              .textAlign(TextAlign.Center)
          }
          ForEach(this.blocks, (block: RuleBlockDraft) => {
            this.blockCard(block)
          }, (block: RuleBlockDraft) => block.key)
          Flex({ wrap: FlexWrap.Wrap }) {
            this.addBlockChip(RuleBlockType.KEYWORD)
            this.addBlockChip(RuleBlockType.MODULE)
            this.addBlockChip(RuleBlockType.DAYS)
            this.addBlockChip(RuleBlockType.WINDOW)
          }
          .width('100%')
          .margin({ bottom: 8 })
        }
        .width('100%')
        .margin({ bottom: 16 })
        .alignItems(HorizontalAlign.Center)
      }
      .borderRadius({ topLeft: 28, topRight: 28 })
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
  addBlockChip(type: RuleBlockType) {
    Text(`+ ${blockTypeLabel(type)}`)
      .fontSize(14)
      .fontColor(this.accentColor())
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(16)
      .border({ width: 1, color: this.accentColor() })
      .margin({ right: 8, bottom: 4 })
      .opacity(type === RuleBlockType.DAYS && this.hasDaysBlock() ? 0.4 : 1)
      .onClick(() => this.addBlock(type))
  }

  @Builder
  blockCard(block: RuleBlockDraft) {
    Column() {
      Row() {
        Text(blockTypeLabel(block.type))
          .layoutWeight(1)
          .fontWeight(FontWeight.Bold)
        Row() {
          Image($r('app.media.close'))
            .width(18)
            .height(18)
            .draggable(false)
        }
        .padding(4)
        .borderRadius(11)
        .onClick(() => this.removeBlock(block.key))
      }
      .width('100%')
      .margin({ bottom: 6 })
      .padding({ left: 8 })

      if (block.type === RuleBlockType.KEYWORD) {
        TextInput({ text: this.blockKeywordText(block.key), placeholder: '标题或地点中的文字' })
          .width('100%')
          .onChange((value: string) => this.updateKeyword(block.key, value))
      } else if (block.type === RuleBlockType.MODULE) {
        if (this.modules.length === 0) {
          Text('暂无可选模块，请先在设置页同步第二课堂快照')
            .fontSize(12)
            .fontColor($r('app.color.transparent_text'))
            .width('100%')
        } else {
          Flex({ wrap: FlexWrap.Wrap }) {
            Row() {
              CheckboxGroup({ group: `${MODULE_CHECKBOX_GROUP}_${block.key}` })
                .checkboxShape(CheckBoxShape.ROUNDED_SQUARE)
                .selectedColor(this.accentColor())
                .onChange((result: CheckboxGroupResult) => this.applyModuleGroup(block.key, result))
              Text('全选')
                .fontSize(14)
            }
            ForEach(this.modules, (module: SecondClassModule) => {
              Row() {
                Checkbox({ name: `${MODULE_CHECKBOX_GROUP}_${block.key}_${module.key}`, group: `${MODULE_CHECKBOX_GROUP}_${block.key}` })
                  .shape(CheckBoxShape.ROUNDED_SQUARE)
                  .select(this.blockModuleSelected(block.key, module.key))
                  .selectedColor(this.accentColor())
                  .onChange((isOn: boolean) => this.toggleModule(block.key, module.key, isOn))
                Text(module.name)
                  .fontSize(14)
              }
              .margin({ right: 8, bottom: 4 })
            }, (module: SecondClassModule) => module.key)
          }
          .width('100%')
        }
      } else if (block.type === RuleBlockType.DAYS) {
        Row() {
          Text('开始时间在 ')
          TextInput({ text: this.blockDaysText(block.key), placeholder: '不限' })
            .type(InputType.Number)
            .width(72)
            .textAlign(TextAlign.Center)
            .onChange((value: string) => this.updateDays(block.key, value))
          Text('天之内')
            .margin({ left: 6 })
        }
        .width('100%')
        .padding({ left: 18 })
      } else {
        this.windowBlock(block)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .margin({ bottom: 8 })
    .borderRadius(28)
    .backgroundColor($r('app.color.grid_background'))
  }

  @Builder
  windowBlock(block: RuleBlockDraft) {
    Column() {
      Row() {
        Text('每周')
        CheckboxGroup({ group: `${WEEKDAY_CHECKBOX_GROUP}_${block.key}` })
          .checkboxShape(CheckBoxShape.ROUNDED_SQUARE)
          .selectedColor(this.accentColor())
          .onChange((result: CheckboxGroupResult) => this.applyWeekdayGroup(block.key, result))
        Text() {
          Span('全选')
            .fontSize(14)
          Span(' 的')
        }
        .layoutWeight(1)
        Text(this.blockStart(block.key))
          .fontSize(14)
          .fontColor(this.accentColor())
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(16)
          .backgroundColor($r('app.color.list_item_count_background'))
          .border({ width: 1, color: this.accentColor() })
          .onClick(() => this.pickClock(block.key, true))
        Text(' ~ ')
        Text(this.blockEnd(block.key))
          .fontSize(14)
          .fontColor(this.accentColor())
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(16)
          .backgroundColor($r('app.color.list_item_count_background'))
          .border({ width: 1, color: this.accentColor() })
          .onClick(() => this.pickClock(block.key, false))
      }
      .width('100%')
      .margin({ bottom: 5 })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach([0, 1, 2, 3, 4, 5, 6], (day: number) => {
          Row() {
            Checkbox({ name: `${WEEKDAY_CHECKBOX_GROUP}_${block.key}_${day}`, group: `${WEEKDAY_CHECKBOX_GROUP}_${block.key}` })
              .shape(CheckBoxShape.ROUNDED_SQUARE)
              .select(this.blockWeekdaySelected(block.key, day))
              .selectedColor(this.accentColor())
              .onChange((isOn: boolean) => this.toggleWeekday(block.key, day, isOn))
            Text(WEEKDAY_LABELS[day])
              .fontSize(14)
          }
          .margin({ right: 8, bottom: 4 })
        }, (day: number) => `${day}`)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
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
      this.noticeBody('1. 符合规则的第二课堂项目会出现在首页提醒中。\n2. 自动拉取网站上的二课到本地，然后根据本地的数据进行筛选，因此具有一定的滞后性。\n3. 由于系统限制，二课筛选只能在 App 处于前台时进行，且仅限 App 内通知，无法主动发送系统通知。')

      this.noticeTitle('〓判定逻辑〓')
      this.noticeBody('1. 不同规则之间是「或」的关系，即命中任意一条规则的二课都会展示。\n2. 同一条规则中，同类条件之间取或，不同类条件之间取且。')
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
              Image($r('app.media.finding'))
                .width(128)
                .interpolation(ImageInterpolation.Medium)
                .draggable(false)
                .margin({ bottom: 6 })
              Text('让我看看…还没有提醒规则？\n现在去右上角添加一条！')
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
