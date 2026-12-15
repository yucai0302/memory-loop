---
description: "Compress project memory. Archives older entries from MEMORY.md into archive.md to keep the hot layer lean. Run when memory-loop warns about file size, or preview first with --preview."
argument-hint: "[--preview]"
---

Arguments: `$ARGUMENTS`

## Mode 1 — `--preview` (read-only)

If the arguments contain `--preview`, run the read-only report and show its output:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/memory-report.sh" --preview
```

Rules for preview mode:
- Do **not** invoke the `memory-compressor` agent.
- Do **not** write or edit `MEMORY.md`, `archive.md`, or `schema.yaml`. Preview has zero side effects.
- The preview lists the entries that would be archived, their count, and the projected MEMORY.md size in bytes (`LC_ALL=C` byte counts, same as the Stop hook).
- Entries are selected the same way the compressor selects them: only Decisions and Completed are pruned, keeping the newest `keep_recent_decisions` / `keep_recent_completed` entries; the leading `YYYY-MM-DD` date decides recency, undated entries count as oldest, and later position breaks ties.
- Report the threshold source verbatim. If it says `default 8000`, the schema value is missing or invalid: the priority is `MEMORY_LOOP_TRIGGER_CHARS` → `compression.trigger_chars` → `8000`, and the fallback is shown, never silent.
- Finish by telling the user how to apply it: `/memory-loop:compress`.

## Mode 2 — no arguments (compress)

Invoke the `memory-compressor` agent to compress `.claude/memory/MEMORY.md`.

The agent will:
1. Read the current memory and schema compression settings
2. Move older Decisions and Completed entries to `.claude/memory/archive.md`
3. Rewrite MEMORY.md keeping only recent high-value entries
4. Report what was archived
