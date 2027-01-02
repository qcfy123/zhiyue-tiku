# 智阅题库 Native 1.7.0 重构说明

> 对应开发文档《知阅题库 Native 版整体重构开发文档》v1.2（基线 1.6.2 / `8b6887c`）。
> 范围：`ios-native/` SwiftUI 原生 App + Widget；网页版与 `ios-legacy/` 未改动。
> 已确认决策：SQLite + GRDB 7.x 为 Native 唯一权威主存储；定制视觉（弃用玻璃材质）；既有功能全部保留；最低系统 iOS 26.0；仅 Native 升 1.7.0 / build 34。

## 1. 分层与目录

```
ios-native/ZhiyueNative/
  App/            ZhiyueApp / RootView（五入口壳：紧凑底部导航 + iPad 侧边栏）/ SystemIntegration
  Core/           Models / StudyModels / V16Models / StudySearch / ReviewScheduler / Grader …
  Data/
    Persistence/  AppDatabase(GRDB 连接/WAL/迁移)、PayloadBackend(增量 diff 保存 / 旧 JSON 兜底)、StoreLauncher(JSON→SQLite 迁移状态机)
    Repositories/ Repository 协议 + GRDB 实现（Paper/Attempt/Record/Chat/Study/Settings/Asset/SyncMeta）
    AppStore.swift（兼容门面：页面仍通过它读写，写盘走 PayloadBackend）
    CloudSync / BackupStore / ImportService / StudyStore / V16Store（同步、备份、导入与学习用例）
  DesignSystem/   ZYDesign（纸墨定制系统）+ 既有 Glass* 组件（旧页面继续使用）
  Features/       Home(今日指挥台/题库/学习/我的) / Quiz / AI / Review / WrongBook / Search / Settings …
  Services/       AIClient（SSE 事件流）/ WebDAV / BackupArchive / 解析器 / CInterpreter …
ios-native/ZhiyueNativeTests/   单元测试（迁移、仓储、判分、复习、搜索、备份、ZIP、合并）
```

- Feature 只依赖 `AppStore` 门面或 `AppRepositories` 协议；不直接接触 SQL 连接。
- `DataPayload` 仍是跨端交换契约（JSON / ZIP / WebDAV）；SQLite 表结构只在 Native 内部使用。

## 2. SQLite schema（migration `v1_initial`）

| 表 | 主键 / 索引 | 说明 |
|---|---|---|
| `papers` | `id`；`updatedAt`/`subject` | 试卷元数据 + 整卷 JSON（`payload`） |
| `questions` | `(paperId, questionId)`；`paperId, ord`/`type` | 题目派生行，供筛选与统计查询 |
| `wrong_items` | `id`；`paperId`/`mastered`/`key` | 错题 |
| `exam_records` | `id`；`endAt` | 答题记录头 |
| `record_items` | `(recordId, itemId)`；`questionRef` | 答题明细派生行 |
| `attempts` | `id`；`(paperId, mode)`/`savedAt` | 保存的作答进度 |
| `user_question_states` | `ref`；`isFavorite` | 收藏 / 笔记 / 难度 |
| `collections`, `collection_items` | `id` / `key`；`collectionId` | 专题与成员（保留墓碑字段） |
| `review_states`, `review_events` | `ref` / `id`；`nextReviewAt`、`questionRef, reviewedAt` | 复习当前状态与事件日志 |
| `daily_records` | `date` | 每日学习统计 |
| `chat_sessions`, `chat_messages` | `id` / `(sessionId, ord)`；`turnId` | AI 会话与消息（含失败/部分回答标记） |
| `knowledge_points`, `question_knowledge` | `id` / `key`；`questionRef` | 知识点与关联 |
| `ai_analyses` | `id`；`questionRef` | AI 错题分析 |
| `exam_plans` | `id`；`status`/`examAt` | 备考计划 |
| `assets` | `assetId`；`ownerRef`/`sha256` | 资源元数据（二进制仍在文件系统） |
| `app_meta` | `key` | 设置、通知、合并映射、模板、迁移状态与报告 |
| `sync_metadata` | `key` | 同步游标 / 诊断元数据 |

保存策略：`GRDBPayloadBackend` 在一次事务内按实体比对 JSON 与顺序（`ord`），只写变化行、删除消失行；`papers` / `wrong` / `records` 在 AppStore revision 未变化时跳过重建。`assetBlobs` 不进入主库。

## 3. 迁移与回滚

