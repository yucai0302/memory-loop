# memory-loop #2 发布记录与发布说明

- 仓库：`yucai0302/memory-loop`（https://github.com/yucai0302/memory-loop）——仅此仓库，未触碰 legacy2mcp / night-shift
- Issue：https://github.com/yucai0302/memory-loop/issues/2
- 基线：`main@bb2fec5`（已含 #3 的 schema 校验改动）
- 发布分支：`feat/issue-2-compression-preview`，HEAD `dc4b5a7`（提交链 `bb2fec5` → `e9da6f9` → `dc4b5a7`）
- 合并方式：Pull Request [#5](https://github.com/yucai0302/memory-loop/pull/5) → merge commit（未 squash、未 rebase、未 force push）
- 合并后 `main`：`48765e3ed657957807ba90408e2f6d4eaccf1055`
- 合并提交父：`bb2fec5`（main 基线）+ `dc4b5a7`（发布分支 HEAD）
- 合并时间：2026-12-15T03:16:27Z（11:16:27 +08:00）
- 合并后分支：`feat/issue-2-compression-preview` 保留在远端，未删除
- issue 回复：本阶段不执行，交由下一阶段单独回复（署名「nightshift 自动处理」）

---

## 一、发布说明（可对外引用）

### 建议版本号：v1.2.0

仓库仍无版本文件（`.claude-plugin/marketplace.json` 无 `version` 字段，无 `package.json` / `pyproject.toml`、无 CHANGELOG、无 tag），仅 `README.md` / `README_CN.md` 顶部有 `version-1.0.0` 静态徽章。为保持本次发布范围与已验证的 7 个文件一致，**未改动版本徽章、未打 tag**。徽章升到 `1.2.0` 或打 `v1.2.0` tag 属独立后续动作，需另行确认。

### 变更内容

1. **新增只读预览 `--preview`**：新增 `scripts/memory-report.sh`，提供 `--status`（大小 / 阈值 / 余量或超出量 / 阈值来源）与 `--preview`（列出本次压缩将归档的条目、条数、压缩后字节数与净变化）两个 CLI。`--preview` 全程只读，不写 `MEMORY.md` / `archive.md` / `schema.yaml`。
2. **Stop 提示可解释**：`scripts/check-compress.sh` 的告警固定给出「字节数 + 超出量 + 使用百分比 + 阈值来源」，并附 `--preview` 与 `--compress` 两条后续动作，超出量与百分比不再需要用户自己算。
3. **阈值来源可见、回落不静默**：优先级为 `MEMORY_LOOP_TRIGGER_CHARS` env → `compression.trigger_chars` → `8000`，分别报告为 `env MEMORY_LOOP_TRIGGER_CHARS` / `schema <path> (compression.trigger_chars)` / `default 8000`；缺 schema、缺键、非法值（如 `8k`、`1200abc`、`0`）都会给出 note 再回落，不再静默使用默认值。
4. **统一读 schema（保持去 yq）**：阈值解析统一走 `scripts/schema.sh` 的 `ml_schema_get`，脚本自身不再解析 YAML；`memory-report.sh` 与 Stop hook 共用同一套解析函数，使 hook 与 `/status`、`--preview` 的口径一致。
5. **命令与 agent 契约**：`commands/compress.md` 新增 `--preview` 模式并明确「不调用 `memory-compressor` agent、不写任何记忆文件」；`commands/status.md` 改为以只读报告为权威数字来源并新增预览引导；`agents/memory-compressor.md` 明确预览不触发该 agent，并固定 recency 规则（前导 `YYYY-MM-DD` 定新旧，无日期视为最旧，同日期后出现者为更新），预览与压缩结果不一致时以压缩结果为准。
6. **D1/D2 修复**：D1 —— `keep_recent_decisions` / `keep_recent_completed` 回落不再静默，缺键或非法值时给出 note；D2 —— 文档中百分比示例与实际输出口径对齐，`--status`、`--preview`、Stop 提示三处百分比一致。
7. **文档**：`README.md` / `README_CN.md` 新增「Compression preview and the trigger threshold」章节，含 Stop 告警样例、预览输出样例、阈值优先级与来源对照表、失败回落说明，并在 Quick Start 补 `--preview` 用法。

### 影响模块

| 文件 | 变更 | 行数 |
| --- | --- | --- |
| `scripts/memory-report.sh` | 新增：只读状态报告与预览 | +507 |
| `scripts/check-compress.sh` | Stop 提示重写；阈值解析改为共用 `ml_report_resolve_threshold` | +16 / −42 |
| `commands/compress.md` | 新增 Mode 1 `--preview`（只读），原流程归为 Mode 2 | +22 / −1 |
| `commands/status.md` | 以 `memory-report.sh --status` 为权威数字来源 | +11 / −4 |
| `agents/memory-compressor.md` | 预览不触发 agent；固定 recency 规则 | +4 |
| `README.md` / `README_CN.md` | 预览、阈值来源与优先级文档（中英对称） | 各 +53 / −3 |

`scripts/schema.sh` 与 `hooks/hooks.json` **未改动**，hook 注册与调用路径不变（`Stop` 仍调 `scripts/check-compress.sh`）。无配置格式变更、无数据迁移；现有 `schema.yaml` 与 `MEMORY.md` 无需改动。

### 验证情况

- 阈值来源 12 条路径全部覆盖（env 命中 / env 非法 / env 为 0 / schema 命中 / 缺键 / 缺文件 / 非法值 / 回落等）。
- Stop 提示 998 / 900 字节用例与原实现逐字一致，除新增的来源与预览提示行外无文案漂移。
- `--preview` 7 个边界用例 63 条断言 + 80 组随机数据集通过（选择规则、字节口径、压缩后大小预估）。
- 108 个夹具零副作用：`MEMORY.md` / `archive.md` / `schema.yaml` 均无写入，无新增文件。
- D1（keep note）与 D2（百分比口径）修复复验通过。
- `scripts/schema.sh` 回归通过，全部脚本 `bash -n` 通过。
- **发布阶段在合并后的 `origin/main`（`48765e3`）复跑冒烟**：4 个脚本 `bash -n` 全通过；构造 1065 字节夹具 + `trigger_chars: 900` 的 schema，`--status` 输出 `1065 bytes / 900 bytes / 118.3% / over 165`，`--preview` 输出 `6 entries archived, MEMORY.md 1065 -> 630 bytes (-435)`，Stop hook 输出同口径「1065 bytes, 165 over the 900-byte threshold (118.3% used)」；执行后目录内仅 `MEMORY.md` 与 `schema.yaml`，未生成 `archive.md`（零副作用成立）。env 覆盖（`2000`）、非法 env（`1200abc` 回落 schema 并带 note）、无 schema（`default 8000` 并带 note）三条路径均输出正确来源。

### 已知限制

- 仅在 Linux + bash 5.2 + mawk 实测；bash 3.2（macOS 自带）与 BSD awk 未独立复现。
- `--status` 的 keep note 只提示口径问题，不展示“会少归档多少条”的影响面，属设计取舍。
- README 中预览示例的 `9123 → 7010 bytes` 为示意数据，非真实夹具输出。
- 预览与压缩共用 recency 规则但实现独立，理论上仍可能出现分歧；按契约以压缩结果为准并报告以修正预览。
- 仓库无 CI，验证依赖人工脚本执行。

### 升级与回滚

- 升级：拉取 `main` 即可，无需改配置、无需迁移；旧的 Stop 告警文案会变成新格式（多出超出量 / 百分比 / 来源 / 预览提示行）。
- 回滚：`git revert -m 1 48765e3`（对合并提交做 revert，不使用 `reset` / `force push`）。

---

## 二、发布记录（可追溯）

| 项目 | 内容 |
| --- | --- |
| 目标仓库 | `yucai0302/memory-loop`，remote `https://github.com/yucai0302/memory-loop.git`（已核对，未跨仓库） |
| 基线 | `main@bb2fec5`，与任务输入一致 |
| 发布分支 | `feat/issue-2-compression-preview`，HEAD `dc4b5a7`（父 `e9da6f9`，再父 `bb2fec5`） |
| 推送分支 | 无新增推送；该分支此前已在远端 `dc4b5a7`，本次仅创建 PR 并合并 |
| 合并前检查 | PR #5 `mergeable=MERGEABLE`、`mergeStateStatus=CLEAN`；仓库 `allow_merge_commit=true`；`branches/main/protection` 接口返回 403（token 无 branch_protection 读取权限），因此沿用 #3 的「走 PR + merge commit」路径，未直推 main |
| PR | [#5](https://github.com/yucai0302/memory-loop/pull/5) `feat(compress): add read-only --preview and make the compression threshold visible (#2)`，状态 MERGED；正文用 `Refs #2`，未用自动关闭关键字，保留 issue 给下一阶段回复 |
| 合并提交 | `48765e3`，parents `bb2fec5` + `dc4b5a7` |
| 合并后 main | `48765e3ed657957807ba90408e2f6d4eaccf1055` |
| 合并后校验 | `git diff --name-status bb2fec5 origin/main` 恰好 7 项：`M README.md`、`M README_CN.md`、`M agents/memory-compressor.md`、`M commands/compress.md`、`M commands/status.md`、`M scripts/check-compress.sh`、`A scripts/memory-report.sh`；合计 +666 / −53；`scripts/schema.sh` 与 `hooks/` 均 UNCHANGED（`git diff --quiet` 通过） |
| 内容一致性 | `git diff --stat origin/main dc4b5a7` 为空，合并结果与发布分支 HEAD 完全一致 |
| 版本描述 | 见上方「发布说明」，建议 v1.2.0；仓库无版本文件，未改徽章、未打 tag |
| issue 回复 | 本阶段不执行，交由下一阶段在 issue #2 下回复（署名「nightshift 自动处理」） |
| 红线核对 | 未 force push、未绕过分支保护（未直推 main）、未 squash/rebase 改写历史、未操作其他仓库、未触碰生产密钥或外部副作用 |

## 三、回滚预案

1. `git revert -m 1 48765e3` 生成回滚提交并走 PR 合入 `main`（保持线性可追溯）。
2. 无配置或数据迁移，回滚后 `scripts/memory-report.sh` 消失、`check-compress.sh` 恢复旧文案；已存在的 `MEMORY.md` / `archive.md` / `schema.yaml` 不受影响。
3. 不使用 `git reset` / `force push`，不改写已合并历史。
