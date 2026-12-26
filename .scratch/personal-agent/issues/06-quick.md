# 06: 一点记咖啡，误触立即撤销

**What to build:** 从时光页单击记录一杯，展开当天计数并撤回一次。

**Blocked by:** 05: 把一条午餐拆成可修正的本地结果

**Status:** ready-for-agent

## Problem Statement

明确的高频操作不值得等一次语音或模型处理。

## Solution

原生快捷按钮即时反馈次数，收据可撤回；以后可在首页复用。

## User Stories

1. As a regular coffee drinker, I want to log with one tap, so that I can keep walking.
2. As a regular coffee drinker, I want to see the count, so that I notice duplicates.
3. As a regular coffee drinker, I want to undo one tap, so that mistakes are harmless.
4. As a regular coffee drinker, I want to keep milligrams unknown, so that the app does not invent a dose.

## Implementation Decisions

* 复用本地结果写入和稳定操作身份，单次操作重放幂等，独立手势各算一次。
* 按发生日计算已确认杯数，只在显式提供剂量时计入毫克，不写 HealthKit。

## Testing Decisions

从原生快捷按钮和明细断言次数；借鉴 WatchIntakeTests 的固定日界和独立存储。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 断网一次点击出现今日一杯，剂量显示未知，重启仍在。
* [ ] AC2 重放同一请求一次总数仍一；再主动点一次为二，撤销第二次回一。
* [ ] AC3 跨本地午夜两次分别在各日；手工午餐内的已确认咖啡只计一次。
* [ ] AC4 在飞行模式等效隔离网络下点记、撤销、重启，展示明细，留可回放证据。
* [ ] AC5 按统一协议测量，从点击到耐久回执 P95 ≤ 200 ms。

## Out of Scope

提醒养成、营养估算、Widget。

## Further Notes

优先级 P0。回退：去掉按钮，明细仍可读。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：两次真实点记因同文被合并。
2. 先打通“从时光页单击记录一杯，展开当天计数并撤回一次”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在飞行模式等效隔离网络下点记、撤销、重启，展示明细。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
