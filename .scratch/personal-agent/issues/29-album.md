# 29: 读相册与每日代表照片

**What to build:** 经用户授权读取本机相册，自动为每天推荐一张代表照片，可替换或隐藏；拒绝授权时降级为文字卡。

**Blocked by:** 01: 在 iPhone 断网记一句话，强退后找回来

**Status:** ready-for-agent

## Problem Statement

回顾过去时不想手工挑照片；没有照片权限或不想授权时，也不能挡住回顾。

## Solution

经单独照片授权读取本机相册，按确定性规则自动推荐每日代表照片；用户可替换或隐藏，撤销授权后降级为文字卡。照片只在本机处理，不上传。

## User Stories

1. As a journal owner, I want the app to recommend a daily photo automatically, so that I do not pick photos by hand.
2. As a privacy-conscious owner, I want photos processed only on device, so that nothing is uploaded.
3. As an owner, I want to replace or hide a recommended photo, so that the chosen memory feels right.
4. As a user who declines photo access, I want a text-only review card, so that review still works.

## Implementation Decisions

* 读取相册需要独立显式授权（只读 PhotoKit），只在本机读取并只保存本地照片标识符与推荐原因；拒绝或撤销授权后立即清推荐缓存并降级为文字卡，不上传照片或元数据。
* 每日代表照片由确定性规则选出（时间邻近、清晰度等可用本地线索；缺失维度不猜），记录来源照片本地标识符、归属当地日与推荐原因，可回查。
* 用户替换或隐藏优先于自动推荐并持久化；隐藏某天的推荐不删除原相册照片，也不改原照片。开发测试只用合成照片（用户 2026-12-27 决定：直接读相册推荐，不要手动选）。

## Testing Decisions

从时光页回顾入口、每日代表照片卡与授权状态验证，用临时合成照片库；只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个拒绝授权反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 授权后自动为有照片的日子生成一张代表照片并显示推荐原因；未授权时同一页显示文字卡，零照片读取。
* [ ] AC2 替换或隐藏后重启保持；隐藏某天不删除或修改原相册照片。
* [ ] AC3 撤销相册授权后重启清除推荐缓存，不保留照片缩略图或元数据，文字卡仍可用。
* [ ] AC4 在模拟器用合成照片库演示授权、自动推荐、替换、隐藏与撤销授权降级，留可回放证据；真机相册推荐质量标注需用户真机验证。
* [ ] AC5 按统一协议测量，5,000 张合成照片的相册库生成某日代表照片并显示 P95 ≤ 1.5 s。

## Out of Scope

云端相册、人脸上传识别、跨设备同步、AI 上传照片。

## Further Notes

优先级 P1。回退：关闭相册读取入口，清推荐缓存，保留文字卡。交互改动交所有者审阅；外部操作须独立授权。真机相册推荐质量需用户真机验证。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：拒绝照片授权后仍展示照片或读取相册。
2. 先打通“经授权读相册并自动推荐每日代表照片，可替换或隐藏，拒绝授权降级文字卡”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成照片输入做自由探索。
3. 在模拟器用合成照片库演示授权、推荐、替换、隐藏与撤销降级；真机相册推荐质量标注需用户真机验证。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
