/**
 * 图片配色提取，思路照搬 AndroidX Palette：
 * 1) 像素按 5-5-5 量化进 32³ 直方图
 * 2) 中位切分：反复切分体积最大的色盒的最长轴，直到色盒数达到 MAX_COLORS
 * 3) 剔除接近纯黑/纯白的色簇，再按 HSL 目标值打分选出 6 个语义色与主色
 */

export interface PaletteSwatch {
  /** 0xRRGGBB */
  rgb: number;
  /** 色簇内的像素数 */
  population: number;
  /** [h, s, l]，分量取值均为 0-1 */
  hsl: number[];
}

export interface ThemePalette {
  /** 量化得到并通过过滤的全部色簇 */
  swatches: PaletteSwatch[];
  /** 像素占比最大的色簇 */
  dominant: PaletteSwatch;
  vibrant?: PaletteSwatch;
  lightVibrant?: PaletteSwatch;
  darkVibrant?: PaletteSwatch;
  muted?: PaletteSwatch;
  lightMuted?: PaletteSwatch;
  darkMuted?: PaletteSwatch;
}

// 色簇数上限，与 AndroidX Palette 的 ColorCutQuantizer.MAX_COLORS 一致
const MAX_COLORS: number = 16;
const HISTOGRAM_SIZE: number = 32768; // 32 * 32 * 32
const BLACK_MAX_LIGHTNESS: number = 0.05;
const WHITE_MIN_LIGHTNESS: number = 0.95;

class Histogram {
  counts: Int32Array = new Int32Array(HISTOGRAM_SIZE);
  sumR: Int32Array = new Int32Array(HISTOGRAM_SIZE);
  sumG: Int32Array = new Int32Array(HISTOGRAM_SIZE);
  sumB: Int32Array = new Int32Array(HISTOGRAM_SIZE);
}

class ColorBox {
  rMin: number;
  rMax: number;
  gMin: number;
  gMax: number;
  bMin: number;
  bMax: number;
  count: number = 0;
  sumR: number = 0;
  sumG: number = 0;
  sumB: number = 0;

