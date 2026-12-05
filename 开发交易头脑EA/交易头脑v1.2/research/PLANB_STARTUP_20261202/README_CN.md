# 方案 B 第一次取证交接

本次工作于 2026-12-02 建立独立工作区，12-03 复核历史原件，12-05 恢复后再次 fetch 并核对 PR。基线是 `origin/main@14e52abe5820ea2de5ede04f552fc79a6d66df54`。复核涉及本机历史文件，GitHub 保存来源、可复算哈希、观察结果及未决项。完整 EA、EX5、参数和成交原件按项目约定保留在本机交付包。

| 内容 | 本轮依据 | 结论 |
| --- | --- | --- |
| 指定提交与远端 | [五项复核](AF55185_REVIEW_CN.md)、[基线与 Git 文件身份](baseline.json) | af55185 的父提交差异为一个文件 +15/−5；正式路径已载入 P1，最近冻结版 v1.0 可从 557d952 恢复 |
| G1/G3/G5 | [源码逐项审查](source/SOURCE_CN.md)、[保留源码与恢复版本](source/selected_sources.json)、[Magic 草案](source/magic_map_draft.json)、[本机声明冲突](source/installed_declaration_scan.json)、[历史日锁事件](source/native_daily_recheck.json) | 七个保留身份各异。S7 一仓另有挂单与在途检查。跨终端冲突和日锁阈值事件仍未验证 |
| G4 | [Demo/Tester 原始证据复核](platform/G4_CN.md) | Demo 两次失败、一次成功；Tester A/B 分目录和回读成功。租约、崩溃接管留给 RE-30 |
| 指标与 LEAN | [阅读与迁移结论](interfaces/SUMMARY_CN.md)、[指标文件清单](interfaces/indicator_files.json)、[I9/I18、S4 与 B5 原件](interfaces/migration_files.json) | S2/S7 的 I9 与 I18 源码不同；S4 部分层级有实测，仍须完成跨引擎验收 |
| 同条件 S4 对照 | [开发区间历史合约与测试输入](S4_TESTER_INPUTS.json) | 保留 S4 的六月、八月均为 GOLD/M5、500 USD、250 ms、1:1000；合约和成本的适用范围见下文 |

第 18 轮保留文件位于 `C:\Users\A\Documents\Codex\2026-09-10\v1-2-ea-mt5\outputs\TradingBrain_I18_Seven_Strategies_20261011\MT5_Current_Research`。六套策略沿用基线，S7 保留 SPREAD20_I18，I15 C1 为恢复点。各策略历史独立回测保持原有身份。本轮没有新策略成绩，综合评分为 N/A / SCORE_TARGETS_UNSET。

S4 的两份 Tester 合约快照均记录 point 和 tick size 为 0.01，合约大小 100，最小量和步长 0.01。原件标记 `cost_model=UNCALIBRATED`。Digits、当前账户模式与杠杆、GOLD 实际保证金和 Stop Out、佣金、swap、点差分布及滑点仍须在相应环境核实。研究延迟 0–250 ms；表内两份运行只覆盖 250 ms。

本批交 Claude Code 按核对文件第三节检视证据与缺口。已存在的 [PR #24](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/24) 承接 v1.1 P2；具体 PR 的用户批准及冻结发布尚待完成。达到规格门禁后，由 Claude 按当次授权先做 S4，Codex 执行固定终端原生验证。

12 月 5 日 Claude Code 完成对补证提交的独立复核。[Claude 原文](review/CLAUDE_REVIEW_CN.md) · [Codex 对六项意见的核对与处置](review/CODEX_DISPOSITION_CN.md)
