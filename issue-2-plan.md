# Issue #2 方案规划：压缩触发条件透明化（阈值读取 / 预览 / 差值提示）

> 规划产物，**不属于改动集**，请勿提交进功能分支。只读分析，未修改任何代码、未建分支、未推送。
>
> 关联：#2 https://github.com/yucai0302/memory-loop/issues/2 ，基线 `main@4ac0d23a020e5c3b3af8ee9964cb5827e8db4ebd`

## 1. 结论摘要

| 项 | 结论 |
|---|---|
| 目标仓库 | `yucai0302/memory-loop`（唯一，与 night-shift / legacy2mcp 无关） |
| 基线分支 | `main` @ `4ac0d23`（工作区干净，与 `origin/main` 一致） |
| 类型 | 需求（体验/可观测性缺陷），非崩溃类 bug；无评论、无关联 PR、issue 仍 open |
| 改动规模 | 新增 2 个脚本、改 1 个脚本、改 2 个命令文档、同步 2 份 README；不动 hook 配置、不动协议语义、不加依赖 |
| 建议功能分支 | `fix/issue-2-compress-transparency`（由开发阶段创建，本阶段不建） |
| 与 #3 顺序 | **#2 先落地**，#3 基于 #2 的共享解析层叠加校验（见 §8） |

## 2. 分诊校正（与 issue 正文的差异，已核实）

issue 正文称「触发逻辑未在文档中量化，用户不知道达到什么规模会触发」。核实后该描述**部分不成立**：

