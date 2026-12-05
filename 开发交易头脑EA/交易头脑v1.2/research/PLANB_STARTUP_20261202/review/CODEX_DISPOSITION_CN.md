# Codex 对 Claude 独立复核的处置（2026-12-05）

[Claude 原文](CLAUDE_REVIEW_CN.md)审查的是 `1a827e8c2f44899010b3d105793aec1111c4fc2f`，取证提交为 `f0d41dabdd7d361faedd29ce02f438bcdb17d426`。Claude 独立核对七套身份的 70 个文件、四份原生 S7 日志、历史 G4 原始证据，并接受四项取证及其限制。Claude 对指标和 LEAN 做了哈希抽核，其实际阅读范围见原文第二节。本轮没有新的前瞻、策略测试或运行成绩。

## 意见与处置

| 项目 | Codex 实核与处置 |
| --- | --- |
| D1 历史合并 | GitHub PR #21 的 base 是 557d952、head 是 f608bc0，merge commit 62f1a7d 的第二父包含 P1 的 801674f。正式路径相对第一父 +394/−42；#21 的 API 正文为空。#20 显示已合并。证据足以定位 P1 进入 main 的路径，无法核定历史操作者或用户是否在线下批准。本轮保持现有 main，任何恢复 main 的决定另议。 |
| D2 分工 | 用户当次附件第 15–19 行已明确授权，见下方。该授权仅适用本次方案 B 研发；按根 AGENTS 的后续明确要求优先条款执行。 |
| D3 PR 范围 | 针对 `1a827e8`，相对 main 实核 19 个文件 +3783/−15。原 P2 的单文件口径只适用于 `89a1fa4`。PR #24 八项说明须先注明预定 head、完整差异、两方复核与未运行项，再更新研究分支并回读 head。 |
| D4 有效接口 | 实现和验收在 v1.1 获批并正式冻结前，以 [557d952 的 FROZEN v1.0](https://github.com/chanteck123-ux/TX-AI---EA-GOLD-Trading/blob/557d952c434b986d8d74cb47417835fb039ce757/contracts/risk_execution_interface.md) 为准。main 正式路径的 PROPOSED P1 和 PR #24 的 PROPOSED P2 都是提案。PR 说明明确指向有效版本，保留精确审过的提案文本。 |
| D5 CURRENT 字段 | 该历史区块中的 `formal_interface` 表示最近冻结版，`main_merge: false` 指记录该次工作没有执行 main 合并。实际 main 内容见 `v1_1` 和本批 `plan_b_20261205`。 |
| D6 格式和哈希 | 第 108 行空格仅影响排版。v1.0 的 Git blob 为 `2dbd0d3476cf6a1db86ab78ffa130844226e2c21`；比较哈希时以 Git 原始字节或注明换行的本地副本为单位。 |

## 本次真实授权与交接方式

用户提供的执行附件 SHA256 为 `a7b6a3d258c4f2eb81d1fc8184ad59a163e0df56771adb737ceef96fdbceb18b`。第 16 行指定 Codex 负责设计、整合、独立复核、原生编译与 Tester 和留档；第 17 行指定 Claude Code 写改候选代码，含 Core、S1–S7、LEAN C# 与 RiskExecution；第 19 行指定固定终端由 Codex 独占。第 23 行只授权研究分支提交，排除合并 main、真实配置变更、实盘和自动部署。

第一次 CLI 调用返回 `Credit balance is too low`，产出 0 个 token。[request.txt](request.txt) 是该次请求。随后 Codex 根据用户指令，通过已打开的 Claude 桌面版 Code 会话“交易头脑EA知识同步”实际发送同一审查对象及原件位置，Claude 写出了独立复核文件。因此，Claude 原文开头“用户在 Claude Code 会话中直接交付”应按“由 Codex 执行用户授权的转交”理解。原文按生成字节保存，SHA256 为 `27da0b7a4ce1a137ec0d2b78cc5da26a25f111611a9fa2f9c1c695350267eac8`。

Codex 独立复核时确认 S7 原码以 Magic **或**注释前缀识别归属，存在误计、误撤风险。RE-29～31 均待新实现后由 Codex 执行。历史 250 ms 限于 S4 两份保留输入；B5 历史执行探针另含 0 ms。
