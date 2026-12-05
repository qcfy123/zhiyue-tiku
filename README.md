# 智阅题库 · 自动批改考试网页

一个**单文件、零依赖、离线可用**的做题与自动批改系统。导入自己的题库（JSON / CSV），就能练习、模拟考试、自动判分、收集错题，并同步到 iCloud 云盘在电脑 / 手机 / 平板之间共用。

同一份网页既能直接用浏览器打开，也能被打包成 iPhone / iPad 应用（工程已备好，云端一键出包）。

---

## 目录

- [这个项目解决什么问题](#这个项目解决什么问题)
- [功能一览](#功能一览)
- [快速开始](#快速开始)
- [题目格式](#题目格式)
- [两种做题模式](#两种做题模式)
- [判分规则](#判分规则)
- [错题集](#错题集)
- [成绩与报告](#成绩与报告)
- [数据存在哪里 / 云同步](#数据存在哪里--云同步)
- [打包成 iOS 应用](#打包成-ios-应用)
- [iOS 原生版](#ios-原生版swiftui)
- [目录结构](#目录结构)
- [技术实现](#技术实现)
- [本地自测](#本地自测)
- [常见问题](#常见问题)
- [版本演进](#版本演进)
- [文件清单](#文件清单)

---

## 这个项目解决什么问题

市面上的刷题软件要么题库格式锁死、要么强制联网、要么按科目收费。这个项目的定位是：**题库是你的文件，程序是你的浏览器，数据在你的云盘**。

- 老师 / 学生自己出题，导进去就能考，考完立刻出分和解析；
- 不想装 App：双击网页就能用，断网也能用；
- 想装 App：同一份网页打进 iOS 安装包，图标进桌面、全屏无地址栏；
- 多设备共用一份题库：数据落在你自己的 iCloud 云盘里，不经过任何第三方服务器。

## 功能一览

| 模块 | 能力 |
| --- | --- |
| 题库导入 | JSON / CSV 两种格式；中文表头、题型别名、选项前缀自动容错；多套试卷一次导入 |
| 练习模式 | 边做边判，即时出解析；可标记待回看；答题卡跳题；随时退出不扣分 |
| 考试模式 | 整卷倒计时、自动交卷、答题卡、标记、切屏离开提醒、交卷前二次确认 |
| 自动批改 | 单选 / 多选 / 判断 / 填空 / 简答五种题型，按题给分并汇总；填空与大题可选 AI 复核（仅判错题或全部） |
| 错题集 | 自动收集（可关闭）+ 手动添加；按题型归档；支持从错题重练 |
| 成绩记录 | 每次作答存档，含得分、正确率、用时、逐题明细 |
| 题目解析 | 每题可带解析；可接入 AI 做逐题讲解 |
| AI 辅导 | 题干 + 你的作答 + 标准答案一起发给模型，逐题讲考点与错因，可连续追问；按题记忆对话（再打开接着聊）；网页版 Key 存加密保险库，原生版存系统钥匙串 |
| 云同步 | iCloud 云盘三形态：iOS 应用内、桌面浏览器文件夹授权、导出数据包 |
| 外观 | 12 套配色主题（含午夜纯黑、高对比）+ 跟随系统深浅色；手机、平板、电脑自适应；刘海屏安全区适配 |
| 打包 | 内置 iOS 工程与 GitHub Actions 工作流，Windows 也能出 ipa |

## 快速开始

**方式一：直接用（零配置）**

1. 下载 `自动批改网页.html`；
2. 双击用浏览器打开（推荐 Edge / Chrome / Safari 新版）；
3. 首页点「导入题库」，选 `示例题库.json` 先跑一遍，熟悉流程后再导入自己的题目。

**方式二：装到 iPhone / iPad**

见 [打包成 iOS 应用](#打包成-ios-应用)，全流程不需要 Mac。

> 首次打开会询问是否开启云端同步，可以选「稍后再说」，全部功能照常可用，数据先存在本机。

## 题目格式

完整规范见 [`题目格式规范.md`](题目格式规范.md)，这里给最小可用版本。

### JSON（推荐）

```json
{
  "papers": [
    {
      "id": "paper-1",
      "title": "数据结构 · 第一章测验",
      "duration": 45,
      "description": "线性表与复杂度",
      "questions": [
        {
          "id": "q1",
          "type": "single",
          "question": "下列时间复杂度中，随 n 增长最快的是？",
          "options": ["O(log n)", "O(n)", "O(n log n)", "O(n²)"],
          "answer": "D",
          "score": 5,
          "explanation": "n² 是平方级，增长最快。",
          "tags": ["复杂度"]
        },
        {
          "type": "multi",
          "question": "以下属于线性结构的是？",
          "options": ["数组", "链表", "二叉树", "栈"],
          "answer": "ABD",
          "score": 10
        },
        {
          "type": "judge",
          "question": "栈是先进先出的结构。",
          "answer": false,
          "score": 5
        },
        {
          "type": "fill",
          "question": "队列遵循 ___ 原则，栈遵循 ___ 原则。",
          "answer": "先进先出||后进先出",
          "score": 10
        },
        {
          "type": "short_answer",
          "question": "简述哈希冲突的两种常见解决办法。",
          "answer": "开放定址|链地址|再哈希",
          "score": 20
        }
      ]
    }
  ]
}
```

顶层也可以直接是一个题目数组，此时试卷名自动取「未命名试卷」。

### CSV（适合从 Excel 导出）

```csv
paper,paper_title,duration,id,type,question,options,answer,score,explanation,tags
p1,数据结构 · 第一章,45,q1,single,下列时间复杂度中增长最快的是？,O(log n);O(n);O(n log n);O(n²),D,5,n² 是平方级,复杂度
p1,数据结构 · 第一章,45,q2,multi,以下属于线性结构的是？,数组;链表;二叉树;栈,"ABD",10,,线性表
```

要点：

- `paper` 列相同的行归为同一套试卷；`paper_title` / `duration` 取该组第一行的值；
- `options` 与 `tags` 用**分号**分隔；含逗号或换行的单元格用英文双引号包裹；
- 中文表头同样可用：试卷 / 试卷标题 / 时长 / 编号 / 题型 / 题干 / 选项 / 答案 / 分值 / 解析 / 标签；
- 编码自动识别 UTF-8 与 GBK，分隔符自动识别逗号 / 分号 / Tab / 竖线。

### 题型与答案写法

| type | 中文叫法 | 答案怎么写 |
| --- | --- | --- |
| `single` | 单选 | 一个大写字母，如 `C` |
| `multi` | 多选 | 连写或逗号分隔，如 `ABD` / `A,B,D` |
| `judge` | 判断 | `true` / `false`（也认 对错、√×、T/F、A/B） |
| `fill` | 填空 | 多空用 `||` 分隔，同一空多个可接受答案用 `|` 分隔 |
| `short_answer` | 简答 | 关键词用 `|` 分隔，按命中比例给分 |

题干里的空位统一写 `___`（三个下划线），顺序与答案一一对应。题干支持少量 HTML：`<br>`、`<sub>`、`<sup>`、`<img>`。

网页版按 HTML 渲染；原生版把同样的标记转成纯文本——`<br>` 变换行、`<sub>/<sup>` 变 Unicode 上下标（如 H₂O、x²）、`&nbsp;` 等实体解码、`<img src>` 用 `AsyncImage` 真正加载（失败显示「图片加载失败」）、多行带 `|` 的表格自动换等宽字体对齐。

## 两种做题模式

| 维度 | 练习模式 | 考试模式 |
| --- | --- | --- |
| 计时 | 正计时，不强迫交卷 | 倒计时，到点自动交卷 |
| 判分时机 | 每题作答后立刻判 | 交卷后统一判 |
| 解析 | 立即可看 | 交卷后可看 |
| 跳题 | 自由 | 自由，但答题卡会标未答 |
| 标记 | 支持 | 支持（学习通同款小旗子） |
| 中途退出 | 随时退出，已答记录保留 | 二次确认，未交卷不记成绩 |
| 切屏离开 | 不干预 | 提示已离开考试页面 |
| 适用 | 日常刷题、背题 | 模拟考、限时自测 |

考试模式的交互刻意对齐学习通：左上角退出、中间进度、右上角倒计时与答题卡、底部上一题 / 下一题、答题卡上用颜色区分已答 / 未答 / 已标记 / 答错。

## 判分规则

- **单选**：字母完全一致才得分；
- **多选**：全对得满分，少选按比例给分，多选或错选不得分；
- **判断**：布尔值一致才得分，导入时已统一归一化；
- **填空**：逐空比对，忽略首尾空格与全半角差异，命中任意一个可接受答案即算对；
- **简答**：按关键词命中比例折算，命中不足阈值给部分分。

开启「填空 / 大题 AI 批改」后，这两类题会在本地判分之外多一道 AI 复核：模型只回「判定 / 得分 / 理由」三行，判对但给分过低时按满分的 60% 兜底，判错却给到及格线时压回 50%，避免判词与分数自相矛盾。复核范围可选「仅复核判错的题」（默认，省调用）或「全部交 AI」。没有配置模型时整条链路跳过，判分结果与不开启时完全一致。

总分取各题 `score` 之和；试卷未写 `totalScore` 时自动计算。

## 错题集

- **自动收集**：练习或考试中答错的题自动进错题集，可在设置里一键关闭（`wrong.autoCollect`）；
- **手动添加**：任意题目都能手动加入，适合「蒙对但不会」的题；
- **按题型归档**：错题按题型分文件保存，便于专项突破；
- **重练**：从错题集直接组一套卷重做，答对后可移出。

## 成绩与报告

每次交卷生成一条记录：试卷名、模式、得分、总分、正确率、用时、逐题对错。记录可回看、可删除，也可在报告页看整体趋势。

## 数据存在哪里 / 云同步

所有数据默认存在浏览器本地存储（localStorage）。开启云同步后，会额外在你的 iCloud 云盘里维护一份同构数据：

```
智阅题库/
├── meta.json              版本与同步元信息
├── papers/
│   ├── index.json         试卷目录
│   └── <试卷id>.json      单套试卷
└── wrong/
    ├── wrong-book.json    错题总表
    └── by-type/           按题型拆分的错题
```

三种形态，程序自动选择：

| 形态 | 何时启用 | 怎么授权 |
| --- | --- | --- |
| 应用内（iOS） | 在打包后的 App 里打开 | 自动，走原生 iCloud 容器 |
| 文件夹（桌面浏览器） | Chrome / Edge 桌面版 | 点「选择云盘文件夹」，授权一次后长期有效 |
| 数据包（兜底） | Safari 或任何不支持前两者的环境 | 导出 / 导入一个数据文件，自行放进「文件」App |

设置里可开关自动同步；手动同步有「⬆ 上传」「⬇ 下载」两个按钮，冲突时以较新的记录为准。

### 另一个后端：WebDAV

没有 iCloud、或要在 Windows / 安卓上也自动同步，就把同步方式切成「WebDAV」，指向任意兼容 WebDAV 的网盘：

| 服务 | 服务器地址写法 | 密码 |
| --- | --- | --- |
| 坚果云 | `https://dav.jianguoyun.com/dav` | 「安全选项 → 添加应用密码」生成的应用密码，登录密码无效 |
| 群晖 | `http://域名:5005` | WebDAV Server 套件里建的账号密码 |
| Nextcloud | `https://域名/remote.php/dav/files/用户名` | 同上 |

WebDAV 与 iCloud 共用同一套目录结构（`papers/`、`wrong/`），随时切换不丢数据；云端根目录默认 `zhiyue-tiku`，可改。

**网页版的双击打开限制**：直接双击 HTML 时页面源是 `file://`，浏览器会拦掉跨域 WebDAV 请求。两种解法：①「CORS 中转地址」填 `https://corsproxy.io/?url={url}` 这类中转（`{url}` 会被替换成真实地址，密码会经第三方，介意就自建 Cloudflare Worker 反代）；②本地起静态服务再打开：`python -m http.server 8000` 然后访问 `http://127.0.0.1:8000/自动批改网页.html`。**原生版不受此限**，走系统网络层直连。

## 打包成 iOS 应用

完整步骤见 [`iOS打包指南.md`](iOS打包指南.md)。摘要：

1. 把仓库推到 GitHub；
2. Actions 里跑「构建 iOS 安装包」，云端 macOS 编译，产出未签名 ipa；
3. Windows 上用 Sideloadly 签名装机，或用 AltStore / SideStore 续签。

三点必须知道：

- **免费 Apple ID 签名**：7 天有效、最多 3 个自签 App、**不支持 iCloud 能力**（要 iCloud 需 99 美元/年的付费开发者账号）；
- **运行器标签会退役**：`macos-13` 已于 2025-12-04 退役、`macos-14` 已于 2026-11-02 退役，工作流当前用 `macos-15`。用退役标签的典型表现是任务永远停在「Waiting for a runner」，或报 `The configuration ... is not supported`；
- **每次改网页只需重新出包**：网页在构建时被复制进 App 的 `www/index.html`，覆盖安装不丢数据。

## iOS 原生版（SwiftUI）

仓库里同时存在两套 iOS 产物，用途不同：

| | 网页壳（`ios/`） | 原生版（`ios-native/`） |
| --- | --- | --- |
| 实现 | WKWebView 载入单文件网页 | SwiftUI 全原生重写，不加载网页 |
| 数据 | 网页 localStorage + 原生 iCloud 桥 | 本机 Documents 下的 `tiku/data.json`，可被「文件」App 直接看到 |
| 同步 | iCloud（走网页里的 Cloud 抽象） | 本机为主 + WebDAV（URLSession 直连，无需中转） |
| 出包 | `.github/workflows/build-ipa.yml` | `.github/workflows/build-native-ipa.yml` |

原生版覆盖网页版的全部功能：题库导入（JSON / CSV / 粘贴 / 文件 App / 内置示例）、练习与考试双模式、五种题型判分、错题集（自动收集 / 掌握标记 / 按题型筛选）、成绩记录与逐题明细、设置项（主题、字号、乱序、判分规则、错题上限）、WebDAV 上传下载、AI 讲解。

AI 讲解在原生版里是「设置 → AI 辅导」+ 三处入口（练习判分卡、成绩单逐题、错题详情）：

- 三种接口格式与网页版一致：通用 OpenAI 兼容（`/chat/completions`）、DeepSeek 官方、百炼 qwen 原生（`/services/aigc/text-generation/generation`，带 `X-DashScope-SSE`）；Base URL 留空即用各家默认值。
- 模型列表可一键抓取（先试 `base/models`，非 qwen 再试 `base/v1/models`），也可手填；温度 0–2 可调；系统人设可改。
- 请求走 `URLSession.shared.bytes(for:)` 逐行读 SSE，增量渲染到气泡里，可以接着追问，回答支持长按复制。
- API Key 存系统钥匙串（service `com.zhiyue.tiku.ai`），不进 `data.json`、不进备份、不随 WebDAV 同步，换设备需要重填一次。

判分引擎与网页版逐条对齐：填空全角转半角、中文标点归一、忽略大小写与空格、按空给分、宽松包含匹配；多选漏选半分；判断接受 `A/B`；简答按关键词命中率或阈值给分，也可切纯人工批阅。

构建：

```bash
cd ios-native
xcodegen generate                       # 由 project.yml 生成工程，不需要手写 pbxproj
xcodebuild -project ZhiyueTikuNative.xcodeproj -scheme ZhiyueNative \
  -configuration Release -sdk iphoneos -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO build
```

或在 Actions 里跑「构建 iOS 原生安装包」，产物是 `ZhiyueNative-unsigned.ipa`。

### 装到手机（手上没有 Mac 也行）

1. 打开仓库 **Actions** → 左侧「构建 iOS 原生安装包」→ 最近一次绿色运行，页面底部 **Artifacts** 下载 `ZhiyueNative-ipa-rN.zip`。
2. 解压得到 `ZhiyueNative-unsigned.ipa`（约 520 KB，内部 `Payload/ZhiyueNative.app` 可执行文件 2.2 MB）。
3. Windows 上装 [Sideloadly](https://sideloadly.io/)，用数据线连 iPhone，把 ipa 拖进去，填自己的 Apple ID 自签（免费账号签名 7 天到期，付费开发者账号 1 年）。
4. 手机上首次打开会提示不受信任：**设置 → 通用 → VPN 与设备管理 → 开发者 App** 里信任一次。
5. 打开 App，「文件」App 的 **我的 iPhone → ZhiyueTiku** 里就能看到 `data.json`，可以直接拷进拷出。

已核对的产物信息：Bundle ID `com.zhiyue.tiku`（与网页壳一致，装到手机上会覆盖升级而不是并存；想并存就把 `ios-native/project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER` 改回 `com.zhiyue.tiku.native` 再出包），最低系统 iOS 16.0，支持 iPhone 与 iPad，`UIFileSharingEnabled` 已开，ATS 允许明文（WebDAV 走 http 的群晖也能连）。

## 目录结构

```
.
├── 自动批改网页.html            主程序（单文件，全部功能）
├── 使用说明.md                  面向使用者的功能说明
├── 题目格式规范.md              题库 JSON / CSV 完整规范
├── iOS打包指南.md              出包与装机全流程
├── 示例题库.json                示例数据（含五种题型）
├── 示例题库.csv                 示例数据（表格版）
├── 一键推送到GitHub.bat         双击即可把本目录推到仓库
├── 一键推送到GitHub.ps1         上面那个批处理调用的脚本
├── icon/                        应用图标成品（1024 / 180 / 192 / 512）
├── tools/make-icon.py           图标生成脚本（Pillow 绘制，可重跑）
├── ios/
│   ├── ZhiyueTiku.xcodeproj/    Xcode 工程
│   ├── ZhiyueTiku/
│   │   ├── AppDelegate.swift
│   │   ├── WebViewController.swift   WKWebView 容器 + 原生桥注入
│   │   ├── CloudStore.swift          iCloud 容器读写
│   │   ├── LocalServer.swift         本机 127.0.0.1:47100 只读服务
│   │   ├── Assets.xcassets/          AppIcon（1024 单尺寸）
│   │   ├── Info.plist
│   │   └── ZhiyueTiku.entitlements
│   └── build-ipa.sh             Mac 本地出包脚本
├── ios-native/                  SwiftUI 原生版（另一套产物）
│   ├── project.yml              xcodegen 描述，生成工程用
│   ├── Support/Info.plist
│   └── ZhiyueNative/
│       ├── App.swift            @main + 四页 TabView
│       ├── Models.swift         题目 / 试卷 / 错题 / 记录模型
│       ├── Settings.swift       设置项与默认值
│       ├── Grader.swift         判分引擎（与网页版逐条对齐）
│       ├── Store.swift          本地存储 + 导入 + 交卷 + WebDAV 同步
│       ├── WebDAV.swift         WebDAV 客户端（含中转地址拼接）
│       ├── HomeView.swift       题库列表 / 试卷详情
│       ├── ImportView.swift     导入（文件 / 粘贴 / 示例）
│       ├── QuizView.swift       练习与考试答题
│       ├── ResultView.swift     成绩单
│       ├── WrongBookView.swift  错题集
│       ├── RecordsView.swift    做题记录
│       ├── AIClient.swift       AI 客户端（三种接口格式 / SSE 流式 / 非流式批改）
│       ├── AIGrade.swift        填空与大题的 AI 复核（判定解析 + 给分兜底）
│       ├── AITutorView.swift    AI 讲解面板（按题持久化对话）
│       ├── Markup.swift         题库 HTML 标记转纯文本（换行 / 上下标 / 实体 / 图片）
│       ├── Theme.swift          12 套配色 + 跟随系统 + 主题修饰符
│       ├── Assets.xcassets/     AppIcon（1024 单尺寸）
│       └── SettingsView.swift   设置（主题色卡 / AI 批改 / 清空对话）
└── .github/workflows/
    ├── build-ipa.yml            网页壳出包
    └── build-native-ipa.yml     原生版出包
```

## 应用图标

图标是纯代码画出来的，没有 Figma 源文件——改一行参数重跑脚本就能出新版：

| 内容 | 位置 |
| --- | --- |
| 成品（1024 / 180 / 192 / 512） | `icon/` |
| 生成脚本 | `tools/make-icon.py` |
| iOS 两套工程 | `ios/ZhiyueTiku/Assets.xcassets/`、`ios-native/ZhiyueNative/Assets.xcassets/` |
| 网页 favicon | `自动批改网页.html` 第 10 行的 data URI（SVG + 180px PNG，无外部请求） |

设计取「智」字而不是书本或答题卡：应用内的品牌标记就是这个字，图标和首屏能对上；右下角橙色对勾代表自动批改。底色是蓝紫对角渐变，与界面主色同一套。

要改的地方：

- 底色：`tools/make-icon.py` 的 `background()` 里 `c1 / c2 / c3` 三个 RGB 常量；
- 字形字号：「智」在 `build()` 里由 `font(1060)` 决定，字体依次找微软雅黑 Bold → 苹方 → Noto CJK；
- 对勾徽标：`check_badge()` 的圆心比例 `(0.792S, 0.782S)` 与半径 `168`。

重跑后把 `icon/AppIcon-1024.png` 覆盖到两个 asset catalog（文件名必须一致），再出一次包，桌面才会换图标。App Store 要求图标不能带 alpha 通道，脚本输出的就是 RGB。

## 技术实现
- **零依赖**：没有构建步骤、没有 npm、没有外部 CDN，双击即用，断网可用；
- **单文件**：HTML / CSS / JS 全部内联，方便分发和塞进 App 包；
- **存储分层**：题库、记录、错题、设置都在 localStorage；`Cloud` 是一层统一抽象，向下屏蔽「原生桥 / 文件夹句柄 / 数据包」三种后端；
- **不做服务端**：没有任何请求发往第三方，云同步直接对 iCloud 云盘的目录读写；
- **不用 file:// 加载**：iOS 容器里 WKWebView 用 `file://` 属于不透明源，localStorage 可能被拒或被清理，所以由原生起一个 `127.0.0.1:47100` 的只读服务，用 http 源载入。端口写死是故意的——本地存储按源隔离，换端口等于换一份空数据；
- **安全区适配**：应用内给 `html` 加 `ios-shell` 类，把 `env(safe-area-inset-top)` 传给顶栏、考试固定头、答题卡抽屉与提示条；浏览器里该类不存在，布局完全不受影响。

## 本地自测

```bash
# 语法检查
node --check 自动批改网页.html
```

界面验证用无头浏览器截图对照即可：

```bash
msedge --headless=new --window-size=390,844 --screenshot=手机.png 自动批改网页.html
msedge --headless=new --window-size=1200,820 --screenshot=桌面.png 自动批改网页.html
```

## 常见问题

| 问题 | 原因与解法 |
| --- | --- |
| 导入后题目数是 0 | 表头不匹配或题型不在五种之内；对照 `题目格式规范.md` 的别名表 |
| 多选总是判错 | 答案用了小写或多余空格，导入时请用 `ABD` 这种大写连写 |
| 填空题全判错 | 空位用的是 `__` 或 `____`，统一改成三个下划线 `___` |
| 云端同步按钮点不动 | 浏览器不支持文件夹授权（Safari）或不支持文件系统接口，改用「导出 / 导入数据包」 |
| 换电脑后数据没了 | 本机存储不会跟着走，先在上一个设备点「⬆ 上传」，再到新设备「⬇ 下载」 |
| Actions 卡在 Waiting for a runner | 运行器标签已退役，改成 `macos-15` 或 `macos-latest` |
| 报 `The configuration ... is not supported` | 标签被映射成需要付费计划的更大规格运行器，同样改成 `macos-15` |
| 装上打不开 / 闪退 | 没在「设置 → 通用 → VPN 与设备管理」里信任证书 |
| 7 天后打不开 | 免费签名到期，重新覆盖安装一次，数据不丢 |
| 应用里白屏 | 网页没进包，看 Actions 日志里「包内网页字节」那一步 |

## 版本演进

| 版本 | 主要变化 |
| --- | --- |
| v1 | 题库导入、练习 / 考试双模式、自动批改、错题集、响应式界面 |
| v2 | 题库多卷管理、答题卡、成绩记录、AI 讲解、主题切换 |
| v2.1 | 抽出 `Cloud` 同步抽象层，支持文件夹授权与数据包导入导出 |
| v2.2 | 同步链路分层自检，失败时给出可操作的中文诊断报告 |
| v2.3 | 同步支持相对路径与同源部署，多设备共用同一份数据 |
| v2.4 | 全面转向 iCloud 云盘；新增 iOS 工程、原生桥、云端出包工作流 |
| v2.5 | 本机只读服务替代 file:// 载入；刘海屏安全区适配；出包指南与一键推送脚本 |
| v2.6 | 恢复 WebDAV 作为第二个同步后端（与 iCloud 并存、共用目录）；修同步卡片与设置项联动 |
| v2.7 | 主题 6→12（海盐蓝 / 樱花粉 / 北境灰蓝 / 森野墨绿 / 午夜纯黑 / 高对比）；AI 讲解按题持久化（每 60 题滚动淘汰、可单题清空）；填空与大题支持 AI 复核判分（含复核范围开关） |
| 原生 1.0 | SwiftUI 全原生重写：同一套判分引擎、题库 / 错题 / 记录 / 设置四页、WebDAV 同步、独立出包工作流 |
| 原生 2.7 | 与网页版对齐：12 套主题走 `Theme.swift` + 环境注入；对话按题存 `Store.chats`（60 题 / 40 条上限）；`AIGrade` 复核接入练习判分卡与交卷批改，练习态 AI 判错补进错题集 |
| 原生 2.7.1 | 修复含 HTML 标记的题库在原生版原样显示 `<br>` 的问题：新增 `Markup.swift` 统一转纯文本（块级换行、Unicode 上下标、实体解码、`|` 表格等宽），题干图片改用 `AsyncImage` 加载，AI 提示词同样先净化 |
| 原生 1.0.2（build 3） | 修 iOS 16.0 编译失败：`MarkupText` 表格分支用的 `.fontDesign(.monospaced)` 需要 16.1+，改为等价的 `.font(.system(.body, design: .monospaced))`；原生版与网页壳 App 版本号统一为 1.0.2 |
| 原生 1.0.1（build 2） | Bundle ID 与网页壳对齐（`com.zhiyue.tiku`，可覆盖升级安装）；同步设置去掉原生版无意义的 CORS 中转项；补齐 AI 讲解：三种接口格式、SSE 流式渲染、连续追问、模型列表抓取、Keychain 存 Key；`Settings` 改为宽容解码，旧数据与网页版备份不再因缺键整体回落 |

## 文件清单

| 文件 | 用途 |
| --- | --- |
| `自动批改网页.html` | 主程序，唯一需要分发的文件 |
| `使用说明.md` | 使用者视角的功能说明 |
| `题目格式规范.md` | 出题 / 导题时的权威格式 |
| `iOS打包指南.md` | 出包、签名、装机、更新的完整流程 |
| `示例题库.json` / `示例题库.csv` | 可直接导入的样例 |
| `ios-native/` | SwiftUI 原生版源码（`project.yml` + 19 个 Swift 文件） |
| `icon/` | 应用图标成品（含 1024 与三种网页尺寸） |
| `tools/` | 图标生成脚本 |

## 许可

本程序由个人使用ai辅助开发，题库内容版权归各自作者所有，本仓库只提供工具。
