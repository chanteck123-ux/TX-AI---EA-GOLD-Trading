# 当前研究状态与历史身份

## 2026-12-13 RiskExecution v1.1 接口规格生效

马来西亚时间 14:06:35，Codex 经连接账号 `chanteck123-ux` 以 merge commit 合并 [PR #27](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/27)。[合并提交](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/commit/df21032f8cc8fee1d64e3873879b2557d8c5594f) 为 `df21032f8cc8fee1d64e3873879b2557d8c5594f`，第一父提交为 `708c6305b5a8bc217fddb3c7bed45d879446e34f`，第二父提交为 [发布提交](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/commit/edfdc1bb9a749740530a78de4610ad435e4d89e7) `edfdc1bb9a749740530a78de4610ad435e4d89e7`。

用户授权 Codex 在 `f61f99fa26935db03dbda9ba4757fcbd2c61e60d` 上仅替换第 7 项登记的两行。双方核对发布提交的第 1、3 行及最终哈希后，由 Codex 执行合并。[用户批准记录](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/27#issuecomment-7645291377) · [Codex 核验](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/27#issuecomment-7667172555) · [Claude Code 核验摘录](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/27#issuecomment-7667172792)

合并后从 main 回读[正式接口](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/blob/df21032f8cc8fee1d64e3873879b2557d8c5594f/contracts/risk_execution_interface.md)，第 3 行标为 `FROZEN v1.1`。文件共 75,250 字节、561 行，Git blob 为 `630b5d999b14650fa0467f00c7b0a1ff9345aae9`，SHA-256 为 `e95c429d3006ed58b5f4a9c9025561956a342fa46513aa7aa3d03895bc7af09e`。v1.0 可从 [557d952](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/blob/557d952c434b986d8d74cb47417835fb039ce757/contracts/risk_execution_interface.md) 恢复。历史事件见[方案 B 核对文件 §六](../contracts/drafts/planB_v1.1_consistency_check_claude_20261018.md)。

此次发布范围为接口规格。发布时 §8 的 76 项用例均未执行，其中 75 项标为 NOT RUN，RE-18 为 DEFERRED。实现、编译、跨引擎验证、Demo 和实盘状态分别依各自证据判定。
## 2026-11-08 与 2026-12-05 接口草案合并记录

以下均为马来西亚时间。2026-11-08 15:55:19，[PR #21](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/21) 随合并提交 `62f1a7d84189db7c5d015c22440a6a12c299b919` 把 P1 提案带入 main 的正式文件路径。GitHub 在 15:55:20 将 [PR #20](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/20) 也列为已合并。文件当时的标签为 PROPOSED P1。

2026-12-05 15:02:51，[PR #24](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/24) 经 `ad17a113e162ee231d9dba71697b969a4c22443a` 合并。15:13:40，Codex 依用户指示补记了对该 PR head `1a827e8c2f44899010b3d105793aec1111c4fc2f` 的批准。记录所示次序为先合并、后补记。合并的实际操作者尚无独立身份记录。该提交保留 PROPOSED P2 标签。[批准补记](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/24#issuecomment-7433978185)

## 2026-10-18 方案 B 主分支合并事件（历史快照，非长期现状）

- **远端核对时点**：GitHub API 显示 `main` 位于 `6131b36bb540378527848a1ca324f6184b2a1f79`（PR #8、#9 已合并；时间 2026-10-18 18:01–18:02，马来西亚时间）。具体事件、提前合并与后续报告误写「main 保持不动」的复核记录见 [Claude 核对文件 §六](../contracts/drafts/planB_v1.1_consistency_check_claude_20261018.md)（追记提交 `e4d89db84bf83d2b194d84498c72185d264df86b`）。
- **版本界限（仅限上述时点）**：方案 B 文档和 `contracts/drafts/risk_execution_interface_v1.1_draft.md` 已进入 `main`，正式 `contracts/risk_execution_interface.md` 仍为冻结 v1.0；v1.1 草案未正式生效，代码、编译、MT5/LEAN 验证与部署未因本次合并而完成。
- **后续治理**：[AGENTS.md「main 合并门禁与状态报告」](../AGENTS.md#main-合并门禁与状态报告2026-10-18) 规定 PR 八项审查记录、独立复核、具体 PR 的用户合并批准，以及借用户账号执行合并时披露实际操作者。其文本通过 PR #10（当前为 Draft）提议，不能在合并前宣称已进入 `main`；Claude 在 [PR #10 评论](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/10#issuecomment-6248733075) 指出两个必改项。后续实际状态必须重新核对远端 `origin/main`，不能将本条快照用作实时状态；v1.1 正式接口升级需要另开 PR，先关闭 G1/G3/G4/G5 等阻断项。


交易头脑V1.2 I17实际研究（2026-10-10）：延后成本保本3.5/4.0，两份编译、四次真实Tick250ms回测及独立复算完成。T35六月/八月-47.37/+48.62、T40-59.00/+48.84；六月均比C1F更差，保留原版和研究恢复点。失败尝试账本及一次TP先平仓后的修改失败均记录。N/A，已用开发数据，非OOS/Champion/部署；S1–S6未重测。详见[当前成绩](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION17_SCALPING_20261010_CN.md)。

2026-10-10 最新执行 I16：Scalping同0.01手退出归因完成，2次编译、4次原生真实Tick250ms均通过，Claude独立复审。六月原退出-63.79／成本保本-28.57 USD；八月59.02／48.75 USD。六月仍亏，八月保本削减利润，不晋级、不部署；保留原版及I15 C1。S1–S6本轮未重测，评分N/A，已用开发数据。详见[本轮成绩](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION16_SCALPING_20261010_CN.md)与[当前状态](../开发交易头脑EA/交易头脑v1.2/research/CURRENT.json)。后续事前登记延后保本触发小批对照，冻结后再作独立验证。

2026-10-08 Claude Code核心知识交接完成：在本地会话“交易头脑EA知识同步”收到两批实际读取回执，覆盖共用规则、V1.2计划／状态／主要历史证据、指标接口和研究经验，并读取部分EA逻辑入口。读取提交为b4a9127／指标库c1a0021；完整范围、未读项及回执笔误校正见[协作文档](../开发交易头脑EA/交易头脑v1.2/docs/COLLABORATION_CN.md)。后续任务按共用文件增量同步；没有自动互通聊天或常驻服务。本项不代表全部源码独立复审或新EA测试，I11成绩、评分N/A及未晋级状态保持其原证据身份。

2026-10-07 Claude Code知识同步配置：用户明确使用Claude Code。已扩充V1.2[协作文档](../开发交易头脑EA/交易头脑v1.2/docs/COLLABORATION_CN.md)，列出当前计划、研究记录、历史失败、指标库、综合评估工具和本地源码证据入口，并加入任务开始核对提交／读取、结束回写／非强制同步流程；根CLAUDE.md仍导入共用AGENTS.md，本地EA工作区另有导航文件。核对主库基线2513c19、指标库c1a0021和I11交付ZIP哈希。配置保存与Claude Code实际读取分开；本项不改变下方I11研究身份、未补设评分锚点、没有新增研发／编译／回测／部署。

交易头脑V1.2第十一轮完成（2026-10-04，Codex-only）：9场新MT5原生回测和19条同版同条件复用证据，28行成绩，3个新候选编译干净。本轮有改善的是S2：推进确认2%加原有1R保本后，六月净利仍14.84美元；八月250ms从14.28升至19.40美元，最大净值回撤从17.17降至12.05美元，显式费用不变。列为后续研究主候选，但两个月只有1／2笔，不能认定稳定盈利。改成同收盘确认的2%候选未胜出。Scalping新增15%累计回撤管理已实际触发、平仓并保持锁定；六月净亏65.85美元，比原版多亏2.06，原生最大净值回撤减少5.88美元，八月不变。S1、S3、S4、S5、S6保留原研究版本，七套都没有晋级Champion或部署实盘。 六月和八月均为已用开发数据，每场独立500美元，不能合并称组合成绩；评分N/A、LEAN本轮没有新运行，无新OOS／提款／Demo／实盘验证。源码默认值和匹配EX5／配置／日志／报告已核哈希，失败及第十轮恢复ZIP保留。详见[第十一轮完整成绩](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION11_SEVEN_20261004_CN.md)与[当前状态](../开发交易头脑EA/交易头脑v1.2/research/CURRENT.json)。

交易头脑V1.2第十轮完成（2026-10-04，Codex-only）：17场新MT5原生回测和12条同版同条件复用证据，29行成绩，3个新候选编译干净。本轮有实际进展的是S2：只把推进版风险上限从1%调到2%，六月净利14.84美元、八月14.28美元（250ms），解除部分最小手数限制；列为下一轮研究主候选，原1%源码／EX5留作回退。两个月仅1／2笔交易，不能认定稳定盈利。S1恢复机制收益改善不一致，保留原1%版；S3、S4、S5、S6保留研究参考；Scalping六月亏63.79美元、最大相对净值回撤15.96%，保留失败对照，未通过跨期盈利检查。全组没有晋级Champion。 六月和八月均为已用开发数据，每场独立500美元，不能合并称组合成绩；评分N/A、LEAN仍受应用控制阻挡，无新OOS／提款／Demo／实盘验证。源码默认值和匹配EX5／配置／日志／报告已核哈希，失败及第九轮恢复ZIP保留。详见[第十轮完整成绩](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION10_SEVEN_20261004_CN.md)与[当前状态](../开发交易头脑EA/交易头脑v1.2/research/CURRENT.json)。

交易头脑V1.2第九轮完成（2026-10-04）：延续用户已选Codex-only及“风险档灵活处理”。18场新MT5原生测试核账通过，另复用S5完全同版同条件2场；七套C#信号层编译和67项断言通过，但LEAN运行被Windows应用控制0x800711C7阻止，不能称跨引擎验证完成。S1固定2%有持续紧急停机，动态候选独立留证；S2推进未改善，Scalping当前手册与日累计6盈OR6亏已实现并核对正常计数，但实际门槛日锁、重启等仍待注入验证。MQ5默认参数、EX5、SET/INI、日志和成绩均在本地匹配包，失败和旧恢复版保留；评分N/A、无OOS/组合/提款/Demo/实盘晋级。详见[第九轮完整成绩](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION9_SEVEN_20261004_CN.md)及[当前状态](../开发交易头脑EA/交易头脑v1.2/research/CURRENT.json)。

交易头脑V1.2第八轮完成（2026-10-04）：Codex独立写改、复审、编译和5场原生测试均完成。新S5请求终态修复保留原策略和1%风险，编译0错误/0警告；六月/八月0及250ms四场主测试，八月1000ms一场单列故障复现，均严格核账通过，共1条10036非成功终态获得真实闭仓证据。旧I7失败仍为AUDIT_INVALID。实测名义杠杆1:1000，但GOLD保证金率0.000001、Stop Out0%，尚未校准券商真实约束；不能据此证明500美元实盘生存。研究数据已使用，评分N/A；无重启故障注入、LEAN新迁移、OOS、提款、Demo或实盘晋级。源码、EX5及恢复点在本地已核验交付包，见[第八轮成绩](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION8_S5_RESULTS_20261004_CN.txt)。

交易头脑V1.2第八轮接续（2026-10-03启动，跨10月4日）：用户明确“现在我只要codex执行”“按照计划”，本轮采用Codex独立分析、写改、复审和验证；未向Claude发送新代码任务或上传文件。已读取main 06ee8c8373051a0c4101c81eaa84e1a4a59f31cc，先按主计划2.1允许的MT5执行故障回归修复S5请求终态，交易逻辑与1%风险不变。预登记新1:1000账户、六月／八月0和250ms四场主测试，以及八月1000ms一场专项故障复现、两场工程备用；尚无新编译／回测成绩。旧I7失败及1:100数据保持历史身份，旧条件不当作新杠杆的同条件盈利对照。LEAN后续研究架构、Scalping新核心及6盈／6亏边界遵照最新计划，本轮不批改其他策略。

交易头脑V1.2杠杆补充（2026-10-03）：用户指定新研究采用账户杠杆1:1000。已更新主计划及候选记录要求；LEAN模型、MT5实际账户杠杆与GOLD保证金属性仍须分别核验。旧1:100回测证据不改写，未调整券商账户、未生成新回测成绩，仓位及风险上限不自动扩大。

交易头脑V1.2最新计划更新（2026-10-03）：用户采用 **C# LEAN研究＋FxPro MT5／MQL5独立执行**，见[主计划第2.1节](../开发交易头脑EA/交易头脑v1.2/docs/PLAN_CN.md#21-lean研究与mt5执行的衔接)。LEAN研究筛选后交接版本化规范及配置，经MQL5实现、双端差异核对和MT5原生验证推进；原cTrader执行专项不恢复。0–250 ms、固定表与风险比例比较及既有评分规则继续适用。服务器日6盈／6亏只计用户Scalping、只暂停该策略新仓及取消该策略待入场挂单；不套用S1–S6或其他策略，组合运行也保持此作用域，账户级风控另行执行。每次研发先选使用Claude或只用Codex。本轮为ARCHITECTURE_ADOPTED／NOT_IMPLEMENTED／NOT_TESTED，没有新EA成绩；下方日期记录继续保留历史身份。

交易头脑V1.2第七轮（2026-10-03，最新实际研究）：[延迟验证报告](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION7_DELAY_20261003_CN.md)已完成10场新原生测试，9场严格核验通过，S5八月1场审计无效／N/A，原失败保留。EA源码、默认值及EX5未改，无新编译、部署或晋级。交付包1,124个成员哈希通过；S2只做诊断，Scalping复核既有证据。Claude只审阅设计及结果摘要，未读原始文件或交付代码。共用请求终态缺口及保证金／成本限制见[复审补充](../开发交易头脑EA/交易头脑v1.2/research/evidence/MT5_ITERATION7_REVIEW_ADDENDUM_20261003_CN.md)，下一轮先做新候选修复。六月／八月仍为已用开发数据，评分N/A，未证明OOS、提款、Demo或实盘可用。下方各项“没有新增测试”仍是对应历史任务范围。

工具表建议值补回（2026-10-03）：根据用户提醒，已在[工具表](../tools/ea-evaluation/README_CN.md)集中列出此前提供的PF、回撤、交易数、Recovery、成本缓冲建议与固定权重，并独立列出V1.2挑战目标。保留建议、项目验收、演算示例和本批正式评分锚点的不同身份；没有把“正式锚点未登记”解释成“用户未提供建议”。原输入及公式未改，没有新增EA测试。

综合评估工具表（2026-10-03）：已制作[离线 Excel 模板](../tools/ea-evaluation/README_CN.md)，包含五项固定权重公式、当前最佳与三个候选差额、项目分流、策略／验证记录和静态提款计算；正式锚点仍为空，初始总分N/A。30项表格边界测试通过，导出后重新导入核对；没有原生Excel引擎验证。仅实现表格计算，未导入EA实绩，未把评分接入EA，未编译／回测／部署或改变Champion。旧版数值门槛仅在明确选中其项目时使用，不套给V1.2。本轮表格由Codex制作和验证，未声称Claude已复审。

协作分工保存（2026-10-03）：用户指定双方讨论方案、Claude 写改代码、双方复审、Codex 组织和执行测试验证，已同步到 [共用规则](../AGENTS.md)、[知识大脑](../docs/GSM_EA_RESEARCH_BRAIN_CN.md) 与 V1.2 协作入口。Claude 桌面版已完成消息收发与流程讨论，随后实际显示 Added 2 memories，更新 gsm-ea-gold-trading.md 与 preferences.md，Claude 确认保存两仓库入口及分工到持久记忆。其回复同时说明尚未实际读取或验证仓库访问。此为桌面交互和记忆更新证据，不等于 Claude Code CLI、Remote Desktop Commander 或后台自动协作已配置。当前保存状态为 RULES_SAVED；本轮没有修改交易源码、编译或回测，也未改变部署／Champion 身份。

交易头脑 V1.2 路线整理（2026-10-03）：[当前入口](../开发交易头脑EA/交易头脑v1.2/README.md)新增500 USD MT5计划、可选Claude协作与证据索引，旧LEAN计划和已完成的P1/P2 C#工程回放另档保留。此轮仅文档与骨架，未重新编译、回测、部署或评选Champion。下方旧版升级的历史身份独立保留；不与V1.2混用。

成绩评估规则保存（2026-09-27）：中英文§11.1补适用范围与夏普辅助行，新增§11.9保存定义、公式、假设算例及原始来源，§11.8交付检查同步；全局个性化新增第21条。原35/25/20/10/10权重、正式锚点未设置状态及已确认项目门槛保留。当前新增规则状态为RULES_SAVED／NOT_IMPLEMENTED／NOT_TESTED；未实现评分器、修改EA源码或参数、编译、回测、选新Champion或操作实盘。以下历史交付状态不被重验或覆盖。

AI Alpha架构保存（2026-09-20）：中英文计划新增§13.11，保存研究编排、MQL5独立执行、已有仓位保护与新入场门控分离、优化后重新测试／复审，以及冻结验证、Demo版本对应和发布身份区分。原始草案存于[参考档案](../docs/reference/AI_ALPHA_RESEARCH_SYSTEM_MT5_ORIGINAL_CN_20260920.txt)，其Python、评分和示例数值以已修正计划为准。状态为DESIGN_SAVED／NOT_IMPLEMENTED／NOT_TESTED；本次未启动Agent服务、EA开发／编译／回测、Demo或实盘，未改变Champion，原评分锚点未补设。此记录不重验或覆盖下列历史状态。

评分目标依据澄清（2026-09-13）：§13.10已补§11.1五项指标的目标来源映射，明确基本达标不等于满分、未计权指标仍须核对，演算全组锚点未被选为正式值。正式政策未登记时总分N/A／SCORE_TARGETS_UNSET，仍可继续原始指标诊断及可执行研究；本次仅保存衔接说明，权重、公式、§11判定及原验收均未改动。

综合评分补充（2026-09-13）：中英文§13.10保存净利／净值回撤／PF／完整交易数／成本的35／25／20／10／10权重、固定锚点公式、80分演算例子及迭代流程图。评分百分比不表示胜率，独立于§11资格与验证状态；成本按匹配往返手数归一，缺失数据不填零。当前仅完成评分设计、文档与个性化保存，未实现评分程序，未运行EA编译或回测，演算数据不是实际策略成绩。

指标搭配补充（2026-09-13）：中英文计划§13.9已列明用户指定的13项指标及研究角色，并修正原执行入口。允许自主选择、比较和替换；有明确交互假设的少量组合无需等待组件单独盈利。每次修改后须对应编译／配置与新回测，在开发区间反复改进，候选冻结后再进行独立样本外等晋级验证。本次已读取指标库README和清单，未重新编译或验证其中二进制；仅保存计划和个性化，没有产生最佳搭配、EA源码／EX5或新的回测成绩。

开发交付澄清（2026-09-12）：§13.8及§1/§13入口已明确有用指标需实际接入EA候选，编译、回测、比较和迭代；OBSERVE仅是工程前置，不能要求接入前先证明盈利。此次保存了该要求，既有实现／测试状态仍按下文实际证据记录。

最新计划补充（2026-09-12）：用户要求加入动态风险调整、趋势／震荡识别、黄金／美元关联市场以及新闻和经济日历分析，并同步个性化与中英文计划。第13章及原执行入口已更新；通用官方接口已核实，本账户品种、build、新闻权限和历史快照未连接核对。DR01／NR07／NR08及NR02扩展均为PLANNED、NOT_IMPLEMENTED、NOT_TESTED，未产生新策略成绩或部署变化。

计划入口更新：2026-09-12。本次没有实现 Candidate、编译 EA、运行 MT5 回测或更改 Champion。下文 2026-09-10 的事实和证据缺口保留其历史日期；需要执行时重新核对当前环境与证据。

同日用户补充：当前这套Scalping SOP属于用户原创；确认非用户原创策略可以自主优化和改善。具体来源分类、核心规则修改范围及实验边界已同步到中英文计划§2.2；Intraday/Swing的归属没有在本次自动确定。此次仍仅更新文档。

核对日期：2026-09-10 UTC；main 快照 `eb74280c53e474e0dbcb0c10c491705689922416`。本页依据已读仓库文件和讨论整理，本轮没有运行新的 MT5 编译或回测。

| 对象 | 当前能确认的事实 | 证据 |
| --- | --- | --- |
| V4.00 历史交付 | `champion/current/` 中存在 ZIP、安装说明和 SHA256 清单。2026-09-04 的交付记录将其称为当时的 Research / Backtest Champion。 | [历史交付记录](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/issues/1#issuecomment-5535364150)、[安装修正记录](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/issues/1#issuecomment-5535624599) |
| 新研究下的 Champion | 已读 FxPro 研究分支及分析器 README 将四组合格 Champion 记为 NONE / 历史待验证基准。此整理不重新评选或撤换原包。 | [研究交付摘要](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/blob/c75c488fa7c3feddf01de2edd9314f99e689d8fa/reports/RESEARCH_SUMMARY_CN.md) |
| R-C00 / R-C01 | 风险标准化与费用预算工程研究基线；与策略晋级区分。 | [R-C01 PR #3](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/3) |
| S-C01 | 最近区域距离排序实验已关闭，记录为无观察到的成交改善，不晋级。 | [PR #2](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/2) |
| FxPro 后续研究 | 分支保留源码、参数和研究摘要；S-C02 关闭 EMA 被拒绝，尾仓与组合结果未胜出。 | [草稿 PR #5](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/pull/5) |
| Python 分析器 | 完整源码入口位于 `research/python/gsm-gold-analyzer-source-v1` 的 `python_analyzer/`，PR #7 是草稿。 | [分析器使用说明](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/blob/e74983f50b42ac0ede891ff2472baefb78b429f0/python_analyzer/README_CN.md) |
| 当前 EA 研发计划 | 2026-09-12 根据用户指定的风险更新稿完整替换旧中英文总计划。原文历史完成项保持原日期；本次仅保存与翻译。 | [中文](../FINAL_CHAMPION_ITERATION_SYSTEM_CN.md) · [English](../FINAL_CHAMPION_ITERATION_SYSTEM.md) |
| 旧研发计划和六策略说明 | `research/codex/ea-plan-20260906` 中的资料作为历史来源保存；旧计划不再作为当前执行入口，六策略说明不自动合入当前三 SOP 路线。 | [历史资料](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/tree/e634b2b966244ecc7f0aa38ef3d76ba01b0f6369/research/github) |

## 已消解的记忆混淆

- 原外部索引中的“Champion NONE / 尚无 current 目录”标明日期为 2026-08-31，应作为历史快照保存；2026-09-04 后存在交付包，不能继续按旧索引推断文件不存在。
- 同时保留“历史交付身份”和“按后续研究标准尚未晋级”的两种记录；包名含 CHAMPION 不足以证明通过所有最新验收。
- `C-C01` 在 V4.00 历史交付与后续组合研究中有同名使用。记录时必须附版本、分支和提交，不能合并其指标或结论。
- `samw2591/gold-quant-trading` 是当前连接只读的外部参考；自有 Python 分析器位于上表的研究分支。

## 证据缺口与继续工作

1. 后续实际研究前，先读取适用计划、冻结基准、数据与环境记录；本次目录不替代源码审计。
2. 依照已读研究记录保留 500 USD 最小手数可行性问题、M15/M5 入场研究与 Intraday/Swing 保护研究；不把这些计划写成已实现功能。
3. FxPro 研究预登记 OOS 为服务器日期 `[2026-09-08, 2027-03-08)`；记录为既有冻结计划，不在资料整理中读取其成绩、重新调参或宣称已经完成。
4. main 树中的 `champion/current/` 未单独列出清单里的 `src/GSM_Gold_3SOP_EA_CHAMPION.mq5`；本次未解压 ZIP，因此外置源码位置与包内映射待后续需要源码时核对。不会据此删除或补造文件。

本次完成目录、规则、分支与历史状态整理。未来任务按新增证据更新本页；旧报告和冻结文件保留原身份。
