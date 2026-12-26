# 25: 用 Apple Watch 离线记一杯

**What to build:** 在手表点一次，恢复连接后手机仅见一次。

**Blocked by:** 06: 一点记咖啡，误触立即撤销

**Status:** ready-for-agent

## Problem Statement

掏手机记录容易忘，重发可能重复。

## Solution

手表显示已存手表或已到手机，区分本地与对端回执。

## User Stories

1. As a Watch owner, I want to tap once, so that I avoid my phone.
2. As a Watch owner, I want to see pending state, so that I know it is local.
3. As a Watch owner, I want to reconnect, so that I can review on the phone.
4. As a Watch owner, I want to retry safely, so that duplicates never inflate totals.

## Implementation Decisions

* 稳定操作 ID 随手表队列持久化，接收方复用快捷操作，回执后清队列。
* 保留手表发生时区，不把断网当送达，换配对不向新设备重放旧记录。

## Testing Decisions

以 WatchIntakeTests、OutboxRestoreTests 为先例验证两端。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 断连点一次并杀手表进程，重开仍待送达。
* [ ] AC2 恢复连接丢一次回执再发，手机一杯，手表变已送达。
* [ ] AC3 跨午夜归原日期，两个独立点击为两杯，解除配对不外发。
* [ ] AC4 用配对模拟器录制双端断网、重发和确认，真机能力另标，留可回放证据。
* [ ] AC5 按统一协议测量，手表本地确认 P95 ≤ 300 ms。

## Out of Scope

独立蜂窝同步与语音识别。

## Further Notes

优先级 P2。回退：停止传递，保留未送达记录。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：手机收到两杯。
2. 先打通“在手表点一次，恢复连接后手机仅见一次”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 用配对模拟器录制双端断网、重发和确认，真机能力另标。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
