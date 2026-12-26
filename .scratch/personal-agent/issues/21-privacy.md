# 21: 导出个人档案并清除本机来源

**What to build:** 查看数据归属、导出自有原文与结果，按范围删除并验证。

**Blocked by:** 03: 在 iPhone 打开 Mac 选出的只读空间；05: 把一条午餐拆成可修正的本地结果

**Status:** ready-for-agent

## Problem Statement

用户需要能离开产品，且本机删除不能误删原系统。

## Solution

我的页面预览影响范围，个人数据可移植，来源缓存可撤权。

## User Stories

1. As an owner, I want to inspect data types, so that I know what is local.
2. As an owner, I want to export my notes, so that I can leave.
3. As an owner, I want to cancel deletion, so that I avoid accidents.
4. As an owner, I want to clear local traces, so that the source remains untouched.

## Implementation Decisions

* 导出带版本、原文、时间、本人结果和关系，排除远端正文和凭据。新增模块必须登记自有数据和清除行为。
* 清除前精确预览，取消无影响，确认后清理本地副本、附件、索引、缓存和待处理任务，明确外部副本边界。

## Testing Decisions

用系统导出文件和冷启动搜索验证，借鉴来源撤销案例。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 合成两条自有记录与一条外来记录，独立读取导出仅见自有记录和值。
* [ ] AC2 取消清除后数量不变；确认后重启及旧响应不恢复，外部原样本未变。
* [ ] AC3 导出失败不丢原数据；未登记数据类型禁止宣称完整导出。
* [ ] AC4 用一次性档案导出、核对、取消、清除并复查，留可回放证据。
* [ ] AC5 按统一协议测量，千条无附件导出 P95 ≤ 2 s。

## Out of Scope

远端删除、云备份擦除。

## Further Notes

优先级 P1。回退：撤掉导出入口，取消未完成清除，不承诺恢复已确认删除。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：外来正文被混入个人导出。
2. 先打通“查看数据归属、导出自有原文与结果，按范围删除并验证”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 用一次性档案导出、核对、取消、清除并复查。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
