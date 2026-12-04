# Contract: lib/beads.sh — the durability pin is written once per store and
# detected exactly; a stale "off" is replaced, never left beside an "on".
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/beads.sh"

t_scratch
S="$T_SCRATCH"
mkdir -p "$S/a/.beads" "$S/b/.beads" "$S/c/.beads" "$S/d/.beads" "$S/none"
pinned() { if bf_store_pinned "$1"; then echo yes; else echo no; fi; }

# Append to a config without a trailing newline.
printf 'issue-prefix: aa\nexport.auto: false' > "$S/a/.beads/config.yaml"
t_eq "unpinned before" no "$(pinned "$S/a")"
bf_store_pin "$S/a"
t_eq "pinned after" yes "$(pinned "$S/a")"
t_eq "existing key kept on its own line" "export.auto: false" "$(grep '^export' "$S/a/.beads/config.yaml")"
t_eq "one pin line" "1" "$(grep -c '^dolt.auto-commit' "$S/a/.beads/config.yaml")"

# Replace an explicit off.
printf 'dolt.auto-commit: off\nother: 1\n' > "$S/b/.beads/config.yaml"
t_eq "off is not pinned" no "$(pinned "$S/b")"
bf_store_pin "$S/b"
t_eq "off replaced" "dolt.auto-commit: on" "$(grep '^dolt.auto-commit' "$S/b/.beads/config.yaml")"
t_eq "still one pin line" "1" "$(grep -c '^dolt.auto-commit' "$S/b/.beads/config.yaml")"

# Pinning twice changes nothing.
cp -f "$S/b/.beads/config.yaml" "$S/b.before"
bf_store_pin "$S/b"
t_eq "idempotent" "" "$(diff "$S/b.before" "$S/b/.beads/config.yaml")"

# Accepted spellings of "on"; a commented-out pin is not a pin.
printf 'dolt.auto-commit: "on"  # pinned\n' > "$S/c/.beads/config.yaml"
t_eq "quoted on with comment" yes "$(pinned "$S/c")"
printf '# dolt.auto-commit: on\n' > "$S/d/.beads/config.yaml"
t_eq "commented out" no "$(pinned "$S/d")"

t_status "no store config" 1 "$BASH" -c ". '$T_ROOT/lib/beads.sh'; bf_store_pin '$S/none'"
t_contains "says where it looked" "$S/none/.beads/config.yaml" "$T_OUT"
t_eq "missing store is not pinned" no "$(pinned "$S/none")"

t_done
