# 24: 在已配对的 Mac 和 iPhone 间刷新一类数据

**What to build:** 用用户显式发起的安全传输替代手搬一个只读包。

**Blocked by:** 21: 导出个人档案并清除本机来源

**Status:** ready-for-agent

## Problem Statement

文件导入不适合日常刷新。

## Solution

选一类、展示目标设备和字段、授权一次、手机接收并可断开。

## User Stories

1. As a device owner, I want to select the recipient, so that only my phone receives it.
2. As a device owner, I want to preview fields, so that I limit disclosure.
3. As a device owner, I want to retry safely, so that rows do not duplicate.
4. As a device owner, I want to disconnect, so that future transfers stop.

## Implementation Decisions

* 使用平台已认证加密传输和明确配对，复用完整包校验，不搭公网服务；只用合成设备资料。
* 设备和类别分别授权，版本倒退拒绝，断线保留上一版，接收端撤权清缓存。

## Testing Decisions

复用导入和撤权用例，在两台获准测试设备回读。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 只选设备分类，接收端无健康与财务字段。
* [ ] AC2 中断、重发同批一次完成，旧版不能覆盖新版。
* [ ] AC3 撤权后新传输失败，离线另一端明确说明无法远程擦除。
* [ ] AC4 录制双端接收和断开，未有两台授权设备或签名则阻塞，留可回放证据。
* [ ] AC5 按统一协议测量，本地网络 100 条合成文本确认至可见 P95 ≤ 5 s。

## Out of Scope

公网服务和生产同步。

## Further Notes

优先级 P2。回退：关闭配对入口，回到合成包手动导入。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：未选分类随刷新外发。
2. 先打通“用用户显式发起的安全传输替代手搬一个只读包”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 录制双端接收和断开，未有两台授权设备或签名则阻塞。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
