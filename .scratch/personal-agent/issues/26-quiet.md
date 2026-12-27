# 26: 让主动建议有上限且可一键停用

**What to build:** 在选择开启后收到有限本地建议，关闭后不再提醒。

**Blocked by:** 09: 打开今日，只看有用的三件事

**Status:** ready-for-agent

## Problem Statement

反复催促会让我关掉整个应用。

## Solution

把建议和明确约定分开，提供安静时段、原因与停止入口。

## User Stories

1. As a busy user, I want to opt in, so that silence is the default.
2. As a busy user, I want to limit prompts, so that I keep focus.
3. As a busy user, I want to inspect reasons, so that I understand the timing.
4. As a busy user, I want to stop all suggestions, so that future jobs are canceled.

## Implementation Decisions

* 默认不请求通知，授权后按当地自然日最多两条非必要建议，22 点到次日 8 点静默；按事项与周期去重。
* 完成、停止、撤权或退订撤销待发项。锁屏默认隐藏敏感内容，不发送外部消息。
* 「那年今日」受同一每日额度与静默时段约束，并受同一一键停用控制；停用后不排入待发、重启不恢复（用户 2026-12-27 决定）。

## Testing Decisions

从通知中心和今日来源回查，固定时钟跨日测试。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 未授权零通知，已授权五个候选最多两条，重启不重置额度。
* [ ] AC2 同项不重复，静默时段零条，跨日只重算未过期候选。
* [ ] AC3 完成或关闭后待发清空，点旧通知不重启事项。
* [ ] AC4 在授权测试模拟器实际收到一条并核验关闭后待发列表，留可回放证据。
* [ ] AC5 按统一协议测量，关闭至待发列表清空 P95 ≤ 1 s。
* [ ] AC6 「那年今日」与其它建议共用每日两条额度与静默时段；一键停用后不再出现，重启不恢复。

## Out of Scope

短信邮件、自动代办和关键告警。

## Further Notes

优先级 P2。回退：清理本功能待发通知并禁用调度。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：重启后第三条建议仍发出。
2. 先打通“在选择开启后收到有限本地建议，关闭后不再提醒”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在授权测试模拟器实际收到一条并核验关闭后待发列表。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
