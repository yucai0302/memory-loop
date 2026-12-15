# memory-loop issue #2 独立验证报告

- Issue：https://github.com/yucai0302/memory-loop/issues/2 「记忆压缩触发条件不透明，缺乏预览与手动阈值配置」
- 验证对象：`feat/issue-2-compression-preview` @ `e9da6f9`
- 基线：`main` @ `bb2fec5`（已含 #3）
- 验证方式：只读验证，未修改任何业务代码、未推送
- 验证时间：2026-12-15

---

## 一、结论

**总体结论：通过（可合并）。**

验收清单的 7 组断言全部通过：阈值来源可见且回退非静默、Stop 提示字段齐全、预览条目与字节数准确且只读、只归档 Decisions/Completed、schema.sh 与 session-start 回归正常、无 yq 依赖、无第二套 YAML 解析器。

同时发现 **1 个非阻塞缺陷**（D1）与 **1 个文档数值瑕疵**（D2），均不影响本 issue 的核心验收项，建议合并后作为小修复跟进：

| 编号 | 严重度 | 问题 | 影响 | 建议 |
|---|---|---|---|---|
| D1 | 低 | `keep_recent_decisions` / `keep_recent_completed` 的回退 note 被丢失，预览输出里看不到 | 配置写错（如 `abc`）或字段缺失时，预览静默按 5/3 归档，用户看不到提示，归档条目可能多于预期 | `memory-report.sh` 第 357–358 行的命令替换改为先赋值再取变量（去掉子 shell），或让 `ml_report_keep_recent` 直接设置全局变量 |
| D2 | 极低 | `README.md` / `README_CN.md` 示例写 9123 字节为 `114.1%`，工具实际输出 `114.0%` | 仅文档示例数字与实际不一致，不影响功能 | 示例改为 114.0%（或改示例字节数） |

---

## 二、验证环境

| 项 | 值 |
|---|---|
| 系统 | Linux x86_64，时区 Asia/Shanghai |
| bash | 5.2.37(1)-release（容器内无 bash 3.2 可执行） |
| awk | mawk 1.3.4 20250131（`/usr/bin/awk` -> mawk，POSIX awk，非 gawk） |
| Python | 3.13.5（仅用于构造夹具与独立参考实现，非被测代码依赖） |
| locale | `LANG=zh_CN.UTF-8`（被测脚本内部强制 `LC_ALL=C` 统计字节） |
| 验证方式 | `git worktree` 在 `/tmp/vf-i2` 检出 `e9da6f9`，工作区仓库保持 `main` 干净 |

说明：为了让「独立实现比对」真正独立，验证使用了一份由本次验证者独立编写的 Python 参考实现（`ref_scan.py`）复算归档规则，而不是复用仓库脚本。

---

## 三、验证范围核对（步骤 1）

| 用例 | 命令 | 实际结果 | 断言 |
|---|---|---|---|
| 1.1 分支 HEAD | `git rev-parse origin/feat/issue-2-compression-preview` | `e9da6f91229a6c4d9cc27f1dd0932614f2c6d736` | PASS |
| 1.2 基线一致性 | `git log -1 --format='%P' e9da6f9` | 父提交 `bb2fec550284d030f1e64c60d7e7b11f317d4800` = main | PASS |
| 1.3 改动文件范围 | `git diff --name-status bb2fec5 e9da6f9` | 恰好 7 个：`README.md`、`README_CN.md`、`agents/memory-compressor.md`、`commands/compress.md`、`commands/status.md`、`scripts/check-compress.sh`、`scripts/memory-report.sh`(A) | PASS |
| 1.4 diff 规模 | `git diff --stat bb2fec5 e9da6f9` | 7 files changed, 661 insertions(+), 53 deletions(-) | PASS |
| 1.5 schema.sh 未改动 | `git rev-parse {bb2fec5,e9da6f9}:scripts/schema.sh` | 两者 blob 均为 `810b33332b9d01499d1cac40823ae34340fb1a97`（字节级一致） | PASS |
| 1.6 脚本语法 | `bash -n scripts/*.sh` | `check-compress.sh` / `memory-report.sh` / `schema.sh` / `session-start.sh` 全部 OK | PASS |

