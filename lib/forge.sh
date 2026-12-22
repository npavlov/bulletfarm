# shellcheck shell=bash
# lib/forge.sh — one interface over GitHub (gh) and GitLab (glab).
#
#   . lib/forge.sh
#   bf_forge_use github example-org/widgets        # or set BULLETFARM_FORGE*
#   bf_forge_list_prs | jq '.[].number'
#
# Or run it as a command:  lib/forge.sh [--forge F --repo R --host H] OP ARGS
#
# Operations (every one prints JSON on stdout; docs/forge.md has the shapes):
#   bf_forge_config                           the validated selection, no request
#   bf_forge_get_repo                         repository path and default branch
#   bf_forge_list_prs                         open PRs/MRs with metadata
#   bf_forge_get_pr NUMBER                    one PR/MR, same shape
#   bf_forge_find_change BRANCH               the open PR/MR of a branch, or null
#   bf_forge_changed_paths NUMBER             changed files of one PR/MR
#   bf_forge_diff NUMBER [--raw]              its unified diff
#   bf_forge_post_review NUMBER REVIEW_FILE   inline comments + one summary,
#                                             idempotent by a marker per comment
#   bf_forge_post_inline NUMBER PATH LINE SIDE BODY_FILE [KEY]
#   bf_forge_post_summary NUMBER BODY_FILE [KEY]
#   bf_forge_add_label NUMBER LABEL           creates the label when missing
#   bf_forge_remove_label NUMBER LABEL
#   bf_forge_open_draft SOURCE TITLE BODY_FILE [TARGET]
#   bf_forge_read_body NUMBER                 a PR/MR's state and description
#   bf_forge_update_body NUMBER BODY_FILE     replaces its description only
#   bf_forge_read_issue NUMBER                title, body, labels
#   bf_forge_exec CMD...                      CMD with the forge's credentials
#                                             (lib/forge-env.sh); no JSON
#
# Exit codes: 0 ok, 1 other error, 2 usage or configuration, 3 not found,
# 4 authentication or permission, 5 rate limited after bounded retries.
# On failure stdout carries {"error": {...}} and stderr one readable line.
#
# The forge comes from BULLETFARM_FORGE (github | gitlab), the repository from
# BULLETFARM_FORGE_REPO (owner/name, or group[/subgroup]/project) and an
# optional BULLETFARM_FORGE_HOST (GitHub Enterprise, self-hosted GitLab).
# Every call goes through `gh api` / `glab api` with -i, so status codes and
# rate-limit headers are read the same way on both forges.
#
# Tuning: BF_FORGE_RETRIES (3), BF_FORGE_MAX_WAIT seconds (60),
# BF_FORGE_MAX_PAGES (50). Tests: BF_FORGE_SLEEP (command used to wait),
# BF_FORGE_NOW (epoch seconds used against rate-limit reset headers).

[ -n "${BF_FORGE_SH:-}" ] && return 0
BF_FORGE_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=lib/forge-env.sh
. "$(dirname "${BASH_SOURCE[0]}")/forge-env.sh"

BF_FORGE_MARKER="bulletfarm-review"

# bf_forge_use FORGE REPO [HOST] — select the forge for this shell.
bf_forge_use() {
  BULLETFARM_FORGE="${1:-}"
  BULLETFARM_FORGE_REPO="${2:-}"
  BULLETFARM_FORGE_HOST="${3:-}"
  export BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
}

# ---------------------------------------------------------------- errors

_bf_forge_kind() {
  case "$1" in
    0) echo ok ;; 2) echo usage ;; 3) echo not_found ;;
    4) echo auth ;; 5) echo rate_limited ;; *) echo error ;;
  esac
}

# _bf_forge_fail CODE MESSAGE [HTTP_STATUS] — print the error object, return CODE.
_bf_forge_fail() {
  local code="$1" msg="$2" st="${3:-0}"
  case "$st" in ''|*[!0-9]*) st=0 ;; esac
  bf_err "forge: $msg"
  jq -nc --arg k "$(_bf_forge_kind "$code")" --arg m "$msg" --argjson c "$code" --argjson s "$st" \
    '{error: {kind: $k, code: $c, http_status: (if $s == 0 then null else $s end), message: $m}}'
  return "$code"
}

# _bf_forge_die CODE — fail with the message the transport left behind.
_bf_forge_die() { _bf_forge_fail "$1" "${_BF_MSG:-forge request failed}" "${_BF_STATUS:-0}"; }

_bf_forge_usage() { _bf_forge_fail 2 "$1"; }

_bf_forge_is_num() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -gt 0 ]; }

# ---------------------------------------------------------------- setup

_bf_forge_setup() {
  if ! command -v jq >/dev/null 2>&1; then
    bf_err "forge: jq not found on PATH"
    printf '{"error":{"kind":"usage","code":2,"http_status":null,"message":"jq not found on PATH"}}\n'
    return 2
  fi
  _BF_FORGE="${BULLETFARM_FORGE:-}"
  _BF_REPO="${BULLETFARM_FORGE_REPO:-}"
  case "$_BF_FORGE" in
    github) _BF_CLI=gh;   _BF_HOST="${BULLETFARM_FORGE_HOST:-github.com}" ;;
    gitlab) _BF_CLI=glab; _BF_HOST="${BULLETFARM_FORGE_HOST:-gitlab.com}" ;;
    "") _bf_forge_usage "no forge selected: set BULLETFARM_FORGE to github or gitlab (or call bf_forge_use)"; return ;;
    *) _bf_forge_usage "unknown forge '$_BF_FORGE': expected github or gitlab"; return ;;
  esac
  if [[ ! "$_BF_HOST" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ ]]; then
    _bf_forge_usage "BULLETFARM_FORGE_HOST must be a host name, got '$_BF_HOST'"
    return
  fi
  case "$_BF_REPO" in
    /*|*/|*//*|"") _bf_forge_usage "BULLETFARM_FORGE_REPO must be owner/name (GitHub) or group[/subgroup]/project (GitLab), got '$_BF_REPO'"; return ;;
    */*) ;;
    *) _bf_forge_usage "BULLETFARM_FORGE_REPO must be owner/name (GitHub) or group[/subgroup]/project (GitLab), got '$_BF_REPO'"; return ;;
  esac
  if [ "$_BF_FORGE" = github ]; then
    case "$_BF_REPO" in */*/*) _bf_forge_usage "a GitHub repository is owner/name, got '$_BF_REPO'"; return ;; esac
    _BF_GH_OWNER="${_BF_REPO%%/*}"
    _BF_GH_NAME="${_BF_REPO#*/}"
    _BF_REPO_EP="repos/$_BF_REPO"
  else
    _BF_REPO_EP="projects/$(_bf_forge_uri "$_BF_REPO")"
  fi
  if ! command -v "$_BF_CLI" >/dev/null 2>&1; then
    _bf_forge_usage "$_BF_CLI not found on PATH (needed for forge '$_BF_FORGE')"
    return
  fi
  # A gate runs with HOME set to the city: point the CLI at the operator's
  # configuration and load the city's forge tokens (lib/forge-env.sh).
  local city="${BULLETFARM_CITY_DIR:-${GC_CITY_PATH:-${GC_CITY:-}}}" env_file="${BULLETFARM_FORGE_ENV:-}"
  if [ -z "$env_file" ] && [ -n "$city" ] && [ -f "$city/city.toml" ]; then
    env_file="$(bf_forge_env_path "$city")"
  fi
  if ! bf_forge_env_apply "$_BF_FORGE" "${BULLETFARM_FORGE_CONFIG_DIR:-}" "$env_file"; then
    _bf_forge_usage "$BF_FORGE_ENV_ERROR"
    return
  fi
}

# bf_forge_exec CMD... — run CMD with the forge CLI's credentials as every
# forge call has them: the publication gate's push, whose credential helper
# is the forge CLI. Exit 2 when the forge selection or the forge env file is
# unusable, else CMD's status.
_bf_forge_exec_impl() { "$@"; }
bf_forge_exec() { _bf_forge_run _bf_forge_exec_impl "$@"; }

# _bf_forge_run IMPL ARGS... — run one operation in a subshell with its own
# temp directory, so its state never leaks into the caller.
_bf_forge_run() {
  (
    _bf_forge_setup || exit $?
    _BF_T="$(mktemp -d "${TMPDIR:-/tmp}/bf-forge.XXXXXX")" || exit 1
    # shellcheck disable=SC2064 # expand now: the path is fixed for this run
    trap "rm -rf '$_BF_T'" EXIT
    "$@"
  )
}

_bf_forge_uri() { jq -rn --arg v "$1" '$v | @uri'; }

# ---------------------------------------------------------------- transport

# _bf_forge_header NAME — a response header of the last call, any case.
_bf_forge_header() {
  awk -v h="$1" '
    BEGIN { h = tolower(h) }
    { i = index($0, ":")
      if (i && tolower(substr($0, 1, i - 1)) == h) {
        v = substr($0, i + 1); sub(/^[ \t]+/, "", v); sub(/[ \t\r]+$/, "", v); print v; exit
      } }' "$_BF_T/headers"
}

# _bf_forge_split — cut the CLI's -i output into status, headers and body.
_bf_forge_split() {
  : > "$_BF_T/headers"
  : > "$_BF_T/body"
  _BF_STATUS="$(awk -v H="$_BF_T/headers" -v B="$_BF_T/body" '
    NR == 1 && /^HTTP\/[0-9.]+ [0-9][0-9][0-9]/ { split($0, a, " "); st = a[2]; inh = 1; next }
    inh { sub(/\r$/, ""); if ($0 == "") { inh = 0; next } print > H; next }
    { print > B }
    END { print st + 0 }' "$_BF_T/out")"
}

# _bf_forge_classify CLI_EXIT ENDPOINT — ok | not_found | auth | rate | retry | other
_bf_forge_classify() {
  local rc="$1" ep="$2" s="$_BF_STATUS"
  if [ "$s" -eq 0 ]; then
    # No HTTP response at all: the CLI failed before talking to the forge.
    if [ "$rc" -eq 0 ]; then echo ok; return; fi
    if grep -qiE 'auth login|authenticat|unauthori|bad credentials|HTTP 401|not logged' "$_BF_T/err"; then
      echo auth
    else
      echo other
    fi
    return
  fi
  case "$s" in
    2??)
      if [ "$ep" = graphql ] && jq -e 'any(.errors[]?; .type == "RATE_LIMITED")' "$_BF_T/body" >/dev/null 2>&1; then
        echo rate
      elif [ "$rc" -ne 0 ] && [ "$ep" != graphql ]; then
        # The forge answered, but the CLI did not hand the answer over whole.
        echo other
      else
        echo ok
      fi ;;
    404|410) echo not_found ;;
    401) echo auth ;;
    429) echo rate ;;
    403)
      if [ "$(_bf_forge_header x-ratelimit-remaining)" = 0 ] || [ -n "$(_bf_forge_header retry-after)" ] \
        || grep -qi 'rate limit' "$_BF_T/body"; then
        echo rate
      else
        echo auth
      fi ;;
    5??) echo retry ;;
    *) echo other ;;
  esac
}

