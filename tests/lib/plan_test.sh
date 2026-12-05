. "$(dirname "$0")/../helpers.sh"
t_scratch
r="$T_SCRATCH/worktree"; c="$T_SCRATCH/city"; spec="$r/specs/export"
p="$r/.bulletfarm/profile.toml"; marker="$c/.gc/bulletfarm/profiles/widget"
git init -q "$r"
mkdir -p "$spec" "$r/.bulletfarm" "$r/commands/download" "$marker"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["export/**", "tests/**", "commands/**"]\n[commands]\n' > "$p"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$p" > "$marker/confirmed.sha256"
touch "$r/commands/download/existing"
git -C "$r" add .
sample="$(awk '/^```bulletfarm-plan$/ {take=1;next} take && /^```$/ {exit} take' "$T_ROOT/docs/design.md")"
write_plan() {
  { printf '# Export records\n\nStream records from the current store.\n\n```bulletfarm-plan\n'
    printf '%s\n' "$sample" | jq "$1"
    printf '```\n'
  } > "$spec/design.md"
}
check() { /bin/bash "$T_ROOT/lib/plan.sh" "$1" "$c" widget "$r" specs/export "${2:-3}"; }
write_plan .
t_status "specialist example" 0 check json specialists
t_eq "distinct roles and per-unit testing" 'backend:true,fullstack:false' "$(jq -r '[.units[] | .role+":"+(.tester|tostring)]|join(",")' <<< "$T_OUT")"
write_plan '.units[0].role="security" | .units[0].security_acceptance=["Untrusted input is rejected without changing stored state."]'
t_status "Security assignment carries explicit protection criteria" 0 check json specialists
t_eq "Security criteria are distinct from ordinary behavior" 'security:Untrusted input is rejected without changing stored state.' "$(jq -r '.units[0] | .role+":"+.security_acceptance[0]' <<< "$T_OUT")"
for change in '.units[0].role="security"' '.units[0].role="security" | .units[0].security_acceptance=[]' '.units[0].security_acceptance=["Not a Security unit"]'; do
  write_plan "$change"
  t_status "reject malformed Security contract: $change" 1 check json specialists
done
write_plan .
for change in 'del(.units[0].role)' '.units[0].role="implementer"' '.units[0].role="designer"' 'del(.units[0].tester)' '.units[0].tester="false"' '.units=[]' '.crew=2' '.units[0].tier="strong"'; do
  write_plan "$change"
  t_status "reject malformed specialist contract: $change" 1 check json specialists
done
write_plan '.units=[range(25) as $i | {id:("u"+($i|tostring)),title:"Item",role:"frontend",tester:false,surface:[("export/f"+($i|tostring))],acceptance:["Check"],needs:[]}]'
t_status "specialist crew derives from all 25 planned units" 0 check json specialists
write_plan .
t_status "recorded numeric cap cannot authorize a schema 2 plan" 1 check json 3
sample="$(jq '.schema=1 | .crew=(.units|length) | .units |= map(del(.role,.tester))' <<< "$sample")"
write_plan .
t_status "new run cannot accept a legacy plan" 1 check json specialists
write_plan .
t_status "canonical plan" 0 check json
t_eq "preserve authored unit order" 'encoder,download' "$(jq -r '[.units[].id]|join(",")' <<< "$T_OUT")"
t_status "approved ownership" 0 check files
t_eq "resolve current and planned files" 'commands/download/existing,tests/download/new-export' "$(jq -r '.download|join(",")' <<< "$T_OUT")"
t_status "cap" 1 check json 1
t_contains "names the effective run cap" "between 1 and 1" "$T_OUT"
write_plan '.crew=1 | .units=[.units[0]]'
t_status "one Hand can deliver the whole plan under a cap of one" 0 check json 1
t_eq "only the selected Hand is engaged" 1 "$(jq '.units|length' <<< "$T_OUT")"
bad_plan() { write_plan "$1"; t_status "$2" 1 check json; t_contains "$2 diagnostic" "$3" "$T_OUT"; }
bad_plan '.crew=1' "wrong crew size" 'number of units'
bad_plan '.units[0].needs=["download"]' "cycle" 'cyclic prerequisites'
bad_plan '.units[1].needs=["unknown"]' "missing dependency" 'unknown prerequisite'
bad_plan '.units[1].id="encoder"' "duplicate IDs" 'duplicate unit id'
bad_plan '.units[0].surface=["commands/download/new-file"]' "planned addition overlaps glob" 'overlapping file'
bad_plan '.units[0].surface=["export/new"] | .units[1].surface=["export/new/sub"]' "planned file blocks directory" 'path traverses a planned file'
bad_plan '.units[0].surface=["assets/new"]' "unowned file" 'outside all project surfaces'
bad_plan '.units[0].surface=["export/../escape"]' "path traversal" 'invalid writable path'
bad_plan '.units[0].surface=["missing/**"]' "empty glob" 'no files match'
bad_plan 'del(.units[0].acceptance)' "missing field" 'must have exactly'
bad_plan '.units[0].tier="strong"' "role configuration belongs outside plan" 'must have exactly'
bad_plan '.units[0].acceptance=[]' "empty acceptance list" 'nonempty strings'
bad_plan '.token_budget=0' "invalid budget" 'positive integer'
bad_plan '.not_needed=[{"work":"refactor","reason":""}]' "omission needs reason" 'both work and a reason'
write_plan .
printf 'Afterword\n' >> "$spec/design.md"
t_status "plan is final section" 1 check json
write_plan .
sed 's/"schema": 1,/"schema": 1, "schema": 1,/' "$spec/design.md" > "$spec/next" && mv -f "$spec/next" "$spec/design.md"
t_status "duplicate JSON key rejected" 1 check json
write_plan .
printf '\n' >> "$p"
t_status "edited profile fails closed" 1 check json
t_done
