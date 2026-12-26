# 20: 检查、纠正和忘记个人偏好

**What to build:** 让一条明确偏好仅在指定范围内改变下次建议。

**Blocked by:** 07: 让一句话生成待确认的本地卡片

**Status:** ready-for-agent

## Problem Statement

模型可能把一次选择当永远有效。

## Solution

我的页面展示来源、范围、有效期与修改记录，删除后重新提问可验证。

## User Stories

1. As an owner, I want to approve a preference, so that one-off choices stay temporary.
2. As an owner, I want to see its source, so that I understand suggestions.
3. As an owner, I want to change scope, so that other areas stay private.
4. As an owner, I want to forget it, so that future prompts omit it.

## Implementation Decisions

* 仅用户明确确认形成偏好；按本地范围和有效期组装最小上下文。
* 忘记时撤缓存和索引、作废在途结果，原文另行管理，禁止自动从旧记录复活。

## Testing Decisions

从偏好页和下一次实际合成请求对比，沿用模型出站观测。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 一次说喜欢窗边不自动记，确认后仅旅行上下文带此偏好。
* [ ] AC2 改为走道后请求不再有旧值，其他范围无两者。
* [ ] AC3 过期或忘记后重启和旧响应均不会恢复，仍可独立查看原文。
* [ ] AC4 展示授权前后脱敏请求差异和忘记后重试，留可回放证据。
* [ ] AC5 按统一协议测量，千条偏好筛选 P95 ≤ 150 ms。

## Out of Scope

修改 Persona 记忆库。

## Further Notes

优先级 P1。回退：禁用偏好注入。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：删除后旧偏好仍进入请求。
2. 先打通“让一条明确偏好仅在指定范围内改变下次建议”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 展示授权前后脱敏请求差异和忘记后重试。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
