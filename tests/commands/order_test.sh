# Review orders are validated before gc can see a change.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
mkdir -p "$city"
: > "$city/city.toml"
order() { "$T_ROOT/bin/bulletfarm" --city "$city" order "$@"; }
name=review-demo
path="$city/orders/$name.toml"

t_status "empty city" 0 order list --json
t_eq "empty JSON" '{"orders":[]}' "$T_OUT"
t_status "create" 0 order create "$name" --forge github --repository demo/project
t_status "list created" 0 order list --json
t_eq "created disabled with default interval" 'false/5m' "$(echo "$T_OUT" | jq -r '.orders[0] | "\(.enabled)/\(.interval)"')"
t_status "reject duplicate watch" 1 order create review-other --forge github --repository Demo/Project
t_status "reject path outside orders directory" 2 order remove ../example
t_status "turn watch on" 0 order enable "$name"
sed -e 's/5m/10m/g' -e 's/enabled = true/enabled = false/' -e 's/^\[order\]/[ order ]/' "$path" > "$T_SCRATCH/edit.toml"
t_status "edit preserving enabled state" 0 order edit "$name" --file "$T_SCRATCH/edit.toml"
t_status "read edited order" 0 order list --json
t_eq "changed only requested settings" 'true/10m' "$(echo "$T_OUT" | jq -r '.orders[0] | "\(.enabled)/\(.interval)"')"
cp -f "$path" "$T_SCRATCH/before"
printf '[bad\n' > "$T_SCRATCH/bad"
t_status "reject malformed edit" 1 order edit "$name" --file "$T_SCRATCH/bad"
t_status "failed edit preserved live file" 0 cmp "$path" "$T_SCRATCH/before"
t_status "disable" 0 order disable "$name"
t_eq "manual disables have no pause" '{"orders":[]}' "$(order list --paused-only --json)"
printf '\n# bulletfarm-auto-paused: repeated failures\n' >> "$path"
t_eq "observes current pause" 'repeated failures' "$(order list --paused-only --json | jq -r '.orders[0].pause_reason')"
t_status "resume paused order" 0 order enable "$name"
t_eq "a resumed order drops out of alerts" '{"orders":[]}' "$(order list --paused-only --json)"
t_status "remove" 0 order remove "$name"
t_status "removed order absent" 1 test -e "$path"

# Competing creates for the same repository serialize across processes.
order create review-first --forge gitlab --repository group/app >/dev/null 2>&1 &
first=$!
order create review-second --forge gitlab --repository group/app >/dev/null 2>&1 &
second=$!
wait "$first"; rc_first=$?
wait "$second"; rc_second=$?
t_eq "only one writer succeeds" 1 "$((rc_first + rc_second))"
# HTTP and MCP callers can pass settings as one JSON argument. The pack still
# builds the exec line and runs normal staged order validation.
spec='{"forge":"github","repository":"demo/typed","mode":"post","filters":{"skip_drafts":false,"paths":["docs/*"]},"caps":{"max_inline_comments":0}}'
t_status "create from typed settings" 0 order create review-typed --settings "$spec"
t_eq "false and zero are retained" 'false/0' "$(order list --json | jq -r '.orders[] | select(.name=="review-typed") | "\(.filters.skip_drafts)/\(.caps.max_inline_comments)"')"
t_status "malformed settings rejected" 2 order edit review-typed --settings '{'
t_status "settings cannot set an exec command" 1 order edit review-typed --settings '{"forge":"github","repository":"demo/typed","exec":"echo invalid"}'
t_status "same validator enforces caps" 1 order edit review-typed --settings '{"forge":"github","repository":"demo/typed","caps":{"max_parallel_reviews":0}}'
t_done