```
$ git diff --stat bb2fec5 e9da6f9
 README.md                   |  56 ++++-
 README_CN.md                |  56 ++++-
 agents/memory-compressor.md |   4 +
 commands/compress.md        |  23 +-
 commands/status.md          |  15 +-
 scripts/check-compress.sh   |  58 ++---
 scripts/memory-report.sh    | 502 ++++++++++++++++++++++++++++++++++++++++++++
 7 files changed, 661 insertions(+), 53 deletions(-)

$ git diff --stat bb2fec5 e9da6f9 -- scripts/schema.sh
（空输出 = 零改动）
```

---

## 四、阈值来源验证（步骤 2）

命令模板：

```bash
CLAUDE_PROJECT_DIR=<夹具> [MEMORY_LOOP_TRIGGER_CHARS=<值>] \
  bash scripts/memory-report.sh --status
```

| 用例 | 输入 | 实际输出（节选） | 断言 |
|---|---|---|---|
| 2.1 env 覆盖 schema | env=900，schema `trigger_chars: 8000` | `Compression threshold: 900 bytes (source: env MEMORY_LOOP_TRIGGER_CHARS)` | PASS |
| 2.2 仅 schema | 无 env，schema `trigger_chars: 1200` | `threshold: 1200 bytes (source: schema …/schema.yaml (compression.trigger_chars))` | PASS |
| 2.3 schema 带引号 | `trigger_chars: "1500"` | `threshold: 1500 bytes (source: schema …)` | PASS |
| 2.4 无 schema 无 env | 目录内无 `schema.yaml` | 先输出 `note: No schema at …; using the default threshold of 8000.`，再 `threshold: 8000 bytes (source: default 8000)` | PASS（回退非静默） |
| 2.5 env 非法 `8k` | `MEMORY_LOOP_TRIGGER_CHARS=8k` | `note: Ignoring MEMORY_LOOP_TRIGGER_CHARS='8k' (expected a positive integer).` + `note: No schema … default 8000` + `source: default 8000` | PASS |
| 2.6 env 为 0 | `MEMORY_LOOP_TRIGGER_CHARS=0` | `note: … (must be greater than 0).` + `source: default 8000` | PASS |
| 2.7 env 负值 | `MEMORY_LOOP_TRIGGER_CHARS=-5` | `note: Ignoring MEMORY_LOOP_TRIGGER_CHARS='-5' (expected a positive integer).` + 回退 8000 | PASS |
| 2.8 schema 缺字段 | `compression` 下无 `trigger_chars` | `note: schema.yaml has no compression.trigger_chars; using the default threshold of 8000.` + `source: default 8000` | PASS |
| 2.9 schema 值非整数 | `trigger_chars: abc` | `note: …:11: ERROR compression.trigger_chars: expected an integer, got "abc"` + `note: Fix the schema; using the default threshold of 8000.` + `source: default 8000` | PASS |
| 2.10 schema 值为 0 | `trigger_chars: 0` | `note: … must be greater than 0` + 回退 8000 | PASS |
| 2.11 env 非法 + schema 合法 | env=`8k`，schema=1200 | env 忽略 note + `threshold: 1200 (source: schema …)` | PASS（正确降级到下一优先级） |
| 2.12 env 合法 + schema 非法 | env=900，schema=`abc` | 仅 `source: env MEMORY_LOOP_TRIGGER_CHARS`，**不读 schema、无多余 note** | PASS |

关键原始输出（2.4 / 2.9）：

```
[memory-loop] note: No schema at /tmp/vt/cases/D_no_schema/.claude/memory/schema.yaml; using the default threshold of 8000.
[memory-loop] MEMORY.md: 66 bytes
[memory-loop] Compression threshold: 8000 bytes (source: default 8000)

[memory-loop] note: /tmp/vt/cases/H_schema_invalid/.claude/memory/schema.yaml:11: ERROR compression.trigger_chars: expected an integer, got "abc"
[memory-loop] note: Fix the schema; using the default threshold of 8000.
[memory-loop] Compression threshold: 8000 bytes (source: default 8000)
```

结论：阈值优先级 `env > schema > 8000` 严格成立，三种来源均以 `source:` 明示，所有回退路径都有 note，无静默回退。

