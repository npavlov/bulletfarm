# shellcheck shell=bash
# Strict reader and validator for AI Manual QA orders (qa-*.toml).
# A malformed city order can hide every gc order, so validation always happens
# before the atomic rename performed by commands/order/manage.rb.

[ -n "${BF_QA_ORDERS_SH:-}" ] && return 0
BF_QA_ORDERS_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=lib/toml.sh
. "$(dirname "${BASH_SOURCE[0]}")/toml.sh"

BF_QA_ORDER_PREFIX="qa-"
bf_qa_order_name() { local b; b="$(basename "$1")"; printf '%s\n' "${b%.toml}"; }

# shellcheck disable=SC2016 # jq program
_BF_QA_ORDER_JQ='
def schema: {
  "order": {
    "description": {type:"string", default:""},
    "trigger": {type:"string", required:true},
    "interval": {type:"string", required:true},
    "exec": {type:"string", required:true},
    "enabled": {type:"boolean", default:true},
    "timeout": {type:"string", default:""}
  },
  "qa": {
    "forge": {type:"string", required:true},
    "repository": {type:"string", required:true},
    "host": {type:"string", default:""},
    "rig": {type:"string", default:""}
  }
};
def seconds:
  if test("^([0-9]+h)?([0-9]+m)?([0-9]+s)?$") and . != "" then
    capture("^((?<h>[0-9]+)h)?((?<m>[0-9]+)m)?((?<s>[0-9]+)s)?$")
    | ((.h // "0" | tonumber) * 3600) + ((.m // "0" | tonumber) * 60) + (.s // "0" | tonumber)
  else null end;
[inputs | split("\t")] as $rows
| ([$rows[] | select(.[0] == "T") | {key:.[2], value:(.[1]|tonumber)}] | from_entries) as $tables
| ([$rows[] | select(.[0] == "K")
   | {path:.[2], line:(.[1]|tonumber), type:.[3], value:(.[4:]|join("\t")|fromjson),
      table:(.[2]|split(".")|.[:-1]|join(".")), key:(.[2]|split(".")|last)}]) as $keys
| schema as $s
| ($keys | map({key:.path,value:.}) | from_entries) as $at
| def where($t;$k): if $k == "" then "[\($t)]" else "[\($t)] \($k)" end;
  def err($line;$msg): {line:$line,msg:$msg};
  def tableof($p): $p|split(".")|.[:-1]|join(".");
  def field($p): $s[tableof($p)][$p|split(".")|last];
  def lineof($p): ($at[$p].line // $tables[tableof($p)] // 0);
  def given($p): $at[$p] != null and $at[$p].type == field($p).type;
  def v($p): if given($p) then $at[$p].value else field($p).default end;
  ([ $tables|to_entries[]|select($s[.key] == null)|err(.value;"unknown table [\(.key)]; QA orders have [order] and [qa]") ]
  + [ "order", "qa" | . as $t | select($tables[$t] == null) | err(0;"\(where($t;"")) is missing") ]
  + [ $keys[]|select(.table == "")|err(.line;"\(.key) is outside any table; put it under [order] or [qa]") ]
  + [ $keys[]|select(.table != "" and $s[.table] != null and $s[.table][.key] == null)
      |err(.line;"\(where(.table;.key)): unknown key; \(where(.table;"")) takes \($s[.table]|keys_unsorted|join(", "))") ]
  + [ $keys[]|select(.table != "" and $s[.table][.key] != null)|. as $k|$s[.table][.key] as $f
      |if $k.type != $f.type then err($k.line;"\(where($k.table;$k.key)) must be \($f.type)") else empty end ]
  + [ $s|to_entries[]|.key as $t|select($tables[$t] != null)|.value|to_entries[]
      |select(.value.required and $at["\($t).\(.key)"] == null)|err($tables[$t];"\(where($t;.key)) is required") ]) as $shape
| ([ if given("order.trigger") and v("order.trigger") != "cooldown" then
       err(lineof("order.trigger");"[order] trigger must be \"cooldown\"")
     else empty end,
     if given("order.interval") then
       (v("order.interval")|seconds) as $sec
       |if $sec == null then err(lineof("order.interval");"[order] interval must be a duration like \"5m\"")
        elif $sec < 60 or $sec > 86400 then err(lineof("order.interval");"[order] interval must be between 1m and 24h")
        else empty end
     else empty end,
     if given("order.timeout") then
       (v("order.timeout")|seconds) as $sec
       |if $sec == null then err(lineof("order.timeout");"[order] timeout must be a duration like \"10m\"")
        elif $sec < 10 or $sec > 3600 then err(lineof("order.timeout");"[order] timeout must be between 10s and 1h")
        else empty end
     else empty end,
     if given("order.exec") and v("order.exec") != $exec then
       err(lineof("order.exec");"[order] exec must be \($exec|tojson)")
     else empty end,
     if given("qa.forge") and (v("qa.forge")|IN("github","gitlab")|not) then
       err(lineof("qa.forge");"[qa] forge must be \"github\" or \"gitlab\"")
     else empty end,
     if given("qa.repository") then
       v("qa.repository") as $r
       |if ($r|test("^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$")|not) or ($r|split("/")|any(. == "." or . == "..")) or ($r|test("\\.git$")) then
          err(lineof("qa.repository");"[qa] repository must be owner/name or group[/subgroup]/project, without .git or a URL")
        elif v("qa.forge") == "github" and ($r|split("/")|length) != 2 then
          err(lineof("qa.repository");"[qa] repository on GitHub is owner/name")
        else empty end
     else empty end,
     if given("qa.host") and v("qa.host") != "" then
       v("qa.host") as $h
       |if ($h|test("://")) then err(lineof("qa.host");"[qa] host is a host name, not a URL")
        elif ($h|test("^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]{1,5})?$")|not) then
          err(lineof("qa.host");"[qa] host must be a host name like \"git.example.com\"")
        else empty end
     else empty end,
     if given("qa.rig") and v("qa.rig") != "" and (v("qa.rig")|test("^[A-Za-z0-9][A-Za-z0-9_-]*$")|not) then
       err(lineof("qa.rig");"[qa] rig must be a rig name (letters, digits, - and _)")
     else empty end ]) as $meaning
| ($shape + $meaning|sort_by(.line)) as $errors
| if ($errors|length) > 0 then {errors:$errors,order:null}
  else {errors:[],order:{name:$name,file:$file,description:v("order.description"),enabled:v("order.enabled"),
    interval:v("order.interval"),interval_seconds:(v("order.interval")|seconds),timeout:v("order.timeout"),
    forge:v("qa.forge"),host:(if v("qa.host") != "" then v("qa.host") elif v("qa.forge") == "github" then "github.com" else "gitlab.com" end),
    repository:v("qa.repository"),rig:v("qa.rig")}} end
'

_bf_qa_order_check() {
  local file="${1:-}" name tokens result rc
  command -v jq >/dev/null 2>&1 || { bf_err "QA orders: jq not found on PATH"; return 2; }
  [ -n "$file" ] || { bf_err "QA orders: no order file given"; return 2; }
  [ ! -d "$file" ] || { bf_err "QA orders: $file is a directory"; return 2; }
  [ -f "$file" ] || { bf_err "QA orders: no such order file: $file"; return 2; }
  [ -r "$file" ] || { bf_err "QA orders: cannot read $file"; return 2; }
  name="$(bf_qa_order_name "$file")"
  case "$(basename "$file")" in *.toml) ;; *) printf '%s: an order file name ends in .toml\n' "$file" >&2; return 1;; esac
  if ! printf '%s' "$name" | grep -Eq '^qa-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$'; then
    printf '%s: order name "%s" must be qa- then lowercase letters, digits and -, at most 64 characters, not ending in -\n' "$file" "$name" >&2
    return 1
  fi
  tokens="$(bf_toml_tokens "$file" "QA orders")" || { bf_err "QA orders: could not read $file"; return 2; }
  if printf '%s\n' "$tokens" | grep -q "^E$(printf '\t')"; then
    printf '%s\n' "$tokens" | awk -F '\t' -v f="$file" '$1 == "E" {printf "%s:%s: %s\n",f,$2,$3}' >&2
    return 1
  fi
  result="$(printf '%s\n' "$tokens" | grep -v '^$' | jq -Rnc --arg name "$name" --arg file "$file" \
    --arg exec "gc bulletfarm qa-sweep $name" "$_BF_QA_ORDER_JQ")"
  rc=$?
  if [ "$rc" -ne 0 ] || [ -z "$result" ]; then bf_err "QA orders: could not check $file"; return 2; fi
  if [ "$(printf '%s' "$result" | jq '.errors|length')" -gt 0 ]; then
    printf '%s' "$result" | jq -r --arg f "$file" '.errors[]|if .line > 0 then "\($f):\(.line): \(.msg)" else "\($f): \(.msg)" end' >&2
    return 1
  fi
  printf '%s' "$result" | jq '.order'
}

bf_qa_order_json() { _bf_qa_order_check "$@"; }
bf_qa_order_validate() {
  local f rc worst=0
  [ $# -gt 0 ] || { bf_err "QA orders: no order file given"; return 2; }
  for f in "$@"; do _bf_qa_order_check "$f" >/dev/null; rc=$?; [ "$rc" -gt "$worst" ] && worst=$rc; done
  return "$worst"
}
bf_qa_order_validate_dir() {
  local dir="${1:-}" f rc worst=0 all
  [ -n "$dir" ] || { bf_err "QA orders: no orders directory given"; return 2; }
  if [ ! -e "$dir" ]; then [ "${2:-}" = json ] && printf '[]\n'; return 0; fi
  [ -d "$dir" ] || { bf_err "QA orders: $dir is not a directory"; return 2; }
  all="$(mktemp "${TMPDIR:-/tmp}/bf-qa-orders.XXXXXX")" || return 2
  for f in "$dir"/qa-*.toml; do
    [ -f "$f" ] || continue
    _bf_qa_order_check "$f" >> "$all"; rc=$?; [ "$rc" -gt "$worst" ] && worst=$rc
  done
  if [ -s "$all" ]; then
    jq -rs 'group_by([.forge,.host,.repository]|map(ascii_downcase))[]|select(length>1)
      |"\(.[0].forge) \(.[0].host|ascii_downcase)/\(.[0].repository|ascii_downcase) is watched by more than one QA order: \(map(.file)|join(", "))"' \
      "$all" > "$all.dup" || { rm -f "$all" "$all.dup"; return 2; }
    if [ -s "$all.dup" ]; then cat "$all.dup" >&2; [ "$worst" -lt 1 ] && worst=1; fi
  fi
  [ "$worst" -ne 0 ] || [ "${2:-}" != json ] || jq -s . "$all" || worst=2
  rm -f "$all" "$all.dup"
  return "$worst"
}

_bf_qa_orders_main() {
  local op="${1:-}" f rc worst=0
  [ $# -eq 0 ] || shift
  case "$op" in
    validate) [ $# -gt 0 ] || return 2; for f in "$@"; do _bf_qa_order_check "$f" >/dev/null; rc=$?; [ "$rc" -eq 0 ] && printf '%s: valid\n' "$f"; [ "$rc" -gt "$worst" ] && worst=$rc; done; return "$worst";;
    json) [ $# -eq 1 ] || return 2; bf_qa_order_json "$1";;
    json-dir) [ $# -eq 1 ] || return 2; bf_qa_order_validate_dir "$1" json;;
    validate-dir) [ $# -eq 1 ] || return 2; bf_qa_order_validate_dir "$1";;
    *) bf_err "usage: qa-orders.sh validate FILE... | json FILE | json-dir DIR | validate-dir DIR"; return 2;;
  esac
}
if [ "${BASH_SOURCE[0]}" = "$0" ]; then _bf_qa_orders_main "$@"; exit $?; fi
