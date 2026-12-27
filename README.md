# Personal · 给 Gemini 的 31 张本地工单

这是可评审的本地规划，不是已实现的软件。没有向 Forge、Atlas 或 Persona 发 issue。所有状态仅表示材料完整，是否能做要看依赖与环境。先看 [现场证据](BASELINE.md)、[交互与数据口径](PRODUCT.md)、[父规格](.scratch/personal-agent/spec.md)、[执行协议](GEMINI.md)。目录中隐藏的 `.scratch` 可由下表直接打开。

## 直接给 Gemini

> 在 /Users/zyz/dev/Personal 工作。先读 README.md 和 GEMINI.md，按其中的 Forge 规范只实现 PA-01。用合成数据，在独立工作区做断网保存、强退恢复、重复提交和写入失败的实际演示。按票提交逐项证据，遇阻指出缺口，不触碰真实 Persona 或 Atlas，不发布，不继续下一票。

## 建议批次

* 首个可玩版本：01 → 05 → 07。即使没有模型，做到 05 也能试一次手工午餐纠错。02 可独立在 Mac 并行，随后 03 → 10 对照同一笔来源。只有 01、02 无任务阻塞。
* 日常使用：06 与 08 → 09，再接 11。04、12 可在 01 后独立做。P0 是第一轮全范围，不承诺数日内全部交付。首轮走完 PRODUCT 中的午餐演示再决定是否扩展。
* P1 按个人使用频率挑选。21 是真实数据启用的必要但不充分条件；在此之前只用合成数据。P2 逐项另行选择，尤其 27 只限隔离副本，切勿对生产库操作。
* 回顾主线（用户 2026-12-27 决定）：29 → 30 / 31。经用户授权读取相册自动推荐每日代表照片，可替换或隐藏，拒绝授权降级为文字卡；照片只在本机处理不上传；开发测试只用合成照片。真机相册推荐质量需用户真机验证。
* 建议写集边界：01 及多数票在新 iPhone 工程；02、27 独立 Mac 桥；03、24 横跨二者，先约定传输样本；23 隔离扩展；25 配对手表。下表的领域是写集提示，不是现有源代码路径。交集须串行。
* 评审重点：每票能否在一个新上下文内完成一次真实演示，是否有虚假依赖，是否要拆分或合并。首选测试面为用户入口到重开后的可观察结果，只有外部效果需补充独立观测。

## 工单索引