---

## 五、Stop 提示验证（步骤 3）

命令：`CLAUDE_PROJECT_DIR=<夹具> [MEMORY_LOOP_TRIGGER_CHARS=900] bash scripts/check-compress.sh`

| 用例 | 场景 | 实际输出 | 断言 |
|---|---|---|---|
| 3.1 超阈值 | 998 字节 / 阈值 900（env） | 见下方原文 | PASS |
| 3.2 未超阈值 | 67 字节 / schema 8000 | 无任何输出（`stdout=[]`，exit 0） | PASS（不出现预览提示） |
| 3.3 恰好等于阈值 | 900 字节 / 阈值 900 | 无任何输出（exit 0） | PASS（边界不误报） |
| 3.4 无 MEMORY.md | 空项目目录 | 无输出，exit 0 | PASS |
| 3.5 缺 schema（回退场景） | 998 字节，无 schema、无 env | `[memory-loop] ⚠️  No schema at …; using the default threshold of 8000.` | PASS（回退不静默） |
| 3.6 README 示例复算 | 9123 字节 / schema 8000 | `… 1123 over the 8000-byte threshold (114.0% used).` | PASS（功能正确；README 标 114.1%，见 D2） |

3.1 原始输出（与开发自测声明逐字一致）：

```
[memory-loop] ⚠️  MEMORY.md is 998 bytes, 98 over the 900-byte threshold (110.9% used).
[memory-loop]    Threshold source: env MEMORY_LOOP_TRIGGER_CHARS.
[memory-loop]    Preview what would be archived: /memory-loop:compress --preview
[memory-loop]    Archive older entries: /memory-loop:compress
```

五要素核对：总量 `998 bytes` ✔、超出量 `98 over` ✔、百分比 `110.9% used` ✔、阈值来源 `Threshold source: env …` ✔、预览入口 `/memory-loop:compress --preview` ✔。

---

## 六、预览准确性验证（步骤 4）

### 6.1 夹具设计

自造 4 组夹具，全部覆盖任务要求：LF / CRLF 混排、中文多字节、无日期条目、续行、`keep_recent_decisions: 0`、无结尾换行、日期乱序与平局、仅受保护分区。

| 夹具 | 构造要点 | 大小 |
|---|---|---|
| P1_mixed | LF+CRLF 混排、中文条目、无日期条目、两条续行、`keep_recent_decisions: 0`、`keep_recent_completed: 2` | 686 B |
| P2_no_final_nl | 末行无换行且该行会被归档（考验末行字节修正） | 145 B |
| P3_out_of_order | 日期不按顺序、同日平局、保留 2 条 | 303 B |
| P4_protected_only | 只有 Project Context / Gotchas（受保护分区） | 124 B |

### 6.2 与独立实现对拍

`bash scan.sh <file> <keep_dec> <keep_comp> <final_nl>`（直接调用仓库内的 `ml_report_scan`）对比 `python3 ref_scan.py <file> <keep_dec> <keep_comp>`（验证者独立实现）。

| 夹具 | 仓库输出 META | 独立实现 META | diff |
|---|---|---|---|
| P1_mixed | `META 686 312 7` | `META 686 312 7` | 完全一致 |
| P2_no_final_nl | `META 145 83 2` | `META 145 83 2` | 完全一致 |
| P3_out_of_order | `META 303 163 6` | `META 303 163 6` | 完全一致 |
| P4_protected_only | `META 124 124 0` | `META 124 124 0` | 完全一致 |

`SEC` 计数与 `ENT` 归档条目清单也逐行 diff 一致（4/4 IDENTICAL）。

### 6.3 字节数第三方交叉核对（P1）

不看脚本，直接按「删除将被归档的行」重算文件大小，验证 kept=312 不是两个实现共同算错：

```
original bytes          : 686
kept bytes (按行号删除)  : 312
archived bytes          : 374
MATCH kept=312          : True
```

被归档的 9 行逐条列出核对无误（含 2 条续行、1 条 CRLF 行），Gotchas 分区两条（一条 2025 年、一条无日期）**未**出现在归档清单中。

