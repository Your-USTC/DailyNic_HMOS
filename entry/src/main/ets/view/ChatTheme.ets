import BackgroundImage, { presetColor, resolveAccentForegroundColor } from '../utils/BgImageManager';

export function chatAccent(): string {
  return (presetColor[BackgroundImage.themeColor] ?? presetColor[0]).accentColor;
}

function linear(channel: number): number {
  const value = channel / 255;
  return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}

// Choose the higher-contrast foreground, including for colors sampled from wallpaper.
export function onChatAccent(): string {
  const rgb = parseInt(chatAccent().slice(1), 16);
  const luminance = 0.2126 * linear(rgb >> 16) + 0.7152 * linear((rgb >> 8) & 255) + 0.0722 * linear(rgb & 255);
  return luminance > 0.179 ? '#000000' : '#ffffff';
}

export function chatInk(dark: boolean = BackgroundImage.darkMode): string {
  return resolveAccentForegroundColor(presetColor[BackgroundImage.themeColor] ?? presetColor[0], dark);
}

@Builder
export function ChatActiveBadge() {
  Text('在用')
    .fontSize(13)
    .fontColor(chatInk())
    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
    .borderRadius(12)
    .backgroundColor('#29' + chatAccent().slice(1))
}