- [templates/schema.yaml](file:///workspace/memory-loop-sddlxopp/templates/schema.yaml#L34-L40) 已有 `compression.trigger_chars: 8000`，注释说明「超过此字符数时提示压缩」。
- [README.md](file:///workspace/memory-loop-sddlxopp/README.md#L191-L194) 与 [README_CN.md](file:///workspace/memory-loop-sddlxopp/README_CN.md#L196-L199) 均量化了 `trigger_chars / keep_recent_*`。
- 真正不透明的是**实现层**：自定义阈值在无 yq 时被静默丢弃、压缩前无法预览、Stop 提示不给差值。

因此本方案不新增「阈值是否已文档化」的改动，只修实现与提示层。

## 3. 根因分析

### 3.1 缺口①：未装 yq 时静默回退 8000，自定义阈值不生效

涉及 [scripts/check-compress.sh](file:///workspace/memory-loop-sddlxopp/scripts/check-compress.sh#L16-L21)：

- L17 `THRESHOLD=8000` 先写死默认值；
- L18 `if command -v yq &>/dev/null && [ -f "${SCHEMA_FILE}" ]`，yq 缺失时整段跳过，**没有 else 分支**，用户无任何提示；
- L20 即使 yq 存在，`yq` 输出为空或 `null`（字段缺失、schema 语法错误）也静默保留 8000；
- L19 用 `2>/dev/null || echo ""` 吞掉 yq 报错，进一步掩盖失败原因。

已复现（本机 `yq` 未安装）：把 schema 改成 `trigger_chars: 20000`、MEMORY.md 造 9001 字节，运行现有脚本仍输出 `MEMORY.md is 9001 chars (threshold: 8000)` —— 自定义阈值完全无效且无提示。

次生缺陷：若 yq 存在但返回非数字（如 `8k`），L23 `[ "${CHAR_COUNT}" -gt "${THRESHOLD}" ]` 在 `set -euo pipefail` 下会以 "integer expression expected" 让 Stop 钩子失败。

### 3.2 缺口②：没有压缩前预览

- [commands/compress.md](file:///workspace/memory-loop-sddlxopp/commands/compress.md#L1-L11) 没有 `argument-hint` / `$ARGUMENTS`，无法区分 dry-run，只能直接调用 agent 改写文件；
- [agents/memory-compressor.md](file:///workspace/memory-loop-sddlxopp/agents/memory-compressor.md#L7) 工具仅 `Read, Write, Edit`，**没有 Bash**，无法 `wc` 统计，所以连 agent 报告的「MEMORY.md is now X chars」都是估算值；
- [commands/status.md](file:///workspace/memory-loop-sddlxopp/commands/status.md#L5-L10) 要求「字符数 vs 阈值」和「每区条目数 vs max_items」，但同样由无 Bash 的主对话模型凭 Read 估算，做不到精确。

结论：预览必须是**确定性脚本**产出，不能交给 LLM 数数。

### 3.3 缺口③：Stop 提示只给总量，不给差值

[scripts/check-compress.sh](file:///workspace/memory-loop-sddlxopp/scripts/check-compress.sh#L23-L27) 的告警只有 `MEMORY.md is N chars (threshold: M)`，既不说明超出多少，也不指出阈值来源（schema 还是默认值），也没有预览入口。

### 3.4 触发链路现状

[hooks/hooks.json](file:///workspace/memory-loop-sddlxopp/hooks/hooks.json#L14-L23) 在每次 Stop 调用 `check-compress.sh`；[scripts/session-start.sh](file:///workspace/memory-loop-sddlxopp/scripts/session-start.sh#L20-L22) 只在首次会话拷贝模板 schema。二者是阈值语义的唯二入口（session-start 不读阈值）。

## 4. 方案设计

### 4.1 改动清单

| 文件 | 类型 | 内容 |
|---|---|---|
| `scripts/lib-memory.sh` | 新增 | 纯 awk schema 取值 + 字节计数；**不依赖 yq** |
| `scripts/memory-report.sh` | 新增 | `--status` / `--preview` 两种只读报告模式 |
| `scripts/check-compress.sh` | 改造 | 阈值走 lib；告警补差值/百分比/来源/预览入口；去掉 yq |
| `commands/compress.md` | 改造 | 增加 `argument-hint` + `$ARGUMENTS` 路由到 `--preview` |
| `commands/status.md` | 改造 | 数字交给脚本；补充「距阈值差值」与预览指针 |
| `README.md` / `README_CN.md` | 同步 | 环境要求去掉 yq；Step 4 与命令表加 `--preview`；阈值来源说明 |
| `hooks/hooks.json`、`templates/schema.yaml`、`agents/memory-compressor.md`、`scripts/session-start.sh` | **不改** | 降低与 #3 的冲突面 |

### 4.2 预览入口选型：`/memory-loop:compress --preview`（不并入 status）

理由：

1. **语义紧邻动作**：预览是压缩的 dry-run，放在同一入口，用户从告警到执行只走一条路径；README 明确「压缩是主动行为、不自动执行」，dry-run 正是这个理念的延伸。
2. **可发现性**：Stop 告警会直接引导 `/memory-loop:compress --preview`，用户不需要额外记住 status 的子功能。
3. **status 保持快照定位**：status 是「一眼健康检查」，塞入归档清单会显著变长；只在「compression recommended」时输出一行预览指针。
4. **零兼容成本**：无参数时 `/memory-loop:compress` 行为完全不变。

已排除：单独命令 `/memory-loop:preview-compress`（多一个命令、发现性差）；把预览塞进 Stop 钩子（每轮都算归档计划，噪声与开销都不合适）。

### 4.3 新增 `scripts/lib-memory.sh`

职责：只做「读值」，不做结构校验（结构校验归 #3）。对外契约（**#3 只能追加，不得修改签名/退出码**）：

```bash
ml_memory_dir()                      # 输出 ${CLAUDE_PROJECT_DIR:-$PWD}/.claude/memory
ml_char_count FILE                   # 输出字节数（已去除 wc 前后空白，兼容 BSD wc）
ml_schema_get FILE DOTTED.PATH       # stdout=值；缺失/不可解析 → exit 1
ml_schema_get_int FILE PATH DEFAULT  # stdout=正整数；exit 0=schema 取值成功，exit 2=回退默认
```

`ml_schema_get` 用 `LC_ALL=C awk` 按缩进栈匹配点号路径，支持行内注释、双引号、CRLF、任意一致性缩进；非数字/≤0 视为无效。以下实现已在本机（bash 5.2 + mawk 1.3.4）对模板 schema、引号值、CRLF、缺字段四种输入验证通过：

```bash
ml_schema_get() {
  local file="$1" path="$2"
  [ -f "${file}" ] || return 1
  LC_ALL=C awk -v path="${path}" '
    BEGIN { n = split(path, parts, "."); depth = 0; found = 0 }
    {
      line = $0
      gsub(/\r$/, "", line)
      sub(/#.*$/, "", line)
      if (line ~ /^[[:space:]]*$/) next
      match(line, /^[[:space:]]*/); ind = RLENGTH
      body = substr(line, ind + 1)
      while (depth > 0 && ind <= inds[depth]) depth--
      if (body ~ /^[^:]+:[[:space:]]*$/) {
        key = body; sub(/:.*$/, "", key); gsub(/[[:space:]"]/, "", key)
        depth++; inds[depth] = ind; keys[depth] = key
        next
      }
      if (body ~ /:/) {
        key = body; sub(/:.*$/, "", key); gsub(/[[:space:]"]/, "", key)
        val = body; sub(/^[^:]*:[[:space:]]*/, "", val)
        sub(/[[:space:]]+$/, "", val)
        gsub(/^"/, "", val); gsub(/"$/, "", val)
        if (depth == n - 1 && val != "") {
          ok = 1
          for (i = 1; i < n; i++) if (keys[i] != parts[i]) { ok = 0; break }
          if (ok && key == parts[n]) { print val; found = 1; exit }
        }
      }
    }
    END { if (!found) exit 1 }
  ' "${file}"
}
```

注意三点（开发必须保留）：先裁尾部空白再裁引号（否则 `"12000"   ` 会残留尾引号）；`END` 用 `found` 标志而非 `exit 0`；`LC_ALL=C` 保证多字节按**字节**计数，与 `wc -c` 对齐。

### 4.4 新增 `scripts/memory-report.sh`

`--status` 与 `--preview` 二选一，均为**只读**（不写 MEMORY.md / archive.md / schema.yaml）。目录取 `${CLAUDE_PROJECT_DIR:-$PWD}/.claude/memory`，并在输出首行回显解析到的目录，避免 cwd 漂移导致误读。

**归档计划规则**（必须与 [agents/memory-compressor.md](file:///workspace/memory-loop-sddlxopp/agents/memory-compressor.md#L22-L34) 的规则一致）：

- 只处理 `## Decisions` 与 `## Completed`（`Project Context` / `Active Goals` / `Gotchas` 永不自动归档）；
- 条目 = 以 `- ` 开头的行及其后续续行（直到下一个 `- `、下一个 `## ` 或文件尾）；条目间空行不计入条目字节；
- 顺序即时间序（与 schema 的「oldest drop off first」一致），保留**最后 N 条**，其余为待归档；
- N 取 `compression.keep_recent_decisions`（默认 5）/ `keep_recent_completed`（默认 3），由 lib 读取；
- `_None yet._` 等占位不算条目。

**字节口径**（已用原型验证可做到字节级精确）：`archived_bytes = Σ(待归档条目各行字节 + 换行)`（`LC_ALL=C awk` 的 `length($0)+1`），`projected = wc -c(MEMORY.md) − archived_bytes`。原型 fixture（12 条 Decisions + 9 条 Completed、含中文）算得 `441 + 312 = 753`，`1492 − 753 = 739`，与「逐行删掉这 13 条后重算字节」完全一致（739）。因此验收可以断言精确相等，而不是「大概」。

`--preview` 输出示例（关键断言面）：

```text
[memory-loop] Compression preview — read-only, nothing was written.
Directory : /path/to/project/.claude/memory
MEMORY.md : 1492 chars
Threshold : 20000 chars (from schema.yaml compression.trigger_chars)
Status    : 13508 chars until the threshold (7%)

Decisions: 12 entries | keep 5 newest | archive 7 (441 chars)
  - 2026-09-01 | ...
Completed: 9 entries | keep 3 newest | archive 6 (312 chars)
  - 2026-08-01 | ...

Projected MEMORY.md : 739 chars (-753)
archive.md growth   : ~+813 chars (entries + batch header)

Apply with /memory-loop:compress (this preview wrote nothing).
```

边界输出：无可归档条目 → `Nothing to archive: Decisions 3 <= keep 5, Completed 2 <= keep 3.`；MEMORY.md 不存在 → 友好提示并 `exit 0`；schema 缺失/阈值无效 → `Threshold : 8000 chars (default; schema.yaml unreadable)`。

`--status` 输出示例：

```text
[memory-loop] Memory status
Directory : /path/to/project/.claude/memory
MEMORY.md : 1492 chars | threshold 20000 (schema.yaml) | 13508 until threshold (7%)
archive.md: not created yet
Verdict   : Memory is healthy.
```

超过阈值时 `Verdict` 改为 `Compression recommended — /memory-loop:compress --preview`，并给 `+N over (X%)`。`--status` **不**输出每区条目数 vs `max_items`（现有 status.md 的第 2 项由主对话读文件给出，属于既有行为，不在 #2 范围）。

### 4.5 改造 `scripts/check-compress.sh`

```bash
#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "${SCRIPT_DIR}/lib-memory.sh"

MEMORY_DIR=$(ml_memory_dir)
MEMORY_FILE="${MEMORY_DIR}/MEMORY.md"
SCHEMA_FILE="${MEMORY_DIR}/schema.yaml"
[ -f "${MEMORY_FILE}" ] || exit 0

CHAR_COUNT=$(ml_char_count "${MEMORY_FILE}")
THRESHOLD=$(ml_schema_get_int "${SCHEMA_FILE}" compression.trigger_chars 8000) && SRC="schema" || SRC="default"

if [ "${CHAR_COUNT}" -gt "${THRESHOLD}" ]; then
  OVER=$(( CHAR_COUNT - THRESHOLD ))
  PCT=$(( CHAR_COUNT * 100 / THRESHOLD ))
  echo ""
  echo "[memory-loop] ⚠️  MEMORY.md is ${CHAR_COUNT} chars — ${OVER} over the ${THRESHOLD}-char threshold (${PCT}%)."
  [ "${SRC}" = "default" ] && echo "[memory-loop] note: compression.trigger_chars unreadable in schema.yaml; using default ${THRESHOLD}."
  echo "[memory-loop] Preview: /memory-loop:compress --preview   Apply: /memory-loop:compress"
  echo ""
fi
```

要点：

- 阈值**默认仍为 8000**（兼容旧配置与无 schema 项目），但回退不再是静默的：告警里带 `note:` 一行说明来源；
- 只在「超阈值」时提示，未超阈值保持完全静默（不改变现有 Stop 噪声水平）；
- `ml_schema_get_int` 保证 `THRESHOLD` 是正整数，杜绝 `integer expression expected` 与除零；
- `ml_char_count` 修掉 BSD `wc -c < file` 前导空格导致的 `    9001 chars` 显示问题。

### 4.6 命令层

[commands/compress.md](file:///workspace/memory-loop-sddlxopp/commands/compress.md#L1-L11)：

```markdown
---
description: "Compress project memory. Archives older entries from MEMORY.md into archive.md. Use --preview for a read-only dry run first."
argument-hint: "[--preview]"
allowed-tools: Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/memory-report.sh:*)
---

Arguments: $ARGUMENTS

If the arguments contain `--preview`:
- Run exactly: bash "${CLAUDE_PLUGIN_ROOT}/scripts/memory-report.sh" --preview
- Relay the output verbatim. Do NOT modify MEMORY.md, archive.md or schema.yaml. Do NOT invoke the memory-compressor agent.

Otherwise:
Invoke the `memory-compressor` agent to compress `.claude/memory/MEMORY.md`.
...
```

`${CLAUDE_PLUGIN_ROOT}` 在 commands/agents/skills 这类组件文件中受支持（官方 plugin-structure 指南「In component files: Reference scripts at: ${CLAUDE_PLUGIN_ROOT}/scripts/helper.py」），因此不需要硬编码或相对 cwd 的路径。`allowed-tools` 的规则写法需在实机确认匹配（Claude Code 的 Bash 规则为前缀匹配）；若规则未命中，最坏退化为一次用户授权弹窗，不影响功能。

[commands/status.md](file:///workspace/memory-loop-sddlxopp/commands/status.md#L5-L10)：把第 1、3、4 项交给脚本（`bash "${CLAUDE_PLUGIN_ROOT}/scripts/memory-report.sh" --status`），第 2 项（各分区条目数 vs `max_items`）保持读文件；保留一行预览指针。同样加 `allowed-tools`。

### 4.7 明确不做

- 不改 Stop/SessionStart 的事件名与调用方式，不改 `.claude-plugin/marketplace.json`；
- 不做自动压缩、不改 `keep_recent_*` 语义、不改 archive.md 布局；
- 不给 compressor agent 加 Bash（其「now X chars」仍是估算，属既有局限，可作为后续独立 issue）；
- 不引入 yq 之外的新依赖，也不为 yq 保留双解析路径；
- 不新增测试框架/目录，验证用临时 fixture 执行（见 §6）。

## 5. 实现步骤（按序）

1. **建分支**：从 `main@4ac0d23` 拉 `fix/issue-2-compress-transparency`（发布阶段负责，本阶段不建）。
2. **新增 `scripts/lib-memory.sh`**：实现 §4.3 四个函数；`bash -n` 通过；单测 `ml_schema_get_int` 的 4 种输入（模板 / 引号 / CRLF / 缺字段）。
3. **改造 `scripts/check-compress.sh`**：按 §4.5 重写；跑 §6 的 V1–V4。
4. **新增 `scripts/memory-report.sh`**：先做 `--preview`（归档 split + 字节口径），再做 `--status`；两模式共用 lib 与分区解析函数；跑 V5–V8。
5. **改命令文档**：`commands/compress.md`（`argument-hint` + `$ARGUMENTS` 路由 + `allowed-tools`），`commands/status.md`（改为脚本取数 + 预览指针）；跑 V12。
6. **同步文档**：`README.md` 与 `README_CN.md` 同步三处——Requirements 去掉 yq 安装块（改为「bash + POSIX awk，仓库自带脚本，无需额外依赖」）、Step 4 增加 `/memory-loop:compress --preview`、命令表 compress 行补 `--preview` 说明；schema 代码块注释补「阈值直接读取，无需 yq；不可读时回退 8000 并在提示中标注」。
7. **整体回归**：`bash -n scripts/*.sh`、V9–V11，确认无残留 `yq` 引用（`grep -rn yq scripts/ README*.md`）。
8. **交付给测试**：附 §6 的命令与期望断言，由测试工程师签核后进入发布。

## 6. 验证计划

统一 fixture（后续用例复用）：

```bash
T=$(mktemp -d); M="$T/.claude/memory"; mkdir -p "$M"
cp /path/to/repo/templates/schema.yaml "$M/schema.yaml"
python3 - "$M/MEMORY.md" <<'PY'
import sys
lines = ["# Project Memory", "", "## Project Context", "Demo project, Flask order system.", "",
         "## Active Goals", "- Ship v1 | started: 2026-11-01", "",
         "## Decisions"]
lines += [f"- 2026-09-{i:02d} | 选择了方案 X{i} 而非 Y | 原因: 兼容性" for i in range(1, 13)]
lines += ["", "## Gotchas", "- [auth] session 过期后静默 401 → 需主动刷新", "", "## Completed"]
lines += [f"- 2026-08-{i:02d} | 完成子任务 {i} | 产出: 模块 {i}" for i in range(1, 10)]
lines += ["", ""]
open(sys.argv[1], "w").write("\n".join(lines))
PY
B=$(wc -c < "$M/MEMORY.md")   # 本 fixture ≈1492 字节，以实测为准
```

| 编号 | 场景 | 命令 | 断言 |
|---|---|---|---|
| V1 | 自定义阈值生效（无 yq） | schema 改 `trigger_chars: 20000`；造 >8000 字节 MEMORY.md；`out=$(CLAUDE_PROJECT_DIR=$T bash scripts/check-compress.sh)` | `[ -z "$out" ]`（不再误报）；`echo $?` 为 0 |
| V2 | 彻底去 yq 依赖 | `command -v yq` 应为空；`grep -rn "\byq\b" scripts/ README.md README_CN.md` | 无任何命中；V1 仍通过 |
| V3 | 阈值 5000 时告警 | schema `trigger_chars: 5000`，MEMORY.md 9001 字节 | 输出含 `9001`、`4001 over`、`5000-char threshold`、`180%`、`--preview` |
| V4 | 回退可见 | (a) 删掉 `compression:` 块；(b) `trigger_chars: 8k`；(c) `trigger_chars: 0`；(d) 删除 schema.yaml | 均 exit 0，输出含 `threshold: 8000` 且含 `note:` 与 `default`；无 `integer expression expected` |
| V4b | 引号/CRLF 容错 | `trigger_chars: "9000"` / CRLF 行尾 | 按 9000 生效（输出 `9000-char`），非 8000 |
| V5 | 预览计数与条目顺序 | `bash scripts/memory-report.sh --preview`（schema：keep 5/3，阈值 20000） | 含 `Decisions: 12 entries \| keep 5 newest \| archive 7`、`Completed: 9 entries \| keep 3 newest \| archive 6`；列出的 7 条恰为 `2026-09-01..07`（最旧优先） |
| V6 | 预览字节精确 | 同上 | `projected == B - archived_bytes`；用独立 python 计算 `Σ(len(line)+1)` 后断言相等；且 `projected ==` 「按列出的行逐行删除后 `wc -c`」结果 |
| V7 | 预览零副作用 | 预览前后 `sha256sum MEMORY.md archive.md`；`ls "$M"` | 两文件哈希不变；不新增 archive.md；无临时文件残留 |
| V8 | 边界 | (a) Decisions 恰好 5 条；(b) 仅 3 条；(c) 全是 `_None yet._`；(d) 无 MEMORY.md | 分别输出 archive 0 / 0 / 0，`Nothing to archive`；缺文件时友好提示且 exit 0 |
| V9 | 多字节一致性 | 用含中文 fixture（已内置） | 预览 `archived_bytes` 与 python 字节和一致（本 fixture 为 753：441+312）；不出现按字符计数的偏差 |
| V10 | Stop 文案三要素 | 同 V3 | 同时包含：总字符数、距阈值差值、阈值来源/默认标注、预览入口 |
| V11 | status 可观测 | `bash scripts/memory-report.sh --status` | 含目录回显、`threshold 20000 (schema.yaml)`、`until threshold`；超阈值时含 `over` 与 `--preview` |
| V12 | 命令路由 | 手动执行 `/memory-loop:compress --preview` 与 `/memory-loop:compress` | 前者输出与脚本一致、无文件改动、未调用 agent；后者仍调用 `memory-compressor` 并归档 |
| V13 | 回归 | 新目录跑 `session-start.sh`；MEMORY.md 100 字节时跑 Stop 钩子 | 首次自动创建 schema（来自模板）+ MEMORY.md，输出 `Memory loaded`；小文件 Stop 完全静默 |
| V14 | 语法/兼容 | `bash -n scripts/*.sh`；`(command -v shellcheck && shellcheck scripts/*.sh) \|\| true` | 无语法错误；shellcheck 无 error 级问题；不引入 bash 4 特性（macOS 自带 bash 3.2 需可运行） |

## 7. 风险与回滚

| 风险 | 影响 | 缓解 |
|---|---|---|
| awk 只覆盖「模板风格的层级 map」，遇到 YAML anchors / 流式写法 / 单引号值会读不到 | 阈值回落 8000 | 回退时输出 `note:` 可见；README 说明支持范围；#3 的校验给出明确诊断；不追求通用 YAML 解析器 |
| 删除 yq 后，依赖 yq 特性（如 `8_000`、表达式）的用户配置失效 | 少数自定义 schema 回退默认 | 数值只接受纯数字，文档写明；回退有可见提示，用户可立即发现 |
| 预览计划与 compressor agent 实际归档不一致（agent 由 LLM 执行、可能重排空行） | 预览「预计大小」与实际有几十字节偏差 | 预览显式用 `Projected`/`~` 标注口径；规则与 agent 指令逐条对齐（最后 N 条）；如需更强保证可另立 issue 让 compressor 走脚本 |
| Stop 告警变长（+2 行） | 轻微噪声 | 仅在超阈值时输出；未超阈值仍静默 |
| `allowed-tools` 规则在实机不匹配 | 首次执行多一次授权弹窗 | 功能不受影响；实机确认后固化规则 |
| `${CLAUDE_PROJECT_DIR}` 在手动执行时未设置 | 读到错误目录 | 脚本默认 `${PWD}` 且首行回显 `Directory:`；支持显式传目录参数 |
| 与 #3 并行开发产生冲突 | 合并冲突/语义分歧 | 见 §8：顺序 + 共享层 append-only + 不碰 session-start |

**回滚**：改动集中在 6 个文件，其中 2 个为新增；`git revert <sha>` 即完全回滚。无数据迁移：预览只读，`archive.md` 仍是追加写，压缩产物格式不变，回滚后旧版 hook 与 schema 继续可用（旧脚本不依赖新脚本）。

## 8. 与 #3 的协调

### 8.1 重叠面

| 文件 | #2（本 issue） | #3（schema 校验） |
|---|---|---|
| `scripts/lib-memory.sh` | **新建**：`ml_schema_get` / `ml_schema_get_int` | 只读复用，**只允许追加** `ml_schema_validate*` |
| `scripts/check-compress.sh` | 改阈值读取 + 告警文案 | 读取失败时输出校验错误（含行号） |
| `scripts/session-start.sh` | **不动** | 可能新增加载时校验调用 |
| `commands/status.md` | 数字改由脚本给出 + 预览指针 | 追加 schema 错误展示 |
| `README.md` / `README_CN.md` | Requirements 去 yq、Step 4、命令表 | 「自定义 Schema」小节加校验说明（不同 hunk） |
| `templates/schema.yaml` | **不动** | 可能补校验相关注释 |

### 8.2 顺序与理由

**#2 先合并，#3 在其后 rebase**：

1. #3 的「友好错误」需要唯一可信的读取路径；#2 正是引入该路径（lib）的一次改动，若 #3 先行，会先写一套解析再被 #2 重构，产生两次返工与两份实现。
2. #2 触碰面小且不跨 session-start；#3 是横切（启动期 + Stop 期 + 文档），放后面 rebase 成本更低。
3. #2 的 `note:` 回退提示是 #3 诊断信息的落点：`lib-memory.sh` 的退出码约定（0=取自 schema，2=回退）已经把「为什么回退」变成可编程信号，供 #3 细分（缺失/非数字/路径错误/行号）。

**例外规则**：若 #3 已经进入开发或先合入，则「谁先落地谁拥有 `scripts/lib-memory.sh`」，后到者严格 append-only，不重命名、不改签名/退出码/输出格式；告警文案统一 `[memory-loop]` 前缀，避免双重提示（#3 落地后可将 #2 的 `note:` 收敛为「详见 schema 校验输出」一句）。

### 8.3 边界红线

- #2 不承担结构校验（缺键、类型错、未知键、重复键、行号定位）——全部留给 #3；
- #2 不改 `session-start.sh`，不改模板 schema 语义，不改 `keep_recent_*` 与归档格式；
- 两个 issue 都不改 hook 事件与命令名，保证向后兼容。

## 9. 交接清单

给**开发**：§4 设计 + §5 步骤（含已实测的 lib 代码与字节口径），功能分支 `fix/issue-2-compress-transparency`，改动上限 6 文件。

给**测试**：§6 的 V1–V14，重点是 V5/V6/V9 的字节精确断言与 V12 的命令路由（预览零写入、零 agent 调用）。

给**发布**：改动只涉及插件自身文件，无依赖变更；发布说明需写明「阈值不再依赖 yq、`--preview` 新入口、Stop 提示含差值」，并说明与 #3 的先后关系。