### 6.4 真实 CLI 输出（P1，`--preview`）

```
[memory-loop] Preview (read-only): nothing is written to MEMORY.md or archive.md.
[memory-loop] MEMORY.md: 686 bytes | threshold: 900 bytes (source: schema /tmp/vt/prev/P1_mixed/.claude/memory/schema.yaml (compression.trigger_chars))
[memory-loop] Currently within threshold (76.2% used); compression is optional.
Decisions: 5 entries, keep 0 newest (keep_recent=0), archive 5:
  - 2024-01-05 | 采用 PostgreSQL 而非 MySQL | reason: JSONB
  - 2024-03-10 | 使用 Rust 重写解析器
  - undated decision with no date prefix
  - 2024-02-01 | 引入 Redis 缓存层
  - 2024-05-20 | 迁移到 monorepo
Completed: 4 entries, keep 2 newest (keep_recent=2), archive 2:
  - 2023-12-01 | bootstrap repo | outcome: done
  - 2024-04-02 | add CI | outcome: done
[memory-loop] Result: 7 entries archived, MEMORY.md 686 -> 312 bytes (-374).
[memory-loop] Apply with /memory-loop:compress (this preview changed nothing).
```

`686 -> 312 (-374)` 与 6.3 的独立重算完全吻合。超阈值场景（998/900）输出 `Currently over threshold by 98 bytes (110.9% used).`，与 Stop 提示口径一致。

### 6.5 归档规则专项断言

| 断言 | 证据 | 结果 |
|---|---|---|
| 只归档 Decisions / Completed | P1 中 Gotchas 两条（含 2025 年条目）从未出现在归档清单；P4 只有受保护分区 → `nothing would be archived` | PASS |
| 按条目日期判新旧（非文件位置） | P3 文件首条日期 2024-09-09、次条 2023-01-01，归档的是 2023-01-01 / 2024-05-05 / 无日期，保留两条 2024-09-09 | PASS |
| 无日期条目视为最旧 | P1 `keep_recent_decisions: 0` 下无日期条目被归档；P3 保留 2 条时无日期条目被归档 | PASS |
| 同日平局由位置靠后者获胜 | P3 两条 2024-09-09，保留的是位置靠后的那条 | PASS |
| `keep_recent_decisions: 0` | P1 输出 `keep 0 newest (keep_recent=0), archive 5` | PASS |
| 续行随所属条目一起归档 | P1 两条续行随条目归档，字节数已计入 -374 | PASS |
| CRLF 的 `\r` 计入字节 | 686 = 文件实际大小（`wc -c`），kept 计算含 `\r` | PASS |

### 6.6 随机对拍（fuzz）

80 组随机夹具（随机分区名含大小写变体、日期/无日期/嵌套/子标题、随机 CRLF 全替换、随机末尾换行、随机 keep 0–5）：

```
fuzz done, mismatches: 0 of 80
```

每组同时断言 `META total == 文件真实字节数`（80/80 通过）。

### 6.7 边界用例

| 用例 | 大小 | 结果 |
|---|---|---|
| 空文件（真实 CLI） | 0 B | `MEMORY.md: 0 bytes`，`nothing would be archived`，exit 0 | PASS |
| 全 CRLF 文件 | 75 B | `META 75 39 2`，与独立实现一致 | PASS |
| 末字节为 `\r` 无换行 | 51 B | `META 51 34 1`，一致 | PASS |
| 单行无结尾换行 | 32 B | `META 32 32 0`，一致 | PASS |
| 制表符分区头 / 制表符分隔条目 | 61 B | `##\tDecisions` 与 `-\t2024-01-01\t|` 均被正确识别 | PASS |
| 无任何 `##` 分区 | 48 B | 根级 bullet 不计入任何分区，不归档 | PASS |

---

## 七、零副作用验证（步骤 5）

