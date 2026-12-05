# 指标接口与 S4 迁移核对

2026-12-05 回读。主项目取证基线为 `14e52abe5820ea2de5ede04f552fc79a6d66df54`。指标库远端 main 为 `c1a0021f2a6db562f9e791e620c08352a743e6ca`。本轮重算清单所指文件的 SHA-256，共 163 次文件比对全部吻合，计数含同一路径在多个版本对照中的重复引用。下文的编译、交易及 Tester 事件均来自历史运行，本次没有启动 LEAN 或 MT5。

## 指标库

[指标文件清单](indicator_files.json) 记录 20 份规则、README、manifest、接口或验证说明，17 份历史结果文本，以及 13 对 MQ5/EX5 的路径、版本和哈希。实核了 26 个源码/成品文件的身份，并对照使用说明和各包原始结果；此范围不包括逐行审计全部指标源码或重新运行测试。接口固定于[指标库提交](https://github.com/chanteck123-ux/gsm-mt5-indicators/tree/c1a0021f2a6db562f9e791e620c08352a743e6ca)。

| 接口 | EA 读取时要区分 |
|---|---|
| EMA、SMA Ribbon | EMA 值 0–3，SMA 线值为偶数 0–18。隐藏线可能返回 EMPTY。 |
| GSM SNR、GSM SND、SMC Structure | 分别按各自规则解读位掩码、事件计数和结构/区域状态。确认时点、历史稳定性、区域无效优先级按随包说明。S7 手册单位另按主计划 §4.1 确认。 |
| CM MACD、ZeroLag MACD | CM 的 MACD/Signal/Hist 为 0/2/3，方向为 7。ZeroLag 对应 0/1/2、方向 4。两者默认算法不同。高周期须核实源柱闭合时点。 |
| Bollinger RSI、Stoch RSI、GSM ADX | BB/RSI 箭头 5/6，Stoch RSI 的 K/D 为 0/1。ADX 的三线 0–2、强度方向斜率 3–5、事件 6–14，3–14 的当前柱为空。 |
| Saty ATR、VFI、Volume Profile | ATR 默认取上一完整源周期。VFI 默认 Tick Volume，Real 模式无数据时不能静默回退。Volume Profile 的 0/1/2 是当前区间 POC/VAH/VAL 快照，不能回填历史决策。 |

建立指标句柄后逐次核对 BarsCalculated、CopyBuffer 实际数量、时间、有限值与 EMPTY_VALUE，保留有效零。历史 10 指标包报告 121 组，其中 20 组沿用未变的旧成品。ATR 原报告 26 组，VFI 原报告 18 组、72,927 项断言，ADX 的结果按算法和场景分别记录。以上结果没有给出七策略收益或集成后行为。

## I9 信号与 I18 保留版本

[逐文件比对](migration_files.json) 列出 C7Signals.Core.cs、SevenSignalsAlgorithm.cs、Strategy123.cs、Strategy456.cs、StrategyScalping.cs 在 I9 交付、本机 I9 研究目录和主库 B4B1 的源码快照。对应三份逐字节相同。七策略的通用 C# 信号基线仍是 I9。S4 另有 B4A 与 B4B1 执行研究，不能因归档目录名判断整套七策略都已迁移。

| 策略 | I9 → I18 核对与后续 |
|---|---|
| S1、S3、S4、S5、S6 | 各自对照的主 MQ5 逐字节一致。仍要核对 MQH、资源、有效参数、数据、成交和成本模型。 |
| S2 | I18 保留 I11 的 PROGRESS_RISK2_BE1；I9 两个对照版本与它哈希均不同。I18 的 S2 风险输入为 2.0、管理引擎 2、启用保本。迁移时需区分 I9 同柱触发与下一根 M5 推进候选，并落实 I18 的风险及退出。 |
| S7 | I18 保留 SPREAD20，点差输入从 I9 的 80 改为 20 MT5 Point，并含 I15 成本、保本/追踪输入。完整 Setup 日锁和执行路径需另外对照。 |

## S4 原生探针和矩阵结论

R3 的对象是 LEAN 的 `TB500_S4_BE125_LEAN_B4B1` 和 MT5 的 `TB500_S4_BE125`；矩阵结论为 **NOT_ACCEPTED**。2026-10-18 的 B5 四场均有原始回执，本轮重算每场 16 个成员哈希，共 64 个。场景编号 S1/S2 指 SL 修改／其他持仓 TP 探针。四场使用同一探针 EX5，GOLD M5，2026-08-03 已用开发数据，500 USD，分别设置 0 或 250 ms。窗口预先依据未来行情筛选，证据仅限执行机制。

| run_id | OrderSend 行 / 事务行 | 历史记录 |
|---|---:|---|
| S4B5_S1_D0_da8355507430 | 18 / 78 | SL 修改零延迟对照 |
| S4B5_S1_D250_7746a098aa89 | 8 / 37 | E05 旧 SL 于 T+101 ms 成交。修改请求返回 3 / Invalid parameters，按登记规则停止后续新增 |
| S4B5_S2_D0_687ce7e87cb6 | 31 / 151 | 其他持仓 TP 的零延迟对照 |
| S4B5_S2_D250_857bcc1cef2e | 31 / 151 | E01、E03、E09、E04、E10 中，另一持仓 TP 在载体请求发出后 100–102 ms 成交，逐事件与零延迟组的时间、价格、原因相符 |

原生证据说明，在这五个窗口同步请求期间，服务器仍执行了另一持仓的 TP。E05 同时保留了旧 SL 的成交和随后异常返回。新 SL 成功修改的精确生效时刻、其他持仓的 SL，以及这些事件在 LEAN 的对等重放仍未验证。R3 的 B1a 成交价格在已测范围通过，B1b 成交时间失败。部分成交、未知终态、事务乱序/去重、重启、swap、强平亦有缺口。继续迁移应固定 I18 保留版及有效配置，从指标与闭柱时间到意图、执行及保护逐层比较；S4 通过后再扩展。同一账户的七策略成绩、本轮新测试和综合分均无新增证据。

机器清单的 `local_root`、`matrix` 与 `b5_runs[].receipt` 定位 R3 和四个原始运行。原生事件解释在同一 B5 交付的 `research/CODEX_S4_B5_FINAL_REVIEW_CN_20261018.md`；原始 orders、transactions、events、报告与 INI 位于各回执所在目录。当前评分 N/A / SCORE_TARGETS_UNSET。
