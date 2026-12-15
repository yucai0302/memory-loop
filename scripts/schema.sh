#!/usr/bin/env bash
# memory-loop: schema.sh
# Reads and validates the small YAML subset used by .claude/memory/schema.yaml.
#
# Source this file to use ml_schema_check / ml_schema_get, or run it directly:
#   bash scripts/schema.sh --check [schema.yaml]
#   bash scripts/schema.sh --get compression.trigger_chars [schema.yaml]
#
# Design rules:
#   - POSIX awk only, no external dependencies (no yq / python).
#   - Validation is advisory: diagnostics go to stdout and --check always exits 0.
#   - Errors carry a line number and the full field path.
#   - Unknown keys are warnings, never errors.

# Default schema location, matching the hooks' project layout.
ml_schema_default_file() {
  printf '%s/.claude/memory/schema.yaml\n' "${CLAUDE_PROJECT_DIR:-$PWD}"
}

# Run the parser. $1=mode (check|get), $2=file, $3=key, $4=quiet (non-empty suppresses "OK")
_ml_schema_awk() {
  awk -v mode="$1" -v file="$2" -v want="$3" -v quiet="$4" '
  function is_int(s) {
    return s ~ /^[0-9]+$/
  }

  function emit(kind, ln, path, msg) {
    if (mode != "check") return
    if (kind == "ERROR") {
      nerr++
      printf("[memory-loop] %s:%d: ERROR %s: %s\n", file, ln, (path == "" ? "(root)" : path), msg)
    } else {
      nwarn++
      printf("[memory-loop] %s:%d: WARN %s: %s\n", file, ln, (path == "" ? "(root)" : path), msg)
    }
  }

  # Parse a scalar value: remove surrounding quotes, unescape \" inside double
  # quotes, strip an inline comment from plain scalars, and flag unterminated
  # quotes.
  function parse_value(raw,   i, n, c, qc, in_q, out, rest) {
    pval = ""
    perr = ""
    sub(/^[ ]+/, "", raw)
    n = length(raw)

    if (n > 0 && (substr(raw, 1, 1) == "\"" || substr(raw, 1, 1) == "\047")) {
      qc = substr(raw, 1, 1)
      out = ""
      in_q = 1
      for (i = 2; i <= n; i++) {
        c = substr(raw, i, 1)
        if (c == qc) {
          in_q = 0
          rest = substr(raw, i + 1)
          sub(/^[ ]+/, "", rest)
          if (rest != "" && substr(rest, 1, 1) != "#") {
            perr = "unexpected characters after the closing quote"
          }
          break
        }
        if (qc == "\"" && c == "\\" && i < n) {
          i++
          out = out substr(raw, i, 1)
          continue
        }
        out = out c
      }
      if (in_q) {
        perr = "unterminated " (qc == "\"" ? "double" : "single") "-quoted string"
      }
      pval = out
      return out
    }

    # Plain scalar: quotes are literal, a space-prefixed # starts a comment.
    out = ""
    for (i = 1; i <= n; i++) {
      c = substr(raw, i, 1)
      if (c == "#" && (i == 1 || substr(raw, i - 1, 1) == " ")) break
      out = out c
    }
    sub(/[ ]+$/, "", out)
    pval = out
    return out
  }

  function add_path(p, ln, k) {
    if (!(p in has)) {
      order[++npaths] = p
      line[p] = ln
    } else if (ln < line[p]) {
      line[p] = ln
    }
    has[p] = 1
    kind[p] = k
  }

  # Nearest enclosing mapping/list-item path, ignoring trailing scalar entries.
  # Used to locate a tab-indentation error on the field the user actually wrote.
  function context_path(   d) {
    d = depth
    while (d > 0 && skind[d] != "container" && skind[d] != "item") d--
    return spath[d]
  }

  function process_key(parent, key, after, ln, indent,   p, tmp, newblock) {
    p = (parent == "" ? key : parent "." key)
    newblock = 0
    if ((parent SUBSEP key) in seen) {
      # A duplicated block is reported once; its subtree is skipped, so child
      # keys inside it are not reported as duplicates a second time.
      if (!(parent in dup)) {
        emit("ERROR", ln, p, "duplicate key \"" key "\"")
        newblock = 1
      }
      dup[p] = 1
    } else if (parent in dup) {
      dup[p] = 1
    }
    seen[parent SUBSEP key] = 1
    add_path(p, ln, "container")

    tmp = after
    sub(/^[ ]+/, "", tmp)
    if (tmp == "" || tmp ~ /^#/) {
      # Mapping / list container opened by this key.
      depth++
      sind[depth] = indent
      spath[depth] = p
      skind[depth] = "container"
      if (newblock) {
        dup_new = 1
        dup_indent = indent
      }
      return
    }

    parse_value(after)
    val[p] = pval
    kind[p] = "scalar"
    if (perr != "") {
      bad[p] = 1
      badline[p] = ln
      badmsg[p] = perr
      emit("ERROR", ln, p, perr)
    }
    depth++
    sind[depth] = indent
    spath[depth] = p
    skind[depth] = "scalar"
  }

  function known(p) {
    if (p == "version" || p == "hot_layer" || p == "hot_layer.sections" || p == "compression") return 1
    if (p ~ /^hot_layer\.sections\[[0-9]+\]$/) return 1
    if (p ~ /^hot_layer\.sections\[[0-9]+\]\.(name|description|max_items|format)$/) return 1
    if (p ~ /^compression\.(trigger_chars|keep_recent_decisions|keep_recent_completed)$/) return 1
    return 0
  }

  function parent_of(p,   q, i, n, parts) {
    if (p ~ /\[[0-9]+\]$/) {
      sub(/\[[0-9]+\]$/, "", p)
      return p
    }
    n = split(p, parts, ".")
    if (n <= 1) return ""
    q = ""
    for (i = 1; i < n; i++) q = (q == "" ? parts[i] : q "." parts[i])
    return q
  }

  function parent_unknown(p,   q) {
    q = parent_of(p)
    if (q == "" || !(q in has)) return 0
    if (!known(q)) return 1
    return 0
  }

  function summary() {
    if (quiet == "" || nerr > 0 || nwarn > 0) {
      if (nerr == 0 && nwarn == 0) {
        printf("[memory-loop] schema check: OK (%s)\n", file)
      } else {
        printf("[memory-loop] schema check: %d error(s), %d warning(s) in %s\n", nerr, nwarn, file)
      }
    }
  }

  BEGIN {
    depth = 0
    sind[0] = -1
    spath[0] = ""
    skind[0] = "root"
    npaths = 0
    nerr = 0
    nwarn = 0
    parse_broken = 0
    resync = 0
    skipping = 0
    skip_indent = -1
    dup_new = 0
  }

  {
    rawline = $0
    sub(/\r$/, "", rawline)
    if (rawline ~ /^[ \t]*$/) next

    # After a tab-indentation error, skip the affected nested subtree and
    # resynchronize at the next top-level key. This keeps --get able to read
    # later blocks while avoiding a cascade of bogus diagnostics.
    if (resync) {
      rs_indent = 0
      while (substr(rawline, rs_indent + 1, 1) == " ") rs_indent++
      if (substr(rawline, rs_indent + 1, 1) == "\t") next
      if (substr(rawline, rs_indent + 1) ~ /^#/) next
      if (rs_indent > 0) next
      resync = 0
    }

    # Inside a duplicated block: ignore its subtree up to the next sibling.
    if (skipping) {
      skip_cur = 0
      while (substr(rawline, skip_cur + 1, 1) == " ") skip_cur++
      if (skip_cur > skip_indent) next
      # Comments and blank lines do not close the duplicated block.
      if (substr(rawline, skip_cur + 1) ~ /^#/) next
      skipping = 0
    }

    indent = 0
    while (substr(rawline, indent + 1, 1) == " ") indent++
    if (substr(rawline, indent + 1, 1) == "\t") {
      # A tab is an indentation error: report the field path from the current
      # mapping context instead of the popped stack, then stop parsing.
      tab_rest = substr(rawline, indent + 1)
      sub(/^[ \t]+/, "", tab_rest)
      tab_parent = context_path()
      tab_path = tab_parent
      if (tab_rest != "" && tab_rest !~ /^#/) {
        if (match(tab_rest, /^[A-Za-z_][A-Za-z0-9_-]*:/)) {
          tab_key = substr(tab_rest, 1, RLENGTH - 1)
          tab_path = (tab_parent == "" ? tab_key : tab_parent "." tab_key)
        } else if (tab_rest == "-" || substr(tab_rest, 1, 2) == "- ") {
          tab_item = (tab_rest == "-" ? "" : substr(tab_rest, 3))
          tab_list = tab_parent
          if (tab_list ~ /\[[0-9]+\]$/) tab_list = parent_of(tab_list)
          tab_path = tab_list "[" (idx[tab_list] + 0) "]"
          if (match(tab_item, /^[A-Za-z_][A-Za-z0-9_-]*:/)) {
            tab_key = substr(tab_item, 1, RLENGTH - 1)
            tab_path = tab_path "." tab_key
          }
        }
      }
      emit("ERROR", NR, tab_path, "tab character in indentation; use spaces")
      parse_broken = 1
      resync = 1
      next
    }

    rest = substr(rawline, indent + 1)
    if (rest ~ /^#/) next

    is_seq = (rest == "-" || substr(rest, 1, 2) == "- ")

    # Pop deeper levels. A sequence indicator may be aligned with its parent
    # key ("sections:\n- name: ..."), so keep that container on the stack.
    while (depth > 0 && sind[depth] > indent) depth--
    if (is_seq && depth > 0 && sind[depth] == indent && skind[depth] == "item") depth--
    if (!(is_seq && depth > 0 && sind[depth] == indent && skind[depth] == "container")) {
      while (depth > 0 && sind[depth] >= indent) depth--
    }
    parent = spath[depth]
    if (skind[depth] == "scalar") {
      emit("ERROR", NR, parent, "unexpected indentation under a scalar value")
    }
    if (indent % 2 != 0) {
      emit("ERROR", NR, parent, "indentation must be a multiple of 2 spaces")
    }

    if (is_seq) {
      if (parent == "") {
        emit("ERROR", NR, "", "list item is not allowed at the document root")
        next
      }
      item = (rest == "-" ? "" : substr(rest, 3))
      item_index = idx[parent] + 0
      ipath = parent "[" item_index "]"
      idx[parent] = item_index + 1
      itemline[ipath] = NR
      add_path(ipath, NR, "item")
      depth++
      sind[depth] = indent
      spath[depth] = ipath
      skind[depth] = "item"
      if (item != "") {
        if (match(item, /^[A-Za-z_][A-Za-z0-9_-]*:/)) {
          ikey = substr(item, 1, RLENGTH - 1)
          iafter = substr(item, RLENGTH + 1)
          process_key(ipath, ikey, iafter, NR, indent + 2)
          if (dup_new) {
            skipping = 1
            skip_indent = dup_indent
            dup_new = 0
          }
        } else {
          parse_value(item)
          val[ipath] = pval
          kind[ipath] = "scalar"
          if (perr != "") {
            bad[ipath] = 1
            badline[ipath] = NR
            badmsg[ipath] = perr
            emit("ERROR", NR, ipath, perr)
          }
        }
      }
      next
    }

    if (!match(rest, /^[A-Za-z_][A-Za-z0-9_-]*:/)) {
      emit("ERROR", NR, parent, "expected \"key: value\" or \"- item\"")
      next
    }
    key = substr(rest, 1, RLENGTH - 1)
    after = substr(rest, RLENGTH + 1)
    process_key(parent, key, after, NR, indent)
    if (dup_new) {
      skipping = 1
      skip_indent = dup_indent
      dup_new = 0
    }
  }

  END {
    if (mode == "get") {
      if (!(want in has) || kind[want] != "scalar") exit 1
      if (want in bad) {
        printf("%s:%d: ERROR %s: %s\n", file, badline[want], want, badmsg[want]) > "/dev/stderr"
        exit 2
      }
      if (want ~ /^(compression\.trigger_chars|hot_layer\.sections\[[0-9]+\]\.max_items)$/) {
        if (!is_int(val[want])) {
          printf("%s:%d: ERROR %s: expected an integer, got \"%s\"\n", file, line[want], want, val[want]) > "/dev/stderr"
          exit 2
        }
        if ((val[want] + 0) <= 0) {
          printf("%s:%d: ERROR %s: must be greater than 0\n", file, line[want], want) > "/dev/stderr"
          exit 2
        }
      }
      if (want ~ /^compression\.keep_recent_(decisions|completed)$/ && !is_int(val[want])) {
        printf("%s:%d: ERROR %s: expected an integer, got \"%s\"\n", file, line[want], want, val[want]) > "/dev/stderr"
        exit 2
      }
      if (want ~ /^hot_layer\.sections\[[0-9]+\]\.(name|format)$/ && val[want] == "") {
        printf("%s:%d: ERROR %s: must not be empty\n", file, line[want], want) > "/dev/stderr"
        exit 2
      }
      print val[want]
      exit 0
    }

    if (parse_broken) {
      summary()
      exit 0
    }

    # --- Required structure -------------------------------------------------
    if (!("hot_layer" in has)) {
      emit("ERROR", 1, "hot_layer", "missing required mapping")
    } else if (kind["hot_layer"] != "container") {
      emit("ERROR", line["hot_layer"], "hot_layer", "expected a mapping")
    } else if (!("hot_layer.sections" in has)) {
      emit("ERROR", line["hot_layer"], "hot_layer.sections", "missing required list")
    } else if (idx["hot_layer.sections"] + 0 == 0) {
      emit("ERROR", line["hot_layer.sections"], "hot_layer.sections", "must contain at least one section")
    }

    ns = idx["hot_layer.sections"] + 0
    for (i = 0; i < ns; i++) {
      p = "hot_layer.sections[" i "]"
      ln = itemline[p] + 0

      pn = p ".name"
      if (!(pn in has) || kind[pn] != "scalar") {
        emit("ERROR", ln, pn, "missing required field")
      } else if (val[pn] == "") {
        emit("ERROR", line[pn], pn, "must not be empty")
      } else {
        for (j = 0; j < i; j++) {
          qn = "hot_layer.sections[" j "].name"
          if ((qn in has) && kind[qn] == "scalar" && val[qn] == val[pn]) {
            emit("ERROR", line[pn], pn, "duplicate section name \"" val[pn] "\"")
            break
          }
        }
      }

      pm = p ".max_items"
      if (!(pm in has) || kind[pm] != "scalar") {
        emit("ERROR", ln, pm, "missing required field")
      } else if (!is_int(val[pm])) {
        emit("ERROR", line[pm], pm, "expected an integer, got \"" val[pm] "\"")
      } else if ((val[pm] + 0) <= 0) {
        emit("ERROR", line[pm], pm, "must be greater than 0")
      }

      pf = p ".format"
      if (!(pf in has) || kind[pf] != "scalar") {
        emit("ERROR", ln, pf, "missing required field")
      } else if (val[pf] == "") {
        emit("ERROR", line[pf], pf, "must not be empty")
      }

      pd = p ".description"
      if ((pd in has) && kind[pd] == "scalar" && val[pd] == "") {
        emit("WARN", line[pd], pd, "empty description")
      }
    }

    if (!("compression" in has)) {
      emit("ERROR", 1, "compression", "missing required mapping")
    } else {
      ct = "compression.trigger_chars"
      if (!(ct in has) || kind[ct] != "scalar") {
        emit("ERROR", line["compression"], ct, "missing required field")
      } else if (!is_int(val[ct])) {
        emit("ERROR", line[ct], ct, "expected an integer, got \"" val[ct] "\"")
      } else if ((val[ct] + 0) <= 0) {
        emit("ERROR", line[ct], ct, "must be greater than 0")
      }

      cd = "compression.keep_recent_decisions"
      if (!(cd in has) || kind[cd] != "scalar") {
        emit("ERROR", line["compression"], cd, "missing required field")
      } else if (!is_int(val[cd])) {
        emit("ERROR", line[cd], cd, "expected an integer, got \"" val[cd] "\"")
      }

      cc = "compression.keep_recent_completed"
      if (!(cc in has) || kind[cc] != "scalar") {
        emit("ERROR", line["compression"], cc, "missing required field")
      } else if (!is_int(val[cc])) {
        emit("ERROR", line[cc], cc, "expected an integer, got \"" val[cc] "\"")
      }
    }

    # --- Unknown keys are warnings only -------------------------------------
    for (j = 1; j <= npaths; j++) {
      p = order[j]
      if (known(p)) continue
      if (parent_unknown(p)) continue
      emit("WARN", line[p], p, "unknown key")
    }

    summary()
    exit 0
  }
  ' "$2"
}

# Validate a schema file. Always returns 0 so callers can never be blocked.
# $1 = schema file, $2 = "quiet" to hide the summary when the schema is valid.
ml_schema_check() {
  _mls_check_file="${1:-}"
  _mls_check_quiet="${2:-}"
  if [ -z "${_mls_check_file}" ]; then
    echo "[memory-loop] schema check: no schema file given"
    return 0
  fi
  if [ ! -f "${_mls_check_file}" ]; then
    echo "[memory-loop] schema check: file not found: ${_mls_check_file}"
    return 0
  fi
  if [ ! -r "${_mls_check_file}" ]; then
    echo "[memory-loop] schema check: file not readable: ${_mls_check_file}"
    return 0
  fi
  if ! command -v awk >/dev/null 2>&1; then
    echo "[memory-loop] schema check: awk not found; skipping validation"
    return 0
  fi
  _ml_schema_awk check "${_mls_check_file}" "" "${_mls_check_quiet}"
  return 0
}

# Read a scalar value from a schema file.
# Returns 0 and prints the value when found, 1 when missing, 2 when invalid
# (invalid values also print a line+path diagnostic to stderr).
ml_schema_get() {
  _mls_get_file="${1:-}"
  _mls_get_key="${2:-}"
  if [ -z "${_mls_get_file}" ] || [ -z "${_mls_get_key}" ]; then
    return 1
  fi
  if [ ! -f "${_mls_get_file}" ] || [ ! -r "${_mls_get_file}" ]; then
    return 1
  fi
  if ! command -v awk >/dev/null 2>&1; then
    return 1
  fi
  _ml_schema_awk get "${_mls_get_file}" "${_mls_get_key}" ""
}

ml_schema_usage() {
  cat <<'EOF'
Usage:
  schema.sh --check [schema.yaml]
  schema.sh --get <key.path> [schema.yaml]

Keys use dot/bracket paths, e.g. compression.trigger_chars or
hot_layer.sections[0].name. --check never fails (exit 0).
EOF
}

ml_schema_main() {
  _mls_cmd="${1:-}"
  case "${_mls_cmd}" in
    --check)
      ml_schema_check "${2:-$(ml_schema_default_file)}"
      ;;
    --get)
      if [ -z "${2:-}" ]; then
        echo "schema.sh: --get requires a key path" >&2
        ml_schema_usage >&2
        return 2
      fi
      ml_schema_get "${3:-$(ml_schema_default_file)}" "$2"
      ;;
    -h|--help)
      ml_schema_usage
      ;;
    "")
      ml_schema_usage
      ;;
    *)
      # Treat a bare argument as a schema path, for convenience.
      ml_schema_check "$1"
      ;;
  esac
}

# Execute when run directly; stay silent when sourced by hooks.
if [ "${0##*/}" = "schema.sh" ]; then
  ml_schema_main "$@"
  exit $?
fi
:
