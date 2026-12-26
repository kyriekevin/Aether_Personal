# 08: 把发照片的承诺跟到完成

**What to build:** 在承诺详情设置等待条件、稍后处理或完成，查看完整过程。

**Blocked by:** 05: 把一条午餐拆成可修正的本地结果

**Status:** ready-for-agent

## Problem Statement

承诺可能等对方回复，不是每条都应该一直催我。

## Solution

把一项意图提升为持续事项，明确下一步、触发时间、等待对象与终止原因。

## User Stories

1. As a busy owner, I want to promote a promise, so that it stays visible.
2. As a busy owner, I want to wait for a reply, so that I get no premature prompt.
3. As a busy owner, I want to snooze a matter, so that I control its timing.
4. As a busy owner, I want to stop following it, so that it stays closed.

## Implementation Decisions

* 意图和事项按来源一对一幂等关联；待处理、等回复、稍后、完成、放弃有明确合法转移；终态只有手动重开能恢复。
* 只在本地显示到时可处理列表，按时区与固定时钟判断，不自动联系任何人；关联被撤回时暂停并说明。

## Testing Decisions

通过事项详情、到时列表、历史回放测时钟和重启；沿用固定时间的 WatchIntakeTests 思路。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 重复提升同一意图只得一件，今晚到时出现一次，点完成即消失且过程可见。
* [ ] AC2 等待三至五天时最迟约定时间前不催，之后仅一条；稍后期间重启不提前。
* [ ] AC3 放弃后旧任务到时不会复活；重开必须显式操作；没有消息发出。
* [ ] AC4 模拟器调试时钟跨到期边界，演示等待、延后、完成和重启，留可回放证据。
* [ ] AC5 按统一协议测量，1,000 件中打开可处理列表 P95 ≤ 300 ms。

## Out of Scope

后台推送、系统提醒、代发照片。

## Further Notes

优先级 P0。回退：关掉事项入口，保留原意图与已完成状态。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：完成后延迟任务又让事项出现在待办。
2. 先打通“在承诺详情设置等待条件、稍后处理或完成，查看完整过程”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 模拟器调试时钟跨到期边界，演示等待、延后、完成和重启。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
