
import { webview } from '@kit.ArkWeb';
import ScheduleManager from '../utils/Classes/ScheduleManager';
import PasswordDialog from '../view/PasswordDialog';
import accountInfoProvider from '../utils/Encryption';
import BackgroundImage, { presetColor } from '../utils/BgImageManager';
import { fillInformationJS, parseJsJson, truncateString } from '../utils/tools';
import {
  courseTableImportJS, courseTableImportResultJS, examInfoQueryJS
} from '../utils/sync/extractors';
import { parsePrintData } from '../utils/sync/parsers/ScheduleParser';
import UnifiedPreferences, { PASSWORD_KEY, REMIND_KEY, UID_KEY }  from '../utils/UnifyPreference';
import { classAttribute, COVER_MODE, semesterAttribute } from '../constants/ScheduleSources';
import { ExceptionPrompt, MarginType } from '@kit.ArkUI';

interface CourseTableImportResult {
  ok: boolean;
  error: string;
  semesterName: string;
  startTime: number;
  printData: string;
}

@Builder
export function GetBuilder(name: string, param?: string[]) {
  if (param)
    Webview({ title: param[0], url: param[1] });
  else
    Webview();
}

const delay = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms));

@Entry
@Component
struct Webview {
  webviewController: webview.WebviewController = new webview.WebviewController();
  title: string = '';
  url: string = '';
  webBackPress: boolean = UnifiedPreferences.getBoolSync('webBackPress', true);
  isTimetablePage: boolean = false;
  isExamInfoPage: boolean = false;
  allowGet: boolean = false;
  importPrintData: string = '';
  startTime: number = 0;
  webAutoDarkMode: boolean = UnifiedPreferences.getBoolSync('webAutoDarkMode', true);
  @State loadingProgress: number = 0;
  haveTriedLogin: boolean = false;
  autoGetFailed: boolean = false;
  dialogController: CustomDialogController = new CustomDialogController({
    builder: PasswordDialog({
      isFromSetting: false,
      onConfirm: () => {
        this.haveTriedLogin = true;
        this.webviewController.runJavaScript(fillInformationJS);
      }
    }),
    autoCancel: false
  })


  pathStack: NavPathStack = new NavPathStack();
  @State loadError: string = '';
  @State showGetHint: boolean = true;

  private isTimetableUrl(url: string): boolean {
    return url.startsWith('https://jw.ustc.edu.cn/for-std/course-table') ||
      url.startsWith('https://jw.ustc.edu.cn/m/for-std/course-table');
  }

  /** 在页面内异步拉取 print-data，并轮询结果 */
  private async loadCourseTable(): Promise<CourseTableImportResult | null> {
    try {
      await this.webviewController.runJavaScript(courseTableImportJS);
      for (let attempt = 0; attempt < 30; attempt++) {
        const raw = await this.webviewController.runJavaScript(courseTableImportResultJS);
        const parsed = parseJsJson<CourseTableImportResult>(raw);
        if (parsed !== null) {
          return parsed;
        }
        await delay(250);
      }
    } catch (error) {
      return null;
    }
    return null;
  }

