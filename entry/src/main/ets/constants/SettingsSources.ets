import ItemData from '../view/SettingsComponent';

export enum SettingId {
  OAuthAccount = 0,
  ShowCheckIn,
  ShowRecentCourse,
  ShowExamDetail,
  ThemeSetting,
  AddDesktopForm,
  WebAutoDarkMode,
  WebBackPress,
  DefaultUA,
  ClearCalendar,
  AddClassNotification,
  AddExamNotification,
  StorageStat,
  Help,
  About,
  ExitApp,
  ShowTodo = 16,
  AutoSync,
  ShowSecondClass,
}

export class SettingToggle {
  id: SettingId;
  prefKey: string;

  constructor(id: SettingId, prefKey: string) {
    this.id = id;
    this.prefKey = prefKey;
  }
}

/** 设置页需要渲染开关的项：id → UnifiedPreferences 键；未列出的 id 不渲染开关 */
export const SETTING_TOGGLES: SettingToggle[] = [
  new SettingToggle(SettingId.ShowCheckIn, 'showCheckIn'),
  new SettingToggle(SettingId.ShowRecentCourse, 'showRecentCourse'),
  new SettingToggle(SettingId.ShowExamDetail, 'showExamDetail'),
  new SettingToggle(SettingId.ShowTodo, 'showTodo'),
  new SettingToggle(SettingId.ShowSecondClass, 'showSecondClass'),
  new SettingToggle(SettingId.WebAutoDarkMode, 'webAutoDarkMode'),
  new SettingToggle(SettingId.WebBackPress, 'webBackPress'),
];

export function toggleConfigOf(id: number): SettingToggle | undefined {
  for (let i = 0; i < SETTING_TOGGLES.length; i++) {
    if (SETTING_TOGGLES[i].id === id) return SETTING_TOGGLES[i];
  }
  return undefined;
}

export class SettingsData {
  getSettingListData(): Array<Array<ItemData>> {
    let settingListData: ItemData[][] = [
      [
        new ItemData(SettingId.ThemeSetting, $r('app.string.theme_setting'), $r('app.media.penshape')),
        new ItemData(SettingId.ShowCheckIn, $r('app.string.show_check_in'), $r('app.media.star'), $r('app.string.setting_toggle')),
        new ItemData(SettingId.ShowRecentCourse, $r('app.string.show_schedule_on_start_page'), $r('app.media.list_square_bill'), $r("app.string.setting_toggle")),
        new ItemData(SettingId.ShowExamDetail, $r('app.string.show_exam_info_on_start_page'), $r('app.media.doc_plaintext_and_pencil'), $r("app.string.setting_toggle")),
        new ItemData(SettingId.ShowTodo, $r('app.string.show_todo_on_start_page'), $r('app.media.checkmark_clipboard'), $r("app.string.setting_toggle")),
        new ItemData(SettingId.ShowSecondClass, $r('app.string.show_second_class_on_start_page'), $r('app.media.route_plan'), $r("app.string.setting_toggle"))
      ],
      [
        new ItemData(SettingId.AddDesktopForm, $r('app.string.add_desktop_form'), $r('app.media.heart_square_stack_fill')),
        new ItemData(SettingId.WebAutoDarkMode, $r('app.string.web_auto_dark_mode'), $r('app.media.moon'), $r('app.string.setting_toggle')),
        new ItemData(SettingId.WebBackPress, $r('app.string.web_back_press'), $r('app.media.house'), $r('app.string.setting_toggle')),
        new ItemData(SettingId.DefaultUA, $r('app.string.set_default_UA'), $r('app.media.browser'))
      ],
      [
        new ItemData(SettingId.ClearCalendar, $r('app.string.clear_calendar'), $r('app.media.bell_slash')),
        new ItemData(SettingId.AddClassNotification, $r('app.string.add_class_notification'), $r('app.media.calendar_badge_clock_class')),
        new ItemData(SettingId.AddExamNotification, $r('app.string.add_exam_notification'), $r('app.media.calendar_badge_clock_exam'))
      ],
      [
        new ItemData(SettingId.StorageStat, $r('app.string.storage_stat'), $r('app.media.storage')),
        new ItemData(SettingId.Help, $r('app.string.help'), $r('app.media.questionmark_circle')),
        new ItemData(SettingId.About, $r('app.string.about'), $r('app.media.info_circle')),
        new ItemData(SettingId.ExitApp, $r('app.string.exit_app'), $r('app.media.power'))
      ]
    ];
    return settingListData;
  }
}

export default new SettingsData();
