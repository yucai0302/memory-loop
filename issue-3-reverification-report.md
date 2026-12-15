# memory-loop issue #3 复验报告（R1 / R2 / R3 + 全量回归）

- Issue：https://github.com/yucai0302/memory-loop/issues/3 「schema.yaml 自定义配置缺少加载时校验与友好错误提示」
- 复验对象：`yucai0302/memory-loop`，分支 `fix/issue-3-schema-validation`，提交 `c124009`（父提交 `9e96990`）
- 基线：`main` @ `4ac0d23`
- 性质：只读复验。未修改任何业务代码、未提交、未推送。
- **结论：通过。** R1 / R2 / R3 三项误报全部消除；上一轮 15 + 14 + 7 用例全部通过；修复前后逐夹具诊断对比显示零新增误报、无过度抑制；`--check` 仍恒 exit 0。仅剩环境覆盖缺口（BSD awk / macOS 未实测）与 3 项非阻塞观察（O1–O3），见第 11 节。

---

## 0. 环境与复验方式

| 项 | 值 |
| --- | --- |
| OS / Shell | Linux，GNU bash 5.2.37(1)-release |
| awk | `mawk 1.3.4 20250131`（`/usr/bin/nawk` 同样指向 mawk，无 gawk、无 BSD awk） |
| Python | 3.13.5（仅用于生成夹具） |
| YAML 预言机 | PyYAML 6.0.3，仅安装到 `/tmp/pylibs`，未进入仓库、未进入运行时依赖 |
| yq | 未安装（按要求用「PATH 中移除」与「伪造坏 yq」两态模拟） |
| 被测副本 | `git clone -b fix/issue-3-schema-validation` → `/tmp/mlverify`（HEAD = `c124009`，工作树干净） |
| 夹具 | `/tmp/mlv2/fx`、`/tmp/mlv2/x`、`/tmp/mlv2/proj`、`/tmp/mlv2/e`（全部在仓库外） |
| 复验脚本 | `/tmp/mlv2/run.sh`（主回归，145 条断言）、`/tmp/mlv2/extra.sh`（额外探针，23 条断言） |

说明：上一轮的测试夹具/脚本并未留在本环境的仓库中，因此本轮按上一轮报告的用例语义**重建**了 15 + 14 + 7 三组用例；同时额外做了一项更强的证据——把 `9e96990` 版本脚本与 `c124009` 版本脚本对同一批夹具的诊断输出**逐字节对比**（第 8 节），直接证明「哪些行为变了、其余完全没变」。

---

## 1. 版本与改动范围核对

```console
$ git -C /tmp/mlverify rev-parse HEAD
c124009b85eeb441d5516f003d7ad09e1c2b8082
$ git rev-parse c124009^
9e96990a19da0e565b8b8494a54baf73e6ae2bec
$ git diff --name-status 9e96990 c124009
M       scripts/schema.sh
$ git diff --shortstat 9e96990 c124009
 1 file changed, 92 insertions(+), 6 deletions(-)
$ git diff --name-status origin/main HEAD
M       README.md
M       README_CN.md
M       scripts/check-compress.sh
A       scripts/schema.sh
M       scripts/session-start.sh
$ git diff --shortstat origin/main HEAD
 5 files changed, 654 insertions(+), 15 deletions(-)
$ git diff --quiet origin/main HEAD -- hooks/ && echo "hooks/ unchanged"
hooks/ unchanged
```

| 用例 | 断言 | 实际 | 结果 |
| --- | --- | --- | --- |
| A1 | HEAD = `c124009` | `c124009b85eeb441d5516f003d7ad09e1c2b8082` | 通过 |
| A2 | 修复提交父节点 = `9e96990` | `9e96990a19...` | 通过 |
| A3 | 修复提交相对 `9e96990` 仅改 `scripts/schema.sh` | 仅 1 个文件，+92/−6 | 通过 |
| A4 | 分支相对 `main` 仍为约定的 5 个文件 | README.md、README_CN.md、check-compress.sh、schema.sh（新增）、session-start.sh | 通过 |
| A5 | `hooks/` 等协议文件未被改动 | 无差异 | 通过 |
| A6 | 3 个脚本 `bash -n` 通过 | 全部 OK | 通过 |

