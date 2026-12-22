# Contract: a gate does not repeat a project check that an earlier gate of the
# same run saw pass on the same files (lib/check-results.rb), and runs it again
# when anything differs: one byte of the tree, the profile, the environment, the
# run, too much time, or an earlier result that was no pass. Only a gate keeps
# and uses results; an agent running the same checks does neither.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"; city="$S/city"; rig="$S/rig"; log="$S/ran"
mkdir -p "$city/.gc/bulletfarm/profiles/demo" "$rig/.bulletfarm" "$rig/src"
git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
# profile [EXTRA] — each command notes its name; test fails while $S/fail exists.
profile() {
  cat > "$rig/.bulletfarm/profile.toml" <<EOF
schema = 1
languages = []
[surfaces]
source = ["src/**"]
[commands]
install = "echo install >> '$log'"
build = "echo build >> '$log'"
lint = "echo lint >> '$log'; test -z \$BF_CHECK_RESULTS"
test = "echo test >> '$log'; test ! -e '$S/fail'"
${1:-}
EOF
  shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
}
profile
echo one > "$rig/src/value"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" worktree add -q --detach "$S/unit" && git -C "$rig" worktree add -q --detach "$S/run" || exit 1

store() { printf '%s\n' "$city/.gc/bulletfarm/check-results/${1:-demo-run}.json"; }
# What the final gate hands to lib/profile.sh. GATE is the gate's process.
handover() {
  jq -nc --arg file "$(store "${RUN:-}")" --arg attempt "${ATTEMPT:-demo-1}" --argjson gate "${GATE:-null}" '{file: $file, attempt: $attempt, gate: $gate}'
}
# ran WHAT TREE [ARGS...] — the commands one gate runs, and its report in $S/out.
ran() {
  local what="$1" tree="$2"; shift 2
  rm -f "$log"
  BF_CHECK_RESULTS="$(handover)" /bin/bash "$T_ROOT/lib/profile.sh" $what "$city" demo "$tree" "$@" > "$S/out" 2> "$S/err"
  echo "$? $(tr '\n' ' ' < "$log" 2>/dev/null | sed 's/ $//')"
}
checks() { ran run-checks "$@"; }
all='0 install build lint test'

t_eq 'the first gate runs every check' "$all" "$(checks "$S/unit")"
t_eq 'which reports no reason' 'null null null null' "$(jq -r '[.[].reason | tostring] | join(" ")' "$S/out")"
t_eq 'the next one only installs' '0 install' "$(ATTEMPT=demo-2 checks "$S/unit")"
t_eq 'and still reports every check as passed' 'install:0 build:0 lint:0 test:0' "$(jq -r '[.[] | "\(.name):\(.exit_code)"] | join(" ")' "$S/out")"
t_status 'saying when it passed, and in which gate' 0 jq -e 'all(.[1:][]; .reason |
  test("^not run again: it passed on the same files at [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} UTC, in the gate of demo-1$"))' "$S/out"
t_eq 'another checkout of the same files may lack its ignored files: every check runs' "$all" "$(checks "$S/run")"
t_status 'the file is for this user only' 0 bash -c 'ls -ld "$1" | grep -q "^drwx------"' _ "$(dirname "$(store)")"

# One changed byte.
printf 'onf\n' > "$S/unit/src/value"
t_eq 'uncommitted changes are never reused' "$all" "$(checks "$S/unit")"
git -C "$S/unit" commit -qam 'Change one byte' || exit 1
t_eq 'one changed byte runs every check again' "$all" "$(checks "$S/unit")"
t_eq 'the other checkout still has its files' '0 install' "$(checks "$S/run")"
git -C "$S/unit" revert --no-edit HEAD >/dev/null || exit 1
t_eq 'and so has the first one once the byte is back' '0 install' "$(checks "$S/unit")"

