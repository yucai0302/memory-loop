# memory-loop issue #3 独立验证报告

- Issue：https://github.com/yucai0302/memory-loop/issues/3 「schema.yaml 自定义配置缺少加载时校验与友好错误提示」
- 验证对象：`yucai0302/memory-loop`，分支 `fix/issue-3-schema-validation`，提交 `9e96990`（含 `ebdfddd`）
- 基线：`main` @ `4ac0d23`
- 验证性质：只读验证，不改代码、不提交、不推送
- 结论：**通过**（4 个验收语义全部成立）；另发现 3 项非阻塞缺陷，见「遗留风险与缺陷」

---

## 0. 环境

| 项 | 值 |
| --- | --- |
| OS / Shell | Linux，GNU bash 5.2.37 |
| awk | `mawk 1.3.4`（非 gawk，也非 macOS BSD awk） |
| Python | 3.13.5（仅用于生成夹具与 PyYAML 预言机） |
| Node | v22.23.4 |
| yq | **未安装** |
| 工作方式 | 仓库检出到 `/workspace/memory-loop-7fx1ijn3`，切本地分支 `verify/issue-3`（`git checkout -b` 基于 `FETCH_HEAD`，非 detached HEAD）；夹具全部放在 `/tmp/mlv/`，不写入仓库 |

---

## 1. 版本与改动范围核对