---

## 2. R1 复验：与父键同缩进的合法序列（indentless sequence）

夹具 `r1_aligned.yaml`（`sections:` 下 `- name` 与其同缩进，5 个 section；PyYAML 判定为合法 YAML，见 X8）：

```yaml
hot_layer:
  sections:
  - name: "Project Context"
    description: "Project type, core tech stack, architecture overview."
    max_items: 1
    format: "prose"
  - name: "Active Goals"
    ...
  - name: "Completed"
    ...
```

```console
$ bash scripts/schema.sh --check /tmp/mlv2/fx/r1_aligned.yaml
[memory-loop] schema check: OK (/tmp/mlv2/fx/r1_aligned.yaml)
exit=0

$ bash scripts/schema.sh --get 'hot_layer.sections[4].name' /tmp/mlv2/fx/r1_aligned.yaml
Completed
exit=0
$ bash scripts/schema.sh --get 'hot_layer.sections[0].name' /tmp/mlv2/fx/r1_aligned.yaml
Project Context
exit=0
$ bash scripts/schema.sh --get 'hot_layer.sections[4].format' /tmp/mlv2/fx/r1_aligned.yaml
- YYYY-MM-DD | task | outcome
exit=0
$ bash scripts/schema.sh --get compression.trigger_chars /tmp/mlv2/fx/r1_aligned.yaml
8000
exit=0
```

修复前同一夹具（`9e96990`）：

```console
[memory-loop] r1_aligned.yaml:5: ERROR hot_layer.sections: must contain at least one section
[memory-loop] r1_aligned.yaml:6: WARN hot_layer[0]: unknown key
[memory-loop] r1_aligned.yaml:10: WARN hot_layer[1]: unknown key
[memory-loop] r1_aligned.yaml:14: WARN hot_layer[2]: unknown key
[memory-loop] r1_aligned.yaml:18: WARN hot_layer[3]: unknown key
[memory-loop] r1_aligned.yaml:22: WARN hot_layer[4]: unknown key
[memory-loop] schema check: 1 error(s), 5 warning(s)
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| R1.1 | `--check` exit 0 | 通过 |
| R1.2 | 输出 `schema check: OK` | 通过 |
| R1.3 | 无 `ERROR` | 通过（此前 1 条） |
| R1.4 | 无 `unknown key` 误报 | 通过（此前 5 条） |
| R1.5 | 无 "must contain at least one section" | 通过（此前 1 条） |
| R1.6–R1.8 | `sections[4].name`=`Completed`、`sections[0].name`=`Project Context`、`sections[4].format` 完整取值 | 通过 |
| R1.9 | `compression.trigger_chars` = `8000` | 通过 |

端到端（X6）：把该夹具作为项目 `schema.yaml` 运行真实钩子，会话注入无任何 ERROR/WARN，`check-compress.sh` 正确读到阈值 8000（9005 字节 → 体积告警）。R1 的「用户一旦用格式化工具整理 schema 就每次会话看到误报」影响已消除。

---

## 3. R2 复验：Tab 缩进的字段路径与级联抑制

夹具 `r2_tabs.yaml`：模板 **3 处**（section[0].description、section[1].description、section[1].max_items）的缩进空格替换为 Tab。

```console
$ bash scripts/schema.sh --check /tmp/mlv2/fx/r2_tabs.yaml
[memory-loop] /tmp/mlv2/fx/r2_tabs.yaml:10: ERROR hot_layer.sections[0].description: tab character in indentation; use spaces
[memory-loop] schema check: 1 error(s), 0 warning(s) in /tmp/mlv2/fx/r2_tabs.yaml
exit=0

