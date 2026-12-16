# Automation activity, QA runs, history by automation and the spend date range
# go through the control center API. A fake curl records the address asked for.
. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/bin" "$T_SCRATCH/city"
touch "$T_SCRATCH/city/city.toml"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" BF_TEST_DIR="$T_SCRATCH"
cat > "$T_SCRATCH/bin/curl" <<'FAKE'
#!/bin/bash
output=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    --) shift; break ;;
    *) shift ;;
  esac
done
# The CLI first asks which city the service serves.
if [[ "${1:-}" == */api/v1/context ]]; then printf '{"cityPath":"%s"}' "$BULLETFARM_CITY_DIR" > "$output"; printf 200; exit 0; fi
printf '%s' "${1:-}" > "$BF_TEST_DIR/url"
case "${1:-}" in
  */api/v1/review-orders)
    printf '%s' '{"orders":[{"name":"review-widgets","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets","lastActivityAt":"2026-12-01T10:30:00Z","lastOutcome":"failed","lastRunId":"rv-1","lastCheck":{"startedAt":"2026-12-01T11:00:00.000Z","finishedAt":"2026-12-01T11:00:02.000Z","trigger":"run_now","result":"nothing","message":"No eligible changes to review.","startedRuns":0}},{"name":"review-quiet","enabled":false,"forge":"github","repository":"example/quiet","pauseReason":"3 consecutive review failures"}]}' > "$output" ;;
  */api/v1/qa-orders)
    printf '%s' '{"orders":[],"activityUnavailable":"Last activity could not be read from the rig'"'"'s beads."}' > "$output" ;;
  */api/v1/qa-orders/qa-widgets/runs*)
    printf '%s' '{"runs":[{"id":"qa-b","outcome":"running","startedAt":"2026-12-02T10:00:00Z","changeNumber":12},{"id":"qa-a","outcome":"finished","startedAt":"2026-12-01T10:00:00Z","finishedAt":"2026-12-01T11:00:00Z","changeUrl":"https://github.com/example/widgets/pull/9","summary":"All criteria met."}]}' > "$output" ;;
  */api/v1/review-history*)
    printf '%s' '{"reviews":[],"hasMore":false}' > "$output" ;;
  */api/v1/usage*)
    printf '%s' '[]' > "$output" ;;
  *) printf '%s' '{"error":"not_found","message":"No such route."}' > "$output"; printf 404; exit 0 ;;
esac
printf 200
FAKE
chmod +x "$T_SCRATCH/bin/curl"
export PATH="$T_SCRATCH/bin:$PATH"
bf="$T_ROOT/bin/bulletfarm"
api='http://127.0.0.1:7788/api/v1'

t_status 'order list --activity reads the control center' 0 "$bf" order list --activity
t_eq 'review automations endpoint' "$api/review-orders" "$(cat "$T_SCRATCH/url")"
t_contains 'last activity column' 'LAST ACTIVITY' "$T_OUT"
t_contains 'last run shown' "$(printf 'review-widgets\tenabled\tgithub.com/example/widgets\t2026-12-01T10:30:00Z\tfailed\trv-1')" "$T_OUT"
t_contains 'paused and never active' "$(printf 'review-quiet\tpaused\texample/quiet\tnever')" "$T_OUT"
t_contains 'last check shown' "$(printf 'rv-1\t2026-12-01T11:00:02.000Z\tRun now\tnothing\tNo eligible changes to review.')" "$T_OUT"
t_contains 'no recorded check' "$(printf 'never\t\t\tnone recorded')" "$T_OUT"
t_status 'order list --activity --json' 0 "$bf" order list --activity --json
t_eq 'JSON passes through' rv-1 "$(jq -r '.orders[0].lastRunId' <<< "$T_OUT")"
t_status 'activity takes no other list flags' 2 "$bf" order list --activity --paused-only
t_status 'qa-order list --activity says when activity is unavailable' 0 "$bf" qa-order list --activity
t_contains 'unavailable reason' 'Last activity unavailable' "$T_OUT"

t_status 'qa-order runs lists one automation' 0 "$bf" qa-order runs qa-widgets --limit 5
t_eq 'runs endpoint with limit' "$api/qa-orders/qa-widgets/runs?limit=5" "$(cat "$T_SCRATCH/url")"
t_contains 'running run' "$(printf 'qa-b\trunning\t2026-12-02T10:00:00Z\t\t12')" "$T_OUT"
t_contains 'finished run with its change and summary' "$(printf 'https://github.com/example/widgets/pull/9\tAll criteria met.')" "$T_OUT"
t_status 'qa-order runs --json' 0 "$bf" qa-order runs qa-widgets --json
t_eq 'default limit' "$api/qa-orders/qa-widgets/runs?limit=50" "$(cat "$T_SCRATCH/url")"
t_status 'runs needs a qa- name' 2 "$bf" qa-order runs review-widgets
t_status 'runs refuses a limit out of range' 2 "$bf" qa-order runs qa-widgets --limit 101

t_status 'history by automation' 0 "$bf" review-history --order review-widgets
t_eq 'history endpoint carries the automation' "$api/review-history?limit=50&offset=0&order=review-widgets" "$(cat "$T_SCRATCH/url")"
t_status 'history refuses a malformed automation' 2 "$bf" review-history --order 'review widgets'

t_status 'spend for a date range' 0 "$bf" tokens --group model --from 2026-12-01 --to 2026-12-07
t_eq 'usage endpoint carries the range' "$api/usage?group=model&from=2026-12-01&to=2026-12-07" "$(cat "$T_SCRATCH/url")"
t_status 'usage alias takes an open range' 0 "$bf" usage --from 2026-12-01
t_eq 'open-ended range' "$api/usage?group=day&from=2026-12-01" "$(cat "$T_SCRATCH/url")"
t_status 'a day is YYYY-MM-DD' 2 "$bf" usage --to 12/07/2026
t_done
