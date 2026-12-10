# 智阅题库 (Zhiyue Tiku) · Code Wiki

> 版本：v1.3.0 · 原生 SwiftUI + 内嵌 picoc C 解释器 · 最低 iOS 26.0

---

## 目录

1. [项目概览](#1-项目概览)
2. [整体架构与技术栈](#2-整体架构与技术栈)
3. [目录结构](#3-目录结构)
4. [核心分层与模块关系](#4-核心分层与模块关系)
5. [构建与运行方式](#5-构建与运行方式)
6. [核心数据模型](#6-核心数据模型)
7. [应用启动与根容器](#7-应用启动与根容器)
8. [数据存储层 AppStore](#8-数据存储层-appstore)
9. [判分引擎 Grader](#9-判分引擎-grader)
10. [C 解释器与编程题](#10-c-解释器与编程题)
11. [AI 模块](#11-ai-模块)
12. [WebDAV 云同步](#12-webdav-云同步)
13. [视觉体系：液态玻璃](#13-视觉体系液态玻璃)
14. [视图层：页面与 ViewModel](#14-视图层页面与-viewmodel)
15. [题目格式与导入器](#15-题目格式与导入器)
16. [关键依赖关系](#16-关键依赖关系)
17. [配置与打包](#17-配置与打包)
18. [安全与隐私设计](#18-安全与隐私设计)
19. [开发注意事项与陷阱](#19-开发注意事项与陷阱)

---

## 1. 项目概览

**智阅题库**是一个自托管、本地优先的做题与自动批改系统，包含两个形态：

| 形态 | 位置 | 技术栈 | 用途 |
| --- | --- | --- | --- |
| 浏览器版 | `自动批改网页.html` | 单文件 HTML/CSS/JS（零依赖） | 电脑/任意浏览器打开即跑 |
| iOS 原生版 | `ios-native/` | SwiftUI（iOS 26 官方 Liquid Glass）+ Swift 5.0 + Observation + PencilKit + picoc C 解释器 | iPhone/iPad App |

原生版是唯一出包产物（Bundle ID `com.zhiyue.tiku`），网页版功能与它对齐。本 Wiki 聚焦于 SwiftUI 原生版。

核心能力：

- 题库导入：JSON / CSV（多套试卷）、粘贴文本、文件 App、内置示例
- 练习 / 考试两种模式，即时或交卷后判分
- 五种题型自动批改（单选 / 多选 / 判断 / 填空 / 简答）+ C 语言编程题即时运行
- 错题集（自动收集 + 手动添加 + 按题型归档 + 错题重做）
- AI 辅导：流式 SSE 讲解、填空/大题 AI 复核、AI 同类题生成（三种接口格式）
- WebDAV 云同步（坚果云 / 群晖 / Nextcloud 等）
- 12 套主题 + 官方 Liquid Glass 液态玻璃视觉

---

## 2. 整体架构与技术栈

### 技术栈

| 类别 | 技术 |
| --- | --- |
| UI | SwiftUI（iOS 26.0+），界面一律用官方 Liquid Glass：`glassEffect(_:in:)`、`Glass.regular / .clear / .tint(_:) / .interactive()`、`GlassEffectContainer(spacing:)` |
| 状态 | Observation 框架（`@Observable` / `@Environment(AppStore.self)` / `@Bindable`） |
| 架构 | MVVM：全局数据源 `AppStore` + 每页一个 `@MainActor @Observable` ViewModel，视图只排版与绑定 |
| 数据源 | Swift Concurrency (`async/await`, `withCheckedContinuation`) |
| 持久化 | Foundation JSONEncoder/JSONDecoder（本地 `data.json`）、系统钥匙串（Security.framework） |
| 网络 | URLSession（原生 SSE 直连，不走 WKWebView） |
| 图形 | PencilKit（手写画布）；玻璃质感全部由系统提供，项目里没有自绘着色器 |
| C 解释器 | [picoc](https://github.com/zsdev/picoc)（内嵌 26 个 C 文件） |
| 构建 | xcodegen 生成 Xcode 工程，GitHub Actions `macos-26` runner（Xcode 26.6 / iOS 26 SDK）出包 |

### 架构分层图

```
┌──────────────────────────────────────────────────────────────┐
│                   View Layer（只排版与绑定）                  │
│  HomeView │ QuizView │ ResultView │ WrongBookView │ Records  │
│  SettingsView │ ImportView │ AIHubView │ AITutorView         │
│  CCodeView │ HandwritingView │ SplashView │ GlassTabBar      │
└───────────────────────┬──────────────────────────────────────┘
                        │ @Environment(AppStore.self) / @Environment(\.pal)
┌───────────────────────▼──────────────────────────────────────┐
│              ViewModel Layer（每页一个 @Observable）          │
│  HomeViewModel │ QuizViewModel │ ResultViewModel │ …         │
│  SettingsViewModel │ ImportViewModel │ AITutorViewModel │ …  │
└───────────────────────┬──────────────────────────────────────┘
                        │ 读写
┌───────────────────────▼──────────────────────────────────────┐
│                    Data Layer                                │
│  AppStore（@MainActor @Observable，全局唯一数据源）           │
│  Persistence（DataPayload / DataFile）                       │
│  ImportService（JSON / CSV）· CloudSync（WebDAV）             │
│  SecretStore（钥匙串）                                       │
└───────────────────────┬──────────────────────────────────────┘
                        │
┌───────────────────────▼──────────────────────────────────────┐
│             Services / Core / DesignSystem                   │
│  Grader · AIClient / AIGrade / AIGen · CRunner · WebDAV     │
│  Models / Settings / Coding · Theme / GlassKit /             │
│  GlassControls / Backdrop                                    │
└───────────────────────┬──────────────────────────────────────┘
                        │
┌───────────────────────▼──────────────────────────────────────┐
│               Foundation / C Bridge / System                │
│  Codable · Security (Keychain) · pthread                     │
│  picoc C interpreter · PencilKit · SwiftUI Liquid Glass      │
└──────────────────────────────────────────────────────────────┘
```

数据流：视图用 `@Environment(AppStore.self)` 拿全局数据源、用 `@Environment(\.pal)` 拿主题色，需要双向绑定时在 body 里写 `@Bindable`；视图不直接改数据，一律调 ViewModel 的动作，ViewModel 再调 `AppStore` 的方法（addPaper / submit / save / saveAttempt / syncUpload…）。`AppStore` 在后台串行队列上写 `data.json`，同步动作（WebDAV 测试 / 上传 / 下载）在 `CloudSync.swift` 里以 `async` 方法挂在 `AppStore` 上。

---

## 3. 目录结构

```
/workspace/
├── 自动批改网页.html              # 浏览器版单文件主程序（本 Wiki 不展开）
├── README.md                      # 使用者视角的总览
├── 使用说明.md
├── 题目格式规范.md
├── 示例题库.json / 示例题库.csv
├── tools/markup-sample.json       # HTML 标记渲染回归题库
├── icon/                          # AppIcon 成品
├── .github/workflows/
│   └── build-native-ipa.yml       # 云端编译未签名 IPA
└── ios-native/
    ├── project.yml                # xcodegen 工程描述
    ├── Support/Info.plist
    └── ZhiyueNative/
        ├── App/                   # 应用入口与根容器
        │   ├── ZhiyueApp.swift   # @main + 注入 AppStore / pal / tint + 启动页叠层
        │   ├── RootView.swift    # 四标签常驻 + 推入式滑动转场 + Toast 涟漪
        │   ├── GlassTabBar.swift # 玻璃标签栏 + 镜头 + TabGestureLayer（UIKit 识别器）
        │   └── SplashView.swift  # 启动页翻书动画
        ├── Core/                  # 纯数据，不依赖 UI
        │   ├── Models.swift      # 题目/试卷/错题/记录/进度/AI 会话模型 + Clock
        │   ├── Settings.swift    # 配置项（Practice/Exam/Grading/Wrong/Sync/AI）
        │   └── Coding.swift      # 宽容解码（lenient / lenientNumber / lenientInt / lenientAnswer）
        ├── Data/                  # 数据源与落盘
        │   ├── AppStore.swift    # 全局唯一数据源（@MainActor @Observable）
        │   ├── Persistence.swift # DataPayload + DataFile（目录、data.json、留档）
        │   ├── SecretStore.swift # 钥匙串（WebDAV 密码 / AI API Key）
        │   ├── ImportService.swift # JSON / CSV 导入（AppStore 扩展）
        │   └── CloudSync.swift   # WebDAV 上传 / 下载合并 / 连通性自检（AppStore 扩展）
        ├── Services/              # 与 UI 无关的业务能力
        │   ├── Grader.swift      # 判分引擎（五种题型）
        │   ├── AIClient.swift    # 三种 AI 接口统一 + SSE 流式（Key 由调用方传入）
        │   ├── AIGrade.swift     # 填空/大题 AI 复核
        │   ├── AIGen.swift       # AI 同类题生成
        │   ├── CRunner.swift     # picoc Swift 封装（async, 单例串行队列）
        │   ├── WebDAV.swift      # WebDAVClient（密码由调用方传入）
        │   ├── Markup.swift      # 题库 HTML 标记 → 纯文本（上下标、实体解码、表格）
        │   └── SampleBank.swift  # 首次启动内置的 3 套示例卷
        ├── DesignSystem/          # 视觉基建
        │   ├── Theme.swift       # 12 套 Palette + 环境值 + 页面背景
        │   ├── GlassKit.swift    # 官方 glassEffect 表面（卡片 / 条 / 输入框底 / CTA / 胶囊 / 环 / 进度条 / 分组）
        │   ├── GlassControls.swift # 玻璃控件层（列表行 / 危险按钮 / 图标钮 / 空状态 / 分段 / 滑杆 / 步进 / 菜单 / 输入 / 选项行 / 统计格 / 科目胶囊）
        │   └── Backdrop.swift    # WindowMetrics + ScreenBackdrop 整屏垫底 + FlowBackground 流动光斑 + WindowBackground
        ├── Features/              # 每页一个 View + 一个 @Observable ViewModel
        │   ├── Home/             # HomeView + HomeViewModel / PaperDetailViewModel
        │   ├── Import/           # ImportView + ImportViewModel
        │   ├── Quiz/             # QuizView + QuizViewModel、ResultView + ResultViewModel
        │   ├── WrongBook/        # WrongBookView + WrongBookViewModel、WrongDetailView + WrongDetailViewModel
        │   ├── Records/          # RecordsView + RecordsViewModel
        │   ├── AI/               # AIContext、AIHubView + AIHubViewModel、AITutorView + AITutorViewModel
        │   ├── Settings/         # SettingsView + SettingsViewModel、ThemePickerView、BackupFile
        │   ├── Code/             # CCodeView（CodeAnswerView）+ CodeRunnerModel
        │   └── Handwriting/      # HandwritingView（HandwritingModel + HandwritingCanvas）
        ├── Assets.xcassets/
        └── CInterpreter/
            ├── ZhiyueCBridge.h    # Swift ↔ C 桥接（project.yml SWIFT_OBJC_BRIDGING_HEADER）
            ├── zyc_runner.h       # 对外接口
            ├── zyc_runner.c       # picoc 运行桥（pthread + TMPDIR 重定向 + 超时看护）
            └── picoc/             # picoc 引擎源码
                ├── picoc.h / interpreter.h / platform.h
                ├── clibrary.c / expression.c / heap.c / lex.c / parse.c / type.c / variable.c
                ├── include.c / debug.c / table.c / platform.c
                ├── cstdlib/       # 9 个标准 C 库实现（stdio/stdlib/string/math/ctype/time/unistd/errno/stdbool）
                └── platform/      # 平台层（platform_unix.c, library_unix.c）
```

共 49 个 Swift 文件、约 9400 行；旧版根目录下的 28 个 .swift 与自绘玻璃着色器 `LiquidGlass.metal` 已全部删除。

---

## 4. 核心分层与模块关系

### 4.1 文件职责一览

| 文件 | 职责 | 依赖 |
| --- | --- | --- |
| `App/ZhiyueApp.swift` | `@main` 入口：建 `AppStore`、注入 `.environment(store)` / `.environment(\.pal)` / `.tint` / `preferredColorScheme`、窗口底色、启动页叠层 | `AppStore`, `RootView`, `SplashView` |
| `App/RootView.swift` | 四标签常驻 + 推入式滑动转场 + Toast 涟漪 | `AppStore`, `GlassTabBar`, 四个主页面 |
| `App/GlassTabBar.swift` | `TabState`（@Observable）+ 玻璃标签栏与镜头 + `TabGestureLayer`（UIKit 手势层） | `Theme`, SwiftUI, UIKit |
| `App/SplashView.swift` | 启动页翻书动画 | SwiftUI |
| `Core/Models.swift` | 所有 Codable 数据模型 + `Clock` 时间工具 | Foundation |
| `Core/Settings.swift` | 全部配置结构体（PracticeCfg / ExamCfg / GradingCfg / WrongCfg / SyncCfg / AICfg / Settings） | Foundation, `Coding` |
| `Core/Coding.swift` | 宽容解码扩展（`lenient` / `lenientNumber` / `lenientInt` / `lenientAnswer`） | Foundation |
| `Data/AppStore.swift` | 全局唯一数据源：读写 papers / wrong / records / chats / attempts / settings + 交卷 + 错题收集 + AI 会话 + 备份 + 主题 | `Models`, `Settings`, `Persistence`, `SecretStore`, `Grader`, `SampleBank` |
| `Data/Persistence.swift` | `DataPayload`（落盘根结构）+ `DataFile`（目录 / data.json / .seeded / 解析失败留档） | `Models`, `Settings`, `Coding` |
| `Data/SecretStore.swift` | 钥匙串读写（WebDAV 密码 / AI API Key 两个 Slot） | Security |
| `Data/ImportService.swift` | JSON / CSV 导入 + CSV 解析器与表头别名（`AppStore` 扩展） | `Models` |
| `Data/CloudSync.swift` | 云端目录树 + 测试连接 / 上传 / 下载合并（`AppStore` 扩展） | `WebDAV`, `SecretStore` |
| `Services/Grader.swift` | 纯函数判分引擎，不做 I/O | `Models`, `Settings` |
| `Services/AIClient.swift` | 三种 AI 接口统一 + SSE 流式 + 模型列表抓取（Key 由调用方从钥匙串取出后传入） | `Models`, `Settings` |
| `Services/AIGrade.swift` | 填空/大题 AI 复核，与本地判分互相兜底 | `AIClient`, `Grader`, `Markup`, `SecretStore` |
| `Services/AIGen.swift` | AI 同类题生成（prompt 构造 + 容错 JSON 解析） | `AIClient`, `Grader`, `Markup`, `Models` |
| `Services/WebDAV.swift` | WebDAV 客户端（URL 拼接 / MKCOL / PUT / GET / PROPFIND，密码由调用方传入） | `Settings` |
| `Services/CRunner.swift` | picoc 解释器的 Swift 封装（async + 单例串行队列） | `zyc_runner.h` |
| `Services/Markup.swift` | HTML 标记净化 + MarkupText/MarkupImages | SwiftUI, Foundation |
| `Services/SampleBank.swift` | 首次启动内置的 3 套示例卷 | `Models` |
| `DesignSystem/Theme.swift` | 12 套主题 Palette + 环境值（`\.pal` / `\.flowBG` / `\.flowPaused`）+ pageBG / paneBG / softBG | SwiftUI, UIKit |
| `DesignSystem/GlassKit.swift` | 官方 `glassEffect` 表面：卡片 / 条 / 输入框底 / CTA / 圆钮 / 胶囊 / 标签 / 得分环 / 进度条 / Hero / 分组行 | `Theme`, SwiftUI |
| `DesignSystem/GlassControls.swift` | 玻璃控件层：跨页面重复的列表行 / 危险按钮 / 图标钮 / 空状态 / 分段 / 滑杆 / 步进 / 菜单 / 输入 / 选项行 / 统计格 / 科目胶囊 | `GlassKit`, `Theme`, SwiftUI, `Markup` |
| `DesignSystem/Backdrop.swift` | 窗口尺寸、整屏背景垫底、流动光斑、窗口底色 | `Theme`, SwiftUI, UIKit |
| `Features/*`（View + ViewModel） | 每个页面一个 `View`（只排版与绑定）+ 一个 `@MainActor @Observable` ViewModel（全部业务状态与动作） | `AppStore`, 各 `Services`, `DesignSystem` |

### 4.2 依赖方向（简化）

```
Backdrop / Theme / GlassKit / GlassControls / Markup  ──→  SwiftUI 基础设施
               ↑
               │  被注入 @Environment(\.pal)
               │
Features/*View  ──→  Features/*ViewModel  ──→  AppStore
      │                                         │
      │ @Environment(AppStore.self)             ├──→ Persistence（data.json）
      │ @Environment(\.pal)                     ├──→ SecretStore（钥匙串）
      │                                         ├──→ ImportService / CloudSync
      │                                         └──→ Grader / SampleBank
      └──→ AIClient / AIGrade / AIGen / CRunner / WebDAV（经 ViewModel 调用）

CRunner.swift ──→ zyc_runner.c ──→ picoc
```

依赖规则：视图不直接读写数据，只调 ViewModel；ViewModel 不碰 SwiftUI 视图类型；`Core` 不依赖 UI；`Data` 只依赖 `Core` 与 `Services`；`DesignSystem` 不依赖 `Data` 与 `Features`。

---

## 5. 构建与运行方式

### 5.1 环境要求

- macOS 26+，Xcode 26+（Swift 5.0，iOS 26 SDK；官方 Liquid Glass API 需要 iOS 26）
- 或 GitHub Actions `macos-26` runner（Xcode 26.6）

### 5.2 本地构建

```bash
cd ios-native
xcodegen generate                                           # 由 project.yml 生成 .xcodeproj
xcodebuild -project ZhiyueTikuNative.xcodeproj \
  -scheme ZhiyueNative \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO build
```

### 5.3 GitHub Actions 自动出包

工作流 `.github/workflows/build-native-ipa.yml`：

1. 触发：`main/master` 推送或手动 workflow_dispatch
2. Runner：`macos-26`（Xcode 26.6 / iOS 26 SDK）
3. 步骤：checkout → brew install xcodegen → `xcodegen generate` → `xcodebuild Release` → `zip -r Payload/ → .ipa` → upload-artifact（保留 90 天）
4. 产物：`ZhiyueNative-ipa-r<run_number>.zip`，解压得到 `ZhiyueNative-unsigned.ipa`

Windows 装机：Sideloadly + Apple ID 自签（免费 7 天有效）

### 5.4 浏览器版（单文件）

```bash
python -m http.server 8000   # 本地起静态服务避免 file:// CORS
# 访问 http://127.0.0.1:8000/自动批改网页.html
```

---

## 6. 核心数据模型

### 6.1 宽容解码基础设施

所有 Model 统一使用 `Core/Coding.swift` 里 `KeyedDecodingContainer` 的 `lenient` / `lenientNumber` / `lenientInt` / `lenientAnswer` 辅助函数：

```swift
extension KeyedDecodingContainer {
    func lenient<T>(_ name: String, _ fallback: T) -> T        // 按键名找键，缺键或类型不符时回落
    func lenientNumber(_ name: String, _ fallback: Double) -> Double  // 自动兼容 Int / Double / String
    func lenientInt(_ name: String, _ fallback: Int) -> Int
    func lenientAnswer(_ name: String) -> String               // Bool / Int / [String] / String 都能接受
}
```

设计意图：老版本 `data.json` 缺键、网页版备份多了键、用户备份格式不同，**绝对不能让整份解析失败**。整份 `DataPayload` 解析失败时，`AppStore.load()` 会调用 `DataFile.archiveBroken()` 把原文件改名留档为 `data.broken-<时间>.json`，提示用户从备份恢复。

### 6.2 QType（题型）

```swift
enum QType: String, Codable, CaseIterable, Identifiable, Sendable {
    case single, multi, judge, fill, shortAnswer = "short_answer", programming
}
```

`parse(_ raw: String?)` 识别中文/英文别名（如 `单选题` / `单选` / `radio` → `.single`，`多选` / `multiple` / `checkbox` → `.multi`，`编程` / `code` / `c语言` → `.programming`），认不出时回落 `.single`。

### 6.3 Question

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `id` | String | 缺省时自动 UUID |
| `type` | QType | 六种之一 |
| `question` | String | 题干；填空题 `___` 表示空 |
| `options` | [String] | 顺序即 A/B/C/D；支持从 `"A.xx;B.xx"` 字符串或 `{"A":…}` 对象解析 |
| `answer` | String | 见 [题目格式](#15-题目格式与导入器) |
| `score` | Double | 缺省 5 |
| `explanation` | String | 解析 |
| `tags` | [String] | 章节/标签 |

静态方法：
- `splitOptionText(_ raw: String) -> [String]` —— 按 `;；\n\|｜` 拆分，自动剥离 `A. / A、 / A)` 等前缀

### 6.4 Paper（试卷）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `id`, `title` | String | |
| `subject` | String | 科目，用于筛选；解码时兼容 `"subject"` 和 `"科目"` |
| `duration` | Int | 考试时长（分钟） |
| `summary` | String | 说明，解码时兼容 `"summary"` 和 `"description"` |
| `createdAt` | String | ISO8601 |
| `questions` | [Question] | |

计算属性 `totalScore`：`questions.reduce(0) { $0 + ($1.score > 0 ? $1.score : 5) }`（没写分值的题按 5 分计，与判分口径一致）

### 6.5 WrongItem（错题）

| 字段 | 说明 |
| --- | --- |
| `id` | 列表用的唯一 id（缺省自动 UUID） |
| `key` | 稳定去重键：`paperId \| q.id \| 题干前 60 字（去空白）` |
| `paperId`, `paperTitle` | 来源试卷 |
| `question` | 完整题目快照（含选项乱序前原文） |
| `userAnswer`, `got`, `full`, `wrongCount`, `firstAt`, `lastAt`, `mastered`, `subject`, `source` | `source` = `auto`（交卷自动收集）/ `manual`（手动加入） |

### 6.6 ExamRecord + RecordItem（成绩记录）

```swift
struct RecordItem: Codable, Identifiable {
    var id, question, type, userAnswer, answerDisplay, note
    var got, full: Double
    var correct: Bool?          // nil = 待人工批阅
    var options, answer, explanation  // 交卷时的快照（乱序卷对照正确）
}

struct ExamRecord: Codable, Identifiable {
    var id, paperId, paperTitle, mode, startAt, endAt
    var usedSec, fullScore, gotScore, autoFull, autoGot
    var pending, correctCount, wrongCount
    var items: [RecordItem]
    var subject
}
```

`accuracy` 计算属性 = `correctCount / items.count`；关键词命中详情（`matched` / `missing`）只存在于判分期的 `GradeResult`，不再随记录落盘。

### 6.7 Attempt（作答进度，可续答）

| 字段 | 说明 |
| --- | --- |
| `id` | `paperId\|mode` |
| `paperId`, `paperTitle`, `mode` | 进度所属试卷与模式 |
| `answers` | `[question.id: 用户作答]` |
| `flagged`, `revealed` | Set |
| `index`, `elapsed`, `total`, `order` | 页码、已用秒、本卷总时长（秒）、题目顺序（乱序卷按保存时顺序恢复） |
| `startAt`, `savedAt` | Date |
| `draft`, `answerSheet` | `Data?` —— 手写区 PKDrawing 序列化 |
| `aiOverrides` | `[question.id: GradeResult]` —— AI 复核结果 |

### 6.8 ChatSession（AI 会话持久化）

```swift
struct ChatSession: Codable, Identifiable {
    var id             // 题目会话 = aiChatKey(q)；自由会话 = free|UUID
    var kind           // "question" / "free"
    var title          // 题干前缀 30 字，或用户第一条提问
    var question       // 题目会话存题目快照
    var turns          // [AIChatMessage]（只存 user/assistant，system 不落盘）
    var createdAt, updatedAt
}
```

**旧版兼容性**：如果 `DataPayload.chats` 是 `[String: [AIChatMessage]]`（旧格式），解码时自动迁移成 ChatSession 字典。

### 6.9 Clock（时间工具）

```swift
enum Clock {
    static func iso() -> String            // ISO8601（带时区）
    static func string(from:) -> String    // 本地时区 "yyyy-MM-dd HH:mm:ss"
    static func display(_ stored: String)  // 展示任意存量时间串
    static func date(_ iso: String) -> Date?   // 兼容 ISO / 带小数秒 / 本地格式
    static func short(_ iso: String) -> String // "MM-dd HH:mm"
    static func day(_ iso: String) -> String   // "yyyy-MM-dd"
    static func mmss(_ seconds: Int) -> String
}
```

### 6.10 DataPayload（落盘根结构）

```swift
struct DataPayload: Codable {
    var version = 3
    var papers, wrong, records
    var settings
    var chats: [String: ChatSession]
    var attempts: [String: Attempt]
}
```

写盘路径：`Documents/tiku/data.json`（`DataFile.directory`，`AppStore.dir` 只是它的转发）

---

## 7. 应用启动与根容器

### 7.1 @main 入口

```swift
@main struct ZhiyueNativeApp: App {
    @State private var store = AppStore()
    @State private var showSplash = true
}
```

启动顺序：
1. `AppStore.init()` → `load()` 读 `data.json`（解析失败留档）、把旧版明文 WebDAV 密码搬进钥匙串、首次启动灌 `SampleBank.papers()`
2. 渲染 `RootView()`，注入 `.environment(store)`、`.environment(\.pal, store.pal)`、`.tint(store.pal.primary)`、`preferredColorScheme`；窗口底色用 `WindowBackground` 兜底
3. `SplashView` 叠层，`task` 里睡 2 秒后淡出
4. 不再手动改 `UINavigationBar.appearance()`：iOS 26 的系统导航栏本身就是液态玻璃

### 7.2 RootView（四标签主容器）

四个标签页**常驻**（ZStack + opacity/hitTesting 切换），NavigationStack 状态不丢：
- HomeView（题库）
- WrongBookView（错题集）
- RecordsView（记录）
- SettingsView（设置）

根视图额外管理：
- **推入式滑动转场**（1.2.7 起）：旧页面向反方向滑出，新页面从标签所在方向滑入。点右边标签 → 新页从右进、旧页往左出；点左边标签则反向。三种入口（单击标签 / 长按拖动越界 / 主内容区左右滑）统一走这个效果
  - 状态：`offsets: [CGFloat]`（四个页面的水平偏移）+ `leaving: Int?`（正在滑出、需保持可见的那一页）
  - 摆位：`withTransaction(disablesAnimations)` 无动画把新页放到 `dir * 屏宽`，并标记 `leaving = cur`
  - 动画：`spring(response: 0.42 * f, dampingFraction: 0.88)`，旧页滑到 `-dir * 屏宽`、新页回到 0
  - 收尾：0.5s 后无动画把 `offsets` 全部归零、`leaving = nil`，再 `flushPending()`
- 拖动速度 → 转场时长压缩（越快越短，0.35 倍下限）
- `pending` 队列：转场进行中又切，新目标排队接着切
- `switchToken` 防过期回调：延时回调前比较 token，过期直接 return
- `reduceMotion` 开启时不做滑动，直接换内容
- 根背景走 `ScreenBackdrop` + `FlowBackground`；每个标签页再注入 `\.flowBG`（是否开流动背景）与 `\.flowPaused`（不在前台或开了减弱动画 → 走静止版本）
- **Toast 涟漪**：`store.toastMsg` 变化时页面倾身 + 白色扩散圈；Toast 本体是 `.glassEffect(.regular, in: Capsule())`
- `store.tabBarHidden` 显式标志（1.2.8 起）：`QuizViewModel` 在 `onAppear` 置 true、`onDisappear` 置 false，根视图读它决定是否渲染标签栏

### 7.3 TabState（引用类型 + @Observable）

```swift
@MainActor @Observable final class TabState {
    var tab: Int = 0              // 当前选中
    var lensCenter: CGFloat = 0   // 镜头连续位置（标签序号坐标）
    var dragging = false          // 长按拖动中
    var lensScale / lensOpacity   // 镜头长出动画
    @ObservationIgnored var lastIndex / dragSpeed / lastX / lastTime
}
```

用 `final class` 而不是 struct：手势回调可能拿着副本，只有引用类型能让 `@State` 托管的实例始终读最新值；不参与界面刷新的采样字段（速度、上一位置）标 `@ObservationIgnored`。

### 7.4 GlassTabBar + TabGestureLayer（液态玻璃标签栏）

视觉：`GlassEffectContainer(spacing: 0)` 里一块 `.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26))` 的玻璃条 + 一枚 `.regular.tint(pal.primary)` 的主题色镜头，镜头里再放一份放大高亮的标签副本。

**手势状态机**（由 UIKit 识别器驱动，不用 SwiftUI DragGesture）：

| 阶段 | 实现 | 说明 |
| --- | --- | --- |
| 长按判定 | `UILongPressGestureRecognizer(minimumPressDuration: 0.2, allowableMovement: 10)` | SwiftUI DragGesture 手指不动时不回调，无法记按压起点 |
| 镜头长出 | 无动画落到 scale=0.72, opacity=0，下一拍 spring 弹回 1 | `Transaction().disablesAnimations = true` 绕开动画 |
| 拖动跟手 | `onLongPressChanged` 更新 `lensCenter` + 采样速度 | 一次拖动可连切多个标签 |
| 松手弹回 | spring response 0.34 | |
| 单击 | `UITapGestureRecognizer` + `require(toFail: longPress)` | 长按失败（0.2s 内松手）才触发单击 |

镜头内容不偏移问题修复（1.2.2）：镜头内那份放大的标签行整体 `offset(x: -lensX)`，再 clip 进镜头窗口，所以镜头里显示的是**它所在那个标签**，而不是永远显示第一个。

---

## 8. 数据存储层 AppStore

`AppStore`（`Data/AppStore.swift`）是全局唯一数据源，所有业务操作的入口。`@MainActor` + `@Observable` 保证属性读写都在主线程、且只有真正被读到的属性才会触发重绘。视图用 `@Environment(AppStore.self)` 取它；需要双向绑定时在 body 里写 `@Bindable var store = store`。落盘（`Persistence`）、导入（`ImportService`）、同步（`CloudSync`）以 `AppStore` 扩展的形式分文件存放，密钥统一走 `SecretStore`。

### 8.1 目录与落盘路径

```swift
enum DataFile {
    static var directory: URL          // Documents/tiku/；UIFileSharingEnabled = YES 可在「文件」App 看到
    static var dataURL: URL            // directory/data.json
    static var seededFlagURL: URL      // directory/.seeded
    static func archiveBroken() -> (name: String?, error: String?)   // 解析失败时改名留档
}
```

`AppStore.dir` 只是 `DataFile.directory` 的转发。

### 8.2 写盘策略

- 写盘走**后台串行队列** `com.zhiyue.tiku.save`（qos .utility）
- 主线程只做值快照 → 编码与 IO 都在后台
- `saveLocked` 锁：解析失败且原文件无法另存时置 true，防止覆盖仅存数据
- `saveError` 暴露给 UI：写盘失败会 toast，不再静默吞错

```swift
func save() {
    guard !saveLocked else { return }
    let payload = DataPayload(papers: papers, wrong: wrong, records: records, settings: settings,
                              chats: chats, attempts: attempts)
    let url = DataFile.dataURL
    saveQueue.async { [weak self] in
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: url, options: .atomic)
        // 失败时回主线程写 saveError 并 toast
    }
}
```

### 8.3 导入方法（`ImportService.swift`，AppStore 扩展）

```swift
func importJSON(_ text: String, fallbackTitle: String) -> String
func importCSV(_ text: String, title: String) -> String
```

CSV 完整解析器实现（AppStore 静态方法）：
- `csvDelimiter(_:)` —— 按第一条非空行自动识别 `, ; \t |`
- `parseCSVRows(_:)` —— 引号包裹 + 转义 `""` + 单元格内换行，BOM 自动去
- `splitCellList(_:)` —— 分号优先，其次竖线，其次换行
- `csvAlias` —— 12 组中/英表头别名映射（含 `科目` → subject）

### 8.4 交卷流程

```swift
func submit(paper: Paper, mode: String, answers: [String: String],
            startAt: Date, usedSec: Int,
            overrides: [String: GradeResult] = [:]) -> ExamRecord
```

1. 新建 Grader（带 settings.grading）
2. 遍历 paper.questions 逐题判分；overrides[q.id] 优先（AI 复核结果）
3. 答错且 `settings.wrong.autoCollect == true` → `collectWrong` 进错题集
4. 移除对应 Attempt，ExamRecord 插入 records 顶部，限制 60 条
5. 保存

### 8.5 错题去重

```swift
func wrongKey(_ paperId: String, _ q: Question) -> String {
    let flat = q.question.components(separatedBy: .whitespacesAndNewlines).joined()
    let head = String(flat.prefix(60))
    return paperId + "|" + q.id + "|" + head
}
```

- `settings.wrong.dedupe == true`：同 key 只累加 `wrongCount`，`got/full/lastAt/mastered` 刷新
- `dedupe == false`：每次答错单独插入（但同卷同题 key 相同）
- 上限：`settings.wrong.maxItems`（默认 1000）

### 8.6 AI 会话持久化

```swift
static let chatKeep = 60       // 最多保留 60 个会话
static let chatMaxMsgs = 40    // 每个会话最多 40 条 user/assistant 消息
```

`saveChat` 自动：
- 只保留 user/assistant，丢掉 system
- 超出 chatKeep 时删掉最旧的

### 8.7 备份与恢复

```swift
func backupText() -> String
func restore(_ text: String) -> String
```

导出的是整份 `DataPayload`（密码与 API Key 不在内）。恢复时如果备份里带明文 WebDAV 密码，自动移进钥匙串并清空内存。

### 8.8 同步上传 / 下载（`CloudSync.swift`，AppStore 扩展）

```swift
var dav: WebDAVClient { WebDAVClient(settings.sync, password: SecretStore.webdavPassword) }
func cloudTree() -> [(String, String)]       // 本地所有文件 → (相对路径, JSON)
func syncTest() async -> String
func syncUpload() async -> String
func syncDownload() async -> String          // 合并模式（按 id/key 去重，不覆盖）
```

云端目录布局与网页版完全一致：

```
zhiyue-tiku/
├── meta.json
├── papers/
│   ├── index.json
│   └── <paperId>.json
├── wrong/
│   ├── wrong-book.json
│   └── by-type/<type>.json
└── records/
    └── records.json
```

### 8.9 SampleBank（首次启动）

首次启动通过 `.seeded` 标记文件检测：
- 若 papers 为空且无 broken 留档 → 自动注入 `SampleBank.papers()`（3 套：数据结构 / 计算机网络 / C 编程题示例卷）
- 再次启动不会覆盖已有数据

### 8.10 SecretStore（密钥只进钥匙串）

```swift
enum SecretStore {
    enum Slot { case webdavPassword, aiKey }   // service / account 见 18 节
    static func load(_ slot: Slot) -> String
    @discardableResult static func save(_ value: String, to slot: Slot) -> Bool   // 空串 = 删除
    static var webdavPassword: String { get set }
    static var aiKey: String { get set }
}
```

`SyncCfg.encode(to:)` 强制把 `davPass` 写成空字符串，`AICfg` 里根本没有 Key 字段——落盘的 `data.json`、导出备份、云同步都不含任何密钥。`AIClient` 与 `WebDAVClient` 自己不碰钥匙串，Key / 密码由调用方从 `SecretStore` 取出后传入。

---

## 9. 判分引擎 Grader

### 9.1 设计原则

- **纯函数，不做 I/O**：`grade(_ q: Question, _ rawAnswer: String) -> GradeResult`
- 判分规则与网页版逐条对齐（填空全角转半角、中文标点归一、忽略大小写、宽松包含匹配）
- 配置驱动：所有宽松/严格开关都来自 `GradingCfg`

### 9.2 GradeResult 输出结构

| 字段 | 说明 |
| --- | --- |
| `full`, `got` | 满分 / 得分 |
| `correct` | true/false/nil（nil = 待人工） |
| `ratio` | 0–1 |
| `needManual` | 是否需要人工批阅 |
| `partial` | 部分得分 |
| `userDisplay` / `answerDisplay` | 展示用的归一化答案 |
| `note` | 判分说明（如 "漏选，得一半分" / "答对 3/5 空" / "命中关键词 2/4"） |
| `matched` / `missing` | 简答题关键词命中详情 |

### 9.3 文本归一管道

```
raw → fullWidthToHalf（全角→半角）
    → 中文标点归一（，→, 。→. “→" 等等 20 对）
    → 忽略空格 or 归一为单空格
    → 忽略大小写
    → stripOptPrefix（剥 "A. " "(A)" 之类的选项前缀）
```

填空用 `normFillText`，简答匹配关键词用 `normFillLite`（更激进，剥离标点）。

### 9.4 letters（选项字母归一）

处理用户作答可以是：
- 纯字母字符串 `"ABD"` → 直接用
- 带分隔符 `"A,B,D"` → 拆出字母
- 选项文本 → 反查 options 数组索引 → 字母
- 容错：宽松匹配 + 包含匹配兜底

### 9.5 normJudge（判断归一）

接受：`true/t/1/对/正确/√/A` → 真
     `false/f/0/错/错误/×/B` → 假

### 9.6 五种题型判分

| 题型 | 规则 |
| --- | --- |
| single | letters 归一后精确比较 |
| multi | 全对满分；`multiPartialScore=true` 且**无错选**时漏选半分；有错选 0 分 |
| judge | normJudge 归一后比较 |
| fill | 逐空比对，`||` 分多空，`\|` 分同一空多答案；命中任意即可；可开宽松模式（包含即对）；按命中比例给分 |
| shortAnswer / programming | 关键词命中比例（关键词用 auto/pipes/sentence 模式拆）；manual 模式走人工；阈值模式（≥60% 给满分，否则 0）；ratio 模式按比例折算 |

---

## 10. C 解释器与编程题

### 10.1 整体链路

```
CCodeView + CodeRunnerModel   CRunner.swift     zyc_runner.c              picoc/*
─────────────────────         ───────────       ──────────              ────────
代码编辑器（TextEditor）         async run()  →   pthread_create →           PicocParse
   ↓                                     zycWorker                    PicocCallMain
「测试运行」按钮              ↓                  ↓                   PicocCleanup
                        withCheckedContinuation
                        (后台串行队列)        stdout/stderr
                                            → TMPDIR 临时文件
                                            → freopen 重定向
                                            超时看护（20ms 轮询）
```

### 10.2 zyc_runner.c 关键设计

**源码重定向**（让 picoc 的 CStdOut 捕获所有输出）：
```c
freopen(gInPath,  "r", stdin);    // stdin ← options[0] 喂给程序
freopen(gOutPath, "w+", stdout);
freopen(gErrPath, "w+", stderr);
// picoc PicocInitialize 内部设 pc->CStdOut = (FILE *)stdout;
// 所以 printf + 解释器报错（ProgramFail → pc->CStdOut）全部进 gOutPath / gErrPath
```

**超时看护**（20ms 轮询 `job->done`）：
- 超时 → `pthread_detach`（不做 pthread_cancel，避免打断 stdio 锁）
- Job 结构**故意泄漏**：worker 还可能在跑，detach 后写 `job->done = 1`
- 放弃作业转入 `gAbandoned[3]`，上限 ZYC_MAX_ABANDONED=3
- `zycReapAbandoned`：每次运行前清理已跑完的放弃作业
- **8 MB 输出洪水检测**：`gOutPath` 超过 8 MB 时提前收手

**错误行号解析**：picoc 报错格式 `main.c:行:列 错误信息`，Swift 侧用正则提取。

### 10.3 ZycCResult 对外接口

```c
typedef struct ZycCResultStruct {
    int exitCode;    // 0=正常；-1=超时；-2=空源码/内存；-3=上一次未结束；-4=遗留超限
    int timedOut;    // 1=超时
    char *output;    // malloc 合并了 stdout + stderr + 解释器错误
} ZycCResult;

ZycCResult zyc_run_c(const char *source, const char *stdinText, int timeoutMs);
void zyc_free_result(ZycCResult *r);
```

### 10.4 CRunner.swift（Swift 封装）

```swift
enum CRunner {
    private static let queue = DispatchQueue(label: "com.zhiyue.tiku.c", qos: .userInitiated)
    // 单例串行队列保证同一时刻只跑一个程序

    static func run(_ source: String, stdin: String = "", timeoutMs: Int32 = 8000)
        async -> CRunOutcome
}
```

返回 `CRunOutcome` 含 `output / exitCode / timedOut / errorLine / errorCol / errorMessage`。

### 10.5 CCodeView.swift + CodeRunnerModel

```swift
struct CodeAnswerView: View {
    @Binding var code: String
    var locked: Bool
    var stdinText: String    // = question.options[0]
    @State private var runner: CodeRunnerModel   // 运行状态与最近一次结果

    // 组成：标题行 + 错误横幅（红色定位卡） + 编辑器（行号槽 + TextEditor） + 玻璃运行按钮 + 输出面板
}

@MainActor @Observable final class CodeRunnerModel {
    var running = false
    var outcome: CRunOutcome?
    var showOutput = true
    func run(_ source: String, stdin: String, timeoutMs: Int32 = 8000)
    func copyOutput()
}
```

源码与 stdin 归题目所有（由外层绑定），ViewModel 只管「跑」和「结果」。功能亮点：
- 等宽字体 + 行号槽，错误行红色高亮并自动 scrollTo
- 运行按钮 loading 态 + 禁用态（空代码 / running 时）
- 输出面板可复制、有 exit code 标注
- 状态胶囊：✓ 运行成功 / ✗ 有错误 / ⏱ 超时

---

## 11. AI 模块

### 11.1 统一接口层 AIClient

支持三种格式，Base URL 留空即用各家默认值：

| format id | 接口 | 默认 Base URL | SSE 头 |
| --- | --- | --- | --- |
| `openai` | `/v1/chat/completions` | `https://api.openai.com/v1` | — |
| `deepseek` | `/v1/chat/completions` | `https://api.deepseek.com/v1` | — |
| `qwen` | `/api/v1/services/aigc/text-generation/generation` | `https://dashscope.aliyuncs.com/api/v1` | `X-DashScope-SSE: enable` |

qwen 格式的消息体是 `input.messages` + `parameters.result_format=message + incremental_output=true`，非流式时返回在 `output.choices[0].message.content`（之前读错了路径导致练习模式 AI 复核失效）。

`AIClient` 是值类型 `struct AIClient { var cfg: AICfg; var key: String }`——API Key 由调用方从钥匙串取出后传入，客户端自己不碰钥匙串。四个公开方法：
```swift
func chat(_ messages:, onDelta: @escaping (String) -> Void) async throws   // SSE 流式
func chatOnce(_ messages:) async throws -> String                         // 非流式，给批改用
func models() async throws -> [String]                                     // 先试 /models，失败再试 /v1/models
func ping() async throws -> String                                         // 连通性自检
```

两个静态解析函数（纯解析）：
```swift
static func delta(_ payload: String, format: String) -> String?   // 单条 SSE 增量
static func whole(_ text: String, format: String) -> String?      // 非流式整体响应
```

### 11.2 Key 安全存储

```swift
// API Key（Data/SecretStore.swift）
enum SecretStore {
    enum Slot { case webdavPassword, aiKey }
    // aiKey：service = com.zhiyue.tiku.ai，account = apiKey
    static var aiKey: String { get set }
}
```

**重要**：Key 只存系统钥匙串，不进 `data.json`，导出备份也不带，随 WebDAV 同步走不到。`AIClient` 自己不碰钥匙串——用的时候由 ViewModel / `AIGrade` 从 `SecretStore.aiKey` 读出来传进去。

### 11.3 AIGrade（填空/大题 AI 复核）

判分流程：本地先判 → 若本地判错（rescue 模式）或全部题目（always 模式），再送 AI 复核。

AI 返回格式约定（prompt 里约束）：
```
判定：正确/错误
得分：一个数字
理由：≤40 字
```

解析逻辑：
- **先扫「否定」**：`判定：不正确` → 含「错误」→ 避免 `正确` 被误判
- 得分兜底：AI 判对却给 <60% 得分时按 full*0.6 兜底；AI 判错却给 ≥60% 时压回 50%（避免判词与分数自相矛盾）

`eligible(_ q:, _ r:, settings:)` 过滤：
- 只处理 fill / shortAnswer / programming
- 未作答不送
- rescue 模式只送本地判错的

### 11.4 AIGen（AI 同类题生成）

```swift
@MainActor
static func generate(_ q: Question, settings: Settings) async throws -> Question
```

Prompt 里约束输出一个纯 JSON 对象（不要 ``` 围栏）。解析容错：
- 去掉 ```json / ``` 围栏
- 提取 `{...}` 区间
- options 兼容数组 / `[{text:…}]` 对象数组
- answer 兼容 String / [String] / [Any]

归档：`AppStore.addSimilarQuestions` 自动把新题追加进名为「AI 同类题」的试卷。

### 11.5 AITutorView + AITutorViewModel（AI 讲解面板）

```swift
@MainActor @Observable final class AITutorViewModel {
    struct Bubble: Identifiable { let id = UUID(); var mine, text, failed }
    var bubbles, input, busy, transcript, rounds
    let ctx: AIContext?          // 自由会话为 nil
    let freeId: String?
}
```

两种上下文：
- **按题讲解**（AIContext）：system prompt 自动拼上题型/题干/选项/答案/解析/我的作答（`AITutorViewModel.block(_:)`，与网页版 `aiQuestionBlock` 对齐），首问是「请讲解这道题」
- **自由会话**（nil context）：首问等用户输入

SSE 流式打字机效果：`bubbles[slot].text = acc` 每次增量追加。

会话持久化与恢复：
- 进入页面 `vm.hydrate()` 从 `store.chatTurns(chatKey)` 回填
- `vm.start()` 自动发首问（缺 Key / 缺模型名时先给出提示气泡）
- 每次发送与每次收到完整回复都调 `persist()` → `store.saveChat`
- chatKey 规则：题目 = `AppStore.aiChatKey(q)`（`question.id·题干前 40 字`）；自由 = `free|UUID`

### 11.6 AIHubView + AIHubViewModel（会话中心）

- 列表全部 `store.sessions`（按 `updatedAt` 降序），行标题 / 副标题（聊过几轮 + 更新时间）由 ViewModel 算
- 左滑删除会话
- 点 `+` 新建自由会话
- 题目会话优先用存下来的题目快照，老数据按 key 里的题号回题库 / 错题集反查
- 按题讲解入口来自三处：练习判分卡 / 成绩单逐题 / 错题详情

---

## 12. WebDAV 云同步

### 12.1 WebDAVClient（URLSession 直连，原生版不走中转）

```swift
struct WebDAVClient {
    init(_ cfg: SyncCfg, password: String)
    
    func url(path: String) -> URL?      // 自动拼 root + path 段 + proxy
    func mkcol(_ path) async throws     // 建目录，201/405/301/409 都算成功
    func put(_ path, text) async throws -> Int
    func get(_ path) async throws -> String?   // 404 返回 nil，不抛
    func ensureDirs() async throws     // 逐层建 root/papers/wrong/wrong/by-type/records
    func probe() async throws -> String // PROPFIND 连通性检测
}
```

Basic Auth：`user:password` → Base64。

### 12.2 CORS 中转（可选，网页版需要）

```swift
// proxy 可以是：
// "https://corsproxy.io/?url={url}"      // {url} 会被替换成真实地址（URL 编码）
// "https://my-cf-worker.example.com/"    // 末尾带 / 或 = 时直接拼接
// "https://example.com?url="             // 有 ?url= 时拼接
```

原生版直连，完全不依赖中转。

### 12.3 密码存储

WebDAV 密码走同一个 `SecretStore`，Slot `.webdavPassword`：service=`com.zhiyue.tiku.webdav`，account=`password`。`WebDAVClient` 自己不碰钥匙串，密码由 `AppStore.dav` 从 `SecretStore.webdavPassword` 读出后传入。

重要：`SyncCfg.encode(to:)` 强制写空字符串 `""`（`encode("", forKey: .davPass)`），保证落盘的 `data.json` / 导出备份 / 云同步都**绝不含明文密码**；`davPass` 字段只为兼容旧数据解码而保留，`AppStore.load()` / `restore(_:)` 读到旧明文会自动搬进钥匙串并清空。

---

## 13. 视觉体系：液态玻璃

### 13.1 设计约定（GlassKit.swift 文件头注释）

> 表面一律走 iOS 26 官方 `glassEffect(_:in:)`：折射背后内容、高光、投影都由系统给，不再手绘淡染 / 描边 / 边缘高光。主题色只通过 `Glass.tint` 传进去，取色永远来自环境里的 `pal`。浅色深色由玻璃自己适配，淡染固定一档就够。

- 不再叠 `.ultraThinMaterial`、不再自绘顶端玻璃条：iOS 26 的系统导航栏本身就是液态玻璃，再叠一层自己的玻璃只会两层互相干扰。
- 多个玻璃胶囊并排时套一层 `GlassEffectContainer(spacing:)`：容器间距比内部布局大，静止时相邻玻璃会融成一块（分段控件、科目胶囊条、主题色卡宫格、标签栏都用它）。
- 玻璃需要背后有内容可折射：平面背景上用 `.tint(_:)` 加重一档主题色把卡片托出来（`glassCard(_:tinted: true)`）。

### 13.2 Palette（12 套主题）

```swift
struct Palette: Identifiable, Hashable {
    // 12 套主题：light / dark / sepia / green / warm / purple / ocean / sakura / nord / forest / midnight / contrast
    var id, name: String
    var dark: Bool
    var bg, surface, surface2, fill, primary, ok, bad, warn, line, gradStart, gradEnd
}
```

主题 id 与网页版 `THEMES` 完全一致，`data.json` 里的 `theme` 字段两端直传。视图用 `@Environment(\.pal)` 取当前主题；`Themes.of(_:)` 处理 `auto`（按系统深浅色取 light / dark）。

### 13.3 玻璃表面（GlassKit.swift）

| 组件 | 用途 | 实现 |
| --- | --- | --- |
| `glassCard(_ radius:, tinted:)` | 卡片背景 | ViewModifier → `.glassEffect(.regular / .regular.tint(pal.primary.opacity(0.28)), in: RoundedRectangle)` |
| `glassBar(_ radius:)` | 悬浮玻璃条（顶栏/底栏/工具条） | `.regular.tint(pal.primary.opacity(0.10))`，滚到下面的内容会被糊掉 |
| `glassField(_ radius:)` | 输入框 / 文本框玻璃底 | `.regular.tint(pal.surface2)` |
| `GlassPressStyle` | 按压缩放回弹（只做手感，不垫玻璃） | ButtonStyle |
| `GlassCTAStyle(prominent:compact:)` | 主行动按钮 | `.regular.tint(pal.primary).interactive()`，次要档用淡染 |
| `GlassCircleButtonStyle` | 小圆形玻璃按钮 | `.regular.tint(pal.primary.opacity(0.14)).interactive()` |
| `GlassChip` | 科目 / 筛选胶囊 | 独立 View，选中染主题色 |
| `GlassTag` / `GlassTagTone` | 行内小标签（plain/primary/ok/bad/warn） | `.clear.tint(…)` |
| `GlassRing` / `GlassProgressBar` | 得分环 / 渐变进度条 | 纯 SwiftUI 绘制 |
| `GlassHero<Content>` | 主题色统计卡 | 整块 `.regular.tint(pal.primary)` |
| `GlassGroup` / `GlassRow` / `GlassToggleRow` / `GlassValueRow` / `GlassBlock` | 设置页分组 | 独立 View |
| `glassTitle(_:size:weight:)` | 标题文字主题渐变 | View 扩展 |

### 13.3.1 玻璃控件层（GlassControls.swift）

`GlassKit.swift` 放「表面」（卡片 / 条 / 输入框底），这里放「控件」——都是跨页面重复出现的那几样，抽出来后各页面不再各写一遍样板。

| 组件 | 用途 |
| --- | --- |
| `glassListRow(_ insets:)` | 把玻璃卡片放进 List 行：去掉分隔线与默认行底 |
| `GlassDestructiveStyle` | 危险操作按钮（删除 / 清空 / 重置），bad 色淡染胶囊 |
| `glassPill()` / `GlassIconButton(system:busy:)` | 导航栏 / 工具条里的胶囊底与圆形图标钮 |
| `GlassEmptyState(icon:title:hint:actionTitle:action:)` | 空状态卡片 |
| `GlassSmallButton(title:icon:prominent:disabled:)` | 工具条 / 判分卡里的小号玻璃按钮 |
| `GlassSegmented(values:label:selection:)` | 玻璃分段控件（替代 `.pickerStyle(.segmented)`） |
| `GlassSlider(value:range:step:)` | 玻璃滑杆（替代系统 `Slider`）：玻璃槽 + 渐变填充 + 玻璃圆钮 |
| `GlassStepperRow` / `GlassMenuRow` / `GlassFieldBlock` / `GlassNote` / `GlassActionRow` | 设置页的步进行 / 菜单行 / 输入框块 / 说明块 / 动作行 |
| `GlassOptionRow(letter:text:state:chosen:fontSize:)` | 选项行：字母徽章 + 内容，state 0 中性 / 1 正确 / 2 选错 |
| `GlassStat` / `GlassHeroStat` / `SubjectChips` / `sortedSubjects(_:extra:)` | 统计格 / 渐变卡里的统计格 / 科目胶囊条 / 科目去重排序 |

改写约定：系统 `.bordered` / `.borderedProminent` / `.borderless` 按钮与 `.pickerStyle(.segmented)`、`Slider`、`Stepper` 一律换成上面的玻璃件；语义色用 `pal.ok` / `pal.bad` / `pal.warn` 代替 `.green` / `.red` / `.orange`；工具栏「关闭」用 `GlassIconButton(system: "xmark")`。系统弹窗（`alert` / `confirmationDialog`）、`contextMenu`、`swipeActions` 里的按钮保持系统样式。

### 13.4 页面背景（Theme.swift + Backdrop.swift）

- `pageBG()`：给页面铺整屏底色 / 流动背景（走 `ScreenBackdrop`），不再注入顶端玻璃条、也不再隐藏系统导航栏。另有 `paneBG()`（surface）/ `softBG()`（surface2）两个局部底色修饰符。
- `\.flowBG`：是否开流动背景；`\.flowPaused`：这一页不在前台或开了「减弱动画」→ 流动背景走静止版本，避免四个常驻页同时跑动画。
- `ScreenBackdrop`：按窗口尺寸铺满整屏、左上角对到屏幕左上角，再裁到呈现层范围内——内容视图被导航栏 / 大标题压到下面时，上面那段也不会露出系统白底；sheet 不会画到自己框外。
- `WindowBackground`：把窗口底色设成主题底色，兜底底部安全区与转场瞬间没被铺到的地方。

### 13.5 FlowBackground（流动光斑）

三个缓慢漂移的径向渐变圆（周期 16/19/23 秒）+ 一层底色薄纱，用 `TimelineView(.animation)` 驱动。`reduceMotion=true` 或后台页走静止版本（只渲染一次）。关掉开关时退化成纯底色。

---

## 14. 视图层：页面与 ViewModel

每个页面都是「`View`（只排版与绑定）+ `@MainActor @Observable` ViewModel（全部业务状态与动作）」。`AppStore` 来自环境、只能在 body 里拿到，所以页面都套一层内部 View，在 `init` 里把 store 交给 ViewModel 并用 `@State` 托管——`@State` 只认首次的初始值，视图结构体重建也不会丢掉 ViewModel 里的筛选、已选、多选状态。

所有页面共用 `.pageBG()` 修饰符：铺整屏底色 / 流动背景（不隐藏系统导航栏，顶栏就是 iOS 26 的液态玻璃导航栏）。

### 14.1 HomeView + PaperDetailView（HomeViewModel / PaperDetailViewModel）

- 顶部 Hero：**试卷 / 题目 / 做题次数 / 平均正确率 / 错题** 五项统计
- 试卷列表：玻璃卡片 + 科目筛选胶囊；长按（contextMenu）设置科目 / 删除试卷；有已保存进度时才出现左滑「清除作答」
- PaperDetailView：题目预览、题型标签、开始练习 / 开始考试（有存档时按钮改「继续…」）、删除试卷
- 左上角 AI 会话中心入口，右上角导入入口

### 14.2 QuizView + QuizViewModel（答题页）

核心功能：
- **练习模式**：即时判分 + 解析 + 可重做 + 标记待回看；多选 / 填空 / 大题需点「确认本题」
- **考试模式**：倒计时 + 到点自动交卷 + 题号抽屉（当前 / 已答 / 未答 / 已标记各染一档玻璃色）+ 交卷前二次确认
- **保存进度**：`store.saveAttempt`，进出页自动存 / 续答弹窗（继续作答 / 重新开始 / 返回）
- **乱序**：题目和选项都可乱序；交卷时保存选项快照，成绩单 / AI 讲解不指错
- **AI 复核**：练习判分卡与交卷流程都走 `AIGrade`，交卷期间有「跳过 AI」按钮，失败原因 toast 透出
- **iPad 手写区**（HandwritingCanvas）：草稿 / 答题两块独立画布、平移缩放（0.3x–4x）、钢笔 / 橡皮切换 + 粗细滑杆；每块画布配自己的 `PKToolPicker`
- **编程题**（CodeAnswerView）：等宽代码编辑器、「测试运行」即时执行

关键静态方法（在 QuizViewModel 上）：
```swift
static func buildSession(_ paper: Paper, practice: Bool, settings: Settings) -> [Question]
static func remapAnswer(_ answer: String, order: [Int]) -> String
```

### 14.3 ResultView + ResultViewModel（成绩单）

- 得分卡（GlassHero：得分 / 满分 / 得分率 / 待人工批阅数）+ 统计卡（正确 / 错误 / 待批 / 用时 / 模式）
- 逐题明细：对 / 错 / 待批阅 + 每题两个 AI 入口（讲解、出同类题）
- 题目反查：记录里带交卷快照就优先用快照，旧记录才回题库按题号反查
- 底部：再练一次 / 返回

### 14.4 WrongBookView + WrongDetailView（WrongBookViewModel / WrongDetailViewModel）

- 顶部 GlassSegmented：全部 / 未掌握 / 已掌握；下面科目筛选胶囊
- 多选模式：全选、批量 AI 同类题（带进度条）、选中题组成临时卷重做
- 长按单条：标为已掌握 / 从错题集移除；右上角菜单：重做当前列表 / 清理已掌握
- WrongDetailView：题目详情 + 我的作答 + 标准答案 + 解析 + AI 讲解 + AI 同类题 + 单题重做 + 掌握状态
- 「同卷同题只留一条」开关由 `settings.wrong.dedupe` 控制

### 14.5 RecordsView + RecordsViewModel（历史记录）

- 科目筛选胶囊 + 汇总卡（记录数 / 平均得分率 / 错题数）
- 左滑删除单条记录；点一行弹出成绩单
- 行内容：GlassRing 得分 + 模式 / 科目标签 + 分数 + 对错数 + 结束时间与用时

### 14.6 ImportView + ImportViewModel（导入页）

三种方式：
1. **文件选择**（`UTType.json` / `UTType.commaSeparatedText` / `UTType.plainText`，按扩展名决定走 CSV 还是 JSON）
2. **粘贴文本**（JSON / CSV 两个按钮）
3. **载入示例**（`AppStore.load` 首次启动也会自动注入）

解析失败把原因写进弹窗；结果文案以「已导入」开头才自动关弹窗。

### 14.7 SettingsView + SettingsViewModel（设置页）

分块（GlassGroup）：
- 外观与阅读：主题（点进 ThemePickerView 二级菜单选色卡，即选即生效）+ 跟随系统深浅色 + 流动背景 + 减弱动画 + 题目字号
- 练习模式 / 考试模式：各自的行为开关与限时
- 判分规则：填空 / 多选 / 判断 / 简答宽松度逐项 + 填空 AI 批改 / 大题 AI 批改 / AI 复核范围
- 错题集：自动收集、同卷同题去重、错题上限、清理已掌握
- AI 辅导：接口格式三选一、Base URL、模型名（可抓取模型列表）、API Key（只写钥匙串）、温度、人设、测试一下、清空对话
- WebDAV 云同步：启用开关 + 方式（本机 / WebDAV）+ 参数 + 密码（只写钥匙串）+ 测试 / 上传 / 下载 + 同步报告
- 数据与备份：导出完整备份 JSON、从备份文件恢复、版本号；解析失败 / 写盘失败提示常驻展示

设置页用一份 `draft` 副本编辑，点「保存」整份写回；外观类开关（主题、流动背景、减弱动画）即改即存。

### 14.8 AIHubView + AIHubViewModel（AI 会话中心）

- 全部 ChatSession 列表，按 updatedAt 降序
- `.question` 会话有题目快照（或能按 key 反查到题目）就带上下文进 AITutorView 继续聊；`.free` 会话按原 key 继续
- 左滑删除；点 `+` 新建自由会话

### 14.9 SplashView（启动页）

SwiftUI 代码动画的翻开书本，约 2 秒后淡出。

---

## 15. 题目格式与导入器

> 详细规范见仓库 `题目格式规范.md`

### 15.1 导入容错别名

JSON 走 `Question` / `Paper` 的宽容解码（`lenient` 按键名找键，缺键或类型不对都回落默认值）：

| 字段 | 可识别写法 |
| --- | --- |
| type | `single` / `单选` / `单选题` / `radio` → single；`multi` / `multiple` / `多选` / `多选题` / `checkbox` → multi；`judge` / `true_false` / `判断` / `判断题` / `bool` → judge；`fill` / `fill_blank` / `填空` / `填空题` / `blank` → fill；`short_answer` / `shortanswer` / `简答` / `简答题` / `essay` / `qa` → short_answer；`programming` / `program` / `code` / `coding` / `c` / `c语言` / `编程` / `编程题` / `程序设计` → programming |
| question | `question` |
| options | `options` / `choices`（数组、`"A.xx;B.xx"` 字符串、`{"A":…}` 对象三种都收） |
| answer | `answer`（String / Bool / Int / [String] 都收，数组用 `\|` 连接） |
| score | `score`（数字或数字字符串，缺省 5） |
| explanation | `explanation` / `analysis` |
| tags | `tags` |
| Paper.subject | `subject` / `科目`；Paper.summary 兼容 `summary` / `description` |

CSV 走 `AppStore.csvAlias` 表头别名表（12 组规范字段，每组若干中英列名，见 `Data/ImportService.swift`）：`paper` / `paper_title` / `duration` / `id` / `type` / `question` / `options` / `answer` / `score` / `explanation` / `tags` / `subject`。

> `题目格式规范.md` 第 6 节列的那套别名（`title` / `content` / `stem` 做题干、`correct` / `key` 做答案、`point` / `value` 做分值、`chapter` / `category` 做标签、数字 `1`–`5` 做题型）是网页版导入器的容错范围，原生版 JSON 导入只认上表。

### 15.2 CSV 导入（`AppStore.importCSV`，Data/ImportService.swift）

```
表头行 → csvDelimiter 自动识别 , ; \t |
     ↓
csvKey 中/英别名映射
     ↓
按 paper 列分组 → Group（倒序导入保持 CSV 顺序）
     ↓
splitCellList + 自动剥离 A. 前缀 → Question → Paper → addPaper
```

### 15.3 选项三种合法格式（自动识别）

```json
// 数组（首选）
["A", "B", "C"]
// 带前缀字符串
"A.选项1;B.选项2;C.选项3"
// 对象字典
{"A": "选项1", "B": "选项2"}
```

`Question.splitOptionText` 和 `Grader.stripOptPrefix` 共同完成剥离。

### 15.4 HTML 标记净化（Markup.swift）

题干支持 `<br>`、`<sub>x</sub>` → Unicode 下标、`<sup>` → 上标、`<img src="…">`、`<sub>/<sup>` 等。

SwiftUI Text 不认 HTML，所以原生侧用 Markup 模块转纯文本：
- 块级标签（`<p>/<div>/<li>/<tr>/<h1-6>/<blockquote>`）→ 换行
- `<td>/<th>` → Tab
- `<br>` → 换行
- `<sub>/<sup>` → 字符映射表（如 `₂` `¹` `²` 等）
- 实体解码：`&nbsp;` `&#160;` `&lt;` `&amp;` …
- **数学式保护**：不用贪婪的 `<[^>]+>` 正则，`a<b 且 b>c` 不会被吃
- `<img src>` → `[图片]` 占位；MarkupImages 单独用 AsyncImage 拉

MarkupText 组件自动判定多行带 `|` 的文本 → 切换等宽字体（表格列对齐）。

---

## 16. 关键依赖关系

### 16.1 模块→模块

```
ZhiyueApp (@main)
  └── AppStore（@State 持有 → .environment(store)）
       ├── Settings / Models（数据）
       ├── Persistence（data.json 落盘）
       ├── SecretStore（WebDAV 密码 + AI Key）
       ├── ImportService（JSON / CSV）
       ├── CloudSync → WebDAVClient（同步）
       ├── Grader（判分）
       ├── SampleBank（首次启动示例）
       └── Clock（时间）

RootView
  ├── HomeView / WrongBookView / RecordsView / SettingsView
  │     └── 各自的 ViewModel → AppStore
  ├── GlassTabBar（TabState + TabGestureLayer）
  └── Backdrop（ScreenBackdrop + FlowBackground）

QuizView → QuizViewModel → AppStore
  ├── Grader / AIGrade / AIGen
  ├── HandwritingModel + HandwritingCanvas（手写）
  ├── CodeAnswerView → CodeRunnerModel → CRunner → zyc_runner.c → picoc/*
  └── AITutorView → AITutorViewModel → AIClient（SSE）

ResultView → ResultViewModel → AppStore / AIGen / AIClient
```

### 16.2 系统框架

| 框架 | 用途 |
| --- | --- |
| `SwiftUI` | UI 全部（含 iOS 26 Liquid Glass：`glassEffect` / `GlassEffectContainer`） |
| `Observation` | `@Observable` / `@ObservationIgnored` / `@Bindable` |
| `UIKit` | `UILongPressGestureRecognizer` + `UITapGestureRecognizer`（标签栏手势）、`UIWindowScene`（窗口尺寸 / 窗口底色）、`UIImpactFeedbackGenerator`、PencilKit 交互层、`UIPasteboard` |
| `Foundation` | JSON 编解码、URLSession、正则、时间、文件系统 |
| `Security` | 系统钥匙串（`SecretStore`） |
| `PencilKit` | iPad 手写画布（每块画布一个 `PKToolPicker`） |
| `UniformTypeIdentifiers` | 导入 / 导出备份的文件类型 |
| `pthread` + `<unistd.h>` + `<sys/stat.h>` | picoc 运行桥（纯 Unix 平台） |

---

## 17. 配置与打包

### 17.1 Info.plist

| 键 | 值 | 说明 |
| --- | --- | --- |
| `UIFileSharingEnabled` | YES | 「文件」App 可见 Documents |
| `LSSupportsOpeningDocumentsInPlace` | YES | |
| `NSAllowsArbitraryLoads` | YES | ATS 全开（WebDAV 走 http 的群晖） |
| `CFBundleDevelopmentRegion` | zh_CN | 中文默认 |
| `UIRequiredDeviceCapabilities` | arm64 | |
| `UISupportedInterfaceOrientations` | 四种 | iPad 支持四向旋转 |

### 17.2 project.yml

```yaml
PRODUCT_BUNDLE_IDENTIFIER: com.zhiyue.tiku   # 与网页壳一致，覆盖升级
MARKETING_VERSION: 1.3.0
CURRENT_PROJECT_VERSION: 18
IPHONEOS_DEPLOYMENT_TARGET: 26.0             # 官方 Liquid Glass 需要 iOS 26
SWIFT_OBJC_BRIDGING_HEADER: ZhiyueNative/CInterpreter/ZhiyueCBridge.h
GCC_PREPROCESSOR_DEFINITIONS: UNIX_HOST=1    # picoc 平台层走 unix
CODE_SIGNING_ALLOWED: NO                    # 云端不签名，后处理成 unsigned.ipa
ENABLE_USER_SCRIPT_SANDBOXING: NO
```

### 17.3 picoc 的 UNIX 配置

picoc 在本项目里走 UNIX 平台层（`cstdlib/*.c` + `platform/platform_unix.c`），所以 **iOS 上也能跑**——picoc 的 UNIX 实现基于 POSIX 标准 C 函数，而 iOS 提供完整 POSIX 兼容（`fork`/`exec` 禁掉但 picoc 不用它们）。

### 17.4 版本号规则

- 1.0.0 为首版；每轮修改 +0.0.1，功能大版本 +0.1
- 1.2.0 后按 1.2.x 递增；1.3.0 是源码整体重写版本（MVVM + `@Observable`、官方 Liquid Glass、最低系统提到 iOS 26，功能与数据格式不变）
- `MARKETING_VERSION` = 版本号；`CURRENT_PROJECT_VERSION` = 构建号（每次构建 +1）

---

## 18. 安全与隐私设计

| 风险点 | 措施 |
| --- | --- |
| AI API Key | 系统钥匙串 `com.zhiyue.tiku.ai/apiKey`（`SecretStore.Slot.aiKey`）；不落盘、不备份、不云同步；`AIClient` 不碰钥匙串，Key 由调用方传入 |
| WebDAV 密码 | 系统钥匙串 `com.zhiyue.tiku.webdav/password`（`SecretStore.Slot.webdavPassword`）；`SyncCfg` 写盘时强制写空字符串 |
| 云同步 | 与网页版**同目录结构**，可互相换用；以 id/key 去重，不覆盖本地新增 |
| 备份恢复 | 恢复自动迁移 Keychain；解析失败**先改名留档**再提示，不静默覆盖 |
| HTML 净化 | Markup.swift 白名单式替换，`script`/事件属性一律清理；避免贪婪正则误伤 `a<b` |
| ATS 允许明文 | 为兼容 http 群晖 WebDAV；原生版网络层直连无注入风险 |
| AI SSE | 原生版不走中转，URLSession 直连各家 API |

---

## 19. 开发注意事项与陷阱

### 19.1 SwiftUI 容器生命周期陷阱

- **导航栏**：1.3.0 起不再改 `UINavigationBar.appearance()`、也不再 `.toolbarBackground(.hidden, for: .navigationBar)`——iOS 26 的系统导航栏本身就是液态玻璃，再自绘一层顶栏只会两层互相干扰；页面背景靠 `ScreenBackdrop` 铺到屏幕顶边
- **NavigationStack + 常驻 ZStack 内容**：四个标签页用 opacity/hitTesting 切换而不是 NavigationLink，这样各页的 NavigationStack 状态不会被清空
- **偏好值（PreferenceKey）从 push 出来的页面往上传不可靠**：1.2.6 曾用 `.preference(key: TabBarHiddenKey.self, value: true)` 让练习/考试页通知根视图收起标签栏，但根视图收不到（练习页是「题库 → 试卷详情 → 练习模式」两层 `navigationDestination` push 的），标签栏一直没收起。1.2.8 改成显式状态 `Store.tabBarHidden`（现在是 `AppStore.tabBarHidden`），由 `QuizViewModel` 在 `onAppear`/`onDisappear` 里直接置位。**需要跨层级往上传 UI 状态时别用偏好值，用可观察对象上的显式标志**
- **ViewModel 只能在 body 里建**：`AppStore` 来自环境、视图的 `init` 拿不到，所以页面都套一层内部 View，在 `init(store:)` 里把 ViewModel 交给 `@State` 托管

### 19.2 picoc 线程安全

- 超时 `pthread_detach` 而不 `cancel`：picoc 内部可能持有 stdio 锁，cancel 会让后续运行死锁
- 放弃的作业最多 3 个：超过就报错让用户重启，不永久锁死
- 重定向 stdout/stderr 到临时文件：`freopen` 必须在 `PicocInitialize` **之前**做，让它抓重定向后的 FILE*

### 19.3 Liquid Glass 注意事项

- **玻璃要有东西可折射**：平面背景上纯 `.regular` 玻璃会显得发灰，用 `.tint(pal.primary.opacity(0.28))` 加重一档把卡片托出来（`glassCard(_:tinted:)`）
- **相邻玻璃要融成一块**：并排的玻璃胶囊套 `GlassEffectContainer(spacing:)`，容器间距要**大于**内部布局间距，静止时才会融合（分段控件、科目胶囊、主题色卡、成绩单的两个 AI 图标钮）
- **不要叠材质 / 不要自绘高光**：`.ultraThinMaterial` 与自绘描边都会在玻璃下面垫一层发白的底，折射与高光交给系统
- **圆钮不填色**：`GlassSlider` 的圆钮只套玻璃不填色，填了就把背后的折射盖住
- **玻璃按压只用 `GlassPressStyle`**：它常套在自带背景的按钮上（选项行、题号格），再垫一层玻璃会叠出两层

### 19.4 @MainActor 模型 + SwiftUI 手势

- **TabState 用 final class 而非 struct**：手势回调里读到的 struct 可能是旧副本；不参与刷新的采样字段标 `@ObservationIgnored`
- **长按/单击冲突**：`UITapGestureRecognizer.require(toFail: longPress)` 让 0.2s 内松手先判单击；SwiftUI DragGesture 在手指不动时不回调，靠它记按压起点永远等不到

### 19.5 AppStore 写盘性能

- 主线程只做值快照，JSONEncoder + 写盘都在后台串行队列
- 输入框改动 / 打字机效果 / AI 流式增量 **不要** 每次 save，按 throttle 或批量 save
- `DispatchQueue(qos: .utility)` 优先级避免抢占 AI SSE 流
- 计时器、手写笔迹这类高频状态标 `@ObservationIgnored`，否则每秒 / 每落一笔都会把整页重绘一遍

### 19.6 数据兼容性

- `lenient()` 宽容解码：旧备份缺键不让整份回落成空
- `lenientAnswer` 兼容 Bool / Int / String / [String]
- Chats 从旧格式 `[String: [AIChatMessage]]` 自动迁移到新 `ChatSession` 格式
- WebDAV 密码自动从 data.json 搬进钥匙串，不落明文

### 19.7 AI 格式细节

- **qwen 非流式响应路径**：在 `output.choices[0].message.content`，不是 `output.text`。用后者会拿到空串（1.1.3 练习模式 AI 复核失效的根因）
- **AI 判分兜底**：判对却给 <60% 时强制兜底到 60%，判错却给 ≥60% 时压回 50%，避免判词与分数矛盾

### 19.8 考试 / 交卷并发

- 交卷按钮锁定期间禁止重复点击（防 AI 复核耗时久被连点多次 submit）
- AI 复核可以「跳过」按钮直接进入下一步
- `saveError` + `saveLocked` 保证写盘失败不会覆盖仅存数据

---

## 附录：文件清单与行数统计

| 文件 | 行数 | 主要导出 |
| --- | --- | --- |
| App/ZhiyueApp.swift | 33 | ZhiyueNativeApp |
| App/RootView.swift | 221 | RootView |
| App/GlassTabBar.swift | 286 | TabState, GlassTabBar, TabGestureLayer |
| App/SplashView.swift | 77 | SplashView |
| Core/Models.swift | 600 | QType, Question, Paper, WrongItem, RecordItem, ExamRecord, Attempt, AIChatMessage, ChatSession, Clock |
| Core/Settings.swift | 202 | PracticeCfg, ExamCfg, GradingCfg, WrongCfg, SyncCfg, AICfg, Settings |
| Core/Coding.swift | 44 | KeyedDecodingContainer 宽容解码扩展 |
| Data/AppStore.swift | 424 | AppStore（全局唯一数据源） |
| Data/Persistence.swift | 93 | DataPayload, DataFile |
| Data/SecretStore.swift | 70 | SecretStore |
| Data/ImportService.swift | 232 | importJSON / importCSV + CSV 解析器（AppStore 扩展） |
| Data/CloudSync.swift | 203 | cloudTree / syncTest / syncUpload / syncDownload（AppStore 扩展） |
| DesignSystem/Theme.swift | 218 | Palette, Themes, ThemeSwatch, pageBG / paneBG / softBG |
| DesignSystem/GlassKit.swift | 369 | 官方 glassEffect 表面（卡片 / 条 / 输入框底 / CTA / 胶囊 / 标签 / 环 / 进度条 / Hero / 分组） |
| DesignSystem/GlassControls.swift | 449 | 液态玻璃控件层（列表行 / 危险按钮 / 图标钮 / 空状态 / 分段 / 滑杆 / 步进 / 菜单 / 输入 / 选项行 / 统计格 / 科目胶囊） |
| DesignSystem/Backdrop.swift | 151 | WindowMetrics, ScreenBackdrop, FlowBackground, WindowBackground |
| Services/Grader.swift | 339 | GradeResult, Grader |
| Services/AIClient.swift | 264 | AIError, AIClient |
| Services/AIGrade.swift | 149 | AIVerdict, AIGrade |
| Services/AIGen.swift | 118 | AIGen |
| Services/WebDAV.swift | 180 | DavError, WebDAVClient |
| Services/CRunner.swift | 85 | CRunOutcome, CRunner |
| Services/Markup.swift | 241 | Markup, MarkupText, MarkupImages |
| Services/SampleBank.swift | 96 | SampleBank |
| Features/Home/HomeView.swift | 305 | PaperTags, HomeView, PaperDetailView |
| Features/Home/HomeViewModel.swift | 92 | HomeViewModel, PaperDetailViewModel |
| Features/Import/ImportView.swift | 94 | ImportView |
| Features/Import/ImportViewModel.swift | 86 | ImportViewModel |
| Features/Quiz/QuizView.swift | 411 | QuizView |
| Features/Quiz/QuizViewModel.swift | 470 | QuizViewModel |
| Features/Quiz/ResultView.swift | 186 | ResultView |
| Features/Quiz/ResultViewModel.swift | 94 | ResultViewModel |
| Features/WrongBook/WrongBookView.swift | 200 | WrongBookView |
| Features/WrongBook/WrongBookViewModel.swift | 220 | WrongBookViewModel, WrongDetailViewModel |
| Features/WrongBook/WrongDetailView.swift | 121 | WrongDetailView |
| Features/Records/RecordsView.swift | 128 | RecordsView |
| Features/Records/RecordsViewModel.swift | 49 | RecordsViewModel |
| Features/AI/AIContext.swift | 14 | AIContext |
| Features/AI/AIHubView.swift | 105 | AIHubView |
| Features/AI/AIHubViewModel.swift | 72 | AIHubViewModel |
| Features/AI/AITutorView.swift | 193 | AITutorView |
| Features/AI/AITutorViewModel.swift | 208 | AITutorViewModel |
| Features/Settings/SettingsView.swift | 374 | SettingsView |
| Features/Settings/SettingsViewModel.swift | 268 | SettingsViewModel |
| Features/Settings/ThemePickerView.swift | 45 | ThemePickerView |
| Features/Settings/BackupFile.swift | 30 | BackupFile |
| Features/Code/CCodeView.swift | 279 | CodeAnswerView |
| Features/Code/CodeRunnerModel.swift | 41 | CodeRunnerModel |
| Features/Handwriting/HandwritingView.swift | 183 | HandwritingModel, HandwritingCanvas |
| **Swift 合计** | **9412** | 49 个文件 |
| CInterpreter/zyc_runner.c | 269 | zyc_run_c, zyc_free_result |
| CInterpreter/picoc/* | ~10600 | picoc 引擎源码（26 个 .c / .h） |

---

*文档由 AI 辅助分析仓库生成，建议与源码交叉阅读。*
