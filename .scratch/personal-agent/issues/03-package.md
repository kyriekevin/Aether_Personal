# 03: 在 iPhone 打开 Mac 选出的只读空间

**What to build:** 从文件选择器导入受限预览，展开条目并撤掉来源。

**Blocked by:** 01: 在 iPhone 断网记一句话，强退后找回来；02: 在 Mac 只读预览一个 Persona 分类

**Status:** ready-for-agent

## Problem Statement

Mac 上能查到的内容不等于手机能授权读取，整体复制会泄露无关分类。

## Solution

Mac 只导出所选合成字段，手机先预览范围，确认后出现“空间”，可离线回看并撤销。

## User Stories

1. As a phone owner, I want to review a package before import, so that I can reject overbroad data.
2. As a phone owner, I want to see source freshness, so that I know this is a snapshot.
3. As a phone owner, I want to refresh a row, so that its old version is replaced.
4. As a phone owner, I want to remove one source, so that my own notes remain.

## Implementation Decisions

* 约定版本、来源实例、允许分类和字段、完整范围、观测时间、条目 ID 与指纹。拒绝未知版本和越界字段；只展示业务条目，不导入会话。
* 同一来源同范围完整包原子替换，旧版拒绝，缺页或失败保留原视图并示过期，引用失效不按标题重绑。
* 本票只用合成包，明示文件副本由用户管理，不宣称实时同步。

## Testing Decisions

用系统文件选择器和空间详情验证，参考探针的两个 ID；核查撤权后重新打开的列表及存储边界。只断言用户可见结果、可回读状态和外部效果。分别保留一个成功样本和一个反例，不断言私有调用顺序。

## Acceptance criteria

* [ ] AC1 预览只含选定分类；取消后零条，确认后可离线点回来源和采集时间。
* [ ] AC2 同包两次仍两条；更新一条、移除另一条的完整包只余更新版；截断包不会清空旧内容。
* [ ] AC3 越权夹带别类字段整包拒收；撤权重启后无标题、搜索及缓存结果，本机原文仍在。
* [ ] AC4 在 Mac 生成合成导出，再从模拟器文件选择器导入、替换、撤权及重启，留可回放证据。
* [ ] AC5 按统一协议测量，已选 500 条合成记录从确认到可浏览 P95 ≤ 1.5 s。

## Out of Scope

真数据传输、静默同步和修改来源。

## Further Notes

优先级 P0。回退：关闭导入入口，撤销缓存而不动原文。交互改动交所有者审阅；外部操作须独立授权。

## Gemini execution

1. 从最新集成基线取本票独立工作区。先量基线，然后写红灯：撤销来源后同名本地记录也被误删。
2. 先打通“从文件选择器导入受限预览，展开条目并撤掉来源”这一个行为，再逐个加入边界用例。逐项 RED → GREEN → 重构，用另一组合成输入做自由探索。
3. 在 Mac 生成合成导出，再从模拟器文件选择器导入、替换、撤权及重启。将 AC1 至 AC5 逐项绑定实测结果，提交命令、原始度量、失败恢复与回退证据。外部通道不可用标 blocked，不得冒充已联调。交独立合并者复验，不顺手开下张票。
