# 28: 把做不到的需求变成可拒绝的提案

**What to build:** 识别现有组件无法表达的需求，展示缺口和验收草案。

**Blocked by:** 16: 一句话创建通勤跟踪器

**Status:** ready-for-agent

## Problem Statement

模型不能为满足请求偷偷安装代码。

## Solution

跟踪器不支持时给出替代视图或一份可查看、放弃和本地导出的提案。

## User Stories

1. As an owner, I want to see missing capability, so that I understand limits.
2. As an owner, I want to review a fallback, so that I can proceed today.
3. As an owner, I want to discard a proposal, so that nothing is installed.
4. As an owner, I want to export a brief, so that I control development.

## Implementation Decisions

* 对照当前允许组件列表，区分缺功能与缺权限；提案只含问题、合成样例、权限和验收，不含来源记录。
* 明确导出本地 Markdown，重复意图复用提案，用户放弃后不再自动提出。

## Testing Decisions

通过生成预览与导出内容验证，参考非法定义拒绝场景。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 支持的通勤跟踪器正常创建，不制造研发任务。
* [ ] AC2 不支持的地图热区只显示替代建议，允许本地导出带验收草案。
* [ ] AC3 拒绝后重启无新提示、无安装、无远程发布；权限不足只说明权限不生成绕行方案。
* [ ] AC4 录制两类请求、拒绝及脱敏提案，并验证无外部写入，留可回放证据。
* [ ] AC5 按统一协议测量，能力校验至缺口显示 P95 ≤ 300 ms。

## Out of Scope

自动提 PR、安装模块或运行生成代码。

## Further Notes

优先级 P2。回退：关闭提案，恢复明确不支持。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：未支持的需求被伪装为已经上线。
2. 先打通“识别现有组件无法表达的需求，展示缺口和验收草案”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 录制两类请求、拒绝及脱敏提案，并验证无外部写入。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
