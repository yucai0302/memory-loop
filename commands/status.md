---
description: "Show project memory status: file size, compression threshold and its source, section counts, and whether compression is recommended."
---

Start with the read-only report, which is the authoritative source for the size and threshold numbers:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/memory-report.sh" --status
```

Then read `.claude/memory/MEMORY.md`, `.claude/memory/schema.yaml` and `.claude/memory/archive.md`, and report:

1. The status output: MEMORY.md bytes, the threshold, how far it is over or under, and the threshold source
2. Number of entries in each section vs max_items limits
3. Whether archive.md exists and how large it is
4. A recommendation: "Memory is healthy" or "Compression recommended — run /memory-loop:compress"
5. When over the threshold, add one line: "Preview what would be archived: /memory-loop:compress --preview"

Keep the report concise, one line per section. This command is read-only: never modify any memory file.
