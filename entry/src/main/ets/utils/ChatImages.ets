import { util } from '@kit.ArkTS';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { hostContext } from '../constants/BasicConstants';

export interface ChatImage {
  id: string;
  thumbnail: string;
}

export const IMAGE_LIMIT = 4;
const JPEG = 'data:image/jpeg;base64,';

function path(id: string): string {
  if (!/^[a-f0-9-]{36}$/i.test(id)) throw new Error('图片标识无效');
  return hostContext().filesDir + '/chat-' + id + '.jpg';
}

export function imageUri(item: ChatImage): string {
  return fileUri.getUriFromPath(path(item.id));
}

export function discardImages(items: ChatImage[]): void {
  for (const item of items) fileIo.unlink(path(item.id)).catch(() => {});
}

async function prepareImage(uri: string): Promise<ChatImage> {
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  const id = util.generateRandomUUID();
  let source: image.ImageSource | undefined;
  let pixels: image.PixelMap | undefined;
  let packer: image.ImagePacker | undefined;
  try {
    source = image.createImageSource(file.fd);
    const size = (await source.getImageInfo()).size;
    const ratio = Math.min(1, 1600 / Math.max(size.width, size.height));
    const width = Math.max(1, Math.round(size.width * ratio));
    const height = Math.max(1, Math.round(size.height * ratio));
    pixels = await source.createPixelMap({ editable: true, desiredSize: { width, height } });
    packer = image.createImagePacker();
    const bytes = await packer.packToData(pixels, { format: 'image/jpeg', quality: 86 });
    const scale = Math.min(1, 160 / Math.max(width, height));
    if (scale < 1) await pixels.scale(scale, scale);
    const thumb = await packer.packToData(pixels, { format: 'image/jpeg', quality: 75 });
    const thumbnail = JPEG + await new util.Base64Helper().encodeToString(new Uint8Array(thumb));
    const out = await fileIo.open(path(id), fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
    try {
      if (await fileIo.write(out.fd, bytes) !== bytes.byteLength) throw new Error('图片保存失败');
    } finally {
      await fileIo.close(out);
    }
    return { id, thumbnail };
  } catch (error) {
    await fileIo.unlink(path(id)).catch(() => {});
    throw error as Error;
  } finally {
    await packer?.release();
    await pixels?.release();
    await source?.release();
    await fileIo.close(file);
  }
}

export async function pickImages(count: number): Promise<ChatImage[]> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = count;
  options.isPhotoTakingSupported = true;
  const result = await new photoAccessHelper.PhotoViewPicker().select(options);
  return importImages(result.photoUris);
}

export async function importImages(uris: string[]): Promise<ChatImage[]> {
  const items: ChatImage[] = [];
  try {
    for (const uri of uris) items.push(await prepareImage(uri));
    return items;
  } catch (error) {
    discardImages(items);
    throw error as Error;
  }
}

export async function imageUrls(items: ChatImage[]): Promise<string[]> {
  const urls: string[] = [];
  try {
    for (const item of items) {
      const file = await fileIo.open(path(item.id), fileIo.OpenMode.READ_ONLY);
      try {
        const bytes = new ArrayBuffer((await fileIo.stat(file.fd)).size);
        if (await fileIo.read(file.fd, bytes) !== bytes.byteLength) throw new Error('读取不完整');
        urls.push(JPEG + await new util.Base64Helper().encodeToString(new Uint8Array(bytes)));
      } finally {
        await fileIo.close(file);
      }
    }
  } catch {
    throw new Error('无法读取图片，请重新选择图片或缩短上下文');
  }
  return urls;
}
