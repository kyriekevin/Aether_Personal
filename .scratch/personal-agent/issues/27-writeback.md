# 27: 在隔离空间预览并核验一次受控修改

**What to build:** 在 Mac 为一个合成条目预览单字段差异，确认后回读。

**Blocked by:** 02: 在 Mac 只读预览一个 Persona 分类

**Status:** ready-for-agent

## Problem Statement

只读视图无法修改来源，盲重试又可能写错。

## Solution

沿用 Mac 读桥，限定单条合成记录的普通备注；不支持安全条件时只给预览。

## User Stories

1. As a sandbox operator, I want to inspect a before and after, so that I can catch mistakes.
2. As a sandbox operator, I want to cancel a proposal, so that nothing changes.
3. As a sandbox operator, I want to see conflicts, so that other edits survive.
4. As a sandbox operator, I want to verify the result, so that I know what happened.

## Implementation Decisions

* 仅一次性隔离副本、普通非托管字段和显式授权；先 schema、ID、旧值、权限。若无条件写，仅独占测试副本可演示，不宣称支持共享写。
* 确认与差异版本绑定，超时先回读，不确定时停；撤销是另一次确认补偿，永不调用删除。

## Testing Decisions

比较命令行收据和独立 query 结果；探针不得改成写工具。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 取消时零写；独占副本确认一次，回读仅目标备注变化，二次确认同请求不重发。
* [ ] AC2 模拟确认前来源变化、受管字段和缺权限均拒绝；共享目标无条件写必须停在预览。
* [ ] AC3 模拟执行后断流，回读一致显示已核实，否则显示未知且零盲重试；补偿遇冲突禁止覆盖。
* [ ] AC4 另获隔离写许可后在临时合成库演示前后读取与拒绝，缺权限标阻塞，留可回放证据。
* [ ] AC5 按统一协议测量，单条隔离预览 P95 ≤ 1 s。

## Out of Scope

生产写、跨空间事务、批量和删除。

## Further Notes

优先级 P2。回退：关闭写入口，保留可读收据。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：断流后未核实即重发。
2. 先打通“在 Mac 为一个合成条目预览单字段差异，确认后回读”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 另获隔离写许可后在临时合成库演示前后读取与拒绝，缺权限标阻塞。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
