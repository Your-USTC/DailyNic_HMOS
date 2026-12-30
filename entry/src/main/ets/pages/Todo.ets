import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import MessageDialog from '../view/MessageDialog';
import {
  TodoItem, TodoType, SubmitChannel, IndexedTodoItem, getItems,
  addItem, updateItem, removeItem, removeItems, setItems, filterItems, getEffectiveTime, todoTimeDescription,
  importImage, DEFAULT_PRIORITY, MAX_PRIORITY
} from '../utils/TodoStorage';
import ScheduleManager from '../utils/Classes/ScheduleManager';
import * as ScheduleStorage from '../utils/ScheduleStorage';
import { hostContext } from '../constants/BasicConstants';
import { AUTO_SYNC_UPDATED_EVENT } from '../utils/sync/AutoSyncManager';
import { classAttribute } from '../constants/ScheduleSources';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import {
  SegmentButton, SegmentButtonOptions, SegmentButtonItemTuple, SymbolGlyphModifier
} from '@kit.ArkUI';
import ImageViewer, { ImageViewerController } from '../view/ImageViewer';

/** 提交渠道显示名，下标与 SubmitChannel 枚举值对应 */
const CHANNEL_NAMES: string[] = ['BB系统', 'QQ', '邮箱', '线上', '线下'];

/**
 * 编辑弹窗草稿中的一张附图。
 * uri 统一用于 Image 展示与全屏预览；
 * path 为已保存到私有目录的绝对路径，缺省表示本次新选取、保存时才导入。
 */
interface DraftImage {
  uri: string;
  path?: string;
}

/**
 * 编辑弹窗打开时的草稿快照。
 * 关闭弹窗前将其与当前草稿逐字段比较，判断是否存在未保存的更改。
 */
interface DraftSnapshot {
  type: TodoType;
  text: string;
  description: string;
  course: string;
  beginDisabled: boolean;
  endDisabled: boolean;
  beginDate: string;
  endDate: string;
  beginHour: number;
  beginMinute: number;
  endHour: number;
  endMinute: number;
  channels: boolean[];
  priority: number;
  images: DraftImage[];
}

@Builder
export function TodoBuilder(name: string, param?: object) {
  TodoPage();
}

@Entry
@Component
struct TodoPage {

  pathStack: NavPathStack = new NavPathStack();
  msgDialogController?: CustomDialogController;
  @State private showViewer: boolean = false;
  private viewerController: ImageViewerController = new ImageViewerController();
  private viewerUris: string[] = [];
  private viewerIndex: number = 0;

  private previewImages(uris: string[], index: number): void {
    this.viewerUris = uris;
    this.viewerIndex = index;
    this.showViewer = true;
  }

  @Builder
  imageViewer() {
    Stack() {
      ImageViewer({
        controller: this.viewerController,
        uris: this.viewerUris,
        startIndex: this.viewerIndex,
        onClose: () => {
          this.showViewer = false;
        }
      })
    }
    .width('100%').height('100%')
  }

  private autoSyncListener: ((sourceId: string) => void) | null = null;

  aboutToAppear(): void {
    this.autoSyncListener = (_sourceId: string): void => {
      this.refresh();
    };
    hostContext().eventHub.on(AUTO_SYNC_UPDATED_EVENT, this.autoSyncListener);
  }

  aboutToDisappear(): void {
    if (this.searchDebounceTimer !== null) {
      clearTimeout(this.searchDebounceTimer);
    }
    const listener = this.autoSyncListener;
    if (listener !== null) {
      hostContext().eventHub.off(AUTO_SYNC_UPDATED_EVENT, listener);
      this.autoSyncListener = null;
    }
  }

  /** 当前列表（已过滤、已按有效时间升序），index 为原始数组下标 */
  @State todoList: IndexedTodoItem[] = [];
  /** 过滤类型：-1 全部，其余为 TodoType */
  @State filterType: number = -1;
  @State selecting: boolean = false;
  @State selectedIndices: number[] = [];
  private selectionSource: TodoItem[] = [];
  @State showSheet: boolean = false;
  /** 正在编辑的条目原始下标，-1 表示新建 */
  @State editingIndex: number = -1;

  /** 课程过滤：'' 表示全部，其余为课程名 */
  @State filterCourse: string = '';
  /** 列表条目中出现过的课程名（用于过滤栏） */
  @State filterCourseNames: string[] = [];
  /** 搜索关键词，空串表示不搜索（匹配内容与课程名，忽略大小写） */
  @State searchText: string = '';
  /** 状态过滤：-1 全部，0 未完成，1 已完成（作业以 done || submitted 计） */
  @State filterStatus: number = -1;
  @State matchedCount: number = 0;
  @State completedCount: number = 0;
  /** 类型与课程筛选可折叠，状态筛选单独展示 */
  @State showFilter: boolean = false;
  /** 编辑弹窗草稿：课程分类 */
  @State draftCourse: string = '';
  /** 默认学期课表中的课程名列表（去重），供快速填写 */
  @State courseNames: string[] = [];
  /** 搜索防抖定时器 */
  searchDebounceTimer: number | null = null;