# _bf_forge_wait CLASS ATTEMPT — seconds to wait before the next attempt.
_bf_forge_wait() {
  local v now
  if [ "$1" = rate ]; then
    v="$(_bf_forge_header retry-after)"
    case "$v" in ''|*[!0-9]*) ;; *) [ "$v" -lt 1 ] && v=1; echo "$v"; return ;; esac
    v="$(_bf_forge_header x-ratelimit-reset)"
    [ -n "$v" ] || v="$(_bf_forge_header ratelimit-reset)"
    case "$v" in
      ''|*[!0-9]*) ;;
      *) now="${BF_FORGE_NOW:-$(date +%s)}"; v=$((v - now + 1)); [ "$v" -lt 1 ] && v=1; echo "$v"; return ;;
    esac
  fi
  echo $((1 << $2))
}

# _bf_forge_body_message — the forge's own error text from the last body.
_bf_forge_body_message() {
  local m
  m="$(jq -r 'if type == "object" then
      (.message // .error // (.errors[0].message?) // empty)
      | if type == "string" then . else tojson end
    else empty end' "$_BF_T/body" 2>/dev/null | head -n 1)"
  [ -n "$m" ] || m="$(grep -v '^[[:space:]]*$' "$_BF_T/err" 2>/dev/null | head -n 1)"
  printf '%s' "$m"
}

# _bf_forge_api METHOD ENDPOINT [BODY_FILE] [ACCEPT] — one request with
# bounded retries on rate limits and 5xx. Leaves _BF_STATUS, the body in
# $_BF_T/body and headers in $_BF_T/headers; returns 0, 1, 3, 4 or 5 and sets
# _BF_MSG on failure. Call it directly, never in $(...).
_bf_forge_api() {
  local method="$1" ep="$2" input="${3:-}" accept="${4:-}"
  local attempt=0 rc class wait detail escapes=""
  local retries="${BF_FORGE_RETRIES:-3}" maxwait="${BF_FORGE_MAX_WAIT:-60}"
  _BF_MSG=""
  while :; do
    set -- api -i -X "$method" --hostname "$_BF_HOST"
    [ -n "$escapes" ] && set -- "$@" "$escapes"
    [ -n "$accept" ] && set -- "$@" -H "Accept: $accept"
    [ -n "$input" ] && set -- "$@" -H "Content-Type: application/json" --input "$input"
    set -- "$@" "$ep"
    "$_BF_CLI" "$@" > "$_BF_T/out" 2> "$_BF_T/err"
    rc=$?
    # A newer gh withholds a body with terminal codes, such as a coloured job
    # log or a diff that contains one, unless told otherwise; an older gh does
    # not know the flag. Only a read is repeated: a write has already happened.
    if [ "$rc" -ne 0 ] && [ "$method" = GET ] && [ -z "$escapes" ] && grep -q -e '--allow-escape-sequences' "$_BF_T/err"; then
      escapes=--allow-escape-sequences
      continue
    fi
    _bf_forge_split
    # No status line but the CLI named one on stderr: use it.
    if [ "$_BF_STATUS" -eq 0 ] && [ "$rc" -ne 0 ]; then
      _BF_STATUS="$(grep -Eo 'HTTP [0-9][0-9][0-9]' "$_BF_T/err" | head -n 1 | cut -c6-)"
      _BF_STATUS="${_BF_STATUS:-0}"
    fi
    class="$(_bf_forge_classify "$rc" "$ep")"
    detail="$(_bf_forge_body_message)"
    case "$class" in
      ok) return 0 ;;
      not_found) _BF_MSG="not found: $method $ep${detail:+ ($detail)}"; return 3 ;;
      auth) _BF_MSG="not authorized: $method $ep${detail:+ ($detail)}; check '$_BF_CLI auth status --hostname $_BF_HOST'"; return 4 ;;
      other)
        if [ "$_BF_STATUS" -eq 0 ]; then
          _BF_MSG="$_BF_CLI failed (exit $rc) on $method $ep${detail:+: $detail}"
        else
          _BF_MSG="HTTP $_BF_STATUS on $method $ep${detail:+: $detail}"
        fi
        return 1 ;;
    esac
    attempt=$((attempt + 1))
    wait="$(_bf_forge_wait "$class" "$attempt")"
    if [ "$attempt" -gt "$retries" ] || [ "$wait" -gt "$maxwait" ]; then
      if [ "$class" = rate ]; then
        _BF_MSG="rate limited on $method $ep (next try allowed in ${wait}s, gave up after $attempt attempt(s))"
        return 5
      fi
      _BF_MSG="HTTP $_BF_STATUS on $method $ep after $attempt attempt(s)${detail:+: $detail}"
      return 1
    fi
    bf_err "forge: $class (HTTP $_BF_STATUS) on $method $ep; waiting ${wait}s ($attempt/$retries)"
    "${BF_FORGE_SLEEP:-sleep}" "$wait"
  done
}

# _bf_forge_req ... — _bf_forge_api, printing the error object on failure.
_bf_forge_req() { _bf_forge_api "$@" || _bf_forge_die $?; }

_bf_forge_has_next() {
  case "$(_bf_forge_header link)" in *'rel="next"'*) return 0 ;; esac
  [ -n "$(_bf_forge_header x-next-page)" ]
}

# _bf_forge_all ENDPOINT OUT — GET every page of a list endpoint into one
# JSON array in OUT. Page size 100; more than BF_FORGE_MAX_PAGES pages is an
# error rather than a silently truncated list.
_bf_forge_all() {
  local ep="$1" out="$2" page=1 sep="?" max="${BF_FORGE_MAX_PAGES:-50}"
  case "$ep" in *\?*) sep="&" ;; esac
  : > "$_BF_T/pages"
  while :; do
    _bf_forge_req GET "${ep}${sep}per_page=100&page=$page" || return
    if ! jq -ce 'if type == "array" then . else error("not a list") end' "$_BF_T/body" >> "$_BF_T/pages" 2>/dev/null; then
      _bf_forge_fail 1 "unexpected response from GET $ep: not a JSON list"
      return
    fi
    _bf_forge_has_next || break
    page=$((page + 1))
    if [ "$page" -gt "$max" ]; then
      _bf_forge_fail 1 "GET $ep has more than $max pages (raise BF_FORGE_MAX_PAGES)"
      return
    fi
  done
  jq -s 'add // []' "$_BF_T/pages" > "$out"
}

# ---------------------------------------------------------------- shared jq

