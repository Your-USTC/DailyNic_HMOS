import { chatInk } from '../view/ChatTheme';
import { fileIo } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { FormulaKey, FormulaSection } from './ChatFormula';

interface IconCache {
  signature: string;
  images: string[];
}

function valid(images: string[], count: number): boolean {
  return Array.isArray(images) && images.length === count &&
    images.every((src: string) => src.startsWith('data:image/png;base64,iVBOR'));
}

// Use the same local KaTeX fonts as the preview. Only built-in TeX enters this cache.
export async function formulaIcons(context: Context, web: webview.WebviewController, section: FormulaSection,
  id: number, cancelled: () => boolean): Promise<string[]> {
  const dark = (context.resourceManager.getColorSync($r('app.color.normal_text').id) & 0xffffff) > 0x808080;
  const path = context.cacheDir + '/formula-' + section.title + (dark ? '-dark' : '-light') + '.json';
  const templates = JSON.stringify(section.keys.map((key: FormulaKey) => key.tex));
  const accent = chatInk(dark);
  const signature = 'v2:' + accent + ':' + section.columns + ':' + templates;
  try {
    const saved = JSON.parse(await fileIo.readText(path)) as IconCache;
    if (saved.signature === signature && valid(saved.images, section.keys.length)) return saved.images;
  } catch {
    // First use, evicted cache or interrupted write.
  }
  if (cancelled()) return [];
  await web.runJavaScript(`void window.prepareFormulaIcons(${id},${templates},${dark},${section.columns},${JSON.stringify(accent)})`);
  for (let attempt = 0; attempt < 50; attempt++) {
    if (cancelled()) return [];
    const raw = await web.runJavaScript(`JSON.stringify(window.readFormulaIcons(${id}))`);
    const json = raw.startsWith('"') ? JSON.parse(raw) as string : raw;
    if (json !== 'null') {
      const images = JSON.parse(json) as string[];
      if (!valid(images, section.keys.length)) return [];
      const cache: IconCache = { signature, images };
      try {
        const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
        try {
          await fileIo.write(file.fd, JSON.stringify(cache));
        } finally {
          await fileIo.close(file);
        }
      } catch {
        // The rendered images can still be used when storage is full.
      }
      return images;
    }
    await new Promise<void>((resolve) => setTimeout(resolve, 60));
  }
  return [];
}
