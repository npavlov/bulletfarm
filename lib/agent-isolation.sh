# shellcheck shell=bash
# lib/agent-isolation.sh — what a Claude Code agent takes from the operator's
# machine: instruction files above its worktree, and the operator's trust in
# the rig's folder.
#
#   bf_agent_rules_write CITY [RIG-DIR BASE]   write <city>/.claude/settings.json,
#                          which keeps those files out; prints a line when it
#                          changed. RIG-DIR and BASE: a rig not bound yet
#   bf_agent_rules_leaks CITY                  print the files agents would load
#   bf_agent_rules_probe CITY BASE CLAUDE      the same, asked of Claude Code
#                          itself without a model call; exit 3: no answer
#   bf_claude_trust_dir RIG   the folder whose trust Claude Code looks up
#   bf_claude_trusts RIG      true when the operator trusted it
#   bf_claude_trust_step RIG  the one step the operator takes
#
# Why and how: docs/decisions/providers.md, "Isolation from the operator's own
# setup".

[ -n "${BF_AGENT_ISOLATION_SH:-}" ] && return 0
BF_AGENT_ISOLATION_SH=1

BF_AGENT_ISOLATION_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$BF_AGENT_ISOLATION_LIB/rig-dir.sh"
. "$BF_AGENT_ISOLATION_LIB/tiers.sh"

# Every bound rig and where its worktrees go, as bf_resolve_rig finds them.
_bf_agent_roots() {
  local city="$1" name dir base
  while IFS="$(printf '\t')" read -r name dir; do
    [ -n "$name" ] && [ -n "$dir" ] || continue
    base="$(git config --file "$city/.gc/bulletfarm.conf" --get "rig.$name.worktreeBase" 2>/dev/null)" || base=""
    printf 'rig\t%s\nbase\t%s\n' "$dir" "${base:-$city/worktrees/$name}"
  done <<ROOTS
$(bf_site_rigs "$city")
ROOTS
  [ -z "${BULLETFARM_WORKTREE_BASE:-}" ] || printf 'base\t%s\n' "$BULLETFARM_WORKTREE_BASE"
  [ -z "${2:-}" ] || printf 'rig\t%s\n' "$2"
  [ -z "${3:-}" ] || printf 'base\t%s\n' "$3"
}

bf_agent_rules_write() { _bf_agent_roots "$@" | ruby --disable-gems "$BF_AGENT_ISOLATION_LIB/agent-isolation.rb" write "$1"; }
bf_agent_rules_leaks() { _bf_agent_roots "$1" | ruby --disable-gems "$BF_AGENT_ISOLATION_LIB/agent-isolation.rb" leaks "$1"; }

bf_agent_rules_probe() {
  local city="$1" base="$2" word words=("$3")
  while IFS= read -r word; do
    [ -z "$word" ] || words+=("$word")
  done <<WORDS
$(_bf_flag_words "$(_bf_provider_args "$city/providers.toml" claude)")
WORDS
  ruby --disable-gems "$BF_AGENT_ISOLATION_LIB/agent-isolation.rb" probe "$city" "$base" "${words[@]}"
}

# Claude Code keeps trust per repository, by the root of its main checkout,
# also for a session in one of its worktrees.
bf_claude_trust_dir() {
  local common
  common="$(git -C "$1" rev-parse --git-common-dir 2>/dev/null)" || { (cd "$1" && pwd -P); return; }
  case "$common" in /*) ;; *) common="$1/$common" ;; esac
  common="$(cd "$common" && pwd -P)" || return 1
  case "$common" in
    */.git) dirname "$common" ;;
    *) git -C "$1" rev-parse --show-toplevel ;;
  esac
}

bf_claude_trusts() {
  local dir
  dir="$(bf_claude_trust_dir "$1")" || return 1
  jq -e --arg dir "$dir" '.projects[$dir].hasTrustDialogAccepted == true' \
    "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json" >/dev/null 2>&1 || return 1
}

bf_claude_trust_step() {
  printf "if you trust this repository, run cd '%s' && claude, choose 'Yes, I trust this folder' and leave with /exit" "$(bf_claude_trust_dir "$1")"
}
