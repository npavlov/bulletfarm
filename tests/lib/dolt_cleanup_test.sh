# Contract: lib/dolt-cleanup.sh, the order that replaces gc's model-run
# mol-dog-stale-db (bf-1rk.3.23): a dry run decides, a doubt changes nothing,
# and a failure names its reason. gc is a stub that answers with the reports
# in dry.json and forced.json (gc 1.5.1's gc.dolt.cleanup.v1).
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
cat > "$S/gc" <<STUB
#!/bin/bash
echo "\$*" >> "$S/calls"
case " \$* " in *' --force '*) cat "$S/forced.json"; exit "\${FAKE_FORCE_RC:-0}" ;; esac
cat "$S/dry.json"; exit "\${FAKE_SCAN_RC:-0}"
STUB
chmod +x "$S/gc"
export GC_BIN="$S/gc"
report() {
  # report DATABASES PROCESSES BYTES [ERROR] [BLOCKER] [SKIPPED-REASON]
  jq -n --argjson d "$1" --argjson p "$2" --argjson b "$3" --arg e "${4:-}" --arg f "${5:-}" --arg s "${6:-}" '
    def some(x; o): if x == "" then [] else [o] end;
    {ok: true, schema: "gc.dolt.cleanup.v1", errors: some($e; {stage: "drop", error: $e}), force_blockers: some($f; {kind: "x", error: $f}),
     dropped: {count: $d, skipped: some($s; {name: "odd name", reason: $s})}, reaped: {count: $p, targets: [range($p) | {pid: .}]}, summary: {bytes_freed_disk: $b}}'
}
run() { : > "$S/calls"; t_status "$@" /bin/bash "$T_ROOT/lib/dolt-cleanup.sh"; }
forced() { grep -c -- --force "$S/calls"; }

report 0 0 0 > "$S/dry.json"; report 2 1 10 > "$S/forced.json"
run "nothing stale" 0
t_eq "changes nothing" 0 "$(forced)"
report 2 1 10 > "$S/dry.json"
run "stale databases and a process" 0
t_contains "removed within the limit" "dolt-cleanup --json --probe --force --max-orphan-dbs 20" "$(cat "$S/calls")"
t_contains "and reported" "removed 2 databases and 1 processes" "$T_OUT"
report 2 0 0 '' '' rig-protected > "$S/dry.json"
run "a database a rig uses is no doubt" 0
for doubt in "2 0 0 unreachable" "2 0 0 '' rig-metadata" "2 0 0 '' '' invalid-identifier" "21 0 0"; do
  eval "report $doubt" > "$S/dry.json"
  run "doubt: $doubt" 1
  t_eq "changes nothing: $doubt" 0 "$(forced)"
done
t_contains "too many are named" "21 stale databases are more than the 20" "$T_OUT"
echo '{"ok":false}' > "$S/dry.json"
run "another kind of answer" 1
t_eq "changes nothing after it" 0 "$(forced)"
report 1 0 0 > "$S/dry.json"
export FAKE_SCAN_RC=1; run "a failed dry run" 1; t_eq "changes nothing then" 0 "$(forced)"; unset FAKE_SCAN_RC
export FAKE_FORCE_RC=1; run "gc refuses the cleanup" 1; unset FAKE_FORCE_RC
report 0 0 0 "drop failed" > "$S/forced.json"
run "an error during the cleanup" 1
t_contains "is reported" "the cleanup had errors: drop failed" "$T_OUT"
t_done
