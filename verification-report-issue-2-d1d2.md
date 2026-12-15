# memory-loop issue #2 复验报告（D1/D2 修复 + 回归）

- 仓库：`yucai0302/memory-loop`
- Issue：[#2 记忆压缩触发条件不透明，缺乏预览与手动阈值配置](https://github.com/yucai0302/memory-loop/issues/2)
- 基线：`main@bb2fec5`
- 被测分支：`feat/issue-2-compression-preview`
- 被测提交：`dc4b5a7`（父提交 `e9da6f9`，`e9da6f9` 的父提交为 `bb2fec5`）
- 复验方式：只读验证，未修改业务代码、未提交、未推送
- **结论：通过。D1、D2 均已修复；上一轮关键用例全部通过；未发现新增回归。**

---

## 1. 验证环境

| 项 | 值 |
|---|---|
| 内核 / 平台 | `Linux 6.18.5 x86_64` |
| Shell | `GNU bash 5.2.37(1)-release` |
| awk | `mawk 1.3.4 20250131` |
| git | `2.47.3` |
| Python（仅测试侧 oracle，不参与被测代码） | `3.13.5` |

说明：被测脚本为纯标准库 bash/awk，无第三方依赖；Python 只在测试侧用于独立复算归档集合与字节数，不进入仓库。

---

## 2. 第 1 步：基线与改动范围确认

### 命令与输出

```console
$ git rev-parse HEAD
dc4b5a78c7673b72a9475000ab631c94ce9e242b

$ git log --format='%H parent=%P %s' -3
dc4b5a78c7673b72a9475000ab631c94ce9e242b parent=e9da6f91229a6c4d9cc27f1dd0932614f2c6d736 fix(report): surface keep_recent fallback notes and fix the documented percent (#2)
e9da6f91229a6c4d9cc27f1dd0932614f2c6d736 parent=bb2fec550284d030f1e64c60d7e7b11f317d4800 feat(compress): add read-only --preview and surface the threshold source (#2)
bb2fec550284d030f1e64c60d7e7b11f317d4800 parent= Merge pull request #4 from yucai0302/fix/issue-3-schema-validation

$ git diff --name-status e9da6f9 dc4b5a7
M	README.md
M	README_CN.md
M	scripts/memory-report.sh

$ git diff --name-status bb2fec5 dc4b5a7
M	README.md
M	README_CN.md
M	agents/memory-compressor.md
M	commands/compress.md
M	commands/status.md
M	scripts/check-compress.sh
A	scripts/memory-report.sh
```

分支相对 `main@bb2fec5` 共 **7 个文件**，与约定一致；修复提交 `dc4b5a7` 相对 `e9da6f9` **仅改** `scripts/memory-report.sh`、`README.md`、`README_CN.md`。

### `scripts/schema.sh` 零改动

```console
$ git diff --name-status bb2fec5 dc4b5a7 -- scripts/schema.sh
（无输出）

$ git show bb2fec5:scripts/schema.sh | sha256sum
ee0fd1652a375e420ca8edd9c642e2280767756dcb74292992880b02905cbd37  -
$ git show dc4b5a7:scripts/schema.sh | sha256sum
ee0fd1652a375e420ca8edd9c642e2280767756dcb74292992880b02905cbd37  -
```

`schema.sh` 内容哈希一致（`e9da6f9` 亦相同），契约文件未被修复触碰。

### 调用点检查（确认 D1 根因已消除）

```console
$ grep -rn 'ml_report_keep_recent' --include='*.sh' .
./scripts/memory-report.sh:134:ml_report_keep_recent() {
./scripts/memory-report.sh:323:  ml_report_keep_recent "compression.keep_recent_decisions" "${ML_REPORT_DEFAULT_KEEP_DECISIONS}"
./scripts/memory-report.sh:324:  ml_report_keep_recent "compression.keep_recent_completed" "${ML_REPORT_DEFAULT_KEEP_COMPLETED}"
./scripts/memory-report.sh:360:  ml_report_keep_recent "compression.keep_recent_decisions" "${ML_REPORT_DEFAULT_KEEP_DECISIONS}"
./scripts/memory-report.sh:362:  ml_report_keep_recent "compression.keep_recent_completed" "${ML_REPORT_DEFAULT_KEEP_COMPLETED}"
```

4 处调用均为直接调用（不再有 `$(...)` 命令替换），值经全局 `ML_KEEP_RECENT` 传出；`--status` 新增两次调用（L323-324）使 note 在 status 也可见。

**第 1 步：通过。**

---

## 3. 第 2 步：D1 复验（keep_recent 回退 note 在 --preview 与 --status 均可见）

### 3.1 夹具

`CLAUDE_PROJECT_DIR` 指向 `/tmp` 下临时项目目录，`MEMORY.md` 含 7 条 Decisions、4 条 Completed；5 组 schema 配置：

| 用例 | `keep_recent_decisions` | `keep_recent_completed` |
|---|---|---|
| `invalid-decisions` | `abc` | `3` |
| `missing-decisions` | 整行缺失 | `3` |
| `invalid-completed` | `5` | `xyz` |
| `missing-completed` | `5` | 整行缺失 |
| `legal` | `2` | `1` |

### 3.2 `--preview` 实际输出（非法/缺失 4 组 note 可见，合法组无 note）

```console
$ env -u MEMORY_LOOP_TRIGGER_CHARS CLAUDE_PROJECT_DIR=/tmp/ml-verify/d1/invalid-decisions \
    bash scripts/memory-report.sh --preview
[memory-loop] note: schema.yaml has no usable compression.keep_recent_decisions; using the default of 5.
[memory-loop] Preview (read-only): nothing is written to MEMORY.md or archive.md.
[memory-loop] MEMORY.md: 338 bytes | threshold: 8000 bytes (source: schema /tmp/ml-verify/d1/invalid-decisions/.claude/memory/schema.yaml (compression.trigger_chars))
[memory-loop] Currently within threshold (4.2% used); compression is optional.
Decisions: 7 entries, keep 5 newest (keep_recent=5), archive 2:
  - 2026-11-01 | decision one
  - 2026-11-02 | decision two
Completed: 4 entries, keep 3 newest (keep_recent=3), archive 1:
  - 2026-11-01 | task one
[memory-loop] Result: 3 entries archived, MEMORY.md 338 -> 258 bytes (-80).
[memory-loop] Apply with /memory-loop:compress (this preview changed nothing).
```

```console
$ env -u MEMORY_LOOP_TRIGGER_CHARS CLAUDE_PROJECT_DIR=/tmp/ml-verify/d1/legal \
    bash scripts/memory-report.sh --preview
[memory-loop] Preview (read-only): nothing is written to MEMORY.md or archive.md.
[memory-loop] MEMORY.md: 338 bytes | threshold: 8000 bytes (source: schema /tmp/ml-verify/d1/legal/.claude/memory/schema.yaml (compression.trigger_chars))
[memory-loop] Currently within threshold (4.2% used); compression is optional.
Decisions: 7 entries, keep 2 newest (keep_recent=2), archive 5:
  ...
Completed: 4 entries, keep 1 newest (keep_recent=1), archive 3:
  ...
[memory-loop] Result: 8 entries archived, MEMORY.md 338 -> 120 bytes (-218).
```

### 3.3 `--status` 实际输出（note 同样可见）

```console
$ env -u MEMORY_LOOP_TRIGGER_CHARS CLAUDE_PROJECT_DIR=/tmp/ml-verify/d1/invalid-decisions \
    bash scripts/memory-report.sh --status
[memory-loop] note: schema.yaml has no usable compression.keep_recent_decisions; using the default of 5.
[memory-loop] MEMORY.md: 338 bytes
[memory-loop] Compression threshold: 8000 bytes (source: schema /tmp/ml-verify/d1/invalid-decisions/.claude/memory/schema.yaml (compression.trigger_chars))
[memory-loop] Within threshold: 7662 bytes left (4.2% of the threshold used).
[memory-loop] Preview of a future compression: /memory-loop:compress --preview

$ env -u MEMORY_LOOP_TRIGGER_CHARS CLAUDE_PROJECT_DIR=/tmp/ml-verify/d1/legal \
    bash scripts/memory-report.sh --status
[memory-loop] MEMORY.md: 338 bytes
[memory-loop] Compression threshold: 8000 bytes (source: schema /tmp/ml-verify/d1/legal/.claude/memory/schema.yaml (compression.trigger_chars))
[memory-loop] Within threshold: 7662 bytes left (4.2% of the threshold used).
[memory-loop] Preview of a future compression: /memory-loop:compress --preview
```

### 3.4 断言汇总

| 用例 | `--preview` note | `--status` note | note 文本 | 生效 keep 值（preview 回显） |
|---|---|---|---|---|
| invalid-decisions | 有 | 有 | `...keep_recent_decisions; using the default of 5.` | 5 / 3 |
| missing-decisions | 有 | 有 | `...keep_recent_decisions; using the default of 5.` | 5 / 3 |
| invalid-completed | 有 | 有 | `...keep_recent_completed; using the default of 3.` | 5 / 3 |
| missing-completed | 有 | 有 | `...keep_recent_completed; using the default of 3.` | 5 / 3 |
| legal | 无 | 无 | — | 2 / 1 |

附加：阈值与两个 keep 同时非法时，note 不互相覆盖（4 条 note 全部输出）：

```console
[memory-loop] note: /tmp/ml-verify/d1-combined/.claude/memory/schema.yaml:9: ERROR compression.trigger_chars: expected an integer, got "8k"
[memory-loop] note: Fix the schema; using the default threshold of 8000.
[memory-loop] note: schema.yaml has no usable compression.keep_recent_decisions; using the default of 5.
[memory-loop] note: schema.yaml has no usable compression.keep_recent_completed; using the default of 3.
```

**D1：通过。**（`--preview` 与 `--status` 均可见回退 note；合法配置不产生噪音；全局变量改造未破坏 keep 值的实际生效。）

---

## 4. 第 3 步：D2 复验（9123 字节 / 8000 阈值 → 114.0%）

### 4.1 夹具

`/tmp/ml-verify/d2/.claude/memory/MEMORY.md` 精确 9123 字节（`python3` 按目标字节数生成，含 Decisions/Completed 正常条目），`schema.yaml` 中 `compression.trigger_chars: 8000`。

```console
$ wc -c < /tmp/ml-verify/d2/.claude/memory/MEMORY.md
9123
```

### 4.2 工具实际输出

```console
$ env -u MEMORY_LOOP_TRIGGER_CHARS CLAUDE_PROJECT_DIR=/tmp/ml-verify/d2 \
    bash scripts/memory-report.sh --status
[memory-loop] MEMORY.md: 9123 bytes
[memory-loop] Compression threshold: 8000 bytes (source: schema /tmp/ml-verify/d2/.claude/memory/schema.yaml (compression.trigger_chars))
[memory-loop] Over threshold by 1123 bytes (114.0% of the threshold used).
[memory-loop] Preview what would be archived: /memory-loop:compress --preview

$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/d2 MEMORY_LOOP_TRIGGER_CHARS=8000 \
    bash scripts/memory-report.sh --preview | head -5
[memory-loop] Preview (read-only): nothing is written to MEMORY.md or archive.md.
[memory-loop] MEMORY.md: 9123 bytes | threshold: 8000 bytes (source: env MEMORY_LOOP_TRIGGER_CHARS)
[memory-loop] Currently over threshold by 1123 bytes (114.0% used).
...

$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/d2 bash scripts/check-compress.sh

[memory-loop] ⚠️  MEMORY.md is 9123 bytes, 1123 over the 8000-byte threshold (114.0% used).
[memory-loop]    Threshold source: schema /tmp/ml-verify/d2/.claude/memory/schema.yaml (compression.trigger_chars).
[memory-loop]    Preview what would be archived: /memory-loop:compress --preview
[memory-loop]    Archive older entries: /memory-loop:compress
```

### 4.3 与 README 示例逐字比对

```console
$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/d2 bash scripts/check-compress.sh | sed -n '2p' > /tmp/ml-verify/d2/hook-line.txt
$ sed -n '238p' README.md > /tmp/ml-verify/d2/readme-line.txt
$ diff /tmp/ml-verify/d2/hook-line.txt /tmp/ml-verify/d2/readme-line.txt && echo 'README.md 与 Stop 实测行完全一致'
README.md 与 Stop 实测行完全一致

$ sed -n '243p' README_CN.md > /tmp/ml-verify/d2/readme-cn-line.txt
$ diff /tmp/ml-verify/d2/readme-line.txt /tmp/ml-verify/d2/readme-cn-line.txt && echo 'README.md 与 README_CN.md 示例行完全一致'
README.md 与 README_CN.md 示例行完全一致

$ grep -n '9123 bytes, 1123 over' README.md README_CN.md
README.md:238:[memory-loop] ⚠️  MEMORY.md is 9123 bytes, 1123 over the 8000-byte threshold (114.0% used).
README_CN.md:243:[memory-loop] ⚠️  MEMORY.md is 9123 bytes, 1123 over the 8000-byte threshold (114.0% used).
```

百分比换算核对：`9123 × 100 / 8000 = 114.0375`，`%.1f` → `114.0`（旧文档写 `114.1` 属文档错误；`ml_report_percent` 未被本次修复改动，工具侧一直输出 `114.0`）。全仓（源码与文档，本报告除外）仅这两处示例行涉及该百分比，均已更新，无 `114.1` 残留。

**D2：通过。**

---

## 5. 第 4 步：上一轮关键用例回归

### 5.1 阈值来源（env > schema > default）12 条路径

覆盖合法/非法 env、env 优先、env 回退 schema、无 schema、缺键、非法值（`8k`）、零值（`0`）等 12 条路径，共 28 条断言，全部 PASS。

| # | 用例 | 期望 | 结果 |
|---|---|---|---|
| 1 | env 有效、无 schema | `source: env ...`，阈值 500 | PASS |
| 2 | env 有效 + schema 900 | env 优先，阈值 500 | PASS |
| 3 | env `8k` + 无 schema | 忽略 note + 无 schema note + `default 8000` | PASS |
| 4 | env `0` + 无 schema | `must be greater than 0` note + default | PASS |
| 5 | env `8k` + schema 900 | 忽略 note + 回退 schema 900 | PASS |
| 6 | env `0` + schema 900 | 忽略 note + 回退 schema | PASS |
| 7 | env `-5` + schema 900 | 忽略 note + 回退 schema | PASS |
| 8 | 仅 schema 900 | `source: schema`，且无 note | PASS |
| 9 | 无 schema 文件 | 无 schema note + `default 8000` | PASS |
| 10 | schema 缺 `trigger_chars` | 缺键 note + `default 8000` | PASS |
| 11 | schema `trigger_chars: 8k` | 诊断 + `Fix the schema...` + default | PASS |
| 12 | schema `trigger_chars: 0` | `must be greater than 0` + default | PASS |

代表性原始输出：

```console
$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/th/env-only MEMORY_LOOP_TRIGGER_CHARS=500 \
    bash scripts/memory-report.sh --status
[memory-loop] MEMORY.md: 116 bytes
[memory-loop] Compression threshold: 500 bytes (source: env MEMORY_LOOP_TRIGGER_CHARS)
[memory-loop] Within threshold: 384 bytes left (23.2% of the threshold used).

$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/th/env-bad-schema MEMORY_LOOP_TRIGGER_CHARS=8k \
    bash scripts/memory-report.sh --status
[memory-loop] note: Ignoring MEMORY_LOOP_TRIGGER_CHARS='8k' (expected a positive integer).
[memory-loop] MEMORY.md: 116 bytes
[memory-loop] Compression threshold: 900 bytes (source: schema /tmp/ml-verify/th/env-bad-schema/.claude/memory/schema.yaml (compression.trigger_chars))
...

$ env -u MEMORY_LOOP_TRIGGER_CHARS CLAUDE_PROJECT_DIR=/tmp/ml-verify/th/schema-bad-trigger \
    bash scripts/memory-report.sh --status
[memory-loop] note: /tmp/ml-verify/th/schema-bad-trigger/.claude/memory/schema.yaml:8: ERROR compression.trigger_chars: expected an integer, got "8k"
[memory-loop] note: Fix the schema; using the default threshold of 8000.
[memory-loop] MEMORY.md: 116 bytes
[memory-loop] Compression threshold: 8000 bytes (source: default 8000)
...
```

**结果：28/28 PASS，与上一轮一致。**

### 5.2 Stop Hook 提示（998 / 900 逐字一致；未超阈值静默）

夹具：`MEMORY.md` 998 字节，`schema.yaml` `trigger_chars: 900`。用期望文本文件做 `diff`，逐字一致（含空行、`⚠️` 后双空格、4 行结构）。

```console
$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/stop/over bash scripts/check-compress.sh

[memory-loop] ⚠️  MEMORY.md is 998 bytes, 98 over the 900-byte threshold (110.9% used).
[memory-loop]    Threshold source: schema /tmp/ml-verify/stop/over/.claude/memory/schema.yaml (compression.trigger_chars).
[memory-loop]    Preview what would be archived: /memory-loop:compress --preview
[memory-loop]    Archive older entries: /memory-loop:compress

$ diff /tmp/ml-verify/stop/over.expected /tmp/ml-verify/stop/over.out && echo PASS
PASS Stop 998/900 输出与期望逐字一致
```

未超阈值（800 字节 / 900）：

```console
$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/stop/under bash scripts/check-compress.sh
[exit=0] stdout+stderr bytes=0
PASS 未超阈值静默（0 字节输出）
```

schema 非法时提示不静默且不误报（998 字节 < 回退阈值 8000，只出 note、不出警告）：

```console
[memory-loop] ⚠️  /tmp/ml-verify/stop/bad/.claude/memory/schema.yaml:8: ERROR compression.trigger_chars: expected an integer, got "8k"
[memory-loop] ⚠️  Fix the schema; using the default threshold of 8000.
```

### 5.3 预览准确性（LF / CRLF / 中文 / 无日期 / 续行 / keep=0 / keep>总数）

用独立 Python oracle（复算「按日期取最新 N 条、无日期最旧、同日期后者更新、续行随条目整块归档」规则）与 `--preview` 输出逐项比对：总字节、各节 total/keep/removed、归档条目顺序、归档后字节、keep 回显、退出码。**7 个边界用例共 63 条断言全部 PASS。**

| 用例 | keep(dec/comp) | 预览结果（total/keep/removed） | 字节变化 | 结果 |
|---|---|---|---|---|
| LF（日期乱序） | 3 / 1 | 6/3/3、3/1/2 | 199 → 109 (-90) | PASS |
| CRLF | 3 / 1 | 6/3/3、3/1/2 | 213 → 118 (-95) | PASS |
| 中文（UTF-8） | 2 / 2 | 3/2/1、2/2/0 | 283 → 229 (-54) | PASS |
| 无日期条目 | 2 / 1 | 4/2/2、2/1/1 | 172 → 113 (-59) | PASS |
| 续行 | 1 / 1 | 3/1/2、1/1/0 | 220 → 91 (-129) | PASS |
| keep=0 | 0 / 0 | 3/0/3、2/0/2 | 127 → 37 (-90) | PASS |
| keep>总数 | 99 / 99 | 2/2/0、1/1/0（nothing to archive） | 91 不变 | PASS |

补充随机回归：80 组随机数据集（随机日期/无日期/续行/LF 或 CRLF/keep 0~6），同一 oracle 校验，**80/80 PASS**。

CRLF 用例原始输出（字节数含 `\r`，与 `wc -c` 语义一致）：

```console
$ CLAUDE_PROJECT_DIR=/tmp/ml-verify/prev/crlf bash scripts/memory-report.sh --preview
[memory-loop] MEMORY.md: 213 bytes | threshold: 8000 bytes (source: schema ...)
Decisions: 6 entries, keep 3 newest (keep_recent=3), archive 3:
  - 2026-11-01 | d1
  - 2026-11-03 | d3
  - 2026-11-02 | d2
Completed: 3 entries, keep 1 newest (keep_recent=1), archive 2:
  - 2026-11-01 | c1
  - 2026-11-02 | c2
[memory-loop] Result: 5 entries archived, MEMORY.md 213 -> 118 bytes (-95).
```

**结论：预览逻辑与上一轮一致，全局 keep 变量改造未影响扫描/归档结果。**

### 5.4 零副作用

对 D1/D2/阈值/Stop/预览/随机共 **108 个夹具目录**，在依次执行 `--status`、`--preview`、Stop Hook 前后做「文件清单 + sha256」快照比对：

```console
零副作用检查目录数: PASS=108 FAIL=0
```

未新增/修改/删除任何文件（未生成 `archive.md`，`MEMORY.md` 与 `schema.yaml` 哈希不变）。该步骤执行时点仓库工作区保持干净（其后仅新增本未跟踪报告文件）：

```console
$ git status --short
（无输出）
$ git symbolic-ref -q HEAD
refs/heads/verify/issue-2-d1d2
$ git rev-parse HEAD
dc4b5a78c7673b72a9475000ab631c94ce9e242b
```

### 5.5 `schema.sh --check/--get` 行为

10 条断言全部 PASS：

| 命令 | 期望 | 结果 |
|---|---|---|
| `--check` 合法 schema | `schema check: OK`，exit 0 | PASS |
| `--get compression.trigger_chars` | 输出 `8000`，exit 0 | PASS |
| `--get compression.keep_recent_decisions` | 输出 `5`，exit 0 | PASS |
| `--get` 缺失键 | 无输出，exit 1 | PASS |
| `--get` 非法 keep（`abc`） | stderr 诊断，exit 2 | PASS |
| `--check` 非法 keep | `1 error(s), 0 warning(s)`，exit 0 | PASS |
| `--check` 文件不存在 | `file not found`，exit 0 | PASS |
| `--get` 缺参数 | usage，exit 2 | PASS |
| `--check` 未知键 | 仅 `WARN ... unknown key`，exit 0 | PASS |
| `--get` 非法 trigger（`8k`） | stderr 诊断，exit 2 | PASS |

### 5.6 语法检查

```console
$ for s in scripts/memory-report.sh scripts/schema.sh scripts/check-compress.sh scripts/session-start.sh; do bash -n "$s"; done
PASS bash -n scripts/memory-report.sh
PASS bash -n scripts/schema.sh
PASS bash -n scripts/check-compress.sh
PASS bash -n scripts/session-start.sh
```

---

## 6. 结论

| 验收项 | 结果 |
|---|---|
| D1（keep_recent 回退 note 在 `--preview` 与 `--status` 均可见，合法配置无 note） | **通过** |
| D2（9123/8000 输出 `114.0% used`，README.md / README_CN.md 一致） | **通过** |
| 上一轮关键用例（阈值 12 路径、Stop 998/900、预览 7 边界 + 80 随机、零副作用、schema.sh、bash -n） | **全部通过** |
| 新增回归 | **无** |
| 验证过程改代码 / 推送 | **无**（工作区仅新增本报告文件，未跟踪、未提交） |

---

## 7. 遗留风险与观察项（均不阻断验收）

1. **平台覆盖有限**：仅在 Linux（内核 6.18.5）+ GNU bash 5.2.37 + mawk 1.3.4 实测；macOS 默认的 bash 3.2 与 BSD awk 无法在本环境独立复现。脚本使用 `local`、`<<<`、`case`、POSIX awk，未见 bash 4+ 专属语法；但 `printf "%.1f"` 的舍入在极端 `.x5` 边界上各 awk 实现可能有差异（本例 `114.0375` 不属边界，风险低）。
2. **note 文案分支可达性（既有实现，非本次回归）**：`ml_report_keep_recent` 中 `not an integer ("...")` 分支实际较难触发——`ml_schema_get` 对非整数 `keep_recent_*` 直接以 exit 2 返回，因此用户看到的是通用文案 `schema.yaml has no usable ...`。两种文案都包含 `using the default of N`，满足 issue 对「回退不静默」的要求，仅提示精细度略低。
3. **`--status` 中的 keep note 仅为提示**：status 不展示 keep 值与归档数量（预览才展示），因此当 schema 中 keep 配置异常时，status 会提示回退，但不呈现影响面；属当前设计取舍。
4. **README preview 示例的条目级数字**（`10 entries archived, 9123 -> 7010`）是该段固定示意数据，本轮只按任务要求校验了 `114.0%` 与 Stop 提示行一致性；预览真实数值准确性由 5.3 的 oracle 比对覆盖，不受影响。
5. **验证脚本位置**：夹具与测试脚本位于 `/tmp/ml-verify/`（仓库外，临时目录），未写入仓库；报告内已给出可复制的等价命令。

---

## 8. 复现方式

```bash
# 0) 获取分支（只读）
git fetch origin feat/issue-2-compression-preview
git checkout -b verify/issue-2-d1d2 origin/feat/issue-2-compression-preview

# 1) D1：构造 keep_recent 非法/缺失/合法配置，分别跑两种模式
#    夹具 schema.yaml 片段（其余字段按模板补全 hot_layer 与 trigger_chars）：
#      compression:
#        trigger_chars: 8000
#        keep_recent_decisions: abc      # 或删除该行 / 改为 2
#        keep_recent_completed: 3        # 或改为 xyz / 删除 / 改为 1
CLAUDE_PROJECT_DIR=<fixture> bash scripts/memory-report.sh --preview
CLAUDE_PROJECT_DIR=<fixture> bash scripts/memory-report.sh --status

# 2) D2：9123 字节 MEMORY.md + 8000 阈值
CLAUDE_PROJECT_DIR=<fixture-9123> bash scripts/memory-report.sh --status
CLAUDE_PROJECT_DIR=<fixture-9123> bash scripts/memory-report.sh --preview
CLAUDE_PROJECT_DIR=<fixture-9123> bash scripts/check-compress.sh

# 3) Stop 逐字比对
CLAUDE_PROJECT_DIR=<fixture-998-900> bash scripts/check-compress.sh | sed -n '2p' | diff - <(sed -n '238p' README.md)

# 4) 预览准确性 / 阈值来源 / 零副作用 / schema.sh / bash -n
#    见本报告 5.1~5.6；随机回归使用独立 Python oracle 与临时夹具。
```

> 说明：本报告为验证产物，保存于仓库工作区根目录但**未加入版本控制、未提交、未推送**；被测代码零改动。
