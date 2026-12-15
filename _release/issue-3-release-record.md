# memory-loop #3 发布记录与发布说明

- 仓库：`yucai0302/memory-loop`（https://github.com/yucai0302/memory-loop）
- Issue：https://github.com/yucai0302/memory-loop/issues/3
- 基线：`main@4ac0d23`
- 发布分支：`fix/issue-3-schema-validation`，HEAD `c124009`
- 合并方式：Pull Request [#4](https://github.com/yucai0302/memory-loop/pull/4) → merge commit（未 squash、未 rebase、未 force push）
- 合并后 `main`：`bb2fec550284d030f1e64c60d7e7b11f317d4800`
- 合并提交父：`4ac0d23`（main 基线）+ `c124009`（修复分支 HEAD）
- 合并时间：2026-12-15T02:49:32Z（10:49:32 +08:00）
- 合并后分支：`fix/issue-3-schema-validation` 保留在远端，未删除

---

## 一、发布说明（可对外引用）

### 建议版本号：v1.1.0

仓库当前无版本文件（无 `package.json` / `pyproject.toml` / `plugin.json` 中的 version 字段），无 CHANGELOG、无 tag 与 release 记录；仅 `README.md` / `README_CN.md` 顶部有 `1.0.0` 静态徽章。为保持本次发布的文件范围与已验证的 5 个文件一致，**未改动版本徽章**。徽章升到 `1.1.0` 或打 `v1.1.0` tag 可作为独立后续动作，需另行确认。

### 变更内容

1. **新增加载时校验**：新增 `scripts/schema.sh`，提供可 `source` 的 `ml_schema_check` / `ml_schema_get` 库，以及 `--check` / `--get` 两个 CLI 入口；纯 bash + POSIX awk，不引入新依赖。
2. **友好错误提示**：`scripts/session-start.sh` 在会话启动阶段校验 `schema.yaml`，诊断按 `文件:行号: 级别 字段路径: 原因` 输出，并给出 error / warning 汇总。校验为 advisory：不阻塞会话，`MEMORY.md` 仍照常注入，`--check` 恒以 `0` 退出。
3. **压缩阈值取值可靠化**：`scripts/check-compress.sh` 由 `yq` 改为 `ml_schema_get`；优先级为 `MEMORY_LOOP_TRIGGER_CHARS` 环境变量 → `compression.trigger_chars` → `8000`。阈值非法时回落到 `8000`，不再静默跳过体积告警。
4. **移除 `yq` 依赖**：同步更新 README 的依赖说明（删除 `brew install yq` / `snap install yq` 指引），改为只需 bash 与 POSIX `awk`。
5. **文档**：`README.md` / `README_CN.md` 新增 “Validation and errors” 章节、CLI 用法与阈值解析顺序说明。

### 影响模块

| 文件 | 变更 |
| --- | --- |
| `scripts/schema.sh` | 新增（校验库 + CLI） |
| `scripts/session-start.sh` | SessionStart hook 增加 schema 校验 |
| `scripts/check-compress.sh` | Stop hook 改用 `ml_schema_get`，去 `yq` |
| `README.md` / `README_CN.md` | 文档与依赖说明 |

`hooks/hooks.json` 未改动，hook 注册与调用路径不变。无配置格式变更、无数据迁移。

### 验证情况

- 坏 schema 用例 15 例、`check-compress` 14 例、`session-start` 7 例全部通过。
- 误报 R1（对齐序列）、R2（引号字面值）、R3（缩进级联）全部消除。
- `9e96990` 与 `c124009` 对 33 个夹具对比，13 个差异全部落在目标修复场景，无范围外行为漂移。
- 合计 168 条断言零失败。
- 发布前冒烟（本次发布阶段在 `c124009` 工作树复跑）：三个脚本 `bash -n` 通过；`--check templates/schema.yaml` 输出 `schema check: OK`；构造坏 schema 输出 2 error / 3 warning 且退出码 0（advisory 设计）；`--get version` 返回 `1.0`（exit 0）、缺失键返回 exit 1。

### 已知限制

- 仅在 Linux + mawk 实测，BSD awk / macOS 未覆盖。
- 非 Tab 的 3 空格奇数缩进仍会级联报错（既有行为，超出本 issue 范围）。
- `--check` 为 advisory 设计，恒以 0 退出，错误需读取输出判断；需要失败退出码时使用 `--get`。
- 仓库本身无 CI，验证依赖人工脚本执行。

### 升级与回滚

- 升级：拉取 `main` 即可，无需改配置；已有 `schema.yaml` 会被新校验覆盖检查，仅输出提示，不修改文件。
- 回滚：`git revert -m 1 bb2fec5`（使用 revert 合并提交，不使用 `reset` / `force push`）。

---

## 二、发布记录（可追溯）

| 项目 | 内容 |
| --- | --- |
| 目标仓库 | `yucai0302/memory-loop`（仅此仓库，未触碰 legacy2mcp / night-shift） |
| 推送分支 | 无新增推送；`fix/issue-3-schema-validation` 此前已在远端 `c124009` |
| PR | [#4](https://github.com/yucai0302/memory-loop/pull/4) `fix(schema): validate schema.yaml at load time and drop yq dependency (#3)`，状态 MERGED |
| 合并前检查 | `mergeable=MERGEABLE`、`mergeStateStatus=CLEAN`；分支保护详情接口返回 403（token 无 branch_protection 读取权限），因此保护规则以「走 PR + merge commit」方式规避风险，未做直推 |
| 合并提交 | `bb2fec5`，parents `4ac0d23` + `c124009` |
| 合并后 main | `bb2fec550284d030f1e64c60d7e7b11f317d4800` |
| 合并后校验 | `git diff --name-status 4ac0d23 origin/main` 仅 5 项：`M README.md`、`M README_CN.md`、`M scripts/check-compress.sh`、`A scripts/schema.sh`、`M scripts/session-start.sh`；合计 654 插入 / 15 删除，未波及其他文件 |
| 版本描述 | 见上方「发布说明」，建议版本 v1.1.0；仓库无版本文件，未改动版本徽章与 tag |
| issue 回复 | 本阶段不执行，交由下一阶段单独回复（署名「nightshift 自动处理」） |
| 红线核对 | 未 force push、未绕过分支保护、未操作其他仓库、未触碰生产密钥或外部副作用 |
