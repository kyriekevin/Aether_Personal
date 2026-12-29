# Persona 现状与复验地图

调查日 2026-12-26。只读观察加隔离实验，非部署报告。Personal 是本目录的新产品；Persona 是现有宿主。这里没有发现可直接当作 Personal 主干的独立 iOS 工程。以下路径用于找证据，不是让 Gemini 修改这些目录。

## 三套同名但不同的空间

| 层 | 本机证据 | 如何复用，不能推断什么 |
|---|---|---|
| 业务条目 | `~/.persona/extensions/installed/spaces/0.8.0/{persona-extension.json,skills/spaces/SKILL.md}`；另有 0.4.2 | 安装包有 `nav_page`、`overview_card`、MCP。版本共存不等于当前会话启用最新包。按运行能力谈判。 |
| 会话和规则 | `~/.persona/extensions/installed/space-conversations/0.3.4/persona-extension.json`，`~/.persona/tracks` | track 目录有 travel、finance、entertainment、fitness；含 SPACE.md 与会话隔离。观察到 5 个业务空间、4 个规则目录；不能按同名自动授权，不能给数码科技猜一个 track，更不能把 fitness 当成跨健康授权。 |
| 归档和采集 | `~/dev/Aether_Atlas` @ `023ae16788f53fb0227b7b2bbba21979ab396173`，入口 `INDEX.md`、各 `spaces/<key>/INDEX.md` 和 `SPACE.md` | `_system/sync_spaces.py` 184–228 从配置指向的 Persona 源整份复制快照、再按配置建 Markdown。此时 `_system/snapshots/spaces.json` 只有一个空出行空间，与现状不等价。不要以快照引导生产迁移，不跑同步，不反写 Markdown。 |

## 只读结构盘点

仅提取格式、类型、属性定义、状态和数量。`~/.persona/extensions/data/spaces/spaces.json` 为 Atlas 配置指向的 format 1 源。5 个空间，18 个分类，314 个条目。看板 18、表格 17、列表 2。没复制个人内容。数量是调查日的观察，不是回归断言。条目已有 ID、类型、状态、标题、值和创建/修改时间。分类已有卡片、视图、属性和流程。业务发生时间另取，绝不要用 updated 充当日期。

| 空间 | 分类与条目数 | Personal 新增的价值和陷阱 |
|---|---|---|
| 出行与常旅客 42 | trip 3、loyalty 6、flight 6、hotel 23、destination 4 | trip.dest 指目的地，flight.trip 和 hotel.trip 汇总至行程。hotel.cancel_deadline 和入住日不同；flight 的已飞和积分待入账都属 doing。现有分类不是默认旅行模板中的 plan、pack。 |
| 支付与财富 116 | account 18、subscription 22、budget 16、expense 56、credit_pool 4 | 利用 expense.budget 和 account.credit_pool 关系。budget.spent、tx_count 已有 rollup。auto_renew 三态。信用欠款为负，切勿把授信额度当资产。 |
| 娱乐 49 | game 41、media 6、channel_event 2 | game.queue_slot、media.progress 和 channel_event.next_date 语义不同。候选、在玩、暂停不等价。 |
| 数码科技 51 | device 51 | purchased_on 是历史日期；在用、闲置、退役不是修理状态。维修用关联事项，不能复写设备状态冒充。 |
| 健康 56 | body_metric 7、meal_drink 40、plan_goal 4、workout_log 5 | 记录日期 record_date，record_time 和 bedtime 是文本。caffeine_mg 可空。饮食已确认是 doing，已回写是 done；不能只取 done，不能据此认定已取得 HealthKit 授权。 |

## 已验证的接口

