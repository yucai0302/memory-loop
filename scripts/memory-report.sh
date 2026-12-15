#!/usr/bin/env bash
# memory-loop: memory-report.sh
# Read-only report of MEMORY.md size against the compression threshold, plus a
# preview of what /memory-loop:compress would archive.
#
# Usage:
#   bash scripts/memory-report.sh --status
#   bash scripts/memory-report.sh --preview
#
# Layout and configuration match the hooks:
#   CLAUDE_PROJECT_DIR         project root (defaults to $PWD)
#   MEMORY_LOOP_TRIGGER_CHARS  manual threshold override (positive integer)
#   .claude/memory/schema.yaml compression.trigger_chars / keep_recent_*
#
# Design rules:
#   - Read-only: never writes MEMORY.md, archive.md or schema.yaml.
#   - Threshold priority: env > schema.yaml > 8000, and the source is reported.
#   - Threshold parsing is delegated to scripts/schema.sh (ml_schema_get); this
#     script never parses YAML itself.
#   - Byte counts use LC_ALL=C so multi-byte characters count as bytes, exactly
#     like `wc -c` in the Stop hook.
#   - POSIX awk only, no external dependencies.

ML_REPORT_DEFAULT_THRESHOLD=8000
ML_REPORT_DEFAULT_KEEP_DECISIONS=5
ML_REPORT_DEFAULT_KEEP_COMPLETED=3

ml_report_memory_file() {
  printf '%s/.claude/memory/MEMORY.md\n' "${CLAUDE_PROJECT_DIR:-$PWD}"
}

ml_report_schema_file() {
  printf '%s/.claude/memory/schema.yaml\n' "${CLAUDE_PROJECT_DIR:-$PWD}"
}

# Byte count of a file, without leading padding (BSD wc pads its output).
ml_report_bytes() {
  local file="${1:-}"
  if [ ! -f "${file}" ]; then
    printf '0\n'
    return 0
  fi
  LC_ALL=C wc -c < "${file}" | tr -d '[:space:]'
}

# Percentage of the threshold used by $1 bytes, one decimal.
ml_report_percent() {
  awk -v used="$1" -v limit="$2" 'BEGIN {
    if (limit + 0 <= 0) { print "0.0"; exit }
    printf "%.1f", used * 100 / limit
  }'
}

# Append a line to the pending note buffer (newline separated).
_ml_report_note_add() {
  if [ -n "${ML_THRESHOLD_NOTE}" ]; then
    ML_THRESHOLD_NOTE="${ML_THRESHOLD_NOTE}
$1"
  else
    ML_THRESHOLD_NOTE="$1"
  fi
}

# Print newline-separated notes with a caller-chosen label.
_ml_report_emit_notes() {
  local text="${1:-}" label="${2:-note:}" note
  [ -n "${text}" ] || return 0
  while IFS= read -r note; do
    [ -n "${note}" ] || continue
    printf '[memory-loop] %s %s\n' "${label}" "${note}"
  done <<< "${text}"
}

# Resolve the compression threshold.
# Sets ML_THRESHOLD, ML_THRESHOLD_SOURCE and ML_THRESHOLD_NOTE.
# Fallbacks are never silent: every downgrade adds a note with its source.
ml_report_resolve_threshold() {
  local schema_file env_value diagnostic status
  ML_THRESHOLD=""
  ML_THRESHOLD_SOURCE=""
  ML_THRESHOLD_NOTE=""
  schema_file=$(ml_report_schema_file)
  env_value="${MEMORY_LOOP_TRIGGER_CHARS:-}"

  if [ -n "${env_value}" ]; then
    case "${env_value}" in
      *[!0-9]*)
        _ml_report_note_add "Ignoring MEMORY_LOOP_TRIGGER_CHARS='${env_value}' (expected a positive integer)."
        ;;
      *)
        if [ "${env_value}" -gt 0 ]; then
          ML_THRESHOLD="${env_value}"
          ML_THRESHOLD_SOURCE="env MEMORY_LOOP_TRIGGER_CHARS"
        else
          _ml_report_note_add "Ignoring MEMORY_LOOP_TRIGGER_CHARS='${env_value}' (must be greater than 0)."
        fi
        ;;
    esac
  fi

  if [ -z "${ML_THRESHOLD}" ]; then
    if [ ! -f "${schema_file}" ]; then
      _ml_report_note_add "No schema at ${schema_file}; using the default threshold of ${ML_REPORT_DEFAULT_THRESHOLD}."
    elif diagnostic=$(ml_schema_get "${schema_file}" "compression.trigger_chars" 2>&1); then
      ML_THRESHOLD="${diagnostic}"
      ML_THRESHOLD_SOURCE="schema ${schema_file} (compression.trigger_chars)"
    else
      status=$?
      case "${status}" in
        1)
          _ml_report_note_add "schema.yaml has no compression.trigger_chars; using the default threshold of ${ML_REPORT_DEFAULT_THRESHOLD}."
          ;;
        2)
          _ml_report_note_add "${diagnostic}"
          _ml_report_note_add "Fix the schema; using the default threshold of ${ML_REPORT_DEFAULT_THRESHOLD}."
          ;;
        *)
          _ml_report_note_add "Could not read compression.trigger_chars; using the default threshold of ${ML_REPORT_DEFAULT_THRESHOLD}."
          ;;
      esac
    fi
  fi

  if [ -z "${ML_THRESHOLD}" ]; then
    ML_THRESHOLD="${ML_REPORT_DEFAULT_THRESHOLD}"
    ML_THRESHOLD_SOURCE="default ${ML_REPORT_DEFAULT_THRESHOLD}"
  fi
}

