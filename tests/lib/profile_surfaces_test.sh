. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/profile.sh"
t_scratch
c="$T_SCRATCH/city"; r="$T_SCRATCH/rig"; p="$r/.bulletfarm/profile.toml"
mkdir -p "$r/.bulletfarm" "$c/.gc/bulletfarm/profiles/widget"
cat > "$p" <<'TOML'
schema = 1
languages = []
[surfaces]
service = ["service/**", "shared/*"]
manual = ["manual/**", "shared/*"]
[commands]
test = "echo global"
[surface_commands.service]
test = "echo service"
lint = "echo scoped-lint"
[surface_commands.manual]
test = "echo manual"
lint = "echo scoped-lint"
TOML
approve() { ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$p" > "$c/.gc/bulletfarm/profiles/widget/confirmed.sha256"; }
approve
checks() { bf_profile_checks checks "$c" widget "$r" "$@" | jq -r 'map(.command)|join(",")'; }
t_eq "nested paths share area" 'echo scoped-lint,echo service' "$(checks service/nested/item service/.hidden/file)"
t_eq "manual area" 'echo scoped-lint,echo manual' "$(checks manual/guide)"
t_eq "mixed paths run full checks, dedup missing aggregate" 'echo scoped-lint,echo global' "$(checks service/foo manual/foo)"
t_eq "unmapped files run full checks" 'echo scoped-lint,echo global' "$(checks README)"
t_eq "ambiguous path stays global" 'echo scoped-lint,echo global' "$(checks shared/file)"
t_eq "integration whole branch" 'echo scoped-lint,echo global' "$(checks)"
t_status "gate executes only scoped commands" 0 bf_profile_checks run-checks "$c" widget "$r" service/a
t_contains "actual scoped result" '"name":"surface_commands.service.test","command":"echo service","exit_code":0' "$T_OUT"
t_not_contains "other area never executed" 'echo manual' "$T_OUT"
t_status "unsafe path rejected" 2 bf_profile_checks checks "$c" widget "$r" ../outside
sed 's/surface_commands.manual/surface_commands.missing/' "$p" > "$p.tmp" && mv -f "$p.tmp" "$p"
t_status "undefined surface" 1 bf_profile_validate "$p"
t_done
