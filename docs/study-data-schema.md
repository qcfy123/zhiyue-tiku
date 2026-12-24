# 智阅题库 · 学习数据规范（studySchemaVersion 1）

iOS 原生版与单文件网页版共用这份规范。题目原始内容（`Question` / `Paper`）保持不变，用户学习数据独立存放，两端字段、默认值、ID 规则与复习算法必须一致。

## 1. 题目引用 questionRef

- 格式：`paperId:questionId`（`paperId` 不允许含冒号）。
- 所有收藏、笔记、难度、专题成员、复习状态、练习来源、每日记录都只通过 `questionRef` 关联题目，不把个人数据写进 `Question`，也不拿题干文本当 ID。
- 导入时如果题目没有 id，生成并持久化；同一试卷内重复 id 视为重复引用，导入阶段会重新生成。
- 删除试卷时，对应的个人笔记、收藏、复习历史与原始题目解耦：不自动删除学习数据，但相关题目不再出现在搜索 / 复习队列中。

## 2. 用户题目状态 UserQuestionState

| 字段 | 类型 | 默认 | 说明 |
| --- | --- | --- | --- |
| id | String | questionRef | 主键 |
| paperId / questionId | String | "" | 拆分后的引用 |
| isFavorite | Bool | false | 永久收藏，与答题时的临时 `flagged` 无关 |
| difficulty | String | "" | `easy` / `medium` / `hard` / `""`（未设置）；只表示个人难度，系统不自动覆盖 |
| note | String | "" | 个人备注，纯文本，与原始解析完全独立 |
| createdAt / updatedAt | ISO8601 UTC | 当前时间 | 修改收藏 / 笔记 / 难度时更新 `updatedAt` |

- 三个字段全为空时不保留记录，避免生成空白条目。
- 收藏、专题、复习相互独立：收藏不依赖错题，删除错题不影响收藏 / 复习状态。

## 3. 专题夹 Collection / CollectionItem

Collection 字段：`id`、`name`、`description`、`color`、`sortOrder`、`createdAt`、`updatedAt`、`deletedAt`（可空墓碑）。

CollectionItem 字段：`id = collectionId|questionRef`、`collectionId`、`questionRef`、`addedAt`、`updatedAt`、`deletedAt`（可空墓碑）。

规则：

- 一题可加入多个专题；一个专题可包含多题。
- 删除专题只写墓碑并给成员写墓碑，不删除原始题目。
- 从专题移除题目写成员墓碑，避免另一台设备重新同步回来。
- 首次初始化预置三个可改名 / 可删除的默认专题：`考试重点`、`易错题`、`必须记住`；用户删光后（墓碑仍在）不再次创建。

## 4. 间隔复习 ReviewState / ReviewEvent

ReviewState 字段：`questionRef`、`stage`、`repetitions`、`intervalDays`、`easeFactor`、`lastReviewedAt`、`nextReviewAt`、`lastRating`、`lapseCount`、`updatedAt`、`algorithmVersion`。

ReviewEvent 字段：`id`（UUID）、`questionRef`、`rating`、`reviewedAt`、`prevIntervalDays`、`newIntervalDays`、`prevStage`、`newStage`、`prevEase`、`newEase`、`answerCorrect`（可空）、`algorithmVersion`。

- 任意题目都可加入复习，不要求先成为错题；删除错题不自动删除复习状态。
- 四级评价：`again`（忘记）、`hard`（困难）、`good`（一般）、`easy`（简单）。
- 每次评价生成唯一 `id` 的事件并追加到历史；多设备合并时按 `id` 去重、按 `reviewedAt` 升序（同时间按 `id`）重放，重算最新状态。不能只靠 `updatedAt` 覆盖。
- 时间统一存 UTC ISO8601；每日统计按设备本地日历日 `yyyy-MM-dd`。

### 4.1 调度算法（algorithmVersion = 1）

初始状态：`stage = 0, repetitions = 0, intervalDays = 0, easeFactor = 2.5, lapseCount = 0`。新加入复习时 `nextReviewAt = 当前时间`（立即可复习）。

设本次评价前的间隔为 `prev`（天数）、`ease` 为当前 `easeFactor`：

| 评价 | stage | repetitions | easeFactor | intervalDays | nextReviewAt |
| --- | --- | --- | --- | --- | --- |
| again | 0 | 0 | `max(1.3, ease - 0.2)` | 0 | `reviewedAt + 10 分钟` |
| hard | `min(7, max(1, stage))` | +1 | `max(1.3, ease - 0.15)` | `prev <= 0 ? 1 : max(1, round(prev * 1.2))` | `reviewedAt + interval 天` |
| good | `min(7, stage + 1)` | +1 | 不变 | `prev <= 0 ? 1 : max(prev + 1, round(prev * ease))` | `reviewedAt + interval 天` |
| easy | `min(7, stage + 2)` | +1 | `min(3.2, ease + 0.15)` | `prev <= 0 ? 3 : max(prev + 2, round(prev * ease * 1.3))` | `reviewedAt + interval 天` |

- `again` 时 `lapseCount = lapseCount + 1`。
- 计算 `easy` 的间隔时使用**更新后的** `ease`；`good` / `hard` 使用更新前的 `ease`（`hard` 的间隔公式不含 `ease`）。
- `round` 为四舍五入到整数；天数换算按 86400 秒。
- 到期判定：`nextReviewAt` 为空或 `nextReviewAt <= now`；逾期判定：`nextReviewAt` 的本地日期早于今天且已过时刻。

### 4.2 测试向量（Swift 与 JavaScript 必须完全一致）

