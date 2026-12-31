import { MultiLink } from '../constants/Links';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';

@Builder
export function FunctionIcon(link: MultiLink, size: number) {
  if (BackgroundImage.themeIcons && link.themeIcon !== undefined) {
    Image(link.themeIcon)
      .fillColor((presetColor[BackgroundImage.themeColor] ?? presetColor[0]).accentColor)
      .width(size)
      .height(size)
      .objectFit(ImageFit.Contain)
      .draggable(false)
  } else {
    Image(link.icon)
      .width(size)
      .height(size)
      .objectFit(ImageFit.Contain)
      .draggable(false)
  }
}
