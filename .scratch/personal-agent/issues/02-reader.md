# 02: 在 Mac 只读预览一个 Persona 分类

**What to build:** 在 Mac 选择一个合成分类，翻页并查看原条目出处。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

## Problem Statement

已有业务条目不应该重录，但会话空间和业务空间同名，快照又可能很旧。

## Solution

提供独立 Mac 命令行的分类选择、预览、来源详情和明确的不可用提示。

## User Stories

1. As a Mac owner, I want to list only allowed categories, so that private areas stay hidden.
2. As a Mac owner, I want to page through records, so that nothing drops at the boundary.
3. As a Mac owner, I want to open a source by ID, so that titles can repeat.
4. As a Mac owner, I want to see incompatible versions, so that old exports never pass as live data.

## Implementation Decisions

* 只接受显式选中的隔离数据源，先 tools/list、schema，再按空间和分类 query；输出仅含许可字段、来源键和观测时刻。
* 普通查询无 revision，固定排序、检查页内外身份及总数，完整复扫比较内容指纹，不一致时最多再试一轮，仍冲突则不发布，标注非事务快照。
* 命令行就是本票用户界面，独立于手机工程，不许读真实 JSON 或用 track 名授权。

## Testing Decisions

以安装包进程和实际命令行 stdout、退出码为验收面，参考合成分页探针。以只读调用记录证明无写操作。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 合成两条同标题不同 ID，页长 1，预览两条且按 ID 回查各自值；无关分类标题不出现。
* [ ] AC2 相同总数中途替换一条，连续两轮不一致返回不稳定且无新包；缺 schema 权限时无 JSON 兜底。
* [ ] AC3 一阶段无效类型、空库和拒绝访问返回三种可区分结果；原样本字节不变。
* [ ] AC4 在隔离 HOME 用安装包跑两页查询、回查和拒绝案例，展示命令及无写证明，留可回放证据。
* [ ] AC5 按统一协议测量，两条合成查询含进程启动与复扫 P95 ≤ 2 s。

## Out of Scope

真库、常驻服务、网络监听、远端写操作及 iOS UI。

## Further Notes

优先级 P0。回退：撤掉独立读桥，不动原空间。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：同标题第二条翻页后丢失或回查第一条。
2. 先打通“在 Mac 选择一个合成分类，翻页并查看原条目出处”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在隔离 HOME 用安装包跑两页查询、回查和拒绝案例，展示命令及无写证明。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
