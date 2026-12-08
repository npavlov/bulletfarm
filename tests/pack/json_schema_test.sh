# Contract: a verb that accepts --json declares it to gc. gc 1.5.1 reads
# commands/<verb>/schemas/result.schema.json; without it every
# `gc bulletfarm <verb> --json` prints a schema-rollout warning on standard
# error, which then reaches the operator inside every error message.
. "$(dirname "$0")/../helpers.sh"

for toml in "$T_ROOT"/commands/*/command.toml; do
  dir="$(dirname "$toml")"
  verb="$(basename "$dir")"
  schema="$dir/schemas/result.schema.json"
  if grep -q '^json = true' "$toml"; then
    t_eq "$verb declares its JSON result to gc" yes "$([ -f "$schema" ] && echo yes || echo no)"
    t_status "$verb schema is JSON" 0 ruby --disable-gems -rjson -e 'JSON.parse(File.read(ARGV[0]))' "$schema"
  else
    t_eq "$verb declares no JSON it does not print" no "$([ -e "$schema" ] && echo yes || echo no)"
  fi
done

# gc itself sees the declaration. Skipped when gc is not installed.
if command -v gc >/dev/null 2>&1 && [ "${BF_TEST_GC:-1}" != 0 ]; then
  t_scratch
  S="$T_SCRATCH"
  mkdir -p "$S/rig"
  git -C "$S/rig" init -q
  "$BASH" "$T_ROOT/city/create.sh" --render-only --city "$S/city" --rig-name widget --rig-path "$S/rig" >/dev/null 2>&1
  manifest="$(cd "$S" && gc --city "$S/city" bulletfarm dispatch --json-schema 2>&1)"
  t_contains "gc reports dispatch JSON support" '"json_supported":true' "$manifest"
  # abort without a run is a usage error: it exits before reading any store.
  err="$(cd "$S" && gc --city "$S/city" bulletfarm abort --json 2>&1 >/dev/null)"
  t_not_contains "no rollout warning" "does not declare JSON support" "$err"
  t_contains "the verb's own usage still reaches stderr" "Usage: bulletfarm abort" "$err"
else
  printf '  (gc not installed or BF_TEST_GC=0: skipping the gc checks)\n'
fi

t_done
