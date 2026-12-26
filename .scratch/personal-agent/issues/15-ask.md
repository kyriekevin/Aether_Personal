# 15: 问本周花多少并展开凭证

**What to build:** 从输入栏提问，查看确定性金额和逐条来源。

**Blocked by:** 07: 让一句话生成待确认的本地卡片；10: 把消费候选与咔皮口径对齐

**Status:** ready-for-agent

## Problem Statement

语言模型会漏算或自行补齐缺失日。

## Solution

提问模式把自然语言限定为已支持时间窗与指标，卡片显示范围、合计和纳入行。

## User Stories

1. As a budget owner, I want to ask naturally, so that I avoid filters.
2. As a budget owner, I want to verify each row, so that I trust totals.
3. As a budget owner, I want to see data gaps, so that I understand coverage.
4. As a budget owner, I want to clarify dates, so that the period is correct.

## Implementation Decisions

* 限定查询意图，本地执行同一财务口径，禁止自由 SQL；周一当地零点起。
* 模型只看经许可的合成问句，不传流水。金额和引用同一结果集，授权变更后失效。

## Testing Decisions

复用支付明细和模型通道，人工独立计算预期。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 周一 20、周二 30、上周日 90，问本周得到 50 和两条引用，未新增消费。
* [ ] AC2 缺日标已导入范围，模糊时间先选，不把空数据报零。
* [ ] AC3 撤权后历史结果不可展开或继续泄露金额。
* [ ] AC4 用实际获准模型跑两种不同问法并核对引用，留可回放证据。
* [ ] AC5 按统一协议测量，意图返回后五千行到卡片 P95 ≤ 400 ms。

## Out of Scope

任意代码查询和投资建议。

## Further Notes

优先级 P1。回退：回到手动筛选。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：引用合计与答案不同。
2. 先打通“从输入栏提问，查看确定性金额和逐条来源”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 用实际获准模型跑两种不同问法并核对引用。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
