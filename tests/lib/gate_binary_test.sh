# Gas City runs a gate's exec check with only PATH, TMPDIR, GC_* and BEADS_*
# passed, so the bulletfarm-cc that validates receipts must travel in the
# installed gate script itself, or a valid receipt fails as "checker
# unavailable" whenever the binary is not on gc's own PATH.
. "$(dirname "$0")/../helpers.sh"
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; base="$s/trees"
mkdir -p "$city" "$rig" "$base" "$s/tools"
cat > "$s/tools/bulletfarm-cc" <<'FAKE'
#!/bin/bash
[ "$1" = check-receipt ] && [ -f "$2" ] && [ -f "$3" ] || exit 2
printf '%s\n' "$2" >> "$(dirname "$0")/calls"
FAKE
chmod +x "$s/tools/bulletfarm-cc"
receipt="$s/receipt.json"
printf '{"run_id":"run-1","bead_id":"step-1","attempt":1}\n' > "$receipt"

# What the gate sees: its script minus the final exec, in gc's environment.
gate_check() {
  sed '/^exec /d' "$1" > "$s/gate-env.sh"
  PATH=/usr/bin:/bin t_gc_gate "$city" /bin/bash -c '. "$1"; . "$2/lib/receipt.sh"
    bf_receipt_check solo "$3" run-1 step-1 1 && printf "%s\n" "$BULLETFARM_CC_BIN"' gate "$s/gate-env.sh" "$T_ROOT" "$receipt"
}

export BULLETFARM_CC_BIN="$s/tools/bulletfarm-cc"
installs=(
  "lib/unit-gate.sh install $city demo $rig $base"
  "lib/unit-gate.sh install-tester $city demo $rig $base"
  "lib/final-gate.sh install $city demo $rig $base run-1 solo"
  "lib/design-gate.sh install $city demo $rig $base run-1 1"
  "lib/review-gate.sh install $city demo $rig $base run-1 review-1"
  "lib/clarify-gate.sh install $city demo $rig $base run-1 architect"
  "commands/qa/gate.sh install $city demo $rig $base qa-1 run-1"
)
for line in "${installs[@]}"; do
  set -- $line
  script="$1"; shift
  gate="$(/bin/bash "$T_ROOT/$script" "$@")" || { t_fail "$script installs a gate"; continue; }
  t_eq "$script: gate in gc's environment validates with the installer's bulletfarm-cc" "$BULLETFARM_CC_BIN" "$(gate_check "$gate" 2>&1)"
  t_eq "$script: gate still runs its own check" "exec /bin/bash" "$(tail -n 1 "$gate" | cut -d' ' -f1-2)"
done
t_eq 'each gate check called the binary' 7 "$(wc -l < "$s/tools/calls" | tr -d ' ')"

# A relative BULLETFARM_CC_BIN is pinned as an absolute path.
gate="$(cd "$s" && BULLETFARM_CC_BIN=tools/bulletfarm-cc /bin/bash "$T_ROOT/lib/final-gate.sh" install "$city" demo "$rig" "$base" run-2 solo)" || exit 1
t_eq 'relative binary pinned absolutely' "$s/tools/bulletfarm-cc" "$(gate_check "$gate" 2>&1)"

# Resolution without BULLETFARM_CC_BIN, in a copy of the pack: PATH first,
# then the installed pack's bin/, else a checkout's control-center/bin/.
unset BULLETFARM_CC_BIN
pack="$s/pack"; mkdir -p "$pack/lib" "$pack/bin" "$pack/control-center/bin"
cp -f "$T_ROOT/lib/receipt.sh" "$T_ROOT/lib/cc-binary.sh" "$T_ROOT/lib/common.sh" "$T_ROOT/lib/gate-env.sh" "$pack/lib/"
resolve() { PATH="$1" /bin/bash -c '. "$1/lib/receipt.sh"; bf_cc_binary' resolve "$pack"; }
t_status 'no binary anywhere: none resolved' 1 resolve /usr/bin:/bin
t_eq 'no binary: the gate pins nothing' '' "$(PATH=/usr/bin:/bin /bin/bash -c '. "$1/lib/receipt.sh"; bf_gate_env "$2"' env "$pack" "$city" | grep BULLETFARM_CC_BIN)"
# A missing binary is a configuration error a person fixes, not a transient
# failure (exit 75) gc would retry.
t_status 'no binary: the check fails as a configuration error' 2 /usr/bin/env PATH=/usr/bin:/bin /bin/bash -c '. "$1/lib/receipt.sh"; bf_receipt_check solo "$2" run-1 step-1 1' check "$pack" "$receipt"
t_contains 'no binary: the check names the setting' 'set BULLETFARM_CC_BIN' "$T_OUT"
t_contains 'no binary: the check names the install' 'install Bullet Farm (tools/install.sh)' "$T_OUT"
t_status 'no binary: an agent finishing its step is told the same' 2 /usr/bin/env PATH=/usr/bin:/bin \
  /bin/bash "$pack/lib/receipt.sh" finish "$city" demo solo "$receipt" run-1 step-1 1
t_contains 'no binary: finish names the fix' 'set BULLETFARM_CC_BIN' "$T_OUT"
cp -f "$s/tools/bulletfarm-cc" "$pack/control-center/bin/"
t_eq 'checkout build' "$pack/control-center/bin/bulletfarm-cc" "$(resolve /usr/bin:/bin)"
cp -f "$s/tools/bulletfarm-cc" "$pack/bin/"
t_eq 'installed pack beside bin/bulletfarm' "$pack/bin/bulletfarm-cc" "$(resolve /usr/bin:/bin)"
t_eq 'PATH wins' "$s/tools/bulletfarm-cc" "$(resolve "$s/tools:/usr/bin:/bin")"
t_status 'an unusable BULLETFARM_CC_BIN is not replaced by another binary' 1 \
  /usr/bin/env BULLETFARM_CC_BIN="$s/missing" PATH="$s/tools:/usr/bin:/bin" /bin/bash -c '. "$1/lib/receipt.sh"; bf_cc_binary' resolve "$pack"
t_done