```console
$ git fetch origin fix/issue-3-schema-validation
$ git rev-parse FETCH_HEAD
9e96990a19da0e565b8b8494a54baf73e6ae2bec

$ git diff --name-status 4ac0d23 FETCH_HEAD
M       README.md
M       README_CN.md
M       scripts/check-compress.sh
A       scripts/schema.sh
M       scripts/session-start.sh

$ git diff --stat 4ac0d23 FETCH_HEAD
 README.md                 |  31 +++-
 README_CN.md              |  31 +++-
 scripts/check-compress.sh |  47 ++++-
 scripts/schema.sh         | 465 ++++++++++++++++++++++++++++++++++++++++++++++
 scripts/session-start.sh  |   9 +
 5 files changed, 568 insertions(+), 15 deletions(-)

$ git diff --quiet 4ac0d23 HEAD -- hooks/ && echo "hooks unchanged"
hooks unchanged
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| A1 | HEAD = `9e96990` | 通过 |
| A2 | 与 main 差异文件恰为预期 5 个（`scripts/schema.sh` 新增） | 通过 |
| A3 | `hooks/hooks.json` 及其他协议文件无改动 | 通过 |

验证结束时：`git status --porcelain` 无输出（除本报告文件），未产生提交、未推送。

---

## 2. 语法与正常路径（B 组）

```console
$ for f in scripts/*.sh; do bash -n "$f" && echo "OK  $f"; done
OK  scripts/check-compress.sh
OK  scripts/schema.sh
OK  scripts/session-start.sh

$ bash scripts/schema.sh --check templates/schema.yaml
[memory-loop] schema check: OK (templates/schema.yaml)
exit=0

$ bash scripts/schema.sh --get compression.trigger_chars templates/schema.yaml
8000
exit=0

$ bash scripts/schema.sh --get 'hot_layer.sections[0].name' templates/schema.yaml
Project Context
exit=0

$ bash scripts/schema.sh --get 'hot_layer.sections[1].max_items' templates/schema.yaml
5
exit=0

$ bash scripts/schema.sh --get compression.nope templates/schema.yaml
exit=1

$ bash scripts/schema.sh            # 无参数 → 用法
Usage: ... exit=0
$ bash scripts/schema.sh --get      # 缺 key → 用法
exit=2
```

| 用例 | 断言 | 实际 | 结果 |
| --- | --- | --- | --- |
| B1 | 3 个脚本 `bash -n` 通过 | 全部 OK | 通过 |
| B2 | 正常模板 `--check` 输出 OK | `schema check: OK`，exit 0 | 通过 |
| B3 | `--get compression.trigger_chars` = 8000 | 8000，exit 0 | 通过 |
| B4 | `--get` 支持点/括号路径取标量 | `Project Context`、`5` | 通过 |
| B5 | 键不存在返回非 0 | exit 1 | 通过 |
| B6 | 无参数/缺 key 的 CLI 行为合理 | 用法、exit 0 / exit 2 | 通过 |

---

## 3. 坏 schema 逐项验证（C 组）

所有 `--check` 用例的退出码均为 **0**，诊断格式为 `文件:行号: ERROR|WARN 字段路径: 说明`。

```console
# C1 Tab 缩进（模板第 9 行 "- name" 前改为 TAB）
[memory-loop] /tmp/mlv/bad/tab.yaml:9: ERROR (root): tab character in indentation; use spaces
[memory-loop] schema check: 17 error(s), 0 warning(s) in /tmp/mlv/bad/tab.yaml   exit=0

# C2 缺 compression 整块
[memory-loop] nocompress.yaml:1: ERROR compression: missing required mapping   exit=0

# C3 缺必填字段 max_items（第 2 个 section）
[memory-loop] missing.yaml:14: ERROR hot_layer.sections[1].max_items: missing required field   exit=0

# C4 类型错误 trigger_chars: "8k"
[memory-loop] type.yaml:37: ERROR compression.trigger_chars: expected an integer, got "8k"   exit=0

# C5 未闭合引号
[memory-loop] quote.yaml:15: ERROR hot_layer.sections[1].description: unterminated double-quoted string   exit=0

# C6 重复 section name
[memory-loop] dupe.yaml:14: ERROR hot_layer.sections[1].name: duplicate section name "Project Context"   exit=0

# C7 未知键（顶层 + 已知块内）
[memory-loop] unknown.yaml:6: WARN extra_top: unknown key
[memory-loop] unknown.yaml:36: WARN compression.bogus_key: unknown key
[memory-loop] schema check: 0 error(s), 2 warning(s)   exit=0

# C8 section 内的未知键（仅 WARN 一次）
[memory-loop] section_unknown.yaml:13: WARN hot_layer.sections[0].foo: unknown key   exit=0

# C9 max_items: 0
[memory-loop] zero_max.yaml:16: ERROR hot_layer.sections[1].max_items: must be greater than 0   exit=0

# C10 keep_recent_decisions: "x"
[memory-loop] bad_keep.yaml:39: ERROR compression.keep_recent_decisions: expected an integer, got "x"   exit=0

# C11 name: ""
[memory-loop] empty_name.yaml:14: ERROR hot_layer.sections[1].name: must not be empty   exit=0

# C12 重复顶层 compression 块
[memory-loop] dup_top.yaml:42: ERROR compression: duplicate key "compression"
[memory-loop] dup_top.yaml:43: ERROR compression.trigger_chars: duplicate key "trigger_chars"   exit=0

# C13 空文件
[memory-loop] empty.yaml:1: ERROR hot_layer: missing required mapping
[memory-loop] empty.yaml:1: ERROR compression: missing required mapping   exit=0

# C14 文件不存在
[memory-loop] schema check: file not found: /tmp/mlv/bad/nope.yaml   exit=0

# C15 空 description（补充）
[memory-loop] emptydesc.yaml:15: WARN hot_layer.sections[1].description: empty description   exit=0
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| C1 | Tab 缩进报错，行号 9 正确，`--check` 仍 exit 0 | 通过（字段路径为 `(root)`，见风险 R2） |
| C2/C3 | 缺必填块/字段报错，带字段路径 | 通过 |
| C4 | `"8k"` 类型错误，行号 37，字段路径完整 | 通过 |
| C5 | 未闭合引号报错，指向 `sections[1].description` | 通过 |
| C6 | 重复 name 报错并指出第二条 | 通过 |
| C7/C8 | 未知键只 WARN，不影响 exit 0 | 通过 |
| C9/C10/C11 | 数值下界、类型、空值校验齐全 | 通过 |
| C12 | 重复顶层块被识别 | 通过（子键多报 1 条，见风险 R3） |
| C13/C14 | 空文件/缺文件为告警级，exit 0 | 通过 |

---

## 4. check-compress 阈值解析（D 组）

阈值优先级：`MEMORY_LOOP_TRIGGER_CHARS` > `schema.yaml:compression.trigger_chars` > `8000`。

```console
# D1 正常配置，MEMORY.md=103 字节（无告警）
exit=0   （无输出）

# D2 正常配置，9000 字节
[memory-loop] ⚠️  MEMORY.md is 9000 chars (threshold: 8000).   exit=0

# D3 schema 自定义 500，MEMORY.md=600
[memory-loop] ⚠️  MEMORY.md is 600 chars (threshold: 500).   exit=0

# D4 PATH 中去掉 yq（yq 本机未装），schema=500，600 字节
[memory-loop] ⚠️  MEMORY.md is 600 chars (threshold: 500).   exit=0

# D5 伪造 yq（输出垃圾字符串），schema=500，600 字节
[memory-loop] ⚠️  MEMORY.md is 600 chars (threshold: 500).   exit=0

# D6 schema trigger_chars: "8k"，MEMORY.md=9000
[memory-loop] ⚠️  /tmp/mlv/proj/.claude/memory/schema.yaml:37: ERROR compression.trigger_chars: expected an integer, got "8k"
[memory-loop]    Fix the schema; using the default threshold of 8000.

[memory-loop] ⚠️  MEMORY.md is 9000 chars (threshold: 8000).   exit=0
#   → 非法值有告警，且体积告警未被静默跳过

# D7 同一非法 schema，MEMORY.md=600（不应有体积告警）
[memory-loop] ⚠️  ...:37: ERROR compression.trigger_chars: expected an integer, got "8k"
[memory-loop]    Fix the schema; using the default threshold of 8000.   exit=0

# D8 schema 缺 trigger_chars
[memory-loop] ⚠️  schema.yaml has no compression.trigger_chars; using the default threshold of 8000.   exit=0

# D9 MEMORY_LOOP_TRIGGER_CHARS=1000，schema=8000，2000 字节
[memory-loop] ⚠️  MEMORY.md is 2000 chars (threshold: 1000).   exit=0

# D10 MEMORY_LOOP_TRIGGER_CHARS=abc
[memory-loop] ⚠️  Ignoring MEMORY_LOOP_TRIGGER_CHARS='abc' (expected a positive integer).   exit=0

# D11 MEMORY_LOOP_TRIGGER_CHARS=0
[memory-loop] ⚠️  Ignoring MEMORY_LOOP_TRIGGER_CHARS='0' (must be greater than 0).   exit=0

# D12 env=1500 且 schema 为非法 "8k" → env 生效，不读取 schema
[memory-loop] ⚠️  MEMORY.md is 2000 chars (threshold: 1500).   exit=0

# D13 无 MEMORY.md
exit=0（无输出）

# D14 无 schema.yaml，9000 字节
[memory-loop] ⚠️  MEMORY.md is 9000 chars (threshold: 8000).   exit=0
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| D1/D2 | 默认 8000 阈值生效，边界两侧行为正确 | 通过 |
| D3 | schema 自定义阈值 500 生效 | 通过 |
| D4/D5 | yq 缺失 / 存在（含伪造）均不影响读取 schema 阈值 | 通过（脚本只用 awk，未调用 yq） |
| D6/D7 | 非法阈值有明确告警并回退 8000，**体积告警不被静默跳过** | 通过 |
| D8 | 缺字段回退 8000 且有说明 | 通过 |
| D9–D12 | 环境变量优先级最高，非法值被忽略并提示 | 通过 |
| D13/D14 | 缺 MEMORY.md 静默退出；缺 schema 用默认值 | 通过 |

---

## 5. session-start 注入与幂等（E 组）

```console
# E1 首次安装（无 .claude/memory）
[memory-loop] Initialized project memory at .claude/memory/MEMORY.md
[memory-loop] Edit .claude/memory/schema.yaml to customize tracked fields.
======= PROJECT MEMORY (memory-loop) =======
...
[memory-loop] Memory loaded (360 chars).   exit=0
$ ls .claude/memory
MEMORY.md  schema.yaml

# E2 二次运行（已存在）→ 不再打印 Initialized
$ md5sum .claude/memory/*  # 运行前后
MEMORY.md   9ed10875...  （运行前 = 运行后）
schema.yaml d61d731b...  （运行前 = 运行后）

# E3 非法 schema（未闭合引号）
[memory-loop] .../schema.yaml:15: ERROR hot_layer.sections[1].description: unterminated double-quoted string
[memory-loop] schema check: 1 error(s), 0 warning(s) in .../schema.yaml
======= PROJECT MEMORY (memory-loop) =======   # 仍然注入
exit=0

# E4 CRLF schema
$ bash scripts/schema.sh --check /tmp/mlv/bad/crlf.yaml
[memory-loop] schema check: OK (/tmp/mlv/bad/crlf.yaml)   exit=0
$ bash scripts/schema.sh --get compression.trigger_chars /tmp/mlv/bad/crlf.yaml
8000   exit=0

# E5 CRLF schema 下 session-start 正常注入
======= PROJECT MEMORY (memory-loop) =======

# E6 CRLF schema + 8100 字节
[memory-loop] ⚠️  MEMORY.md is 8100 chars (threshold: 8000).   exit=0

# E7 只读目录（memory 目录 555、文件 444）
======= PROJECT MEMORY (memory-loop) =======   # 正常注入，exit=0
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| E1 | 首次安装自动创建 `schema.yaml` + `MEMORY.md` | 通过 |
| E2 | 重复运行幂等，文件校验和不变（只读性） | 通过 |
| E3 | 非法 schema 仍注入 MEMORY.md，告警可见，exit 0 | 通过 |
| E4/E5/E6 | CRLF schema 可正常校验/取值/注入/定阈值 | 通过 |
| E7 | 只读目录下不写文件、正常注入 | 通过 |

---

## 6. 额外兼容性探测（F 组，用于识别误报）

```console
# F1 合法 YAML：序列与父键同缩进（yamlfmt / prettier 默认风格）
hot_layer:
  sections:
  - name: "Project Context"
    description: "..."

$ PYTHONPATH=/tmp/pylibs python3 -c "import yaml; ..."
VALID /tmp/mlv/bad/aligned2.yaml 5 sections     # 语义正确的合法 YAML

$ bash scripts/schema.sh --check /tmp/mlv/bad/aligned2.yaml
[memory-loop] ...:8: ERROR hot_layer.sections: must contain at least one section
[memory-loop] ...:9: WARN hot_layer[0]: unknown key
... （共 1 error + 5 warn）   exit=0

# F1 端到端影响
$ bash scripts/schema.sh --get compression.trigger_chars .../schema.yaml
8000   exit=0                       # 阈值读取不受影响
$ session-start.sh → 打印上述误报，仍注入 MEMORY.md，exit=0
$ check-compress.sh（9000 字节）→ 9000 chars (threshold: 8000).  exit=0

# F2 Tab 用例的字段路径与级联
[memory-loop] tab2.yaml:8: ERROR (root): tab character in indentation; use spaces
[memory-loop] tab2.yaml:9: ERROR (root): list item is not allowed at the document root
...（后续 4 项/项级联）

# F3 引号内 # 保留 / 普通标量行尾注释剔除
$ bash scripts/schema.sh --get 'hot_layer.sections[1].description' quoted_hash.yaml
a # b
$ bash scripts/schema.sh --get 'hot_layer.sections[0].format' plain_comment.yaml
prose

# F4 冒号后 Tab（sections:\t）
[memory-loop] colontab.yaml:9: ERROR hot_layer.sections: unexpected indentation under a scalar value
$ PYTHONPATH=/tmp/pylibs python3 -c "import yaml; yaml.safe_load(...)"
INVALID colontab.yaml ScannerError    # 与 PyYAML 判定一致，非误报
```

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| F1 | 与父键对齐的合法序列风格 | **误报**：1 error + 5 warn（风险 R1） |
| F2 | Tab 诊断的字段路径与噪声 | 降级：路径显示 `(root)` 且有级联（风险 R2） |
| F3 | 引号内 `#` 保留、普通标量注释剔除（提交 9e96990 的行为） | 通过 |
| F4 | 冒号后 Tab 被判错 | 与 PyYAML 一致，非误报 |

> 说明：PyYAML 仅安装在 `/tmp/pylibs` 作为判定预言机，未写入仓库、未进入运行时依赖。

---

## 7. 验收语义对照

| 验收语义 | 证据 | 结论 |
| --- | --- | --- |
| schema 校验仅告警、`--check` 恒 exit 0 | C 组 15 个坏样例全部 exit 0；E3 会话不中断 | 通过 |
| 错误含文件名 + 行号 + 字段路径 | C3/C4/C5/C6 形如 `file:37: ERROR compression.trigger_chars: ...` | 通过（Tab 例外，见 R2） |
| session-start 仍注入 MEMORY.md | E3/E5/E7 | 通过 |
| 阈值优先级 env > schema > 8000 | D3/D6/D8/D9/D12 | 通过 |
| 非法阈值不静默跳过体积告警 | D6（9000 > 8000 时仍有体积告警） | 通过 |
| 未知键仅 WARN | C7/C8/C15 | 通过 |
| 改动范围不含 hooks/hooks.json | A2/A3 | 通过 |
| 只读性（不改配置与 MEMORY.md） | E2 校验和一致；E7 只读目录 | 通过 |

---

## 8. 结论

**通过。** 分支 `fix/issue-3-schema-validation` @ `9e96990` 实现了 issue #3 要求：加载时校验、告警不阻断、错误定位到文件/行号/字段路径、阈值回退不吞掉体积告警。开发自测声称的 42 项行为中，本次独立复现的 40+ 项断言（B/C/D/E/F 组）均与声明一致；未发现静默失败或阻断会话的行为。

---

## 9. 遗留风险与缺陷（均不阻塞合并）

| 编号 | 级别 | 描述 | 复现 | 影响 | 建议 |
| --- | --- | --- | --- | --- | --- |
| R1 | P2 | 合法的 YAML「序列与父键同缩进」风格被误判为错误。`sections:` 下 `- name:` 与之同缩进是 yamlfmt/prettier 默认输出，PyYAML 判定为 5 个 section 的合法文件，但脚本报 `ERROR hot_layer.sections: must contain at least one section` + 5 条 unknown key WARN | 用 yamlfmt 格式化 `templates/schema.yaml` 后 `--check` | 用户一旦用格式化工具整理 schema，每次会话都会看到误报；注入与阈值读取不受影响 | 解析器需要允许序列项缩进等于父键缩进（indentless sequence） |
| R2 | P3 | Tab 缩进错误的字段路径为 `(root)`，且会产生级联误报（单个 Tab → 17 条 error，含 "list item is not allowed at the document root"、"duplicate key"） | 见 C1/F2 | 首条错误行号准确，但后续噪声可能掩盖真正问题；不符合「字段路径」的最佳体验 | Tab 报错后保留当前父路径而不是回退到根；或首错后停止解析 |
| R3 | P3 | 顶层块重复时，其子键也被判为 duplicate（`compression` 重复 → 额外报 `compression.trigger_chars: duplicate key`） | 见 C12 | 噪声，不误判为通过/失败 | 父级已判重时可跳过子键去重 |
| R4 | 环境 | 本次在 Linux + `mawk 1.3.4` 下验证；未在 macOS BSD awk 实测。脚本使用 `length/substr/match/SUBSEP` 等 POSIX 特性，风险低但未实测 | — | 仅环境覆盖缺口 | 合并前在 macOS 上用 `bash scripts/schema.sh --check templates/schema.yaml` 跑一次冒烟 |
| R5 | 流程 | 两仓库均无 CI，上述回归仍是手工执行 | — | 后续改动可能破回归 | 建议把本次 C/D/E 组用例固化为本地回归脚本（`tests/schema-regression.sh`），纳入「修复并验证」闭环 |

## 10. 验证过程合规性

- 仅执行读操作与本地测试夹具构造；仓库业务代码零改动（`git status` 干净，仅新增本报告文件）。
- 未创建分支提交、未 push。
- 夹具与 PyYAML 预言机均在 `/tmp/mlv`、`/tmp/pylibs`，未进入仓库。
- 本地分支 `verify/issue-3` 基于 `FETCH_HEAD` 创建，仓库未处于 detached HEAD。