| 场景 | 当前 intervalDays | 当前 ease | 评价 | 预期 intervalDays | 预期 stage | 预期 nextReviewAt |
| --- | --- | --- | --- | --- | --- | --- |
| 新题 | 0 | 2.5 | again | 0 | 0 | +10 分钟 |
| 新题 | 0 | 2.5 | hard | 1 | 1 | +1 天 |
| 新题 | 0 | 2.5 | good | 1 | 1 | +1 天 |
| 新题 | 0 | 2.5 | easy | 3 | 2 | +3 天 |
| 3 天 | 3 | 2.5 | hard | 4 | 1 | +4 天 |
| 3 天 | 3 | 2.5 | good | 8 | 1 | +8 天 |
| 3 天 | 3 | 2.5 | easy | 10 | 2 | +10 天 |
| 连续两次 again | 0 | 1.8 | again | 0 | 0 | +10 分钟（lapseCount 递增，ease 下限 1.3） |

## 5. 每日学习计划 DailyPlanConfig / DailyStudyRecord

DailyPlanConfig：`id = "default"`、`dailyQuestionTarget`（默认 30）、`dailyMinuteTarget`（20）、`newQuestionLimit`（15）、`reviewLimit`（50）、`enabled`（true）、`weekdays`（`[1..7]`，1 = 周一）、`examDate`（`yyyy-MM-dd` 或空）、`updatedAt`。

DailyStudyRecord：`date`（本地日期键）、`reviewedCount`、`newQuestionCount`、`practiceCount`、`uniqueQuestionCount`、`answerCount`、`usedSeconds`、`completed`、`completedAt`、`updatedAt`、`refs`（当天做过的 questionRef 集合）、`reviewRefs`（当天复习过的 questionRef 集合）。

- 任务按优先级动态生成：逾期复习 → 当天到期复习 → 薄弱错题（未掌握）→ 从未做过的新题；受 `reviewLimit`、`newQuestionLimit`、`dailyQuestionTarget` 约束。
- 同一道题当天重复作答 / 重复复习只计一个 `uniqueQuestionCount` / `reviewedCount`，`answerCount` 记录实际作答次数。
- 完成判定：`max(uniqueQuestionCount, reviewedCount) >= dailyQuestionTarget`。
- 合并策略：按日期合并，`refs` / `reviewRefs` 取并集，各项计数取较大值，`completed` 取或，`completedAt` 取较晚，`updatedAt` 取较晚。

## 6. 练习来源 PracticeSource

`kind`：`paper`（整套试卷）、`wrong`（错题重练）、`favorite`（收藏练习）、`collection`（专题练习）、`filtered`（条件组卷）、`review`（今日复习）、`random`（随机练习）。

字段：`kind`、`filters`（paperIds / subjects / types / tags / difficulty / favorite / wrongState / reviewState / doneState / keyword）、`questionRefs`（与临时试卷 questions 一一对应的原始引用）、`collectionId`。

- 临时练习卷不写回正式题库，`paper.id` 为 `tmp-<UUID>`。
- 临时卷题目顺序 / 选项乱序不能破坏原始 `paperId + questionId`：`questionRefs` 与题目顺序一致；交卷收错题、写记录、每日统计都通过 `questionRefs` 还原原始引用。
- 错题答对后不立即删除错题记录，由用户决定；是否标记已掌握由用户操作。

## 7. 搜索与筛选定义

QuestionSearchQuery 字段：`keyword`、`paperId`、`subject`、`types[]`、`tags[]`（命中任一）、`difficulty[]`（`easy` / `medium` / `hard` / `unset`）、`favorite`（空 / `yes` / `no`）、`wrongState`（空 / `wrong` / `never` / `mastered` / `unmastered`）、`reviewState`（空 / `none` / `due` / `mastered` / `overdue`）、`doneState`（空 / `undone` / `done` / `correct` / `wrong`）、`accuracy`（空 / `high` >= 80% / `mid` 60–79% / `low` < 60%）、`recent`（空 / `7d` / `never`）、`sort`（`relevance` / `recent` / `wrong` / `accuracy`）。

- 关键词不区分英文大小写、忽略首尾空格、支持多关键词（全部命中）；搜索范围：题干、选项、答案、解析、标签、试卷标题、用户备注、专题名称。
- `wrongState` 的 `mastered` / `unmastered` 只针对错题；`reviewState` 的 `mastered` 定义为 `stage >= 5 || intervalDays >= 30`。
- `doneState` 的 `correct` / `wrong` 按最近一次作答结果判定。

## 8. 持久化与同步

- 原生版：`data.json` 顶层增加 `study` 对象（`studySchemaVersion: 1`）；旧文件没有该字段时补空数据，不影响原题库加载。
- 网页版：`localStorage` 的 `DB` 增加同构 `study` 对象；旧数据自动补默认值。
- WebDAV 云端新增 `study/` 目录：`user-question-states.json`、`collections.json`、`collection-items.json`、`review-states.json`、`review-events.json`、`daily-plan.json`、`daily-records.json`，字段与上表一致；对象字典在云端以数组形式保存。
- 合并策略：
  - 收藏 / 笔记 / 难度：按 `questionRef`，`updatedAt` 较新者优先；同一时刻且双方备注不同，保留 `【冲突副本】`。
  - 专题 / 专题成员：按 `id`，`updatedAt` 较新者优先；同一时刻优先保留墓碑。
  - 复习：事件按 `id` 并集，按时间重放得出状态。
  - 每日计划配置：`updatedAt` 较新者优先。
  - 每日记录：按日期合并（见第 5 节）。
- 旧客户端不认识 `study/` 目录，不会重写它；新版上传时保留墓碑，避免已删除专题被旧设备重新同步回来。
