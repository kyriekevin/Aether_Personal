# 09: 打开今日，只看有用的三件事

**What to build:** 查看可解释的到期事项、快速打卡和可固定卡片，自己决定排序。

**Blocked by:** 06: 一点记咖啡，误触立即撤销；08: 把发照片的承诺跟到完成

**Status:** ready-for-agent

## Problem Statement

首页如果天天生成日报或自动改布局，我很难形成习惯。

## Solution

今日优先列已到期再列今天将到期，最多三条；剩余可展开，下面是我固定的卡片。

## User Stories

1. As a daily user, I want to open a quiet home, so that I see no filler.
2. As a daily user, I want to inspect why a card appears, so that I can decide.
3. As a daily user, I want to reorder a card, so that my layout remains stable.
4. As a daily user, I want to complete a matter inline, so that the list updates.

## Implementation Decisions

* 主页从本地事项和快记投影读取，排序平手按稳定标识；稍后、完成或忽略立刻重算，忽略展示不等于完成事项。
* 固定卡布局按用户操作持久化，任务不可重排已固定区。标题、主值、出处和下一步分层，输入仍可直接记。
* 提供低频「那年今日」卡：可关闭、可屏蔽指定时间段，屏蔽期内不出现，不占优先三件额度，也不改变固定卡排序（用户 2026-12-27 决定）。

## Testing Decisions

从实际今日页、来源页和重启验证，参照 HomeCalendarWidgetTests 的日期边界，不按视图树截图像素验收。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 五条到时事项只露三条，其余可进全部；点原因能回原承诺；完成后下一条补位。
* [ ] AC2 没有待办时无空白日报、无推送，仍可一键记咖啡；隐藏卡片不丢数据。
* [ ] AC3 重排固定卡后重启顺序不变；辅助大字单列不遮输入，明暗模式状态不只靠颜色。
* [ ] AC4 录制首用、五项、完成、隐藏、重排和辅助大字的真实页面，留可回放证据。
* [ ] AC5 按统一协议测量，1,000 件加 6 张卡，切入今日首屏 P95 ≤ 350 ms。
* [ ] AC6 低频「那年今日」卡可关闭，也可屏蔽指定时间段；屏蔽期内不出现，关闭或屏蔽重启保持，不占优先三件额度。

## Out of Scope

自动排版、未经允许的系统通知。

## Further Notes

优先级 P0。回退：默认落回时光，保留布局偏好。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：固定顺序被新建议改写。
2. 先打通“查看可解释的到期事项、快速打卡和可固定卡片，自己决定排序”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 录制首用、五项、完成、隐藏、重排和辅助大字的真实页面。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