1. 首次启动：`StoreLauncher.boot` 打开数据库并执行编号 migration。
2. `bootstrap_state` 非 `completed` 且存在 `data.json`：
   - 备份 `data.json.pre-sqlite.bak`（原 `data.json` 永不改写）；
   - `in_progress` → 单事务整库写入 → 重读比对 `PayloadDigest`（各实体数量 + 主键集合 + 关键字段摘要）与 `PRAGMA integrity_check`；
   - 通过后写 `completed`、`migration-report.json`；失败写 `failed`、清空半成品表、回退旧 JSON 后端并提示，下次启动重试。
3. `data.json` 损坏：改名 `data.broken-<stamp>.json` 留档后以空库启动并提示；数据库损坏：改名 `zhiyue.sqlite.broken-<stamp>` 后重建，必要时回退 JSON 后端。
4. 回滚材料：`data.json` 与 `data.json.pre-sqlite.bak` 至少保留一个稳定版本周期，不自动清理。

## 4. 异步与交互

- **搜索**：`SearchViewModel.refreshResults()` 防抖后在后台执行 `QuestionSearchEngine.filter`，结果带过滤条件指纹与序号，过期结果不回写；练习按钮使用与当前条件一致的结果。
- **AI 流式**：`AIClient.streamChat` 为 `AsyncThrowingStream`，SSE 读取与解析在后台任务；`AITutorViewModel` 约 60ms 批量刷新气泡，停止 / 失败 / 完成立即提交。
- **首页**：`TodayDashboardViewModel` 按数据版本缓存 `DailyPlanSnapshot`，趋势与薄弱知识点在后台计算；首页卡片可显隐（`zy.home.hiddenCards`）。
- **备份 / 同步**：沿用 1.6.2 的后台任务、取消、SHA-256 校验与一次性提交；后端改为 SQLite 记录。

## 5. 定制界面（纸墨）

- 色彩：沿用 12 套主题 `pal`；卡片为实色纸面 + 细描边，强调块用主题色实底；不再使用玻璃材质、实时模糊与流动背景（旧页面注入 `flowBG = false`）。
- 字体：标题衬线、正文系统字体、数字等宽；所有交互控件 ≥ 44pt；状态配图标 + 文字。
- 导航：iPhone 底部 5 入口（首页 / 题库 / 学习 / AI / 我的）+ 自绘实色导航条；iPad 用 `NavigationSplitView`；每标签独立导航栈、多窗口独立标签状态；深链与快捷键映射到新入口。

## 6. 功能入口映射（全部保留）

| 功能 | 新入口 |
|---|---|
| 今日计划 / 继续练习 / 到期复习 / 快捷操作 / 学习反馈 / 备考倒计时 | 首页（今日学习指挥台） |
| 试卷列表 / 科目筛选 / 搜索 / 收藏夹 / 专题夹 / 专项练习 / 智能组卷 / 文档导入 / 导入题库 / 删除·改科目·清进度 | 题库 |
| 每日计划 / 间隔复习 / 复习历史 / 错题本 / 专项练习 / 智能组卷 / 收藏练习 / 专题夹 / 学习报告 / 知识点 / 备考计划 | 学习 |
| AI 答疑会话 / 错题分析 / 自由会话 / 新建会话 | AI |
| 完整备份与恢复 / 云同步与 WebDAV / 数据检查 / 导入题库 / 文档导入 / 学习提醒 / 备考计划 / 知识点 / 外观与主题 / 设置 | 我的 |
| 练习与考试 / 判分 / AI 复核 / 拍照与手写 / 编程题运行 | 试卷详情 → 答题页（原流程不变） |
| 多窗口独立窗口 | 系统多窗口 / `zhiyue://` 深链 / 快捷键 |

## 7. 验证

- `swift test` 不适用（App target 内源码）；CI 使用 `verify-native.yml`：`xcodegen generate` → iOS Simulator `xcodebuild test`（`ZhiyueNativeTests`）。
- 单元测试覆盖：GRDB 全量往返、增量保存（增删改、顺序、revision 跳过）、JSON→SQLite 迁移（备份 / 摘要 / 幂等 / 原文件不动）、损坏 JSON 留档、旧 JSON 兜底、各 Repository、判分（单选 / 判断 / 填空 / 人工待批）、复习调度与事件重放、搜索引擎构建与过滤、引用合并（链 / 环）、V16 合并、ZIP 往返与路径安全、完整备份往返。
- 网页校验 `node tools/verify-web.mjs` 保持 23 项通过。
- 已知限制：真机（VoiceOver、手势、多窗口、PencilKit、小组件、通知、iCloud）与 Instruments 性能基线未在本次自动化中执行；Widget 与 App 仍共享 `WidgetSnapshot`，未把全量数据暴露给扩展。
