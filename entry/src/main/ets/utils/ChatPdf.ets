import { taskpool, util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { pdfService } from '@kit.PDFKit';
import { pdfPath } from './ChatFiles';
import type { ReadResult } from '../ai_tools/ReadTool';

@Concurrent
async function renderPage(path: string, number: number, visual: boolean): Promise<ReadResult> {
  const document = new pdfService.PdfDocument();
  if (document.loadDocument(path) !== pdfService.ParseResult.PARSE_SUCCESS) {
    return { text: '无法打开 PDF，请检查文件是否加密或损坏' };
  }
  try {
    const count = document.getPageCount();
    if (number > count) return { text: '页码超出范围，共 ' + count + ' 页' };
    const page = document.getPage(number - 1);
    try {
      const label = '第 ' + number + ' 页，共 ' + count + ' 页';
      if (!visual) {
        const content = page.getTextContent().trim();
        if (content.length > 32000) return { text: label + '，文字过多，请切换多模态模型' };
        return { text: label + '\n' + (content || '无可提取文字，请切换多模态模型查看页面图片') };
      }
      const width = page.getWidth();
      const height = page.getHeight();
      const scale = 1600 / Math.max(width, height);
      const matrix = new pdfService.PdfMatrix();
      matrix.x = 0;
      matrix.y = 0;
      matrix.rotate = 0;
      matrix.width = Math.max(1, Math.round(width * scale));
      matrix.height = Math.max(1, Math.round(height * scale));
      const pixels = page.getAreaPixelMap(matrix, matrix.width, matrix.height, false, true);
      const packer = image.createImagePacker();
      try {
        const bytes = await packer.packToData(pixels, { format: 'image/jpeg', quality: 86 });
        const data = await new util.Base64Helper().encodeToString(new Uint8Array(bytes));
        return { text: label, images: ['data:image/jpeg;base64,' + data] };
      } finally {
        await packer.release();
        await pixels.release();
      }
    } finally {
      page.release();
    }
  } finally {
    document.releaseDocument();
  }
}

export async function readPdfPage(id: string, page: number, visual: boolean): Promise<ReadResult> {
  return await taskpool.execute(renderPage, pdfPath(id), page, visual) as ReadResult;
}
