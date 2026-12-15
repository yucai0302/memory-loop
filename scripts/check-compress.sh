#!/usr/bin/env bash
# memory-loop: check-compress.sh
# Runs at every Stop event.
# Warns the user when MEMORY.md is getting large and compression is recommended.

set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MEMORY_FILE="${CLAUDE_PROJECT_DIR}/.claude/memory/MEMORY.md"
SCHEMA_FILE="${CLAUDE_PROJECT_DIR}/.claude/memory/schema.yaml"

# If no memory file yet, nothing to check.
[ -f "${MEMORY_FILE}" ] || exit 0

# shellcheck source=scripts/schema.sh
. "${SCRIPT_DIR}/schema.sh"

CHAR_COUNT=$(wc -c < "${MEMORY_FILE}")

# Threshold priority: MEMORY_LOOP_TRIGGER_CHARS env > schema.yaml > 8000.
THRESHOLD=""
ENV_THRESHOLD="${MEMORY_LOOP_TRIGGER_CHARS:-}"
if [ -n "${ENV_THRESHOLD}" ]; then
  case "${ENV_THRESHOLD}" in
    *[!0-9]*)
      echo "[memory-loop] ⚠️  Ignoring MEMORY_LOOP_TRIGGER_CHARS='${ENV_THRESHOLD}' (expected a positive integer)."
      ;;
    *)
      if [ "${ENV_THRESHOLD}" -gt 0 ]; then
        THRESHOLD="${ENV_THRESHOLD}"
      else
        echo "[memory-loop] ⚠️  Ignoring MEMORY_LOOP_TRIGGER_CHARS='${ENV_THRESHOLD}' (must be greater than 0)."
      fi
      ;;
  esac
fi

if [ -z "${THRESHOLD}" ] && [ -f "${SCHEMA_FILE}" ]; then
  if VAL=$(ml_schema_get "${SCHEMA_FILE}" "compression.trigger_chars" 2>&1); then
    THRESHOLD="${VAL}"
  else
    RC=$?
    case "${RC}" in
      1)
        echo "[memory-loop] ⚠️  schema.yaml has no compression.trigger_chars; using the default threshold of 8000."
        ;;
      2)
        echo "[memory-loop] ⚠️  ${VAL}"
        echo "[memory-loop]    Fix the schema; using the default threshold of 8000."
        ;;
      *)
        echo "[memory-loop] ⚠️  Could not read compression.trigger_chars; using the default threshold of 8000."
        ;;
    esac
  fi
fi

THRESHOLD="${THRESHOLD:-8000}"

if [ "${CHAR_COUNT}" -gt "${THRESHOLD}" ]; then
  echo ""
  echo "[memory-loop] ⚠️  MEMORY.md is ${CHAR_COUNT} chars (threshold: ${THRESHOLD})."
  echo "[memory-loop] Run /memory-loop:compress to archive older entries and keep the hot layer lean."
  echo ""
fi
