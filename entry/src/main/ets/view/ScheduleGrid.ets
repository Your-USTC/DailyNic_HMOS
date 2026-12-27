import * as ScheduleSources from '../constants/ScheduleSources';
import * as tools from '../utils/tools';
import UnifiedPreferences, { millisecondsPerWeek } from '../utils/UnifyPreference';
import BackgroundImage from '../utils/BgImageManager';
import { ScheduleHint } from './ScheduleHint';

const criticalHeight: number = 32; // 紧凑模式临界值(vp)
const classAndTeacher: number = 22; // 教室和教师占用高度
const font13fpHeight: number = 16; // 包括行间距

@Component
export default struct ScheduleGrid {
  @Link lessons: ScheduleSources.classAttribute[];
  @Prop @Watch('updateTimeLine') weekStart: number;
  @Link showPinchHint: boolean;
  onNextHint: () => void = () => {};
  onEdit: (lesson: ScheduleSources.classAttribute) => void = () => {};

  private initGridHeight: number = 0;
  private gridMinHeight: number = 0;
  @Link gridHeight: number;
  @State hideTime: boolean = false;
  @State showTimeLine: boolean = false; // 是否显示当前时刻线
  @State timeLineFraction: number = 0; // 当前时刻在课表纵向上的位置（0~1）
  @State timeLineLeftPercent: number = 12.5; // 时刻线左端位置，即今天所在列
  private timeLineTimer: number = -1;

  aboutToAppear(): void {
    this.updateTimeLine();
    this.timeLineTimer = setInterval(() => this.updateTimeLine(), 60000); // 每60秒刷新一次
  }

  aboutToDisappear(): void {
    if (this.timeLineTimer !== -1) {
      clearInterval(this.timeLineTimer);
      this.timeLineTimer = -1;
    }
  }

  /**
   * 当前时刻线：仅在显示的周包含今天、且时间处于第一节课到最后一节课之间时显示。
   * 时刻线只覆盖今天所在的列，节内按时间线性插值，课间吸附到两节课的分界处。
   */
  updateTimeLine(): void {
    const now: Date = new Date();
    const nowStamp: number = now.getTime();
    const dayStamp: number = nowStamp - now.setHours(0, 0, 0, 0);
    if (nowStamp < this.weekStart || nowStamp >= this.weekStart + millisecondsPerWeek
      || dayStamp < ScheduleSources.commonClassStamp[1][0] || dayStamp >= ScheduleSources.commonClassStamp[13][1]) {
      this.showTimeLine = false;
      return;
    }
    let period: number = 13;
    let fraction: number = 1;
    for (let i = 1; i <= 13; i++) {
      if (dayStamp < ScheduleSources.commonClassStamp[i][1]) {
        period = i;
        fraction = dayStamp < ScheduleSources.commonClassStamp[i][0] ? 0 :
          (dayStamp - ScheduleSources.commonClassStamp[i][0]) / (ScheduleSources.commonClassStamp[i][1] - ScheduleSources.commonClassStamp[i][0]);
        break;
      }
    }
    this.showTimeLine = true;
    this.timeLineFraction = (period - 1 + fraction) / 13;
    this.timeLineLeftPercent = (now.getDay() + 1) * 12.5;
  }

  private titleLines(periods: number): number {
    const lines = Math.max(1, (this.gridHeight / 13 - classAndTeacher) / font13fpHeight);
    return Math.floor(lines * periods);
  }

  @Builder pinchHintPopup() {
    ScheduleHint($r('app.string.pinch_to_scale'), $r('app.string.next_hint'), () => {
      this.showPinchHint = false;
      this.onNextHint();
    })
  }

  @Builder dayPart(label: Resource, periods: number, first: boolean = false) {
    Text(label)
      .fontWeight(FontWeight.Bold)
      .fontSize(14)
      .layoutWeight(periods)
      .width('100%')
      .textAlign(TextAlign.Center)
      .border({
        width: { top: first ? 0 : 0.6, right: 0.6 },
        color: $r('app.color.grid_border')
      })
  }

