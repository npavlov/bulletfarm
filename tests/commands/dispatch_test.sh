# Contract: commands/dispatch refuses before it records a run. Preflight's
# failing checks, and a profile that the run's pinned commit does not carry,
# stop dispatch with no convoy created. A failure after the run is recorded
# names the run and how to resume or abort it. gc, bd, gh and claude are
# stubs on PATH; the rig and its origin are scratch repositories.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH"
mkdir -p "$S/bin"
cat > "$S/bin/gc" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$S/gc.log"
[ "\$1" = version ] && { echo "1.5.1 (commit: 0000)"; exit 0; }
case " \$* " in
  *" rig list "*) echo '{"rigs":[{"name":"widget","hq":false,"default_branch":"main"}]}' ;;
  *" bd create "*) echo widget-r1 ;;
  *" bd show "*) echo 'store unavailable' >&2; exit 1 ;;
  *" bd "*) echo '[]' ;;
esac
exit 0
EOF
printf '#!/bin/sh\n[ "$1" = version ] && echo "bd version 1.3.4 (test)"\nexit 0\n' > "$S/bin/bd"
printf '#!/bin/sh\nexit 0\n' > "$S/bin/gh"
printf '#!/bin/sh\n[ "$*" = "auth status" ]\n' > "$S/bin/claude"
chmod +x "$S/bin/"*

rig="$S/rig"; city="$S/city"
t_claude_trusts "$S/claude-config" "$rig"
git init -q --bare "$S/origin.git"
git init -q -b main "$rig"
git -C "$rig" config user.name Example
git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/.bulletfarm"
printf 'Report the totals.\n' > "$rig/specs/report/spec.md"
git -C "$rig" add specs && git -C "$rig" commit -qm spec
git -C "$rig" remote add origin "$S/origin.git"
git -C "$rig" push -q origin main
"$BASH" "$T_ROOT/city/create.sh" --render-only --city "$city" --rig-name widget --rig-path "$rig" >/dev/null || exit 1
mkdir -p "$city/.beads" "$rig/.beads"
printf 'issue-prefix: hq\ndolt.auto-commit: on\n' > "$city/.beads/config.yaml"
printf 'issue-prefix: widget\ndolt.auto-commit: on\n' > "$rig/.beads/config.yaml"
printf '.beads/\n' > "$rig/.git/info/exclude"

dispatch() { dispatch_args specs/report --flow direct "$@"; }
dispatch_args() {
  env -u GC_CITY -u GC_CITY_PATH -u GC_PACK_DIR -u GC_RIG -u GC_RIG_ROOT -u BULLETFARM_RIG_DIR \
    PATH="$S/bin:$PATH" GC_BIN="$S/bin/gc" BULLETFARM_FORGE=github BULLETFARM_FORGE_REPO=example-org/widgets BULLETFARM_WORKTREE_BASE="$S/worktrees" \
    "$BASH" "$T_ROOT/bin/bulletfarm" --city "$city" --rig widget dispatch "$@"
}
created() { grep -c ' bd create ' "$S/gc.log" 2>/dev/null || true; }

# No confirmed profile: preflight names the one failing check, and no run exists.
: > "$S/gc.log"
t_status "unconfirmed profile is refused" 1 dispatch --json
t_contains "names the failing check and its fix" "dispatch: preflight failed: profile: rig profile is unconfirmed (fix: review it with bulletfarm profile show, verify and approve)" "$T_OUT"
t_not_contains "passing checks are left out" "gc-version" "$T_OUT"
t_not_contains "no resume hint without a run" "--resume" "$T_OUT"
t_eq "no run recorded" 0 "$(created)"

# Confirmed and installed in the checkout, but not committed on the target
# branch: the run's worktree could never read it, so dispatch refuses first.
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
mkdir -p "$city/.gc/bulletfarm/profiles/widget"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
: > "$S/gc.log"
t_status "uncommitted profile is refused" 1 dispatch --json
t_contains "says to commit the profile" "not committed on the target branch" "$T_OUT"
t_eq "still no run recorded" 0 "$(created)"
t_status "preflight says dispatch would refuse" 1 env PATH="$S/bin:$PATH" GC_BIN="$S/bin/gc" BULLETFARM_FORGE=github BULLETFARM_FORGE_REPO=example-org/widgets \
  BULLETFARM_WORKTREE_BASE="$S/worktrees" "$BASH" "$T_ROOT/bin/bulletfarm" --city "$city" --rig widget preflight
t_contains "although the installed profile is confirmed" "ok    profile " "$T_OUT"
t_contains "because the target branch lacks it" "FAIL  profile-branch   dispatch to main would be refused" "$T_OUT"
t_eq "which is all that fails" 1 "$(printf '%s\n' "$T_OUT" | grep -c '^FAIL')"

# A different profile committed on the target branch is refused too.
cp -f "$rig/.bulletfarm/profile.toml" "$S/confirmed.toml"
printf 'schema=1\nlanguages=["other"]\n[surfaces]\nsource=["**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add .bulletfarm && git -C "$rig" commit -qm other && git -C "$rig" push -q origin main
cp -f "$S/confirmed.toml" "$rig/.bulletfarm/profile.toml"
: > "$S/gc.log"
t_status "a different committed profile is refused" 1 dispatch --json
t_contains "names the mismatch" "carries a different rig profile" "$T_OUT"
t_eq "no run for a different profile" 0 "$(created)"

# Commit the confirmed profile. Dispatch now records the run; when a later
# step fails, it names the run and both ways forward.
git -C "$rig" add .bulletfarm && git -C "$rig" commit -qm profile && git -C "$rig" push -q origin main
: > "$S/gc.log"
t_status "failure after the run is recorded" 1 dispatch --json
t_eq "one run recorded" 1 "$(created)"
t_contains "names the run" "dispatch: run widget-r1 did not start." "$T_OUT"
t_contains "how to resume" "Resume with bulletfarm resume widget-r1" "$T_OUT"
t_contains "how to abort" "abort it with bulletfarm abort widget-r1" "$T_OUT"
first="$(cat "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256")"
t_contains "the run pins the confirmed profile" "\"bf.profile_sha256\":\"$first\"" "$(grep ' bd create ' "$S/gc.log")"

# Approving a changed profile applies to runs dispatched afterwards: the next
# run pins the new digest (the earlier one keeps its own, see
# tests/lib/profile_pin_test.sh).
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ntest="true"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add .bulletfarm && git -C "$rig" commit -qm "changed profile" && git -C "$rig" push -q origin main
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
second="$(cat "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256")"
: > "$S/gc.log"
t_status "a run dispatched after the approval" 1 dispatch --json
t_contains "pins the newly approved profile" "\"bf.profile_sha256\":\"$second\"" "$(grep ' bd create ' "$S/gc.log")"
t_not_contains "not the earlier one" "$first" "$(grep ' bd create ' "$S/gc.log")"

# A profile approved later but not pushed yet refuses new runs only: a run
# being resumed keeps its own commit and profile.
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ntest="false"\n' > "$rig/.bulletfarm/profile.toml"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
t_status "a new run is refused" 1 dispatch --json
t_contains "because of the branch" "carries a different rig profile" "$T_OUT"
t_status "a resumed run goes on to read its record" 1 dispatch_args --resume widget-r1 --json
t_contains "which this store cannot answer" "store unavailable" "$T_OUT"
t_not_contains "preflight does not stop it" "preflight failed" "$T_OUT"
t_done
