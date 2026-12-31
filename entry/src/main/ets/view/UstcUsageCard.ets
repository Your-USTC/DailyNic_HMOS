import { chatAccent } from './ChatTheme';
import BackgroundImage from '../utils/BgImageManager';
import { resetTimeLabel, UstcKeyUsage, yuanLabel } from '../utils/UstcPlatform';

export interface UstcUsageCardParams {
  usage?: UstcKeyUsage;
  loading: boolean;
  error: string;
  onRefresh: () => void;
}

function remainingLabel(usage: UstcKeyUsage): string {
  if (usage.maxBudget === null) return '未设日额度';
  return yuanLabel(usage.maxBudget - usage.spend) + '（日额度 ' + yuanLabel(usage.maxBudget) + '）';
}

function limitLabel(usage: UstcKeyUsage): string {
  if (usage.blocked) return '已停用';
  const parts: string[] = [];
  if (usage.rpmLimit !== null) parts.push('每分钟 ' + usage.rpmLimit + ' 次');
  if (usage.maxParallelRequests !== null) parts.push('最多 ' + usage.maxParallelRequests + ' 个并发');
  return parts.length ? '（正常）' + parts.join('，') : '正常';
}

@Builder
function usageRow(label: string, value: string) {
  Row({ space: 12 }) {
    Text(label).fontSize(14).fontColor($r('app.color.transparent_text'))
    Text(value).fontSize(14).fontColor($r('app.color.normal_text')).layoutWeight(1).textAlign(TextAlign.End)
  }
  .width('100%')
}

@Builder
export function UstcUsageCard(params: UstcUsageCardParams) {
  Column({ space: 8 }) {
    Row() {
      Column() {
        Text('用量详情').fontSize(17).fontWeight(FontWeight.Medium).width('100%')
        Text('学校提供的额度仅供展示，实际免费使用').fontSize(12).width('100%')
      }.layoutWeight(1)
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.refresh')).width(20).height(20).draggable(false)
      }
      .width(36)
      .height(36)
      .enabled(!params.loading)
      .accessibilityText('刷新用量')
      .onClick(() => params.onRefresh())
    }
    .width('100%')
    if (params.loading) {
      Row({ space: 8 }) {
        LoadingProgress().width(20).height(20).color(chatAccent())
        Text('正在查询…').fontSize(14)
      }
      .width('100%')
    } else if (params.error) {
      Text(params.error).fontSize(14).fontColor($r('app.color.red'))
    } else if (params.usage) {
      usageRow('花费额度', yuanLabel(params.usage.spend))
      usageRow('额度剩余', remainingLabel(params.usage))
      usageRow('重置时间', resetTimeLabel(params.usage.resetAt) || '—')
      usageRow('限流状态', limitLabel(params.usage))
    }
  }
  .alignItems(HorizontalAlign.Start)
  .width('100%')
  .padding(14)
  .borderRadius(20)
  .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : Color.Transparent)
  .backgroundBlurStyle(BackgroundImage.blurLevel)
  .clip(true)
}
