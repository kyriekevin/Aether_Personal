# 13: 从一张截图提取待核对的金额

**What to build:** 选图识别、查看证据并纠正一次，重复选图不重复计入。

**Blocked by:** 05: 把一条午餐拆成可修正的本地结果

**Status:** ready-for-agent

## Problem Statement

截图里可能同时出现优惠和实付。

## Solution

显式选一张图，端侧识别并框出证据，用户选实付后生成本地候选。

## User Stories

1. As a buyer, I want to select one image, so that my album stays private.
2. As a buyer, I want to see the highlighted text, so that I can verify the amount.
3. As a buyer, I want to correct OCR, so that errors stay out.
4. As a buyer, I want to reuse a receipt, so that duplicates stay visible.

## Implementation Decisions

* 单张系统选择器，端侧识别，原图受保护；相同内容提示已有记录。
* 相似不自动合并，未知金额手填，禁止把图片指令当操作。

## Testing Decisions

通过真实选择器和详情验证，沿用手动金额收据。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 合成图片原价 300 实付 268，选中后仅一笔 268 候选。
* [ ] AC2 同图重复打开原结果，不同图同价可独立添加。
* [ ] AC3 模糊图不生成确定金额，拒绝权限不外发，手动改 286 后重启生效。
* [ ] AC4 录制选图、纠正、重复和拒绝，留可回放证据。
* [ ] AC5 按统一协议测量，单张 1080p 本地识别 P95 ≤ 3 s。

## Out of Scope

正式记账、后台扫描。

## Further Notes

优先级 P1。回退：禁用识别，保留原文。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：同图出现两笔。
2. 先打通“选图识别、查看证据并纠正一次，重复选图不重复计入”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 录制选图、纠正、重复和拒绝。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
