# 19: 在今日继续上次观看

**What to build:** 固定一部在看作品，恢复进度并在已看完时移除。

**Blocked by:** 03: 在 iPhone 打开 Mac 选出的只读空间；09: 打开今日，只看有用的三件事

**Status:** ready-for-agent

## Problem Statement

娱乐内容不应挤占截止提醒。

## Solution

使用来源进度供只读恢复，用户手动固定和隐藏。

## User Stories

1. As a viewer, I want to resume an item, so that I avoid searching.
2. As a viewer, I want to see progress, so that I know where to start.
3. As a viewer, I want to hide a card, so that home stays quiet.
4. As a viewer, I want to finish a series, so that stale prompts stop.

## Implementation Decisions

* 支持「娱乐」空间拆分后的三类影视分类：`series`（剧集与番剧）、`variety`（综艺与纪录片）与 `movie`（电影），同时兼容历史合成样本中的旧 `media` 分类（用户 2026-12-29 批准对齐新版空间结构）。
* 对 `series`、`variety`（及旧 `media`）只取来源原始 `progress`（及可选 `season_range`）文本；对无 `progress` 的在看 `movie` 不猜进度，仅展示在看状态与来源信息；绝不猜集数、不写来源状态（用户 2026-12-29 批准对齐新版空间结构）。
* `game`（游戏）和 `channel_event`（频道与赛事）仍保持独立分类，不混入继续观看，不把 `release_date` 解释为到期（用户 2026-12-29 批准对齐新版空间结构）。
* 当 Personal 观察到来源状态变为看完时记录「发现日」；发现日不等于看完日，不冒充完成日期，界面明确区分来源进度与发现时间（用户 2026-12-27 决定）。

## Testing Decisions

用首页固定卡与来源刷新路径验证。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 两部同名只固定选中一部，显示来源进度。
* [ ] AC2 刷新为已看完或弃看立即下架，来源断开不展示旧标题。
* [ ] AC3 不主动推送，不把常追频道混入观看进度。
* [ ] AC4 录制从娱乐到首页再刷新移除，留可回放证据。
* [ ] AC5 按统一协议测量，切回首页 P95 ≤ 350 ms。
* [ ] AC6 来源状态刷新为看完时只记录发现日，不写成看完日；详情明确显示发现日与来源进度，重启保持。

## Out of Scope

播放器和抓取观看历史。

## Further Notes

优先级 P1。回退：撤掉继续观看卡。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：进度变化后仍显示旧集数。
2. 先打通“固定一部在看作品，恢复进度并在已看完时移除”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 录制从娱乐到首页再刷新移除。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
