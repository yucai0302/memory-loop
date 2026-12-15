# Issue #3 方案规划：schema.yaml 加载时校验与友好错误提示

- 仓库：`yucai0302/memory-loop`（团队仓库 memory-loop）
- Issue：https://github.com/yucai0302/memory-loop/issues/3
- 基线分支：`main` @ `4ac0d23`（Add installation section to README）
- 阶段：方案规划（本文件只做分析与规划，未改任何代码、未建分支、未推送）
- 关联 issue：#2 https://github.com/yucai0302/memory-loop/issues/2（改动文件重叠，见第 8 节）

---

## 1. 分诊结论（复核后）

| 项 | 结论 |
|---|---|
| 归属仓库 | memory-loop，确认无误（schema.yaml、check-compress.sh、session-start.sh 均在该仓库） |
| 类型 | 需求（健壮性/可观测性改进），非 bug 崩溃 |
| 信息完整度 | 足够。诉求点明确（语法错误、字段类型不符、缺错误定位） |
| 是否需澄清 | 不需要。issue 正文给出的三类场景均可在当前代码中复现 |
| 与分诊校正的一致性 | 一致，且已实测补充两条新证据（见 2.2 的 T3） |

**对 issue 措辞的两处校正（影响验收标准，必须写进回复）**

1. 「插件可能直接失败」不成立。实测：schema.yaml 语法错误时，`session-start.sh` 仍正常注入 MEMORY.md 并 `exit 0`，插件不会失败。
2. 真实缺陷是**静默降级 + 无定位**：错误被吞掉后按硬编码 8000 运行，用户与 agent 都收不到任何信号。因此验收标准定为「**降级必须显式声明，且错误必须可定位（行号 + 字段路径）**」，而不是「校验失败即失败」。

---

## 2. 根因定位

### 2.1 结构性根因：加载路径上根本没有校验入口

