# R44　S7 账本不一致后的新增风险阻断

**隔离测试通过。** 测试器首笔交易完成后故意修改内存中的一项历史核对记录。首次检查和恢复原值后的第二次检查均拒绝新增 S7 风险。直至本月最后一个 Tick，后续 44 次自然准入也全部被拒绝。这 44 次是准入调用，不能当成 44 笔本来一定会成交的交易。

本轮使用 Claude Code 提供的[独立故障片段](../native/R44-injection.json)。Codex 按[登记](../S7-injection-policy.json)从 R43 单独组装编译，0 错误、0 警告。原生测试为 GOLD M5、2026 年六月、500 USD、1:1000、Model 4、250 ms、Build 6410。没有修改券商历史、正常版 EA 或实盘配置。

| 事件 | 核对所得 |
|---|---|
| 6 月 1 日 11:21:26 | 首笔入场、平仓与正常版相同，净 +0.02 USD |
| 结清后 | 故意改坏内存核对记录，发现 1 次差异并标记 DONE_CHANGED |
| 恢复后 | 再扫描并检查准入，仍然返回 DAILY_LEDGER_UNRESOLVED。完成数仍为 1，净额仍为 2 美分 |
| 月底 23:59:35 | 未解析拒绝 46 次，其中自测 2 次、自然 44 次。共 20 个记录日，没有后续订单、成交、绑定或结算 |

[核验结果](../evidence/S7-injection.json)由[脚本](../analysis/Test-S7Injection.ps1)结合两份日志、信号 CSV、报表及原版首笔核对。14 项内存损坏测试均拒绝。真实平台并未补收费用，也没有删单。此次只验证签名不一致时的行为，未验证自动解锁、进程重启、挂单撤销或多个执行实例并行。持续阻断会导致后续机会全部跳过，需有可审计的恢复流程。

## 接口知识复核

[HistorySelect](https://www.mql5.com/en/docs/trading/historyselect) 会生成订单和成交列表，按单票重新选择可能改变当前列表，其他模块不能假定仍保留原来的遍历状态。[DEAL_POSITION_ID](https://www.mql5.com/en/docs/constants/tradingconstants/dealproperties) 用于关联同一仓位的成交，无法独自标识跨仓的完整策略机会。[HistoryDealGetDouble](https://www.mql5.com/en/docs/trading/historydealgetdouble) 提供可检测成功与否的重载。当前候选有部分直接读取数值的路径，后续应补充字段读取失败与真实零值的区分。

达到 6 盈或 6 亏后的当日暂停属于另一条规则。历史不一致时的阻断优先级更高，不因换日自行解除。