  // 编辑弹窗草稿
  @State draftType: TodoType = TodoType.Todo;
  /** 类型分段按钮选中项下标（0 待办事项 / 1 作业），与 draftType 同步 */
  @State draftTypeIndexes: number[] = [0];
  /** 类型分段按钮配置，颜色随主题在 refresh 中刷新 */
  @State draftTypeOptions: SegmentButtonOptions = SegmentButtonOptions.capsule({
    buttons: [{ text: '待办事项' }, { text: '作业' }] as SegmentButtonItemTuple,
    multiply: false,
    fontColor: presetColor[BackgroundImage.themeColor].accentColor,
    selectedFontColor: '#ffffff',
    backgroundColor: '#33888888',
    selectedBackgroundColor: presetColor[BackgroundImage.themeColor].accentColor
  });
  @State draftText: string = '';
  /** 编辑弹窗草稿：补充描述 */
  @State draftDescription: string = '';
  @State draftBeginDisabled: boolean = false;
  @State draftEndDisabled: boolean = true;
  @State draftBeginDate: string = '2026-01-01';
  @State draftEndDate: string = '2026-01-01';
  @State beginHour: number = 8;
  @State beginMinute: number = 0;
  @State endHour: number = 22;
  @State endMinute: number = 0;
  @State draftChannels: boolean[] = [false, false, false, false, false];
  /** 编辑弹窗草稿：重要度 0-10 */
  @State draftPriority: number = DEFAULT_PRIORITY;
  /** 编辑弹窗草稿：附图列表（统一以 uri 展示/预览，path 标记已保存项） */
  @State draftImages: DraftImage[] = [];
  /** 编辑弹窗打开时的草稿快照，用于关闭前判断是否有未保存的更改 */
  draftSnapshot: DraftSnapshot | null = null;

  refresh(): void {
    // 同步或重新筛选可能改变原始下标，旧选择不能沿用。
    if (this.selecting) {
      this.exitSelection();
    }
    // SegmentButton 的颜色保存在 options 中，主题变化时需手动同步
    const accent = presetColor[BackgroundImage.themeColor].accentColor;
    this.draftTypeOptions.fontColor = accent;
    this.draftTypeOptions.selectedBackgroundColor = accent;
    const courseSet: string[] = [];
    getItems().forEach((item: TodoItem): void => {
      if (item.course !== undefined && item.course !== '' && !courseSet.includes(item.course)) {
        courseSet.push(item.course);
      }
    });
    this.filterCourseNames = courseSet;
    if (this.filterCourse !== '' && !courseSet.includes(this.filterCourse)) {
      this.filterCourse = '';
    }
    const keyword = this.searchText.trim().toLowerCase();
    const list = filterItems((item: TodoItem): boolean => {
      if (this.filterType >= 0 && item.type !== this.filterType) {
        return false;
      }
      if (this.filterCourse !== '' && item.course !== this.filterCourse) {
        return false;
      }
      if (keyword !== '') {
        const inText = item.text.toLowerCase().includes(keyword);
        const inCourse = (item.course ?? '').toLowerCase().includes(keyword);
        const inDesc = (item.description ?? '').toLowerCase().includes(keyword);
        if (!inText && !inCourse && !inDesc) {
          return false;
        }
      }
      return true;
    });
    this.matchedCount = list.length;
    this.completedCount = list.filter((entry: IndexedTodoItem): boolean =>
      entry.item.done || entry.item.submitted).length;
    const visible = this.filterStatus < 0 ? list : list.filter((entry: IndexedTodoItem): boolean =>
      (entry.item.done || entry.item.submitted) === (this.filterStatus === 1));
    visible.sort((a: IndexedTodoItem, b: IndexedTodoItem): number =>
      getEffectiveTime(a.item) - getEffectiveTime(b.item));
    this.todoList = visible;
  }

  /** 从默认学期课表中读取课程名列表（去重），供编辑弹窗快速填写 */
  loadCourseNames(): void {
    const names: string[] = [];
    try {
      const semester = ScheduleManager.semesters[ScheduleManager.defaultSemester];
      const courses = ScheduleStorage.getCourses(semester.createTime);
      courses.forEach((c: classAttribute): void => {
        if (c.name !== '' && !names.includes(c.name)) {
          names.push(c.name);
        }
      });
    } catch (e) {
      console.error('Todo: failed to load course names:', JSON.stringify(e));
    }
    this.courseNames = names;
  }

  pad2(value: number): string {
    return value.toString().padStart(2, '0');
  }

