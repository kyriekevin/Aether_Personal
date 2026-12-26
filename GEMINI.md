# Gemini 的本地执行协议

当前交付是计划，不是执行指令。所有操作以用户指定的票号、批次和授权为上限。首轮建议只做 01。这个目录是新的 Personal 工作区，不是 Persona、Atlas 或 Forge 的分支。不要在那些目录里落代码。不要把本地资料发给远端 tracker。

## 开工前

1. 读 `README.md`、`.scratch/personal-agent/spec.md`、目标 `issues/NN-*.md`（位于父规格同目录）、`PRODUCT.md` 和 `BASELINE.md` 相应段。依赖只读已集成版本和验收回执。工作量过大时提出切分，不私改标准。
2. 读 `~/dev/Aether_Forge/skills/mattpocock/{implement-spec,tdd,code-review}/SKILL.md`。单票可辅读 `implement/SKILL.md`。按真实路径解析相对引用。Skill 菜单不全就直接读文件。不重复发布 to-spec 或 to-tickets；本地工单已经是这两项的产物。
3. `python3 -B tools/check_plan.py` 校验结构。`python3 -B tools/check_plan.py --done 01,02` 仅按已核实集成票计算下一批，不会关闭票。`--ticket 03` 输出单票委派语。编号有前导零。不要把 ready-for-agent 误当成依赖已满足。
4. 先核对真实工作区、当前分支、工作树是否干净及现有约束。本包未初始化 Git。获准实现后，若仍无 Git，只在此新目录建立本地 main 和规划基线；先排除构建产物、个人数据库、附件、模型配置和未脱敏回执，仅明确加入本包文件。不得误用上级仓库。禁止自动 push、PR、真机安装和生产接入。
5. 从基线建立 `integration/personal-agent`。每票 fresh context、独立 worktree 和 `feat/pa-NN-<slug>`，依据集成分支最新提交。合入前同步最新集成分支后复验。只并行不同写集的票；共同改导航、工程清单、持久化迁移时串行。不要 reset 用户已有工作。无子代理时按票启动新会话并显式记录降级，不能自称已完成独立审查。

## 每张票的工作顺序

1. 协调者只传上下文指针与验收门槛。另开实现者。采用 Forge worker 模式时首行写 `Read /Users/zyz/dev/Aether_Forge/skills/pstack/poteto-mode/worker.md before anything else.`，再给票号、根目录、基线、允许写集和证据要求。受限环境把绝对路径换为实际可访问的同版文件。缺路径不能猜测。
2. **先量基线。** 记录基线 SHA、环境、合成数据、设备和命令。旧版没有该动作就记不支持，并量最近共用的启动、列表或查询路径；绝不补造旧指标。只在隔离数据中重现票内首个失败。优先从公众入口写一个会红的测试，记录正确的失败原因，编译失败不算行为红灯。
3. **一次一个行为。** 按票内指定顺序 RED → 最小 GREEN → 重构。先用真实界面和持久化，外部边界用故障替身；另跑要求的实际服务或隔离二进制。不要只实现演示字符串、固定输出或用测试构造预期值。增加一条不同输入的自由探索反例。组件确需复用时再抽取。
4. **验证。** 从干净档案执行主场景、反例、取消或故障恢复、重启。UI 先做可丢弃的交互小样，交付前在实际构建上录制。时延用相同设备、Release 配置、固定数据，预热 5 次再测 30 次，排序第 29 个为 P95。测用户动作到可见结果或持久化回执，按票指定区间；不要剔除超时。涉及网络时单列端到端、首反馈和失败率，未真实调用不能声称模型通过。任一票面上限超标即失败。不得用本探针时延冒充 App 时延。
5. **回执。** 保存脱敏证据到本地 `evidence/NN/<head>/`，含命令、退出码、日志、截图或录屏、度量原始样本、AC 逐项对应、未覆盖项、回退步骤。外部接口看实际出站请求或隔离侧回读。签名、真机、权限、模型入口缺失就标 `blocked` 并写缺的最小条件；不能靠截图或 mock 勾掉真实联调。
6. **集成。** 英文 Conventional Commit。交独立合并者检查差异，所有改变交互的票须在合入前留给所有者看真实效果；外部传输、写入与通知另需明确启用。合并者集成后复验并把 `NN / base / head / integration SHA / evidence / verdict` 记入本地 `evidence/ledger.md`。只有接受并集成者算 done。不要改父规格。单票授权在这里停止；批次授权内才重新计算 frontier。
7. **收尾。** 批次结束用固定比较点对集成分支执行 code-review，分别报告 Standards 和 Spec，另开干净上下文修发现的问题并重验。无独立评审环境则报告未评审。仅清理自己的已合入且干净的临时 worktree。无外部发布权限。

## 启动和测试约定

拟定写集在 `README.md`。这不是现成构建命令。01 建立最小可运行 iOS 工程和可复用验证入口，02 建立独立 Mac 读桥验证入口。建议由各自票提供 `make verify-ios` 或 `make verify-bridge` 等价命令并记录最终 scheme 与目标设备。不能让两个根票同时修改同一工程文件。后续先发现真实入口，再报告实际命令。可用 `xcrun simctl list devices available` 查模拟器，`xcodebuild -list` 确认 scheme。优先工程生成、临时 DerivedData 和独立模拟器容器。不要清空已有设备。

Apple 侧用 Swift Testing/XCTest 和 UI 自动化。桥接优先复用安装包 stdio，先在 Mac 运行 `python3 -B tools/probe_spaces.py`。探针只作兼容性证明，不允许加生产参数。若已安装版本改变，先检查安装清单与 tools/list；缺失时报告，不偷偷回退全量快照或读取真实目录。真实写测试永远是一次性副本，依赖用户批准。Atlas 测试和 Persona 历史测试只作先例，不能复制旧代码或用它们代替新产品测试。

## 结果格式

```text
PA-NN / verdict: ready-for-review | blocked | failed | integrated
base → head → integration（未合入写未合入）
实际写集 / 改变了什么 / 如何回退
AC 编号 → 复现命令或实际操作 → 预期与实测 → 证据相对路径
红灯、绿灯、自由探索反例、重启、集成回归
性能：设备、数据量、基线与候选 P95、原始样本、失败数
权限与外部副作用：请求范围、回读或零发送证明
Standards / Spec / 所有者交互审阅 / 剩余阻塞
```
