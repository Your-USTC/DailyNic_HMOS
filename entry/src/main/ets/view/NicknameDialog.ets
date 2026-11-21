import UnifiedPreferences, { NICKNAME_KEY } from '../utils/UnifyPreference';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';

@CustomDialog
export default struct NicknameDialog {
  controller: CustomDialogController;
  @Consume nickname: string;
  private input: string = '';

  aboutToAppear(): void {
    this.input = this.nickname;
  }

  private save(): void {
    const value = this.input.trim();
    if (value === '') {
      UnifiedPreferences.deleteSync(NICKNAME_KEY);
    } else {
      UnifiedPreferences.putSync(NICKNAME_KEY, value);
    }
    this.nickname = value;
    this.controller.close();
  }

  build() {
    Column() {
      Text($r('app.string.set_nickname_title'))
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .width('100%')
        .margin({ bottom: 12 })

      TextInput({ text: this.input, placeholder: $r('app.string.nickname_input_hint') })
        .maxLength(12)
        .onChange((value: string) => {
          this.input = value;
        })
        .margin({ bottom: 16 })

      Row() {
        Button($r('app.string.cancel'))
          .buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onClick(() => this.controller.close())
          .layoutWeight(1)

        Button($r('app.string.ok'))
          .backgroundColor(presetColor[BackgroundImage.themeColor].accentColor)
          .onClick(() => this.save())
          .layoutWeight(1)
      }
      .margin({ top: 15 })
    }
    .padding(16)
    .width('100%')
  }
}