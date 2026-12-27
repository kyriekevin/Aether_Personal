# 31: 周/月/自定义阶段回顾

**What to build:** 按周、月或自定义阶段汇总确定性统计并回查每项来源，可搭配每日代表照片；无 AI 也可用，AI 只做挑选与叙述。

**Blocked by:** 04: 从日历找到补记，纠正时间并撤回；05: 把一条午餐拆成可修正的本地结果；29: 读相册与每日代表照片

**Status:** ready-for-agent

## Problem Statement

回顾一段时间需要自己逐条翻记录，数字和来源容易对不上。

## Solution

生成周、月或自定义阶段回顾视图，所有统计确定性计算并可逐项回查来源；可选 AI 只做挑选与叙述，不产生或修改数字。

## User Stories

1. As a reflective user, I want a weekly, monthly or custom-stage review, so that I can see patterns.
2. As an owner, I want every number to link back to its source records, so that I can trust it.
3. As a privacy-conscious user, I want review to work without AI, so that no data leaves my device.
4. As a user with photos, I want representative photos included, so that review feels personal.

## Implementation Decisions

* 阶段由左闭右开日期范围定义，按发生地当地日归属；统计全部为确定性本地计算并记录计算口径，缺值不等于零。
* 每条记录有可见性（仅自己看 / 可分享）与精选 / 隐藏标记；回顾只纳入可见且未隐藏内容，可分享版本排除仅自己看的内容（用户 2026-12-27 决定）。
* AI 仅可在当前许可的最少字段内挑选与叙述，不得修改数字或新增事实；无 AI 或拒绝授权时完整可用，拒绝后不换渠道重送。

## Testing Decisions

固定时钟与合成数据，从时光页回顾视图、来源回查与重启验证。只断言用户可见结果、可读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序；不依赖真实模型。

## Acceptance criteria

* [ ] AC1 2026-12-21 至 2026-12-27 周回顾显示支出候选合计（CNY 分）、咖啡杯数、承诺完成数与记录天数，与本地结果逐项一致。
* [ ] AC2 点任一统计可回查其来源记录；修改或撤销一条后回顾数字随动，撤回后恢复。
* [ ] AC3 自定义阶段（如 2026-12-24 至 2026-12-26，左闭右开）只纳入范围内记录；隐藏或仅自己看的记录不出现在可分享版本。
* [ ] AC4 在模拟器演示周回顾、来源回查、修改后更新与无网络可用，留可回放证据；含照片时显示每日代表照片。
* [ ] AC5 按统一协议测量，10,000 条记录生成周回顾并显示首屏 P95 ≤ 500 ms。

## Out of Scope

云端 AI、社交分享发布、跨设备同步。

## Further Notes

优先级 P1。回退：隐藏回顾入口，保留原始记录与确定性统计接口。交互改动交所有者审阅；外部操作须独立授权。AI 叙述为可选项，未接入模型时标 blocked，不得冒充。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：修改一条记录后回顾统计不随动或无法回查来源。
2. 先打通“按周/月/自定义阶段生成确定性回顾并逐项回查来源”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在模拟器演示周回顾、来源回查、修改后更新与无网络可用。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
