# Personal Agent：从可撤回的一条记录，到可持续的个人空间

**Status:** ready-for-agent

## Problem Statement

我在 Persona 已经有出行、支付、娱乐、设备和健康条目，也有独立的会话和规则。地铁上记一句话、在 Mac 查原始出处、下次需要时接着处理，仍要跨入口手工拼接。一旦模型离线或对账发生偏差，我不知道什么真的保存了。复制出第二本账、第二套健康记录或一套新的 Agent 宿主会让问题变得更难。

## Solution

先交付能断网使用的 Personal 原生记录页，再把已有 Persona 条目作为带来源的只读视图接入。首页只显示能解释的行动。一次输入可有多个可撤回的本地结果。Agent 提议，不接管数字和授权。先用一个陪跑场景验证产品：记下一顿午餐，改金额，查来源，跟进照片，再把经常查看的结果固定为卡片。第一轮不需要外部写权限。

## User Stories

1. As a commuter, I want to save a thought offline, so that losing signal never loses my words.
2. As a journal owner, I want an immediate saved state, so that I can distinguish storage from analysis.
3. As a Persona user, I want to browse only the spaces I selected, so that my other records remain private.
4. As a finance user, I want imported expenses and personal estimates separated, so that I never count lunch twice.
5. As a diner, I want one sentence to describe lunch, coffee and a promise, so that I avoid repeated entry.
6. As an editor, I want to correct one facet or undo an inference, so that a correction is not another event.
7. As a reader, I want a calendar and a compact timeline, so that a late edit does not change my history.
8. As a traveler, I want a hotel deadline distinct from check-in, so that I know what needs action.
9. As a subscriber, I want uncertain renewal status marked, so that a possible charge is not called a payment.
10. As a café visitor, I want a one-tap check-in, so that frequent actions never require chat.
11. As a researcher, I want to send a link or a screenshot once, so that I can find the source later.
12. As an owner, I want extracted amounts reviewed, so that OCR errors cannot become transactions.
13. As a user asking about my past, I want exact totals with source rows, so that I can reproduce the result.
14. As a device owner, I want a repair to wait for a reply, so that reminders stop when it is resolved.
15. As a planner, I want to choose my home cards, so that an agent cannot rearrange them without approval.
16. As a commuter, I want a tracker generated from a sentence, so that I can run an experiment without programming.
17. As a privacy-conscious owner, I want to correct and revoke a remembered preference, so that it stops affecting answers.
18. As a self-tracker, I want to see excluded days and missing measurements, so that I do not mistake correlation for cause.
19. As an iPhone user, I want an explicit way to receive selected data from my Mac, so that the phone does not need broad Hub access.
20. As a Persona user, I want to open a safe summary inside Persona, so that I can use existing entry points.
21. As an owner, I want remote changes previewed and checked, so that a retry cannot silently duplicate a record.
22. As a Watch user, I want to log a single action and see its receipt, so that I can leave my phone in my pocket.
23. As a busy user, I want a quiet day when nothing requires attention, so that I trust future nudges.
24. As an entertainment user, I want to resume the last thing I watched, so that a paused item is not mistaken for a deadline.
25. As a researcher, I want a report that cites and refreshes its sources, so that I can act on saved material.
26. As a project owner, I want a suggestion for a missing capability, so that I can decline it without installing code.
27. As an owner, I want my personal records portable and removable, so that the app is not another data silo.

## Implementation Decisions

* 新目录创建独立的 Apple 客户端，SwiftUI、设备本地持久化、iPhone 先行。Mac 读桥只读选定的业务分类。不开 Persona 主仓分支，不把 Atlas 变成数据库。先用小样证明体验，再开放跨设备和宿主入口。
* Capture 保存原始输入及采集时间。一个已发生的事实对应一个 Event，可由多条证据支持。Observation、Intent、Matter、EntityRef 是其投影或关联；多件独立事实按语义分开并保留同一输入来源。修改产生版本，撤销本地影响，远端另算。计划、否定、他付、未知不能混成本人支出。
* 视图按来源引用条目，不以名称匹配身份。已导入条目由原系统负责，Personal 只拥有自身原文、标注、布局、草稿和授权。业务空间、会话规则、个人视图是三个概念。拒绝读取时不能换用原始 JSON。
* 自然语言只产出有界候选。权限、确定性计算、时间窗口、差异、保存和效果回读由应用负责。未提供可用模型时支持手工完成；接入模型的票仍须交真实合成请求证据。UI 由白名单组件渲染；不运行生成代码。
* 首轮是记录、浏览、修正、快速打卡、只读数据和值得关注的事。第二轮加入查询、生成视图及持续跟踪。第三轮仅按需开放有外部依赖的接入；默认关闭外部写入、后台推送和跨设备传递。
* 每条记录有可见性（仅自己看 / 可分享）与精选 / 隐藏标记；回顾统计全部为确定性本地计算并可回查来源；AI 只做挑选与叙述，无 AI 也可用（用户 2026-12-27 决定）。

## Testing Decisions

* 首选一个验收面：对全新合成档案，通过实际产品入口操作，再经可见结果、重启和来源详情验证。以稳定标识、维度和值为断言，不测视图层级、私有函数和提示词字面。只有负责外部效果的票增加一条边界观测，证明外发内容或零副作用。
* 参考 Persona 的 OutboxRestoreTests、WatchIntakeTests、HomeCalendarWidgetTests 和 Atlas 的 Kapi 离线对账测试。通过真实安装包的隔离 schema/query 探针验证映射；不把 mock 等同于集成。固定日期和时区，有冲突、取消、权限丢失、无数据、重复、断网、冷启动和恢复的反例。
* 每票均有用户动作、失败样例、预算、回退和证据。首轮退出条件：离线原文、重放、来源隔离、修正、分类、快记、提醒、分享都可演示；不能凭编译通过或静态图片签收。外部授权未到位则相应票保留阻塞。

## Out of Scope

不是另造通用聊天、账本、HealthKit 或 Persona Hub；不自动下单、支付、改签、取消订阅、发消息或发布代码。不抓取社交历史，不把所有远端条目复制进模型。当前工作只交付规格与验证探针，不包含 App 实现。未拆入本轮的领域见产品取舍表。

## Further Notes

本地票号为依赖拓扑序，不是按日承诺。按入口索引中的优先级和阻塞边派工。ready-for-agent 表示材料齐，不代表已获生产权限或已完工。提议的架构、预算与验收面等待实现时检验，不是既有能力。真实数据启用需单独授权并通过导出、清除与隔离验证。
