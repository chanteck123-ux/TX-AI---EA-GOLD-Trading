# R24　S4 成交时钟和 MT5 恢复因子核对

2026-12-13，Codex 复核。范围为既有的 S4 开发月原件。未重跑第三方代码、未读冻结样本。Claude 尚未独立复核本记录。

## 一、八月第 19 笔的有效报价和记账时间

更正此前「采用 15.923 的报价」的表述。2026-08-13 11:06:15.923 是到期前最后一行的时间。该行没更新 Bid 或 Ask。B4B1 卖出用的 Bid 为 4369.24，源自 11:06:15.722 同毫秒的第二条记录。三个时间必须分开。

| 服务器时间 | 观测 |
|---|---|
| 11:06:15.722 | 预留。原始 CSV 第 407004、407005 行的 flags 分别为 280 和 1030，后者含 2 与 4 两个位，更新 Bid 4369.24 和 Ask 4369.39。 |
| 11:06:15.821、15.923 | 第 407006、407007 行 flags 均为 280，沿用有效状态。 |
| 11:06:15.972 | 预留加 250 ms 的模型到期时刻。这一毫秒没有输入行。 |
| 11:06:16.024 | 第 407008 行 flags 为 280。C# 按已存的到期快照取价，提交并记账。距预留 302 ms，距到期 52 ms。 |

原始 ticks_20260813.csv 的 SHA-256 为 `0ae633349ab2e53824c480ae1312b7455503e872afc07c32dff9a17fbd73751f`，与历史 RESULT.json 第 128–130 行一致。对应 B4B1 的 f3df8aa4 归档中，QuoteFieldAdapter.cs 第 104、113–125 行按标志更新字段，DeadlineQuoteTracker.cs 第 34–76 行在跨过截止时间前取快照。S4CoreB4B.cs 第 351–379 行按方向取价，S4B4B1Algorithm.cs 第 159–165、330–336 行使用指定价和提交时钟。b4b1_entries.jsonl 第 19 行对上 52 ms，56 次入场均未出现行时间恰等于截止时间的案例，不能证明包含边界的规则已验证。

MT5 v1.45 的成交号 37 在 HTML 和完整交易表中精确到秒。旧审计的通用 time_msc 记录行情时钟。52 ms 只描述 C# 内部的时间差。新候选需用 [MQL5 成交属性](https://www.mql5.com/en/docs/constants/tradingconstants/dealproperties) 中 DEAL_TIME_MSC 与 DEAL_TIME、持仓号、订单号和成交号交叉核对，并且只适用于新跑次。

## 二、两份报告中恢复因子的实际值

FxPro MT5 Tester build 6380、GOLD M5、500 USD、1:1000、配置延迟 250 ms，每月独立起算。CoreParity v1.45 第 3189 行直接读取 TesterStatistics(STAT_RECOVERY_FACTOR)。核验原生回执与 HTML、tester_statistics、complete_trades、deals 的哈希并按持仓核算。金额单位为 USD。

| 月份与运行编号 | 净利 | 最大余额回撤 | 最大净值回撤 | MT5 原值 | 净利÷余额回撤 | 净利÷净值回撤 |
|---|---:|---:|---:|---:|---:|---:|
| 六月 6D1049C7 | 66.14 | 33.75 | 41.47 | 1.594888 | 1.959704 | 1.594888 |
| 八月 EE15EE43 | 102.03 | 28.59 | 33.22 | 3.071343 | 3.568730 | 3.071343 |

[MQL5 测试统计定义](https://www.mql5.com/en/docs/constants/environment_state/statistics) 将 STAT_RECOVERY_FACTOR 定义为 STAT_PROFIT 除以 STAT_BALANCE_DD。这两场的 API 读数、HTML 的 1.59 和 3.07 却与净值回撤的重算值吻合。尚未在同一审计行直接采集 STAT_BALANCE_DD，分母取自 HTML 最大结余亏损。暂保留原值和两种重算值，单列差异，不外推至其他版本，也不改变评分权重或项目门槛。

两个月分别核对 50 和 56 组完整开平。按每组开平净额计算的 PF 为 1.325556 和 1.464343，平台原值为 1.323930 和 1.461612。成本仅统计已入账佣金、手续费和隔夜费，净利已含这些费用。未验证额外成本压力。总分 N/A，SCORE_TARGETS_UNSET。

本地复算脚本 Measure-S4.cjs 的 SHA-256 为 `a82fdbc8fd9d393d2d4c91a4425cf30f2e5e3da9bc8730cb243151d83cdb6fa2`。baseline-stats.json 的 SHA-256 为 `e2573af8bf317435e62c9d46cda4851464dd774748aa9296f38e12c371d74114`。两份旧报告只用于开发回归。
