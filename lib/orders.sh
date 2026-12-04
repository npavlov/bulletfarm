# shellcheck shell=bash
# lib/orders.sh — Witness review orders: one file per watched repository.
#
# A review order is a gc order file in the city, <city>/orders/review-*.toml.
# Its [order] table is gc's own (trigger, interval, enabled, exec); its
# [review] tables are Bullet Farm's (forge, repository, mode, filters, caps).
# docs/orders.md is the format; this library is its one reader and checker.
#
#   . lib/orders.sh
#   bf_order_validate FILE...      0 valid, 1 invalid, 2 cannot run
#   bf_order_json FILE             the order as JSON, every default filled in
#   bf_order_validate_dir DIR      every review-*.toml in DIR, plus no two
#                                  orders watching the same repository
#   bf_order_exec NAME             the exec line an order named NAME must carry
#
# Or as a command:  lib/orders.sh validate FILE... | json FILE | validate-dir DIR
#
# Problems go to stderr, one line each: FILE:LINE: [table] key: what is wrong.
#
# The files are read with a strict subset of TOML (see docs/orders.md): bare
# keys, [table] headers, "basic" and 'literal' strings, integers, true/false
# and arrays of strings, which may span lines. Anything outside the subset is
# refused rather than guessed at, so a file this library accepts is always one
# gc's TOML parser accepts too. That matters: gc drops every order in the city
# when one order file does not parse.

[ -n "${BF_ORDERS_SH:-}" ] && return 0
BF_ORDERS_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# The pack verb that runs one sweep; an order's exec line calls it by name.
BF_ORDER_SWEEP_VERB="review-sweep"
# Every review order's file name starts with this.
BF_ORDER_PREFIX="review-"

# bf_order_exec NAME — the exec line of the order named NAME.
bf_order_exec() { printf 'gc bulletfarm %s %s\n' "$BF_ORDER_SWEEP_VERB" "$1"; }

# bf_order_name FILE — the order name gc gives FILE: its base name less .toml.
bf_order_name() { local b; b="$(basename "$1")"; printf '%s\n' "${b%.toml}"; }

# ---------------------------------------------------------------- reader