# Anything else that differs.
t_eq 'another run' "$all" "$(RUN=other-run checks "$S/unit")"
mkdir -p "$S/tools"
t_eq 'another PATH' "$all" "$(PATH="$PATH:$S/tools" checks "$S/unit")"
jq 'map_values(.at = (now - 7 * 3600 | todate))' "$(store)" > "$S/old" && cp -f "$S/old" "$(store)"
t_eq 'a pass of seven hours ago' "$all" "$(checks "$S/unit")"
jq 'map_values(.at = (now + 3600 | todate))' "$(store)" > "$S/old" && cp -f "$S/old" "$(store)"
t_eq 'a pass from the future' "$all" "$(checks "$S/unit")"
echo '[{' > "$(store)"
t_eq 'a file that does not parse' "$all" "$(checks "$S/unit")"
t_eq 'is written anew' '0 install' "$(checks "$S/unit")"

# No pass, nothing to reuse.
rm -f "$(store)"; : > "$S/fail"
t_eq 'a failing check' '1 install build lint test' "$(checks "$S/unit")"
rm -f "$S/fail"
t_eq 'is run again, and with it the checks before it' "$all" "$(checks "$S/unit")"
: > "$S/fail"
t_eq 'the pass stands for the check' '0 install' "$(checks "$S/unit")"
jq 'to_entries | sort_by(.value.at) | .[1:] | from_entries' "$(store)" > "$S/old" && cp -f "$S/old" "$(store)"
t_eq 'with one result gone every check runs' '1 install build lint test' "$(checks "$S/unit")"
rm -f "$S/fail"
t_eq 'and so does the gate after that failure' "$all" "$(checks "$S/unit")"
rm -f "$(store)"; sleep 0 & gone=$!; wait "$gone"
t_eq 'a gate gc cut off' "$all" "$(GATE="$gone" checks "$S/unit")"
t_eq 'leaves nothing' "$all" "$(GATE="$$" checks "$S/unit")"
t_eq 'unlike one gc waits for' '0 install' "$(GATE="$$" checks "$S/unit")"

# An agent runs the same checks through the same script.
rm -f "$log"
t_status 'an agent runs the checks' 0 /bin/bash "$T_ROOT/lib/profile.sh" run-checks "$city" demo "$S/unit"
t_eq 'all of them' 'install build lint test' "$(tr '\n' ' ' < "$log" | sed 's/ $//')"
rm -f "$(store)"
t_status 'and again' 0 /bin/bash "$T_ROOT/lib/profile.sh" run-checks "$city" demo "$S/unit"
t_eq 'leaving nothing for a gate' no "$([ -e "$(store)" ] && echo yes || echo no)"

# The store stays small.
t_eq 'a gate of a run' "$all" "$(checks "$S/unit")"
touch -t 202601010000 "$(store other-run)"
jq -n '[range(150)] | map({"k\(.)": {at: (now - 60 | todate), attempt: "demo-0"}}) | add' > "$(store)"
t_eq 'a run with many results' "$all" "$(checks "$S/unit")"
t_eq 'keeps the latest hundred' 100 "$(jq length "$(store)")"
t_eq 'its own among them' '0 install' "$(checks "$S/unit")"
t_eq 'the file of a run without a recent gate is gone' no "$([ -e "$(store other-run)" ] && echo yes || echo no)"

# Final checks look outside the tree: they run every time, unless the profile
# says that one does not. What the build makes is there for them.
profile "[final_checks.outside]
command = \"echo outside >> '$log'\"
[final_checks.pure]
command = \"echo pure >> '$log'\"
reuse = true"
git -C "$rig" commit -qam 'Declare final checks' && git -C "$S/run" checkout -q --detach main || exit 1
t_eq 'another profile runs every check' "$all" "$(checks "$S/run")"
t_eq 'the build runs again for the final checks' '0 install build' "$(checks "$S/run")"
t_eq 'both final checks run' '0 outside pure' "$(ran 'final-checks run' "$S/run")"
t_eq 'the next time the one that looks outside the tree' '0 outside' "$(ran 'final-checks run' "$S/run")"
t_eq 'both passed' 'final_checks.outside:passed:null final_checks.pure:passed:not run again' \
  "$(jq -r '[.[] | "\(.name):\(.result):\(.reason | tostring | split(":")[0])"] | join(" ")' "$S/out")"
t_done