- [session-start.sh](file:///workspace/memory-loop-7hcwluuq/scripts/session-start.sh#L20-L29) 对 schema.yaml 只做「存在性检查 + 从模板复制」，**从不读取内容**。即 `SessionStart` 阶段没有任何代码接触 schema 语义。
- 全仓库唯一以程序方式消费 schema 的地方只有 [check-compress.sh](file:///workspace/memory-loop-7hcwluuq/scripts/check-compress.sh#L17-L21) 的 `trigger_chars`。
- 其余字段（`hot_layer.sections[*].name/description/max_items/format`、`keep_recent_*`）只由 LLM 读取，没有任何程序侧校验：[skills/memory-loop/SKILL.md](file:///workspace/memory-loop-7hcwluuq/skills/memory-loop/SKILL.md#L12-L14)、[agents/memory-compressor.md](file:///workspace/memory-loop-7hcwluuq/agents/memory-compressor.md#L17-L20)、[commands/status.md](file:///workspace/memory-loop-7hcwluuq/commands/status.md#L5-L10)。字段写错时，agent 只会「安静地按自己理解写」，无人报错。

### 2.2 吞错路径（实测证据）

`check-compress.sh` 关键三行：

```bash
THRESHOLD=8000
if command -v yq &>/dev/null && [ -f "${SCHEMA_FILE}" ]; then
  VAL=$(yq '.compression.trigger_chars' "${SCHEMA_FILE}" 2>/dev/null || echo "")
  [ -n "${VAL}" ] && [ "${VAL}" != "null" ] && THRESHOLD="${VAL}"
fi
```

实测（本机无 yq，另用桩 yq 模拟有 yq 的两条路径；MEMORY.md 构造为 11224 字节）：

| 编号 | 场景 | 实际输出 | 退出码 |
|---|---|---|---|
| T-a | 正常 schema，无 yq | `⚠️ MEMORY.md is 11224 chars (threshold: 8000)` | 0 |
| T-b | **语法错误（Tab 缩进），无 yq** | 与 T-a **完全相同**，零提示 | 0 |
| T-c | **有 yq + 语法错误** | 与 T-a **完全相同**（yq 的 stderr 被 `2>/dev/null` 吞、`\|\| echo ""` 把失败转成空值） | 0 |
| T-d | **有 yq + 类型错误 `trigger_chars: "8k"`** | stderr 泄漏 `[: "8k": integer expression expected`，**整段体积警告被跳过**，无任何业务提示 | 0 |
| T-e | schema 文件不存在 | 静默 8000（此路径通常被 session-start 初始化掉，风险较低） | 0 |

结论（对应 issue 三类诉求）：

- 「语法错误 → 部分配置被忽略」= T-b/T-c：解析失败 → 空值 → 落到默认 8000，**无告警**。
- 「字段类型不符」= T-d：非整数阈值使 `[ "${CHAR_COUNT}" -gt "${THRESHOLD}" ]` 报错，体积警告整体失效；因为处于 `if` 条件位置，`set -e` 不触发，退出码仍为 0，Stop hook 场景下 stderr 默认不可见 → 用户感知不到。
- 「没有明确的错误定位」= 上述所有路径都拿不到行号/字段名。

### 2.3 三个可插入校验的位置

| 位置 | 触发时机 | 优点 | 缺点 |
|---|---|---|---|
| A. `session-start.sh`（`SessionStart`） | 每次会话开始 | 与 issue 说的「加载时」语义一致；stdout 会进入会话上下文，**agent 也能看到** | 用户若不看 transcript 仍可能忽略 |
| B. `check-compress.sh`（`Stop`） | 每轮回答结束 | 天然覆盖「上次改完 schema 就想看到结果」 | 频率高，重复告警会成为噪音 |
| C. 手动命令 / `status` | 用户主动 | 零噪音，适合「修完复检」 | 不是自动的 |

→ 方案采用 **A 为主（完整诊断）、B 仅做阈值降级声明（不新增独立告警）、C 提供复检入口**。

---

## 3. 目标与验收标准

| Issue 诉求 | 验收标准（可断言） |
|---|---|
| 语法错误应被发现 | 任何 Tab 缩进、无法解析的行、未闭合引号，都会输出 `ERROR line N` 形式的诊断 |
| 字段类型不符应被发现 | `trigger_chars` / `max_items` / `keep_recent_*` 非正整数时报错并回述实际值 |
| 部分 section 被忽略应被发现 | 缺 `name` / `max_items` / `format`、`name` 重复，逐条报错并指明所属 section |
| 错误定位明确 | 每条诊断包含「行号 + 点分字段路径 + 人类可读原因 + 实际值」 |
| 不得静默降级 | 校验失败时输出显式降级说明（「压缩阈值已回退为 8000」），并在体积警告中标注阈值来源 |
| 不得破坏会话启动 | `SessionStart` 恒 `exit 0`，MEMORY.md 照常注入；不新增依赖；不改写用户的 schema.yaml |
| 修复后可复检 | `bash scripts/schema.sh --check <file>` 可手工运行，输出与 hook 一致 |

---

## 4. 设计决策

### 4.1 扩展 `session-start.sh` 还是新增校验脚本？→ **新增 `scripts/schema.sh`，由 hooks 与 #2 共用**

理由：

1. **复用需求是硬性的**。#2 要「去掉 yq 读阈值」，本 issue 要「校验结构」，两者都需要「在无 yq、无 Python 依赖的前提下解析 schema.yaml」。写成独立可 source 的库，才可能只有一套解析实现。
2. **可测试**。脚本可单独跑 `--check`/`--get`，测试工程师不必伪造 hook 环境。
3. **hooks 保持薄**。`session-start.sh` 只增加 3~5 行调用；校验逻辑内聚在一个文件里，误报时改一处即可。
4. 不选「inline 进 session-start.sh」：会让 `check-compress.sh` 无法复用，必然复制粘贴一份解析器（最坏结果是有两套读法，行为漂移）。

新增契约（**开发与 #2 都必须遵守**）：

```bash
# scripts/schema.sh —— 纯 bash + POSIX awk，无外部依赖
ml_schema_check <file>              # 输出诊断行；返回 0=可用（含仅有 WARN），1=有 ERROR
ml_schema_get   <file> <dot.path>   # 输出标量值（去引号/去行内注释），取不到输出空串
# CLI
bash scripts/schema.sh --check <file>
bash scripts/schema.sh --get compression.trigger_chars <file>
```

### 4.2 校验失败：阻断 `SessionStart` 还是仅告警？→ **仅告警，恒 `exit 0`**

理由：

1. **阻断不解决任何问题**。schema 只影响「写入风格」和「压缩阈值」，MEMORY.md 的注入与读取完全独立（实测 T-b 已证明：schema 坏了记忆照样加载）。为 YAML 缩进错误拦住整个会话，代价与收益严重失衡。
2. **不依赖 Claude Code 对 SessionStart 退出码的具体语义**。`exit 2` 的阻断行为在不同版本/文档中存在差异；本方案一律 `exit 0` + 把诊断打到 **stdout**（SessionStart 的 stdout 会进入会话上下文，agent 能读到并转述给用户），行为在任何版本都可预期。
3. **与本仓库设计哲学一致**。README 明确写了「Why warn instead of auto-compress?（压缩应该是主动行为）」，告警而非强制是既有取向。
4. 「要硬失败」的用户诉求用**显式降级声明**满足：知道阈值回退成 8000、知道哪几行要改，比被拦住更有用。
5. 可选增强（本期不做，留作后续）：`MEMORY_LOOP_STRICT_SCHEMA=1` 时 `exit 2`。本期不引入，避免新增配置面。

### 4.3 最小必填字段集合

以「**当前代码/agent 真正消费的字段**」为准，其余只做 WARN，保证不误伤 #2 后续新增字段与用户自定义字段。

**ERROR（视为不可用，按默认值降级）**

| 字段 | 规则 |
|---|---|
| （任意行）缩进 | 含 Tab → 报错（YAML 只允许空格；这是最高频的手改错误） |
| （任意行）结构 | 不符合 `key: value` / `- ` 的行 → 报错并回显该行 |
| （任意行的值）引号 | 单/双引号未闭合 → 报错 |
| `hot_layer` | 缺失，或含有 `sections` 之外的键（绝大多数是缩进错位） |
| `hot_layer.sections` | 缺失 / 为空 / 不是列表 / 列表项不是以 `- name:` 开头 |
| `hot_layer.sections[].name` | 缺失、空、重复 |
| `hot_layer.sections[].max_items` | 缺失、非正整数（如 `lots`、`0`、`-1`） |
| `hot_layer.sections[].format` | 缺失、空 |
| `compression.trigger_chars` | 存在但非正整数（如 `"8k"`）→ **这正是 T-d 的崩点** |
| `compression.keep_recent_decisions` / `keep_recent_completed` | 存在但非整数 |
| 同一映射内重复键 | 报错并给出行号（可捕获「误删 `- name:` 行」这类错位，见 9.2 验证用例 P4） |

**WARN（可用，但可能不是本意）**

- 缺 `version`（当前无消费者，但建议保留以支持未来迁移）
- 某 section 缺 `description`（agent 靠它判断写什么）
- 根级未知键、`compression.*` / section 内未知键（多为拼写错误，如 `max_item:`）
- `keep_recent_*` > 对应 section 的 `max_items`（压缩保留数超过分区上限，逻辑上无意义）
- `compression.trigger_chars` 缺省（默认 8000 生效）

**降级与只读约束**

- 校验失败时**只读**：绝不自动修复、绝不覆盖用户 schema.yaml、绝不回滚到模板（否则会毁掉用户自定义，属红线）。
- 失败后运行时使用内置默认（`trigger_chars=8000`），并在输出中**显式声明**该降级。
- 模板变更只对**新项目**生效（`session-start.sh` 仅在文件不存在时复制），所以校验器必须让「旧版本 schema」也能通过；因此不存在「拿模板结构当死板 schema 卡旧文件」的写法。

### 4.4 输出格式（建议，英文，与现有 hook 输出保持一致）

现有两个脚本的输出全为英文（`[memory-loop] Memory loaded (...)`、`⚠️ MEMORY.md is ...`），`README_CN.md` 只是文档本地化。**保持英文**，避免一个 hook 里中英混排；上限 5 条 + 汇总行：

```
[memory-loop] ⚠️  schema.yaml has 3 problems (lines 19, 20, 21). Running with defaults.
[memory-loop]   ERROR line 19 | hot_layer.sections[Decisions].max_items | must be a positive integer, got: lots
[memory-loop]   ERROR line 21 | hot_layer.sections[Gotchas].format | value is empty
[memory-loop]   WARN  line 37 | compression.trigger_chars | missing, using default 8000
[memory-loop]   Compression threshold fell back to 8000; other sections fall back to template defaults.
[memory-loop]   Re-check after editing: bash scripts/schema.sh --check .claude/memory/schema.yaml
[memory-loop]   Your schema.yaml was not modified.
```

Stop hook 侧不新增独立告警（避免每轮重复刷屏），仅在**体积警告本来就会触发时**追加阈值来源：

```
[memory-loop] ⚠️  MEMORY.md is 11224 chars (threshold: 8000 — default, schema.yaml invalid).
```

---

## 5. 改动范围

| 文件 | 变更 | 规模估计 |
|---|---|---|
| `scripts/schema.sh` | **新增**：`ml_schema_check` / `ml_schema_get` + CLI | ~110 行（awk ~70 + bash 包装 ~40） |
| `scripts/session-start.sh` | 初始化后调用校验，输出诊断块，恒 exit 0 | +6~10 行 |
| `scripts/check-compress.sh` | 阈值取值改用 `ml_schema_get`（替换 yq 分支），非整数兜底 8000，体积警告追加阈值来源 | 改 L16-21、L23 |
| `commands/status.md` | 增加一条「schema 健康」输出项与复检命令提示 | +2 行 |
| `README.md` / `README_CN.md` | `Customizing the schema` 段后加 `Validation` 子节（校验范围、降级行为、复检命令、限界声明） | +15 行/份 |
| `templates/schema.yaml` | 仅在头部注释加一句「本文件在 session 启动时会被校验」 | +1 行 |

不改动：`hooks/hooks.json`（复用现有 SessionStart/Stop 事件，不新增 hook）、`skills/`、`agents/`、`.claude-plugin/`。

---

## 6. 实现步骤

1. **落地 `scripts/schema.sh`**
   - `set -euo pipefail` 加在 wrapper；核心解析用 POSIX awk（不用 `gawk` 扩展、不用 `grep -P`、不用 GNU-only 参数），保证 macOS BSD awk / Linux mawk 均可跑。
   - 逐行解析 + 缩进栈求点分路径；先做行级硬错误（Tab、无法解析、引号未闭合），再做路径级字段校验。
   - 行尾 `\r` 一律剥离（兼容 CRLF 编辑）。
   - `--check` 退出码：0 无 ERROR（可含 WARN），1 有 ERROR。**hook 调用方忽略该退出码**（用 `|| true`），保证不阻断。
   - `--get` 输出去引号、去行内 ` # 注释`、`null` → 空串。
   - 参考原型见附录 A（已跑通 8 个用例，含实现要点与两个已知需要加固的点）。
2. **接入 `session-start.sh`**
   - 位置：在 schema 初始化（L20-22）与 MEMORY.md 注入（L31-39）**之间**。首次初始化出的模板必然合法，不会干扰新用户。
   - 只在 `[ -f "${SCHEMA_FILE}" ]` 时校验；`source "${PLUGIN_ROOT}/scripts/schema.sh"` 后调用 `ml_schema_check`。
   - 诊断打到 **stdout**（进入上下文），并在诊断块前后各留一个空行，避免与 `======= PROJECT MEMORY` 区块粘在一起。
3. **改造 `check-compress.sh`**
   - 删除 `command -v yq` 分支，改为 `THRESHOLD=$(ml_schema_get "${SCHEMA_FILE}" compression.trigger_chars)`；非纯数字或 `<1` 时回落 8000 并置 `invalid=1`。
   - `[ "${CHAR_COUNT}" -gt "${THRESHOLD}" ]` 前保证 `THRESHOLD` 为整数（消除 T-d 的 stderr 泄漏）。
   - 体积警告末尾按 `invalid` 追加 `— default, schema.yaml invalid`。
4. **`commands/status.md`**：增加「schema 校验结果（运行 `bash scripts/schema.sh --check ...`；有效则一行 `schema: OK`，无效则列出 ERROR 行）」。
5. **文档**：README/README_CN 的 `Validation` 子节写清 4 件事——校验什么、何时跑、坏了会怎样降级、如何复检；并声明「这是受限子集校验器，不是完整 YAML 解析器；需要完整校验时可用 `yq -e . <file>` 或 `python3 -c 'import yaml,sys;yaml.safe_load(open(sys.argv[1]))' <file>`」。
6. **自检**：按第 7 节逐条跑，附命令与输出到 issue 回复。

---

## 7. 验证计划（可直接交给测试工程师）

统一准备（`W` 下每例独立目录，避免互相污染）：

```bash
REPO=/path/to/memory-loop
W=$(mktemp -d)
mk() { d="$W/$1"; mkdir -p "$d/.claude/memory"; cp "$REPO/templates/schema.yaml" "$d/.claude/memory/schema.yaml";
       printf '# memory\n## Gotchas\n- a\n' > "$d/.claude/memory/MEMORY.md";
       yes '- filler line' | head -800 >> "$d/.claude/memory/MEMORY.md"; echo "$d"; }
run_session() { CLAUDE_PROJECT_DIR="$1" CLAUDE_PLUGIN_ROOT="$REPO" bash "$REPO/scripts/session-start.sh"; }
run_stop()    { CLAUDE_PROJECT_DIR="$1" bash "$REPO/scripts/check-compress.sh"; }
```

| # | 场景 | 命令 | 断言 |
|---|---|---|---|
| V1 | 模板原样（回归门禁） | `d=$(mk ok); run_session "$d" 2>&1 \| grep -E 'ERROR\|WARN\|fell back'` | **无匹配**（模板必须零诊断）；`run_stop "$d"` 输出含 `threshold: 8000` |
| V2 | Tab 缩进 | `d=$(mk tab); printf 'version: "1.0"\n\nhot_layer:\n\tsections:\n    - name: "X"\n      max_items: 2\n      format: "- y"\n' > "$d/.claude/memory/schema.yaml"; run_session "$d"` | 输出含 `ERROR line 4` 与 `tab`；**退出码 0**；输出仍含 `PROJECT MEMORY`（记忆照常注入） |
| V3 | 缺必填字段 | 删掉 `max_items: 5` 行后 `run_session` | 输出含 `max_items` 且行号落在该 section 范围 |
| V4 | 类型错误（T-d 回归） | `sed -i 's/trigger_chars: 8000/trigger_chars: "8k"/' schema.yaml`；`run_session "$d"`；`run_stop "$d" 2>&1` | session 输出报 `trigger_chars`；**stop 输出不再出现 `integer expression expected`**，且体积警告仍触发并标注 `default, schema.yaml invalid` |
| V5 | 未闭合引号 | 把某 `format:` 改成 `format: "- x` 后 `run_session` | 输出含 `unterminated double quote` + 行号 |
| V6 | 重复 section name | 复制一个 `- name: "Gotchas"` 块后 `run_session` | 输出含 `duplicate section name: Gotchas` + 两处行号 |
| V7 | yq 两态一致性 | 分别在「PATH 无 yq」与「PATH 前置桩 yq」下 `run_stop`，schema 中 `trigger_chars: 20000` | 两种环境结果一致（均为 20000 且不告警）；证明去 yq 后行为不退化 |
| V8 | 首次安装（无 schema） | `mkdir -p $W/fresh/.claude/memory; run_session "$W/fresh"` | 自动复制模板、**无 ERROR/WARN**、`schema.yaml` 已生成 |
| V9 | 只读性 | 校验前后 `shasum "$d/.claude/memory/schema.yaml"` | 哈希不变（程序绝不改写用户文件） |
| V10 | 性能 | `time (for i in $(seq 100); do run_session "$d" >/dev/null; done)` | 单次新增开销 < 50ms（原型 awk 实测 ~5ms/次） |
| V11 | CRLF | `sed -i 's/$/\r/' schema.yaml` 后 `run_session` | 无误报（不因 `\r` 判为无法解析） |
| V12 | 跨平台 awk | 在 macOS（BSD awk）复跑 V1~V8 | 结果与 Linux 一致（本仓库无 CI，需手工留证） |

补充断言（服务验收标准）：

- **A1** 每条 ERROR 都同时含「行号 + 字段路径 + 原因」，不得出现只有一句 `schema invalid` 的无定位输出。
- **A2** 任一失败场景下 `session-start.sh` 退出码恒为 0。
- **A3** 任一失败场景下 MEMORY.md 内容仍完整出现在输出中。

---

## 8. 与 #2 的协调

### 8.1 重叠面

| 文件 | #3 需要改 | #2 需要改 | 冲突等级 |
|---|---|---|---|
| `scripts/check-compress.sh` | 阈值取值改 `ml_schema_get` | 同一处：去 yq、加手动阈值、加预览 | **高（同一段代码）** |
| `README.md` / `README_CN.md` | 加 `Validation` 子节 | `Requirements` 段（yq 可选 → 移除）、压缩触发条件量化 | 中（同章节相邻段） |
| `commands/status.md` | 加 schema 健康项 | 可能加「阈值来源/预览」 | 中 |
| `scripts/schema.sh` | 创建 | 需要 `ml_schema_get` | 低（新增文件） |

### 8.2 建议顺序：**#3 先行，#2 在其上 rebase**

理由：#3 无论如何都要实现「无 yq 的 schema 读取」才能在无 yq 环境拿到阈值，读取器天然属于 #3 的交付物；若 #2 先做，它会先写一份内联读取逻辑，#3 落地时还要重构它，产生二次改动与二次风险。按 #3 先行的效果是：#2 的 diff 收缩为「预览 + 手动阈值 + 文档量化」，只调用 `ml_schema_get`。

### 8.3 若并行推进（或 #2 先合并）的兜底规则

- **单一读法原则**：`check-compress.sh` 内**只允许一处**阈值取值调用。谁先合并谁拥有该实现；后合并方负责替换为 `ml_schema_get`，并在 PR 描述中写明「替换内联读取，行为不变」。
- **函数契约先行**（见 4.1）：`ml_schema_check` / `ml_schema_get` 的签名与返回语义在两边 PR 描述中保持一致，避免同名不同义。
- **阈值优先级**（若 #2 引入环境变量覆盖）：`MEMORY_LOOP_TRIGGER_CHARS` > `schema.yaml: compression.trigger_chars` > `8000`。校验器只校验 schema 内容，不校验环境变量；env 覆盖存在时**不得**因 schema 缺 `trigger_chars` 而报 ERROR（保持 WARN）。
- **冲突热点处理**：`check-compress.sh` 的最终形态固定为「一次取值 → 一次体积比较 → 一次警告（含阈值来源）」。后合并者 rebase 时必须复跑 V1/V4/V7，确保 T-d 的 stderr 泄漏没有回归。
- **README 段落分工**：`Requirements`（yq）只由 #2 改，#3 只新增 `Validation` 子节，减少同段冲突。

### 8.4 语义兼容提醒

#2 会新增压缩相关配置键（如预览行数、手动阈值）。因此本方案的「未知键」一律 **WARN 而非 ERROR**——否则 #2 的合法新键会被 #3 的校验器判死。这是两个 issue 能并行的关键约束，必须写进代码注释与 README。

---

## 9. 风险与回滚

| 风险 | 影响 | 缓解 | 回滚 |
|---|---|---|---|
| R1 校验器误报，每次 session 都刷警告 | 用户被噪音干扰，可能直接卸插件 | 模板必须零诊断（V1 作为门禁）；未知键只 WARN；ERROR 仅限 4.3 的封闭集合 | 把对应规则降级为 WARN 只需改一行 severity；整块移除 = 删 `session-start.sh` 的 1 处调用（`scripts/schema.sh` 是独立新文件，删除不影响 hooks） |
| R2 诊断过长挤占上下文 | SessionStart 输出膨胀 | 最多 5 条 + 汇总 + 复检命令，其余折叠为「还有 N 处，见 --check」 | 调 `MAX_DIAG=3` |
| R3 手写子集解析器漏检（非完整 YAML） | 某些畸形 YAML 仍可能被放过 | 原则是「无法归类即为错误」，不静默；README 声明限界并给出 `yq -e` / `python3` 完整校验替代命令；V2/V5/V6 覆盖高频手改错误 | 文档降级说明即可，不影响会话 |
| R4 与 #2 冲突导致行为漂移 | 阈值读取出现两套逻辑 | 单一读法原则 + 契约先行 + 后合并方复跑 V1/V4/V7 | 以 `check-compress.sh` 最终形态为准，回退到 `ml_schema_get` 单路径 |
| R5 hook 变慢/阻塞 | 会话启动延迟或失败 | 纯 awk ~5ms；恒 `exit 0`；不引入网络/依赖 | 去掉调用即恢复原状 |
| R6 macOS BSD awk 差异 | macOS 用户误报或漏报 | 只用 POSIX 特性；V12 手工在 macOS 复跑并留证 | 若差异不可控，退化为 bash 内建字符串处理（性能足够，V10 有余量） |
| R7 模板与旧用户文件不一致 | 老项目 schema 缺新键被判错 | 校验器不锚定模板结构，只校验 4.3 的必填集合；新增键一律可选 | 同上 |

**发布回滚**：单次 `git revert <commit>` 即可；新增文件 `scripts/schema.sh` 可独立删除；`session-start.sh` 改动 ≤ 10 行、`check-compress.sh` 改动集中在一个 `if` 块，回滚面清晰。无数据迁移、无用户文件改动，**不存在不可逆操作**。

---

## 10. 交给开发前的待确认项（不影响开工）

1. Claude Code 对 `SessionStart` 非 0 退出码的确切处理（本方案不依赖它，开发阶段用 `claude --debug` 确认一次即可，用于文档措辞）。
2. macOS BSD awk 实机验证（V12），因仓库无 CI。
3. 诊断文案语言：本方案建议英文（与现有 hook 输出一致），若产品侧希望中文化，需同时改 `session-start.sh` 既有文案，属额外范围，建议单开。

---

## 附录 A：原型（可行性已验证，供开发参考起点）

约 70 行 POSIX awk，无需 yq / Python。已在本机对 8 个用例实测：模板通过（rc=0）、Tab、`max_items: lots`、`trigger_chars: "8k"`、未闭合引号、无 sections、缩进错位、误删 `- name:` 行 全部 rc=1 且带行号；100 次运行 0.55s（≈5ms/次）。

```awk
function trim(s){ sub(/^[ \t]+/,"",s); sub(/[ \t]+$/,"",s); return s }
function unq(s,  c){ c=substr(s,1,1); if((c=="\""||c=="'") && substr(s,length(s),1)==c) return substr(s,2,length(s)-2); return s }
function err(l,f,m){ printf "ERROR line %d | %s | %s\n", l, f, m; bad=1 }
function warn(l,f,m){ printf "WARN  line %d | %s | %s\n", l, f, m }
function indentof(s,  i){ i=1; while (i<=length(s) && substr(s,i,1)==" ") i++; return i-1 }
function close_item(){
  if (!in_item) return
  if (!item_name_seen) err(item_line,"hot_layer.sections.name","missing 'name:' for this section")
  if (!item_max_seen)  err(item_line,"hot_layer.sections.max_items","missing 'max_items:' for section: " item_name)
  if (!item_fmt_seen)  err(item_line,"hot_layer.sections.format","missing 'format:' for section: " item_name)
  if (!item_desc_seen) warn(item_line,"hot_layer.sections.description","no 'description:' for section: " item_name)
  in_item=0
}
BEGIN{ depth=0; bad=0; sec_count=0; in_item=0; seen_version=0 }
{
  line=$0; sub(/\r$/,"",line)
  if (line ~ /^[[:space:]]*$/) next
  if (line ~ /^[[:space:]]*#/) next
  match(line,/^[ \t]*/); lead=substr(line,1,RLENGTH)
  if (index(lead,"\t")>0) err(NR,"indent","tab character in indentation (YAML requires spaces only)")
  ind=indentof(line); body=trim(line)
  if (depth>0 && ind<=stack_ind[depth]) { while(depth>0 && ind<stack_ind[depth]) depth--; if(depth>0 && ind==stack_ind[depth]) depth-- }
  path=""; for(i=1;i<=depth;i++) path = path (path==""?"":".") stack_key[i]
  if (path!="hot_layer.sections.[]") close_item()
  else if (!in_item) { err(NR,"hot_layer.sections","section keys must appear inside a list item that starts with '- name:'; got: " body); next }
  if (body ~ /^- /) {
    item=trim(substr(body,3)); depth++; stack_ind[depth]=ind; stack_key[depth]="[]"; sec_count++; in_item=1
    item_line=NR; item_name=""; item_name_seen=0; item_max_seen=0; item_fmt_seen=0; item_desc_seen=0
    if (item ~ /^name:/) { n=unq(trim(substr(item,6))); item_name=n; item_name_seen=1
      if (n=="") err(NR,"hot_layer.sections.name","section name is empty")
      else if (n in seen_name) err(NR,"hot_layer.sections.name","duplicate section name: " n)
      else seen_name[n]=NR
    } else if (item != "") err(NR,"hot_layer.sections","first key of a section must be 'name:'")
    next
  }
  if (body !~ /^[A-Za-z0-9_.-]+:/) { err(NR,(path==""?"<root>":path),"cannot parse line: " body); next }
  if (path=="hot_layer.sections") { err(NR,"hot_layer.sections","expected a list item starting with '- name:', got: " body); next }
  k=body; sub(/:.*/,"",k); v=trim(substr(body,length(k)+2)); vv=unq(v)
  if (gsub(/"/,"\"",v) % 2 == 1) err(NR,(path==""?k:path "." k),"unterminated double quote in value")
  full = (path==""? k : path "." k)
  ctx = (path=="hot_layer.sections.[]") ? ("item" sec_count) : (path==""? "root" : path)
  dk = ctx SUBSEP k
  if (dk in seen_key) err(NR,full,"duplicate key '" k "' (previous at line " seen_key[dk] ")")
  else seen_key[dk]=NR
  if (path=="hot_layer" && k!="sections") err(NR,full,"hot_layer only allows 'sections' here — check indentation")
  if (vv=="") { depth++; stack_ind[depth]=ind; stack_key[depth]=k; next }
  if (full=="version") seen_version=1
  else if (full=="compression.trigger_chars") { if (vv !~ /^[0-9]+$/ || vv+0<1) err(NR,full,"must be a positive integer, got: " v) }
  else if (full=="compression.keep_recent_decisions"||full=="compression.keep_recent_completed") { if (vv !~ /^[0-9]+$/) err(NR,full,"must be an integer, got: " v) }
  else if (full=="hot_layer.sections.[].max_items") { item_max_seen=1; if (vv !~ /^[0-9]+$/||vv+0<1) err(NR,full,"must be a positive integer, got: " v) }
  else if (full=="hot_layer.sections.[].name") { item_name=vv; item_name_seen=1; if (vv=="") err(NR,full,"section name is empty"); else if (vv in seen_name) err(NR,full,"duplicate section name: " vv); else seen_name[vv]=NR }
  else if (full=="hot_layer.sections.[].format") { item_fmt_seen=1; if (vv=="") err(NR,full,"format is empty") }
  else if (full=="hot_layer.sections.[].description") { item_desc_seen=1 }
  else if (full=="hot_layer.sections") { if (vv!="") err(NR,full,"must be a list") }
  else if (path=="" && k!="version" && k!="hot_layer" && k!="compression") warn(NR,k,"unknown top-level key")
  else if (path=="hot_layer.sections.[]") warn(NR,full,"unknown section key")
  if (body ~ /^[A-Za-z0-9_.-]+:/) { depth++; stack_ind[depth]=ind; stack_key[depth]=k }
}
END{
  close_item()
  if (!seen_version) warn(0,"version","missing (unused today, but recommended)")
  if (sec_count==0) err(0,"hot_layer.sections","missing or empty — no sections defined")
  exit bad
}
```

原型已知需在正式实现中加固的两点：

1. **误删 `- name:` 行**只能通过「同映射内重复键」间接发现，报错文案应从 `duplicate key` 提升为「该 section 可能缺少 `name:`，请检查第 N 行附近」。建议在 `close_item()` 里加一条：若出现重复键，同时提示缺 `name`。
2. **`hot_layer.sections` 为标量**（如 `sections: []`）时目前报 `must be a list`，但空列表 `[]` 属于合法 YAML 写法，需单独允许并归入「sections 为空」的错误文案，避免文案误导。

（本附录仅为可行性证据与起点，正式实现需配套 bash 包装、`--check`/`--get` CLI、诊断条数上限与 `[memory-loop]` 前缀。）
