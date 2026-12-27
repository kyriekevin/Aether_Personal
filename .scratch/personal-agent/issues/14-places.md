# 14: 把地点收藏变成想去清单

**What to build:** 为链接补地点并标记想去或确实去过。

**Blocked by:** 12: 分享链接到可搜索的收藏

**Status:** ready-for-agent

## Problem Statement

收藏过不等于去过。

## Solution

收藏详情手填地点与城市，按城市回看来源。

## User Stories

1. As a traveler, I want to tag a place, so that I can find it later.
2. As a traveler, I want to separate cities, so that names can repeat.
3. As a traveler, I want to cancel a plan, so that it is not a visit.
4. As a traveler, I want to reopen the link, so that I see the source.

## Implementation Decisions

* 地点保留独立身份，标题只供搜索；城市与访问状态可手调。
* 只明确确认到访才产生访问事实，取消计划和删除收藏相互独立。
* 记录首次到访日期，并按城市与年份统计到访；取消不算到访（沿用原口径），首次到访日期必须来自明确确认或用户填写（用户 2026-12-27 决定）。

## Testing Decisions

从收藏详情和城市筛选验证，参考同名来源回查。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 同名两城不合并，筛选各一条。
* [ ] AC2 取消行程到访仍为零，主动确认后为一，撤回归零。
* [ ] AC3 原链接失效仍能看用户摘录，不自动定位。
* [ ] AC4 演示同名地点、取消与回查，留可回放证据。
* [ ] AC5 按统一协议测量，千条筛选 P95 ≤ 250 ms。
* [ ] AC6 确认到访后记录首次到访日期，按城市/年份统计随之更新；取消的计划不计入到访统计，撤销到访后统计回退。

## Out of Scope

地理围栏和订位。

## Further Notes

优先级 P1。回退：隐藏地点视图。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：取消计划被算到访。
2. 先打通“为链接补地点并标记想去或确实去过”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 演示同名地点、取消与回查。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
