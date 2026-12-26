# 04: 从日历找到补记，纠正时间并撤回

**What to build:** 按发生日浏览、筛选和修正历史，看到单行或展开的同一条记录。

**Blocked by:** 01: 在 iPhone 断网记一句话，强退后找回来

**Status:** ready-for-agent

## Problem Statement

补记和修改会把旧事挤到今天，短记录又容易淹没长日记。

## Solution

时光页加入日期带、日历、摘要和原文展开，用户可改日期并撤销修改。

## User Stories

1. As a journal owner, I want to browse by event day, so that late notes stay in context.
2. As a journal owner, I want to scan compact rows, so that minor items take less space.
3. As a journal owner, I want to correct the date, so that I can fix mistakes.
4. As a journal owner, I want to undo the correction, so that the prior state returns.

## Implementation Decisions

* 按发生日和稳定 ID 排序，保存原时区和原始日期精度；无日期单列；修改不改原始输入。
* 修正产生版本，撤回指向原版本，不新建第二个事件；只显示实现过的筛选；保留筛选返回位置。

## Testing Decisions

用日历、时光和详情三个用户入口验证同一事实；沿用首票临时档案和固定时钟。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 今天补记昨天 23:55 的事只在昨天出现；纯日期不显示虚构的 00:00。
* [ ] AC2 改到今天后日历计数随动，撤销后恢复，重启详情仍是原始文字。
* [ ] AC3 两条同秒记录顺序稳定，空日可返回；辅助大字不截断主要操作。
* [ ] AC4 在模拟器连续完成补记、筛选、修正、撤回并录制日历前后变化，留可回放证据。
* [ ] AC5 按统一协议测量，本地一万条记录切换选中日期到首屏 P95 ≤ 300 ms。

## Out of Scope

地图、自动位置、图片故事。

## Further Notes

优先级 P0。回退：关闭日历增强，继续按版本展示时光。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：补记被错误排到接收日。
2. 先打通“按发生日浏览、筛选和修正历史，看到单行或展开的同一条记录”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在模拟器连续完成补记、筛选、修正、撤回并录制日历前后变化。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
