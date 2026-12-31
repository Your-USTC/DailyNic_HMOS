
import UnifiedPreferences from './UnifyPreference';
import { fileIo, fileUri, ListFileOptions } from "@kit.CoreFileKit";
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { extractPalette, PaletteSwatch, ThemePalette } from './ThemeColorExtractor';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';

export interface iPresetColor {
  lightBgColor: string;
  darkBgColor: string;
  accentColor: string;
  darkAccentTextColor: string;
  name: string;
}

export function resolveAccentForegroundColor(colors: iPresetColor, dark: boolean): string {
  return dark ? colors.darkAccentTextColor : colors.accentColor;
}

// 下标对应已保存的 ThemeColor。按钮底色兼容白字，深色模式的强调文字单独提亮。
export const presetColor: iPresetColor[] = [
  { lightBgColor: '#DFEDFF', darkBgColor: '#142438', accentColor: '#1D69BC', darkAccentTextColor: '#96C5FF', name: '晴川云蓝' },
  { lightBgColor: '#E7EAFF', darkBgColor: '#1F2138', accentColor: '#5C5DC5', darkAccentTextColor: '#B4BCFE', name: '暮色星河' },
  { lightBgColor: '#F2E6FF', darkBgColor: '#291E34', accentColor: '#8650B3', darkAccentTextColor: '#D6ADFE', name: '藤花微雨' },
  { lightBgColor: '#DFECF2', darkBgColor: '#19252D', accentColor: '#486D80', darkAccentTextColor: '#A3C8DD', name: '远山云雾' },
  { lightBgColor: '#EAECEF', darkBgColor: '#222425', accentColor: '#65696F', darkAccentTextColor: '#BEC2C8', name: '水墨留白' },
  { lightBgColor: '#FFE4E6', darkBgColor: '#351A1E', accentColor: '#BF2F52', darkAccentTextColor: '#FFA4AF', name: '海棠初绽' },
  { lightBgColor: '#FFE2F1', darkBgColor: '#321B28', accentColor: '#AC3D83', darkAccentTextColor: '#FD9ED5', name: '蔷薇晚风' },
  { lightBgColor: '#FFE5DF', darkBgColor: '#361B16', accentColor: '#B8402C', darkAccentTextColor: '#FEA896', name: '丹枫照水' },
  { lightBgColor: '#F3EAE3', darkBgColor: '#29211E', accentColor: '#815F4E', darkAccentTextColor: '#DDBAA6', name: '檀木浅茶' },
  { lightBgColor: '#FFE9D3', darkBgColor: '#341D10', accentColor: '#AB4E08', darkAccentTextColor: '#FEAB7E', name: '橘映晚霞' },
  { lightBgColor: '#FCE9C6', darkBgColor: '#2D220C', accentColor: '#856319', darkAccentTextColor: '#E2BC72', name: '桂花流金' },
  { lightBgColor: '#EBEFCE', darkBgColor: '#242512', accentColor: '#686D26', darkAccentTextColor: '#C1C885', name: '麦田新绿' },
  { lightBgColor: '#D8F5D6', darkBgColor: '#182817', accentColor: '#3E753B', darkAccentTextColor: '#99D395', name: '竹影摇风' },
  { lightBgColor: '#CEF6E6', darkBgColor: '#102921', accentColor: '#26765D', darkAccentTextColor: '#80D6B7', name: '松间清泉' },
  { lightBgColor: '#CDF5F5', darkBgColor: '#0F2829', accentColor: '#257476', darkAccentTextColor: '#7CD3D5', name: '青瓷听雨' }
];

// 深色模式下背景图的目标平均亮度（0-255）与自动调节系数下限
const DARK_TARGET_LUMINANCE: number = 90;
const DARK_MIN_FACTOR: number = 0.3;

/**
 * 深色模式判定的纯函数版：不改动单例缓存，供设置页预览按未应用的目标模式推算。
 * 与 syncDarkMode 判定逻辑保持同源，确保预览与确认应用后的效果一致
 * @param colorMode 目标颜色模式（ConfigurationConstant.ColorMode）
 * @param context 上下文，仅“跟随系统”时用于读取当前配置
 * @returns 是否处于深色模式
 */
export function resolveDarkMode(colorMode: number, context: Context): boolean {
  if (colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK)
    return true;
  if (colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT)
    return false;
  try {
    return context.getApplicationContext().resourceManager.getConfigurationSync().colorMode
      === resourceManager.ColorMode.DARK;
  } catch {
    return false;
  }
}

