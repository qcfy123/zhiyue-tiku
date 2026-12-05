# 智阅题库 · iOS 打包与安装指南

网页本身双击就能用；这一份是把网页装成 iPhone / iPad 上「像 App 一样」的 `.ipa` 的完整流程。

壳工程已经写好并放进 `ios/`：原生 `WKWebView` 载入网页，原生侧实现 iCloud 云盘读写桥。**网页里的代码一行都不用改**，打包时脚本会自动把根目录的 `自动批改网页.html` 塞进包里的 `www/index.html`。

---

## 1. 三种出包方式，先选一条

| 方式 | 需要什么 | 出什么 | 适合谁 |
| --- | --- | --- | --- |
| **GitHub Actions**（推荐） | 一个 GitHub 账号 | 未签名 `.ipa`，自己签名安装 | 手上只有 Windows 电脑 |
| Mac 本地脚本 | 一台装了 Xcode 的 Mac | 未签名 `.ipa`，或已签名 `.ipa` | 有 Mac |
| Xcode 直接跑真机 | Mac + 数据线 | 直接装到设备（无 ipa 文件） | 想马上在手机上试 |

三条路的包内容完全一样，区别只在「谁来编译、谁来签名」。

---

## 2. 方式一：GitHub Actions 出包（Windows 也能用）

编译在 GitHub 的 macOS 机器上跑，你的电脑只需要浏览器。

### 2.1 建仓库并推上去（只需一次）

1. GitHub 新建一个仓库，建议 **Private**（题库数据不进仓库，只有网页和工程）。
2. 在本工作区根目录执行：

```bash
git init
git add .
git commit -m "智阅题库 初版"
git remote add origin https://github.com/你的用户名/仓库名.git
git branch -M main
git push -u origin main
```

> 分支必须叫 `main` 或 `master`，工作流只监听这两个分支。
> 免费额度：公开仓库跑 Actions 不计费；私有仓库每月 2000 分钟，macOS 按 10 倍折算 ≈ 200 分钟，一次打包约 2–4 分钟，够用 50 次以上。

### 2.2 触发打包

两种触发方式，效果一样：

- **自动**：往 `main` 推一次改动，且改动涉及 `自动批改网页.html`、`ios/` 下任何文件、或工作流文件本身 → 自动开跑。
- **手动**：仓库页面 → **Actions** → 左侧「构建 iOS 安装包」→ 右上 **Run workflow** → 选 `main` → 运行。

### 2.3 下载产物

1. 进 **Actions** → 点最新那次运行（绿色对勾）。
2. 页面底部 **Artifacts** → 下载 `ZhiyueTiku-ipa-r<构建号>.zip`。
3. 解压得到 `ZhiyueTiku-unsigned.ipa`。

包里已经校验过网页：日志里有一行「包内网页字节: xxx」，正常是 25 万字节上下。若这行报错，说明网页没打进包，先看「编译」那一步的日志。

---

## 3. 方式二：Mac 本地出包

```bash
sh ios/build-ipa.sh                # 出未签名 ipa
sh ios/build-ipa.sh 你的TeamID     # 用你的开发者账号签名，可直接装
```

产物在 `out/ZhiyueTiku-unsigned.ipa`。脚本会自己找根目录第一个 `.html`，打印字节数，确认网页确实进包了。

---

## 4. 方式三：Xcode 直接装真机（调试最快）

```bash
open ios/ZhiyueTiku.xcodeproj
```

Xcode → 左上选中 `ZhiyueTiku` scheme → 选你的 iPhone → **Signing & Capabilities** 里选自己的 Team → ⌘R。
第一次装完要在 iPhone「设置 → 通用 → VPN 与设备管理」里信任你的开发者证书。

---

## 5. 装到 iPhone

### 5.1 Sideloadly（Windows / Mac 都能用，最省事）

1. 电脑装 **iTunes**（微软商店版即可）和 **Sideloadly**（<https://sideloadly.io>）。
2. iPhone 用数据线连电脑，解锁并点「信任此电脑」。
3. Sideloadly 里：**IPA** 选刚下载的 `ZhiyueTiku-unsigned.ipa`；**Apple ID** 填你的 Apple ID（免费账号即可）；点 **Start**。
4. 提示输入密码时，如果开了双重认证，用它给的「App 专用密码」页面生成一个填进去。
5. 装完在 iPhone「设置 → 通用 → VPN 与设备管理 → 开发者 App」里点**信任**，桌面才能打开。

### 5.2 AltStore / SideStore（能自动续签）

AltStore 需要电脑常驻 AltServer 做续签；SideStore 可以脱离电脑自签。两者都要先按官网装好再导入 ipa。适合不想每 7 天插线的人。

### 5.3 免费账号的硬限制（重要）

| 项 | 免费 Apple ID | 付费开发者（99 美元/年） |
| --- | --- | --- |
| 有效期 | **7 天**，到期要重签 | 1 年 |
| 同时装的 App | 3 个 | 不限 |
| **iCloud 能力** | **不支持** | 支持 |
| 推送 / 后台能力 | 不支持 | 支持 |

**关键点：免费账号签名时不能带 iCloud 能力，带上会直接签名失败**（报错大意：Personal development teams do not support the iCloud capability）。所以免费账号要走下面 6 里的「去掉 iCloud」版本。

---

## 6. 免费账号：去掉 iCloud 能力的版本

去掉之后应用并不是废的：

- 应用内数据正常存本地，**同步形态自动退化为「应用本地（未启用 iCloud）」**，网页里的「🍎 iCloud 云同步」照样能看状态。
- `Info.plist` 已开 `UIFileSharingEnabled`，应用沙盒的 `Documents` 在「文件」App 里可见：**我的 iPhone → 智阅题库**。
- 于是可以手动搬：应用里「⬇ 导出全部文件」→ 存到「文件」App 的 iCloud 云盘；换设备时「⬆ 从文件导入」。够用，只是不自动。

