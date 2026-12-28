# gc builds the PATH of a gate itself, from the folders of its own tools. A
# project's tools live elsewhere, so the city records the operator's PATH and
# every gate, profile verification and preflight look there.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/gate-env.sh"
unset GC_CITY GC_CITY_PATH BULLETFARM_CITY_DIR BF_GATE_STARTED
t_scratch
s="$T_SCRATCH"; city="$s/a city"; rig="$s/rig"
# jq apart from the project's tool, as with gc's tools and ~/go/bin.
mkdir -p "$city" "$rig" "$s/tools" "$s/gc-tools" "$s/later"
printf '#!/bin/sh\necho widget-output\n' > "$s/tools/widget-gen"
printf '#!/bin/sh\necho gadget-output\n' > "$s/later/gadget-gen"
chmod +x "$s/tools/widget-gen" "$s/later/gadget-gen"
for name in jq ruby; do ln -s "$(type -P "$name")" "$s/gc-tools/$name"; done
system="$s/gc-tools:/usr/bin:/bin"
operator="$s/tools:$system"
gate_runs() { # gate_runs SCRIPT COMMAND — in gc's environment, after SCRIPT's own lines
  sed '/^exec /d' "$1" > "$s/gate-lines"
  PATH="$system" t_gc_gate "$city" /bin/bash -c '. "$1"; eval "$2"' gate "$s/gate-lines" "$2"
}

t_status "gc's own PATH has no project tool" 1 env PATH="$operator" /bin/bash -c '. "$1/tests/helpers.sh"; t_gc_gate "$2" /bin/bash -c "command -v widget-gen"' x "$T_ROOT" "$city"

# Every installed gate finds the tool of the shell that installed it.
installs=(
  "lib/unit-gate.sh|install|demo|$rig|$s/trees"
  "lib/unit-gate.sh|install-tester|demo|$rig|$s/trees"
  "lib/final-gate.sh|install|demo|$rig|$s/trees|run-1|solo"
  "lib/design-gate.sh|install|demo|$rig|$s/trees|run-1|1"
  "lib/review-gate.sh|install|demo|$rig|$s/trees|run-1|review-1"
  "lib/clarify-gate.sh|install|demo|$rig|$s/trees|run-1|architect"
  "commands/qa/gate.sh|install|demo|$rig|$s/trees|qa-1|run-1"
)
for line in "${installs[@]}"; do
  rm -f "$city/.gc/bulletfarm/gate-path"
  IFS='|' read -ra words <<< "$line"
  gate="$(PATH="$operator" /bin/bash "$T_ROOT/${words[0]}" "${words[1]}" "$city" "${words[@]:2}")" || { t_fail "${words[0]} installs a gate"; continue; }
  t_eq "${words[0]} ${words[1]}: the gate finds the operator's tool" widget-output "$(gate_runs "$gate" widget-gen 2>&1)"
done

# A later tool: recorded once, every installed gate has it. A poorer shell takes
# nothing away, and a folder that is gone is dropped.
t_contains "not there yet" 'command not found' "$(gate_runs "$gate" gadget-gen 2>&1)"
PATH="$s/later:/usr/bin:/bin" bf_gate_path_record "$city"
t_eq "a gate installed before finds the new tool" gadget-output "$(gate_runs "$gate" gadget-gen 2>&1)"
t_eq "and keeps the ones it had" widget-output "$(gate_runs "$gate" widget-gen 2>&1)"
t_eq "the last shell's folders come first" "$s/later:/usr/bin:/bin:$s/tools:$s/gc-tools" "$(cat "$city/.gc/bulletfarm/gate-path")"
rm -rf "$s/later"
PATH=".::relative:/usr/bin:/bin" bf_gate_path_record "$city"
t_eq "only absolute folders that exist" "/usr/bin:/bin:$s/tools:$s/gc-tools" "$(cat "$city/.gc/bulletfarm/gate-path")"

# A gate that installs the next step's gate has gc's PATH, not the operator's.
rm -f "$city/.gc/bulletfarm/gate-path"
BF_GATE_STARTED=1 PATH="$system" /bin/bash "$T_ROOT/lib/unit-gate.sh" install "$city" demo "$rig" "$s/trees" >/dev/null
t_eq "a gate records no PATH" no "$([ -e "$city/.gc/bulletfarm/gate-path" ] && echo yes || echo no)"

# What verification and preflight use is what the gate has.
PATH="$operator" bf_gate_path_record "$city"
first() { awk -v RS=: '!seen[$0]++' <<< "$1" | grep .; }
t_eq "the sandbox has the PATH and HOME of the gate" "$(first "$(gate_runs "$gate" 'echo "$PATH:$HOME"')")" \
  "$(first "$(PATH="$system" bf_gate_sandbox "$city" /bin/bash -c 'echo "$PATH:$HOME"')")"

# A missing program is told from a failing check by the end of the output too:
# make and scripts end with a status of their own.
probe() { ruby --disable-gems -r "$T_ROOT/lib/project-command.rb" -e '
  r = ProjectCommand.run(ARGV[0], ARGV[1], out: File.open(File::NULL, "w"), err: File.open(File::NULL, "w")); p [r.code, r.missing]' "$1" "$rig"; }
printf 'check:\n\t@absent-gen --all && true\ndirect:\n\t@absent-gen --all\n' > "$rig/Makefile"
printf '#!/bin/bash\nabsent-gen\nexit 3\n' > "$rig/check.sh"
t_eq "the command itself" '[127, ["absent-gen"]]' "$(probe 'absent-gen --all')"
t_eq "behind make" '[2, ["absent-gen"]]' "$(probe 'make check')"
t_eq "make without a shell" '[2, ["absent-gen"]]' "$(probe 'make direct')"
t_eq "in a script" '[3, ["absent-gen"]]' "$(probe '/bin/bash check.sh')"
t_eq "exit 127 without a name" '[127, []]' "$(probe 'exit 127')"
t_eq "a failing check" '[1, nil]' "$(probe 'echo wrong total; false')"
t_eq "output that names a program that is there" '[1, nil]' "$(probe 'echo "sh: ls: command not found"; false')"
t_eq "output far above the end" '[1, nil]' "$(probe 'absent-gen; sleep 0.3; seq 9; false')"
t_eq "success" '[0, nil]' "$(probe 'absent-gen; true')"

# Which programs a command starts, read without running it.
named() { ruby --disable-gems -r "$T_ROOT/lib/project-command.rb" -e 'puts ProjectCommand.named(ARGV[0]).join(" ")' "$1"; }
t_eq "each part" 'build-it gen tee lint-it' "$(named 'build-it all && MODE="a b" gen x 2>&1 | tee log; lint-it')"
t_eq "not what may fail or is text" 'echo last' "$(named 'echo "a; b && c" # d; e
maybe || true; last')"
t_eq "not what a changed PATH may bring" 'first' "$(named 'first && export PATH="$PATH:x" && second')"
t_eq "only the first word of other syntax" 'run-it' "$(named 'run-it $(helper) && other')"
t_eq "no argument of a command whose output is kept" '' "$(named 'id=$(boxer build -q .) && scripts/smoke "$id"')"
t_eq "nor in backquotes" '' "$(named 'id=`boxer build -q .` && scripts/smoke "$id"')"
t_done
