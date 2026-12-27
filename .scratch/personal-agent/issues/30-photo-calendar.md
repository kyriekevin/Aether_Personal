# 30: 照片日历

**What to build:** 在日历中按日浏览照片与当日记录，看到有照片的日子并进入当日回看。

**Blocked by:** 04: 从日历找到补记，纠正时间并撤回；29: 读相册与每日代表照片

**Status:** ready-for-agent

## Problem Statement

时间轴只列文字，按日期找照片和当天事实缺少一个入口。

## Solution

复用 PA-04 的日历与 PA-29 的相册推荐，在月历标出有照片的日期，点选日期查看当日照片与记录。

## User Stories

1. As a journal owner, I want to see which days have photos in a calendar, so that I can revisit them.
2. As a journal owner, I want to open a day to see its photo and records together, so that context stays together.
3. As a privacy-conscious owner, I want the calendar to show no photo count when access is denied, so that nothing leaks.
4. As a traveler, I want to jump to a month or year, so that I can find a trip quickly.

## Implementation Decisions

* 日历只读取本机相册中已授权的资产与本地记录，日期按发生地当地日归属；不复制原图、不写相册、不上传。
* 无授权或权限撤销时只显示文字日期与记录，不显示照片数量或占位缩略图；空日可返回，纯日期不造时刻。
* 复用 PA-04 的日期带、稳定排序与空日返回，不新增第五个 Tab，作为时光页“日历”视图内的照片层。开发测试只用合成照片（用户 2026-12-27 决定）。

## Testing Decisions

用日历、当日详情与重启验证；合成照片库加固定时钟。只断言用户可见结果、可读状态和外部效果。分别保留一个成功样本和一个拒绝权限反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 月历只在有授权照片或记录的日子标记；点选 2026-12-26 显示当日代表照片与同一事实的文字记录。
* [ ] AC2 切换月份或年份后选择保持；空日可返回且不显示虚构照片。
* [ ] AC3 拒绝或撤销照片权限后不显示照片计数或缩略图，文字记录仍在；重启不恢复旧照片缓存。
* [ ] AC4 在模拟器用合成照片库演示月历浏览、进入某日、空日返回与撤权，留可回放证据。
* [ ] AC5 按统一协议测量，10,000 条记录与 5,000 张合成照片下切换月份到首屏照片标记 P95 ≤ 350 ms。

## Out of Scope

云端相册、地图轨迹、原图编辑。

## Further Notes

优先级 P1。回退：隐藏日历照片层，保留纯文字日历。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：拒绝照片权限后日历仍显示照片计数或缩略图。
2. 先打通“在日历中按日浏览照片与当日记录”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成照片输入做自由探索。
3. 在模拟器用合成照片库演示月历浏览、进入某日、空日返回与撤权。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
