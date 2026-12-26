# 23: 在 Persona 里看到一张 Personal 摘要卡

**What to build:** 在隔离宿主打开一张只含授权分类数量的卡片。

**Blocked by:** 02: 在 Mac 只读预览一个 Persona 分类

**Status:** ready-for-agent

## Problem Statement

每次查摘要都要离开 Persona。

## Solution

在可用的 overview_card 中打开只读分类页，不改变宿主导航结构。

## User Stories

1. As a Persona user, I want to see a compact count, so that I stay in the host.
2. As a Persona user, I want to inspect the category, so that I know the source.
3. As a Persona user, I want to disable the card, so that I control visibility.
4. As a Persona user, I want to recognize stale data, so that I can refresh deliberately.

## Implementation Decisions

* 先验证目标宿主、扩展协议、官方开发加载及受支持数据交接，缺任一则阻塞；只取合成分类授权摘要。
* 宿主仅展示数量和时间，禁用即清缓存，不靠内置助手自动挂载 MCP。

## Testing Decisions

参考 ExtensionUIv3Tests，在隔离宿主真实导航检查。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 合成分类两条显示 2，点开只有许可摘要。
* [ ] AC2 断开显示不可用或旧值时间，拒绝权限不显示数值。
* [ ] AC3 禁用后入口消失，原始条目和其它扩展未变。
* [ ] AC4 在隔离 Persona 配置展示启用、进入和禁用，缺受支持宿主时报阻塞，留可回放证据。
* [ ] AC5 按统一协议测量，宿主已有摘要时开卡 P95 ≤ 500 ms。

## Out of Scope

修改旧源码或安装到正式 Hub。

## Further Notes

优先级 P2。回退：卸载测试扩展并清其自身缓存。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：卡片在权限撤销后继续泄露数量。
2. 先打通“在隔离宿主打开一张只含授权分类数量的卡片”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在隔离 Persona 配置展示启用、进入和禁用，缺受支持宿主时报阻塞。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
