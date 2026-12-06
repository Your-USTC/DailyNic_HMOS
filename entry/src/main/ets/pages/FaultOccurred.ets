import UnifiedPreferences from '../utils/UnifyPreference';
import { common } from '@kit.AbilityKit';
import { WantAbility } from '../utils/WantAbility';
import { DATA_MODULES, DataModuleHandler } from '../utils/DataModules';
import { ArchiveOutcome, ArchiveStatus, exportArchive, importArchive } from '../utils/DataArchive';

@Entry
@Component
struct FaultOccurred {
  @State busy: boolean = false;

  private hostContext(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private confirmClear(module: DataModuleHandler): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.delete'),
      message: $r('app.string.delete_module_or_not', module.label),
      autoCancel: true,
      primaryButton: {
        value: $r('app.string.cancel'),
        action: () => {
        }
      },
      secondaryButton: {
        value: $r('app.string.delete'),
        fontColor: $r('app.color.red'),
        action: () => {
          module.clear();
          this.getUIContext().getPromptAction().showToast({ message: $r('app.string.clear_success') });
        }
      }
    });
  }

  private showOutcome(outcome: ArchiveOutcome, successMessage: ResourceStr): void {
    if (outcome.status === ArchiveStatus.Success) {
      this.getUIContext().getPromptAction().showToast({ message: successMessage });
    } else if (outcome.status === ArchiveStatus.Failed) {
      this.getUIContext().showAlertDialog({
        title: $r('app.string.data_archive_failed'),
        message: outcome.detail !== '' ? outcome.detail : $r('app.string.data_archive_unknown_error'),
        confirm: {
          value: $r('app.string.ok'),
          action: () => {
          }
        }
      });
    }
  }

  private async runExport(modules: DataModuleHandler[]): Promise<void> {
    this.busy = true;
    const outcome = await exportArchive(this.hostContext(), modules);
    this.busy = false;
    this.showOutcome(outcome, $r('app.string.export_success'));
  }

  private async runImport(modules?: DataModuleHandler[]): Promise<void> {
    this.busy = true;
    const outcome = await importArchive(this.hostContext(), modules);
    this.busy = false;
    this.showOutcome(outcome, $r('app.string.import_success'));
  }

  build() {
    Scroll() {
      Column() {
        Image($r('app.media.fault_occurred'))
          .height(180)
          .draggable(false)
        Text($r('app.string.runtime_error'))
          .fontColor($r('app.color.normal_text'))
          .fontSize(18)
          .margin({ bottom: 10 })
          .fontWeight(FontWeight.Bold)
          .textAlign(TextAlign.Center);
        Text($r('app.string.dangerous_behavior'))
          .fontSize(24)
          .fontWeight(FontWeight.Bolder)
          .fontColor($r('app.color.red'));
        Column({ space: 8 }) {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
            ForEach(DATA_MODULES, (module: DataModuleHandler) => {
              Button(module.label)
                .backgroundColor($r('app.color.red'))
                .margin(4)
                .enabled(!this.busy)
                .onClick(() => this.confirmClear(module));
            }, (module: DataModuleHandler) => module.key)
          }
          .width('100%')
        }
        .width(240)
        .borderStyle(BorderStyle.Solid)
        .borderWidth(2)
        .borderColor($r('app.color.red'))
        .padding({ top: 10, bottom: 10, left: 10, right: 10 });

        Text($r('app.string.data_archive_hint'))
          .width('100%')
          .margin({ top: 10 })
          .textAlign(TextAlign.Center);

        Column({ space: 8 }) {
          ForEach(DATA_MODULES, (module: DataModuleHandler) => {
            Row({ space: 8 }) {
              Text(module.label)
                .layoutWeight(1);
              Button($r('app.string.import_data'))
                .buttonStyle(ButtonStyleMode.NORMAL)
                .enabled(!this.busy)
                .onClick(() => this.runImport([module]));
              Button($r('app.string.export_data'))
                .buttonStyle(ButtonStyleMode.NORMAL)
                .enabled(!this.busy)
                .onClick(() => this.runExport([module]));
            }
            .width('100%');
          }, (module: DataModuleHandler) => module.key)
          Row({ space: 8 }) {
            Button($r('app.string.import_all_data'))
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => {
                this.runImport();
              });
            Button($r('app.string.export_all_data'))
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => this.runExport(DATA_MODULES));
          }
          .width('100%');

          Row({ space: 8 }) {
            Button($r('app.string.normal_restart'))
              .layoutWeight(1)
              .onClick(() => {
                UnifiedPreferences.putSync('RecoveryMode', false);
                UnifiedPreferences.putSync('FaultOccurred', false);
                WantAbility.restart(this.hostContext());
              })
            Button($r('app.string.contact_developer'))
              .layoutWeight(1)
              .buttonStyle(ButtonStyleMode.NORMAL)
              .onClick(() => WantAbility.openGitHub(this.hostContext()))
          }
          .width('100%')
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxWidth: 400 })
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 10, right: 10 })
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
  }
}
