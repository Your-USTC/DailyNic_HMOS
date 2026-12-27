import { Popup } from '@kit.ArkUI';

@Builder
export function ScheduleHint(message: Resource, button: Resource, action: () => void) {
  Row() {
    Popup({
      icon: { image: $r('app.media.lightbulb') },
      message: { text: message },
      showClose: false,
      buttons: [{ text: button, action: action }]
    })
  }
}
