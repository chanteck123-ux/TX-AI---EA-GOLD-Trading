# 八策略执行接口候选与黄金 HSS 回测

**当前进度**　[成交超预算与止损时序](knowledge/R40_CN.md)及[5% 预留](knowledge/R43_CN.md)已做六场原生对照，保留 R4。[S7 独立 EA](knowledge/R41_CN.md)已用真实历史成交核对 76 个完整交易，另已验证[历史不一致时阻断新增风险](knowledge/R44_CN.md)。原八路引擎仍只允许 S4、S8 的信号，S7 尚未接入共享执行器。[跨路重叠及额度](knowledge/R42_CN.md)采用独立交易档案复算。正式接口为 main 的 v1.1。尚无八路同账户业绩或部署许可。

**最新进度**　[S4 两档入场预留回测](knowledge/R37_CN.md) 已完成四场。4 Tick 档六月多赚 26.37 USD，但超预算从 5 次增至 6 次，八月少赚 0.21 USD。保留 R4。另见 [Claude Code 复核](knowledge/CLAUDE_R37_CN.md)、[S7 原始日账](knowledge/R38_CN.md) 与 [96 项合成准入检查](knowledge/R39_CN.md)。S7 没有接通真实账本。各版本分开验证，本轮没有发布合并版。

[S4 滑点分布和 S8 实际盈亏比](knowledge/R35_CN.md) · [S7 账本与原七路移植复核](knowledge/R36_CN.md)

[八路接口候选与缺口](INTERFACE_CN.md) · [R4 修复和逐笔回归](knowledge/R33_CN.md) · [原七策略历史核对](knowledge/I18_COMPAT_CN.md) · [S4 配对归因](knowledge/R32_CN.md) · [自动研究清单](../factors/research-queue.json)

**[R5 组合风险上限测试](knowledge/R34_CN.md)** 使用独立入口模拟 2% 的风险额度已用满。对照中可预留的两个机会均被拒绝，预留、发单和成交均为零。R5 仅作诊断，未建立第二路持仓。另见 [Claude Code 静态复核范围](knowledge/CLAUDE_R4_CN.md)。

最新恢复点为 R4，编译 0 错误 0 警告。S8 只对事前登记的五场做了修复回归，S4 回归两个月。以下十二场仍按 R1 报告。R4 的 [组装脚本](native/Assemble-R4.ps1) 依赖授权的本地冻结源。在单独目录准备 native 文件夹及 sources/b77686214b2c7f286e9560f65134001710d0474e 后运行。原样恢复 R1、R3、R4 共 21 个源文件，逐文件哈希已对上。

## S8 的 12 场结果

[事前方案](study.json) 固定 GOLD、500 USD、1:1000、单笔风险上限 1%、组合上限 2%、Model 4、延迟 250 ms。测试器图表为 M5，M15 组按 M15 数据独立算信号。每个月和每个变体重新起算。N 表示十字星的 Tick 量大于或等于前 N 根最高量。列中三项依次为 N=1、2、3。金额是 USD。

| 周期和已用开发月 | 触发次数 | 完整交易 | 净利 | 最大净值回撤 | 最大相对回撤 |
|---|---|---|---|---|---|
| M5 六月 | 2 / 1 / 1 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| M5 八月 | 4 / 3 / 2 | 1 / 1 / 0 | −2.48 / −2.48 / 0 | 2.48 / 2.48 / 0 | 0.496% / 0.496% / 0 |
| M15 六月 | 1 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| M15 八月 | 4 / 3 / 3 | 1 / 0 / 0 | −3.37 / 0 / 0 | 5.71 / 0 / 0 | 1.137% / 0 / 0 |