# GitHub REST pull request -> the PR shape.
_BF_GH_PR_JQ='{
  number, title, author: (.user.login // "ghost"),
  labels: [(.labels // [])[] | .name],
  draft: (.draft // false),
  state: (if .merged_at then "merged" elif .state == "open" then "open" else "closed" end),
  source_branch: .head.ref, target_branch: .base.ref, head_sha: .head.sha,
  updated_at, changed_lines: ((.additions // 0) + (.deletions // 0)), url: .html_url
}'

# GitHub GraphQL pull request node -> the PR shape.
_BF_GH_NODE_JQ='{
  number, title, author: (.author.login // "ghost"),
  labels: [(.labels.nodes // [])[] | .name],
  draft: .isDraft, state: "open",
  source_branch: .headRefName, target_branch: .baseRefName, head_sha: .headRefOid,
  updated_at: .updatedAt, changed_lines: ((.additions // 0) + (.deletions // 0)), url
}'

_BF_GH_LIST_Q='query($owner: String!, $name: String!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    pullRequests(states: OPEN, first: 50, after: $cursor, orderBy: {field: UPDATED_AT, direction: DESC}) {
      pageInfo { hasNextPage endCursor }
      nodes {
        number title url isDraft additions deletions updatedAt
        headRefName baseRefName headRefOid
        author { login }
        labels(first: 100) { nodes { name } }
      }
    }
  }
}'

# GitLab merge request -> the PR shape; $lines is the changed line count.
# GitLab marks a draft by a title prefix; the shape keeps the title bare.
_BF_GL_MR_JQ='(.draft // .work_in_progress // false) as $draft | {
  number: .iid,
  title: (if $draft then (.title | sub("^\\s*(\\[draft\\]|\\(draft\\)|draft:|wip:)\\s*"; ""; "i")) else .title end),
  author: (.author.username // "ghost"),
  labels: [(.labels // [])[] | if type == "object" then .name else . end],
  draft: $draft,
  state: (if .state == "opened" or .state == "locked" then "open" else .state end),
  source_branch, target_branch, head_sha: .sha,
  updated_at: ((.updated_at // "") | sub("\\.[0-9]+Z$"; "Z")), changed_lines: $lines, url: .web_url
}'

# Counts of added and removed lines in a hunk text without file headers.
_BF_COUNT_JQ='def counts: (. // "") | split("\n")
  | {additions: (map(select(startswith("+"))) | length),
     deletions: (map(select(startswith("-"))) | length)};'

# ---------------------------------------------------------------- PRs

_bf_gh_list_prs() {
  local cursor="" page=0 max="${BF_FORGE_MAX_PAGES:-50}"
  : > "$_BF_T/prs"
  while :; do
    jq -n --arg q "$_BF_GH_LIST_Q" --arg o "$_BF_GH_OWNER" --arg n "$_BF_GH_NAME" --arg c "$cursor" \
      '{query: $q, variables: {owner: $o, name: $n, cursor: (if $c == "" then null else $c end)}}' > "$_BF_T/req.json"
    _bf_forge_req POST graphql "$_BF_T/req.json" || return
    _bf_gh_graphql_errors || return
    jq -c ".data.repository.pullRequests.nodes[] | $_BF_GH_NODE_JQ" "$_BF_T/body" >> "$_BF_T/prs"
    [ "$(jq -r '.data.repository.pullRequests.pageInfo.hasNextPage' "$_BF_T/body")" = true ] || break
    cursor="$(jq -r '.data.repository.pullRequests.pageInfo.endCursor' "$_BF_T/body")"
    page=$((page + 1))
    if [ "$page" -ge "$max" ]; then
      _bf_forge_fail 1 "more than $max pages of pull requests (raise BF_FORGE_MAX_PAGES)"
      return
    fi
  done
  jq -s '.' "$_BF_T/prs"
}

# _bf_gh_graphql_errors — turn GraphQL "errors" in a 200 response into exit codes.
_bf_gh_graphql_errors() {
  local t m
  jq -e '(.errors // []) | length > 0' "$_BF_T/body" >/dev/null 2>&1 || return 0
  t="$(jq -r '.errors[0].type // ""' "$_BF_T/body")"
  m="$(jq -r '.errors[0].message // "GraphQL error"' "$_BF_T/body")"
  case "$t" in
    NOT_FOUND) _bf_forge_fail 3 "not found: $m" ;;
    FORBIDDEN) _bf_forge_fail 4 "not authorized: $m" ;;
    *) _bf_forge_fail 1 "GraphQL error${t:+ $t}: $m" ;;
  esac
}

_bf_gl_list_prs() {
  local iid lines
  _bf_forge_all "$_BF_REPO_EP/merge_requests?state=opened&order_by=updated_at&sort=desc" "$_BF_T/mrs.json" || return
  : > "$_BF_T/prs"
  for iid in $(jq -r '.[].iid' "$_BF_T/mrs.json"); do
    _bf_gl_files "$iid" "$_BF_T/files.json" || return
    lines="$(jq '[.[] | .additions + .deletions] | add // 0' "$_BF_T/files.json")"
    jq -c --argjson i "$iid" --argjson lines "$lines" ".[] | select(.iid == \$i) | $_BF_GL_MR_JQ" \
      "$_BF_T/mrs.json" >> "$_BF_T/prs"
  done
  jq -s '.' "$_BF_T/prs"
}

_bf_forge_list_prs_impl() { "_bf_$(_bf_forge_short)_list_prs"; }
_bf_forge_short() { if [ "$_BF_FORGE" = github ]; then echo gh; else echo gl; fi; }

bf_forge_list_prs() { _bf_forge_run _bf_forge_list_prs_impl; }

_bf_gh_get_pr() {
  _bf_forge_req GET "$_BF_REPO_EP/pulls/$1" || return
  jq "$_BF_GH_PR_JQ" "$_BF_T/body"
}

_bf_gl_get_pr() {
  local lines
  _bf_forge_req GET "$_BF_REPO_EP/merge_requests/$1" || return
  cp -f "$_BF_T/body" "$_BF_T/mr.json"
  _bf_gl_files "$1" "$_BF_T/files.json" || return
  lines="$(jq '[.[] | .additions + .deletions] | add // 0' "$_BF_T/files.json")"
  jq --argjson lines "$lines" "$_BF_GL_MR_JQ" "$_BF_T/mr.json"
}

_bf_forge_get_pr_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "get_pr: NUMBER must be a positive integer, got '${1:-}'"; return; }
  "_bf_$(_bf_forge_short)_get_pr" "$1"
}
bf_forge_get_pr() { _bf_forge_run _bf_forge_get_pr_impl "$@"; }

# The open PR/MR whose source is BRANCH, without its line count, or null.
_bf_forge_find_change_impl() {
  [ -n "${1:-}" ] || { _bf_forge_usage "find_change: BRANCH is required"; return; }
  if [ "$_BF_FORGE" = github ]; then
    _bf_forge_req GET "$_BF_REPO_EP/pulls?state=open&head=$(_bf_forge_uri "$_BF_GH_OWNER:$1")" || return
    jq "if length == 0 then null else .[0] | $_BF_GH_PR_JQ | .changed_lines = null end" "$_BF_T/body"
  else
    _bf_forge_req GET "$_BF_REPO_EP/merge_requests?state=opened&source_branch=$(_bf_forge_uri "$1")" || return
    jq --argjson lines null "if length == 0 then null else .[0] | $_BF_GL_MR_JQ end" "$_BF_T/body"
  fi
}
bf_forge_find_change() { _bf_forge_run _bf_forge_find_change_impl "$@"; }

# ---------------------------------------------------------------- files and diff

# _bf_X_files NUMBER OUT — changed files with their hunks:
# [{path, old_path, status, additions, deletions, patch}]
_bf_gh_files() {
  _bf_forge_all "$_BF_REPO_EP/pulls/$1/files" "$_BF_T/raw-files.json" || return
  jq '[.[] | {
      path: .filename, old_path: (.previous_filename // .filename),
      status: (if .status == "added" then "added" elif .status == "removed" then "deleted"
               elif .status == "renamed" then "renamed" else "modified" end),
      additions: (.additions // 0), deletions: (.deletions // 0), patch: (.patch // "")}]' \
    "$_BF_T/raw-files.json" > "$2"
}

_bf_gl_files() {
  _bf_forge_all "$_BF_REPO_EP/merge_requests/$1/diffs" "$_BF_T/raw-files.json" || return
  jq "$_BF_COUNT_JQ"' [.[] | (.diff | counts) as $c | {
      path: .new_path, old_path: (.old_path // .new_path),
      status: (if .new_file then "added" elif .deleted_file then "deleted"
               elif .renamed_file then "renamed" else "modified" end),
      additions: $c.additions, deletions: $c.deletions, patch: (.diff // "")}]' \
    "$_BF_T/raw-files.json" > "$2"
}

_bf_forge_changed_paths_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "changed_paths: NUMBER must be a positive integer, got '${1:-}'"; return; }
  "_bf_$(_bf_forge_short)_files" "$1" "$_BF_T/files.json" || return
  jq '[.[] | del(.patch)]' "$_BF_T/files.json"
}
bf_forge_changed_paths() { _bf_forge_run _bf_forge_changed_paths_impl "$@"; }

# _bf_forge_assemble_diff FILES_JSON — a unified diff from per-file hunks.
_bf_forge_assemble_diff() {
  jq -j '.[] |
    "diff --git a/\(.old_path) b/\(.path)\n"
    + (if .status == "added" then "--- /dev/null\n" else "--- a/\(.old_path)\n" end)
    + (if .status == "deleted" then "+++ /dev/null\n" else "+++ b/\(.path)\n" end)
    + (.patch | if . == "" or endswith("\n") then . else . + "\n" end)' "$1"
}

_bf_forge_diff_impl() {
  local n="${1:-}" raw="" rc
  [ "${2:-}" = --raw ] && raw=1
  _bf_forge_is_num "$n" || { _bf_forge_usage "diff: NUMBER must be a positive integer, got '$n'"; return; }
  if [ "$_BF_FORGE" = github ]; then
    _bf_forge_api GET "$_BF_REPO_EP/pulls/$n" "" "application/vnd.github.diff"
    rc=$?
    if [ "$rc" -eq 0 ]; then
      cp -f "$_BF_T/body" "$_BF_T/diff"
    elif [ "$rc" -eq 1 ] && [ "$_BF_STATUS" = 406 ]; then
      # Too large for the diff media type: assemble it from the file list.
      _bf_gh_files "$n" "$_BF_T/files.json" || return
      _bf_forge_assemble_diff "$_BF_T/files.json" > "$_BF_T/diff"
    else
      _bf_forge_die "$rc"
      return
    fi
  else
    _bf_gl_files "$n" "$_BF_T/files.json" || return
    _bf_forge_assemble_diff "$_BF_T/files.json" > "$_BF_T/diff"
  fi
  if [ -n "$raw" ]; then
    cat "$_BF_T/diff"
  else
    jq -Rs --argjson n "$n" '{number: $n, diff: .}' "$_BF_T/diff"
  fi
}
bf_forge_diff() { _bf_forge_run _bf_forge_diff_impl "$@"; }

# ---------------------------------------------------------------- comments

# _bf_forge_locate FILES_JSON PATH SIDE LINE — where LINE sits in the diff:
# "added - NEW", "removed OLD -", "context OLD NEW", or "none - -".
_bf_forge_locate() {
  jq -r --arg p "$2" '.[] | select(.path == $p) | .patch' "$1" | awk -v side="$3" -v want="$4" '
    /^@@/ {
      split($0, a, " ")
      o = a[2]; sub(/^-/, "", o); sub(/,.*/, "", o)
      n = a[3]; sub(/^\+/, "", n); sub(/,.*/, "", n)
      o += 0; n += 0; inh = 1; next
    }
    !inh { next }
    {
      c = substr($0, 1, 1)
      if (c == "\\") next
      if (c == "+") { if (side == "new" && n == want) { print "added - " n; found = 1; exit } n++; next }
      if (c == "-") { if (side == "old" && o == want) { print "removed " o " -"; found = 1; exit } o++; next }
      if ((side == "new" && n == want) || (side == "old" && o == want)) { print "context " o " " n; found = 1; exit }
      o++; n++
    }
    END { if (!found) print "none - -" }'
}

_bf_forge_hash() {
  if command -v shasum >/dev/null 2>&1; then
    printf '%s' "$1" | shasum -a 1 | cut -c1-16
  elif command -v sha1sum >/dev/null 2>&1; then
    printf '%s' "$1" | sha1sum | cut -c1-16
  else
    printf '%s' "$1" | cksum | tr -c '0-9\n' '-' | cut -d- -f1
  fi
}

_bf_forge_clean_key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._:-' '_'; }

# Normalize human comments and review bodies for Code Review. IDs include the
# endpoint kind because GitHub uses independent comment and review sequences.
_bf_forge_discussions_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "discussions: expected change number"; return; }
  if [ "$_BF_FORGE" = github ]; then
    _bf_forge_all "$_BF_REPO_EP/pulls/$1/comments" "$_BF_T/inline.json" || return
    _bf_forge_all "$_BF_REPO_EP/issues/$1/comments" "$_BF_T/issues.json" || return
    _bf_forge_all "$_BF_REPO_EP/pulls/$1/reviews" "$_BF_T/reviews.json" || return
    jq -ns --arg mode "${2:-human}" --slurpfile inline "$_BF_T/inline.json" --slurpfile issues "$_BF_T/issues.json" --slurpfile reviews "$_BF_T/reviews.json" '
      [($inline[0][] | . + {kind:"inline"}), ($issues[0][] | . + {kind:"conversation"}), ($reviews[0][] | . + {kind:"review"})]
      | map(select(.id != null and ($mode=="feedback" or .user.type != "Bot") and .state != "PENDING" and ((.body // "") | test("\\S")))
        | {id:("github-" + .kind + ":" + (.id|tostring)),kind,author:(.user.login // "unknown"),body,
           thread:("github-" + .kind + ":" + ((.in_reply_to_id // .id)|tostring)),path,line:(.line // .original_line),
           side:(if .side=="LEFT" then "old" elif .side=="RIGHT" then "new" else null end),
           outdated:(.kind=="inline" and .line==null and .original_line!=null),url:.html_url,state})
      | map(select($mode=="feedback" or (.body | test("<!-- bulletfarm-review key=[A-Za-z0-9._:-]+ -->\\s*$") | not))) | sort_by(.id)'
  else
    _bf_forge_all "$_BF_REPO_EP/merge_requests/$1/discussions" "$_BF_T/discussions.json" || return
    jq --arg mode "${2:-human}" '[.[] as $thread | $thread.notes[] | select(.id!=null and .system!=true and ($mode=="feedback" or .author.bot!=true) and ((.body // "") | test("\\S")))
      | select($mode=="feedback" or (.body | test("<!-- bulletfarm-review key=[A-Za-z0-9._:-]+ -->\\s*$") | not))
      | {id:("gitlab-note:" + (.id|tostring)),thread:$thread.id,kind:(if .position then "inline" else "conversation" end),
         author:(.author.username // "unknown"),body,resolved,path:(.position.new_path // .position.old_path),
         line:(.position.new_line // .position.old_line),side:(if .position.new_line then "new" elif .position.old_line then "old" else null end)}]
      | sort_by(.id)' "$_BF_T/discussions.json"
  fi
}
bf_forge_discussions() { _bf_forge_run _bf_forge_discussions_impl "$@"; }

bf_forge_feedback() { _bf_forge_run _bf_forge_discussions_impl "${1:-}" feedback; }

# ------------------------------------------------ Bullet Farm's own threads

_BF_GH_THREADS_Q='query($owner: String!, $name: String!, $number: Int!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      headRefOid
      reviewThreads(first: 100, after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes { id isResolved isOutdated comments(first: 1) { nodes { createdAt url body } } }
      }
    }
  }
}'

# The key a comment was posted with. Only the start of a thread counts, and of
# several with one key the oldest: nobody can copy a marker before it is there.
_BF_OWN_JQ='def own_key: ((.body // "") | capture("<!-- bulletfarm-review key=(?<k>[A-Za-z0-9._:-]+) -->\\s*\\z") | .k) // empty;
def threads: group_by(.key) | map(min_by(.at) | del(.at));'

# The threads of our review pages, one compact JSON object a line in OUT.
_bf_gh_threads() {
  local cursor="" page=0 max="${BF_FORGE_MAX_PAGES:-50}"
  : > "$2"
  while :; do
    jq -n --arg q "$_BF_GH_THREADS_Q" --arg o "$_BF_GH_OWNER" --arg n "$_BF_GH_NAME" --argjson number "$1" --arg c "$cursor" \
      '{query: $q, variables: {owner: $o, name: $n, number: $number, cursor: (if $c == "" then null else $c end)}}' > "$_BF_T/req.json"
    _bf_forge_req POST graphql "$_BF_T/req.json" || return
    _bf_gh_graphql_errors || return
    _BF_HEAD="$(jq -r '.data.repository.pullRequest.headRefOid // ""' "$_BF_T/body")"
    jq -c "$_BF_OWN_JQ"' .data.repository.pullRequest.reviewThreads.nodes[] | . as $t | .comments.nodes[0] // {}
      | own_key as $key | {key: $key, thread: $t.id, url, at: .createdAt, outdated: $t.isOutdated,
          resolved: $t.isResolved, resolved_by: (if $t.isResolved then "person" else null end)}' "$_BF_T/body" >> "$2" || return
    [ "$(jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage' "$_BF_T/body")" = true ] || break
    cursor="$(jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor' "$_BF_T/body")"
    page=$((page + 1))
    if [ "$page" -ge "$max" ]; then
      _bf_forge_fail 1 "more than $max pages of review threads (raise BF_FORGE_MAX_PAGES)"
      return
    fi
  done
}

# GitHub never resolves a thread by itself: a push only marks it outdated.
# GitLab does when the project resolves outdated threads. The API does not say
# so, but GitLab then adds a system note to the thread ("changed this line in
# version 2 of the diff") at the moment it resolves it, in the pusher's name.
_bf_forge_review_threads_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "review-threads: expected change number"; return; }
  if [ "$_BF_FORGE" = github ]; then
    _bf_gh_threads "$1" "$_BF_T/threads" || return
    _bf_forge_all "$_BF_REPO_EP/issues/$1/comments" "$_BF_T/issues.json" || return
    jq -c "$_BF_OWN_JQ"' .[] | own_key as $key
      | {key: $key, thread: (.id | tostring), url: .html_url, at: .created_at, outdated: false,
         resolved: false, resolved_by: null}' \
      "$_BF_T/issues.json" >> "$_BF_T/threads" || return
  else
    _bf_gl_pr_context "$1" || return
    _bf_forge_all "$_BF_REPO_EP/merge_requests/$1/discussions" "$_BF_T/discussions.json" || return
    jq -c --arg web "$_BF_GL_WEB" --arg head "$_BF_HEAD" "$_BF_OWN_JQ"' def seconds: .[0:19] + "Z" | fromdateiso8601;
      .[] | . as $t | .notes[0] // {} | . as $first | select(.system != true) | own_key as $key
      | [$t.notes[] | select(.resolvable == true)] as $open
      | (($open | length) > 0 and all($open[]; .resolved == true)) as $resolved
      | any($t.notes[]; .system == true and ((.body // "") | startswith("changed this ")) and $first.resolved_at != null
          and .author.username == $first.resolved_by.username
          and ((.created_at | seconds) - ($first.resolved_at | seconds) | . >= -1 and . <= 10)) as $push
      | {key: $key, thread: $t.id, url: ($web + "#note_" + (.id | tostring)), at: .id,
         outdated: (.position != null and .position.head_sha != $head), resolved: $resolved,
         resolved_by: (if $resolved then (if $push then "push" else "person" end) else null end)}' \
      "$_BF_T/discussions.json" > "$_BF_T/threads" || return
  fi
  jq -s --argjson n "$1" --arg h "$_BF_HEAD" "$_BF_OWN_JQ"' {number: $n, head_sha: $h, threads: threads}' "$_BF_T/threads"
}
bf_forge_review_threads() { _bf_forge_run _bf_forge_review_threads_impl "$@"; }

# Open again a thread GitLab resolved by itself. Safe to repeat.
_bf_forge_reopen_thread_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "reopen-thread: expected change number"; return; }
  [[ "${2:-}" =~ ^[A-Za-z0-9_-]+$ ]] || { _bf_forge_usage "reopen-thread: expected a thread ID"; return; }
  [ "$_BF_FORGE" = gitlab ] || { _bf_forge_usage "reopen-thread: only GitLab resolves threads by itself"; return; }
  echo '{"resolved":false}' > "$_BF_T/req.json"
  _bf_forge_req PUT "$_BF_REPO_EP/merge_requests/$1/discussions/$2" "$_BF_T/req.json" || return
  jq -n --argjson n "$1" --arg t "$2" '{number: $n, thread: $t, resolved: false}'
}
bf_forge_reopen_thread() { _bf_forge_run _bf_forge_reopen_thread_impl "$@"; }

# _bf_forge_keys_from FILE — markers found in a JSON list of comments/notes.
_bf_forge_keys_from() {
  jq -r --arg m "$BF_FORGE_MARKER" '.[] | (.body // "")
    | scan("<!-- " + $m + " key=([A-Za-z0-9._:-]+) -->") | .[0]' "$1"
}

_bf_gh_pr_context() {
  _bf_forge_req GET "$_BF_REPO_EP/pulls/$1" || return
  _BF_HEAD="$(jq -r '.head.sha' "$_BF_T/body")"
}

_bf_gl_pr_context() {
  _bf_forge_req GET "$_BF_REPO_EP/merge_requests/$1" || return
  _BF_HEAD="$(jq -r '.sha // ""' "$_BF_T/body")"
  _BF_GL_BASE="$(jq -r '.diff_refs.base_sha // ""' "$_BF_T/body")"
  _BF_GL_START="$(jq -r '.diff_refs.start_sha // ""' "$_BF_T/body")"
  _BF_GL_DHEAD="$(jq -r '.diff_refs.head_sha // ""' "$_BF_T/body")"
  _BF_GL_WEB="$(jq -r '.web_url // ""' "$_BF_T/body")"
}

_bf_gh_existing_keys() {
  _bf_forge_all "$_BF_REPO_EP/pulls/$1/comments" "$_BF_T/c1.json" || return
  _bf_forge_all "$_BF_REPO_EP/issues/$1/comments" "$_BF_T/c2.json" || return
  { _bf_forge_keys_from "$_BF_T/c1.json"; _bf_forge_keys_from "$_BF_T/c2.json"; } > "$_BF_T/keys"
}

_bf_gl_existing_keys() {
  _bf_forge_all "$_BF_REPO_EP/merge_requests/$1/notes" "$_BF_T/c1.json" || return
  _bf_forge_keys_from "$_BF_T/c1.json" > "$_BF_T/keys"
}

# Posting primitives: NUMBER BODY_FILE [...]. They set _BF_RES_ID, _BF_RES_URL
# and _BF_RES_STATUS (posted | fallback) and return the transport's code.
_bf_gh_post_note() {
  jq -n --rawfile b "$2" '{body: $b}' > "$_BF_T/req.json"
  _bf_forge_api POST "$_BF_REPO_EP/issues/$1/comments" "$_BF_T/req.json" || return
  _BF_RES_ID="$(jq -r '.id | tostring' "$_BF_T/body")"
  _BF_RES_URL="$(jq -r '.html_url // ""' "$_BF_T/body")"
  _BF_RES_STATUS=posted
}

_bf_gl_post_note() {
  jq -n --rawfile b "$2" '{body: $b}' > "$_BF_T/req.json"
  _bf_forge_api POST "$_BF_REPO_EP/merge_requests/$1/notes" "$_BF_T/req.json" || return
  _BF_RES_ID="$(jq -r '.id | tostring' "$_BF_T/body")"
  _BF_RES_URL="${_BF_GL_WEB:+$_BF_GL_WEB#note_$_BF_RES_ID}"
  _BF_RES_STATUS=posted
}

# _bf_X_post_inline NUMBER BODY_FILE PATH OLD_PATH KIND OLD NEW
_bf_gh_post_inline() {
  local line side
  if [ "$5" = removed ]; then line="$6"; side=LEFT; else line="$7"; side=RIGHT; fi
  jq -n --rawfile b "$2" --arg c "$_BF_HEAD" --arg p "$3" --argjson l "$line" --arg s "$side" \
    '{body: $b, commit_id: $c, path: $p, line: $l, side: $s}' > "$_BF_T/req.json"
  _bf_forge_api POST "$_BF_REPO_EP/pulls/$1/comments" "$_BF_T/req.json" || return
  _BF_RES_ID="$(jq -r '.id | tostring' "$_BF_T/body")"
  _BF_RES_URL="$(jq -r '.html_url // ""' "$_BF_T/body")"
  _BF_RES_STATUS=posted
}

_bf_gl_post_inline() {
  if [ -z "$_BF_GL_BASE" ] || [ -z "$_BF_GL_START" ] || [ -z "$_BF_GL_DHEAD" ]; then
    _BF_STATUS=400; _BF_MSG="merge request has no diff_refs yet"
    return 1
  fi
  jq -n --rawfile b "$2" --arg np "$3" --arg op "$4" --arg k "$5" --arg o "$6" --arg n "$7" \
    --arg base "$_BF_GL_BASE" --arg start "$_BF_GL_START" --arg head "$_BF_GL_DHEAD" '
    {body: $b, position: ({position_type: "text", base_sha: $base, start_sha: $start, head_sha: $head,
                           old_path: $op, new_path: $np}
      + (if $k == "removed" then {old_line: ($o | tonumber)}
         elif $k == "added" then {new_line: ($n | tonumber)}
         else {old_line: ($o | tonumber), new_line: ($n | tonumber)} end))}' > "$_BF_T/req.json"
  _bf_forge_api POST "$_BF_REPO_EP/merge_requests/$1/discussions" "$_BF_T/req.json" || return
  _BF_RES_ID="$(jq -r '.notes[0].id | tostring' "$_BF_T/body")"
  _BF_RES_URL="${_BF_GL_WEB:+$_BF_GL_WEB#note_$_BF_RES_ID}"
  # GitLab can accept a position it cannot anchor and keep a plain note.
  if [ "$(jq -r '.notes[0].type // ""' "$_BF_T/body")" = DiffNote ]; then
    _BF_RES_STATUS=posted
  else
    _BF_RES_STATUS=fallback
  fi
}

# _bf_forge_public text|review FILE OUT — FILE without this machine's paths
# (lib/local-paths.rb). Everything Bullet Farm writes passes here; without it
# nothing is written.
_bf_forge_public() {
  ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/local-paths.rb" "$1" < "$2" > "$3" ||
    _bf_forge_fail 1 "could not remove local paths from the text to publish"
}

# _bf_forge_marked BODY_FILE KEY OUT [PREFIX] — the body as posted, marker last.
_bf_forge_marked() {
  { [ -n "${4:-}" ] && printf '%s\n\n' "$4"
    cat "$1"
    printf '\n\n<!-- %s key=%s -->' "$BF_FORGE_MARKER" "$2"
  } > "$3"
}

# _bf_forge_result KIND KEY PATH LINE SIDE STATUS [CODE] — one result line.
_bf_forge_result() {
  jq -nc --arg kind "$1" --arg key "$2" --arg path "$3" --arg line "$4" --arg side "$5" \
    --arg st "$6" --arg id "${_BF_RES_ID:-}" --arg url "${_BF_RES_URL:-}" \
    --arg code "${7:-0}" --arg msg "${_BF_MSG:-}" '
    {kind: $kind, key: $key, status: $st, id: (if $id == "" then null else $id end),
     url: (if $url == "" then null else $url end)}
    + (if $kind == "inline" then {path: $path, line: ($line | tonumber? // null), side: $side} else {} end)
    + (if $st == "failed" then {error: {kind: ($code | tonumber | if . == 2 then "usage" elif . == 3 then "not_found"
          elif . == 4 then "auth" elif . == 5 then "rate_limited" else "error" end), message: $msg}} else {} end)' \
    >> "$_BF_T/results"
}

_bf_forge_post_review_impl() {
  local n="${1:-}" file="${2:-}" f count i path line side key loc kind old new rc first_rc=0 s
  _bf_forge_is_num "$n" || { _bf_forge_usage "post_review: NUMBER must be a positive integer, got '$n'"; return; }
  [ -f "$file" ] || { _bf_forge_usage "post_review: review file not found: '$file'"; return; }
  if ! jq -e 'type == "object" and ((.comments // []) | type == "array")
      and ((.summary // "") | type == "string" or type == "object")' "$file" >/dev/null 2>&1; then
    _bf_forge_usage "post_review: $file must be {\"summary\": ..., \"comments\": [...]}"
    return
  fi
  f="$(_bf_forge_short)"
  "_bf_${f}_pr_context" "$n" || return
  if ! jq -e --arg head "$_BF_HEAD" '(.head_sha == null or .head_sha == $head)' "$file" >/dev/null; then
    bf_err "post_review: change head differs from the reviewed commit"
    return 1
  fi
  _bf_forge_public review "$file" "$_BF_T/review.json" || return
  file="$_BF_T/review.json"
  "_bf_${f}_files" "$n" "$_BF_T/files.json" || return
  "_bf_${f}_existing_keys" "$n" || return
  : > "$_BF_T/results"

  count="$(jq '(.comments // []) | length' "$file")"
  i=0
  while [ "$i" -lt "$count" ]; do
    _BF_RES_ID="" _BF_RES_URL="" _BF_MSG=""
    jq -j ".comments[$i].body // \"\" | if type == \"string\" then . else tojson end" "$file" > "$_BF_T/cbody"
    # Fields joined by the unit separator: unlike a tab, it never collapses.
    IFS=$'\037' read -r path line side key <<EOF
$(jq -r ".comments[$i] | [(.path // \"\"), (.line // \"\" | tostring), (.side // \"new\"), (.key // \"\" | tostring)] | join(\"\u001f\")" "$file")
EOF
    i=$((i + 1))
    if [ -z "$path" ] || ! _bf_forge_is_num "$line" || [ ! -s "$_BF_T/cbody" ]; then
      _BF_MSG="comment needs path, a positive line and a body"
      _bf_forge_result inline "${key:-}" "$path" "$line" "$side" failed 2
      [ "$first_rc" -eq 0 ] && first_rc=2
      continue
    fi
    case "$side" in new|old) ;; *)
      _BF_MSG="side must be new or old, got '$side'"
      _bf_forge_result inline "$key" "$path" "$line" "$side" failed 2
      [ "$first_rc" -eq 0 ] && first_rc=2
      continue ;;
    esac
    if [ -z "$key" ]; then
      key="$(_bf_forge_hash "$path|$side|$line|$(cat "$_BF_T/cbody")")"
    else
      key="$(_bf_forge_clean_key "$key")"
    fi
    if grep -qxF "$key" "$_BF_T/keys"; then
      _bf_forge_result inline "$key" "$path" "$line" "$side" skipped
      continue
    fi
    loc="$(_bf_forge_locate "$_BF_T/files.json" "$path" "$side" "$line")"
    read -r kind old new <<EOF
$loc
EOF
    rc=1
    if [ "$kind" != none ]; then
      _bf_forge_marked "$_BF_T/cbody" "$key" "$_BF_T/pbody"
      "_bf_${f}_post_inline" "$n" "$_BF_T/pbody" "$path" \
        "$(jq -r --arg p "$path" '[.[] | select(.path == $p) | .old_path][0] // $p' "$_BF_T/files.json")" \
        "$kind" "$old" "$new"
      rc=$?
    fi
    # Not in the diff, or refused as a position: post it unanchored instead.
    if [ "$kind" = none ] || { [ "$rc" -eq 1 ] && case "$_BF_STATUS" in 400|422) true ;; *) false ;; esac; }; then
      _bf_forge_marked "$_BF_T/cbody" "$key" "$_BF_T/pbody" "\`$path:$line\`"
      "_bf_${f}_post_note" "$n" "$_BF_T/pbody"
      rc=$?
      [ "$rc" -eq 0 ] && _BF_RES_STATUS=fallback
    fi
    if [ "$rc" -eq 0 ]; then
      _bf_forge_result inline "$key" "$path" "$line" "$side" "$_BF_RES_STATUS"
      printf '%s\n' "$key" >> "$_BF_T/keys"
    else
      _bf_forge_result inline "$key" "$path" "$line" "$side" failed "$rc"
      [ "$first_rc" -eq 0 ] && first_rc=$rc
    fi
  done

  # The summary: a string, or {body, key}. Default key "summary".
  jq -j '.summary // "" | if type == "object" then (.body // "") else . end' "$file" > "$_BF_T/cbody"
  if [ -s "$_BF_T/cbody" ]; then
    _BF_RES_ID="" _BF_RES_URL="" _BF_MSG="" rc=0
    key="$(jq -r '.summary | if type == "object" then (.key // "") else "" end' "$file")"
    key="$(_bf_forge_clean_key "${key:-summary}")"
    if grep -qxF "$key" "$_BF_T/keys"; then
      s=skipped
    else
      _bf_forge_marked "$_BF_T/cbody" "$key" "$_BF_T/pbody"
      if "_bf_${f}_post_note" "$n" "$_BF_T/pbody"; then
        s=posted
      else
        rc=$?
        s=failed
        [ "$first_rc" -eq 0 ] && first_rc=$rc
      fi
    fi
    _bf_forge_result summary "$key" "" "" "" "$s" "${rc:-0}"
  fi

  jq -s --argjson n "$n" --arg h "$_BF_HEAD" '
    {number: $n, head_sha: $h,
     comments: [.[] | select(.kind == "inline")],
     summary: ([.[] | select(.kind == "summary")][0] // null),
     counts: (reduce .[] as $r ({posted: 0, fallback: 0, skipped: 0, failed: 0}; .[$r.status] += 1))}' \
    "$_BF_T/results"
  return "$first_rc"
}
bf_forge_post_review() { _bf_forge_run _bf_forge_post_review_impl "$@"; }

# bf_forge_post_inline NUMBER PATH LINE SIDE BODY_FILE [KEY]
bf_forge_post_inline() {
  local tmp rc
  [ -f "${5:-}" ] || { _bf_forge_fail 2 "post_inline: body file not found: '${5:-}'"; return; }
  tmp="$(mktemp "${TMPDIR:-/tmp}/bf-forge-review.XXXXXX")" || return 1
  jq -n --arg p "${2:-}" --arg l "${3:-}" --arg s "${4:-}" --rawfile b "$5" --arg k "${6:-}" \
    '{comments: [{path: $p, line: ($l | tonumber? // $l), side: $s, body: $b}
                 + (if $k == "" then {} else {key: $k} end)]}' > "$tmp"
  bf_forge_post_review "${1:-}" "$tmp"
  rc=$?
  rm -f "$tmp"
  return "$rc"
}

# bf_forge_post_summary NUMBER BODY_FILE [KEY]
bf_forge_post_summary() {
  local tmp rc
  [ -f "${2:-}" ] || { _bf_forge_fail 2 "post_summary: body file not found: '${2:-}'"; return; }
  tmp="$(mktemp "${TMPDIR:-/tmp}/bf-forge-review.XXXXXX")" || return 1
  jq -n --rawfile b "$2" --arg k "${3:-}" \
    '{summary: ({body: $b} + (if $k == "" then {} else {key: $k} end)), comments: []}' > "$tmp"
  bf_forge_post_review "${1:-}" "$tmp"
  rc=$?
  rm -f "$tmp"
  return "$rc"
}

# ---------------------------------------------------------------- labels

_bf_forge_label_args() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "label: NUMBER must be a positive integer, got '${1:-}'"; return; }
  [ -n "${2:-}" ] || { _bf_forge_usage "label: LABEL must not be empty"; return; }
  case "$2" in *,*) _bf_forge_usage "label: LABEL must not contain a comma, got '$2'"; return ;; esac
}

_bf_gh_add_label() {
  local rc
  _bf_forge_req GET "$_BF_REPO_EP/issues/$1" || return
  _bf_forge_api GET "$_BF_REPO_EP/labels/$(_bf_forge_uri "$2")"
  rc=$?
  if [ "$rc" -eq 3 ]; then
    jq -n --arg n "$2" '{name: $n, color: "ededed"}' > "$_BF_T/req.json"
    _bf_forge_api POST "$_BF_REPO_EP/labels" "$_BF_T/req.json"
    rc=$?
    # 422: created meanwhile by someone else; fine.
    [ "$rc" -ne 0 ] && [ "$_BF_STATUS" = 422 ] && rc=0
  fi
  [ "$rc" -eq 0 ] || { _bf_forge_die "$rc"; return; }
  jq -n --arg n "$2" '{labels: [$n]}' > "$_BF_T/req.json"
  _bf_forge_req POST "$_BF_REPO_EP/issues/$1/labels" "$_BF_T/req.json" || return
  jq --argjson n "$1" '{number: $n, labels: [.[].name]}' "$_BF_T/body"
}

_bf_gh_remove_label() {
  local rc
  _bf_forge_req GET "$_BF_REPO_EP/issues/$1" || return
  cp -f "$_BF_T/body" "$_BF_T/issue.json"
  _bf_forge_api DELETE "$_BF_REPO_EP/issues/$1/labels/$(_bf_forge_uri "$2")"
  rc=$?
  case "$rc" in
    0) jq --argjson n "$1" '{number: $n, labels: [.[].name]}' "$_BF_T/body" ;;
    # 404 here means the label was not on it: already removed.
    3) jq --argjson n "$1" --arg l "$2" '{number: $n, labels: [.labels[].name | select(. != $l)]}' "$_BF_T/issue.json" ;;
    *) _bf_forge_die "$rc" ;;
  esac
}

_bf_gl_add_label() {
  local rc
  _bf_forge_req GET "$_BF_REPO_EP/merge_requests/$1" || return
  _bf_forge_api GET "$_BF_REPO_EP/labels/$(_bf_forge_uri "$2")"
  rc=$?
  if [ "$rc" -eq 3 ]; then
    jq -n --arg n "$2" '{name: $n, color: "#ededed"}' > "$_BF_T/req.json"
    _bf_forge_api POST "$_BF_REPO_EP/labels" "$_BF_T/req.json"
    rc=$?
    # 409: created meanwhile by someone else; fine.
    [ "$rc" -ne 0 ] && [ "$_BF_STATUS" = 409 ] && rc=0
  fi
  [ "$rc" -eq 0 ] || { _bf_forge_die "$rc"; return; }
  jq -n --arg n "$2" '{add_labels: $n}' > "$_BF_T/req.json"
  _bf_forge_req PUT "$_BF_REPO_EP/merge_requests/$1" "$_BF_T/req.json" || return
  jq --argjson n "$1" '{number: $n, labels: [.labels[] | if type == "object" then .name else . end]}' "$_BF_T/body"
}

_bf_gl_remove_label() {
  jq -n --arg n "$2" '{remove_labels: $n}' > "$_BF_T/req.json"
  _bf_forge_req PUT "$_BF_REPO_EP/merge_requests/$1" "$_BF_T/req.json" || return
  jq --argjson n "$1" '{number: $n, labels: [.labels[] | if type == "object" then .name else . end]}' "$_BF_T/body"
}

_bf_forge_add_label_impl() { _bf_forge_label_args "$@" || return; "_bf_$(_bf_forge_short)_add_label" "$1" "$2"; }
_bf_forge_remove_label_impl() { _bf_forge_label_args "$@" || return; "_bf_$(_bf_forge_short)_remove_label" "$1" "$2"; }
bf_forge_add_label() { _bf_forge_run _bf_forge_add_label_impl "$@"; }
bf_forge_remove_label() { _bf_forge_run _bf_forge_remove_label_impl "$@"; }

_bf_forge_get_repo_impl() {
  _bf_forge_req GET "$_BF_REPO_EP" || return
  jq -e '(.full_name // .path_with_namespace) as $path | select($path | type == "string" and length > 0)
    | {repository: $path, default_branch}' "$_BF_T/body" || _bf_forge_fail 1 "invalid repository response"
}
bf_forge_get_repo() { _bf_forge_run _bf_forge_get_repo_impl; }

# The selected forge after validation, without a request: exit 2 when the
# forge, repository, host or CLI is unusable.
_bf_forge_config_impl() {
  jq -n --arg f "$_BF_FORGE" --arg r "$_BF_REPO" --arg h "$_BF_HOST" '{forge: $f, repository: $r, host: $h}'
}
bf_forge_config() { _bf_forge_run _bf_forge_config_impl; }

# ---------------------------------------------------------------- draft PR

_bf_gh_open_draft() {
  local src="$1" title="$2" bodyf="$3" target="$4" rc
  if [ -z "$target" ]; then
    _bf_forge_req GET "$_BF_REPO_EP" || return
    target="$(jq -r '.default_branch' "$_BF_T/body")"
  fi
  jq -n --arg h "$src" --arg b "$target" --arg t "$title" --rawfile d "$bodyf" \
    '{title: $t, body: $d, head: $h, base: $b, draft: true}' > "$_BF_T/req.json"
  _bf_forge_api POST "$_BF_REPO_EP/pulls" "$_BF_T/req.json"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    jq '{number, url: .html_url, existing: false}' "$_BF_T/body"
    return
  fi
  [ "$_BF_STATUS" = 422 ] || { _bf_forge_die "$rc"; return; }
  # 422 is also "a pull request already exists": return that one.
  _BF_SAVED_MSG="$_BF_MSG"
  _bf_forge_req GET "$_BF_REPO_EP/pulls?state=open&head=$(_bf_forge_uri "$_BF_GH_OWNER:$src")" || return
  if [ "$(jq 'length' "$_BF_T/body")" -gt 0 ]; then
    jq '.[0] | {number, url: .html_url, existing: true}' "$_BF_T/body"
  else
    _bf_forge_fail 1 "$_BF_SAVED_MSG" 422
  fi
}

_bf_gl_open_draft() {
  local src="$1" title="$2" bodyf="$3" target="$4" rc
  if [ -z "$target" ]; then
    _bf_forge_req GET "$_BF_REPO_EP" || return
    target="$(jq -r '.default_branch' "$_BF_T/body")"
  fi
  case "$title" in Draft:*|draft:*) ;; *) title="Draft: $title" ;; esac
  jq -n --arg s "$src" --arg b "$target" --arg t "$title" --rawfile d "$bodyf" \
    '{source_branch: $s, target_branch: $b, title: $t, description: $d}' > "$_BF_T/req.json"
  _bf_forge_api POST "$_BF_REPO_EP/merge_requests" "$_BF_T/req.json"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    jq '{number: .iid, url: .web_url, existing: false}' "$_BF_T/body"
    return
  fi
  [ "$_BF_STATUS" = 409 ] || { _bf_forge_die "$rc"; return; }
  # 409: an open merge request already exists for this source branch.
  _BF_SAVED_MSG="$_BF_MSG"
  _bf_forge_req GET "$_BF_REPO_EP/merge_requests?state=opened&source_branch=$(_bf_forge_uri "$src")" || return
  if [ "$(jq 'length' "$_BF_T/body")" -gt 0 ]; then
    jq '.[0] | {number: .iid, url: .web_url, existing: true}' "$_BF_T/body"
  else
    _bf_forge_fail 1 "$_BF_SAVED_MSG" 409
  fi
}

_bf_forge_open_draft_impl() {
  [ -n "${1:-}" ] || { _bf_forge_usage "open_draft: SOURCE branch is required"; return; }
  [ -n "${2:-}" ] || { _bf_forge_usage "open_draft: TITLE is required"; return; }
  [ -f "${3:-}" ] || { _bf_forge_usage "open_draft: body file not found: '${3:-}'"; return; }
  printf '%s' "$2" > "$_BF_T/title"
  _bf_forge_public text "$_BF_T/title" "$_BF_T/public-title" && _bf_forge_public text "$3" "$_BF_T/public.md" || return
  "_bf_$(_bf_forge_short)_open_draft" "$1" "$(cat "$_BF_T/public-title")" "$_BF_T/public.md" "${4:-}"
}
bf_forge_open_draft() { _bf_forge_run _bf_forge_open_draft_impl "$@"; }

# ---------------------------------------------------------------- description

# The description exactly as stored. A response that is not this PR/MR, or
# carries no description field, is an error: a caller that writes back what
# it read must never mistake one for an empty description.
_bf_forge_read_body_impl() {
  local field=body id=number path=pulls
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "read_body: NUMBER must be a positive integer, got '${1:-}'"; return; }
  if [ "$_BF_FORGE" = gitlab ]; then field=description id=iid path=merge_requests; fi
  _bf_forge_req GET "$_BF_REPO_EP/$path/$1" || return
  jq -e --argjson n "$1" --arg f "$field" --arg id "$id" '
    select(type == "object" and .[$id] == $n and has($f) and (.[$f] | type == "string" or . == null))
    | {number: .[$id],
       state: (if .merged_at then "merged" elif .state == "open" or .state == "opened" or .state == "locked" then "open" else .state end),
       draft: (.draft // .work_in_progress // false), body: (.[$f] // "")}' "$_BF_T/body" > "$_BF_T/description" 2>/dev/null ||
    { _bf_forge_fail 1 "unexpected response from GET $_BF_REPO_EP/$path/$1: no description"; return; }
  cat "$_BF_T/description"
}
bf_forge_read_body() { _bf_forge_run _bf_forge_read_body_impl "$@"; }

# One request carries the whole description and no other field, so title,
# labels and draft state stay as they are. It is sent as given: most of it is
# what people wrote, and the caller took the local paths out of its own part.
_bf_forge_update_body_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "update_body: NUMBER must be a positive integer, got '${1:-}'"; return; }
  [ -f "${2:-}" ] || { _bf_forge_usage "update_body: body file not found: '${2:-}'"; return; }
  if [ "$_BF_FORGE" = github ]; then
    jq -n --rawfile b "$2" '{body: $b}' > "$_BF_T/req.json" || return 1
    _bf_forge_req PATCH "$_BF_REPO_EP/pulls/$1" "$_BF_T/req.json" || return
    jq -e '{number, url: .html_url}' "$_BF_T/body" || _bf_forge_fail 1 "unexpected response while updating the description"
  else
    jq -n --rawfile b "$2" '{description: $b}' > "$_BF_T/req.json" || return 1
    _bf_forge_req PUT "$_BF_REPO_EP/merge_requests/$1" "$_BF_T/req.json" || return
    jq -e '{number: .iid, url: .web_url}' "$_BF_T/body" || _bf_forge_fail 1 "unexpected response while updating the description"
  fi
}
bf_forge_update_body() { _bf_forge_run _bf_forge_update_body_impl "$@"; }

# ---------------------------------------------------------------- issues

_bf_forge_read_issue_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "read_issue: NUMBER must be a positive integer, got '${1:-}'"; return; }
  if [ "$_BF_FORGE" = github ]; then
    _bf_forge_req GET "$_BF_REPO_EP/issues/$1" || return
    jq '{number, title, body: (.body // ""), labels: [.labels[] | if type == "object" then .name else . end],
         state: (if .state == "open" then "open" else "closed" end), url: .html_url}' "$_BF_T/body"
  else
    _bf_forge_req GET "$_BF_REPO_EP/issues/$1" || return
    jq '{number: .iid, title, body: (.description // ""), labels: [.labels[] | if type == "object" then .name else . end],
         state: (if .state == "opened" then "open" else "closed" end), url: .web_url}' "$_BF_T/body"
  fi
}
bf_forge_read_issue() { _bf_forge_run _bf_forge_read_issue_impl "$@"; }

