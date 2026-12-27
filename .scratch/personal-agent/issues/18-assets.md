# 18: 为一台设备跟进维修

**What to build:** 在数码空间选择设备，跟到取回并保留历史。

**Blocked by:** 03: 在 iPhone 打开 Mac 选出的只读空间；08: 把发照片的承诺跟到完成

**Status:** ready-for-agent

## Problem Statement

设备状态无法表达等维修回复。

## Solution

关联设备来源和本地事项，在设备详情查看进度。

## User Stories

1. As a device owner, I want to select a specific device, so that identical models stay distinct.
2. As a device owner, I want to set a follow-up, so that I remember pickup.
3. As a device owner, I want to finish repair, so that reminders stop.
4. As a device owner, I want to keep a note, so that history survives.

## Implementation Decisions

* 绑定 device 来源 ID 而非型号；不写设备生命周期。
* 源撤销清理派生标题，保留本人另写的事项文本。
* 记录设备启用/停用日期（手填或来自合成来源）并据此显示陪伴天数；陪伴天数按当地日计算、左闭右开，不造时刻，停用后仍保留历史（用户 2026-12-27 决定）。

## Testing Decisions

复用事项历史和导入撤权测试。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 同名两台只有选中者展示维修。
* [ ] AC2 等回复前不催，取回后完成且在用状态不变。
* [ ] AC3 来源撤销后不靠同名设备重绑，不暴露来源标题。
* [ ] AC4 从详情发起维修并回读结束状态，留可回放证据。
* [ ] AC5 按统一协议测量，500 台列表回查 P95 ≤ 300 ms。
* [ ] AC6 启用/停用日期可手填并显示陪伴天数；停用后不再计入进行中但历史天数与记录保留，重启保持。

## Out of Scope

保修推定和联系维修店。

## Further Notes

优先级 P1。回退：解除绑定，保留事项。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：维修被挂到同名第二台。
2. 先打通“在数码空间选择设备，跟到取回并保留历史”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 从详情发起维修并回读结束状态。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