| 用例 | 方法 | 实际结果 | 断言 |
|---|---|---|---|
| 7.1 MEMORY.md 不被改 | `sha256sum` 前后对比（P1 先后跑 `--preview` + `--status`） | 前后均为 `aa28d2965b4c95834879fcb9c9e4f2e02a3967257abd137ab9be0b4552ff6532` | PASS |
| 7.2 不生成 archive.md | `ls -la` 目录快照 diff | 无差异，未生成 `archive.md` | PASS |
| 7.3 只读文件系统下可运行 | `chmod 555 .claude/memory` 后执行 `--preview` | 正常输出，exit 0（未尝试任何写入） | PASS |
| 7.4 静态无写操作 | 检查 `>`/`>>`/`tee`/`sed -i`/`rm`/`mv`/`cp`/`touch`/`mkdir` | `memory-report.sh` 与 `check-compress.sh` 内无任何写操作，只有 `printf`/`echo` 到 stdout | PASS |
| 7.5 不污染被测仓库 | `git status --porcelain` | 空（worktree 内未被改动） | PASS |
| 7.6 预览分支不调写操作 | 读 `commands/compress.md` 第 8–22 行 | Mode 1 明确：不调用 `memory-compressor` agent、不写 `MEMORY.md`/`archive.md`/`schema.yaml`，只执行 `memory-report.sh --preview` | PASS |
| 7.7 status 超阈值给预览入口 | 读 `commands/status.md` 第 17 行 | 第 5 条要求超出阈值时补一行 `Preview what would be archived: /memory-loop:compress --preview` | PASS |
| 7.8 无 MEMORY.md 时的预览 | 空目录执行 `--preview` | `No MEMORY.md at …; nothing to preview.`，exit 0，不创建文件 | PASS |

---

## 八、回归验证（步骤 6）

| 用例 | 命令 | 实际结果 | 断言 |
|---|---|---|---|
| 8.1 schema.sh `--check` 正常 | `bash scripts/schema.sh --check`（模板 schema） | `schema check: OK (…)`，exit 0 | PASS |
| 8.2 `--check` 遇坏 schema | 同上，`trigger_chars: abc` | 输出 `ERROR …:11: expected an integer` + `1 error(s)`，仍 **exit 0**（不阻塞会话） | PASS |
| 8.3 `--get` 合法 | `--get compression.trigger_chars` / `keep_recent_decisions` / `hot_layer.sections[2].name` | `8000` / `5` / `Decisions`，exit 0 | PASS |
| 8.4 `--get` 字段缺失 | 无 `trigger_chars` 的 schema | 无输出，exit 1 | PASS |
| 8.5 `--get` 非法值 | `abc` / `0` | stderr 诊断 + exit 2 | PASS |
| 8.6 `--get` 不存在的 key | `compression.nope` | exit 1 | PASS |
| 8.7 session-start 初始化 | 空项目执行 `scripts/session-start.sh` | 生成 `MEMORY.md`（日期已替换）+ `schema.yaml`，正常注入内容，exit 0 | PASS |
| 8.8 session-start 幂等 | 二次执行 | 不覆盖已有文件，正常注入 | PASS |
| 8.9 session-start 遇坏 schema | 替换为非法 schema | 打印 ERROR 诊断但与 exit 0，不阻塞会话 | PASS |
| 8.10 无 yq 依赖 | `grep -rn -i yq scripts/ hooks/` | 仅 `schema.sh` 注释里出现「no yq / python」字样，无实际调用 | PASS |
| 8.11 无第二套 YAML 解析器 | 检查 `memory-report.sh` 访问 schema 的全部路径 | 只有 `ml_schema_get`（第 104、139 行），无自建 grep/sed/awk 取键逻辑 | PASS |
| 8.12 无新增外部依赖 | `grep -rnE '\b(jq|python3?|node|perl|ruby|curl|wget)\b' scripts/` | 无命中 | PASS |
| 8.13 bash 4+ 专属语法 | 扫描 `declare -A`/`mapfile`/`readarray`/`${v,,}`/`${v^^}`/`\|\&`/`&>>`/`[[ -v ]]`/`local -n`/`coproc`/`wait -n`/`;;&`/`EPOCHSECONDS` | 无命中 | PASS（静态） |
| 8.14 awk 可移植性 | 扫描 `gensub`/`asort`/`FPAT`/`strftime`/`systime`/`typeof` | 无命中，仅 POSIX 函数；本机 mawk 1.3.4 实测全通过 | PASS |
| 8.15 BSD `wc -c` 前导空格 | 代码审查 | `ml_report_bytes` 用 `tr -d '[:space:]'` 去空格，兼容 macOS 行为 | PASS |
| 8.16 旧版本回归（静默性） | 对比 `bb2fec5` 版 `check-compress.sh` | 旧版在「schema.yaml 完全缺失」时静默使用 8000，新版补上 note；低体积静默行为保持不变 | PASS（仅新增提示） |

