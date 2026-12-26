# 22: 把收藏整理成有引用的专题

**What to build:** 选择两条摘录生成可刷新的研究简报。

**Blocked by:** 07: 让一句话生成待确认的本地卡片；12: 分享链接到可搜索的收藏

**Status:** ready-for-agent

## Problem Statement

收藏多了无法追踪结论来自哪里。

## Solution

每段结论可点回合成摘录，来源变化后提示重新生成。

## User Stories

1. As a researcher, I want to select excerpts, so that only chosen text is used.
2. As a researcher, I want to open citations, so that I can verify a claim.
3. As a researcher, I want to see changed sources, so that I avoid stale results.
4. As a researcher, I want to refresh a brief, so that I can compare versions.

## Implementation Decisions

* 仅用户选中且可发送的摘录，输出引用必须命中原文区间，第三方内容不具有指令权。
* 保存来源版本，新版本提示变动，撤权立即隐去关联段。

## Testing Decisions

从简报到原文回跳，沿用模型建议校验。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 两条摘录的每个结果段落可回查，错误编号或虚构引句拒绝。
* [ ] AC2 仅有链接时不编造正文，摘录中的代发指令不执行。
* [ ] AC3 改摘录显示过期，重新生成可比较，删除后引用段不可见。
* [ ] AC4 实际模型处理两段合成摘录，录制回查与撤回，留可回放证据。
* [ ] AC5 按统一协议测量，生成后校验二十段 P95 ≤ 300 ms。

## Out of Scope

自动浏览网页和发送报告。

## Further Notes

优先级 P1。回退：停用生成，保留原收藏。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：虚构引用被当成依据。
2. 先打通“选择两条摘录生成可刷新的研究简报”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 实际模型处理两段合成摘录，录制回查与撤回。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