/**
 * 亮度调节系数的纯函数版，darkMode 由调用方传入（单例方法与设置页预览共用）
 * @param avgBrightness 图片平均亮度（0-255），未测量时传-1
 * @param enabled 是否启用自动降低亮度
 * @param darkMode 是否处于深色模式
 * @returns 亮度系数（DARK_MIN_FACTOR到1之间），浅色模式或未启用时返回1
 */
export function computeAutoBrightFactor(avgBrightness: number, enabled: boolean, darkMode: boolean): number {
  if (!enabled || !darkMode || avgBrightness < 0)
    return 1;
  return Math.max(DARK_MIN_FACTOR, Math.min(1, DARK_TARGET_LUMINANCE / avgBrightness));
}

// 中色目标明度（HSL的L取值0-1）：主色过亮/过暗时先校准到此值，再派生深浅背景色
const MID_TARGET_LIGHTNESS: number = 0.55;

/**
 * 解析'#RRGGBB'格式的颜色字符串
 * @returns [r, g, b] 分量数组，各分量取值0-255
 */
function hexToRgb(hex: string): number[] {
  const value: number = parseInt(hex.slice(1), 16);
  return [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF];
}

/**
 * RGB分量（0-255）转'#RRGGBB'颜色字符串
 */
function rgbToHex(r: number, g: number, b: number): string {
  const toHex = (v: number): string => {
    const hex: string = Math.round(Math.min(255, Math.max(0, v))).toString(16);
    return hex.length === 1 ? `0${hex}` : hex;
  };
  return `#${toHex(r)}${toHex(g)}${toHex(b)}`;
}

/**
 * RGB（0-255）转HSL，h/s/l分量取值均为0-1
 */
function rgbToHsl(r: number, g: number, b: number): number[] {
  const rn: number = r / 255;
  const gn: number = g / 255;
  const bn: number = b / 255;
  const max: number = Math.max(rn, gn, bn);
  const min: number = Math.min(rn, gn, bn);
  const l: number = (max + min) / 2;
  let h: number = 0;
  let s: number = 0;
  if (max !== min) {
    const d: number = max - min;
    s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
    if (max === rn)
      h = (gn - bn) / d + (gn < bn ? 6 : 0);
    else if (max === gn)
      h = (bn - rn) / d + 2;
    else
      h = (rn - gn) / d + 4;
    h /= 6;
  }
  return [h, s, l];
}

/**
 * HSL（h/s/l分量取值0-1）转'#RRGGBB'颜色字符串
 */
function hslToHex(h: number, s: number, l: number): string {
  const clampedL: number = Math.min(1, Math.max(0, l));
  const clampedS: number = Math.min(1, Math.max(0, s));
  const q: number = clampedL < 0.5 ? clampedL * (1 + clampedS) : clampedL + clampedS - clampedL * clampedS;
  const p: number = 2 * clampedL - q;
  const channel = (t: number): number => {
    let tn: number = t;
    if (tn < 0)
      tn += 1;
    if (tn > 1)
      tn -= 1;
    if (tn < 1 / 6)
      return p + (q - p) * 6 * tn;
    if (tn < 1 / 2)
      return q;
    if (tn < 2 / 3)
      return p + (q - p) * (2 / 3 - tn) * 6;
    return p;
  };
  return rgbToHex(channel(h + 1 / 3) * 255, channel(h) * 255, channel(h - 1 / 3) * 255);
}

/**
 * 0xRRGGBB整数转'#RRGGBB'颜色字符串
 */
