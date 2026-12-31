import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { preferences } from '@kit.ArkData';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import UnifiedPreferences from '../utils/UnifyPreference';
import BackgroundImage, {
  computeAutoBrightFactor,
  customPreset, customPresetIndex, iPresetColor, paletteToPresetColors, presetColor,
  resolveAccentForegroundColor, resolveDarkMode, rgbIntToHex,
  deriveDarkAccentTextColor, SLOT_ACCENT, SLOT_DARK_BG, SLOT_LIGHT_BG, SLOT_DARK_ACCENT_TEXT } from '../utils/BgImageManager';
import { PaletteSwatch, ThemePalette } from '../utils/ThemeColorExtractor';

@Builder
export function ThemeBuilder(name: string, param?: number[]) {
  if (param)
    ThemeSetting({ windowWidth: param[0], windowHeight: param[1] });
  else
    ThemeSetting();
}

function BlurStyleToNum(ori: BlurStyle | undefined): number {
  switch (ori) {
    case BlurStyle.NONE:
      return 0;
    case BlurStyle.COMPONENT_ULTRA_THIN:
      return 1;
    case BlurStyle.COMPONENT_THIN:
      return 2;
    case BlurStyle.COMPONENT_REGULAR:
      return 3;
    case BlurStyle.COMPONENT_THICK:
      return 4;
    case BlurStyle.COMPONENT_ULTRA_THICK:
      return 5;
    default:
      return 3;
  }
}

/**
 * 计算环形进度条的进度（三角波形状）
 * @param n 进度条总数
 * @param given 已知进度为50%的编号
 * @param target 目标编号
 * @returns 进度值（0-100之间的数字）
 */
function calculateProgress(n: number, given: number, target: number): number {
  const delta = ((target - given) % n + n) % n;
  return Math.abs(100 - Math.abs(delta * 200 / n - 150));
}

const diameter: number = 35;
const distance: number = 100;
const halfSize: number = (diameter >> 1) + distance + 10;
const colorNum: number = presetColor.length;
const THEME_SLOTS: number[] = [SLOT_ACCENT, SLOT_LIGHT_BG, SLOT_DARK_BG, SLOT_DARK_ACCENT_TEXT];

function posToIndex(x: number, y: number): number {
  let angle = Math.atan2(x - halfSize, halfSize - y);
  if (angle < 0)
    angle += 2 * Math.PI;
  angle += Math.PI / colorNum;
  return Math.trunc(angle * colorNum / (2 * Math.PI)) % colorNum;
}

@Entry
@Component
struct ThemeSetting {

  // 直接读持久化的BlurLevel：当前为透明模式时BackgroundImage.blurLevel会被refreshDisplay置为undefined，
  // 从它初始化会让滑动条回落到默认值，而非用户上次保存的模糊程度
  @State sliderNum: number = BlurStyleToNum(UnifiedPreferences.getNumberSync('BlurLevel', BlurStyle.COMPONENT_REGULAR)); // 模糊程度滑动条参数
  @State opacityNum: number = UnifiedPreferences.getNumberSync('OpacityLevel', 100); // 不透明度
  @State isShown: boolean = BackgroundImage.showImage; // 显示预览图片
  @State imgPreview: ResourceStr = (BackgroundImage.imgPath == '') ? $r('app.media.confused') : fileUri.getUriFromPath(BackgroundImage.imgPath); //预览图片
  @State blurNum: BlurStyle = UnifiedPreferences.getNumberSync('BlurLevel', BlurStyle.COMPONENT_REGULAR); // 模糊程度常数
  @State imgBrightness: number = UnifiedPreferences.getNumberSync('BackgroundBrightness', 100);
  private pendingImagePath: string = '';
  private brightnessTask: Promise<void> | undefined = undefined;
  @State pickingImage: boolean = false;
  @State saving: boolean = false;
  private imageSize: number = 0; // 图片文件大小
  @State showBlurSlider: boolean = BackgroundImage.backgroundBlur;
  @State autoDecBright: boolean = BackgroundImage.autoDecBright;
  @State pickedAvgBrightness: number = -1; // 新选图片的平均亮度，未测量时为-1
  windowWidth: number = 1840;
  windowHeight: number = 2800;
  @State showWarning: boolean = false;