  @Builder timeColumn() {
    GridItem({ style: GridItemStyle.NONE }) {
      Row() {
        Column() {
          this.dayPart($r('app.string.morning'), 5, true)
          this.dayPart($r('app.string.afternoon'), 5)
          this.dayPart($r('app.string.evening'), 3)
        }
        .layoutWeight(1)

        Column() {
          ForEach(tools.getContArray([[1, 13]]), (item: number) => {
            Column() {
              Text(ScheduleSources.commonClassTime[item][0])
                .fontSize('8fp')
                .visibility(this.hideTime ? Visibility.None : Visibility.Visible)

              Text(item.toString())
                .fontWeight(FontWeight.Bold)
                .fontSize(14)
                .align(Alignment.Center)

              Text(ScheduleSources.commonClassTime[item][1])
                .fontSize('8fp')
                .visibility(this.hideTime ? Visibility.None : Visibility.Visible)
            }
            .clip(true)
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.SpaceBetween)
            .padding({ top: 2, bottom: 2 })
            .border({
              width: { top: item === 1 ? 0 : 0.6, right: 0.6 },
              color: $r('app.color.grid_border')
            })
            .onSizeChange((_oldValue: SizeOptions, newValue: SizeOptions) => {
              if (item === 1) {
                this.hideTime = tools.LengthToNumber(newValue.height, 100) < criticalHeight + 6;
              }
            })
          })
        }
        .layoutWeight(1)
      }
    }
    .rowStart(0)
    .rowEnd(12)
    .columnStart(0)
    .columnEnd(0)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.grid_background') : undefined)
  }

  @Builder emptyWeek() {
    GridItem({ style: GridItemStyle.NONE }) {
      Column() {
        Image($r('app.media.no_course_this_week'))
          .height(128)
          .width(128)
          .draggable(false)
        Text($r('app.string.no_class_this_week')).fontSize(18).textAlign(TextAlign.Center)
      }
      .backgroundBlurStyle(BackgroundImage.blurLevel)
      .backgroundColor(BackgroundImage.blurLevel === undefined ? $r('app.color.normal_background') : undefined)
      .padding({
        top: 5,
        left: 10,
        right: 10,
        bottom: 10
      })
      .borderRadius(12);
    }
    .rowStart(0)
    .rowEnd(10)
    .columnStart(1)
    .columnEnd(7);
  }

  @Builder courseItem(lesson: ScheduleSources.classAttribute) {
    GridItem({ style: GridItemStyle.PLAIN }) {
      Column() {
        Text(lesson.name)
          .fontColor('#000000')
          .fontWeight(FontWeight.Bold)
          .fontSize(13)
          .maxLines(this.titleLines(lesson.timeSpan.length))
          .textOverflow({
            overflow: (this.titleLines(lesson.timeSpan.length) === 1 ? TextOverflow.MARQUEE : TextOverflow.Ellipsis)
          })

        Text(lesson.location + '\n' + lesson.teacher)
          .fontColor('#000000')
          .fontSize(9)
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    }
    .clip(true)
    .onClick(() => this.onEdit(lesson))
    .rowStart(lesson.timeSpan[0] - 1)
    .rowEnd(lesson.timeSpan[lesson.timeSpan.length - 1] - 1)
    .columnStart(lesson.dayOfWeek + 1)
    .columnEnd(lesson.dayOfWeek + 1)
    .padding(2)
    .backgroundColor(lesson.color)
    .border({
      width: 0.6,
      color: $r('app.color.grid_border')
    });
  }

  @Builder timeLine() {
    Stack() {
      Row()
        .width('100%')
        .height(2)
        .backgroundColor($r('sys.color.ohos_id_color_badge_red'))

      Row() {
        Polygon({ width: 6, height: 10 })
          .points([[0, 0], [0, 10], [6, 5]])
          .fill($r('sys.color.ohos_id_color_badge_red'))
          .stroke($r('sys.color.ohos_id_color_badge_red'))

        Polygon({ width: 6, height: 10 })
          .points([[6, 0], [6, 10], [0, 5]])
          .fill($r('sys.color.ohos_id_color_badge_red'))
          .stroke($r('sys.color.ohos_id_color_badge_red'))
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .alignContent(Alignment.Center)
    .width('12.5%')
    .height(10)
    .margin({ left: this.timeLineLeftPercent + '%' })
    .offset({ y: this.timeLineFraction * this.gridHeight - 5 })
  }

  build() {
    Scroll() {
      Stack({ alignContent: Alignment.TopStart }) {
        Grid() {
          this.timeColumn()
          if (this.lessons.length === 0) {
            this.emptyWeek()
          } else {
            ForEach(this.lessons, (lesson: ScheduleSources.classAttribute) => {
              this.courseItem(lesson)
            })
          }
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr') // 8 列
        .rowsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr') // 13 行
        .height(this.gridHeight)
        .bindPopup(this.showPinchHint, {
          builder: this.pinchHintPopup(),
          placement: Placement.LeftTop,
          width: 300,
          onStateChange: (status) => {
            if (!status.isVisible) {
              this.showPinchHint = false;
            }
          }
        })

        if (this.showTimeLine) {
          this.timeLine()
        }
      }
    }
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    .layoutWeight(1)
    .align(Alignment.Top)
    .onSizeChange((_oldValue: SizeOptions, newValue: SizeOptions) => {
      this.gridMinHeight = Math.max(208, tools.LengthToNumber(newValue.height, 1000) >> 1);
      this.gridHeight = Math.max(this.gridHeight, this.gridMinHeight);
    })
    .gesture(PinchGesture({ fingers: 2 })
      .onActionStart(() => this.initGridHeight = this.gridHeight)
      .onActionUpdate((event: GestureEvent) => {
        const height = event.scale * this.initGridHeight;
        if (height > this.gridMinHeight && height < 2600) {
          this.gridHeight = height;
        }
      })
      .onActionEnd(() => UnifiedPreferences.putSync('GridHeight', this.gridHeight))
    )
  }
}
