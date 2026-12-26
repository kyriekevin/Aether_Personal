# 10: 把消费候选与咔皮口径对齐

**What to build:** 手动关联来源支出后查看可核对的预算明细，不重复加总。

**Blocked by:** 03: 在 iPhone 打开 Mac 选出的只读空间；05: 把一条午餐拆成可修正的本地结果

**Status:** ready-for-agent

## Problem Statement

一笔饭钱可同时出现在原文、预算汇总和外部流水中。

## Solution

支付空间分开展示来源金额、待核对候选和异常；点合计展开每笔的纳入理由。

## User Stories

1. As a budget owner, I want to match a draft to a posted row, so that I avoid double counting.
2. As a budget owner, I want to inspect exclusions, so that I can audit reimbursements.
3. As a budget owner, I want to see partial coverage, so that I do not infer a full month.
4. As a budget owner, I want to detach a link, so that the source remains intact.

## Implementation Decisions

* 以来源 ID 和本人确认的关联为准，不按金额自动合并；整数分，按币种与日界分列，预算 rollup 仅做比较。
* 遵循 Atlas 财务规则，明确标记才可剔除报销原单，保留差额和负回款。若只有基本 expense 无原始证据则标未核实，不模拟对账成功；保持原分类和增量边界。

## Testing Decisions

在支付页展开明细，比对手算合成账和 Kapi 离线测试中部分报销、未知标签、跨天缺失的先例。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 候选 286 与已记录 286 关联后实际只 286；候选撤回不影响原账；两笔同价不同 ID 不自动合并。
* [ ] AC2 合成已明确标记的原单 100、差额 30、回款 -10，有效合计 20；预算 rollup 不再相加。
* [ ] AC3 未知报销标签、跨天无原单、缺凭证均提示核对；作废、未核对、他付和未发生计划不算实际。
* [ ] AC4 不把不同币种相加，只有两天流水不标完整月；本票无来源写入。
* [ ] AC5 在支付页回放关联、取消和异常账单，逐笔显示来源与合计，留可回放证据。
* [ ] AC6 按统一协议测量，5,000 行本地同币流水筛选并显示汇总 P95 ≤ 400 ms。

## Out of Scope

替代咔皮、补导历史、直接支付及操作真实账源。

## Further Notes

优先级 P0。回退：禁用派生合计，仅显示只读明细和候选。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：预算汇总叠加候选造成一餐两算。
2. 先打通“手动关联来源支出后查看可核对的预算明细，不重复加总”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在支付页回放关联、取消和异常账单，逐笔显示来源与合计。将 AC1 至 AC6 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