  @State colorMode: number = BackgroundImage.colorMode;
  @State titleBarMode: ThemeColorMode = BackgroundImage.titleBarMode;
  private readonly titleBarLabels: Resource[] = [
    $r('app.string.title_bar_default'), $r('app.string.light'), $r('app.string.dark')
  ];
  @State adaptSplit: number = UnifiedPreferences.getNumberSync('AdaptSplit', NavigationMode.Auto);

  @State selectedColor: number = BackgroundImage.themeColor;
  @State themeIcons: boolean = BackgroundImage.themeIcons;
  @State extractingColor: boolean = false; // 正在从背景图提取主题色（防重入并展示加载态）
  @State paletteCandidates: PaletteSwatch[] = []; // 最近一次提取到的候选色簇，按像素占比降序
  @State activeSlot: number = SLOT_ACCENT; // 浮层中当前待填色的角色槽
  private darkTextPicked: boolean = false;
  @State showPaletteSheet: boolean = false; // 候选色浮层开关
  @State draftCustom: iPresetColor | undefined = undefined; // 未应用的取色结果草稿，仅本页预览，不写入全局 customPreset

  @State imgDrawnWidth: number = 0; // 底色块尺寸＝预览图实际绘制区域（Contain 适配后）
  @State imgDrawnHeight: number = 0;
  private imgLoadedWidth: number = 0; // 解码后图片原始尺寸（px）
  private imgLoadedHeight: number = 0;
  private imgAreaWidth: number = 0; // Image 组件实际区域（vp），被 constraintSize 钳制后可能与绘制区域不同
  private imgAreaHeight: number = 0;
  menuItems: Array<NavigationMenuItem> = [
    {
      value: $r('app.string.ok_and_apply'),
      icon: $r('app.media.checkmark'),
      action: () => {
        this.confirmAndApply();
      }
    }
  ];

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 16 }) {
          this.backgroundSection()
          this.themeColorSection()
          this.colorModeSection()
          this.adaptSplitSection()
          this.miscellaneousSection()
        }
        .padding(9)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .width('100%')
      }
      .enabled(!this.saving)
      .edgeEffect(EdgeEffect.Spring)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .width('100%')
    }
    .title({ main: $r('app.string.theme_setting'), sub: this.saving ? '正在保存…' : $r('app.string.theme_setting_intro') }, {
      backgroundBlurStyle: BackgroundImage.blurLevel,
      backgroundColor: BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent
    })
    .backButtonIcon($r('app.media.close'))
    .menus(this.saving || this.pickingImage || this.extractingColor ? [] : this.menuItems)
    .onBackPressed(() => this.saving)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.normal_background') : Color.Transparent)
    .bindSheet($$this.showPaletteSheet, this.paletteSheet(), {
      detents: [SheetSize.LARGE],
      preferType: SheetType.CENTER,
      showClose: false,
      enableOutsideInteractive: false,
      backgroundColor: Color.Transparent,
      blurStyle: BlurStyle.Regular
    })
  }

  @Builder
  backgroundSection() {
    Column() {
      Row({ space: 5 }) {
        Image($r('app.media.shutter_photo'))
          .height(30);
        Text($r('app.string.custom_background'))
          .fontSize(20)
          .fontWeight(FontWeight.Bold);
        Divider()
          .layoutWeight(1);
        Toggle({ isOn: $$this.isShown, type: ToggleType.Switch })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: boolean) => {
            if (!BackgroundImage.imgPath && !this.pendingImagePath && value) {
              this.isShown = false;
              this.selectImage();
            }
          });
      }
      .padding(10)
      .width('100%')

      Stack() {
        // 底色与实际主页面一致（Index 背景图下的纯白/纯黑）。不能挂在 Image 上（会被 opacity 一起变透明），
        // 也不能铺满 Stack：Contain 在组件被钳制时会留白，底色需按实际绘制区域单独铺一块
        Column()
          .backgroundColor(resolveDarkMode(this.colorMode, this.getUIContext().getHostContext() as Context) ? '#000000' : '#FFFFFF')
          .width(this.imgDrawnWidth)
          .height(this.imgDrawnHeight)
          .animation({ duration: 500, curve: Curve.Ease, delay: 20 })
          .borderRadius(16)
          .visibility(this.isShown ? Visibility.Visible : Visibility.None)

        Image(this.isShown ? this.imgPreview : $r('app.media.suspect'))
          .alt($r('app.media.suspect'))
          .width('100%')
          .height(this.isShown ? undefined : 180)
          .constraintSize({ minHeight: 80, maxHeight: 360 })
          .borderRadius(16)
          .objectFit(ImageFit.Contain)
          .opacity(this.isShown ? this.imgBrightness / 100 * this.previewBrightnessFactor() : 1)
          .autoResize(true)
          .interpolation(ImageInterpolation.Medium)
          .animation({ duration: 500, curve: Curve.Ease })
          .onComplete((value) => {
            if (value !== undefined) {
              this.imgLoadedWidth = value.width;
              this.imgLoadedHeight = value.height;
              this.updateDrawnSize();
              let swapTemp: number;
              if (value.width > value.height) {
                swapTemp = value.width;
                value.width = value.height;
                value.height = swapTemp;
              }
              if (value.width > this.windowWidth * 3 || value.height > this.windowHeight * 3 || this.imageSize > 50000000) {
                this.showWarning = true;
              } else {
                this.showWarning = false;
              }
            } else {
              this.showWarning = false;
            }
          })
          .onAreaChange((oldArea: Area, newArea: Area) => {
            this.imgAreaWidth = newArea.width as number;
            this.imgAreaHeight = newArea.height as number;
            this.updateDrawnSize();
          })

        Button($r('app.string.pick_image'))
          .enabled(!this.extractingColor && !this.pickingImage)
          .buttonStyle(ButtonStyleMode.NORMAL)
          .backgroundBlurStyle(this.showBlurSlider ? this.blurNum : undefined)
          .opacity(this.showBlurSlider ? 1 : this.opacityNum / 100)
          .onClick(() => {
            this.selectImage();
          })
      }
      .margin({ bottom: 5, left: 16, right: 16 })

      Row() {
        Text($r('app.string.background_opaque'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .fontWeight(this.showBlurSlider ? FontWeight.Normal : FontWeight.Bold)
        Toggle({ isOn: $$this.showBlurSlider, type: ToggleType.Switch })
          .switchStyle({ unselectedColor: presetColor[BackgroundImage.themeColor].accentColor })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
        Text($r('app.string.background_blur'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .fontWeight(this.showBlurSlider ? FontWeight.Bold : FontWeight.Normal)

        Select([{ value: '不透明' }, { value: '半透明' }, { value: '带模糊' }, { value: '纯享版' }, { value: '全覆盖' } ])
          .controlSize(ControlSize.SMALL)
          .value('选预设')
          .onSelect((index: number) => {
            switch (index) {
              case 0:
                this.showBlurSlider = false;
                this.opacityNum = 100;
                this.imgBrightness = 100;
                break;
              case 1:
                this.showBlurSlider = false;
                this.opacityNum = 85;
                this.imgBrightness = 100;
                break;
              case 2:
                this.showBlurSlider = true;
                this.blurNum = BlurStyle.COMPONENT_REGULAR;
                this.sliderNum = 3;
                break;
              case 3:
                this.showBlurSlider = true;
                this.blurNum = BlurStyle.NONE;
                this.sliderNum = 0;
                this.autoDecBright = true;
                break;
              case 4:
                this.showBlurSlider = false;
                this.opacityNum = 25;
                this.imgBrightness = 25;
                this.autoDecBright = false;
                break;
            }
          })
      }
      .padding({ right: 16 })

      Row() {
        if (this.showBlurSlider) {
          Text($r('app.string.grid_background_blur'))
          Slider({
            value: this.sliderNum,
            min: 0,
            max: 5,
            step: 1,
            style: SliderStyle.InSet
          })
            .showSteps(true)
            .layoutWeight(1)
            .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
            .onChange((value: number) => {
              this.sliderNum = value;
              switch (value) {
                case 0:
                  this.blurNum = BlurStyle.NONE;
                  break;
                case 1:
                  this.blurNum = BlurStyle.COMPONENT_ULTRA_THIN;
                  break;
                case 2:
                  this.blurNum = BlurStyle.COMPONENT_THIN;
                  break;
                case 3:
                  this.blurNum = BlurStyle.COMPONENT_REGULAR;
                  break;
                case 4:
                  this.blurNum = BlurStyle.COMPONENT_THICK;
                  break;
                case 5:
                  this.blurNum = BlurStyle.COMPONENT_ULTRA_THICK;
                  break;
              }
            })
        } else {
          Text($r('app.string.grid_background_opacity'))
          Slider({
            value: this.opacityNum,
            min: 25,
            max: 100,
            step: 1,
            style: SliderStyle.InSet
          })
            .showTips(true, `${this.opacityNum}%`)
            .layoutWeight(1)
            .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
            .onChange((value: number) => {
              this.opacityNum = value;
            });
        }
      }
      .padding({ left: 16, right: 16 });

      Row() {
        Text($r('app.string.basic_brightness'));

        Slider({
          value: this.imgBrightness,
          min: 0,
          max: 100,
          step: 1,
          style: SliderStyle.InSet
        })
          .showSteps(false)
          .showTips(true)
          .layoutWeight(1)
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onChange((value: number) => {
            this.imgBrightness = value;
          });
      }
      .padding({ left: 16, right: 16 })

      Row() {
        Text($r('app.string.auto_decrease_background_brightness'))
          .layoutWeight(1)

        Toggle({ isOn: $$this.autoDecBright, type: ToggleType.Checkbox })
          .selectedColor(presetColor[BackgroundImage.themeColor].accentColor)
          .padding({ right: 16 })
      }
      .padding({ left: 16, right: 16 });

      Text($r('app.string.too_large_bg_image'))
        .fontColor($r('app.color.red'))
        .fontSize(15)
        .visibility(this.showWarning ? Visibility.Visible : Visibility.None);
    }
    .padding({ bottom: 6 })
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(23)
  }

  @Builder
  themeColorSection() {
    Column() {
      Row() {
        Image($r('app.media.custom_theme_color'))
          .height(30)
          .margin({ right: 5 });
        Text($r('app.string.custom_theme_color'))
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .layoutWeight(1)
          .fontColor('#000');
        Text(this.previewPreset(presetColor[this.selectedColor], this.selectedColor).name)
          .fontSize(16)
          .margin({ right: 7 })
          .fontColor('#fff');
      }
      .padding(10)
      .borderRadius(BackgroundImage.blurLevel === undefined ? 23 : undefined)
      .linearGradient({
        angle: 90,
        colors: [[this.previewPreset(presetColor[this.selectedColor], this.selectedColor).lightBgColor, 0.0],
          [this.previewPreset(presetColor[this.selectedColor], this.selectedColor).darkBgColor, 1.0]]
      })

      Row({ space: 6 }) {
        Button(this.extractingColor ? $r('app.string.extracting_theme_color') : $r('app.string.extract_theme_color'))
          .buttonStyle(ButtonStyleMode.NORMAL)
          .enabled(!this.extractingColor)
          .onClick(() => {
            this.extractThemeFromImage();
          })
        Button($r('app.string.pick_theme_colors_button'))
          .buttonStyle(ButtonStyleMode.NORMAL)
          .visibility(this.paletteCandidates.length > 0 ? Visibility.Visible : Visibility.None)
          .onClick(() => {
            this.showPaletteSheet = true;
          })
      }
      .margin({ top: 6, bottom: 6 })

      Stack({ alignContent: Alignment.Center }) {
        Text($r('app.string.slide_click'))
          .fontSize(13)
          .fontColor($r('app.color.transparent_text'))

        ForEach(presetColor, (singleColor: iPresetColor, index: number) => {
          Progress({
            value: calculateProgress(colorNum, this.selectedColor, index),
            type: ProgressType.Eclipse
          })
            .width(diameter)
            .color(this.previewPreset(singleColor, index).lightBgColor)
            .backgroundColor(this.previewPreset(singleColor, index).accentColor)
            .offset({
              x: distance * Math.sin(360 * index / colorNum * (Math.PI / 180)),
              y: -distance * Math.cos(360 * index / colorNum * (Math.PI / 180))
            })
        })

        Image($r('app.media.selected'))
          .width(diameter * 0.6)
          .height(diameter * 0.6)
          .offset({
            x: distance * Math.sin(360 * this.selectedColor / colorNum * (Math.PI / 180)),
            y: -distance * Math.cos(360 * this.selectedColor / colorNum * (Math.PI / 180))
          })
      }
      .height(halfSize * 2)
      .width(halfSize * 2)
      .borderStyle(BorderStyle.Dotted)
      .borderWidth(1)
      .borderColor($r('app.color.normal_text'))
      .margin({ bottom: 6 })
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture()
            .onAction((event: GestureEvent) => {
              this.selectedColor = posToIndex(event.fingerList[0].localX, event.fingerList[0].localY);
            }),
          PanGesture()
            .onActionUpdate((event: GestureEvent) => {
              this.selectedColor = posToIndex(event.fingerList[0].localX, event.fingerList[0].localY);
            })
        )
      )
    }
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(BackgroundImage.blurLevel === undefined ? undefined : 23)
    .clip(true)
  }

  @Builder
  sectionHeader(icon: Resource, title: Resource) {
    Row({ space: 5 }) {
      Image(icon)
        .height(30)
      Text(title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
    }
    .width('100%')
    .padding(10)
  }

  @Builder
  modeOption(icon: Resource, label: Resource, isSelected: () => boolean, onSelect: () => void) {
    Row() {
      Image(icon)
        .height(27)
        .width(27)
        .margin({ right: 12, left: 2 })
      Text(label)
        .layoutWeight(1)
      Image($r('app.media.selected'))
        .visibility(isSelected() ? Visibility.Visible : Visibility.Hidden)
        .height(27)
        .width(27)
    }
    .width('100%')
    .height(45)
    .onClick(onSelect)
  }

  @Builder
  colorModeSection() {
    Column() {
      this.sectionHeader($r('app.media.dark_mode'), $r('app.string.change_dark_light_mode'))
      Column() {
        this.modeOption($r('app.media.brightness'), $r('app.string.light'),
          () => this.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT, () => {
            this.colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
          })
        Divider()
        this.modeOption($r('app.media.moon'), $r('app.string.dark'),
          () => this.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK, () => {
            this.colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
          })
        Divider()
        this.modeOption($r('app.media.follow_system'), $r('app.string.follow_system'),
          () => this.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET, () => {
            this.colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
          })
      }
      .padding({ left: 16, right: 16 })
      .margin({ bottom: 10 })
    }
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(23)
  }

  @Builder
  adaptSplitSection() {
    Column() {
      this.sectionHeader($r('app.media.rotate'), $r('app.string.change_navigation_mode'))
      Column() {
        this.modeOption($r('app.media.resize'), $r('app.string.adapt_window_width'),
          () => this.adaptSplit === NavigationMode.Auto, () => {
            this.adaptSplit = NavigationMode.Auto;
          })
        Divider()
        this.modeOption($r('app.media.full_screen'), $r('app.string.force_stack_mode'),
          () => this.adaptSplit === NavigationMode.Stack, () => {
            this.adaptSplit = NavigationMode.Stack;
          })
      }
      .padding({ left: 16, right: 16 })
      .margin({ bottom: 10 })
    }
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(23)
  }

  @Builder
  miscellaneousSection() {
    Column() {
      this.sectionHeader($r('app.media.ellipsis_circle'), $r('app.string.miscellaneous'))
      Column() {
        Row({ space: 12 }) {
          Text($r('app.string.theme_icons'))
            .layoutWeight(1)
          Toggle({ isOn: $$this.themeIcons, type: ToggleType.Switch })
            .selectedColor(this.previewPreset(presetColor[this.selectedColor], this.selectedColor).accentColor)
            .accessibilityText($r('app.string.theme_icons'))
        }
        .width('100%')
        .constraintSize({ minHeight: 45 })

        Divider()
        Row({ space: 12 }) {
          Text($r('app.string.title_bar_appearance'))
            .layoutWeight(1)
          Select([
            { value: this.titleBarLabels[ThemeColorMode.SYSTEM] },
            { value: this.titleBarLabels[ThemeColorMode.LIGHT] },
            { value: this.titleBarLabels[ThemeColorMode.DARK] }
          ])
            .selected(this.titleBarMode)
            .value(this.titleBarLabels[this.titleBarMode])
            .onSelect((index: number) => {
              this.titleBarMode = index;
            })
        }
        .width('100%')
        .constraintSize({ minHeight: 45 })
      }
      .padding({ left: 16, right: 16 })
      .margin({ bottom: 10 })
    }
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .borderRadius(23)
  }

  /**
   * 候选色浮层：上排四个角色槽（当前选中槽高亮），下方为按像素占比降序的候选色簇，
   * 点击候选色即写入当前槽并即时刷新预览
   */
  @Builder
  paletteSheet() {
    Column() {
      Row() {
        Column() {
          Text($r('app.string.pick_theme_colors'))
            .fontWeight(FontWeight.Bold)
            .fontSize(20)
            .width('100%')
          Text($r('app.string.pick_theme_colors_apply'))
            .fontSize(12)
            .width('100%')
        }
        .layoutWeight(1)
        .margin({ left: 8 })

        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Image($r('app.media.close'))
            .height(24)
            .width(24)
            .draggable(false)
        }
        .width(42)
        .height(42)
        .onClick(() => {
          this.showPaletteSheet = false;
        })
      }
      .width('100%')
      .margin({ bottom: 5 })

      Row({ space: 6 }) {
        ForEach(THEME_SLOTS, (slot: number) => {
          Column() {
            Column()
              .width('100%')
              .height(48)
              .borderRadius(12)
              .backgroundColor(this.slotColor(slot))
            Text(this.slotLabel(slot))
              .fontSize(13)
              .maxLines(1)
              .minFontSize(10)
              .maxFontSize(13)
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .padding(6)
          .borderRadius(16)
          .borderWidth(2)
          .borderColor(this.activeSlot === slot ?
            resolveAccentForegroundColor(this.customColors(), BackgroundImage.darkMode) : Color.Transparent)
          .onClick(() => {
            this.activeSlot = slot;
          })
        }, (slot: number) => slot.toString())
      }
      .width('100%')

      Scroll() {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.paletteCandidates, (swatch: PaletteSwatch) => {
            Column()
              .width(52)
              .height(52)
              .borderRadius(26)
              .backgroundColor(rgbIntToHex(swatch.rgb))
              .margin({ right: 10, bottom: 10 })
              .onClick(() => {
                this.setDraftSlot(this.activeSlot, rgbIntToHex(swatch.rgb));
              })
          }, (swatch: PaletteSwatch, index: number) => `${index}_${swatch.rgb}`)
        }
        .width('100%')
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)
      .margin({ top: 12 })

      Row() {
        Text($r('app.string.theme_slot_accent'))
        Slider({ value: 1, min: 0, max: 2, step: 1, style: SliderStyle.InSet })
          .layoutWeight(1)
          .hitTestBehavior(HitTestMode.None)
          .selectedColor(this.slotColor(SLOT_ACCENT))
      }
      .width('100%')

      Row() {
        Text($r('app.string.theme_slot_light_bg'))
          .fontColor('#000')
          .backgroundColor(this.slotColor(SLOT_LIGHT_BG))
          .width('50%')
          .textAlign(TextAlign.Center)
          .padding(10)
        Text($r('app.string.theme_slot_dark_bg'))
          .fontColor(this.slotColor(SLOT_DARK_ACCENT_TEXT))
          .backgroundColor(this.slotColor(SLOT_DARK_BG))
          .width('50%')
          .textAlign(TextAlign.Center)
          .padding(10)
      }
      .width('100%')
      .borderRadius(23)
      .clip(true)
    }
    .padding(16)
    .width('100%')
    .height('100%')
  }

  /** 槽位当前颜色：草稿优先，否则为已应用的自定义配色 */
  private slotColor(slot: number): string {
    const colors: iPresetColor = this.customColors();
    if (slot === SLOT_LIGHT_BG)
      return colors.lightBgColor;
    if (slot === SLOT_DARK_BG)
      return colors.darkBgColor;
    if (slot === SLOT_DARK_ACCENT_TEXT)
      return colors.darkAccentTextColor;
    return colors.accentColor;
  }

  /** 自定义取色项当前应展示的配色：有未应用的草稿时用草稿 */
  private customColors(): iPresetColor {
    return this.draftCustom ?? customPreset;
  }

  /** 色环与头部渐变用色：自定义取色项有未应用的草稿时用草稿，否则用 presetColor 原值 */
  private previewPreset(singleColor: iPresetColor, index: number): iPresetColor {
    return (index === customPresetIndex && this.draftCustom !== undefined) ? this.draftCustom : singleColor;
  }

  /** 把候选色写入草稿的指定角色槽；草稿为空时以已应用的自定义配色为底 */
  private setDraftSlot(slot: number, hex: string): void {
    const base: iPresetColor = this.customColors();
    const next: iPresetColor = {
      name: base.name,
      accentColor: base.accentColor,
      darkAccentTextColor: base.darkAccentTextColor,
      lightBgColor: base.lightBgColor,
      darkBgColor: base.darkBgColor
    };
    if (slot === SLOT_ACCENT) {
      next.accentColor = hex;
      if (!this.darkTextPicked)
        next.darkAccentTextColor = deriveDarkAccentTextColor(hex);
    } else if (slot === SLOT_DARK_ACCENT_TEXT) {
      next.darkAccentTextColor = hex;
      this.darkTextPicked = true;
    } else if (slot === SLOT_LIGHT_BG)
      next.lightBgColor = hex;
    else
      next.darkBgColor = hex;
    this.draftCustom = next;
  }

  private slotLabel(slot: number): ResourceStr {
    if (slot === SLOT_LIGHT_BG)
      return $r('app.string.theme_slot_light_bg');
    if (slot === SLOT_DARK_BG)
      return $r('app.string.theme_slot_dark_bg');
    if (slot === SLOT_DARK_ACCENT_TEXT)
      return $r('app.string.theme_slot_dark_accent_text');
    return $r('app.string.theme_slot_accent');
  }

  /**
   * 预览图应乘的自动亮度系数：深色模式且开启自动降低时按图片平均亮度调节
   * @returns 亮度系数，1表示不调节
   */
  previewBrightnessFactor(): number {
    const avgBrightness = this.pendingImagePath ? this.pickedAvgBrightness : BackgroundImage.avgBrightness;
    return computeAutoBrightFactor(avgBrightness, this.autoDecBright, resolveDarkMode(this.colorMode, this.getUIContext().getHostContext() as Context));
  }

  /**
   * 依据解码尺寸与组件区域按 Contain 规则计算图片实际绘制区域，
   * 供底色块贴合作图范围（组件被 maxHeight/minHeight 钳制时组件内会出现留白）
   */
  private updateDrawnSize(): void {
    if (this.imgLoadedWidth <= 0 || this.imgLoadedHeight <= 0 || this.imgAreaWidth <= 0 || this.imgAreaHeight <= 0) {
      this.imgDrawnWidth = 0;
      this.imgDrawnHeight = 0;
      return;
    }
    const scale: number = Math.min(this.imgAreaWidth / this.imgLoadedWidth, this.imgAreaHeight / this.imgLoadedHeight);
    this.imgDrawnWidth = this.imgLoadedWidth * scale;
    this.imgDrawnHeight = this.imgLoadedHeight * scale;
  }

  /**
   * 从背景图提取配色方案并写入本页草稿（AndroidX Palette 思路）：
   * 自动生成四种主题色，再弹出候选色浮层供用户逐槽改选。
   * 优先使用新选择但未确认的图片，否则使用当前已生效的背景图；
   * 草稿仅供本页预览，全应用生效与持久化仍需点击右上角"应用更改"
   */
  private async extractThemeFromImage(): Promise<void> {
    if (this.extractingColor || this.pickingImage || this.saving)
      return;
    const sourcePath: string = this.pendingImagePath || BackgroundImage.imgPath;
    if (sourcePath === '') {
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.no_bg_image_to_extract') });
      return;
    }
    this.extractingColor = true;
    try {
      const palette: ThemePalette = await BackgroundImage.extractThemePalette(sourcePath);
      this.draftCustom = paletteToPresetColors(palette);
      this.darkTextPicked = false;
      this.paletteCandidates = palette.swatches.slice()
        .sort((a: PaletteSwatch, b: PaletteSwatch) => b.population - a.population);
      this.activeSlot = SLOT_ACCENT;
      this.selectedColor = customPresetIndex;
      this.showPaletteSheet = true;
    } catch (error) {
      console.error(`Extract theme color failed: ${JSON.stringify(error)}`);
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.extract_theme_color_failed') });
    } finally {
      this.extractingColor = false;
    }
  }

  private async confirmAndApply(): Promise<void> {
    if (this.saving || this.pickingImage || this.extractingColor)
      return;
    this.saving = true;
    let message: ResourceStr = '保存失败，请重试';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      let newPath = '';
      try {
        if (this.pendingImagePath) {
          newPath = BackgroundImage.basicDir + `/backgroundImage_${Date.now()}`;
          await fileIo.copyFile(this.pendingImagePath, newPath);
          await this.brightnessTask;
        }
        await this.savePreferences(newPath);
      } catch (error) {
        if (newPath && fileIo.accessSync(newPath))
          fileIo.unlinkSync(newPath);
        throw error as Error;
      }
      message = '设置已保存，应用失败，请重试';
      this.applySavedTheme(context, newPath);
      message = $r('app.string.apply_in_real_time');
    } catch (error) {
      console.error(`Apply theme failed: ${JSON.stringify(error)}`);
    } finally {
      this.saving = false;
    }
    try {
      this.getUIContext().getPromptAction().showToast({ message });
    } catch (error) {
      console.error(`Show theme result failed: ${JSON.stringify(error)}`);
    }
  }

  private async savePreferences(newPath: string): Promise<void> {
    const store = UnifiedPreferences.preferenceInstance();
    if (!store)
      throw new Error('Preferences unavailable');

    const values: Record<string, preferences.ValueType> = {
      'ColorMode': this.colorMode,
      'TitleBarMode': this.titleBarMode,
      'ShowImage': this.isShown,
      'BackgroundBlur': this.showBlurSlider,
      'BlurLevel': this.blurNum,
      'OpacityLevel': this.opacityNum,
      'ThemeColor': this.selectedColor,
      'ThemeIcons': this.themeIcons,
      'BackgroundBrightness': this.imgBrightness,
      'AutoDecBright': this.autoDecBright,
      'AdaptSplit': this.adaptSplit
    };
    if (newPath) {
      values['ImagePath'] = newPath;
      values['ImageAvgBrightness'] = this.pickedAvgBrightness;
    }
    if (this.selectedColor === customPresetIndex) {
      const colors = this.customColors();
      values['CustomThemeAccent'] = colors.accentColor;
      values['CustomThemeDarkAccentText'] = colors.darkAccentTextColor;
      values['CustomThemeLightBg'] = colors.lightBgColor;
      values['CustomThemeDarkBg'] = colors.darkBgColor;
    }

    // putSync 先修改内存，写盘失败时恢复本次改动，避免下次 flush 带上未保存的设置。
    const previous = new Map<string, preferences.ValueType | undefined>();
    try {
      for (const key of Object.keys(values)) {
        previous.set(key, store.hasSync(key) ? store.getSync(key, values[key]) : undefined);
        store.putSync(key, values[key]);
      }
      await store.flush();
    } catch (error) {
      previous.forEach((value: preferences.ValueType | undefined, key: string) => {
        if (value === undefined)
          store.deleteSync(key);
        else
          store.putSync(key, value);
      });
      throw error as Error;
    }
  }

  private applySavedTheme(context: common.UIAbilityContext, newPath: string): void {
    if (newPath) {
      BackgroundImage.imgPath = newPath;
      BackgroundImage.avgBrightness = this.pickedAvgBrightness;
      this.pendingImagePath = '';
      this.brightnessTask = undefined;
      this.imgPreview = fileUri.getUriFromPath(newPath);
    }
    if (this.selectedColor === customPresetIndex && this.draftCustom !== undefined) {
      BackgroundImage.applyCustomPreset(this.draftCustom);
      this.draftCustom = undefined;
    }
    BackgroundImage.titleBarMode = this.titleBarMode;
    BackgroundImage.showImage = this.isShown;
    BackgroundImage.backgroundBlur = this.showBlurSlider;
    BackgroundImage.themeColor = this.selectedColor;
    BackgroundImage.themeIcons = this.themeIcons;
    BackgroundImage.autoDecBright = this.autoDecBright;
    if (this.colorMode !== BackgroundImage.colorMode) {
      context.getApplicationContext().setColorMode(this.colorMode);
      BackgroundImage.colorMode = this.colorMode;
      BackgroundImage.syncDarkMode(context);
    }
    BackgroundImage.refreshDisplay();
    AppStorage.setOrCreate('adaptSplit', this.adaptSplit);
    if (newPath)
      BackgroundImage.cleanBackgroundFiles(newPath);
  }

  private async selectImage(): Promise<void> {
    if (this.pickingImage || this.saving || this.extractingColor)
      return;
    this.pickingImage = true;
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result = await new photoAccessHelper.PhotoViewPicker().select(options);
      const uri = result.photoUris[0];
      if (!uri)
        return;
      const path = new fileUri.FileUri(uri).path;
      this.imageSize = fileIo.statSync(path).size;
      this.pendingImagePath = path;
      this.imgPreview = uri;
      this.isShown = true;
      this.pickedAvgBrightness = -1;
      this.brightnessTask = this.measureBrightness(path);
    } catch (error) {
      console.error(`PhotoViewPicker failed: ${JSON.stringify(error)}`);
    } finally {
      this.pickingImage = false;
    }
  }

  private async measureBrightness(path: string): Promise<void> {
    try {
      const brightness = await BackgroundImage.calculateBrightnessByDownSample(path);
      if (this.pendingImagePath === path)
        this.pickedAvgBrightness = brightness;
    } catch (error) {
      // 未测量时保留 -1，避免沿用上一张图片的亮度。
      console.error(`Calculate image brightness failed: ${JSON.stringify(error)}`);
    }
  }
}