$ bash scripts/schema.sh --get compression.trigger_chars /tmp/mlv2/fx/r2_tabs.yaml
8000
exit=0
$ bash scripts/schema.sh --get 'hot_layer.sections[0].name' /tmp/mlv2/fx/r2_tabs.yaml
Project Context
exit=0
```

修复前同一夹具（`9e96990`）：**16 条** error，首条路径为 `(root)`，随后是 `list item is not allowed at the document root`、`description/max_items/format: duplicate key` 的连环噪声。

| 用例 | 断言 | 实际 | 结果 |
| --- | --- | --- | --- |
| R2.1 | `--check` exit 0 | exit 0 | 通过 |
| R2.2 | 只有 1 条 ERROR（3 处 Tab 不产生 3 条，也不级联） | 1 条 | 通过 |
| R2.3 | 只有 1 条 tab 诊断 | 1 条 | 通过 |
| R2.4 | 路径准确 | `hot_layer.sections[0].description` | 通过 |
| R2.5 | 不再是 `(root)` | 无 `(root): tab character` | 通过 |
| R2.6 | 无 "list item is not allowed at the document root" | 无 | 通过 |
| R2.7 | 无 duplicate-key 噪声 | 无 | 通过 |
| R2.8 | 无 "unexpected indentation under a scalar value" 噪声 | 无 | 通过 |
| R2.9/R2.10 | 报错后 `--get compression.trigger_chars` 仍返回 8000 | 8000，exit 0 | 通过 |
| R2.11 | 报错前已解析的值仍可读 | `Project Context` | 通过 |

补充探针（覆盖 Tab 落在不同语法位置）：

```console
# Tab 落在 "- name" 列表项行（模板第 9 行）
$ bash scripts/schema.sh --check /tmp/mlv2/x/x2_tab_item.yaml
[memory-loop] x2_tab_item.yaml:9: ERROR hot_layer.sections[0].name: tab character in indentation; use spaces
exit=0                      # 修复前：17 条 error，路径 (root)

# Tab 落在 compression 块内
$ bash scripts/schema.sh --check /tmp/mlv2/fx/r2b_tab_compression.yaml
[memory-loop] r2b_tab_compression.yaml:37: ERROR compression.trigger_chars: tab character in indentation; use spaces
exit=0                      # 修复前：1 条但路径为 (root)
```

三种 Tab 位置（映射值、列表项、块内键）均得到准确路径，且均只报 1 条。

---

## 4. R3 复验：重复顶层块不再让子键重复报 duplicate

```console
$ bash scripts/schema.sh --check /tmp/mlv2/fx/r3a_dup_compression.yaml   # 模板 + 追加第二个 compression 块
[memory-loop] r3a_dup_compression.yaml:42: ERROR compression: duplicate key "compression"
[memory-loop] schema check: 1 error(s), 0 warning(s)
exit=0
# 修复前：4 条（compression + trigger_chars + keep_recent_decisions + keep_recent_completed）

$ bash scripts/schema.sh --check /tmp/mlv2/fx/r3b_dup_hot_layer.yaml     # 模板 + 追加第二个 hot_layer 块
[memory-loop] r3b_dup_hot_layer.yaml:42: ERROR hot_layer: duplicate key "hot_layer"
[memory-loop] schema check: 1 error(s), 0 warning(s)
exit=0
# 修复前：2 条（hot_layer + hot_layer.sections）

$ bash scripts/schema.sh --check /tmp/mlv2/fx/r3c_dup_both.yaml          # 两个顶层块各重复一次
[memory-loop] r3c_dup_both.yaml:42: ERROR hot_layer: duplicate key "hot_layer"
[memory-loop] r3c_dup_both.yaml:48: ERROR compression: duplicate key "compression"
[memory-loop] schema check: 2 error(s), 0 warning(s)
exit=0
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| R3.1–R3.5 | 重复 `compression`：只报 1 条顶层 duplicate，`trigger_chars`/`keep_recent_*` 不再报 | 通过 |
| R3.6–R3.10 | 重复 `hot_layer`：只报 1 条，`sections`/`name` 不再报 | 通过 |
| R3.11–R3.12 | 两块同时重复：恰好 2 条，各指顶层 | 通过 |
| R3.13–R3.15 | 上一轮 C12 夹具重跑：4 条 → 1 条 | 通过 |

补充探针：

