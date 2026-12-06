
<div align="center">

# <image src="AppScope/resources/base/media/icon_round.png" height="28" width="28"/> 妮可之记 <br> <font size="4">for HarmonyOS NEXT</font>

<image src="resources/introduction.png" width="100%"/>

[![Stars](https://img.shields.io/github/stars/Your-USTC/DailyNic_HMOS)](https://github.com/Your-USTC/DailyNic_HMOS)
&nbsp;
[![Forks](https://img.shields.io/github/forks/Your-USTC/DailyNic_HMOS)](https://github.com/Your-USTC/DailyNic_HMOS)

[![Release](https://img.shields.io/github/v/release/Your-USTC/DailyNic_HMOS)](https://github.com/Your-USTC/DailyNic_HMOS/releases/latest)
&nbsp;
[![Downloads](https://img.shields.io/github/downloads/Your-USTC/DailyNic_HMOS/total)](https://github.com/Your-USTC/DailyNic_HMOS/releases/latest)

![Repo size](https://img.shields.io/github/repo-size/Your-USTC/DailyNic_HMOS)
&nbsp;
![ArkTS](https://img.shields.io/badge/ArkTS-blue)

### 中国科大一站式导航 · 开启你的智慧校园

###### [App 主页](https://dailynic.feixu.site/) | [华为应用商店 AppGallery](https://appgallery.huawei.com/app/detail?id=com.nic.dailynic) | [用户协议 & 隐私政策](https://cdn.jsdelivr.net/gh/Your-USTC/DailyNic_HMOS@main/entry/src/main/resources/rawfile/TermsOfUse.html)

</div>

> [!NOTE]
> 此为最终版本，旧版内容请移步`legacy`分支

## 功能介绍

### 课程与考试信息管理

- [x] 从教务系统自动提取课表/考试信息，并导入到本地
- [x] 按自定义时间间隔全自动更新课表、考试、借阅信息与第二课堂
- [x] 在首页显示今日与明日课程、考试倒计时
- [x] 点击课程/考试以查看显示详情
- [x] 手动添加、修改、删除、导入和导出课程/考试
- [x] 在全校开设课程中搜索并添加课程
- [x] 将课程/考试导入系统日历，设置提醒时间，或清除本 App 创建的所有日程
- [x] 管理多个学期：切换、设置开始时间与默认学期、重命名、复制、删除
- [x] 处理冲突课程，可手动调整其在课表中显示的优先级
- [x] 双指缩放调整课表组件高度，课表内显示当前时间指示线，支持按日期/周数跳转
- [x] 针对可能的错误和崩溃启用恢复模式，可导入、导出或清空几乎所有类型的数据

### 待办事项与作业

- [x] 添加、修改、删除待办事项，支持描述与多张图片（含拍照）
- [x] 从 Bb 教学平台导入未提交的作业，并可直接下载作业附件
- [x] 手动导入当前正在借阅的书籍信息
- [x] 在首页与桌面卡片中展示待办事项，支持搜索

### 第二课堂（青春科大）

- [x] 展示活动列表，自动更新并过滤已截止的项目
- [x] 自定义筛选提醒规则（时间、模块、关键词、状态自由组合），命中的未报名项目会在首页标题栏提醒
- [x] 点击活动卡片直接打开项目详情

### 其它校园功能

- [x] 西图研讨室（原生）：使用原生组件预约研讨室，无需在网站上登录和翻找
- [x] 机考自测：导入题库、刷题、答题卡导航、收藏题目、查看做题记录
- [x] 每日签到，并在「图鉴」中查看抽取过的签到词
- [x] 存储空间管理

### 校园常用功能链接

- [x] 在功能页分类显示链接，并用内置浏览器打开
- [x] 显示“最常访问”，并可清空或定制显示数量，长按单个项目可手动排序
- [x] 功能页支持按名称、拼音或别名搜索
- [x] 内置浏览器支持同时打开多个网页、切换 UA、前进/后退、上传/下载文件、打开下载文件夹、释放缓存、在系统浏览器中打开
- [x] 长按应用图标可直达课表与考试信息

### 用户界面 (UI) 和其它

- [x] 适配鸿蒙多端设备（手机/平板/PC），宽屏下以双栏显示
- [x] 适配浅色/深色模式，可独立于系统设置
- [x] 可高度自定义背景图片（支持动图）与模糊效果，并提供多组预设
- [x] 从背景图片中提取候选色，分别指定适中色、浅色标题背景与深色标题背景的主题色
- [x] 深色模式下自动降低背景图片亮度
- [x] 网页可强制以深色模式显示
- [x] 定制首页功能，个性化设置无需重启即可生效
- [x] “你的课表”“考试信息”“待办事项”可添加至桌面卡片
- [x] 在本地加密保存账号信息，支持自动填充、系统密码保险箱与生物认证
- [x] 写入数据前自动生成备份，并按版本自动迁移本地数据
- [x] 通过官方 App Gallery 接口自动检查更新，并在通知中提示（此功能尚未验证）

## 软件截图

### Mate 70 Pro+
<image src="resources/phone_1.png" width="160"/><image src="resources/phone_2.png" width="160"/><image src="resources/phone_3.png" width="160"/><image src="resources/phone_4.png" width="160"/>

### MatePad Air 12 2025
<image src="resources/pad.png" width="480"/>

## 系统要求
`HarmonyOS NEXT 6.1.0`及以上版本

当前版本：`3.0.0`

## 开发指南

### 环境构建

1. 注册一个华为[开发者账号](https://developer.huawei.com/consumer/cn/)，如果仅运行在自己的设备上则无需实名认证
2. 下载 [DevEco Studio 6.0.0](https://developer.huawei.com/consumer/cn/deveco-studio/)
3. Fork 本仓库并将 Fork 后你自己的仓库下载到本地
4. 将 `build-profile.json5.bak` 重命名为 `build-profile.json5` 并配置签名
5. 将 `entry/src/main/ets/utils/Encryption.ets.bak` 重命名为 `Encryption.ets`，并填入你自行生成的 512 位 RSA 密钥（该文件已被 git 忽略）
6. （可选）修改相应 链接/图标 和 课表/考试 提取函数
7. 在手机/平板的系统设置中，打开“xxx的xxx”（例如：user的Mate 70 Pro+），连续点击“软件版本”7次，启用“开发者选项”（需要输入密码并重启）
8. 转到 设置→系统→开发者选项→打开“USB调试”
9. 在 DevEco Studio 中打开项目，将手机/平板连接到电脑并信任你的电脑，然后点击标题栏中的绿色三角形，即可安装到你的手机/平板上。需要登录华为账号并在右上角<image src="resources/signature.png" style="vertical-align: top; height: 1.2em;"/>处签名
10. （可选）也可以在命令行中执行 `./build.sh` 构建 debug HAP；脚本中的 DevEco Studio 安装路径需按本地环境修改

### 项目结构

<details>
<summary>查看</summary>

```
AppScope/                                   // 应用信息、全局资源

entry/src/
│
├── main/
│   ├── module.json5                        // 主程序配置信息
│   │
│   ├── resources/                          // 主程序资源目录
│   │   ├── base/element/                   // 字符串、颜色、功能页标题、帮助与更新日志
│   │   ├── base/profile/                   // 页面、卡片、快捷方式、备份配置
│   │   └── rawfile/                        // 用户协议、开源许可等内置网页
│   │
│   └── ets/                                // 源代码目录
│       │
│       │   // 应用程序
│       │
│       ├── entryability/
│       │   └── EntryAbility.ets            // 应用程序入口点
│       │
│       ├── entrybackupability/
│       │   └── EntryBackupAbility.ets      // 数据备份扩展
│       │
│       ├── pages/
│       │   ├── Index.ets                   // 首页：导航、卡片与功能宫格
│       │   ├── Webview.ets                 // 浏览器页面
│       │   ├── Schedule.ets                // 本地课表页面
│       │   ├── ExamDetail.ets              // 本地考试信息页面
│       │   ├── GetSchedule.ets             // 手动同步在线课表、考试页面
│       │   ├── GetClassByName.ets          // 全校开设课程搜索与添加
│       │   ├── GetHomework.ets             // 作业导入页面
│       │   ├── GetLibrary.ets              // 借阅信息导入页面
│       │   ├── Todo.ets                    // 待办事项页面
│       │   ├── SecondClassPage.ets         // 第二课堂活动列表
│       │   ├── SecondClassRulePage.ets     // 第二课堂提醒规则
│       │   ├── SecondClassWeb.ets          // 第二课堂项目详情
│       │   ├── ReservePage.ets             // 西图研讨室预约
│       │   ├── SyncSettings.ets            // 自动更新设置
│       │   ├── SyncFallbackPage.ets        // 自动更新兜底页面
│       │   ├── ThemeSetting.ets            // 主题与背景设置
│       │   ├── AddCard.ets                 // 添加桌面卡片
│       │   ├── CheckinCollection.ets       // 签到词图鉴
│       │   ├── CleanStorage.ets            // 存储空间管理
│       │   ├── Help.ets                    // 帮助页面
│       │   ├── About.ets                   // 关于页面
│       │   ├── Declaration.ets             // 协议与隐私声明
│       │   ├── UpdateLog.ets               // 更新日志
│       │   ├── FaultOccurred.ets           // 恢复模式页面
│       │   └── MockPractice/               // 机考自测
│       │       ├── TestList.ets            // 题库与做题记录列表
│       │       ├── OnAnswering.ets         // 作答与答题卡
│       │       ├── SessionRecord.ets       // 做题记录回顾
│       │       └── ImportPanel.ets         // 题库导入
│       │
│       ├── constants/
│       │   ├── BasicConstants.ets          // 版本号、设备类型与上下文
│       │   ├── ScheduleSources.ets         // 课程/学期数据结构
│       │   ├── Links.ets                   // 功能页链接与图标表
│       │   ├── SettingsSources.ets         // 设置页选项表
│       │   └── UserAgent.ets               // Webview UA 参数
│       │
│       ├── utils/
│       │   ├── CheckIn.ets                 // 签到功能
│       │   ├── ExamManager.ets             // 考试信息管理类
│       │   ├── ExamStorage.ets             // 考试信息本地存储
│       │   ├── ScheduleStorage.ets         // 课表本地存储
│       │   ├── TodoStorage.ets             // 待办事项存储
│       │   ├── SecondClassStorage.ets      // 第二课堂快照存储
│       │   ├── SecondClassReminder.ets     // 第二课堂筛选规则与提醒
│       │   ├── LibrarySync.ets             // 借阅信息合并
│       │   ├── DataModules.ets             // 数据模块清单
│       │   ├── DataArchive.ets             // 数据归档导入导出
│       │   ├── AutoBackup.ets              // 写入前自动备份
│       │   ├── MigrationManager.ets        // 数据版本迁移
│       │   ├── AppUpdate.ets               // 应用更新检查
│       │   ├── NoticeStore.ets             // 首页通知存取
│       │   ├── BgImageManager.ets          // 背景图片与主题控制
│       │   ├── ThemeColorExtractor.ets     // 图片取色算法
│       │   ├── FunctionOrder.ets           // 最常访问功能
│       │   ├── PageRouter.ets              // 页面路由封装
│       │   ├── PermissionManager.ets       // 权限申请
│       │   ├── WantAbility.ets             // 拉起外部应用、重启与退出
│       │   ├── UnifyPreference.ets         // 全局共享首选项读写功能
│       │   ├── WriteCalendar.ets           // 系统日历读写功能
│       │   ├── tools.ets                   // 公共工具区
│       │   ├── Encryption.ets              // 加密功能接口（需自行生成）
│       │   │
│       │   ├── jsencrypt/                  // 加密功能
│       │   ├── Classes/                    // 课表管理类、教务原始数据转换
│       │   ├── MockPractice/               // 机考自测数据层
│       │   ├── reserve/                    // 研讨室预约接口与逻辑
│       │   └── sync/                       // 自动更新：会话、解析与任务
│       │
│       ├── view/
│       │   ├── GridComponent.ets           // 功能组件
│       │   ├── FunctionSearch.ets          // 功能搜索组件
│       │   ├── SettingsComponent.ets       // 设置项组件
│       │   ├── PasswordDialog.ets          // 账号密码弹窗
│       │   ├── MessageDialog.ets           // 通用提示弹窗
│       │   ├── CustomClickDialog.ets       // 点击次数设置弹窗
│       │   ├── RenameDialog.ets            // 重命名弹窗
│       │   ├── MultiPageMenu.ets           // 多网页切换菜单
│       │   ├── SplitPlaceholder.ets        // 分栏占位组件
│       │   ├── UpdateInfo.ets              // 更新内容组件
│       │   └── home/
│       │       └── CardContainer.ets       // 首页卡片容器
│       │
│       │   // 服务卡片
│       │
│       ├── entryformability/
│       │   └── EntryFormAbility.ets        // 卡片生命周期接口
│       │
│       ├── class_schedule_daily/           // 「你的课表」卡片
│       ├── exam_info/                      // 「考试信息」卡片
│       └── todo_info/                      // 「待办事项」卡片
│
└── modules/
    └── ImagePreview/                       // 本地图片预览组件模块
```

</details>

## 开源许可

[<image src="https://gnu.ac.cn/graphics/gplv3-or-later.svg" height="18"/> **GNU General Public License v3.0 (GPLv3)**](LICENSE)

DailyNic  Copyright © 2026  YourUSTC Developer Team
