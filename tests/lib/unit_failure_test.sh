. "$(dirname "$0")/../helpers.sh"
t_scratch
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$T_SCRATCH/beads"
jq -n '
  def unit($id;$needs): {id:("demo-"+$id), status:"open",metadata:{"bf.run_id":"demo-run","bf.unit_id":$id,"bf.unit_paths":"[]","bf.unit_needs":($needs|tojson)}};
  [unit("first";[]), unit("second";["first"]),unit("third";["second"]),unit("other";[]),
   {id:"demo-run",metadata:{"bf.run_id":"demo-run","bf.phase":"implementing"}}] | INDEX(.id)' > "$BF_FIXTURE_DB"
t_status 'record exhausted prerequisite' 0 ruby --disable-gems "$T_ROOT/lib/unit-failure.rb" "$T_SCRATCH/city" demo demo-run demo-first 'The schema is missing.'
t_eq 'failed unit' failed "$(jq -r '."demo-first".metadata["bf.phase"]' "$BF_FIXTURE_DB")"
t_eq 'transitive unit skipped' skipped "$(jq -r '."demo-third".metadata["bf.phase"]' "$BF_FIXTURE_DB")"
t_eq 'source of failure shown' first "$(jq -r '."demo-third".metadata["bf.blocked_by"]' "$BF_FIXTURE_DB")"
t_eq 'independent unit untouched' null "$(jq -r '."demo-other".metadata["bf.phase"]' "$BF_FIXTURE_DB")"
t_eq 'run needs attention' blocked "$(jq -r '."demo-run".metadata["bf.phase"]' "$BF_FIXTURE_DB")"
t_eq 'and says why' 'The schema is missing.' "$(jq -r '."demo-run".metadata["bf.blocked_reason"]' "$BF_FIXTURE_DB")"
t_done