# ---------------------------------------------------------------- checks

# Check results as one shape on both forges (docs/forge.md, "Check results").
# A word this table does not know is `unknown`, never passed. The overall
# state is passed only when at least one check passed and every other one
# passed or was skipped; a failed check the project allows to fail (GitLab
# allow_failure) does not make the change failing.
_BF_CHECKS_JQ='
  def gh_state: (. // "") | ascii_upcase
    | if . == "SUCCESS" then "passed"
      elif IN("NEUTRAL", "SKIPPED") then "skipped"
      elif IN("FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE") then "failed"
      elif IN("EXPECTED", "PENDING", "QUEUED", "IN_PROGRESS", "REQUESTED", "WAITING") then "running"
      else "unknown" end;
  def gl_state($may_fail): (. // "") | ascii_downcase
    | if . == "success" then "passed"
      elif . == "skipped" or (. == "manual" and $may_fail) then "skipped"
      elif IN("failed", "canceled", "canceling") then "failed"
      elif IN("created", "waiting_for_resource", "waiting_for_callback", "preparing", "pending", "running", "manual", "scheduled") then "running"
      else "unknown" end;
  def line($max): (. // "") | gsub("\\p{Cc}+"; " ") | gsub("^ +| +$"; "") | .[0:$max];
  def link: if type == "string" and test("^https?://[^\\s]+$") then . else null end;
  def overall: map(select((.state == "failed" and .may_fail) | not) | .state) as $s
    | if length == 0 then "none"
      elif any($s[]; . == "failed") then "failed"
      elif any($s[]; . == "running") then "running"
      elif any($s[]; . == "unknown") then "unknown"
      elif any($s[]; . == "passed") then "passed"
      else "skipped" end;
  def counts: . as $all | reduce ("passed", "failed", "running", "skipped", "unknown") as $k
    ({}; .[$k] = ([$all[] | select(.state == $k)] | length));
  def ordered: sort_by([{failed: 0, unknown: 1, running: 2, passed: 3, skipped: 4}[.state], .may_fail, .name, .group, .id]);
  # One workflow can run again for the same commit (a label, an edit, a
  # superseded run that was cancelled): only its latest result counts.
  def gh_checks: [.[] | if .__typename == "CheckRun" then
        {id: "github-check:\(.databaseId)", name: (.name | line(200)),
         group: (.checkSuite.workflowRun.workflow.name | line(200)),
         key: ["run", .name, .checkSuite.workflowRun.workflow.name, .checkSuite.workflowRun.event, .checkSuite.app.slug],
         at: (.startedAt // "9999"), n: (.databaseId // 0),
         state: (if .status == "COMPLETED" then (.conclusion | gh_state) else (.status | gh_state) end),
         result: ((if .status == "COMPLETED" then .conclusion else .status end) | line(40) | ascii_downcase),
         required: (if has("isRequired") then .isRequired else null end),
         url: (.detailsUrl | link), detail: (.title | line(300))}
      else
        {id: "github-status:\(.context | line(200))", name: (.context | line(200)), group: "",
         key: ["status", .context], at: (.createdAt // ""), n: 0,
         state: (.state | gh_state), result: (.state | line(40) | ascii_downcase),
         required: (if has("isRequired") then .isRequired else null end),
         url: (.targetUrl | link), detail: (.description | line(300))}
      end | .may_fail = false]
    | group_by(.key) | map(max_by([.at, .n]) | del(.key, .at, .n)) | ordered;
  # GitHub reports a required check that never ran only in its own rollup.
  def gh_overall($rollup): overall as $o
    | if ($o | IN("passed", "skipped", "none")) and (($rollup // "") | gh_state) == "running" then "running" else $o end;
'

# _bf_gh_checks_fields REQUIRED CURSOR — what one commit's checks are read from.
_bf_gh_checks_fields() {
  local required="" after=""
  [ -n "$1" ] && required="isRequired(pullRequestNumber: $1)"
  [ -n "$2" ] && after=", after: $(jq -n --arg c "$2" '$c')"
  printf '%s' "... on Commit { oid statusCheckRollup { state contexts(first: 100$after) {
    pageInfo { hasNextPage endCursor }
    nodes { __typename
      ... on CheckRun { databaseId name status conclusion startedAt title detailsUrl $required
        checkSuite { app { slug } workflowRun { event workflow { name } } } }
      ... on StatusContext { context state createdAt description targetUrl $required }
    } } } }"
}

# _bf_gh_checks_query FIELDS — run one query over the repository.
_bf_gh_checks_query() {
  jq -n --arg q "query(\$owner: String!, \$name: String!) { repository(owner: \$owner, name: \$name) { $1 } }" \
    --arg o "$_BF_GH_OWNER" --arg n "$_BF_GH_NAME" '{query: $q, variables: {owner: $o, name: $n}}' > "$_BF_T/req.json"
  _bf_forge_req POST graphql "$_BF_T/req.json" || return
  _bf_gh_graphql_errors
}

# _bf_gh_commit_contexts ALIAS NUMBER SHA REQUIRED OUT — follow the pages that
# remain after the first, which the last body holds under ALIAS.
_bf_gh_commit_contexts() {
  local alias="$1" sha="$3" required="$4" out="$5" page=1 max="${BF_FORGE_MAX_PAGES:-50}" cursor
  jq -c --arg a "$alias" '.data.repository[$a]' "$_BF_T/body" > "$_BF_T/commit.json"
  if ! jq -e --arg s "$sha" 'type == "object" and .oid == $s' "$_BF_T/commit.json" >/dev/null; then
    _bf_forge_fail 3 "not found: commit $sha in $_BF_REPO"
    return
  fi
  jq -c '.statusCheckRollup.contexts.nodes // []' "$_BF_T/commit.json" > "$_BF_T/contexts"
  jq -r '.statusCheckRollup.state // ""' "$_BF_T/commit.json" > "$_BF_T/rollup"
  while [ "$(jq -r '.statusCheckRollup.contexts.pageInfo.hasNextPage // false' "$_BF_T/commit.json")" = true ]; do
    page=$((page + 1))
    if [ "$page" -gt "$max" ]; then
      _bf_forge_fail 1 "commit $sha has more than $max pages of checks (raise BF_FORGE_MAX_PAGES)"
      return
    fi
    cursor="$(jq -r '.statusCheckRollup.contexts.pageInfo.endCursor' "$_BF_T/commit.json")"
    _bf_gh_checks_query "c: object(oid: \"$sha\") { $(_bf_gh_checks_fields "$required" "$cursor") }" || return
    jq -c '.data.repository.c' "$_BF_T/body" > "$_BF_T/commit.json"
    if ! jq -ce '.statusCheckRollup.contexts.nodes | arrays' "$_BF_T/commit.json" >> "$_BF_T/contexts"; then
      _bf_forge_fail 1 "unexpected response while reading the checks of $sha"
      return
    fi
  done
  jq -s --argjson n "$2" --arg s "$sha" --rawfile rollup "$_BF_T/rollup" "$_BF_CHECKS_JQ"'
    (add // []) | gh_checks | {number: $n, head_sha: $s, state: gh_overall($rollup | rtrimstr("\n")), counts: counts, checks: .}' \
    "$_BF_T/contexts" > "$out"
}

_bf_gh_checks() {
  _bf_gh_checks_query "pullRequest(number: $1) { headRefOid } c: object(oid: \"$2\") { $(_bf_gh_checks_fields "$1" "") }" || return
  local head
  head="$(jq -r '.data.repository.pullRequest.headRefOid // ""' "$_BF_T/body")"
  _bf_gh_commit_contexts c "$1" "$2" "$1" "$_BF_T/checks.json" || return
  jq --arg h "$head" '.change_head_sha = (if $h == "" then null else $h end)' "$_BF_T/checks.json"
}

# Twenty commits a request: the runs list reads many changes at once.
_bf_gh_checks_many() {
  local pair fields="" i=0 all="$*"
  : > "$_BF_T/many"
  while [ $# -gt 0 ]; do
    fields="$fields c$i: object(oid: \"${1#*:}\") { $(_bf_gh_checks_fields "" "") }"
    i=$((i + 1)); shift
    if [ "$i" -eq 20 ] || [ $# -eq 0 ]; then
      _bf_gh_checks_query "$fields" || return
      cp -f "$_BF_T/body" "$_BF_T/batch.$(wc -l < "$_BF_T/many" | tr -d ' ')"
      printf '%s\n' "$i" >> "$_BF_T/many"
      fields="" i=0
    fi
  done
  set -- $all
  : > "$_BF_T/results"
  local batch=0 size
  while read -r size; do
    i=0
    while [ "$i" -lt "$size" ]; do
      pair="$1"; shift
      cp -f "$_BF_T/batch.$batch" "$_BF_T/body"
      if jq -e --arg a "c$i" '.data.repository[$a].oid' "$_BF_T/body" >/dev/null 2>&1; then
        _bf_gh_commit_contexts "c$i" "${pair%%:*}" "${pair#*:}" "" "$_BF_T/one.json" || return
        jq -c 'del(.checks)' "$_BF_T/one.json" >> "$_BF_T/results"
      else
        _bf_forge_checks_unknown "$pair" "The forge does not have this revision."
      fi
      i=$((i + 1))
    done
    batch=$((batch + 1))
  done < "$_BF_T/many"
  jq -s . "$_BF_T/results"
}

# _bf_forge_checks_unknown NUMBER:SHA REASON — a change whose checks are not known.
_bf_forge_checks_unknown() {
  jq -nc --argjson n "${1%%:*}" --arg s "${1#*:}" --arg r "$2" \
    '{number: $n, head_sha: $s, state: "unknown", reason: $r}' >> "$_BF_T/results"
}

# _bf_gl_pipeline NUMBER SHA — the pipeline GitLab judges that revision by,
# in $_BF_T/pipeline.json, or null: merge request pipelines before branch
# pipelines, the newest first. A merged-results pipeline runs on a merge
# commit, so it counts only when SHA is one of that commit's parents.
_bf_gl_pipeline() {
  local row id tried=0
  _bf_forge_all "$_BF_REPO_EP/merge_requests/$1/pipelines" "$_BF_T/pipelines.json" || return
  echo null > "$_BF_T/pipeline.json"
  jq -c --arg s "$2" --arg m "refs/merge-requests/$1/" '
    sort_by([(if .source == "merge_request_event" then 0 else 1 end), -.id])[]
    | select(.sha == $s or ((.ref // "") | startswith($m) and (endswith("/head") | not)))' \
    "$_BF_T/pipelines.json" > "$_BF_T/candidates"
  while read -r row; do
    id="$(jq -r .sha <<< "$row")"
    if [ "$id" != "$2" ]; then
      [ "$tried" -lt 5 ] || continue
      tried=$((tried + 1))
      _bf_forge_req GET "$_BF_REPO_EP/repository/commits/$id" || return
      jq -e --arg s "$2" '(.parent_ids // []) | index($s) != null' "$_BF_T/body" >/dev/null || continue
    fi
    printf '%s\n' "$row" > "$_BF_T/pipeline.json"
    return 0
  done < "$_BF_T/candidates"
}

_bf_gl_checks() {
  local head must=null
  _bf_forge_req GET "$_BF_REPO_EP/merge_requests/$1" || return
  head="$(jq -r '.sha // ""' "$_BF_T/body")"
  _bf_gl_pipeline "$1" "$2" || return
  echo '[]' > "$_BF_T/jobs.json"
  if [ "$(cat "$_BF_T/pipeline.json")" != null ]; then
    _bf_forge_all "$_BF_REPO_EP/pipelines/$(jq -r .id "$_BF_T/pipeline.json")/jobs" "$_BF_T/jobs.json" || return
    # Whether a failing job blocks the merge is a project setting; without it
    # the checks say nothing about being required.
    if _bf_forge_api GET "$_BF_REPO_EP"; then
      must="$(jq '.only_allow_merge_if_pipeline_succeeds | if type == "boolean" then . else null end' "$_BF_T/body")"
    fi
  fi
  jq --argjson n "$1" --arg s "$2" --arg h "$head" --argjson must "$must" --slurpfile p "$_BF_T/pipeline.json" "$_BF_CHECKS_JQ"'
    [.[] | (.allow_failure // false) as $may | {
        id: "gitlab-job:\(.id)", name: (.name | line(200)), group: (.stage | line(200)),
        state: (.status | gl_state($may)), result: (.status | line(40)),
        required: (if $must == null then null else ($must and ($may | not)) end),
        url: (.web_url | link), detail: (.failure_reason | line(300)), may_fail: $may}]
    | . as $jobs | $p[0] as $pipeline
    # A pipeline can fail, or still run, for a reason that is no job of its
    # own: an invalid configuration, an external status, a child pipeline.
    | (if $pipeline == null then [] else
        ($pipeline.status | gl_state(false)) as $state | ($jobs | overall) as $seen
        | if ($state == "failed" and $seen != "failed") or ($state == "running" and ($seen | IN("failed", "running") | not))
            or ($state == "unknown" and $seen != "failed") or ($jobs | length) == 0 then
            [{id: "gitlab-pipeline:\($pipeline.id)", name: "pipeline", group: "", state: $state,
              result: ($pipeline.status | line(40)), required: $must, url: ($pipeline.web_url | link), detail: "", may_fail: false}]
          else [] end end) + $jobs
    | ordered | {number: $n, head_sha: $s, state: overall, counts: counts, checks: ., change_head_sha: (if $h == "" then null else $h end)}' \
    "$_BF_T/jobs.json"
}

# One GraphQL request reads the head pipeline of up to a hundred merge
# requests. GitLab binds it to diffHeadSha, so another revision is unknown.
_bf_gl_checks_many() {
  local pair
  : > "$_BF_T/results"
  printf '%s\n' "$@" | jq -R 'split(":")[0]' | jq -s --arg p "$_BF_REPO" '{
    query: "query($path: ID!, $iids: [String!]) { project(fullPath: $path) { mergeRequests(iids: $iids, first: 100) { nodes { iid diffHeadSha headPipeline { status } } } } }",
    variables: {path: $p, iids: unique}}' > "$_BF_T/req.json"
  _bf_forge_req POST graphql "$_BF_T/req.json" || return
  _bf_gh_graphql_errors || return
  if ! jq -e '.data.project | type == "object"' "$_BF_T/body" >/dev/null; then
    _bf_forge_fail 3 "not found: project $_BF_REPO"
    return
  fi
  for pair in "$@"; do
    jq -c --arg i "${pair%%:*}" --arg s "${pair#*:}" "$_BF_CHECKS_JQ"'
      first(.data.project.mergeRequests.nodes[] | select(.iid == $i)) // null
      | {number: ($i | tonumber), head_sha: $s} + (
          if . == null then {state: "unknown", reason: "The forge does not have this merge request."}
          elif .diffHeadSha != $s then {state: "unknown", reason: "The merge request has moved to another revision."}
          elif .headPipeline == null then {state: "none"}
          else {state: (.headPipeline.status | gl_state(false))} end)' "$_BF_T/body" >> "$_BF_T/results"
  done
  jq -s . "$_BF_T/results"
}

_bf_forge_is_sha() { [[ "${1:-}" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; }

_bf_forge_checks_impl() {
  _bf_forge_is_num "${1:-}" || { _bf_forge_usage "checks: NUMBER must be a positive integer, got '${1:-}'"; return; }
  _bf_forge_is_sha "${2:-}" || { _bf_forge_usage "checks: SHA must be a full commit ID, got '${2:-}'"; return; }
  "_bf_$(_bf_forge_short)_checks" "$1" "$2"
}
bf_forge_checks() { _bf_forge_run _bf_forge_checks_impl "$@"; }

_bf_forge_checks_many_impl() {
  local pair
  [ $# -gt 0 ] && [ $# -le 100 ] || { _bf_forge_usage "checks_many: expected 1 to 100 NUMBER:SHA arguments"; return; }
  for pair in "$@"; do
    _bf_forge_is_num "${pair%%:*}" && _bf_forge_is_sha "${pair#*:}" ||
      { _bf_forge_usage "checks_many: expected NUMBER:SHA, got '$pair'"; return; }
  done
  "_bf_$(_bf_forge_short)_checks_many" "$@"
}
bf_forge_checks_many() { _bf_forge_run _bf_forge_checks_many_impl "$@"; }

# The end of a failed check's log, bounded and with credentials removed
# (lib/log-excerpt.rb). A forge that offers none is an answer, not an error.
_bf_forge_check_excerpt_impl() {
  local id="${1:-}" n="${1#*:}" ep="" why="The forge offers no log for this check."
  case "$id" in
    github-check:*|gitlab-job:*) _bf_forge_is_num "$n" || { _bf_forge_usage "check_excerpt: malformed check ID '$id'"; return; } ;;
    github-status:?*|gitlab-pipeline:?*) ;;
    *) _bf_forge_usage "check_excerpt: expected a check ID from checks, got '$id'"; return ;;
  esac
  case "$_BF_FORGE $id" in
    "github github-check:"*) ep="$_BF_REPO_EP/actions/jobs/$n/logs" ;;
    "gitlab gitlab-job:"*) ep="$_BF_REPO_EP/jobs/$n/trace" ;;
  esac
  : > "$_BF_T/log"
  if [ -n "$ep" ]; then
    if _bf_forge_api GET "$ep"; then
      cp -f "$_BF_T/body" "$_BF_T/log"
    else
      why="The log could not be read: $_BF_MSG"
      # A check another app reports has no job log but may carry its own text.
      if [ "$_BF_FORGE" = github ] && _bf_forge_api GET "$_BF_REPO_EP/check-runs/$n"; then
        jq -r '[.output.title, .output.summary, .output.text] | map(strings | select(test("\\S"))) | join("\n\n")' \
          "$_BF_T/body" > "$_BF_T/log" 2>/dev/null
      fi
    fi
  fi
  ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/log-excerpt.rb" < "$_BF_T/log" > "$_BF_T/excerpt.json" ||
    { _bf_forge_fail 1 "could not read the log of $id"; return; }
  jq --arg id "$id" --arg why "$why" '{id: $id} + . + (if .excerpt == "" then {unavailable: $why} else {} end)' "$_BF_T/excerpt.json"
}
bf_forge_check_excerpt() { _bf_forge_run _bf_forge_check_excerpt_impl "$@"; }

# ---------------------------------------------------------------- command

_bf_forge_main() {
  local op
  while [ $# -gt 0 ]; do
    case "$1" in
      --forge) BULLETFARM_FORGE="${2:-}"; shift 2 ;;
      --repo) BULLETFARM_FORGE_REPO="${2:-}"; shift 2 ;;
      --host) BULLETFARM_FORGE_HOST="${2:-}"; shift 2 ;;
      *) break ;;
    esac
  done
  export BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
  op="${1:-}"
  [ $# -gt 0 ] && shift
  case "$op" in
    config) bf_forge_config ;;
    get-repo) bf_forge_get_repo ;;
    list-prs) bf_forge_list_prs "$@" ;;
    get-pr) bf_forge_get_pr "$@" ;;
    find-change) bf_forge_find_change "$@" ;;
    changed-paths) bf_forge_changed_paths "$@" ;;
    diff) bf_forge_diff "$@" ;;
    discussions) bf_forge_discussions "$@" ;;
    feedback) bf_forge_feedback "$@" ;;
    review-threads) bf_forge_review_threads "$@" ;;
    reopen-thread) bf_forge_reopen_thread "$@" ;;
    post-review) bf_forge_post_review "$@" ;;
    post-inline) bf_forge_post_inline "$@" ;;
    post-summary) bf_forge_post_summary "$@" ;;
    add-label) bf_forge_add_label "$@" ;;
    remove-label) bf_forge_remove_label "$@" ;;
    open-draft) bf_forge_open_draft "$@" ;;
    read-body) bf_forge_read_body "$@" ;;
    update-body) bf_forge_update_body "$@" ;;
    read-issue) bf_forge_read_issue "$@" ;;
    checks) bf_forge_checks "$@" ;;
    checks-many) bf_forge_checks_many "$@" ;;
    check-excerpt) bf_forge_check_excerpt "$@" ;;
    *)
      bf_err "usage: forge.sh [--forge github|gitlab] [--repo R] [--host H] OP ARGS"
      bf_err "  OP: config | get-repo | list-prs | get-pr N | find-change BRANCH | changed-paths N | diff N [--raw] | discussions N | feedback N | review-threads N"
      bf_err "      post-review N FILE | reopen-thread N THREAD"
      bf_err "      post-inline N PATH LINE SIDE BODY_FILE [KEY] | post-summary N BODY_FILE [KEY]"
      bf_err "      add-label N LABEL | remove-label N LABEL | open-draft SRC TITLE BODY_FILE [TARGET]"
      bf_err "      read-body N | update-body N BODY_FILE | read-issue N"
      bf_err "      checks N SHA | checks-many N:SHA... | check-excerpt CHECK_ID"
      return 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  _bf_forge_main "$@"
  exit $?
fi