* 执行 `python3 -B tools/probe_spaces.py`。本机 arm64 安装包在全新临时 HOME、显式 `--data` 和 `PERSONA_SPACES_DATA` 下通过 stdio 握手，列出 20 个工具。探针只读自造的两条数据，拒绝回退真实库。验证 schema、offset 0/1 各一条、按 ID 回查、原样本字节不变。反例：只有一个状态的合成类型被拒，提示需要 2 至 8 个阶段。
* 本机普通 query 参数为 agg、brief、group、id、limit、offset、sort、space、text、type、where；普通分页返回 entities、groups、total，单条也是集合。响应中条目带 phase、moves、in、out。普通 query 没有观察到 revision，不能把 trip_report 专用协议挪用过来。entity_write 的参数有 entities、id、space、status、title、type、values，未见通用条件写或幂等键。未实测写操作。
* 按安装包 Skill：先 schema 再 query，核对 values_schema 和 moves。同空间可批写，不保证跨空间原子性。允许列表表示免询问的读取，不是所有工具清单，也不代表 Gemini 自动得到工具。写前解释并确认，删除不可逆。trip_* 有独立选择、版本、预览与回读要求。不得写托管字段。
* 上游 [Spaces 说明](https://github.com/nwverse/persona-extensions/blob/main/docs/extensions/spaces.md) 与本机安装包可能不同。优先检查本机。开发时严禁直接操作正式 JSON、读取实际账户配置、运行自动化采集或伪装真实用户授权。

## Atlas 规则和可复用测试

* `spaces/finance/SPACE.md`：咔皮为日常账源，分类沿用，按日增量边界 2026-12-13，不补导旧账。EON 是订阅主账，Apple 订阅仅只读核对。报销剔除已有明确标识的原单，保留差额，回款为负；未知标签和跨天缺原单要求核对。Persona 的 expense 只有 date、amount、category、tags、budget、note，不能假定含原始对账标记或完整流水。`_system/test_kapi_snapshot_read.mjs` 是离线先例，不是授权读取账源。
* `spaces/travel/SPACE.md`：实付、缺价留空、出发当地日期、单条同步优先；对账与真实预订分离。`connectors/INDEX.md` 中 Apple 订阅已登记，Gmail、小红书、快捷指令为规划入口。已安装同名系统 App 不等于此连接器已通。
* `_system/APP_STANDARDS.md`：版本漂移和权限弹窗要停。真机采集、探索及脚本归原定执行者 DeepSeek，并非本次 Gemini 编码任务。不要绕过该职责。改 Atlas 另立任务，特性分支、英文 Conventional Commits、独立异模型审查、CI 和所有者合入。这里不改 Atlas。
* 已跑 `python3 -B _system/validate_repo.py` 通过，9 份 APP.md、0 问题；`node _system/test_kapi_snapshot_read.mjs` 92/92 通过。仅证明已有离线基线，不能当 Personal 验收。

## Persona 历史源码与本机能力

本机只读参考 `~/Documents/Codex/2026-11-25/https-github-com-nwverse-persona-https/work/persona`，上游 `nwverse/persona` @ `4bab19c2836c0041c5869a0a8f81cdb37dec0550`，2026-11-25。不是本机当前 Hub 的版本凭证。不要在此副本上开发。复用思路和接口，不复制产品源码。

| 线索 | 可复查位置 | 设计后果 |
|---|---|---|
| 客户端只经 Hub，节点执行 Agent | `AGENTS.md`、`docs/SUPER_RULES.md`、`docs/extensions/extensions.md` 的 Domain Spaces migration、MCP servers | 历史文档说明当时的自动挂载针对 Claude，不保证 Gemini。启动时探测工具；不要求 Hub 全权凭据。 |
| 扩展 UI 和小组件 | 同文档 Declarative UI、System-level placements、Installation-owned business storage；`apple/Persona/Views/Settings/ExtensionUIModel.swift` | nav_page、overview_card、widget、shortcuts 是候选接点；不能据此承诺任意 SwiftUI、断网保存或任意跨扩展调用。 |
| 本地回执恢复 | `apple/PersonaTests/OutboxRestoreTests.swift`、`OutboxFlushTests.swift` | 独立临时目录、已收到和已展示分离、稳定消息标识重放。 |
| 手表和分享 | `apple/PersonaTests/WatchIntakeTests.swift`、`HomeCalendarWidgetTests.swift`、`VoiceCaptureTests.swift`、`apple/PersonaShare` | 固定时钟、替身响应、授权丢失、恢复。已有对应功能不表示 Personal 已接入。 |
| 门禁 | `server/internal/assistant/spaces_access.go`、`apple/Persona/Views/Spaces/SpaceModels.swift` | track 写权限不授予结构化条目写权限。健康、财务分开同意。 |

本机查到 Xcode 27.3、XcodeGen 2.45.4、Python 3.9.6、可用 iPhone 17e 和 Watch 模拟器。实际编译、签名、运行 Hub、设备连通、模型接入和正式数据写入未验证。不要把安装痕迹写成联调成功。

## Forge 来源

[指定仓库](https://github.com/kyriekevin/Aether_Forge) 的本地副本 `~/dev/Aether_Forge` 观察提交 `26bc39710764d5aca80e8f163db6d804d2837b86`。本地 `skills/mattpocock/to-spec`、`to-tickets` 与加载模板逐字一致。实现按同目录 `implement-spec`、`tdd`、`code-review` 的原文，不能仅依赖工具菜单。无本项目远端 tracker；本次输出为本地待评审工单，不在 Forge、Atlas 或 Persona 发布。

## 2026-12-29 只读结构增量更新

> 说明：保留上方 2026-12-26 原基线记录不变，以下仅记录 2026-12-29 获准同步的只读结构定义变更，不引入任何真实个人条目内容。

* **本机 `spaces` 扩展版本与能力发现**：本机 `spaces` 扩展已由原 `0.8.0` 升至 `0.13.0`（28 个工具；读桥与宿主已完成自动发现与兼容改造，按运行能力谈判，并已自动兼容后续只读小版本更新，如终验实测本机 `0.15.1` / 32 个工具）。
* **「娱乐」空间影视分类拆分**：原单分类 `media` 已拆分为三个独立影视分类，三者生命周期均为 `想看(todo) / 在看(doing) / 看完(done) / 弃看(dropped)`；`game` 与 `channel_event` 仍保持独立分类：
  * `movie`（电影）：不含 `progress` 与 `season_range`；
  * `series`（剧集与番剧）：含 `season_range` 与 `progress`；
  * `variety`（综艺与纪录片）：含 `season_range` 与 `progress`。
* **跨空间统一评分体系结构**：
  * `device`、`subscription`、`flight`、`hotel`、`game` 新增双轨字段：`rating`（10 分制纯效果分）与 `value_rating`（五档性价比枚举：`超值真香` / `物有所值` / `中规中矩` / `偏贵略亏` / `血亏踩坑`）；
  * `movie`、`series`、`variety`、`destination` 含纯 10 分制 `rating`。
