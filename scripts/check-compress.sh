#!/usr/bin/env bash
# memory-loop: check-compress.sh
# Runs at every Stop event.
# Warns the user when MEMORY.md is getting large and compression is recommended.
# The warning states the size, how far it is over the threshold, the percentage
# used, where the threshold came from, and how to preview the archive.

set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MEMORY_FILE="${CLAUDE_PROJECT_DIR}/.claude/memory/MEMORY.md"

# If no memory file yet, nothing to check.
[ -f "${MEMORY_FILE}" ] || exit 0

# shellcheck source=scripts/schema.sh
. "${SCRIPT_DIR}/schema.sh"
# shellcheck source=scripts/memory-report.sh
. "${SCRIPT_DIR}/memory-report.sh"

# Threshold priority: MEMORY_LOOP_TRIGGER_CHARS env > schema.yaml > 8000.
# Resolution is shared with memory-report.sh so the hook and /status agree.
ml_report_resolve_threshold

# A fallback to the default threshold is never silent.
_ml_report_emit_notes "${ML_THRESHOLD_NOTE}" "⚠️ "

BYTES=$(ml_report_bytes "${MEMORY_FILE}")

if [ "${BYTES}" -gt "${ML_THRESHOLD}" ]; then
  OVER=$((BYTES - ML_THRESHOLD))
  PERCENT=$(ml_report_percent "${BYTES}" "${ML_THRESHOLD}")
  echo ""
  echo "[memory-loop] ⚠️  MEMORY.md is ${BYTES} bytes, ${OVER} over the ${ML_THRESHOLD}-byte threshold (${PERCENT}% used)."
  echo "[memory-loop]    Threshold source: ${ML_THRESHOLD_SOURCE}."
  echo "[memory-loop]    Preview what would be archived: /memory-loop:compress --preview"
  echo "[memory-loop]    Archive older entries: /memory-loop:compress"
  echo ""
fi
