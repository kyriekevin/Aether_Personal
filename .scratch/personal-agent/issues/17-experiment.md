# 17: 比较晚咖啡与次日睡眠

**What to build:** 查看两组天数、均值和被排除日期。

**Blocked by:** 03: 在 iPhone 打开 Mac 选出的只读空间；06: 一点记咖啡，误触立即撤销

**Status:** ready-for-agent

## Problem Statement

饮食确认和已回写不是两次摄入，缺测不该当零。

## Solution

选择有记录的日期，展示下午两点后摄入与明确无摄入两组的次日睡眠。

## User Stories

1. As a self-tracker, I want to see paired days, so that I can audit the comparison.
2. As a self-tracker, I want to see omissions, so that missing days stay unknown.
3. As a self-tracker, I want to check units, so that cups are not milligrams.
4. As a self-tracker, I want to withdraw health access, so that the result disappears.

## Implementation Decisions

* 本地咖啡和已授权饮食依证据关联，无法判重先剔除；doing 与 done 均可，取消与估算不可。
* 当地 14:00 含边界，次日睡眠按醒来日，未明确无摄入不当对照；每组至少三日才展示差异，不推断因果。

## Testing Decisions

固定六对日期手算，从比较页点开两侧来源。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 两组三日睡眠 6、7、8 与 7、8、9，均值 7 与 8 小时，差 -1 小时。
* [ ] AC2 取消、缺时间、未知时区、缺次日睡眠列明排除原因，样本不足不下结论。
* [ ] AC3 同杯重复来源不叠加，撤销健康授权后无残留图和摘要。
* [ ] AC4 演示合成六天与撤权前后，留可回放证据。
* [ ] AC5 按统一协议测量，365 天计算 P95 ≤ 400 ms。

## Out of Scope

诊断和 HealthKit 写入。

## Further Notes

优先级 P1。回退：隐藏实验且清理派生值。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：缺测被当作零小时。
2. 先打通“查看两组天数、均值和被排除日期”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 演示合成六天与撤权前后。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
