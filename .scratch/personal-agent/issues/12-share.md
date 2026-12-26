# 12: 分享链接到可搜索的收藏

**What to build:** 从 iOS 分享菜单存链接和摘录，离线查到并打开原始出处。

**Blocked by:** 01: 在 iPhone 断网记一句话，强退后找回来

**Status:** ready-for-agent

## Problem Statement

看到资料时不愿切换应用，重复转发又会制造多个收藏。

## Solution

系统分享面板只收用户选中的 URL 与文字，展示本机收据，正文不可得时保留原链。

## User Stories

1. As a collector, I want to share a link directly, so that I keep context.
2. As a collector, I want to find an excerpt offline, so that I can reuse it.
3. As a collector, I want to review a duplicate, so that I avoid losing notes.
4. As a collector, I want to keep an inaccessible link, so that I can open it later.

## Implementation Decisions

* 分享扩展和主应用用受保护的交接队列及稳定请求标识；先写成功再回执，应用导入后去重。
* 只接受 http 和 https；保留原 URL、来源和摘录；不盲删查询参数；同 URL 再分享提示追加或独立存，正文未取得明确标注。

## Testing Decisions

经系统分享面板、主 App 搜索、详情验证，参考 PersonaShare 与 OutboxRestoreTests；观察网络边界，禁止后台跟链。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 主程序未启动时系统分享成功，离线再开按摘录搜到一条，点详情有原链接。
* [ ] AC2 同一次交接重放仍一条；再次主动分享保留新摘录选择，查询参数不同不自动并。
* [ ] AC3 脚本协议拒绝，无正文不生成摘要；扩展取消不产生半条，交接失败不报成功。
* [ ] AC4 用真实系统分享面板从浏览器送入合成链接，杀进程后回搜和打开，签名或共享容器不足时报阻塞，留可回放证据。
* [ ] AC5 按统一协议测量，点击存入到本机收据 P95 ≤ 500 ms，不含用户选应用时间。

## Out of Scope

自动访问登录页、爬取小红书、图片 OCR。

## Further Notes

优先级 P0。回退：停用分享入口，保留待接收队列和已存原链。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：主应用未运行时分享成功但下次启动无内容。
2. 先打通“从 iOS 分享菜单存链接和摘录，离线查到并打开原始出处”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 用真实系统分享面板从浏览器送入合成链接，杀进程后回搜和打开，签名或共享容器不足时报阻塞。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
