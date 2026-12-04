# Contract: lib/common.sh — version comparison and the pack's gc floor.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/common.sh"

ge() { if bf_version_ge "$1" "$2"; then echo yes; else echo no; fi; }
t_eq "equal" yes "$(ge 1.5.1 1.5.1)"
t_eq "older patch" no "$(ge 1.5.0 1.5.1)"
t_eq "older minor" no "$(ge 1.4.2 1.5.1)"
t_eq "newer minor, numeric not lexical" yes "$(ge 1.10.0 1.5.1)"
t_eq "newer major" yes "$(ge 2.0 1.5.1)"
t_eq "suffix ignored" yes "$(ge 1.5.1-rc1 1.5.1)"
t_eq "two parts" yes "$(ge 1.6 1.5.1)"

t_eq "first version in text" "1.5.1" "$(bf_first_version 'gc 1.5.1 (commit: 4f69, built: 2026)')"
t_eq "bd version line" "1.3.4" "$(bf_first_version 'bd version 1.3.4 (Homebrew)')"

min="$(bf_pack_min_gc)"
t_eq "pack floor is read from pack.toml" "1.5.1" "$min"

t_done
