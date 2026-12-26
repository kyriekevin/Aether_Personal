# 01: 在 iPhone 断网记一句话，强退后找回来

**What to build:** 时光页写下第一条原文，立即看到持久化回执，重启仍可打开。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

## Problem Statement

通勤时网络随时中断。我无法判断界面里的文字是临时气泡，还是已经可靠保存。

## Solution

空白时光页直接给输入框。保存完成出现时间、摘要和“已存本机”。故障时保留输入并提供重试，绝不等云端。

## User Stories

1. As a commuter, I want to type offline, so that I can remember a thought without service.
2. As a writer, I want the original punctuation retained, so that the meaning survives.
3. As a reader, I want to reopen a saved entry after a restart, so that I can trust the receipt.
4. As a hurried user, I want a repeated submission handled once, so that a double tap does not duplicate my entry.
5. As an owner, I want a failed save to preserve the draft, so that I can retry it.

## Implementation Decisions

* 只构建最小原生 iPhone 时光页、详情和受设备保护的本地存储。输入持有稳定请求 ID，提交成功后才换 ID。空白不可提交，非空原文逐字保留。
* 同一事务落 Capture、默认记录和可恢复回执。记录发生时间、原时区、接收时间。详情只读，表面用普通中文，不生成空 Tab。提供隔离构建与测试入口。

## Testing Decisions

通过实际输入框、列表、详情、重启做黑盒验证。参考 OutboxRestoreTests 的独立临时目录和消息身份。不断言数据库表名。外部副作用用断网运行验证。

## Acceptance criteria

* [ ] AC1 断网输入两行“午饭，先记下。\n今晚发照片”，点击保存后显示已存本机；终止 App 再开，详情逐字一致，事件仅一条。
* [ ] AC2 同一提交快速触发两次只出现一条；主动重新输入相同内容另存后有两条。仅空白输入不能产生事件。
* [ ] AC3 注入一次磁盘写入失败，界面不显示成功，输入仍在；恢复后点重试仅新增一次，重启仍在。全程无模型或 Hub 依赖。
* [ ] AC4 在 iPhone 模拟器录制首次启动、失败重试、断网杀进程恢复；大字下能提交，VoiceOver 能读状态。附自动化和录屏。
* [ ] AC5 按统一测量协议，从点保存到耐久回执 P95 ≤ 200 ms，使用预存 1,000 条合成记录的本地档案。

## Out of Scope

模型、Persona 连接、云同步、附件、完整四区导航和复杂数据模型。

## Further Notes

优先级 P0。交互需所有者审阅。回退到上一个可读格式；首版无旧读者时保留档案，只撤测试构建，禁止删除用户数据。

## Gemini execution

1. 先写“已存后强退再开只读回一条”的失败场景。建立独立 iPhone 目标和能从干净工作树运行的验证入口，先完成最窄一条，再补重放和写满失败。
2. 在真实构建复演 AC1 至 AC5，再用带 emoji 和换行的不同内容探索。按执行协议提交基线、命令、样本、录屏和回退说明。
3. 交独立合并者与所有者审阅。只做本票，不把工程搭建当作验收完成。