  constructor(rMin: number, rMax: number, gMin: number, gMax: number, bMin: number, bMax: number) {
    this.rMin = rMin;
    this.rMax = rMax;
    this.gMin = gMin;
    this.gMax = gMax;
    this.bMin = bMin;
    this.bMax = bMax;
  }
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
 * 统计直方图。像素缓冲区为 BGRA_8888（PixelMap.readPixels 对非 YUV 格式的固定输出）
 * @param pixels 像素缓冲区，每像素 4 字节
 * @param pixelCount 像素数
 */
function buildHistogram(pixels: Uint8Array, pixelCount: number): Histogram {
  const histogram: Histogram = new Histogram();
  for (let i: number = 0; i < pixelCount; i++) {
    const base: number = i * 4;
    const b: number = pixels[base];
    const g: number = pixels[base + 1];
    const r: number = pixels[base + 2];
    const index: number = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
    histogram.counts[index]++;
    histogram.sumR[index] += r;
    histogram.sumG[index] += g;
    histogram.sumB[index] += b;
  }
  return histogram;
}

/**
 * 重新统计色盒：累计像素数与通道和，并把边界收缩到实际有像素的范围，
 * 保证后续切分时两端都非空
 */
function refreshBox(box: ColorBox, histogram: Histogram): void {
  let rMin: number = 32;
  let rMax: number = -1;
  let gMin: number = 32;
  let gMax: number = -1;
  let bMin: number = 32;
  let bMax: number = -1;
  let count: number = 0;
  let sumR: number = 0;
  let sumG: number = 0;
  let sumB: number = 0;
  for (let r: number = box.rMin; r <= box.rMax; r++) {
    for (let g: number = box.gMin; g <= box.gMax; g++) {
      for (let b: number = box.bMin; b <= box.bMax; b++) {
        const index: number = (r << 10) | (g << 5) | b;
        const pixelCount: number = histogram.counts[index];
        if (pixelCount === 0)
          continue;
        count += pixelCount;
        sumR += histogram.sumR[index];
        sumG += histogram.sumG[index];
        sumB += histogram.sumB[index];
        if (r < rMin)
          rMin = r;
        if (r > rMax)
          rMax = r;
        if (g < gMin)
          gMin = g;
        if (g > gMax)
          gMax = g;
        if (b < bMin)
          bMin = b;
        if (b > bMax)
          bMax = b;
      }
    }
  }
  box.count = count;
  box.sumR = sumR;
  box.sumG = sumG;
  box.sumB = sumB;
  if (count > 0) {
    box.rMin = rMin;
    box.rMax = rMax;
    box.gMin = gMin;
    box.gMax = gMax;
    box.bMin = bMin;
    box.bMax = bMax;
  }
}

function boxVolume(box: ColorBox): number {
  return (box.rMax - box.rMin + 1) * (box.gMax - box.gMin + 1) * (box.bMax - box.bMin + 1);
}

function canSplit(box: ColorBox): boolean {
  return box.rMax > box.rMin || box.gMax > box.gMin || box.bMax > box.bMin;
}

/**
 * 沿最长轴按像素数中位点把色盒一分为二：box 收缩为低半部分，返回高半部分
 */
function splitBox(box: ColorBox, histogram: Histogram): ColorBox {
  const rWidth: number = box.rMax - box.rMin + 1;
  const gWidth: number = box.gMax - box.gMin + 1;
  const bWidth: number = box.bMax - box.bMin + 1;
  const maxWidth: number = Math.max(rWidth, gWidth, bWidth);
  let axis: number = 2;
  if (maxWidth === rWidth)
    axis = 0;
  else if (maxWidth === gWidth)
    axis = 1;

  const axisCounts: Int32Array = new Int32Array(32);
  for (let r: number = box.rMin; r <= box.rMax; r++) {
    for (let g: number = box.gMin; g <= box.gMax; g++) {
      for (let b: number = box.bMin; b <= box.bMax; b++) {
        const pixelCount: number = histogram.counts[(r << 10) | (g << 5) | b];
        if (pixelCount > 0)
          axisCounts[axis === 0 ? r : (axis === 1 ? g : b)] += pixelCount;
      }
    }
  }

  const min: number = axis === 0 ? box.rMin : (axis === 1 ? box.gMin : box.bMin);
  const max: number = axis === 0 ? box.rMax : (axis === 1 ? box.gMax : box.bMax);
  const half: number = box.count / 2;
  let cut: number = min;
  let accumulated: number = 0;
  // 切点落在 [min, max - 1]，保证高低两半都还有像素
  for (let value: number = min; value < max; value++) {
    accumulated += axisCounts[value];
    cut = value;
    if (accumulated >= half)
      break;
  }

  const upper: ColorBox = new ColorBox(box.rMin, box.rMax, box.gMin, box.gMax, box.bMin, box.bMax);
  if (axis === 0) {
    box.rMax = cut;
    upper.rMin = cut + 1;
  } else if (axis === 1) {
    box.gMax = cut;
    upper.gMin = cut + 1;
  } else {
    box.bMax = cut;
    upper.bMin = cut + 1;
  }
  refreshBox(box, histogram);
  refreshBox(upper, histogram);
  return upper;
}

function boxToSwatch(box: ColorBox): PaletteSwatch {
  const r: number = Math.round(box.sumR / box.count);
  const g: number = Math.round(box.sumG / box.count);
  const b: number = Math.round(box.sumB / box.count);
  const swatch: PaletteSwatch = {
    rgb: (r << 16) | (g << 8) | b,
    population: box.count,
    hsl: rgbToHsl(r, g, b)
  };
  return swatch;
}

/**
 * AndroidX Palette 的默认过滤器：剔除接近纯黑与纯白的色簇
 */
function isAllowed(swatch: PaletteSwatch): boolean {
  const lightness: number = swatch.hsl[2];
  return lightness > BLACK_MAX_LIGHTNESS && lightness < WHITE_MIN_LIGHTNESS;
}

/**
 * 在色簇中挑出最贴近目标明度/饱和度的一个，明度权重是饱和度的两倍
 */
function findColor(swatches: PaletteSwatch[], targetLuma: number, minLuma: number, maxLuma: number,
  targetSaturation: number, minSaturation: number, maxSaturation: number): PaletteSwatch | undefined {
  let best: PaletteSwatch | undefined = undefined;
  let bestScore: number = 0;
  for (const swatch of swatches) {
    const saturation: number = swatch.hsl[1];
    const luma: number = swatch.hsl[2];
    if (saturation < minSaturation || saturation > maxSaturation)
      continue;
    if (luma < minLuma || luma > maxLuma)
      continue;
    const score: number = (1 - Math.abs(luma - targetLuma)) * 2 + (1 - Math.abs(saturation - targetSaturation));
    if (score > bestScore) {
      bestScore = score;
      best = swatch;
    }
  }
  return best;
}

/**
 * 从像素缓冲区提取配色方案
 * @param pixels BGRA_8888 像素缓冲区，每像素 4 字节
 * @param pixelCount 像素数
 * @returns 配色方案，缓冲区为空时抛出异常
 */
export function extractPalette(pixels: Uint8Array, pixelCount: number): ThemePalette {
  if (pixelCount <= 0)
    throw new Error('No pixels to extract palette from');

  const histogram: Histogram = buildHistogram(pixels, pixelCount);
  const boxes: ColorBox[] = [new ColorBox(0, 31, 0, 31, 0, 31)];
  refreshBox(boxes[0], histogram);

  while (boxes.length < MAX_COLORS) {
    let target: number = -1;
    let maxVolume: number = -1;
    for (let i: number = 0; i < boxes.length; i++) {
      const volume: number = boxVolume(boxes[i]);
      if (canSplit(boxes[i]) && volume > maxVolume) {
        maxVolume = volume;
        target = i;
      }
    }
    if (target < 0)
      break;
    boxes.push(splitBox(boxes[target], histogram));
  }

  // 切分保证每个色盒都非空，整图只有黑白时不过滤，保证主色可用
  const quantized: PaletteSwatch[] = [];
  for (const box of boxes)
    quantized.push(boxToSwatch(box));
  let swatches: PaletteSwatch[] = quantized.filter((swatch: PaletteSwatch) => isAllowed(swatch));
  if (swatches.length === 0)
    swatches = quantized;

  let dominant: PaletteSwatch = swatches[0];
  for (const swatch of swatches) {
    if (swatch.population > dominant.population)
      dominant = swatch;
  }

  const palette: ThemePalette = { swatches: swatches, dominant: dominant };
  palette.vibrant = findColor(swatches, 0.5, 0.3, 0.7, 1, 0.35, 1);
  palette.lightVibrant = findColor(swatches, 0.74, 0.55, 1, 0.5, 0.3, 1);
  palette.darkVibrant = findColor(swatches, 0.26, 0, 0.45, 1, 0.1, 1);
  palette.muted = findColor(swatches, 0.5, 0.3, 0.7, 0.3, 0, 0.4);
  palette.lightMuted = findColor(swatches, 0.74, 0.55, 1, 0.3, 0, 0.4);
  palette.darkMuted = findColor(swatches, 0.26, 0, 0.45, 0.3, 0, 0.4);
  return palette;
}