# Read a keep_recent_* setting into ML_KEEP_RECENT. $1 = schema key, $2 = default.
# Missing or invalid values fall back to $2 with a note, never silently.
# The value travels through a global instead of stdout because a command
# substitution would run this function in a subshell and swallow its note.
ml_report_keep_recent() {
  local schema_file value
  ML_KEEP_RECENT="$2"
  schema_file=$(ml_report_schema_file)
  if [ ! -f "${schema_file}" ]; then
    return 0
  fi
  if value=$(ml_schema_get "${schema_file}" "$1" 2>&1); then
    case "${value}" in
      ''|*[!0-9]*)
        _ml_report_note_add "${1} is not an integer (\"${value}\"); using the default of $2."
        return 0
        ;;
      *)
        ML_KEEP_RECENT="${value}"
        return 0
        ;;
    esac
  fi
  _ml_report_note_add "schema.yaml has no usable ${1}; using the default of $2."
  return 0
}

# True when the file's last byte is a newline (so byte math can be exact).
_ml_report_ends_with_newline() {
  local file="${1:-}"
  if [ ! -s "${file}" ]; then
    return 0
  fi
  [ "$(tail -c 1 "${file}" | wc -l)" -eq 1 ]
}

# Scan MEMORY.md and print machine-readable preview facts:
#   META <total_bytes> <kept_bytes> <removed_entries>
#   SEC decisions <total> <keep> <removed>
#   ENT decisions <entry text>
#   SEC completed ...
#   ENT completed ...
#
# Archive rule (mirrors agents/memory-compressor.md): only Decisions and
# Completed are pruned. The newest N entries stay, where "newest" is the
# leading YYYY-MM-DD date when present, undated entries rank oldest, and a
# later position in the file breaks ties. Everything else is archived.
# $1 file, $2 keep_recent_decisions, $3 keep_recent_completed, $4 final newline (0/1)
ml_report_scan() {
  LC_ALL=C awk -v keep_dec="$2" -v keep_comp="$3" -v final_nl="$4" '
  function trim(s) {
    sub(/^[ \t]+/, "", s)
    sub(/[ \t]+$/, "", s)
    return s
  }

  function leading_date(s,   d) {
    if (match(s, /^-[ \t]+[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)) {
      d = substr(s, RSTART, RLENGTH)
      sub(/^-[ \t]+/, "", d)
      return d
    }
    return ""
  }

  # True when entry a is more recent than entry b.
  function more_recent(a, b) {
    if (ent_date[a] != "" && ent_date[b] != "") {
      if (ent_date[a] > ent_date[b]) return 1
      if (ent_date[a] < ent_date[b]) return 0
      return a > b
    }
    if (ent_date[a] != "") return 1
    if (ent_date[b] != "") return 0
    return a > b
  }

  # Mark entries not in the newest `keep` as removed; returns removed count.
  function mark_removed(list, count, keep,   i, j, cur, kept, removed_n) {
    for (i = 2; i <= count; i++) {
      cur = list[i]
      j = i - 1
      while (j >= 1 && more_recent(cur, list[j])) {
        list[j + 1] = list[j]
        j--
      }
      list[j + 1] = cur
    }
    removed_n = 0
    kept = (keep == "" ? 0 : keep + 0)
    for (i = 1; i <= count; i++) {
      if (i > kept) {
        gone[list[i]] = 1
        removed_n++
      }
    }
    return removed_n
  }

  BEGIN {
    sec = ""
    ne = 0
    in_entry = 0
  }

  {
    raw[NR] = $0
    line = $0
    sub(/\r$/, "", line)

    if (line ~ /^##[ \t]+/) {
      sec = trim(substr(line, 4))
      in_entry = 0
      next
    }
    if (line ~ /^#/) {
      in_entry = 0
      next
    }
    if (line ~ /^[ \t]*$/) {
      in_entry = 0
      next
    }
    if (line ~ /^-[ \t]/) {
      ne++
      in_entry = ne
      ent_sec[ne] = sec
      ent_text[ne] = trim(line)
      ent_date[ne] = leading_date(line)
      ent_of[NR] = ne
      next
    }
    if (in_entry) ent_of[NR] = in_entry
  }

  END {
    nd = 0
    nc = 0
    for (i = 1; i <= ne; i++) {
      s = tolower(ent_sec[i])
      if (s == "decisions") {
        nd++
        dec[nd] = i
      } else if (s == "completed") {
        nc++
        comp[nc] = i
      }
    }

    dec_removed = mark_removed(dec, nd, keep_dec)
    comp_removed = mark_removed(comp, nc, keep_comp)

    total_bytes = 0
    kept_bytes = 0
    for (i = 1; i <= NR; i++) {
      total_bytes += length(raw[i]) + 1
      if (ent_of[i] == 0 || !(ent_of[i] in gone)) {
        kept_bytes += length(raw[i]) + 1
      }
    }
    if (final_nl == 0) {
      total_bytes--
      if (NR > 0 && (ent_of[NR] == 0 || !(ent_of[NR] in gone))) kept_bytes--
    }
    if (kept_bytes < 0) kept_bytes = 0

    printf("META %d %d %d\n", total_bytes, kept_bytes, dec_removed + comp_removed)
    printf("SEC decisions %d %d %d\n", nd, (nd - dec_removed), dec_removed)
    for (i = 1; i <= ne; i++) {
      if ((i in gone) && tolower(ent_sec[i]) == "decisions") {
        printf("ENT decisions %s\n", ent_text[i])
      }
    }
    printf("SEC completed %d %d %d\n", nc, (nc - comp_removed), comp_removed)
    for (i = 1; i <= ne; i++) {
      if ((i in gone) && tolower(ent_sec[i]) == "completed") {
        printf("ENT completed %s\n", ent_text[i])
      }
    }
  }
  ' "$1"
}

ml_report_status() {
  local memory_file bytes threshold source over left percent
  memory_file=$(ml_report_memory_file)

  if [ ! -f "${memory_file}" ]; then
    printf '[memory-loop] No MEMORY.md at %s; nothing to report.\n' "${memory_file}"
    return 0
  fi

  ml_report_resolve_threshold
  ml_report_keep_recent "compression.keep_recent_decisions" "${ML_REPORT_DEFAULT_KEEP_DECISIONS}"
  ml_report_keep_recent "compression.keep_recent_completed" "${ML_REPORT_DEFAULT_KEEP_COMPLETED}"
  _ml_report_emit_notes "${ML_THRESHOLD_NOTE}" "note:"

  bytes=$(ml_report_bytes "${memory_file}")
  threshold="${ML_THRESHOLD}"
  source="${ML_THRESHOLD_SOURCE}"
  percent=$(ml_report_percent "${bytes}" "${threshold}")

  printf '[memory-loop] MEMORY.md: %s bytes\n' "${bytes}"
  printf '[memory-loop] Compression threshold: %s bytes (source: %s)\n' "${threshold}" "${source}"

  if [ "${bytes}" -gt "${threshold}" ]; then
    over=$((bytes - threshold))
    printf '[memory-loop] Over threshold by %s bytes (%s%% of the threshold used).\n' "${over}" "${percent}"
    printf '[memory-loop] Preview what would be archived: /memory-loop:compress --preview\n'
  else
    left=$((threshold - bytes))
    printf '[memory-loop] Within threshold: %s bytes left (%s%% of the threshold used).\n' "${left}" "${percent}"
    printf '[memory-loop] Preview of a future compression: /memory-loop:compress --preview\n'
  fi
}

ml_report_preview() {
  local memory_file keep_dec keep_comp final_nl
  local line total_bytes kept_bytes removed_total
  local dec_total dec_keep dec_removed comp_total comp_keep comp_removed
  local bytes threshold percent saved
  local dec_entries comp_entries

  memory_file=$(ml_report_memory_file)
  if [ ! -f "${memory_file}" ]; then
    printf '[memory-loop] No MEMORY.md at %s; nothing to preview.\n' "${memory_file}"
    return 0
  fi

  ml_report_resolve_threshold
  ml_report_keep_recent "compression.keep_recent_decisions" "${ML_REPORT_DEFAULT_KEEP_DECISIONS}"
  keep_dec="${ML_KEEP_RECENT}"
  ml_report_keep_recent "compression.keep_recent_completed" "${ML_REPORT_DEFAULT_KEEP_COMPLETED}"
  keep_comp="${ML_KEEP_RECENT}"

  if _ml_report_ends_with_newline "${memory_file}"; then
    final_nl=1
  else
    final_nl=0
  fi

  total_bytes=0
  kept_bytes=0
  removed_total=0
  dec_total=0
  dec_keep=0
  dec_removed=0
  comp_total=0
  comp_keep=0
  comp_removed=0
  dec_entries=""
  comp_entries=""

  while IFS= read -r line; do
    case "${line}" in
      "META "*)
        set -- ${line}
        total_bytes="$2"
        kept_bytes="$3"
        removed_total="$4"
        ;;
      "SEC "*)
        set -- ${line}
        case "$2" in
          decisions)
            dec_total="$3"
            dec_keep="$4"
            dec_removed="$5"
            ;;
          completed)
            comp_total="$3"
            comp_keep="$4"
            comp_removed="$5"
            ;;
        esac
        ;;
      "ENT decisions "*)
        dec_entries="${dec_entries}${line#ENT decisions }"$'\n'
        ;;
      "ENT completed "*)
        comp_entries="${comp_entries}${line#ENT completed }"$'\n'
        ;;
    esac
  done < <(ml_report_scan "${memory_file}" "${keep_dec}" "${keep_comp}" "${final_nl}")

  bytes="${total_bytes}"
  threshold="${ML_THRESHOLD}"
  percent=$(ml_report_percent "${bytes}" "${threshold}")

  _ml_report_emit_notes "${ML_THRESHOLD_NOTE}" "note:"

  printf '[memory-loop] Preview (read-only): nothing is written to MEMORY.md or archive.md.\n'
  printf '[memory-loop] MEMORY.md: %s bytes | threshold: %s bytes (source: %s)\n' "${bytes}" "${threshold}" "${ML_THRESHOLD_SOURCE}"
  if [ "${bytes}" -gt "${threshold}" ]; then
    printf '[memory-loop] Currently over threshold by %s bytes (%s%% used).\n' "$((bytes - threshold))" "${percent}"
  else
    printf '[memory-loop] Currently within threshold (%s%% used); compression is optional.\n' "${percent}"
  fi

  ml_report_preview_section "Decisions" "${dec_total}" "${dec_keep}" "${dec_removed}" "${keep_dec}" "${dec_entries}"
  ml_report_preview_section "Completed" "${comp_total}" "${comp_keep}" "${comp_removed}" "${keep_comp}" "${comp_entries}"

  if [ "${removed_total}" -gt 0 ]; then
    saved=$((bytes - kept_bytes))
    printf '[memory-loop] Result: %s entries archived, MEMORY.md %s -> %s bytes (-%s).\n' \
      "${removed_total}" "${bytes}" "${kept_bytes}" "${saved}"
    printf '[memory-loop] Apply with /memory-loop:compress (this preview changed nothing).\n'
  else
    printf '[memory-loop] Result: nothing would be archived; MEMORY.md would stay at %s bytes.\n' "${bytes}"
    printf '[memory-loop] Nothing to do. Re-run the preview after more entries accumulate.\n'
  fi
}