```console
$ bash scripts/schema.sh --check /tmp/mlv2/x/x10_triple.yaml     # hot_layer 出现 3 次
[memory-loop] x10_triple.yaml:42: ERROR hot_layer: duplicate key "hot_layer"
[memory-loop] x10_triple.yaml:45: ERROR hot_layer: duplicate key "hot_layer"
exit=0                       # 每个多余块各报 1 条，无子键噪声

$ bash scripts/schema.sh --check /tmp/mlv2/x/x12_dup_nested.yaml # hot_layer 内 sections 重复
[memory-loop] x12_dup_nested.yaml:34: ERROR hot_layer.sections: duplicate key "sections"
exit=0                       # 嵌套重复块同样只报 1 条

$ bash scripts/schema.sh --check /tmp/mlv2/x/x3_dup_scalar.yaml  # 同一块内 trigger_chars 出现 2 次
[memory-loop] x3_dup_scalar.yaml:38: ERROR compression.trigger_chars: duplicate key "trigger_chars"
exit=0                       # 非块级重复键仍照常报出，未被误抑制
```

`x3` 是本次专门设计的「防过度抑制」探针：修复中的 `dup` 标记只跳过**重复块内部**的子树，普通重复标量键仍会被报告。

---

## 5. 回归：上一轮坏 schema 15 例（C 组）

全部 `--check` exit 0，格式为 `文件:行号: ERROR|WARN 字段路径: 说明`。

| # | 用例 | 关键输出（实际） | 结果 |
| --- | --- | --- | --- |
| C1 | Tab 缩进（第 9 行） | `:9: ERROR hot_layer.sections[0].name: tab character in indentation`（修复前为 `(root)` + 17 条） | 通过 |
| C2 | 缺 compression 整块 | `:1: ERROR compression: missing required mapping` | 通过 |
| C3 | 缺 `max_items`（第 2 个 section） | `:14: ERROR hot_layer.sections[1].max_items: missing required field` | 通过 |
| C4 | `trigger_chars: "8k"` | `:37: ERROR compression.trigger_chars: expected an integer, got "8k"` | 通过 |
| C5 | 未闭合引号 | `:15: ERROR hot_layer.sections[1].description: unterminated double-quoted string` | 通过 |
| C6 | 重复 section name | `:14: ERROR hot_layer.sections[1].name: duplicate section name "Project Context"` | 通过 |
| C7 | 顶层 + 块内未知键 | `:6: WARN extra_top`、`:43: WARN compression.bogus_key`，`0 error / 2 warning` | 通过 |
| C8 | section 内未知键 | `:11: WARN hot_layer.sections[0].foo`，`0 error / 1 warning` | 通过 |
| C9 | `max_items: 0` | `:16: ERROR ... .max_items: must be greater than 0` | 通过 |
| C10 | `keep_recent_decisions: "x"` | `:39: ERROR ... expected an integer, got "x"` | 通过 |
| C11 | `name: ""` | `:14: ERROR ...name: must not be empty` | 通过 |
| C12 | 重复顶层 compression | 4 条 → 1 条顶层 duplicate（R3） | 通过 |
| C13 | 空文件 | 2 条 `missing required mapping`（hot_layer / compression） | 通过 |
| C14 | 文件不存在 | `schema check: file not found: ...`，exit 0 | 通过 |
| C15 | 空 description | `:15: WARN ...description: empty description` | 通过 |

另：`normal.yaml`（仓库模板）`--check` → `schema check: OK`、exit 0、无 ERROR/WARN；`--get` 取 `trigger_chars`=8000、`sections[0].name`=`Project Context`、`sections[4].max_items`=`10`；不存在的键 exit 1；无参数/缺 key 分别 exit 0（用法）/ exit 2。

## 6. 回归：check-compress 14 例（D 组）