关于 #3 回归：`scripts/schema.sh` 与 `main@bb2fec5` 的 blob 哈希完全相同（`810b3333…`），物理上不可能回归；上表 8.1–8.6 仍按 issue #3 的行为契约重新跑了一遍，退出码（0/1/2）与诊断格式均未变。

---

## 九、缺陷详情

### D1（低）`keep_recent_*` 回退提示被命令替换吞掉

**现象**：`--preview` 在 `keep_recent_decisions` / `keep_recent_completed` 缺失或非法时，静默使用默认 5/3，输出中看不到任何 note。

**最小复现**（`trigger_chars: 900`、`keep_recent_decisions: abc`、3 条决策条目）：

```
$ CLAUDE_PROJECT_DIR=/tmp/vt/badkeep bash scripts/memory-report.sh --preview
[memory-loop] Preview (read-only): nothing is written to MEMORY.md or archive.md.
[memory-loop] MEMORY.md: 69 bytes | threshold: 900 bytes (source: schema …)
Decisions: 3 entries, keep 3 newest (keep_recent=5), nothing to archive.     ← 没有任何 note
```

缺失字段同样静默（`Decisions: 1 entries, keep 1 newest (keep_recent=5)`，无 note）。

**根因**：`scripts/memory-report.sh` 第 357–358 行用命令替换调用：

```bash
keep_dec=$(ml_report_keep_recent "compression.keep_recent_decisions" "${ML_REPORT_DEFAULT_KEEP_DECISIONS}")
keep_comp=$(ml_report_keep_recent "compression.keep_recent_completed" "${ML_REPORT_DEFAULT_KEEP_COMPLETED}")
```

命令替换会开子 shell，`_ml_report_note_add` 只改到子 shell 的 `ML_THRESHOLD_NOTE` 副本。对照实验：

```
--- 直接调用（无命令替换）---
buffer=[schema.yaml has no usable compression.keep_recent_decisions; using the default of 5.]
--- 命令替换（脚本实际写法）---
returned=[5] buffer=[]        <-- note 丢失
```

这与第 131 行注释「Missing or invalid values fall back to $2 with a note, never silently.」自相矛盾。阈值方向（步骤 2）不受影响，因为 `ml_report_resolve_threshold` 是直接调用。

**影响面**：仅影响预览展示的信息完整性；归档条目集合仍按默认值计算，可能与用户配置意图不符（例如写成 `keep_recent_decisions: ten` 时会静默按 5 归档，归档条目偏多）。兜底：`session-start` 的 `ml_schema_check` 会对非法/缺失的 `keep_recent_*` 报 ERROR，问题仍可见。

**结论**：不阻塞本 issue 验收（验收项只要求阈值回退不静默，已满足），但属于新增代码中的真实缺陷，建议作为后续小修。

### D2（极低）README 示例百分比与实际输出不一致

`README.md` / `README_CN.md` 的 Stop 提示示例写：

```
MEMORY.md is 9123 bytes, 1123 over the 8000-byte threshold (114.1% used).
```

实测同一组数字（9123 / 8000）工具输出 `114.0% used`（`9123*100/8000 = 114.0375`）。仅示例数字笔误。

---

## 十、观察项（非缺陷）

| 编号 | 观察 | 说明 |
|---|---|---|
| O1 | `--status` 在**未**超阈值时也会打印一行 `Preview of a future compression: /memory-loop:compress --preview` | `commands/status.md` 只要求「超阈值时」补预览入口，脚本多给一行属额外提示，不违反契约 |
| O2 | `schema.yaml` 完全缺失时，Stop hook 每次都会打印一行 `⚠️ No schema …` | 属「回退不静默」的预期行为；正常安装流程下 `session-start` 会自动生成 schema.yaml，实际噪声很低 |
| O3 | `ml_report_scan` 若被传入 `final_nl=0` 且文件为空，会算出 `META -1` | 唯一调用方 `_ml_report_ends_with_newline` 对空文件返回「有换行」，CLI 路径不可达；空文件实测输出 `0 bytes`，属潜在健壮性问题 |

