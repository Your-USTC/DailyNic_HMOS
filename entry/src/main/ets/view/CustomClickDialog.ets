
import { customizeClick, gIndex_to_pic, getClickCount } from '../utils/FunctionOrder';
import { LINK, MultiLink } from '../constants/Links';
import { refreshFunc, mostUsedFunc } from '../utils/FunctionOrder';
import { presetColor } from '../utils/BgImageManager';
import BackgroundImage from '../utils/BgImageManager';

@CustomDialog
export default struct CustomClick {
  dialogController: CustomDialogController;
  gridIndex: number = 0;
  index: number = 0;
  clickTimes: number = 0;
  private inputNum: string = '';
  @Link copyMostUsedFunc: MultiLink[];

  build() {
    Column() {
      Row({ space: 5 }) {
        Image(gIndex_to_pic(this.gridIndex, this.index))
          .height(30)
          .width(30)

        Text(LINK[this.gridIndex].set[this.index].title)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .maxLines(1)
          .constraintSize({ maxWidth: '50%' })
          .textOverflow({ overflow: TextOverflow.Ellipsis });

        TextInput({ placeholder: this.clickTimes.toString() })
          .layoutWeight(1)
          .textAlign(TextAlign.End)
          .backgroundColor(Color.Transparent)
          .type(InputType.Number)
          .selectAll(true)
          .padding({ left: 0, right: 4, top: 0, bottom: 0 })
          .borderRadius(0)
          .selectionMenuHidden(true)
          .maxLength(10)
          .onChange((value: string) => this.inputNum = value)
        Text('次')
      }
      .width('97%')
      .margin({ bottom: 5 })

      Text($r('app.string.custom_click_into_s', LINK[this.gridIndex].set[this.index].title))
        .width('90%')
        .wordBreak(WordBreak.BREAK_ALL)

      Row() {
        Button($r('app.string.cancel'))
          .buttonStyle(ButtonStyleMode.TEXTUAL)
          .width('50%')
          .onClick(() => this.dialogController.close())
          .fontColor(presetColor[BackgroundImage.themeColor].accentColor)

        Button($r('app.string.ok'))
          .buttonStyle(ButtonStyleMode.EMPHASIZED)
          .width('50%')
          .backgroundColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onClick(() => {
            if (this.inputNum !== '') {
              let v = Number(this.inputNum);
              if (Number.isFinite(v)) {
                if (v > 2147483647) v = 2147483647; // TextInput InputType.Number 保证是非负整数
                customizeClick(this.gridIndex, this.index, v);
                refreshFunc(); // 刷新点击次数显示
                this.copyMostUsedFunc = mostUsedFunc;
              }
            }
            this.dialogController.close();
          })
      }
      .margin({ top: 5 })
    }
    .width('100%')
    .padding(16)
  }
}