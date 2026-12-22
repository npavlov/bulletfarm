# Contract: the pack's own rules, checked on the files.
#   - every agent is rig-scoped, names a tier, and has a receipt schema that parses;
#   - no agent hand-sets gc.routed_to or replaces the default demand probe;
#   - no model id appears outside city/providers.toml;
#   - every shell script (*.sh, and bin/) parses, and uses no bash 4+ construct;
#   - an installed pack (tools/pack-files.sh) holds the files prompts name.
. "$(dirname "$0")/../helpers.sh"

cd "$T_ROOT" || exit 1

for f in agents/*/agent.toml; do
  role="$(basename "$(dirname "$f")")"
  body="$(grep -v '^[[:space:]]*#' "$f")"
  t_contains "agent $role is rig-scoped" 'scope = "rig"' "$body"
  t_eq "agent $role has a prompt" "yes" "$([ -f "agents/$role/prompt.template.md" ] && echo yes)"
  t_eq "agent $role has a receipt schema that parses" "yes" \
    "$(jq -e 'type == "object"' "agents/$role/receipt.schema.json" >/dev/null 2>&1 && echo yes)"
  t_not_contains "agent $role keeps the default demand probe" "scale_check" "$body"
  t_not_contains "agent $role keeps the default work query" "work_query" "$body"
done

# Routing belongs to gc. Gates may read the recorded target to verify an assignment.
hits="$(grep -rn 'gc\.routed_to' agents formulas orders commands lib city pack.toml 2>/dev/null \
  | sed 's/field gc\.routed_to <<< "\$iteration"/read_iteration_target/g' \
  | grep 'gc\.routed_to' | grep -v '^[^:]*:[0-9]*:[[:space:]]*#' || true)"
t_eq "nothing sets gc.routed_to" "" "$hits"

# Model ids live in one file. BF_FORMER_TIERS keeps the ones that file named
# before, to tell an earlier default from the operator's own choice.
hits="$(grep -rnE 'claude-(opus|sonnet|haiku|fable)|gpt-[0-9]|"(opus|sonnet|haiku)"' \
  agents formulas orders commands lib pack.toml city/*.in 2>/dev/null \
  | grep -vE '^lib/tiers\.sh:[0-9]+:(BF_FORMER_TIERS=")?claude (strong|standard|cheap) [^ ]+ [a-z]+"?$' || true)"
t_eq "no model id outside city/providers.toml" "" "$hits"

# An installed pack holds every file a prompt points an agent at.
. tools/pack-files.sh
for path in $(grep -rhoE '\{\{ *\.ConfigDir *\}\}/[A-Za-z0-9_./-]+' agents template-fragments | sed 's/^.*}}\///' | sort -u); do
  covered=no
  for item in $BF_PACK_FILES; do
    case "$path/" in "$item"/*) covered=yes ;; esac
  done
  t_eq "installed packs include $path, which a prompt names" "yes" "$covered"
done

# The HTTP contract carries the pack's version.
. lib/common.sh
t_eq "openapi.yaml has pack.toml's version" "$(bf_pack_version)" \
  "$(sed -n 's/^  version: *\([^ ]*\)$/\1/p' control-center/api/openapi.yaml | head -n 1)"

# Every script parses and avoids bash 4+.
# bin/ holds scripts without the .sh suffix (the bulletfarm CLI).
scripts="$( { find . -name '*.sh' -not -path './.git/*' -not -path './control-center/*' -not -path './.claude/*'; find ./bin -type f 2>/dev/null; } | sort)"
for s in $scripts; do
  t_status "bash -n $s" 0 /bin/bash -n "$s"
done
# (This file names the constructs, so it is left out of the scan.)
bash4="$(grep -nE 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+,,\}|\$\{[A-Za-z_]+\^\^\}|&>>|wait -n|\[\[ -v ' $scripts \
  | grep -v '^\./tests/pack/layout_test\.sh:' | grep -v '^[^:]*:[0-9]*:[[:space:]]*#' || true)"
t_eq "no bash 4+ constructs" "" "$bash4"
interactive="$(grep -nE '(^|[;&|[:space:]])(cp|mv|rm)[[:space:]]+-[a-zA-Z]*i' $scripts || true)"
t_eq "no interactive cp/mv/rm" "" "$interactive"

# gc runs a pack command's run.sh directly, so it must be executable in Git.
# A plain close leaves a blocked attempt to be retried and skips the token budget.
for role in architect design-reviewer solo tester integrator; do
  t_contains "$role finishes its step through receipt.sh" "lib/receipt.sh\" finish CITY RIG $role RECEIPT" \
    "$(cat "agents/$role/prompt.template.md")"
  t_not_contains "$role never closes its step directly" "gc bd close" "$(cat "agents/$role/prompt.template.md")"
done
t_contains "Hands finish their step through receipt.sh" 'lib/receipt.sh" finish CITY RIG implementer RECEIPT' \
  "$(cat template-fragments/hand.template.md)"

# Pools that differ only in tier, and specialists that share a receipt, link to
# one file; a real copy drifts.
same() {
  local label="$1" first="$2" f
  shift
  for f in "$@"; do t_status "$label: $f" 0 cmp "$first" "$f"; done
}
same "the reviewer tiers share one prompt" agents/reviewer/prompt.template.md agents/reviewer-{cheap,strong}/prompt.template.md
same "the Security Reviewer tiers share one prompt" agents/reviewer-security/prompt.template.md agents/reviewer-security-{cheap,strong}/prompt.template.md
same "reviewers share one receipt" agents/reviewer/receipt.schema.json agents/reviewer-{cheap,strong,security,security-cheap,security-strong}/receipt.schema.json
same "Hands share one receipt" agents/implementer/receipt.schema.json agents/{backend,frontend,fullstack,security}/receipt.schema.json

modes="$(cd "$T_ROOT" && git ls-files -s 'commands/*/run.sh' 2>/dev/null | awk '$1 != "100755" {print $4}')"
t_eq "every command run.sh is executable in Git" "" "$modes"

t_done