```console
### D3 schema 自定义 500，MEMORY.md=600
[memory-loop] ⚠️  MEMORY.md is 600 chars (threshold: 500).        exit=0
### D4 PATH 中无 yq，同上
[memory-loop] ⚠️  MEMORY.md is 600 chars (threshold: 500).        exit=0
### D5 伪造坏 yq（输出垃圾），同上
[memory-loop] ⚠️  MEMORY.md is 600 chars (threshold: 500).        exit=0
### D6 schema trigger_chars: "8k"，MEMORY.md=9000
[memory-loop] ⚠️  .../schema.yaml:37: ERROR compression.trigger_chars: expected an integer, got "8k"
[memory-loop]    Fix the schema; using the default threshold of 8000.

[memory-loop] ⚠️  MEMORY.md is 9000 chars (threshold: 8000).      exit=0
### D8 schema 缺 trigger_chars，9000 字节
[memory-loop] ⚠️  schema.yaml has no compression.trigger_chars; using the default threshold of 8000.
[memory-loop] ⚠️  MEMORY.md is 9000 chars (threshold: 8000).      exit=0
### D10 MEMORY_LOOP_TRIGGER_CHARS=abc
[memory-loop] ⚠️  Ignoring MEMORY_LOOP_TRIGGER_CHARS='abc' (expected a positive integer).   exit=0
### D12 env=1500 + 非法 schema "8k"，2000 字节
[memory-loop] ⚠️  MEMORY.md is 2000 chars (threshold: 1500).      exit=0
```

| # | 用例 | 断言 | 结果 |
| --- | --- | --- | --- |
| D1 | 默认阈值，103 字节 | exit 0 且无输出 | 通过 |
| D2 | 默认阈值，9000 字节 | 告警 `threshold: 8000` | 通过 |
| D3 | schema=500，600 字节 | 告警 `threshold: 500` | 通过 |
| D4 | PATH 去掉 yq | 仍然 `threshold: 500` | 通过 |
| D5 | 伪造坏 yq | 仍然 `threshold: 500`（脚本只用 awk，不依赖 yq） | 通过 |
| D6 | 非法阈值 + 超限 | 明确告警 + 回退 8000 + **体积告警未被吞** | 通过 |
| D7 | 非法阈值 + 未超限 | 有 schema 告警，无体积告警 | 通过 |
| D8 | 缺字段 | 回退 8000 并说明 | 通过 |
| D9 | env=1000，2000 字节 | 告警 `threshold: 1000` | 通过 |
| D10/D11 | env=abc / env=0 | 忽略并提示，exit 0 | 通过 |
| D12 | env=1500 + 非法 schema | env 优先，schema 不被读取 | 通过 |
| D13 | 无 MEMORY.md | 静默 exit 0 | 通过 |
| D14 | 无 schema.yaml | 默认 8000 | 通过 |

## 7. 回归：session-start 7 例（E 组）

```console
### E1 首次安装（无 .claude/memory）
[memory-loop] Initialized project memory at .claude/memory/MEMORY.md
[memory-loop] Edit .claude/memory/schema.yaml to customize tracked fields.

======= PROJECT MEMORY (memory-loop) =======
[memory-loop] Memory loaded (360 chars).     exit=0     # MEMORY.md + schema.yaml 均已创建

### E2 二次运行（幂等 / 只读）
9ed10875faed3cfe867c122ac4e71439  .../MEMORY.md      ← 运行前
d61d731b8363c4dadb54a392b219e664  .../schema.yaml    ← 运行前
9ed10875faed3cfe867c122ac4e71439  .../MEMORY.md      ← 运行后
d61d731b8363c4dadb54a392b219e664  .../schema.yaml    ← 运行后（校验和完全一致，且不再打印 Initialized）

### E3 非法 schema（未闭合引号）
[memory-loop] .../schema.yaml:15: ERROR hot_layer.sections[1].description: unterminated double-quoted string
======= PROJECT MEMORY (memory-loop) =======    # 仍注入，exit 0

### E6 CRLF schema + 8105 字节
[memory-loop] ⚠️  MEMORY.md is 8105 chars (threshold: 8000).     exit=0
```

| # | 用例 | 断言 | 结果 |
| --- | --- | --- | --- |
| E1 | 首次安装 | 自动创建 `schema.yaml` + `MEMORY.md`，正常注入 | 通过 |
| E2 | 二次运行 | 无重复初始化，两文件 md5 前后一致（只读性） | 通过 |
| E3 | 非法 schema | 告警可见，仍注入 MEMORY.md，exit 0 | 通过 |
| E4 | CRLF schema | `--check` OK、exit 0、注入正常、quiet 模式不打印 OK 摘要 | 通过 |
| E5 | CRLF schema 注入 | 正常注入 | 通过 |
| E6 | CRLF + 8105 字节 | 读到阈值 8000 并告警 | 通过 |
| E7 | 只读目录（555/444） | 不写文件、正常注入、exit 0 | 通过 |