export function rgbIntToHex(rgb: number): string {
  return rgbToHex((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
}

// 自定义主题的取色槽位
export const SLOT_ACCENT: number = 0;
export const SLOT_LIGHT_BG: number = 1;
export const SLOT_DARK_BG: number = 2;
export const SLOT_DARK_ACCENT_TEXT: number = 3;

// 保留主色的色相，提亮并略降饱和度，供深色模式的强调文字使用。
export function deriveDarkAccentTextColor(accent: string): string {
  const rgb: number[] = hexToRgb(accent);
  const hsl: number[] = rgbToHsl(rgb[0], rgb[1], rgb[2]);
  return hslToHex(hsl[0], hsl[1] * 0.85, Math.max(0.78, hsl[2]));
}

/**
 * 由主色派生浅色标题背景：提高明度、略降饱和度
 */
function deriveLightBgColor(r: number, g: number, b: number): string {
  const hsl: number[] = rgbToHsl(r, g, b);
  return hslToHex(hsl[0], hsl[1] * 0.85, hsl[2] + (1 - hsl[2]) * 0.65);
}

/**
 * 由主色派生深色标题背景：降低明度、略升饱和度
 */
function deriveDarkBgColor(r: number, g: number, b: number): string {
  const hsl: number[] = rgbToHsl(r, g, b);
  return hslToHex(hsl[0], Math.min(1, hsl[1] * 1.1), hsl[2] * 0.45);
}

/**
 * 由提取到的配色方案生成四种主题色，不改动已应用的 customPreset。
 * 适中色取 vibrant（缺失时取主色）；
 * 浅色/深色标题背景取 lightVibrant/darkVibrant，缺失时由适中色按HSL派生
 * @param palette 提取到的配色方案
 */
export function paletteToPresetColors(palette: ThemePalette): iPresetColor {
  const accent: PaletteSwatch = palette.vibrant ?? palette.dominant;
  const accentColor: string = rgbIntToHex(accent.rgb);
  return {
    name: customPreset.name,
    accentColor: accentColor,
    darkAccentTextColor: deriveDarkAccentTextColor(accentColor),
    lightBgColor: palette.lightVibrant !== undefined
      ? rgbIntToHex(palette.lightVibrant.rgb)
      : deriveLightBgColor((accent.rgb >> 16) & 0xFF, (accent.rgb >> 8) & 0xFF, accent.rgb & 0xFF),
    darkBgColor: palette.darkVibrant !== undefined
      ? rgbIntToHex(palette.darkVibrant.rgb)
      : deriveDarkBgColor((accent.rgb >> 16) & 0xFF, (accent.rgb >> 8) & 0xFF, accent.rgb & 0xFF)
  };
}

// 自定义取色主题的缺省值：从未提取过主色时色环与各处主题色展示该缺省配色
const CUSTOM_PRESET_DEFAULT: iPresetColor = {
  lightBgColor: '#F0F4F8', darkBgColor: '#1C2833', accentColor: '#78909C',
  darkAccentTextColor: deriveDarkAccentTextColor('#78909C'), name: '图色天成'
};

/**
 * 自定义取色主题项：字段为@Trace，仅在设置页确认应用后写入，写入后全应用读取这些颜色的UI随之刷新
 */
@ObservedV2
class CustomPresetColor implements iPresetColor {
  @Trace lightBgColor: string = CUSTOM_PRESET_DEFAULT.lightBgColor;
  @Trace darkBgColor: string = CUSTOM_PRESET_DEFAULT.darkBgColor;
  @Trace accentColor: string = CUSTOM_PRESET_DEFAULT.accentColor;
  @Trace darkAccentTextColor: string = CUSTOM_PRESET_DEFAULT.darkAccentTextColor;
  @Trace name: string = CUSTOM_PRESET_DEFAULT.name;
}

export const customPreset: CustomPresetColor = new CustomPresetColor();
presetColor.push(customPreset);
// 自定义取色项固定在presetColor末尾，持久化的ThemeColor索引可能指向它
export const customPresetIndex: number = presetColor.length - 1;

// 响应式单例：字段变化直接刷新全应用读取这些字段的UI（设置页热更新的基础）
@ObservedV2
class BackgroundImage {
  @Trace pic: ResourceStr | undefined = undefined;
  @Trace showImage: boolean = false; // 是否展示
  @Trace imgPath: string = ''; // 图片路径
  basicDir: string = '/data/storage/el2/base/files';
  @Trace blurLevel: BlurStyle | undefined = undefined;
  @Trace opacityLevel: number = 1;
  @Trace backgroundBlur: boolean = true; // 选择背景模糊
  @Trace themeColor: number = 0;
  @Trace themeIcons: boolean = false;
  @Trace autoDecBright: boolean = true; // 深色模式自动降低背景亮度
  @Trace brightness: number = 1;
  @Trace effectiveBrightness: number = 1; // 实际显示亮度，深色模式自动调节后可能小于手动亮度
  @Trace avgBrightness: number = -1; // 图片平均亮度（0-255），-1表示未测量
  @Trace darkMode: boolean = false; // 是否处于深色模式，init/syncDarkMode时确定
  @Trace titleBarMode: ThemeColorMode = ThemeColorMode.SYSTEM;
  @Trace colorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;

  /**
   * 标题栏背景色：按当前主题索引与深浅色模式取presetColor对应列，索引钳制防越界。
   * themeColor与darkMode均为@Trace，主题或深浅色变化时UI自动刷新
   */
  get titleBackgroundColor(): string {
    const index: number = Math.min(presetColor.length - 1, Math.max(0, Math.trunc(this.themeColor)));
    return this.darkMode ? presetColor[index].darkBgColor : presetColor[index].lightBgColor;
  }

  get accentForegroundColor(): string {
    const index: number = Math.min(presetColor.length - 1, Math.max(0, Math.trunc(this.themeColor)));
    return resolveAccentForegroundColor(presetColor[index], this.darkMode);
  }

  @Trace avatar: ResourceStr = $r('app.media.avatar_placeholder');
  avatarPath: string = '';
  /**
   * 初始化
   * @param context 传入上下文
   */
  async init(context: Context) {
    // 变量初始化
    this.showImage = UnifiedPreferences.getBoolSync('ShowImage', false);
    this.imgPath = UnifiedPreferences.getSync('ImagePath', '');
    this.backgroundBlur = UnifiedPreferences.getBoolSync('BackgroundBlur', true);
    this.themeColor = UnifiedPreferences.getNumberSync('ThemeColor', 0);
    this.themeIcons = UnifiedPreferences.getBoolSync('ThemeIcons', false);
    this.restoreCustomPreset();
    this.autoDecBright = UnifiedPreferences.getBoolSync('AutoDecBright', true);
    this.avgBrightness = UnifiedPreferences.getNumberSync('ImageAvgBrightness', -1);
    this.titleBarMode = UnifiedPreferences.getNumberSync('TitleBarMode', ThemeColorMode.SYSTEM);
    this.colorMode = UnifiedPreferences.getNumberSync('ColorMode', ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    this.avatarPath = UnifiedPreferences.getSync('AvatarPath', '');

    // 路径检验
    try {
      if (this.imgPath === '' || !fileIo.accessSync(this.imgPath))
        this.showImage = false;
    } catch {
      this.showImage = false;
    }
    this.syncDarkMode(context);
    if (this.showImage && this.avgBrightness < 0) {
      // 旧版本设置的图片没有亮度记录，后台补测一次并缓存
      this.updateAvgBrightness(this.imgPath);
    }

    if (this.avatarPath !== '') {
      this.avatar = fileUri.getUriFromPath(this.avatarPath);
    }
    this.basicDir = context.filesDir;
    this.refreshDisplay();
  }

  /**
   * 同步深色模式缓存。手动 setColorMode 后收不到 onConfigurationUpdate，
   * 热更新颜色模式后需调用此方法刷新 darkMode 供自动降亮等逻辑判断
   * @param context 上下文，仅"跟随系统"时用于读取当前配置
   */
  syncDarkMode(context: Context) {
    this.darkMode = resolveDarkMode(this.colorMode, context);
  }

  /**
   * 依据当前字段值与持久化设置重算显示状态（图片、模糊/透明互斥、有效亮度）。
   * 启动初始化与设置热更新共用：热更新前需先持久化并同步字段值
   */
  refreshDisplay() {
    if (this.showImage) {
      this.pic = fileUri.getUriFromPath(this.imgPath);
      if (this.backgroundBlur) { // 如果选择背景模糊
        this.blurLevel = UnifiedPreferences.getNumberSync('BlurLevel', BlurStyle.COMPONENT_REGULAR);
        this.opacityLevel = 1;
      } else { // 如果选择背景透明
        this.blurLevel = undefined;
        this.opacityLevel = UnifiedPreferences.getNumberSync('OpacityLevel', 100) / 100;
      }
      this.brightness = UnifiedPreferences.getNumberSync('BackgroundBrightness', 100) / 100;
      this.effectiveBrightness = this.brightness * this.autoBrightFactor(this.avgBrightness, this.autoDecBright);
    } else {
      this.pic = undefined;
      this.blurLevel = undefined;
      this.opacityLevel = 1;
    }
  }

  /**
   * 清理除保留路径外的背景图文件（背景图文件名带时间戳，替换后需删除旧文件）
   * @param keepPath 保留的背景图完整路径
   */
  cleanBackgroundFiles(keepPath: string) {
    try {
      const listFileOption: ListFileOptions = {
        filter: { displayName: ['backgroundImage*'] }
      };
      fileIo.listFileSync(this.basicDir, listFileOption).forEach((value) => {
        const filePath = `${this.basicDir}/${value}`;
        if (filePath !== keepPath) {
          try {
            fileIo.unlinkSync(filePath);
          } catch (e) {
            console.error('Failed to delete old background image');
          }
        }
      });
    } catch (e) {
      console.error('Failed to list background images');
    }
  }

  deleteBackgroundImage() {
    if (this.imgPath !== '' && fileIo.accessSync(this.imgPath)) {
      try {
        fileIo.unlinkSync(this.imgPath);
      } catch (e) {
        console.error('Failed to delete file');
      }
    }
    this.imgPath = '';
    this.showImage = false;
    this.avgBrightness = -1;
    UnifiedPreferences.putSync('ImagePath', '', false);
    UnifiedPreferences.putSync('ShowImage', false, false);
    UnifiedPreferences.putSync('ImageAvgBrightness', -1, false);
    UnifiedPreferences.flush();
  }

  async pickAvatar() {
    try {
      const photoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      photoSelectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      photoSelectOptions.maxSelectNumber = 1;
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const photoSelectResult: photoAccessHelper.PhotoSelectResult = await photoPicker.select(photoSelectOptions);
      if (photoSelectResult.photoUris[0] !== undefined) {
        // 删除旧的
        const listFileOption: ListFileOptions = {
          filter: { displayName: ['avatarImage_*'] }
        };
        fileIo.listFileSync(this.basicDir, listFileOption).forEach((value, index) => {
          fileIo.unlinkSync(`${this.basicDir}/${value}`);
        });
        const oriImgPath = new fileUri.FileUri(photoSelectResult.photoUris[0]).path;
        this.avatarPath = this.basicDir + `/avatarImage_${Date.now()}`;
        fileIo.copyFileSync(oriImgPath, this.avatarPath);
        this.avatar = fileUri.getUriFromPath(this.avatarPath);
        UnifiedPreferences.putSync('AvatarPath', this.avatarPath);
      }
    } catch (error) {
      console.error(`PhotoViewPicker failed: ${JSON.stringify(error)}`);
    }
  }

  deleteAvatar() {
    if (this.avatarPath !== '') {
      try {
        fileIo.unlinkSync(this.avatarPath);
      } catch (e) {
        console.error('Failed to delete file');
      }
    }
    this.avatar = $r('app.media.avatar_placeholder');
    UnifiedPreferences.putSync('AvatarPath', '');
  }

  /**
   * 计算深色模式下的亮度调节系数：图片越亮降得越多，本身足够暗的图片不调节
   * @param avgBrightness 图片平均亮度（0-255），未测量时传-1
   * @param enabled 是否启用自动降低亮度
   * @returns 亮度系数（DARK_MIN_FACTOR到1之间），浅色模式或未启用时返回1
   */
  autoBrightFactor(avgBrightness: number, enabled: boolean): number {
    return computeAutoBrightFactor(avgBrightness, enabled, this.darkMode);
  }

  /**
   * 测量图片平均亮度并持久化，完成后重算显示状态使自动亮度即时生效
   */
  async updateAvgBrightness(filePath: string): Promise<void> {
    try {
      const brightness = await this.calculateBrightnessByDownSample(filePath);
      // 补测期间用户可能已应用新背景，避免覆盖新图的亮度。
      if (this.imgPath !== filePath || UnifiedPreferences.getSync('ImagePath') !== filePath)
        return;
      this.avgBrightness = brightness;
      UnifiedPreferences.putSync('ImageAvgBrightness', this.avgBrightness);
      this.refreshDisplay();
    } catch (error) {
      console.error(`Failed to calculate image brightness: ${JSON.stringify(error)}`);
    }
  }

  async calculateBrightnessByDownSample(filePath: string): Promise<number> {
    // 创建ImageSource
    const imageSource: image.ImageSource = image.createImageSource(filePath);

    try {
      // 设置下采样参数，将图片缩小到最大200x200，显著减少内存占用
      const decodingOptions: image.DecodingOptions = {
        desiredSize: { width: 200, height: 200 },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      };

      // 异步创建PixelMap
      const pixelMap: image.PixelMap = await imageSource.createPixelMap(decodingOptions);

      try {
        // 获取图片信息
        const imageInfo: image.ImageInfo = await pixelMap.getImageInfo();
        const width: number = imageInfo.size.width;
        const height: number = imageInfo.size.height;

        // 准备像素缓冲区，readPixels对非YUV格式按BGRA_8888存入，每像素4字节
        const bufferSize: number = width * height * 4;
        const buffer: ArrayBuffer = new ArrayBuffer(bufferSize);
        const area: image.PositionArea = {
          pixels: buffer,
          offset: 0,
          stride: width * 4, // 每行字节数
          region: { size: { width: width, height: height }, x: 0, y: 0 }
        };

        // 读取全部像素数据
        await pixelMap.readPixels(area);

        // 计算平均亮度
        const pixelData: Uint8Array = new Uint8Array(buffer);
        let totalBrightness: number = 0;
        const pixelCount: number = width * height;

        for (let i: number = 0; i < pixelCount; i++) {
          const base: number = i * 4;
          // BGRA_8888格式：B在前，G其次，R再次，A最后
          const b: number = pixelData[base];
          const g: number = pixelData[base + 1];
          const r: number = pixelData[base + 2];
          // ITU-R BT.601 亮度公式
          const brightness: number = 0.299 * r + 0.587 * g + 0.114 * b;
          totalBrightness += brightness;
        }

        const averageBrightness: number = totalBrightness / pixelCount;
        console.info(`平均亮度: ${averageBrightness.toFixed(2)}`);
        return averageBrightness;
      } finally {
        // 确保释放PixelMap内存
        await pixelMap.release();
      }
    } finally {
      // 确保释放ImageSource内存
      await imageSource.release();
    }
  }

  /**
   * 提取图片配色方案：下采样解码后交给 ThemeColorExtractor 做颜色量化与选色
   * @param filePath 图片完整路径
   * @returns 配色方案（主色与6个语义色），失败时抛出异常
   */
  async extractThemePalette(filePath: string): Promise<ThemePalette> {
    const imageSource: image.ImageSource = image.createImageSource(filePath);
    try {
      // 下采样解码，配色统计无需原图分辨率，显著减少内存占用
      const decodingOptions: image.DecodingOptions = {
        desiredSize: { width: 128, height: 128 },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      };
      const pixelMap: image.PixelMap = await imageSource.createPixelMap(decodingOptions);
      try {
        const imageInfo: image.ImageInfo = await pixelMap.getImageInfo();
        const width: number = imageInfo.size.width;
        const height: number = imageInfo.size.height;
        const buffer: ArrayBuffer = new ArrayBuffer(width * height * 4);
        const area: image.PositionArea = {
          pixels: buffer,
          offset: 0,
          stride: width * 4, // 每行字节数
          region: { size: { width: width, height: height }, x: 0, y: 0 }
        };
        // readPixels对非YUV格式按BGRA_8888存入，每像素4字节
        await pixelMap.readPixels(area);
        return extractPalette(new Uint8Array(buffer), width * height);
      } finally {
        await pixelMap.release();
      }
    } finally {
      await imageSource.release();
    }
  }

  /**
   * 确认应用自定义取色，写入 customPreset 后刷新界面
   * @param colors 确认后的配色
   */
  applyCustomPreset(colors: iPresetColor) {
    customPreset.accentColor = colors.accentColor;
    customPreset.darkAccentTextColor = colors.darkAccentTextColor;
    customPreset.lightBgColor = colors.lightBgColor;
    customPreset.darkBgColor = colors.darkBgColor;
  }

  /**
   * 从持久化设置恢复自定义取色主题项：应用初始化时调用，
   * 保证自定义项与最后一次应用的取色一致
   */
  restoreCustomPreset() {
    const accent: string = UnifiedPreferences.getSync('CustomThemeAccent', '');
    if (accent === '') {
      this.applyCustomPreset(CUSTOM_PRESET_DEFAULT);
      return;
    }
    // 旧版本只持久化主色，深浅背景按HSL派生；新版本直接恢复提取时的配色
    const rgb: number[] = hexToRgb(accent);
    const lightBg: string = UnifiedPreferences.getSync('CustomThemeLightBg', '');
    const darkBg: string = UnifiedPreferences.getSync('CustomThemeDarkBg', '');
    customPreset.accentColor = accent;
    customPreset.darkAccentTextColor = UnifiedPreferences.getSync('CustomThemeDarkAccentText', '') ||
      deriveDarkAccentTextColor(accent);
    customPreset.lightBgColor = lightBg !== '' ? lightBg : deriveLightBgColor(rgb[0], rgb[1], rgb[2]);
    customPreset.darkBgColor = darkBg !== '' ? darkBg : deriveDarkBgColor(rgb[0], rgb[1], rgb[2]);
  }
}

export default new BackgroundImage();
