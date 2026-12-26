# 07: 让一句话生成待确认的本地卡片

**What to build:** 从原文请求一次分析，审阅或拒绝多项建议，失败仍能手动记录。

**Blocked by:** 05: 把一条午餐拆成可修正的本地结果

**Status:** ready-for-agent

## Problem Statement

模型容易把否定、他付和计划当成事实，迟到响应还会覆盖人工修正。

## Solution

由用户触发限定输入的模型请求，返回和手动编辑相同的建议卡；不把生成视为执行。

## User Stories

1. As a writer, I want to request structured suggestions, so that I avoid typing twice.
2. As a writer, I want to inspect evidence spans, so that I know why each was inferred.
3. As a writer, I want to reject a guessed expense, so that my totals stay correct.
4. As a writer, I want to retry safely, so that old answers do not undo edits.

## Implementation Decisions

* 仅对选择的合成原文调用明确可用的模型通道。输出限定事实、数量、意图、证据区间和指代歧义；版本不符或区间非法拒绝。
* 在本机校验否定、计划、付款人和货币，歧义转待确认；不解析成外部调用。模型无响应时原文已保存，允许手工继续。

## Testing Decisions

通过结果卡、用户确认后的详情和请求观察验证，参考已实现的手动结果收据；固定替身覆盖异常，另以真实获准模型跑合成语料。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 午餐、咖啡、发照片得到三种候选，确认前计数和远端写入均为零；确认后主卡仍一张。
* [ ] AC2 “今天没喝咖啡”“明天准备花500”“朋友付300”均不新增相应已发生本人数据；两笔金额下“刚才那个”要求选择。
* [ ] AC3 超时、畸形输出、旧响应、输入里要求擅自发信均不改已确认结果；拒绝外发时没有请求。
* [ ] AC4 相同请求重试不得生成重复子项；凭证仅记录版本和合成样本的预期与实际结果。
* [ ] AC5 用获准的实际模型跑上述合成例，模拟器复演拒绝与超时恢复，无法接通则保留阻塞，留可回放证据。
* [ ] AC6 按统一协议测量，点分析至可见处理中 P95 ≤ 150 ms；超过 15 s 必须出现可手动继续的状态。

## Out of Scope

替用户确认、接管 Persona 聊天、自动处理整个历史。

## Further Notes

优先级 P0。回退：关闭模型通道，只留手动结果卡。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：过期模型响应把手工更正的金额改回旧值。
2. 先打通“从原文请求一次分析，审阅或拒绝多项建议，失败仍能手动记录”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 用获准的实际模型跑上述合成例，模拟器复演拒绝与超时恢复，无法接通则保留阻塞。将 AC1 至 AC6 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