三次成交回放各一笔亏损，原生 PF 均为 0，每笔 0.01 手、显式费用 0.08 USD，折合每往返标准手 8 USD。零成交的 PF 和每手费用均未定义。没有重复扣点差。M5 八月的两笔是同一个机会。八组 N=2/3 对 N=1 的同条件比较中，七组至少一侧没有交易，余下一组结果相同。综合分 N/A，SCORE_TARGETS_UNSET。V1.2 采用 PF 35%、净利 USD 25%、净值回撤 20%、完整交易数 10%、每往返手成本 10%。未设正式锚点，不排名。

[逐笔复核](knowledge/R31_CN.md) 对应 [成交汇总](evidence/execution-review.json)。跨 N 去重有 11 次触发。最小手数超预算挡下 7 次，点差挡下 2 次，成交 2 次。最小手的预计风险从 5.66 到 14.47 USD，超过各自 4.9663 至 5 USD 的预算。保留最小手风险和点差上限，先收集新开发数据。不把零交易、放宽风险或一段数据的改善当成策略优势。

[离线 C# 对照](../S8_HSS/CROSSCHECK_CN.md) 和 MQL5 的闭柱覆盖、方向、参考价、止损和触发时间已核对。6 月每次回放 23,679,824 Tick，8 月 20,513,403 Tick。同一行情多次回放不增加独立样本。原生日志和报告一致，未独立查完每一笔 Tick 的来源。参见 [MT5 关于真实 Tick 与生成 Tick 的说明](https://www.metatrader5.com/en/terminal/help/algotrading/tick_generation)。

## 代码、来源和复算

- R1 使用 [Claude 编写的信号](native/handoff/HSS8.mqh)、[接口补丁](native/handoff/Bridge_FINAL.mqh)、[映射测试](native/handoff/MapFixtures.mqh) 和 [Codex 集成脚本](native/Assemble-Sources.ps1)。脚本只组装新目录，依赖本地冻结的 b7768621 源码，逐文件核对 [基线](native/policy.json)。研究分支不含原有私有执行源码、原始行情、终端目录或账户明文。初始化里的 TESTER ONLY 准入仅供研究，不能迁移生产状态。
- MetaEditor 6410 编译 R1 零错误、零警告。原生映射 50 项通过。[离线映射](identity/map-vectors.json) 另有 60 项，存在重叠。状态身份按 project、server、login、symbol 的 UTF-8 字节长度编码；配置另算。S7 在独立 EA 中按服务器日计算 6 盈或 6 亏，不允许用其它策略的计数代替。
- [自动因子快照](evidence/hss.json) 的 SHA-256 为 `f15945aa44c953d7ee9cec66cfc0d6c13290abbd8d1f703c12d4a00db9f32c1c`。研究包内使用 PowerShell 7.5+ 及 .NET 10，在分析目录运行下列命令。$runs 指向 R1 的 runs 目录，$archive 指向私有 S8-verified，$out 为独立新目录。保留原始凭证及工具字节。默认执行一轮，指定次数后可轮询，完整或异常时退出。

```powershell
./Watch-Hss.ps1 -RunsRoot $runs -ArchiveRoot $archive -OutDir $out -Workers 4 -Passes 10 -PollSeconds 30
./Test-HssWatch.ps1 -RunsRoot $runs -ArchiveRoot $archive -OutDir $out -Workers 4
./Audit-Executions.ps1 -RunsRoot $runs
```

[快照归属](knowledge/R29_CN.md) 与 [VFI 风控](knowledge/R30_CN.md) 是 Codex 的原始记录复核。Claude 依据转述复核方法，未独立读取这些原始记录。R29 中 25 个暂时错位的策略分量暂不用于训练，价格、账户净值与回撤仍保留，最终已实现盈亏按匹配成交净额计算。多个同毫秒成交、部分平仓或持续不一致须另查。R30 保留开启 VFI 的原对照；八月关闭时紧急锁到期末仍未恢复。研究记录不自动生成已批准评审。

R1 的月首无可用闭柱触发重复读取，持仓和在途的分开统计也存在重复计入的风险。[修订计划](repair.json) 单独登记验证，不用重跑结果覆盖首次数据。
