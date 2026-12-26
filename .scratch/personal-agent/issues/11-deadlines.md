# 11: 把订阅与酒店取消期限放到今日

**What to build:** 只在有依据时展示续费和取消窗口，点进去看到原因和来源。

**Blocked by:** 03: 在 iPhone 打开 Mac 选出的只读空间；09: 打开今日，只看有用的三件事

**Status:** ready-for-agent

## Problem Statement

泛化的日期提醒会把购入、已入住甚至已退休的设备都当成到期任务。

## Solution

今日合并两种来源卡，标明“预计续费”“自动续费未知”或“可取消截止”，支持稍后和隐藏。

## User Stories

1. As a traveler, I want to see a cancellation deadline, so that I can act in time.
2. As a traveler, I want to distinguish unknown renewals, so that I avoid false charges.
3. As a traveler, I want to inspect the source, so that I know when it was observed.
4. As a traveler, I want to suppress old reminders, so that a canceled stay stays quiet.

## Implementation Decisions

* 只选有效 subscription.next_billing 和未取消且待入住的 hotel.cancel_deadline；日期按来源当地日含今天到第七天，日期无时刻不制造倒计时。
* EON 主账和 Apple 只读核对优先级明确，自动续费否不称将扣款；相同条目和期限只一张，来源撤销即时移除，过期包标需刷新。

## Testing Decisions

由合成来源包驱动今日到出处，参考 Spaces 的通用关注规则，故意用更窄白名单和固定日期做差异测试。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 第七天出现，第八天不出现；已取消酒店、购入日、checkin、已到期订阅不触发。
* [ ] AC2 续费未知要求核实而非宣称扣费，关闭自动续费不列预计扣款；无时区不报精确倒计时。
* [ ] AC3 同包重放无重复，取消刷新立即移除；期限变化后旧隐藏不覆盖新周期；无外部通知。
* [ ] AC4 演示今日卡跳回酒店或订阅、刷新后撤卡和离线过期提示，留可回放证据。
* [ ] AC5 按统一协议测量，500 个来源条目刷新到今日重排 P95 ≤ 350 ms。

## Out of Scope

扣款、退订、改预订、真实预警推送。

## Further Notes

优先级 P0。回退：关闭这两类规则，恢复纯本地事项。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：购买日期把在用设备错误卷入提醒。
2. 先打通“只在有依据时展示续费和取消窗口，点进去看到原因和来源”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 演示今日卡跳回酒店或订阅、刷新后撤卡和离线过期提示。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
