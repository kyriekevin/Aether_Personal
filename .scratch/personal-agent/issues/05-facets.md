# 05: 把一条午餐拆成可修正的本地结果

**What to build:** 手动给同一条原文加一笔支出候选、一杯咖啡和一项承诺，单独纠正或撤销。

**Blocked by:** 01: 在 iPhone 断网记一句话，强退后找回来

**Status:** ready-for-agent

## Problem Statement

一个句子涉及多类信息，一条改动不能导致整件事情重复入账。

## Solution

详情加入可编辑的建议卡和确认收据；先提供无需模型的手动路径。

## User Stories

1. As a diner, I want to keep one lunch card, so that my history stays compact.
2. As a diner, I want to edit one amount, so that other results remain.
3. As a diner, I want to reject a suggestion, so that an estimate stays private.
4. As a diner, I want to undo confirmation, so that I retain the source.

## Implementation Decisions

* 本地结果有稳定子标识、类别、单位、来源版本和确认状态，原文与版本分离；金额为 CNY 整数分，杯数不推算毫克。
* 本地一次提交全部成功或不改变结果；支出仅待核对，承诺是本地意图，撤销不触碰外部系统。

## Testing Decisions

从详情提交后复查时光卡、子项和原文；沿用 OutboxRestoreTests 的重放身份与临时磁盘。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 对同条原文添加三项，确认后只一张主卡、一个咖啡计数和一个承诺，外部写为零。
* [ ] AC2 268 改为 286 后仅一个 286 候选，原文仍含 268；撤销咖啡不删承诺。
* [ ] AC3 中断提交后重启只能见完整旧版或完整新版；过期编辑拒绝覆盖；二次撤销不额外减值。
* [ ] AC4 模拟器从原文进入详情，添加三项并分别修正、撤销，重启回读，留可回放证据。
* [ ] AC5 按统一协议测量，一次确认三项到本地收据 P95 ≤ 200 ms。

## Out of Scope

自动解析、正式记账、第三方待办同步。

## Further Notes

优先级 P0。回退：隐去新编辑入口，保留原文和可读历史。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：修正金额后出现第二笔消费，或咖啡被清掉。
2. 先打通“手动给同一条原文加一笔支出候选、一杯咖啡和一项承诺，单独纠正或撤销”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 模拟器从原文进入详情，添加三项并分别修正、撤销，重启回读。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