---

## 8. 修复前后逐夹具诊断对比（证明「无新增误报 / 无过度抑制」）

把 `9e96990` 的 `scripts/schema.sh` 导出到 `/tmp/mlv2/old/`，与 `c124009` 对同一批 33 个夹具逐一跑 `--check` 并比较完整输出：

```console
$ for f in fx/*.yaml x/x*.yaml; do
>   o=$(bash old/schema.sh --check "$f" 2>&1); n=$(bash scripts/schema.sh --check "$f" 2>&1)
>   [ "$o" = "$n" ] && echo "SAME  $f" || echo "DIFF  $f"
> done
```

- **20 个夹具逐字节一致（SAME）**：`normal`、`crlf`、`c2`–`c11`、`c13`、`c15`、`f3a`(引号内 `#`)、`f3b`(行尾注释)、`f4`(冒号后 Tab)、`x1`(根级序列)、`x3`(重复标量键)、`x5`(奇数缩进)。
- **13 个夹具存在差异（DIFF）**，全部是 R1/R2/R3 目标场景或其直接连带：`c1`、`c12`、`r1_aligned`、`r2_tabs`、`r2b_tab_compression`、`r3a`、`r3b`、`r3c`、`x2`(Tab 在列表项行)、`x4`(对齐序列中的未知键)、`x7`(重复块后仍有合法块)、`x10`(三连重复)、`x12`(嵌套重复块)。

差异明细（节选）：

```console
######## fx/r1_aligned.yaml
--- 修复前 ---                                  --- 修复后 ---
1 error + 5 warning（must contain / unknown）     schema check: OK

######## fx/r2_tabs.yaml
--- 修复前 --- 16 条 error，首条 (root)          --- 修复后 --- 1 条，hot_layer.sections[0].description

######## fx/c12_dup_top.yaml
--- 修复前 --- 4 条（compression + 3 个子键）      --- 修复后 --- 1 条（compression）

######## x/x4_aligned_unknown.yaml
--- 修复前 --- 1 error + 5 warning hot_layer[n]  --- 修复后 --- 0 error + 1 warning hot_layer.sections[1].foo

######## x/x7_dup_then_block.yaml
--- 修复前 --- 2 error + 1 warning               --- 修复后 --- 1 error（hot_layer: duplicate key）
$ bash scripts/schema.sh --get compression.trigger_chars x/x7_dup_then_block.yaml
500                                            # 重复块之后紧跟的合法块仍被正确解析
```

结论：差异只发生在 R1/R2/R3 三类目标场景（其中 `c1`、`c12` 正是上一轮记录的 Tab 路径/重复块误报样例，属预期变化）；其余全部夹具——正常模板、CRLF、引号/注释、冒号后 Tab、根级序列、奇数缩进、其余 13 个坏 schema 用例——诊断逐字节不变。即不存在新引入的误报，也不存在把既有校验能力抑制掉的情况（`x3` 证明重复标量键仍报，`x4` 证明对齐序列内的未知键仍按新路径报 WARN）。

---

## 9. 额外探针与 YAML 语义确认

| 编号 | 探针 | 期望 | 实际 | 结果 |
| --- | --- | --- | --- | --- |
| X1 | 文档根级 `- name` 列表项 | 仍是错误 | `(root): list item is not allowed at the document root` | 通过 |
| X2 | Tab 落在 `- name` 列表项行 | 1 条且路径准确 | `sections[0].name` | 通过 |
| X3 | 同一块内重复标量键 | 仍报告（防过度抑制） | `compression.trigger_chars: duplicate key` | 通过 |
| X4 | 对齐序列 + section 内未知键 | WARN 路径准确、无多余 ERROR | `sections[1].foo: unknown key`，0 error | 通过 |
| X5 | 3 空格奇数缩进 | 仍检出 | `indentation must be a multiple of 2 spaces` | 通过 |
| X6 | 对齐序列端到端（session-start + check-compress） | 无误报、仍注入、阈值 8000 | 无 ERROR/WARN，注入 9005 字符，告警 threshold 8000 | 通过 |
| X7 | 重复块之后的合法块 | 只报 1 条 duplicate，后续块可读 | `--get compression.trigger_chars` → `500` | 通过 |
| X8 | PyYAML 判定 R1 夹具 | 合法 YAML、5 个 section | `sections = 5 ['Project Context', 'Active Goals', 'Decisions', 'Gotchas', 'Completed']` | 通过 |
| X9 | PyYAML 判定 CRLF 夹具 | 合法 YAML | `sections=5 trigger_chars=8000` | 通过 |
| X10 | `hot_layer` 出现 3 次 | 每个多余块 1 条，无子键噪声 | 2 条 | 通过 |
| X12 | 嵌套 `sections` 重复 | 只报容器 1 条 | 1 条 `hot_layer.sections` | 通过 |