| 编号与标题 | 优先级 | 前置 | 领域 | 交付行为 |
|---|---|---|---|---|
| [01: 在 iPhone 断网记一句话，强退后找回来](.scratch/personal-agent/issues/01-offline.md) | P0 | 无 | iPhone原文 | 时光页写下第一条原文，立即看到持久化回执，重启仍可打开。 |
| [02: 在 Mac 只读预览一个 Persona 分类](.scratch/personal-agent/issues/02-reader.md) | P0 | 无 | Mac读桥 | 在 Mac 选择一个合成分类，翻页并查看原条目出处。 |
| [03: 在 iPhone 打开 Mac 选出的只读空间](.scratch/personal-agent/issues/03-package.md) | P0 | 01, 02 | 手机导入 | 从文件选择器导入受限预览，展开条目并撤掉来源。 |
| [04: 从日历找到补记，纠正时间并撤回](.scratch/personal-agent/issues/04-timeline.md) | P0 | 01 | 日历 | 按发生日浏览、筛选和修正历史，看到单行或展开的同一条记录。 |
| [05: 把一条午餐拆成可修正的本地结果](.scratch/personal-agent/issues/05-facets.md) | P0 | 01 | 本地结果 | 手动给同一条原文加一笔支出候选、一杯咖啡和一项承诺，单独纠正或撤销。 |
| [06: 一点记咖啡，误触立即撤销](.scratch/personal-agent/issues/06-quick.md) | P0 | 05 | 快记 | 从时光页单击记录一杯，展开当天计数并撤回一次。 |
| [07: 让一句话生成待确认的本地卡片](.scratch/personal-agent/issues/07-parse.md) | P0 | 05 | 模型建议 | 从原文请求一次分析，审阅或拒绝多项建议，失败仍能手动记录。 |
| [08: 把发照片的承诺跟到完成](.scratch/personal-agent/issues/08-matter.md) | P0 | 05 | 事项 | 在承诺详情设置等待条件、稍后处理或完成，查看完整过程。 |
| [09: 打开今日，只看有用的三件事](.scratch/personal-agent/issues/09-today.md) | P0 | 06, 08 | 今日 | 查看可解释的到期事项、快速打卡和可固定卡片，自己决定排序。 |
| [10: 把消费候选与咔皮口径对齐](.scratch/personal-agent/issues/10-spend.md) | P0 | 03, 05 | 支付 | 手动关联来源支出后查看可核对的预算明细，不重复加总。 |
| [11: 把订阅与酒店取消期限放到今日](.scratch/personal-agent/issues/11-deadlines.md) | P0 | 03, 09 | 期限 | 只在有依据时展示续费和取消窗口，点进去看到原因和来源。 |
| [12: 分享链接到可搜索的收藏](.scratch/personal-agent/issues/12-share.md) | P0 | 01 | 分享 | 从 iOS 分享菜单存链接和摘录，离线查到并打开原始出处。 |
| [13: 从一张截图提取待核对的金额](.scratch/personal-agent/issues/13-screenshot.md) | P1 | 05 | 图片 | 选图识别、查看证据并纠正一次，重复选图不重复计入。 |
| [14: 把地点收藏变成想去清单](.scratch/personal-agent/issues/14-places.md) | P1 | 12 | 地点 | 为链接补地点并标记想去或确实去过。 |
| [15: 问本周花多少并展开凭证](.scratch/personal-agent/issues/15-ask.md) | P1 | 07, 10 | 问答 | 从输入栏提问，查看确定性金额和逐条来源。 |
| [16: 一句话创建通勤跟踪器](.scratch/personal-agent/issues/16-tracker.md) | P1 | 07, 09 | 自建视图 | 预览和确认自定义表单并固定在今日。 |
| [17: 比较晚咖啡与次日睡眠](.scratch/personal-agent/issues/17-experiment.md) | P1 | 03, 06 | 健康实验 | 查看两组天数、均值和被排除日期。 |
| [18: 为一台设备跟进维修](.scratch/personal-agent/issues/18-assets.md) | P1 | 03, 08 | 设备 | 在数码空间选择设备，跟到取回并保留历史。 |
| [19: 在今日继续上次观看](.scratch/personal-agent/issues/19-leisure.md) | P1 | 03, 09 | 娱乐 | 固定一部在看作品，恢复进度并在已看完时移除。 |
| [20: 检查、纠正和忘记个人偏好](.scratch/personal-agent/issues/20-memory.md) | P1 | 07 | 偏好 | 让一条明确偏好仅在指定范围内改变下次建议。 |
| [21: 导出个人档案并清除本机来源](.scratch/personal-agent/issues/21-privacy.md) | P1 | 03, 05 | 数据控制 | 查看数据归属、导出自有原文与结果，按范围删除并验证。 |
| [22: 把收藏整理成有引用的专题](.scratch/personal-agent/issues/22-briefs.md) | P1 | 07, 12 | 专题 | 选择两条摘录生成可刷新的研究简报。 |
| [23: 在 Persona 里看到一张 Personal 摘要卡](.scratch/personal-agent/issues/23-host.md) | P2 | 02 | 宿主 | 在隔离宿主打开一张只含授权分类数量的卡片。 |
| [24: 在已配对的 Mac 和 iPhone 间刷新一类数据](.scratch/personal-agent/issues/24-exchange.md) | P2 | 21 | 传递 | 用用户显式发起的安全传输替代手搬一个只读包。 |
| [25: 用 Apple Watch 离线记一杯](.scratch/personal-agent/issues/25-watch.md) | P2 | 06 | Watch | 在手表点一次，恢复连接后手机仅见一次。 |
| [26: 让主动建议有上限且可一键停用](.scratch/personal-agent/issues/26-quiet.md) | P2 | 09 | 通知 | 在选择开启后收到有限本地建议，关闭后不再提醒。 |
| [27: 在隔离空间预览并核验一次受控修改](.scratch/personal-agent/issues/27-writeback.md) | P2 | 02 | 隔离修改 | 在 Mac 为一个合成条目预览单字段差异，确认后回读。 |
| [28: 把做不到的需求变成可拒绝的提案](.scratch/personal-agent/issues/28-suggest.md) | P2 | 16 | 能力提案 | 识别现有组件无法表达的需求，展示缺口和验收草案。 |
| [29: 读相册与每日代表照片](.scratch/personal-agent/issues/29-album.md) | P1 | 01 | 相册推荐 | 经授权自动推荐每日代表照片，可替换或隐藏，拒绝授权降级为文字卡。 |
| [30: 照片日历](.scratch/personal-agent/issues/30-photo-calendar.md) | P1 | 04, 29 | 照片日历 | 月历按日看照片与当日记录，撤权后不展示照片计数。 |
| [31: 周/月/自定义阶段回顾](.scratch/personal-agent/issues/31-review.md) | P1 | 04, 05, 29 | 阶段回顾 | 确定性统计可回查来源，无 AI 可用，AI 只挑选与叙述。 |

## 暂不建单项的回顾想法

见 [.scratch/personal-agent/ideas.md](.scratch/personal-agent/ideas.md)。先等 29-31 实际使用；部分依赖 Persona 空间缺失的数据（如机场坐标、看完日期），Personal 不修改 Persona。

## 本地复验

```sh
cd ~/dev/Personal
python3 -B tools/check_plan.py
python3 -B tools/check_plan.py --ticket 01
python3 -B tools/check_plan.py --done 01,02 --ticket 03
python3 -B tools/probe_spaces.py
```

第三条是模拟已集成 01 和 02，不记录进度，实际派工必须检查回执。最后一条仅适用于同版本 Mac 安装包，临时 HOME 和合成数据。校验器仅证明文档结构、依赖、链接，不验证 App 已通过。`tools/_render.py` 仅为制单留档，不参与执行；以每张 Markdown 为唯一工单正文。