# _bf_order_tokens FILE — parse the TOML subset. Prints, tab-separated:
#   T LINE TABLE                  a [table] header
#   K LINE PATH TYPE JSON         a key: PATH is table.key, TYPE is string,
#                                 integer, boolean or array, JSON its value
#   E LINE MESSAGE                the first syntax error; nothing follows it
_bf_order_tokens() {
  LC_ALL=C awk '
    { sub(/\r$/, ""); lines[++n] = $0 }

    function ch() { return substr(lines[L], P, 1) }
    function fail(m) { if (!failed) { failed = 1; errline = L; errmsg = m } }
    function skip_ws() { while (ch() == " " || ch() == "\t") P++ }

    # Inside an array: blanks, comments and line ends are all whitespace.
    function arr_ws(   c) {
      while (1) {
        skip_ws()
        c = ch()
        if (c == "" || c == "#") {
          if (L >= n) { L = arrline; fail("array is never closed (missing ])"); return }
          L++; P = 1
          continue
        }
        return
      }
    }

    function basic_string(   out, c, e, hex) {
      P++
      if (substr(lines[L], P, 2) == "\"\"") { fail("multi-line strings (\"\"\") are not used in review orders"); return "" }
      out = ""
      while (1) {
        c = ch()
        if (c == "") { fail("string is never closed (missing \")"); return "" }
        if (c == "\"") { P++; break }
        if (c == "\\") {
          P++; e = ch()
          if (e == "\"") out = out "\\\""
          else if (e == "\\") out = out "\\\\"
          else if (e == "n") out = out "\\n"
          else if (e == "t") out = out "\\t"
          else if (e == "r") out = out "\\r"
          else if (e == "b") out = out "\\b"
          else if (e == "f") out = out "\\f"
          else if (e == "u") {
            hex = substr(lines[L], P + 1, 4)
            if (hex !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/ || hex ~ /^[dD][89abAB]/) {
              fail("bad \\u escape: write four hex digits of a character"); return ""
            }
            out = out "\\u" hex; P += 4
          }
          else if (e == "U") { fail("\\U escapes are not supported here; write the character itself"); return "" }
          else { fail("bad escape \\" e " in a string (use \\\\ for a backslash, or a '\''literal'\'' string)"); return "" }
          P++
          continue
        }
        if (c == "\t") { out = out "\\t"; P++; continue }
        if (c ~ /[[:cntrl:]]/) { fail("control character in a string"); return "" }
        out = out c; P++
      }
      vtype = "string"
      return "\"" out "\""
    }

    function literal_string(   out, c) {
      P++
      if (substr(lines[L], P, 2) == "'\'''\''") { fail("multi-line strings ('\'''\'''\'') are not used in review orders"); return "" }
      out = ""
      while (1) {
        c = ch()
        if (c == "") { fail("string is never closed (missing '\'')"); return "" }
        if (c == "'\''") { P++; break }
        if (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else if (c == "\t") out = out "\\t"
        else if (c ~ /[[:cntrl:]]/) { fail("control character in a string"); return "" }
        else out = out c
        P++
      }
      vtype = "string"
      return "\"" out "\""
    }

    function array(   out, count, c, s) {
      arrline = L
      P++
      out = ""; count = 0
      while (1) {
        arr_ws(); if (failed) return ""
        c = ch()
        if (c == "]") { P++; break }
        if (c == "\"") s = basic_string()
        else if (c == "'\''") s = literal_string()
        else if (c == "[") { fail("nested arrays are not used in review orders"); return "" }
        else { fail("arrays in review orders hold strings only, in quotes"); return "" }
        if (failed) return ""
        out = out (count ? "," : "") s; count++
        arr_ws(); if (failed) return ""
        c = ch()
        if (c == ",") { P++; continue }
        if (c == "]") { P++; break }
        fail("expected , or ] in the array"); return ""
      }
      vtype = "array"
      return "[" out "]"
    }

    function value(   c, tok) {
      c = ch()
      if (c == "\"") return basic_string()
      if (c == "'\''") return literal_string()
      if (c == "[") return array()
      if (c == "{") { fail("inline tables ({ ... }) are not used in review orders; use a [table]"); return "" }
      if (c == "" || c == "#") { fail("missing value after ="); return "" }
      tok = ""
      while (ch() != "" && ch() !~ /[ \t,#]/) { tok = tok ch(); P++ }
      if (tok == "true" || tok == "false") { vtype = "boolean"; return tok }
      if (tok ~ /^-?(0|[1-9][0-9]*)$/) {
        if (length(tok) > 15) { fail("integer " tok " is too large"); return "" }
        vtype = "integer"; return tok
      }
      if (tok ~ /^[A-Za-z]/) { fail("unquoted text " tok ": strings need quotes, e.g. \"" tok "\""); return "" }
      fail("unsupported value " tok ": use a \"string\", a whole number, true/false or [\"a\", \"list\"]")
      return ""
    }

    function header(   name) {
      P++
      if (ch() == "[") { fail("arrays of tables ([[...]]) are not used in review orders"); return }
      skip_ws()
      name = ""
      while (ch() != "" && ch() ~ /[A-Za-z0-9_.-]/) { name = name ch(); P++ }
      skip_ws()
      if (ch() != "]" || name !~ /^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$/) {
        fail("bad table header: write [name] or [name.sub] with letters, digits, _ and -"); return
      }
      P++
      if (name in tline) { fail("table [" name "] appears twice (first on line " tline[name] ")"); return }
      if (name in kline) { fail("[" name "] is already a key (line " kline[name] ")"); return }
      tline[name] = L
      table = name
      printf "T\t%d\t%s\n", L, name
    }

    function keyval(   key, path, start, v) {
      key = ""
      while (ch() != "" && ch() ~ /[A-Za-z0-9_-]/) { key = key ch(); P++ }
      if (key == "") {
        if (ch() == "\"" || ch() == "'\''") fail("quoted keys are not used in review orders; write the key bare")
        else fail("expected a key or a [table], found: " substr(lines[L], P))
        return
      }
      skip_ws()
      if (ch() == ".") { fail("dotted keys are not used in review orders; put " key " under its [table]"); return }
      if (ch() != "=") { fail("expected = after " key); return }
      P++; skip_ws()
      path = (table == "") ? key : table "." key
      if (path in kline) { fail(key " is set twice in " (table == "" ? "the file" : "[" table "]") " (first on line " kline[path] ")"); return }
      if (path in tline) { fail(key " is already a table (line " tline[path] ")"); return }
      start = L
      v = value()
      if (failed) return
      kline[path] = start
      printf "K\t%d\t%s\t%s\t%s\n", start, path, vtype, v
    }

    END {
      L = 1; table = ""
      while (L <= n && !failed) {
        P = 1
        skip_ws()
        c = ch()
        if (c == "" || c == "#") { L++; continue }
        if (c == "[") header(); else keyval()
        if (failed) break
        skip_ws()
        c = ch()
        if (c != "" && c != "#") { fail("unexpected text after the value: " substr(lines[L], P)); break }
        L++
      }
      if (failed) printf "E\t%d\t%s\n", errline, errmsg
    }
  ' "$1"
}

# ---------------------------------------------------------------- rules

# The schema and every rule, in jq. Input: the token lines. Output: one object,
# {"errors": [{line, msg}], "order": {...} | null}.
# shellcheck disable=SC2016 # a jq program, not shell
_BF_ORDER_JQ='
def schema: {
  "order": {
    "description": {type: "string", default: ""},
    "trigger":     {type: "string", required: true},
    "interval":    {type: "string", required: true},
    "exec":        {type: "string", required: true},
    "enabled":     {type: "boolean", default: true},
    "timeout":     {type: "string", default: ""}
  },
  "review": {
    "forge":          {type: "string", required: true},
    "repository":     {type: "string", required: true},
    "host":           {type: "string", default: ""},
    "mode":           {type: "string", default: "report"},
    "rig":            {type: "string", default: ""},
    "reviewed_label": {type: "string", default: "ai-reviewed"}
  },
  "review.filters": {
    "authors":           {type: "array", default: []},
    "labels_include":    {type: "array", default: []},
    "labels_exclude":    {type: "array", default: []},
    "target_branches":   {type: "array", default: []},
    "paths":             {type: "array", default: []},
    "skip_drafts":       {type: "boolean", default: true},
    "max_changed_lines": {type: "integer", default: 0, min: 0, max: 1000000}
  },
  "review.caps": {
    "max_reviews_per_sweep": {type: "integer", default: 5,  min: 1, max: 50},
    "max_parallel_reviews":  {type: "integer", default: 2,  min: 1, max: 10},
    "max_inline_comments":   {type: "integer", default: 20, min: 0, max: 100},
    "pause_after_failures":  {type: "integer", default: 3,  min: 0, max: 20}
  }
};
def required_tables: ["order", "review"];
def typename: {string: "a \"string\"", integer: "a whole number", boolean: "true or false", array: "a list of \"strings\""}[.];

# Go-style duration limited to h, m, s parts in that order -> seconds, or null.
def seconds:
  if test("^([0-9]+h)?([0-9]+m)?([0-9]+s)?$") and . != "" then
    capture("^((?<h>[0-9]+)h)?((?<m>[0-9]+)m)?((?<s>[0-9]+)s)?$")
    | ((.h // "0" | tonumber) * 3600) + ((.m // "0" | tonumber) * 60) + (.s // "0" | tonumber)
  else null end;

[inputs | split("\t")] as $rows
| ([$rows[] | select(.[0] == "T") | {key: .[2], value: (.[1] | tonumber)}] | from_entries) as $tables
| [$rows[] | select(.[0] == "K")
   | {path: .[2], line: (.[1] | tonumber), type: .[3], value: (.[4:] | join("\t") | fromjson),
      table: (.[2] | split(".") | .[:-1] | join(".")), key: (.[2] | split(".") | last)}] as $keys
| schema as $s
| ($keys | map({key: .path, value: .}) | from_entries) as $at
| def where($t; $k): if $k == "" then "[\($t)]" else "[\($t)] \($k)" end;
  def err($line; $msg): {line: $line, msg: $msg};
  def tableof($p): $p | split(".") | .[:-1] | join(".");
  def field($p): $s[tableof($p)][$p | split(".") | last];
  def lineof($p): ($at[$p].line // $tables[tableof($p)] // 0);
  # given: set, and of the right type (a wrong type is reported once, above).
  def given($p): $at[$p] != null and $at[$p].type == field($p).type;
  def v($p): if given($p) then $at[$p].value else field($p).default end;

  # --- shape: tables, keys, types, ranges
  ( [ $tables | to_entries[] | select($s[.key] == null)
      | err(.value; "unknown table [\(.key)]; review orders have [order], [review], [review.filters] and [review.caps]") ]
  + [ required_tables[] as $t | select($tables[$t] == null)
      | err(0; "\(where($t; "")) is missing") ]
  + [ $keys[] | select(.table == "")
      | err(.line; "\(.key) is outside any table; put it under [order] or [review]") ]
  + [ $keys[] | select(.table != "" and $s[.table] != null and $s[.table][.key] == null)
      | err(.line; "\(where(.table; .key)): unknown key; \(where(.table; "")) takes \($s[.table] | keys_unsorted | join(", "))") ]
  + [ $keys[] | select(.table != "" and $s[.table][.key] != null) | . as $k | $s[.table][.key] as $f
      | if $k.type != $f.type then err($k.line; "\(where($k.table; $k.key)) must be \($f.type | typename)")
        elif $f.min != null and ($k.value < $f.min or $k.value > $f.max) then
          err($k.line; "\(where($k.table; $k.key)) must be between \($f.min) and \($f.max), got \($k.value)")
        else empty end ]
  + [ $s | to_entries[] | .key as $t | select($tables[$t] != null) | .value | to_entries[]
      | select(.value.required and $at["\($t).\(.key)"] == null)
      | err($tables[$t]; "\(where($t; .key)) is required") ]
  ) as $shape

  # --- meaning: the values themselves
  | ( [ if given("order.trigger") and v("order.trigger") != "cooldown" then
          err(lineof("order.trigger"); "[order] trigger must be \"cooldown\" (a sweep runs every interval), got \"\(v("order.trigger"))\"")
        else empty end,
        if given("order.interval") then
          (v("order.interval") | seconds) as $sec
          | if $sec == null then err(lineof("order.interval"); "[order] interval must be a duration like \"90s\", \"5m\" or \"1h30m\", got \"\(v("order.interval"))\"")
            elif $sec < 60 or $sec > 86400 then err(lineof("order.interval"); "[order] interval must be between 1m and 24h, got \"\(v("order.interval"))\"")
            else empty end
        else empty end,
        if given("order.timeout") then
          (v("order.timeout") | seconds) as $sec
          | if $sec == null then err(lineof("order.timeout"); "[order] timeout must be a duration like \"90s\" or \"10m\", got \"\(v("order.timeout"))\"")
            elif $sec < 10 or $sec > 3600 then err(lineof("order.timeout"); "[order] timeout must be between 10s and 1h, got \"\(v("order.timeout"))\"")
            else empty end
        else empty end,
        if given("order.exec") and v("order.exec") != $exec then
          err(lineof("order.exec"); "[order] exec must be \($exec | tojson) (the sweep of this order), got \(v("order.exec") | tojson)")
        else empty end,
        if given("review.forge") and (v("review.forge") | IN("github", "gitlab") | not) then
          err(lineof("review.forge"); "[review] forge must be \"github\" or \"gitlab\", got \"\(v("review.forge"))\"")
        else empty end,
        if given("review.repository") then
          v("review.repository") as $r
          | if ($r | test("^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$") | not) or ($r | split("/") | any(. == "." or . == ".."))
              or ($r | test("\\.git$")) then
              err(lineof("review.repository"); "[review] repository must be owner/name (GitHub) or group[/subgroup]/project (GitLab), without .git or a URL, got \"\($r)\"")
            elif v("review.forge") == "github" and ($r | split("/") | length) != 2 then
              err(lineof("review.repository"); "[review] repository on GitHub is owner/name, got \"\($r)\"")
            else empty end
        else empty end,
        if given("review.host") and v("review.host") != "" then
          v("review.host") as $h
          | if ($h | test("://")) then err(lineof("review.host"); "[review] host is a host name, not a URL: write \"\($h | sub("^[a-zA-Z]+://"; "") | sub("/.*$"; ""))\"")
            elif ($h | test("^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]{1,5})?$") | not) then
              err(lineof("review.host"); "[review] host must be a host name like \"git.example.com\", got \"\($h)\"")
            else empty end
        else empty end,
        if given("review.mode") and (v("review.mode") | IN("post", "report") | not) then
          err(lineof("review.mode"); "[review] mode must be \"post\" (the gate writes to the forge) or \"report\" (nothing is posted), got \"\(v("review.mode"))\"")
        else empty end,
        if given("review.rig") and v("review.rig") != "" and (v("review.rig") | test("^[A-Za-z0-9][A-Za-z0-9_-]*$") | not) then
          err(lineof("review.rig"); "[review] rig must be a rig name (letters, digits, - and _), got \"\(v("review.rig"))\"")
        else empty end,
        if given("review.reviewed_label") then
          v("review.reviewed_label") as $l
          | if $l == "" or ($l | test("^\\s|\\s$|,")) or ($l | length) > 50 then
              err(lineof("review.reviewed_label"); "[review] reviewed_label must be 1 to 50 characters, no comma, no leading or trailing space, got \"\($l)\"")
            else empty end
        else empty end
      ]
      # Lists: no empty entries, no duplicates, per-list rules.
    + [ ["authors", "labels_include", "labels_exclude", "target_branches", "paths"][] as $k
        | "review.filters.\($k)" as $p
        | select(given($p)) | v($p) as $list | lineof($p) as $ln
        | ( ($list[] | select(. == "" or test("^\\s|\\s$")) | err($ln; "[review.filters] \($k): entries must not be empty or start or end with a space, got \(tojson)")),
            ($list | map(ascii_downcase) | group_by(.) | map(select(length > 1) | .[0])[]
              | err($ln; "[review.filters] \($k): \(tojson) is listed twice")),
            (if $k == "authors" then $list[] | select(test("\\s|,")) | err($ln; "[review.filters] authors: \(tojson) is not a user name (no spaces or commas)") else empty end),
            (if $k == "labels_include" or $k == "labels_exclude" then $list[] | select(test(",")) | err($ln; "[review.filters] \($k): \(tojson) contains a comma, which no forge label may") else empty end),
            (if $k == "target_branches" then $list[] | select(test("\\s")) | err($ln; "[review.filters] target_branches: \(tojson) contains a space, which no branch may") else empty end),
            (if $k == "paths" then $list[] | select(startswith("/") or startswith("./")) | err($ln; "[review.filters] paths: \(tojson) must be relative to the repository root, without a leading / or ./") else empty end)
          ) ]
    + [ if given("review.filters.labels_include") and given("review.filters.labels_exclude") then
          (v("review.filters.labels_include") | map(ascii_downcase)) as $inc
          | v("review.filters.labels_exclude")[] | select(ascii_downcase | IN($inc[]))
          | err(lineof("review.filters.labels_exclude"); "[review.filters] label \(tojson) is both included and excluded")
        else empty end ]
    ) as $meaning

  | ($shape + $meaning | sort_by(.line)) as $errors
  | if ($errors | length) > 0 then {errors: $errors, order: null}
    else {errors: [], order: {
      name: $name, file: $file,
      description: v("order.description"),
      enabled: v("order.enabled"),
      interval: v("order.interval"),
      interval_seconds: (v("order.interval") | seconds),
      timeout: v("order.timeout"),
      forge: v("review.forge"),
      host: (if v("review.host") != "" then v("review.host") elif v("review.forge") == "github" then "github.com" else "gitlab.com" end),
      repository: v("review.repository"),
      mode: v("review.mode"),
      rig: v("review.rig"),
      reviewed_label: v("review.reviewed_label"),
      filters: ($s["review.filters"] | keys_unsorted | map({key: ., value: v("review.filters.\(.)")}) | from_entries),
      caps: ($s["review.caps"] | keys_unsorted | map({key: ., value: v("review.caps.\(.)")}) | from_entries)
    }} end
'

# _bf_order_check FILE — the order as JSON on stdout, or its problems on stderr.
# Returns 0 valid, 1 invalid, 2 cannot run.
_bf_order_check() {
  local file="${1:-}" name tokens result rc
  if ! command -v jq >/dev/null 2>&1; then bf_err "orders: jq not found on PATH"; return 2; fi
  if [ -z "$file" ]; then bf_err "orders: no order file given"; return 2; fi
  if [ -d "$file" ]; then bf_err "orders: $file is a directory, not an order file"; return 2; fi
  if [ ! -f "$file" ]; then bf_err "orders: no such order file: $file"; return 2; fi
  if [ ! -r "$file" ]; then bf_err "orders: cannot read $file"; return 2; fi

  name="$(bf_order_name "$file")"
  case "$(basename "$file")" in
    *.toml) ;;
    *) printf '%s: an order file name ends in .toml\n' "$file" >&2; return 1 ;;
  esac
  case "$name" in
    "$BF_ORDER_PREFIX"*) ;;
    *) printf '%s: a review order file is named %s<name>.toml\n' "$file" "$BF_ORDER_PREFIX" >&2; return 1 ;;
  esac
  if ! printf '%s' "$name" | grep -Eq '^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$'; then
    printf '%s: order name "%s" must be review- then lowercase letters, digits and -, at most 64 characters in all, not ending in -\n' \
      "$file" "$name" >&2
    return 1
  fi

  tokens="$(_bf_order_tokens "$file")" || { bf_err "orders: could not read $file"; return 2; }
  if printf '%s\n' "$tokens" | grep -q "^E$(printf '\t')"; then
    printf '%s\n' "$tokens" | awk -F '\t' -v f="$file" '$1 == "E" { printf "%s:%s: %s\n", f, $2, $3 }' >&2
    return 1
  fi
  result="$(printf '%s\n' "$tokens" | grep -v '^$' \
    | jq -Rnc --arg name "$name" --arg file "$file" --arg exec "$(bf_order_exec "$name")" "$_BF_ORDER_JQ")"
  rc=$?
  if [ "$rc" -ne 0 ] || [ -z "$result" ]; then bf_err "orders: could not check $file (jq exit $rc)"; return 2; fi
  if [ "$(printf '%s' "$result" | jq '.errors | length')" -gt 0 ]; then
    printf '%s' "$result" | jq -r --arg f "$file" '.errors[] | if .line > 0 then "\($f):\(.line): \(.msg)" else "\($f): \(.msg)" end' >&2
    return 1
  fi
  printf '%s' "$result" | jq '.order'
}

# bf_order_json FILE — print the order as JSON with every default filled in.
bf_order_json() { _bf_order_check "$@"; }

# bf_order_validate FILE... — check each file; the worst code wins (2 > 1 > 0).
bf_order_validate() {
  local f rc worst=0
  if [ $# -eq 0 ]; then bf_err "orders: no order file given"; return 2; fi
  for f in "$@"; do
    _bf_order_check "$f" >/dev/null
    rc=$?
    [ "$rc" -gt "$worst" ] && worst=$rc
  done
  return "$worst"
}

# bf_order_validate_dir DIR — every review order in DIR, and no two of them
# watching the same repository (forge, host and repository, any case). A
# missing DIR holds no orders and is valid.
bf_order_validate_dir() {
  local dir="${1:-}" f rc worst=0 all
  if [ -z "$dir" ]; then bf_err "orders: no orders directory given"; return 2; fi
  [ -e "$dir" ] || return 0
  if [ ! -d "$dir" ]; then bf_err "orders: $dir is not a directory"; return 2; fi
  all="$(mktemp "${TMPDIR:-/tmp}/bf-orders.XXXXXX")" || return 2
  for f in "$dir"/"$BF_ORDER_PREFIX"*.toml; do
    [ -f "$f" ] || continue
    _bf_order_check "$f" >> "$all"
    rc=$?
    [ "$rc" -gt "$worst" ] && worst=$rc
  done
  if [ -s "$all" ]; then
    if ! jq -rs '
        group_by([.forge, .host, .repository] | map(ascii_downcase))[] | select(length > 1)
        | "\(.[0].forge) \(.[0].host | ascii_downcase)/\(.[0].repository | ascii_downcase) is watched by more than one order: \(map(.file) | join(", "))"' \
        "$all" > "$all.dup"; then
      rm -f "$all" "$all.dup"
      bf_err "orders: could not compare the orders in $dir"
      return 2
    fi
    if [ -s "$all.dup" ]; then
      cat "$all.dup" >&2
      [ "$worst" -lt 1 ] && worst=1
    fi
  fi
  rm -f "$all" "$all.dup"
  return "$worst"
}

# ---------------------------------------------------------------- command

_bf_orders_main() {
  local op="${1:-}" f rc worst=0
  [ $# -gt 0 ] && shift
  case "$op" in
    validate)
      if [ $# -eq 0 ]; then bf_err "usage: orders.sh validate FILE..."; return 2; fi
      for f in "$@"; do
        _bf_order_check "$f" >/dev/null
        rc=$?
        [ "$rc" -eq 0 ] && printf '%s: valid\n' "$f"
        [ "$rc" -gt "$worst" ] && worst=$rc
      done
      return "$worst" ;;
    json) [ $# -eq 1 ] || { bf_err "usage: orders.sh json FILE"; return 2; }; bf_order_json "$1" ;;
    validate-dir) [ $# -eq 1 ] || { bf_err "usage: orders.sh validate-dir DIR"; return 2; }; bf_order_validate_dir "$1" ;;
    *)
      bf_err "usage: orders.sh validate FILE... | json FILE | validate-dir DIR"
      return 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  _bf_orders_main "$@"
  exit $?
fi