---

## 10. 验收标准对照

| 验收项 | 证据 | 结论 |
| --- | --- | --- |
| R1 消除 | R1.1–R1.9 + X6/X8 | 通过 |
| R2 消除 | R2.1–R2.11 + X2 + r2b | 通过 |
| R3 消除 | R3.1–R3.15 + X10/X12 | 通过 |
| 上一轮 15 + 14 + 7 用例全通过 | 第 5–7 节 | 通过 |
| 无新增误报 / 无回归 | 33 夹具逐字节对比：20 SAME，13 DIFF 均属目标场景 | 通过 |
| `--check` 恒 exit 0 | 全部 `--check` 用例（含坏 schema、空文件、缺文件） | 通过 |
| 证据含实际命令与输出 | 全文命令+输出块 | 通过 |
| 验证过程不改代码、不推送 | 被测副本 `git status --porcelain` 无输出；未 commit/push（第 12 节） | 通过 |

断言统计：主回归 145 条断言 0 失败；额外探针 23 条断言 0 失败；上述脚本连跑两轮结果一致。

---

## 11. 遗留风险与观察

| 编号 | 级别 | 描述 | 影响 | 建议 |
| --- | --- | --- | --- | --- |
| R4 | 环境 | 仅在 Linux + `mawk 1.3.4` 实测；本机 `nawk` 亦指向 mawk，无 gawk/BSD awk，macOS 未覆盖 | 修复新用了 `match/RLENGTH/substr/SUBSEP` 等 POSIX 特性，风险低但未实测 | 合并后在 macOS 跑一次 `bash scripts/schema.sh --check templates/schema.yaml` 冒烟 |
| O1 | 观察（非本次引入） | 非 Tab 的**奇数缩进**（如 3 空格）仍会级联：`x5` 输出 7 条 error + 1 条 warn；与 `9e96990` 输出逐字节一致 | 属既有噪声，本次范围外；不如 Tab 场景常见 | 若后续要收敛噪声，可复用本次的 resync 思路 |
| O2 | 设计取舍 | Tab 报错后解析器 resync 到下一个顶层键，因此同一顶层块内**后续独立的** Tab/结构错误不再报（每块最多 1 条） | 诊断更干净，但一个块内多个问题只暴露第一个 | 属刻意取舍（避免级联）；文档中可注明「先修第一个 Tab，重跑看下一个」 |
| O3 | 设计取舍 | 重复块内部子树被整体跳过，其中的未知键/类型错误不再报 | 与 R3 同源，符合「重复块本身已是错误」的语义 | 无需处理 |
| R5 | 流程 | 两仓库仍无 CI，本次回归脚本位于 `/tmp/mlv2`，未入库 | 后续改动可能再次破坏这些行为 | 建议把 C/D/E/R 组固化为仓库内 `tests/schema-regression.sh`（需开发确认后入库） |

## 12. 过程合规

- 测试全部在独立克隆 `/tmp/mlverify`（HEAD=`c124009`）与 `/tmp/mlv2` 夹具上执行；工作区仓库未参与运行。
- 被测副本 `git status --porcelain` 无输出；未创建提交、未 push、未 force push。
- 未修改 `scripts/`、`templates/`、`schemas/` 等任何仓库文件；PyYAML 仅装到 `/tmp/pylibs` 作为判定预言机。
- 本报告为工作区内新增的未跟踪文件，未提交、未推送。