# Print one archivable section of the preview.
# $1 name, $2 total, $3 kept, $4 removed, $5 keep setting, $6 newline-separated entries
ml_report_preview_section() {
  local name="$1" total="$2" kept="$3" removed="$4" keep_setting="$5"
  local entries="$6" entry

  if [ "${total}" -eq 0 ]; then
    printf '%s: no entries.\n' "${name}"
    return 0
  fi
  if [ "${removed}" -eq 0 ]; then
    printf '%s: %s entries, keep %s newest (keep_recent=%s), nothing to archive.\n' \
      "${name}" "${total}" "${kept}" "${keep_setting}"
    return 0
  fi
  printf '%s: %s entries, keep %s newest (keep_recent=%s), archive %s:\n' \
    "${name}" "${total}" "${kept}" "${keep_setting}" "${removed}"
  while IFS= read -r entry; do
    [ -n "${entry}" ] || continue
    printf '  %s\n' "${entry}"
  done <<< "${entries}"
}

ml_report_usage() {
  cat <<'EOF'
Usage:
  memory-report.sh --status    MEMORY.md size, threshold, headroom, threshold source
  memory-report.sh --preview   read-only list of entries compression would archive

Threshold priority: MEMORY_LOOP_TRIGGER_CHARS env > schema.yaml
compression.trigger_chars > 8000. Both modes are read-only.
EOF
}

ml_report_main() {
  case "${1:-}" in
    --status)
      ml_report_status
      ;;
    --preview)
      ml_report_preview
      ;;
    -h|--help)
      ml_report_usage
      ;;
    "")
      ml_report_usage >&2
      return 2
      ;;
    *)
      printf 'memory-report.sh: unknown option: %s\n' "$1" >&2
      ml_report_usage >&2
      return 2
      ;;
  esac
}

# Execute when run directly; stay silent when sourced by check-compress.sh.
if [ "${0##*/}" = "memory-report.sh" ]; then
  # shellcheck source=scripts/schema.sh
  . "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/schema.sh"
  ml_report_main "$@"
  exit $?
fi
:
