#!/usr/bin/env bash
# tools/identity-scan.sh — fail when tracked files or commit messages carry
# something that must not be public: a forbidden name, a secret, an address.
#
#   tools/identity-scan.sh                      working tree + unpushed commits
#   tools/identity-scan.sh --range A..B         commits A..B (and the tree)
#   tools/identity-scan.sh --all-history        every commit reachable from HEAD
#   tools/identity-scan.sh --tree REV           files as they are in REV
#   tools/identity-scan.sh --pre-push "$@"    in a pre-push hook: last option;
#                                               reads git's ref lines on stdin
#   tools/identity-scan.sh --no-files | --no-messages
#
# Two kinds of check:
#
#   denylist  Forbidden strings (company names, internal hosts, usernames).
#             The list is NEVER committed: it comes from BF_FORBIDDEN
#             (newline-separated; a CI secret) and from the gitignored file
#             .identity-denylist at the repository root (or BF_FORBIDDEN_FILE).
#             One entry per line, matched case-insensitively as plain text;
#             a line starting with "re:" is an extended regular expression;
#             blank lines and lines starting with "#" are ignored. With no list,
#             the scan says so and runs the generic checks only.
#             Author and committer names and emails are checked too.
#   generic   Always on, safe to publish: private keys, GitHub, GitLab, AWS,
#             Anthropic, OpenAI and Slack tokens, and email addresses other than
#             noreply ones and reserved example domains.
#
# Matched text is never printed in CI (CI or GITHUB_ACTIONS set) or with
# --redact: only where, and which rule or list entry. --show prints it.
# In GitHub Actions each denylist entry is also masked in the log.
#
# Exit 0 clean, 1 something found, 2 cannot run.

set -u

die() { printf 'identity-scan: %s\n' "$*" >&2; exit 2; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git repository"
cd "$ROOT" || die "cannot enter $ROOT"

scan_files=1 scan_messages=1 tree="" range="" all_history=0 pre_push=0
if [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then show=0; else show=1; fi
while [ $# -gt 0 ]; do
  case "$1" in
    --range) [ $# -ge 2 ] || die "--range needs A..B"; range="$2"; shift ;;
    --tree) [ $# -ge 2 ] || die "--tree needs a revision"; tree="$2"; shift ;;
    --all-history) all_history=1 ;;
    --pre-push) pre_push=1; break ;; # git's own arguments (remote, url) follow
    --no-files) scan_files=0 ;;
    --no-messages) scan_messages=0 ;;
    --redact) show=0 ;;
    --show) show=1 ;;
    -h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done

in_gha() { [ "${GITHUB_ACTIONS:-}" = true ]; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/bf-identity.XXXXXX")" || die "cannot make a temp directory"
trap 'rm -rf "$WORK"' EXIT

# --- the denylist ------------------------------------------------------------------

# Entries go to $WORK/deny as "<label>\t<entry>", label like "BF_FORBIDDEN #2".
: > "$WORK/deny"
add_entries() { # add_entries SOURCE-NAME < lines
  local n=0 line
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    # trim surrounding blanks
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    case "$line" in ''|'#'*) continue ;; esac
    n=$((n + 1))
    printf '%s #%d\t%s\n' "$1" "$n" "$line" >> "$WORK/deny"
    if in_gha; then
      printf '::add-mask::%s\n' "${line#re:}"
    fi
  done
}

DENY_FILE="${BF_FORBIDDEN_FILE:-$ROOT/.identity-denylist}"
if [ -z "${BF_FORBIDDEN_FILE:-}" ] && [ -n "$(git ls-files -- .identity-denylist)" ]; then
  die ".identity-denylist is tracked by git: run 'git rm --cached .identity-denylist' — the list must never be committed"
fi
if [ -n "${BF_FORBIDDEN:-}" ]; then
  printf '%s\n' "$BF_FORBIDDEN" | add_entries BF_FORBIDDEN
fi
if [ -f "$DENY_FILE" ]; then
  add_entries "$(basename "$DENY_FILE")" < "$DENY_FILE"
elif [ -n "${BF_FORBIDDEN_FILE:-}" ]; then
  die "BF_FORBIDDEN_FILE=$BF_FORBIDDEN_FILE does not exist"
fi
deny_count="$(wc -l < "$WORK/deny" | tr -d ' ')"

# --- the generic rules ---------------------------------------------------------------

# "<name>\t<extended regex>". No \b: it is not portable ERE.
GENERIC="$WORK/generic"
{
  printf 'private-key\t%s\n' '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----'
  printf 'github-token\t%s\n' '(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})'
  printf 'gitlab-token\t%s\n' 'gl(pat|dt|rt|ptt|ft|cbt|oas|soat|imt)-[A-Za-z0-9_-]{20,}'
  printf 'aws-access-key\t%s\n' '(^|[^A-Za-z0-9])(AKIA|ASIA|ABIA|ACCA)[A-Z0-9]{16}([^A-Za-z0-9]|$)'
  printf 'aws-secret-key\t%s\n' '(aws_secret_access_key|AWS_SECRET_ACCESS_KEY)["'"'"' ]*[:=]["'"'"' ]*[A-Za-z0-9/+]{40}'
  printf 'anthropic-key\t%s\n' 'sk-ant-[A-Za-z0-9_-]{20,}'
  printf 'openai-key\t%s\n' 'sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}'
  printf 'slack-token\t%s\n' 'xox[abposr]-[A-Za-z0-9-]{10,}'
} > "$GENERIC"
EMAIL_RE='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'

# An address that may appear: noreply ones, scp-style git remotes (git@host),
# and the reserved example and test domains (RFC 2606, RFC 6761).
email_allowed() {
  local addr local_part domain
  addr="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  local_part="${addr%%@*}" domain="${addr#*@}"
  case "$local_part" in noreply|no-reply|git) return 0 ;; esac
  case "$domain" in
    noreply.github.com|*.noreply.github.com) return 0 ;;
    example.com|example.org|example.net|*.example.com|*.example.org|*.example.net) return 0 ;;
    *.example|*.test|*.invalid|*.localhost|localhost) return 0 ;;
  esac
  return 1
}

# --- reporting -----------------------------------------------------------------------

found=0
# report KIND WHERE LINE RULE [TEXT]
#   KIND file|commit; for a commit WHERE is the short hash and LINE is a
#   message line or "author"/"committer".
report() {
  local kind="$1" where="$2" line="$3" rule="$4" text="${5:-}"
  found=$((found + 1))
  if [ "$kind" = file ]; then
    printf 'FOUND  %s:%s  [%s]' "$where" "$line" "$rule"
    in_gha && printf '\n::error file=%s,line=%s::identity-scan: %s' "$where" "$line" "$rule"
  else
    printf 'FOUND  commit %s %s  [%s]' "$where" "$line" "$rule"
    in_gha && printf '\n::error::identity-scan: commit %s %s [%s]' "$where" "$line" "$rule"
  fi
  if [ "$show" = 1 ] && [ -n "$text" ]; then printf '\n       %s' "$text"; fi
  printf '\n'
}

# split_hit LINE — "path:lineno:text" (git grep, -n) into HIT_PATH HIT_LINE HIT_TEXT.
# With --tree, git grep prefixes "REV:", which is stripped first.
split_hit() {
  local rest="$1"
  [ -n "$tree" ] && rest="${rest#"$tree":}"
  HIT_PATH="${rest%%:*}"; rest="${rest#*:}"
  HIT_LINE="${rest%%:*}"; HIT_TEXT="${rest#*:}"
}

# --- files ---------------------------------------------------------------------------

grep_tree() { # grep_tree GIT-GREP-ARGS... — tracked files, working tree or $tree
  if [ -n "$tree" ]; then
    git grep -I -n "$@" "$tree" --
  else
    git grep -I -n "$@" --
  fi
}

scan_tree() {
  local label entry name re hit
  # denylist
  while IFS="$(printf '\t')" read -r label entry; do
    case "$entry" in
      re:*) set -- -i -E -e "${entry#re:}" ;;
      *) set -- -i -F -e "$entry" ;;
    esac
    grep_tree "$@" > "$WORK/hits" 2>/dev/null
    while IFS= read -r hit; do
      split_hit "$hit"; report file "$HIT_PATH" "$HIT_LINE" "denylist $label" "$HIT_TEXT"
    done < "$WORK/hits"
  done < "$WORK/deny"
  # generic
  while IFS="$(printf '\t')" read -r name re; do
    grep_tree -E -e "$re" > "$WORK/hits" 2>/dev/null
    while IFS= read -r hit; do
      split_hit "$hit"; report file "$HIT_PATH" "$HIT_LINE" "$name" "$HIT_TEXT"
    done < "$WORK/hits"
  done < "$GENERIC"
  # email addresses: one hit per address, then the allowed ones dropped
  grep_tree -o -E -e "$EMAIL_RE" > "$WORK/hits" 2>/dev/null
  while IFS= read -r hit; do
    split_hit "$hit"
    email_allowed "$HIT_TEXT" || report file "$HIT_PATH" "$HIT_LINE" email "$HIT_TEXT"
  done < "$WORK/hits"
}

# --- commits ------------------------------------------------------------------------

scan_text() { # scan_text SHORT-HASH FILE — a commit message
  local short="$1" file="$2" label entry name re hit flags
  while IFS="$(printf '\t')" read -r label entry; do
    case "$entry" in re:*) flags="-i -E"; re="${entry#re:}" ;; *) flags="-i -F"; re="$entry" ;; esac
    # shellcheck disable=SC2086
    grep -n $flags -e "$re" "$file" > "$WORK/mhits" 2>/dev/null
    while IFS= read -r hit; do
      report commit "$short" "message line ${hit%%:*}" "denylist $label" "${hit#*:}"
    done < "$WORK/mhits"
  done < "$WORK/deny"
  while IFS="$(printf '\t')" read -r name re; do
    grep -n -E -e "$re" "$file" > "$WORK/mhits" 2>/dev/null
    while IFS= read -r hit; do
      report commit "$short" "message line ${hit%%:*}" "$name" "${hit#*:}"
    done < "$WORK/mhits"
  done < "$GENERIC"
  grep -n -o -E -e "$EMAIL_RE" "$file" > "$WORK/mhits" 2>/dev/null
  while IFS= read -r hit; do
    email_allowed "${hit#*:}" || report commit "$short" "message line ${hit%%:*}" email "${hit#*:}"
  done < "$WORK/mhits"
}

scan_identity() { # scan_identity SHORT-HASH ROLE "name <email>" — denylist only
  local label entry
  while IFS="$(printf '\t')" read -r label entry; do
    case "$entry" in
      re:*) printf '%s\n' "$3" | grep -q -i -E -e "${entry#re:}" ;;
      *) printf '%s\n' "$3" | grep -q -i -F -e "$entry" ;;
    esac && report commit "$1" "$2" "denylist $label" "$3"
  done < "$WORK/deny"
}

scan_commits() { # scan_commits REV-LIST-ARGS...
  local sha short n=0
  git rev-list "$@" > "$WORK/commits" || die "git rev-list $* failed"
  while IFS= read -r sha; do
    [ -n "$sha" ] || continue
    n=$((n + 1))
    short="$(git rev-parse --short "$sha")"
    git log -1 --format=%B "$sha" > "$WORK/msg"
    scan_text "$short" "$WORK/msg"
    scan_identity "$short" author "$(git log -1 --format='%an <%ae>' "$sha")"
    scan_identity "$short" committer "$(git log -1 --format='%cn <%ce>' "$sha")"
  done < "$WORK/commits"
  COMMITS_SCANNED=$((COMMITS_SCANNED + n))
}

# --- run ------------------------------------------------------------------------------

if [ "$deny_count" -eq 0 ]; then
  msg="no forbidden-string list configured (BF_FORBIDDEN or .identity-denylist): only the generic checks ran"
  if in_gha; then printf '::notice title=identity-scan::%s\n' "$msg"; else printf 'identity-scan: note: %s\n' "$msg"; fi
fi

COMMITS_SCANNED=0
ZERO=0000000000000000000000000000000000000000
if [ "$pre_push" = 1 ]; then
  # git gives "<local ref> <local sha> <remote ref> <remote sha>" per pushed ref.
  pushed=0
  [ -t 0 ] && exec < /dev/null # run by hand: no ref lines to wait for
  while read -r _lref lsha _rref rsha; do
    [ -n "${lsha:-}" ] || continue
    pushed=1
    case "$lsha" in *[!0]*) ;; *) continue ;; esac # a deletion
    if [ "$scan_files" = 1 ]; then tree="$lsha"; scan_tree; fi
    if [ "$scan_messages" = 1 ]; then
      case "$rsha" in
        *[!0]*) scan_commits "$rsha..$lsha" ;;
        *) scan_commits "$lsha" --not --remotes ;;
      esac
    fi
  done
  if [ "$pushed" = 0 ]; then # no ref lines: run by hand, or an earlier hook read them
    [ "$scan_files" = 1 ] && { tree=HEAD; scan_tree; }
    [ "$scan_messages" = 1 ] && scan_commits HEAD --not --remotes
  fi
else
  [ "$scan_files" = 1 ] && scan_tree
  if [ "$scan_messages" = 1 ]; then
    if [ "$all_history" = 1 ]; then
      scan_commits HEAD
    elif [ -n "$range" ]; then
      scan_commits "$range"
    else
      scan_commits HEAD --not --remotes
    fi
  fi
fi

what=""
[ "$scan_files" = 1 ] && what="tracked files${tree:+ at $tree}"
[ "$scan_messages" = 1 ] && what="${what:+$what, }$COMMITS_SCANNED commit(s)"
if [ "$found" -gt 0 ]; then
  printf 'identity-scan: %d finding(s) in %s; denylist entries: %s\n' "$found" "$what" "$deny_count"
  exit 1
fi
printf 'identity-scan: clean — %s; denylist entries: %s\n' "$what" "$deny_count"
exit 0
