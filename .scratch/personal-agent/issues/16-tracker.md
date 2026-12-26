# 16: 一句话创建通勤跟踪器

**What to build:** 预览和确认自定义表单并固定在今日。

**Blocked by:** 07: 让一句话生成待确认的本地卡片；09: 打开今日，只看有用的三件事

**Status:** ready-for-agent

## Problem Statement

新的生活实验不应每次都写一个模块。

## Solution

描述地铁或骑车、分钟和心情，确认后可直接填写并查看趋势。

## User Stories

1. As a commuter, I want to describe a tracker, so that I need no code.
2. As a commuter, I want to preview it, so that I know what is stored.
3. As a commuter, I want to log a ride, so that I can compare modes.
4. As a commuter, I want to archive it, so that history survives.

## Implementation Decisions

* 白名单枚举、整数、日期；只渲染原生表单、列表、趋势，绑定版本与本地作用域。
* 改版先看差异，旧值按原单位保留，拒绝未知字段和外部动作。

## Testing Decisions

沿用模型候选卡和首页固定入口，测实际渲染及重开。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 预览取消不落分类；确认后一张卡，骑车 20 分钟重启可回看。
* [ ] AC2 负分钟拒绝，非法脚本与未授权财务引用整份拒绝。
* [ ] AC3 增可选字段不丢旧数据，回退保留记录，归档移除快捷入口。
* [ ] AC4 用实际模型生成一个通勤表单并演示非法配置被拒，留可回放证据。
* [ ] AC5 按统一协议测量，合法定义到首屏 P95 ≤ 300 ms。

## Out of Scope

任意代码、修改 Persona 分类。

## Further Notes

优先级 P1。回退：恢复上一版定义。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：取消预览后首页仍出现卡片。
2. 先打通“预览和确认自定义表单并固定在今日”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 用实际模型生成一个通勤表单并演示非法配置被拒。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