---

## 十一、遗留风险

| 编号 | 风险 | 说明与建议 |
|---|---|---|
| R1 | bash 3.2 兼容性**仅静态验证** | 容器内只有 bash 5.2.37，无 3.2 可执行，也未联网装旧版。已逐项扫描 bash 4+ 专属语法（8.13）未命中，但 macOS 自带 `/bin/bash 3.2` 的真实执行未复现。开发声称的 3.2 通过无法在本环境独立复现 |
| R2 | `--preview` 与真实压缩代理的一致性未做运行时比对 | 预览是「只读的契约参考」，实际压缩由 `memory-compressor` agent 执行。两者的规则已写进 `agents/memory-compressor.md` 并声明「以压缩结果为准」，但需要 Claude Code + 模型才能跑真实压缩，本次未覆盖 |
| R3 | awk 实现差异 | 本次仅验证 mawk 1.3.4；BSD awk（macOS）与 busybox awk 未实测。代码只用 POSIX 函数（`match`/`RSTART`/`RLENGTH`/`substr`/`tolower`），风险较低但仍属未覆盖面 |
| R4 | D1 导致的静默多归档 | 用户在 `keep_recent_*` 上写错值时预览无提示，可能多归档；`session-start` 的 schema 检查可兜底暴露 |
| R5 | 夹具与真实项目的格式差异 | 夹具按 `templates/MEMORY.md.tpl` 的分区/条目格式构造；若真实项目里出现非标准条目（如缩进 bullet、表格行），预览将其视为续行或非条目——这与压缩代理的规则一致，但真实世界格式多样性未穷举 |

---

## 十二、复跑方式

验证全程只读，夹具位于 `/tmp/vt`，被测代码以 worktree 方式检出在 `/tmp/vf-i2`（不污染 `main` 工作区）。核心命令：

```bash
# 检出待验证提交（不切主工作区）
git -C <repo> worktree add -b verify/issue-2 /tmp/vf-i2 e9da6f9

# 范围核对
git -C /tmp/vf-i2 diff --name-status bb2fec5 e9da6f9
git -C /tmp/vf-i2 rev-parse bb2fec5:scripts/schema.sh e9da6f9:scripts/schema.sh
for f in /tmp/vf-i2/scripts/*.sh; do bash -n "$f"; done

# 阈值来源 / Stop 提示 / 预览
CLAUDE_PROJECT_DIR=<夹具> MEMORY_LOOP_TRIGGER_CHARS=900 bash /tmp/vf-i2/scripts/check-compress.sh
CLAUDE_PROJECT_DIR=<夹具> bash /tmp/vf-i2/scripts/memory-report.sh --status
CLAUDE_PROJECT_DIR=<夹具> bash /tmp/vf-i2/scripts/memory-report.sh --preview

# 预览准确性与独立实现对拍
python3 /tmp/vt/ref_scan.py <夹具>/MEMORY.md <keep_dec> <keep_comp>
bash /tmp/vt/scan.sh <夹具>/MEMORY.md <keep_dec> <keep_comp> <final_nl>

# 零副作用
sha256sum <夹具>/MEMORY.md   # 执行 --preview 前后对比

# 回归
bash /tmp/vf-i2/scripts/schema.sh --check
bash /tmp/vf-i2/scripts/schema.sh --get compression.trigger_chars
CLAUDE_PROJECT_DIR=<空目录> CLAUDE_PLUGIN_ROOT=/tmp/vf-i2 bash /tmp/vf-i2/scripts/session-start.sh
```

若需在其它环境复跑，请留意 bash 版本与 awk 实现（本报告 R1/R3 所述）。

---

## 十三、签署

- 验证者：测试工程师（nightshift 团队）
- 验证性质：独立只读验证，未修改任何业务代码，未提交、未推送
- 结论：**通过**，附 D1（低）、D2（极低）两个非阻塞问题