  /** 'yyyy-MM-dd' + 时分 → 毫秒时间戳 */
  buildTime(date: string, hour: number, minute: number): number {
    const parts = date.split('-');
    return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]),
      hour, minute, 0).getTime();
  }

  /** 打开新建/编辑弹窗 */
  openEditor(indexed?: IndexedTodoItem): void {
    const today = new Date();
    const todayStr = `${today.getFullYear()}-${this.pad2(today.getMonth() + 1)}-${this.pad2(today.getDate())}`;
    this.draftBeginDate = todayStr;
    this.draftEndDate = todayStr;
    this.beginHour = today.getHours();
    this.beginMinute = 0;
    this.endHour = today.getHours() + 2 > 23 ? 23 : today.getHours() + 2;
    this.endMinute = 0;
    this.draftChannels = [false, false, false, false, false];
    this.draftImages = [];
    if (indexed === undefined) {
      this.editingIndex = -1;
      this.draftType = TodoType.Todo;
      this.draftText = '';
      this.draftDescription = '';
      this.draftCourse = '';
      this.draftBeginDisabled = true;
      this.draftEndDisabled = true;
      this.draftPriority = DEFAULT_PRIORITY;
    } else {
      const item = indexed.item;
      this.editingIndex = indexed.index;
      this.draftType = item.type;
      this.draftText = item.text;
      this.draftDescription = item.description ?? '';
      this.draftCourse = item.course ?? '';
      this.draftPriority = item.priority ?? DEFAULT_PRIORITY;
      this.draftImages = (item.imagePaths ?? []).map((path: string): DraftImage => {
        return { uri: fileUri.getUriFromPath(path), path: path };
      });
      if (item.type === TodoType.Assignment) {
        this.draftEndDisabled = item.ddl === undefined;
        this.draftBeginDisabled = true;
        if (item.ddl !== undefined) {
          const d = new Date(item.ddl);
          this.draftEndDate = `${d.getFullYear()}-${this.pad2(d.getMonth() + 1)}-${this.pad2(d.getDate())}`;
          this.endHour = d.getHours();
          this.endMinute = d.getMinutes();
        }
        (item.channels ?? []).forEach((ch: SubmitChannel) => {
          this.draftChannels[ch] = true;
        });
      } else {
        this.draftBeginDisabled = item.beginTime === undefined;
        this.draftEndDisabled = item.endTime === undefined;
        if (item.beginTime !== undefined) {
          const d = new Date(item.beginTime);
          this.draftBeginDate = `${d.getFullYear()}-${this.pad2(d.getMonth() + 1)}-${this.pad2(d.getDate())}`;
          this.beginHour = d.getHours();
          this.beginMinute = d.getMinutes();
        }
        if (item.endTime !== undefined) {
          const d = new Date(item.endTime);
          this.draftEndDate = `${d.getFullYear()}-${this.pad2(d.getMonth() + 1)}-${this.pad2(d.getDate())}`;
          this.endHour = d.getHours();
          this.endMinute = d.getMinutes();
        }
      }
    }
    this.draftTypeIndexes = [this.draftType];
    this.takeDraftSnapshot();
    this.showSheet = true;
  }

  /** 组装草稿为 TodoItem；时间未启用的字段返回 undefined */
  buildDraftItem(): TodoItem {
    const item: TodoItem = {
      type: this.draftType,
      text: this.draftText.trim(),
      done: false,
      submitted: false,
      channels: []
    };
    if (this.draftCourse.trim() !== '') {
      item.course = this.draftCourse.trim();
    }
    if (this.draftDescription.trim() !== '') {
      item.description = this.draftDescription.trim();
    }
    if (this.draftType === TodoType.Assignment) {
      if (!this.draftEndDisabled) {
        item.ddl = this.buildTime(this.draftEndDate, this.endHour, this.endMinute);
      }
      item.channels = CHANNEL_NAMES
        .map((_: string, i: number): SubmitChannel => i as SubmitChannel)
        .filter((ch: SubmitChannel): boolean => this.draftChannels[ch]);
      item.submitted = false;
    } else {
      if (!this.draftBeginDisabled) {
        item.beginTime = this.buildTime(this.draftBeginDate, this.beginHour, this.beginMinute);
      }
      if (!this.draftEndDisabled) {
        item.endTime = this.buildTime(this.draftEndDate, this.endHour, this.endMinute);
      }
    }
    item.priority = this.draftPriority;
    // 附图：已保存的路径 + 本次新选取（保存时导入私有目录）
    const paths: string[] = [];
    this.draftImages.forEach((img: DraftImage): void => {
      if (img.path !== undefined) {
        paths.push(img.path);
      } else {
        const imported = importImage(new fileUri.FileUri(img.uri).path);
        if (imported !== '') {
          paths.push(imported);
        }
      }
    });
    if (paths.length > 0) {
      item.imagePaths = paths;
    }
    return item;
  }

  /** 校验开始时间不晚于截止时间，违反时将二者互换（日期、时、分） */
  normalizeDraftTimes(): void {
    if (this.draftType !== TodoType.Todo ||
      this.draftBeginDisabled || this.draftEndDisabled) {
      return;
    }
    const begin = this.buildTime(this.draftBeginDate, this.beginHour, this.beginMinute);
    const end = this.buildTime(this.draftEndDate, this.endHour, this.endMinute);
    if (begin > end) {
      const tmpDate = this.draftBeginDate;
      const tmpHour = this.beginHour;
      const tmpMinute = this.beginMinute;
      this.draftBeginDate = this.draftEndDate;
      this.beginHour = this.endHour;
      this.beginMinute = this.endMinute;
      this.draftEndDate = tmpDate;
      this.endHour = tmpHour;
      this.endMinute = tmpMinute;
    }
  }

  saveDraft(): void {
    this.normalizeDraftTimes();
    const newItem = this.buildDraftItem();
    if (this.editingIndex >= 0) {
      updateItem(this.editingIndex, newItem);
    } else {
      addItem(newItem);
    }
    this.showSheet = false;
    this.refresh();
  }

  /** 记录当前草稿快照，在 openEditor 填充完草稿后调用 */
  takeDraftSnapshot(): void {
    const images: DraftImage[] = this.draftImages.map((img: DraftImage): DraftImage => {
      return { uri: img.uri, path: img.path };
    });
    const snap: DraftSnapshot = {
      type: this.draftType,
      text: this.draftText,
      description: this.draftDescription,
      course: this.draftCourse,
      beginDisabled: this.draftBeginDisabled,
      endDisabled: this.draftEndDisabled,
      beginDate: this.draftBeginDate,
      endDate: this.draftEndDate,
      beginHour: this.beginHour,
      beginMinute: this.beginMinute,
      endHour: this.endHour,
      endMinute: this.endMinute,
      channels: this.draftChannels.slice(),
      priority: this.draftPriority,
      images: images
    };
    this.draftSnapshot = snap;
  }

  /** 当前草稿相对打开时的快照是否有更改 */
  hasDraftChanges(): boolean {
    const snap = this.draftSnapshot;
    if (snap === null) {
      return false;
    }
    if (snap.type !== this.draftType || snap.text !== this.draftText ||
      snap.description !== this.draftDescription || snap.course !== this.draftCourse ||
      snap.beginDisabled !== this.draftBeginDisabled ||
      snap.endDisabled !== this.draftEndDisabled ||
      snap.beginDate !== this.draftBeginDate || snap.endDate !== this.draftEndDate ||
      snap.beginHour !== this.beginHour || snap.beginMinute !== this.beginMinute ||
      snap.endHour !== this.endHour || snap.endMinute !== this.endMinute ||
      snap.priority !== this.draftPriority ||
      snap.channels.length !== this.draftChannels.length ||
      snap.images.length !== this.draftImages.length) {
      return true;
    }
    for (let i = 0; i < snap.channels.length; i++) {
      if (snap.channels[i] !== this.draftChannels[i]) {
        return true;
      }
    }
    for (let i = 0; i < snap.images.length; i++) {
      if (snap.images[i].uri !== this.draftImages[i].uri ||
        snap.images[i].path !== this.draftImages[i].path) {
        return true;
      }
    }
    return false;
  }

  /** 请求关闭编辑弹窗；有未保存的更改时先确认，dismissSheet 来自 bindSheet 的交互关闭拦截 */
  requestCloseEditor(dismissSheet?: DismissSheetAction): void {
    const close = (): void => {
      if (dismissSheet !== undefined) {
        dismissSheet.dismiss();
      } else {
        this.showSheet = false;
      }
    };
    if (!this.hasDraftChanges()) {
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

  confirmDelete(): void {
    this.msgDialogController = new CustomDialogController({
      builder: MessageDialog({
        message: '确定删除这条内容吗？',
        onConfirm: () => {
          if (this.editingIndex >= 0) {
            removeItem(this.editingIndex);
            this.editingIndex = -1;
          }
          this.showSheet = false;
          this.refresh();
        }
      }),
      autoCancel: true,
      gridCount: 4
    });
    this.msgDialogController.open();
  }

  /** 显式复制一条 TodoItem（ArkTS 禁用 Object.assign 与无类型对象字面量） */
  copyItem(item: TodoItem): TodoItem {
    return {
      type: item.type,
      text: item.text,
      description: item.description,
      course: item.course,
      beginTime: item.beginTime,
      endTime: item.endTime,
      ddl: item.ddl,
      done: item.done,
      submitted: item.submitted,
      channels: item.channels,
      priority: item.priority,
      imagePaths: item.imagePaths?.slice()
    } as TodoItem;
  }

  toggleStatus(indexed: IndexedTodoItem, submission: boolean): void {
    const item = this.copyItem(indexed.item);
    if (submission) {
      item.submitted = !item.submitted;
    } else {
      item.done = !item.done;
    }
    updateItem(indexed.index, item);
    this.refresh();
  }

  enterSelection(): void {
    if (this.searchDebounceTimer !== null) {
      clearTimeout(this.searchDebounceTimer);
      this.searchDebounceTimer = null;
    }
    this.refresh();
    if (this.todoList.length > 0) {
      this.selectionSource = getItems().slice();
      this.selecting = true;
    }
  }

  exitSelection(): void {
    this.selecting = false;
    this.selectedIndices = [];
    this.selectionSource = [];
  }

  toggleSelection(index: number): void {
    if (!this.selecting) {
      return;
    }
    this.selectedIndices = this.selectedIndices.includes(index) ?
      this.selectedIndices.filter((value: number): boolean => value !== index) : this.selectedIndices.concat(index);
  }

  selectionValid(): boolean {
    const current = getItems();
    return this.selecting && this.selectedIndices.length > 0 &&
      this.selectedIndices.every((index: number): boolean => current[index] === this.selectionSource[index]);
  }

  markSelected(submission: boolean, value: boolean): void {
    if (this.selectionValid()) {
      const data = getItems().slice();
      this.selectedIndices.forEach((index: number): void => {
        const item = this.copyItem(data[index]);
        if (submission) {
          if (item.type !== TodoType.Assignment) {
            return;
          }
          item.submitted = value;
        } else {
          item.done = value;
        }
        data[index] = item;
      });
      setItems(data);
    }
    this.refresh();
  }

  confirmBatchDelete(): void {
    const source = this.selectionSource;
    const indices = this.selectedIndices.slice();
    this.msgDialogController = new CustomDialogController({
      builder: MessageDialog({
        message: `确定删除选中的 ${indices.length} 条事项及其附图吗？此操作无法撤销。`,
        confirmColor: $r('app.color.red'),
        onConfirm: () => {
          if (source === this.selectionSource && this.selectionValid()) {
            removeItems(indices);
          }
          this.refresh();
        }
      }),
      autoCancel: true,
      gridCount: 4
    });
    this.msgDialogController.open();
  }

  /** 选取相册图片作为附图（可多选）；不立即复制，保存草稿时才导入私有目录 */
  async pickImage(): Promise<void> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 9;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const result = await picker.select(options);
      if (result.photoUris.length > 0) {
        const picked = result.photoUris.map((uri: string): DraftImage => {
          return { uri: uri };
        });
        this.draftImages = this.draftImages.concat(picked);
      }
    } catch (e) {
      console.error('Todo: pickImage failed:', JSON.stringify(e));
    }
  }

  /** 拍摄一张照片作为附图（后置相机）；照片存入图库并返回 uri，保存草稿时才导入私有目录 */
  async takePhoto(): Promise<void> {
    try {
      const profile: cameraPicker.PickerProfile = {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
      };
      const result = await cameraPicker.pick(
        this.getUIContext().getHostContext() as common.UIAbilityContext,
        [cameraPicker.PickerMediaType.PHOTO], profile);
      if (result.resultCode === 0 && result.resultUri !== '') {
        const shot: DraftImage = { uri: result.resultUri };
        this.draftImages = this.draftImages.concat([shot]);
      }
    } catch (e) {
      console.error('Todo: takePhoto failed:', JSON.stringify(e));
    }
  }

  /** 移除草稿中的一张附图；已保存文件在 updateItem 时清理 */
  removeImage(index: number): void {
    this.draftImages = this.draftImages.filter((_: DraftImage, i: number): boolean => i !== index);
  }

  /** 重要度对应的徽章底色，数值越高越醒目 */
  priorityColor(priority: number): Resource {
    if (priority >= 7) {
      return $r('app.color.minute');
    }
    if (priority >= 4) {
      return $r('app.color.hour');
    }
    return $r('app.color.green');
  }

  /** 课程筛选下拉的选项（首项为“全部课程”） */
  filterSelectOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: '全部课程' } as SelectOption];
    this.filterCourseNames.forEach((name: string): void => {
      options.push({ value: name } as SelectOption);
    });
    return options;
  }

  /** 课表课程下拉的选项（首项为“不指定课程”） */
  courseSelectOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: '不指定课程' } as SelectOption];
    this.courseNames.forEach((name: string): void => {
      options.push({ value: name } as SelectOption);
    });
    return options;
  }

  /** 类型筛选下拉的选项 */
  typeSelectOptions(): SelectOption[] {
    return [{ value: '全部类型' }, { value: '待办' },
      { value: '作业' }] as SelectOption[];
  }

  @Builder
  statusTab(label: string, status: number, count: number) {
    Button(`${label} ${count}`, { type: ButtonType.Capsule })
      .layoutWeight(1)
      .height(36)
      .padding({ left: 4, right: 4 })
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.filterStatus === status ? Color.White : $r('app.color.transparent_text'))
      .backgroundColor(this.filterStatus === status ?
        presetColor[BackgroundImage.themeColor].accentColor : Color.Transparent)
      .onClick(() => {
        this.filterStatus = status;
        this.refresh();
      })
  }

  isOverdue(item: TodoItem): boolean {
    const deadline = item.type === TodoType.Assignment ? item.ddl : item.endTime;
    return !item.done && !item.submitted && deadline !== undefined && deadline <= Date.now();
  }

  /** 是否启用了任意过滤/搜索条件（用于空态文案区分） */
  hasFilterCondition(): boolean {
    return this.searchText.trim() !== '' || this.filterType >= 0 ||
      this.filterCourse !== '' || this.filterStatus >= 0;
  }

  @Builder
  statusButton(indexed: IndexedTodoItem, submission: boolean, active: boolean) {
    Button(submission ? (active ? '已提交' : '未提交') : (active ? '已完成' : '未完成'))
      .fontSize(13)
      .height(34)
      .padding({ left: 12, right: 12 })
      .fontColor(active ? Color.White : presetColor[BackgroundImage.themeColor].accentColor)
      .backgroundColor(active ? presetColor[BackgroundImage.themeColor].accentColor :
        $r('app.color.list_item_count_background'))
      .hitTestBehavior(this.selecting ? HitTestMode.None : HitTestMode.Default)
      .onClick(() => this.toggleStatus(indexed, submission))
  }

  @Builder
  todoCard(indexed: IndexedTodoItem) {
    Row({ space: 10 }) {
      if (this.selecting) {
        Checkbox()
          .shape(CheckBoxShape.ROUNDED_SQUARE)
          .width(22)
          .height(22)
          .margin({ top: 2, left: 2, right: 2 })
          .accessibilityText('选择' + indexed.item.text)
          .select(this.selectedIndices.includes(indexed.index))
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .hitTestBehavior(HitTestMode.None)
      }

      Column({ space: 5 }) {
        // 标题行：正文为主，课程名作为前置小标签
        Text() {
          if (indexed.item.course) {
            Span(indexed.item.course)
              .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
              // .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              // .borderRadius(4)
              // .backgroundColor($r('app.color.list_item_count_background'))
            Span('  ')
          }
          Span(indexed.item.text)
            .fontWeight(indexed.item.done ? FontWeight.Normal : FontWeight.Medium)
            .decoration({
              type: indexed.item.done ? TextDecorationType.LineThrough : TextDecorationType.None,
              color: $r('app.color.transparent_text')
            })
        }
        .fontSize(15)

        if (indexed.item.description !== undefined && indexed.item.description !== '') {
          Text(indexed.item.description)
            .fontSize(12)
            .fontColor($r('app.color.normal_text'))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        Row({ space: 8 }) {
          if (todoTimeDescription(indexed.item, '截止时间') !== '') {
            Text(todoTimeDescription(indexed.item, '截止时间'))
              .fontSize(12)
              .fontColor(this.isOverdue(indexed.item) ?
                $r('app.color.red') : $r('app.color.normal_text'))
          }

          // 作业渠道：紧凑文字，弱化描边
          if (indexed.item.type === TodoType.Assignment && indexed.item.channels.length > 0) {
            Text(indexed.item.channels
              .map((ch: SubmitChannel): string => CHANNEL_NAMES[ch])
              .join(' / '))
              .fontSize(11)
              .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
              .opacity(0.85)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')

        if (indexed.item.imagePaths !== undefined && indexed.item.imagePaths.length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(indexed.item.imagePaths, (path: string, index: number) => {
              Image(fileUri.getUriFromPath(path))
                .width(72)
                .height(72)
                .objectFit(ImageFit.Cover)
                .borderRadius(8)
                .draggable(false)
                .autoResize(true)
                .margin({ right: 6, top: 2 })
                // 缩略图优先响应单击，避免触发卡片编辑。
                .priorityGesture(
                  TapGesture().onAction(() => {
                    if (this.selecting) {
                      this.toggleSelection(indexed.index);
                      return;
                    }
                    const uris = (indexed.item.imagePaths ?? []).map((p: string): string => fileUri.getUriFromPath(p));
                    this.previewImages(uris, index);
                  })
                )
            }, (path: string) => path)
          }
          .width('100%')
        }

        Row({ space: 8 }) {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            if (indexed.item.type === TodoType.Assignment) {
              Text('作业')
                .margin({ right: 4 })
                .fontSize(10)
                .fontColor($r('app.color.transparent_text'))
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(4)
                .backgroundColor($r('app.color.list_item_count_background'))
            }
            if (indexed.item.priority !== undefined && indexed.item.priority > 0) {
              Text(`重要度 ${indexed.item.priority}`)
                .fontSize(10)
                .fontColor(Color.White)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(4)
                .backgroundColor(this.priorityColor(indexed.item.priority))
            }
          }
          .layoutWeight(1)
          this.statusButton(indexed, false, indexed.item.done)
          if (indexed.item.type === TodoType.Assignment) {
            this.statusButton(indexed, true, indexed.item.submitted)
          }
        }
        .width('100%')
        .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .alignItems(VerticalAlign.Top)
    .width('100%')
    .padding({ left: 16, right: 14, top: 14, bottom: 14 })
    .borderRadius(16)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : undefined)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .onClick(() => {
      if (this.selecting) {
        this.toggleSelection(indexed.index);
      } else {
        this.openEditor(indexed);
      }
    })
  }

  @Builder
  editorSheet() {
    Column() {
      Row({ space: 5 }) {
        Text(this.editingIndex >= 0 ? '编辑日程' : '新建日程')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
          .margin({ left: 8 })

        if (this.editingIndex >= 0) {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            Image($r('app.media.trash_red'))
              .width(24)
              .height(24)
              .draggable(false)
          }
          .width(42)
          .height(42)
          .onClick(() => this.confirmDelete())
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
          Image(this.editingIndex >= 0 ? $r('app.media.save') : $r('app.media.checkmark'))
            .width(24)
            .height(24)
            .draggable(false)
        }
        .width(42)
        .height(42)
        .onClick(() => this.saveDraft())
      }
      .width('100%')
      .margin({ bottom: 10 })

      Scroll() {
        Column() {
          // 类型切换
          Row() {
            Text('类型：')
            Row() {
              SegmentButton({
                options: this.draftTypeOptions,
                selectedIndexes: $draftTypeIndexes,
                onItemClicked: (index: number) => {
                  this.draftType = index as TodoType;
                }
              })
            }
            .layoutWeight(1)
          }
          .margin({ bottom: 5 })

          // 内容
          Row() {
            Text('内容：')
            TextArea({ text: this.draftText })
              .maxLines(6)
              .layoutWeight(1)
              .onChange((input: string) => {
                this.draftText = input;
              })
          }
          .margin({ bottom: 5 })

          // 补充描述
          Row() {
            Text('描述：')
            TextArea({ text: this.draftDescription })
              .layoutWeight(1)
              .onChange((input: string) => {
                this.draftDescription = input;
              })
          }
          .margin({ bottom: 5 })

          // 课程分类
          Row() {
            Text('课程：')
            TextInput({ text: this.draftCourse })
              .margin({ right: 5 })
              .layoutWeight(1)
              .onChange((input: string) => {
                this.draftCourse = input;
              })
            Select(this.courseSelectOptions())
              .selected(this.draftCourse === '' ? 0 : this.courseNames.indexOf(this.draftCourse) + 1)
              .value('选择课程')
              .onSelect((index: number) => {
                this.draftCourse = index === 0 ? '' : this.courseNames[index - 1];
              })
          }
          .margin({ bottom: 5 })

          // 重要度
          Row() {
            Text('重要度')
            Slider({ min: 0, max: MAX_PRIORITY, value: this.draftPriority, step: 1, style: SliderStyle.InSet })
              .showSteps(true)
              .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
              .layoutWeight(1)
              .onChange((value: number) => {
                this.draftPriority = Math.round(value);
              })
            Text(`${this.draftPriority}`)
              .width(24)
              .textAlign(TextAlign.Center)
          }
          .margin({ bottom: 5 })

          // 附图
          Column({ space: 5 }) {
            Row({ space: 6 }) {
              Text('附图')
                .layoutWeight(1)

              Button('拍照')
                .fontSize(13)
                .height(32)
                .onClick(() => this.takePhoto())
                .backgroundColor(presetColor[BackgroundImage.themeColor].accentColor)
              Button('图库')
                .fontSize(13)
                .height(32)
                .onClick(() => this.pickImage())
                .backgroundColor(presetColor[BackgroundImage.themeColor].accentColor)
            }
            .width('100%')

            if (this.draftImages.length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.draftImages, (img: DraftImage, index: number) => {
                  Stack({ alignContent: Alignment.TopEnd }) {
                    Image(img.uri)
                      .width(80)
                      .height(80)
                      .objectFit(ImageFit.Cover)
                      .borderRadius(12)
                      .draggable(false)
                      .autoResize(true)
                      .onClick(() => this.previewImages(this.draftImages.map((d: DraftImage): string => d.uri), index))
                    Text('󰁖')
                      .fontSize(14)
                      .fontColor(Color.White)
                      .width(24)
                      .height(24)
                      .textAlign(TextAlign.Center)
                      .borderRadius(12)
                      .backgroundColor($r('sys.color.mask_secondary'))
                      .onClick(() => this.removeImage(index))
                  }
                  .margin({ right: 8, bottom: 8 })
                }, (img: DraftImage) => img.uri)
              }
              .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .margin({ bottom: 5 })

          if (this.draftType === TodoType.Todo) {
            // 待办：开始时间
            Row() {
              Toggle({ type: ToggleType.Checkbox, isOn: !this.draftBeginDisabled })
                .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
                .onChange((isOn: boolean) => {
                  this.draftBeginDisabled = !isOn;
                })
              Text($r('app.string.start_time')).layoutWeight(1)

              Text(`\udb80\udfda ${this.draftBeginDate}`)
                .fontSize(14)
                .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(16)
                .backgroundColor($r('app.color.list_item_count_background'))
                .border({ width: 1, color: presetColor[BackgroundImage.themeColor].accentColor })
                .visibility(this.draftBeginDisabled ? Visibility.None : Visibility.Visible)
                .onClick(() => this.pickDate(false))
              Text(this.draftBeginDisabled ? $r('app.string.not_specify') : `\udb81\udc8e ${this.pad2(this.beginHour)}:${this.pad2(this.beginMinute)}`)
                .fontSize(14)
                .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .margin({ left: 6 })
                .borderRadius(16)
                .backgroundColor($r('app.color.list_item_count_background'))
                .border({ width: 1, color: presetColor[BackgroundImage.themeColor].accentColor })
                .onClick(() => this.pickTime(false))
                .enabled(!this.draftBeginDisabled)
            }
            .width('100%')
            .margin({ bottom: 8 })

          }

          // 截止时间 / DDL：待办与作业共用同一行，仅标题不同
          Row() {
            Toggle({ type: ToggleType.Checkbox, isOn: !this.draftEndDisabled })
              .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
              .onChange((isOn: boolean) => {
                this.draftEndDisabled = !isOn;
              })
            Text($r('app.string.end_time'))
              .layoutWeight(1)

            Text(`\udb80\udfda ${this.draftEndDate}`)
              .fontSize(14)
              .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(16)
              .backgroundColor($r('app.color.list_item_count_background'))
              .border({ width: 1, color: presetColor[BackgroundImage.themeColor].accentColor })
              .visibility(this.draftEndDisabled ? Visibility.None : Visibility.Visible)
              .onClick(() => this.pickDate(true))
            Text(this.draftEndDisabled ? $r('app.string.not_specify') : `\udb81\udc8e ${this.pad2(this.endHour)}:${this.pad2(this.endMinute)}`)
              .fontSize(14)
              .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .margin({ left: 6 })
              .borderRadius(16)
              .backgroundColor($r('app.color.list_item_count_background'))
              .border({ width: 1, color: presetColor[BackgroundImage.themeColor].accentColor })
              .onClick(() => this.pickTime(true))
              .enabled(!this.draftEndDisabled)
          }
          .width('100%')
          .margin({ bottom: 8 })

          if (this.draftType === TodoType.Assignment) {
            // 作业：提交渠道多选
            Column() {
              Text($r('app.string.submit_channel'))
                .margin({ bottom: 5 })
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(CHANNEL_NAMES, (name: string, index: number) => {
                  Row() {
                    Checkbox({ name: `todo_channel_${index}` })
                      .shape(CheckBoxShape.ROUNDED_SQUARE)
                      .select(this.draftChannels[index])
                      .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
                      .onChange((isOn: boolean) => {
                        this.draftChannels[index] = isOn;
                      })
                    Text(name)
                      .fontSize(14)
                  }
                  .margin({ right: 16, bottom: 4 })
                })
              }
              .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('90%')
        .margin({ bottom: 16 })
      }
      .fadingEdge(true)
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false });
    }
    .width('100%')
    .height('100%')
    .padding({ top: 16, left: 16, right: 16 })
  }

  /** target 为 true 时修改截止日期，false 时修改开始日期 */
  pickDate(target: boolean): void {
    const current = target ? this.draftEndDate : this.draftBeginDate;
    const parts = current.split('-');
    DatePickerDialog.show({
      selected: new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2])),
      onDateAccept: (value: Date) => {
        const picked =
          `${value.getFullYear()}-${this.pad2(value.getMonth() + 1)}-${this.pad2(value.getDate())}`;
        if (target) {
          this.draftEndDate = picked;
        } else {
          this.draftBeginDate = picked;
        }
      }
    });
  }

  /** target 为 true 时修改截止时间，false 时修改开始时间 */
  pickTime(target: boolean): void {
    const hour = target ? this.endHour : this.beginHour;
    const minute = target ? this.endMinute : this.beginMinute;
    const selected = new Date();
    selected.setHours(hour, minute, 0, 0);
    TimePickerDialog.show({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const h = value.hour;
        const m = value.minute;
        if (target) {
          this.endHour = h;
          this.endMinute = m;
        } else {
          this.beginHour = h;
          this.beginMinute = m;
        }
      }
    });
  }

  menuItems: Array<NavigationMenuItem> = [
    {
      value: '新建',
      icon: $r('app.media.plus_square'),
      action: () => {
        this.openEditor();
      }
    },
    {
      value: '导入作业',
      icon: $r('app.media.cloud_download'),
      action: () => this.pathStack.pushPath({ name: 'GetHomework' })
    },
    {
      value: '导入借阅',
      symbolIcon: new SymbolGlyphModifier($r('sys.symbol.book')),
      action: () => this.pathStack.pushPath({ name: 'GetLibrary' })
    }
  ];

  @Builder
  searchBar() {
    Column({ space: 8 }) {
      // 搜索框 + 筛选栏开关
      Row({ space: 8 }) {
        Search({ value: this.searchText, placeholder: '搜索内容、描述或课程' })
          .margin(0)
          .layoutWeight(1)
          .onChange((input: string) => {
            this.searchText = input;
            if (this.searchDebounceTimer !== null) {
              clearTimeout(this.searchDebounceTimer);
            }
            this.searchDebounceTimer = setTimeout(() => {
              this.refresh();
            }, 500);
          })
        Toggle({ type: ToggleType.Button, isOn: this.showFilter }) {
          Image($r('app.media.filter'))
            .width(22)
            .height(22)
        }
        .width(40)
        .height(40)
        // .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
        .onChange((isOn: boolean) => this.getUIContext().animateTo({ duration: 200 }, () => { this.showFilter = isOn; }))
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.checkmark_square_on_square'))
            .width(22)
            .height(22)
        }
        .width(40)
        .height(40)
        .accessibilityText('多选')
        .enabled(this.todoList.length > 0)
        .onClick(() => this.enterSelection())
      }
      .width('100%')

      if (this.showFilter) {
        Row({ space: 8 }) {
          Select(this.typeSelectOptions())
            .selected(this.filterType + 1)
            .value(this.filterType === -1 ? '全部类型' :
              (this.filterType === TodoType.Todo ? '待办' : '作业'))
            .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
            .selectedOptionFontColor(presetColor[BackgroundImage.themeColor].accentColor)
            .layoutWeight(1)
            .onSelect((index: number) => {
              this.filterType = index - 1;
              this.refresh();
            })
          if (this.filterCourseNames.length > 0) {
            Select(this.filterSelectOptions())
              .selected(this.filterCourse === '' ? 0 : this.filterCourseNames.indexOf(this.filterCourse) + 1)
              .value(this.filterCourse === '' ? '全部课程' : this.filterCourse)
              .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
              .selectedOptionFontColor(presetColor[BackgroundImage.themeColor].accentColor)
              .layoutWeight(1)
              .onSelect((index: number) => {
                this.filterCourse = index === 0 ? '' : this.filterCourseNames[index - 1];
                this.refresh();
              })
          }
        }
        .width('100%')
      }

      Row({ space: 4 }) {
        this.statusTab('全部', -1, this.matchedCount)
        this.statusTab('未完成', 0, this.matchedCount - this.completedCount)
        this.statusTab('已完成', 1, this.completedCount)
      }
      .width('100%')
    }
    .padding(8)
    .borderRadius(28)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : undefined)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .width('100%')
  }

  @Builder
  markMenu() {
    Menu() {
      MenuItem({ content: '标为已完成' })
        .onClick(() => this.markSelected(false, true))
      MenuItem({ content: '标为未完成' })
        .onClick(() => this.markSelected(false, false))
      if (this.selectedIndices.some((index: number): boolean =>
        this.selectionSource[index]?.type === TodoType.Assignment)) {
        MenuItem({ content: '作业标为已提交' })
          .onClick(() => this.markSelected(true, true))
        MenuItem({ content: '作业标为未提交' })
          .onClick(() => this.markSelected(true, false))
      }
    }
  }

  @Builder
  selectionBar() {
    Column({ space: 8 }) {
      Row() {
        Button(this.selectedIndices.length === this.todoList.length ? '取消全选' : '全选',
          { buttonStyle: ButtonStyleMode.TEXTUAL })
          .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
          .fontSize(15)
          .onClick(() => {
            this.selectedIndices = this.selectedIndices.length === this.todoList.length ? [] :
              this.todoList.map((entry: IndexedTodoItem): number => entry.index);
          })
        Text(`已选 ${this.selectedIndices.length} 项`)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .fontWeight(FontWeight.Medium)
        Button('取消', { buttonStyle: ButtonStyleMode.TEXTUAL })
          .fontColor($r('app.color.normal_text'))
          .fontSize(15)
          .onClick(() => this.exitSelection())
      }
      .width('100%')
      Row({ space: 8 }) {
        Button('标记')
          .layoutWeight(1)
          .height(36)
          .backgroundColor(presetColor[BackgroundImage.themeColor].accentColor)
          .enabled(this.selectedIndices.length > 0)
          .bindMenu(this.markMenu())
        Button('删除', { buttonStyle: ButtonStyleMode.NORMAL })
          .layoutWeight(1)
          .height(36)
          .fontColor($r('app.color.red'))
          .enabled(this.selectedIndices.length > 0)
          .onClick(() => this.confirmBatchDelete())
      }
      .width('100%')
    }
    .padding(8)
    .borderRadius(28)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : undefined)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .width('100%')
  }

  build() {
    NavDestination() {
      Column() {
        if (this.selecting) {
          this.selectionBar()
        } else {
          this.searchBar()
        }

        if (this.todoList.length === 0) {
          Column() {
            Column() {
              Image($r('app.media.heavy_task'))
                .width(128)
                .interpolation(ImageInterpolation.Medium)
                .draggable(false)
                .margin({ bottom: 6 })
              Text(this.hasFilterCondition() ? $r('app.string.no_search_result') : $r('app.string.no_todo_info2'))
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
            .borderRadius(12);
          }
          .height('70%')
          .justifyContent(FlexAlign.Center);
        } else {
          List({ space: 8 }) {
            ForEach(this.todoList, (indexed: IndexedTodoItem) => {
              ListItem() {
                this.todoCard(indexed)
              }
            })
          }
          .width('100%')
          .margin({ top: 8 })
          .borderRadius({ topLeft: 16, topRight: 16 })
          .layoutWeight(1)
          .alignListItem(ListItemAlign.Center)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
          .contentEndOffset(12)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        }
      }
      .height('100%')
      .width('100%')
      .padding({ left: 12, right: 12, top: 12 })
      .bindSheet($$this.showSheet, this.editorSheet(), {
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
    // 预览绑定到页面，避免与内容 Column 上的编辑半模态共用挂载节点。
    .bindContentCover($$this.showViewer, this.imageViewer(), {
      modalTransition: ModalTransition.NONE,
      onWillDismiss: (action: DismissContentCoverAction) => this.viewerController.onWillDismiss(action),
      backgroundColor: Color.Transparent,
      enableSafeArea: true
    })
    .title({ main: $r('app.string.todo_card_title'), sub: '尝鲜版' }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : undefined
    })
    .backButtonIcon($r('app.media.close'))
    .menus(this.selecting ? [] : this.menuItems)
    .onBackPressed(() => {
      if (!this.selecting) {
        return false;
      }
      this.exitSelection();
      return true;
    })
    .backgroundColor(BackgroundImage.showImage ? Color.Transparent : $r('app.color.normal_background'))
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .onShown(() => {
      this.loadCourseNames();
      this.refresh();
    })
  }
}