  private currentImportCourses(): classAttribute[] | null {
    try {
      return parsePrintData(this.importPrintData);
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({ message: (error as Error).message, duration: 2000 });
      return null;
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        Web({ src: 'https://id.ustc.edu.cn/cas/login?service=https://jw.ustc.edu.cn/ucas-sso/login', controller: this.webviewController })
          .javaScriptProxy({
            object: accountInfoProvider,
            name: "infoProvider",
            methodList: ["getUID", "getPassword"],
            controller: this.webviewController,
            asyncMethodList: []
          })
          .domStorageAccess(true)
          .javaScriptAccess(true)
          .width('100%')
          .height('100%')
          .darkMode(this.webAutoDarkMode ? WebDarkMode.Auto : WebDarkMode.Off)
          .forceDarkAccess(this.webAutoDarkMode)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
          .backgroundColor(BackgroundImage.blurLevel === undefined ? undefined : Color.Transparent)
          .onErrorReceive((event) => {
            // Only handle loading errors of the main framework to avoid duplicate processing of errors in sub-resources
            this.loadError = event.error.getErrorInfo();
          })
          .onProgressChange((event) => {
            this.loadingProgress = event.newProgress;
          })
          .onPageBegin(() => {
            this.loadError = '';
            const currentUrl = this.webviewController.getUrl();
            this.isTimetablePage = this.isTimetableUrl(currentUrl);
            this.isExamInfoPage = currentUrl.startsWith('https://jw.ustc.edu.cn/for-std/exam-arrange');
            if ( /*!this.isTimetablePage &&*/ currentUrl.startsWith('https://jw.ustc.edu.cn/home')) {
              this.webviewController.loadUrl(this.url);
              console.info(`${this.url}|xxx`);
            }
          })
          .onPageEnd(() => {
            if (!this.haveTriedLogin && this.webviewController.getUrl().startsWith('https://id.ustc.edu.cn/cas/login')) {
              if (!(UnifiedPreferences.hasSync(UID_KEY) && UnifiedPreferences.hasSync(PASSWORD_KEY))) {
                if (UnifiedPreferences.getBoolSync(REMIND_KEY, true))
                  this.dialogController.open();
              } else {
                this.haveTriedLogin = true;
                this.webviewController.runJavaScript(fillInformationJS, (error, result) => {
                  console.info(`自动填写uid：${UnifiedPreferences.getSync(UID_KEY)}`);
                });
              }
            }

            if (this.isTimetablePage) {
              this.loadCourseTable().then((result: CourseTableImportResult | null) => {
                if (result !== null && result.ok) {
                  this.allowGet = true;
                }
              });
            }

            if (this.isExamInfoPage) {
              this.webviewController.runJavaScript(examInfoQueryJS, (error, result) => {
                if (error) {
                  this.allowGet = true;
                  this.getUIContext().getPromptAction().showToast({ message: $r('app.string.get_exam_info_err_msg'), duration: 2000 });
                  return;
                }
                if (result === 'null') {
                  this.allowGet = true;
                  this.getUIContext().getPromptAction().showToast({ message: $r('app.string.auto_get_exam_info_fail_msg'), duration: 2000 });
                  return;
                }
                this.getUIContext().getPromptAction().showToast({ message: $r('app.string.get_exam_info_succ_msg'), duration: 2000 });
                this.pathStack.pop(result);
              })
            }
          })

        if (this.loadError !== '') {
          Column() {
            Column() {
              Image($r('app.media.thinking'))
                .layoutWeight(1)
                .objectFit(ImageFit.Contain)
                .constraintSize({ maxWidth: '60%', maxHeight: 300 })
              Text($r('app.string.network_error'))
                .fontWeight(FontWeight.Bold)
                .fontSize(30)
                .fontColor($r('app.color.red'))
              Text($r('app.string.network_error_explain', this.loadError))
                .textAlign(TextAlign.Center)
                .margin({ top: 6, bottom: 10 })
                .fontColor(this.webAutoDarkMode ? $r('app.color.normal_text') : '#000000')
              Row({ space: 6 }) {
                Button($r('app.string.back_to_last_page'))
                  .onClick(() => {
                    if (this.webviewController.accessBackward()) {
                      this.webviewController.backward();
                    } else {
                      this.webviewController.terminateRenderProcess();
                      this.pathStack.pop();
                    }
                  })
                Button($r('app.string.refresh'))
                  .onClick(() => {
                    this.webviewController.refresh();
                  })
                Button($r('app.string.close_this_hint'))
                  .onClick(() => {
                    this.loadError = '';
                    this.getUIContext().getPromptAction().showToast({ message: $r('app.string.after_close') });
                  })
              }
            }
            .padding({ left: 12, right: 12 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }

        if (this.url.startsWith('https://jw.ustc.edu.cn/for-std/course-table')) {
          ExceptionPrompt({
            options: {
              tip: $r('app.string.get_schedule_hint'),
              marginType: MarginType.DEFAULT_MARGIN,
              marginTop: 7,
              isShown: this.showGetHint,
              icon: $r('app.media.lightbulb')
            },
            onTipClick: () => this.showGetHint = false
          })
        }

        Line()
          .visibility(this.loadingProgress == 100 ? Visibility.None : Visibility.Visible)
          .width(`${this.loadingProgress}%`)
          .height(5)
          .startPoint([0, 0])
          .backgroundColor($r('app.color.pink'));
        Row({ space: 5 }) {
          LoadingProgress()
            .width(45)
            .height(45)
            .color($r('app.color.pink'));
          Text($r('app.string.loading'))
            .fontColor($r('app.color.pink'));
        }
        .padding({ left: 5, top: 5 })
        .visibility(this.loadingProgress === 100 ? Visibility.None : Visibility.Visible);
      }
      .height('100%')
      .width('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title(this.customTitle(), {
      backgroundColor: (BackgroundImage.blurLevel === undefined ? BackgroundImage.titleBackgroundColor : Color.Transparent)
    })
    .hideBackButton(true)
    .backgroundColor(Color.Transparent)
    .backgroundBlurStyle(BackgroundImage.blurLevel)
    .onReady((context: NavDestinationContext) => {
      this.pathStack = context.pathStack;
    })
    .onBackPressed(() => {
      this.webviewController.terminateRenderProcess();
      if (this.isTimetablePage) {
        this.pathStack.pop(this.selectIndex);
        return true;
      } else
        return false;
    })
  }

  @Builder customTitle() {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.close'))
          .height(22)
          .draggable(false)
      }
      .height(40)
      .width(40)
      .onClick(() => {
        this.webviewController.terminateRenderProcess();
        this.pathStack.pop(this.selectIndex);
      })

      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.refresh'))
          .height(22)
          .draggable(false)
      }
      .height(40)
      .width(40)
      .onClick(() => this.webviewController.refresh())

      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Image($r('app.media.get'))
          .height(22)
          .draggable(false)
      }
      .height(40)
      .width(40)
      .onClick(() => {
        if (!this.allowGet) {
          this.getUIContext().getPromptAction().showToast({ message: $r('app.string.do_not_worry'), duration: 1500 });
        } else if (this.isTimetablePage) {
          this.loadCourseTable().then((result: CourseTableImportResult | null) => {
            if (result === null) {
              this.getUIContext().getPromptAction().showToast({ message: '获取课表超时，请稍后重试', duration: 2000 });
              return;
            }
            if (!result.ok) {
              this.getUIContext().getPromptAction().showToast(
                { message: result.error !== '' ? result.error : '获取课表失败', duration: 2000 });
              return;
            }
            try {
              parsePrintData(result.printData);
            } catch (error) {
              this.getUIContext().getPromptAction().showToast({ message: (error as Error).message, duration: 2000 });
              return;
            }
            this.importPrintData = result.printData;
            this.startTime = result.startTime;
            this.semesterName = result.semesterName;
            this.showSelectTerm = true;
          });
        } else if (this.isExamInfoPage) {
          this.webviewController.runJavaScript(examInfoQueryJS, (error, result) => {
            if (error) {
              this.getUIContext().getPromptAction().showToast({ message: $r('app.string.get_exam_info_err_msg'), duration: 2000 });
              return;
            }
            if (result === 'null') {
              this.getUIContext().getPromptAction().showToast({ message: $r('app.string.auto_get_exam_info_fail_msg'), duration: 2000 });
              return;
            }
            this.getUIContext().getPromptAction().showToast({ message: $r('app.string.get_exam_info_succ_msg'), duration: 2000 });
            this.pathStack.pop(result);
          });
        } else {
          this.getUIContext().getPromptAction().showToast({ message: $r('app.string.do_not_worry'), duration: 1500 });
        }
      })
      .bindSheet($$this.showSelectTerm, this.selectTerm(), {
        detents: [SheetSize.LARGE],
        preferType: SheetType.CENTER,
        backgroundColor: Color.Transparent,
        blurStyle: BlurStyle.Regular,
        enableOutsideInteractive: false,
        enableFloatingDragBar: true,
        title: { title: '嘿咻——拿到啦！', subtitle: '新建或选择已有学期以保存课表' }
      })
    }
    .padding({ left: 12, right: 12 })
    .alignItems(VerticalAlign.Center)
    .height(56)
    .width('100%')
  }

  @State showSelectTerm: boolean = false;
  @State semesterName: string = '自定义名称';
  @State selectIndex: number = ScheduleManager.displaySemester;
  @State semesters: semesterAttribute[] = ScheduleManager.semesters;

  @Builder selectTerm() {
    Column() {
      Row() {
        Text('名称')
          .margin({ left: 40 })
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
        Text('学期开始日期')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
      }
      .justifyContent(FlexAlign.SpaceBetween)
      .margin({ bottom: 6 })
      .width('100%')

      Scroll() {
        Column() {
          Row({ space: 5 }) {
            Image($r('app.media.add_round'))
              .width(25)
              .height(25)
            Text($r('app.string.new_semester', this.semesterName))
              .layoutWeight(1)
            Text(new Date(this.startTime).toLocaleString('zh-cn', { year: 'numeric', month: '2-digit', day: '2-digit'}))
          }
          .height(50)
          .width('100%')
          .onClick(() => {
            const courses = this.currentImportCourses();
            if (courses === null) {
              return;
            }
            ScheduleManager.newSemester(this.semesterName, '从教务系统导入', this.startTime, Date.now(), undefined,
              ScheduleManager.fillImportedCourses(courses));
            this.semesters = ScheduleManager.semesters;
            this.selectIndex = this.semesters.length - 1;
            this.getUIContext().getPromptAction().showToast({ message: $r('app.string.have_saved', truncateString(this.semesterName, 10)) })
          })

          ForEach(this.semesters, (singleTerm: semesterAttribute, index: number) => {
            Divider();

            Row({ space: 5 }) {
              Image($r('app.media.selected'))
                .width(25)
                .height(25)
                .visibility(index === this.selectIndex ? Visibility.Visible : Visibility.Hidden);
              Text(singleTerm.name)
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(new Date(singleTerm.beginTime).toLocaleString('zh-cn', { year: 'numeric', month: '2-digit', day: '2-digit'}))
            }
            .alignItems(VerticalAlign.Center)
            .height(50)
            .width('100%')
            .onClick(() => {
              this.selectIndex = index;
            })
          })
        }
        .width('100%')
        .padding({ left: 10, right: 10 })
      }
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .width('100%')
      .align(Alignment.Top)
      .layoutWeight(1)

      Text($r('app.string.retain_color_priority'))
        .margin({ top: 5, bottom: 5 })

      Row() {
        Button($r('app.string.append'))
          .buttonStyle(ButtonStyleMode.NORMAL)
          .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
          .width('25%')
          .onClick(() => {
            const courses = this.currentImportCourses();
            if (courses === null) {
              return;
            }
            ScheduleManager.coverExistSemester(this.selectIndex, courses, COVER_MODE.APPEND, true);
            this.getUIContext().getPromptAction().showToast({ message: $r('app.string.have_appended', truncateString(this.semesters[this.selectIndex].name, 10)) });
          })

        Button($r('app.string.cover'))
          .buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontColor(presetColor[BackgroundImage.themeColor].accentColor)
          .width('25%')
          .onClick(() => {
            const courses = this.currentImportCourses();
            if (courses === null) {
              return;
            }
            ScheduleManager.coverExistSemester(this.selectIndex, courses, COVER_MODE.COVER, true);
            this.getUIContext().getPromptAction().showToast({ message: $r('app.string.have_covered', truncateString(this.semesters[this.selectIndex].name, 10)) });
          })

        Button($r('app.string.cover_duplicate'))
          .buttonStyle(ButtonStyleMode.EMPHASIZED)
          .backgroundColor(presetColor[BackgroundImage.themeColor].accentColor)
          .width('50%')
          .onClick(() => {
            const courses = this.currentImportCourses();
            if (courses === null) {
              return;
            }
            ScheduleManager.coverExistSemester(this.selectIndex, courses, COVER_MODE.COVER_DUPLICATE, true);
            this.getUIContext().getPromptAction().showToast({ message: $r('app.string.have_covered', truncateString(this.semesters[this.selectIndex].name, 10)) });
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
  }
}