**操作（Xcode 里，30 秒）**

1. 打开 `ios/ZhiyueTiku.xcodeproj` → 选中 target `ZhiyueTiku` → **Signing & Capabilities**。
2. 找到 **iCloud** 那一块，点右上角 **×** 删掉（这会同时从工程里移除 entitlements 引用）。
3. 如果提示 Bundle ID 冲突，把 **Bundle Identifier** 改成 `com.你的名字.zhiyuetiku`（唯一即可）。
4. 选自己的 Team，⌘R 装真机，或在 **Product → Archive → Distribute → Development** 导出 ipa。

命令行打包时也同理：`sh ios/build-ipa.sh 你的TeamID` 前先按上面删掉 iCloud 能力。

> 想要「三台设备自动同步 iCloud」，就必须付费开发者账号（99 美元/年）——这是 Apple 的账号策略，不是本项目限制。

---

## 7. 每次改了网页，怎么更新到手机上

**流程（3 步）**

1. 我改完 `自动批改网页.html`，你把改动提交并推上去：
   ```bash
   git add -A && git commit -m "更新网页" && git push
   ```
2. GitHub Actions 自动重编译，出新的 `ZhiyueTiku-ipa-r<新构建号>.zip`。
3. 下载新 ipa，Sideloadly **直接覆盖安装**（不要先卸载）——同 Bundle ID 覆盖安装会保留应用内数据；iCloud 里的数据本来就独立于安装包。

**想省掉 git 命令**：在 GitHub 仓库页面上直接拖拽上传新的 `自动批改网页.html`（Add file → Upload files → Commit），同样触发自动打包。

**数据安全**：升级包不碰 `Documents`，也不碰 iCloud 云盘里的「智阅题库」。真怕丢，升级前先在应用里「⬇ 导出全部文件」留一份。

---

## 8. 应用内部是怎么跑网页的（了解即可）

- 应用**不是**用 `file://` 直接打开网页，而是在本机 `127.0.0.1:47100` 起了一个只读小服务，用 `http://127.0.0.1:47100/index.html` 载入（`ios/ZhiyueTiku/LocalServer.swift`）。
- 原因：WKWebView 里 `file://` 是不透明源，`localStorage` 可能抛 SecurityError 或被系统清理——而题库、记录、错题全存在这里。换成 http 源之后，存储、剪贴板、下载都和桌面浏览器一致。
- 端口是**写死的 47100**：本地存储按「源」隔离，换端口等于换一份空数据。端口被占用时应用会自动重试，仍失败才退回 `file://`（那种情况下数据可能存不住，请检查是否别的东西占了 47100）。
- 刘海屏 / 灵动岛：应用把 `env(safe-area-inset-top)` 交给页面（`html.ios-shell`），顶栏、考试页固定头、抽屉、提示条都会自动让出状态栏；网页在浏览器里打开时这个类名不存在，布局与原来完全一致。

## 9. 常见问题

- **任务一直卡在 `Waiting for a runner to pick up this job...`（超过 5 分钟）**：`runs-on` 用了已退役的镜像标签。退役不是报错，是「没这台机器」——任务只会永远排队。截至现在：`macos-13` 2025-12-04 退役，`macos-14` 2026-11-02 退役。改用 `macos-15`，或直接写 `macos-latest`（永远指向在维护的镜像）。正常排队几十秒到两分钟。
- **报错 `The configuration 'macos-14-arm64-us-xl' is not supported`**：标签失效后被映射到了「更大规格运行器」，而那需要 Team/Enterprise 付费计划，个人账号用不了。同类报错只要看后缀：带 `-xl`、`-large`、`-arm64-us-` 的都是付费规格。把 `runs-on` 写成一个当前在维护的裸标签（`macos-15` 或 `macos-latest`）即可。
- **Actions 报 `test -d ... ZhiyueTiku.app` 失败**：编译真的失败了，往上翻「编译」步骤，找第一处 `error:`。常见是 pbxproj 被手动改坏，把 `ios/` 整个还原即可。
- **Sideloadly 报 `Unable to install` / 卡在 Generating**：多为 Apple ID 触发了风控或双重认证密码填错；改用 App 专用密码，或在 iPhone 上先登录一次 iCloud。
- **装上打不开，闪退**：九成是没在「设置 → 通用 → VPN 与设备管理」里信任证书。
- **7 天后打不开**：免费签名到期，重新 Sideloadly 覆盖安装一次即可（数据不丢）。
- **应用里白屏**：说明 `www/index.html` 没进包。回 Actions 日志看「包内网页字节」，或本地 `ls ios/../*.html` 确认网页在根目录。
- **想改 App 名字**：`ios/ZhiyueTiku/Info.plist` 的 `CFBundleDisplayName`。
- **想改 App 图标**：工程里目前没有图标资源，装出来是系统默认图标。要换：在 Xcode 里给 target 加 `Assets.xcassets`，塞 1024×1024 的 `AppIcon`，Build Settings 里 `ASSETCATALOG_COMPILER_APPICON_NAME` 填 `AppIcon`。
- **想改启动画面**：`Info.plist` 的 `UILaunchScreen`（现在是纯色，可加 `UIImageName` 放一张图）。
- **Bundle ID 冲突（已被占用）**：改 `ios/ZhiyueTiku.xcodeproj/project.pbxproj` 里两处 `PRODUCT_BUNDLE_IDENTIFIER`，entitlements 里的容器 ID 是 `iCloud.$(CFBundleIdentifier)`，会自动跟着变。
