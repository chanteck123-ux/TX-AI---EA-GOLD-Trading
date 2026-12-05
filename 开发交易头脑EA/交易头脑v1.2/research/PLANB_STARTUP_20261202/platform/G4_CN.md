# G4 固定终端 FILE_COMMON 能力复核

2026-12-03，Codex。基线 `14e52abe5820ea2de5ede04f552fc79a6d66df54`。重新读取本机真实公共目录、固定终端原始 Demo 日志、历史 Tester 字节切片、启动命令和运行输入。现有原始记录已覆盖两项能力，未占用终端重跑。

| 检查 | 历史运行结果 | 本次核验结果 |
| --- | --- | --- |
| Demo 双图表读写 | 2026-10-19 PASS，10月18日两次 FAIL 仍保留 | PASS。固定终端原始日志 7 行、2 行、2 行逐行匹配仓库摘录，实际公共目录内 6 份交换文件与各自留档一致 |
| Tester 按 run_id 分目录 | 2026-10-18 A、B 两次 PASS | PASS。4 份原始切片与本地归档、仓库字节和当时 SHA256 一致。还原 A 34 行、B 38 行。两份公共状态文件今天仍各自保留原 run_id |
| 平台权限的已观测范围 | 文件打开、读写、关闭后的回读及故意打开缺失文件 | PASS。两次缺失文件均返回 INVALID_HANDLE (-1)，错误 5004。没有拒绝访问 ACL 的专门故障试验 |
| 本次 MT5 编译、Demo、Tester | NOT RUN | 本次只有读取。租约、竞争、崩溃接管、重启恢复、RE-30 运行验收仍由实现后另测 |

## 路径和环境

固定程序目录为 `C:\Users\A\AppData\Roaming\MetaQuotes\Terminal\523FF71FCA93BC15AC28868379E0D478`，两类历史启动回执均明确包含 `/portable` 和这个程序路径。Tester 自报的 `TERMINAL_DATA_PATH` 指向该目录下的 `Tester\Agent-127.0.0.1-3000`，`TERMINAL_COMMONDATA_PATH` 指向 `C:\Users\A\AppData\Roaming\MetaQuotes\Terminal\Common`。本次直接读取 `Common\Files\TB_PLANB_G4` 中对应文件。当前程序文件版本为 5.0.0.6230，现场可见 portable.txt、0 个 terminal64、0 个 MetaEditor64、8 个与已启动 MetaTester 服务 PID 相符的进程。历史启动命令提供了当时的模式证据，本次没有启动新终端。

## 双图表与失败记录

1. 最后成功运行 `G4D_3abe0765c0ac401a8007c34a0662a9d2`。控制器在 GOLD M5、Demo（mode=0，tester=0）与已连接前提下开两张图表。启动 INI 为 AllowLiveTrading=0、AllowDllImport=0。A 图表 132772944655437239 写 PING；B 图表 132772944655437240 读 PING、写 ACK；A 回读 ACK 写 DONE；控制器读 DONE，核对两张图表身份、顺序与前后持仓/挂单快照均为 0。工作代码用 FILE_COMMON 打开，写完 flush/close 再由另一侧读回。原生日志在固定终端 `MQL5\Logs\20261019.log` 第 1–7 行。[原生日志摘录](../../PLAN_B_20261018/G4/G4D_3abe0765c0ac401a8007c34a0662a9d2/native_demo_log.txt) · [四份交换文件](../../PLAN_B_20261018/G4/G4D_3abe0765c0ac401a8007c34a0662a9d2/common_exchange)
2. 前两次真实运行分别为 `G4D_2ec93af69f1640aab780be4418bab806`、`G4D_0420a5ff88e34c2e81c114d131777a6f`。同一固定终端 `20261018.log` 第 1–2、3–4 行均记录 FAIL，exchange 为空。模板调用标志 1 本身不足以证实工作 EA 已互读；本次仅凭这些日志无法确定更深的失败原因。[首次失败](../../PLAN_B_20261018/G4/G4D_2ec93af69f1640aab780be4418bab806/native_demo_log.txt) · [第二次失败](../../PLAN_B_20261018/G4/G4D_0420a5ff88e34c2e81c114d131777a6f/native_demo_log.txt)

## Tester 分目录与返回值

历史输入为 GOLD/M5、Model=4、ExecutionMode=0、500 USD、1:1000、2026-08-03 至 2026-08-04。探针无交易调用。原始字节为 agent 和 Tester 各自的日志切片，UTF-16LE 解码后按本次运行的完整 `G4|run=…|` 筛选，并依照来源序拼回留档文本。两路日志包含相同探针事件的转发，行数不能当作独立试验次数。固定原路径上两份历史 Tester 整日日志现已不在；本机恢复目录的 4 个切片仍在，复核了当时的偏移记录、字节数、哈希及归档全文。[A 原始切片、来源偏移及参数](../../PLAN_B_20261018/G4/G4_60513548b83f49f59dbd21e3405f5e10/G4_60513548b83f49f59dbd21e3405f5e10_A) · [B 原始切片、来源偏移及参数](../../PLAN_B_20261018/G4/G4_60513548b83f49f59dbd21e3405f5e10/G4_60513548b83f49f59dbd21e3405f5e10_B)

探针顺序为 FILE_COMMON 后 agent 本地目录，两次均实际写入并读回 37 字节的本次 run_id。B 另行显式打开 A 的公共文件，日志记录 PREVIOUS_UNCHANGED=A。公共文件实际仍分别位于 `TB_PLANB_G4/<run_id>/state.txt`。因此隔离来自每轮选择独立路径，其他运行如主动指定该路径仍可访问。缺文件时实际错误返回见原始日志。源码中的 WRITE_CLOSE 记录保存的是 FileWriteString 后的错误值，READ_CLOSE 记录读回的内容；实际读回可验证可见性，日志没有单独测量 FileClose 的错误。[探针源码](../../PLAN_B_20261018/G4/G4_60513548b83f49f59dbd21e3405f5e10/build/G4FileProbe.mq5)

## 可复核证据

机器可读回执列出本机路径、固定终端版本与哈希、失败和成功的原始日志行、公共交换文件哈希、Tester 字节切片来源和 A/B 状态文件的 SHA256。另从本机恢复目录核对 3 份探针源码、EX5 及实际编译日志的哈希，均与对应历史身份记录匹配。三份历史日志均记载 0 errors, 0 warnings，适用对象为上述文件探针。RE-30 由 Claude 实现及提交测试请求后，Codex 按串行终端队列另行取证。[本次原件回读](G4_READBACK.json) · [历史探针构建身份](G4_HISTORICAL_BUILD_READBACK.json)
