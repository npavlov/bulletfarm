# A full run of the invented rig `demo` whose units have worktrees, for tests
# that source helpers.sh and use the fake gc (tests/fixtures/pipeline/gc):
#   left (tested) and right; total needs both; page needs total.
# The records are those lib/pipeline-build.rb creates.
S="$T_SCRATCH"; rig="$S/rig"; city="$S/city"; base="$S/trees"; run=demo-run
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.test GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.test
unset BULLETFARM_RIG BULLETFARM_RIG_DIR GC_RIG GC_RIG_ROOT GC_BEAD_ID
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" BULLETFARM_WORKTREE_BASE="$base"
. "$T_ROOT/lib/worktree.sh"

meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }
status() { jq -r --arg id "$1" '.[$id].status // empty' "$BF_FIXTURE_DB"; }
patch() { jq "$@" "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"; }
tree() { printf '%s' "$base/$run/units/$1"; }
tip() { git -C "$(tree "$1")" rev-parse HEAD; }
# work UNIT PATH TEXT: the unit's agent commits one file.
work() {
  mkdir -p "$(dirname "$(tree "$1")/$2")" && echo "$3" > "$(tree "$1")/$2" &&
    git -C "$(tree "$1")" add . && git -C "$(tree "$1")" commit -qm "$1: $2"
}
# What unit-gate.sh does when a unit passed.
verified() { patch --arg id "demo-$1" --arg key "$2" --arg sha "$(tip "$1")" '.[$id].metadata[$key]=$sha'; }
release() { ruby --disable-gems "$T_ROOT/lib/unit-needs.rb" release "$city" demo "$rig" "$base" "$run" "demo-$1"; }
pass() { release "$1" && patch --arg id "demo-$1" '.[$id].status="closed" | .["demo-pass-" + ($id|ltrimstr("demo-"))].status="closed"'; }

git init -q -b main "$rig" && mkdir -p "$rig/specs/demo" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo" "$S/receipts" || exit 1
echo 'A feature' > "$rig/specs/demo/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="true"\n' > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
bf_worktree_run "$rig" "$base" "$run" main "$start" >/dev/null 2>&1 || exit 1
for unit in left right total page; do bf_worktree_unit "$rig" "$base" "$run" "$unit" >/dev/null 2>&1 || exit 1; done

jq -n --arg start "$start" --arg base "$base" --arg receipts "$S/receipts" '
  def unit($id; $needs; $tested): {id: ("demo-" + $id), title: $id, issue_type: "task", status: "open", metadata: ({
    "bf.run_id": "demo-run", "bf.unit_id": $id, "bf.unit_paths": "[]", "bf.unit_needs": ($needs|tojson),
    "bf.base_commit": $start, "bf.worktree": "\($base)/demo-run/units/\($id)", "bf.receipt_dir": $receipts,
    "bf.implementation_role": "backend", "bf.tester": $tested}
    + (if $id == "page" then {} else {"bf.success_gate": "demo-pass-\($id)"} end)
    + (if $needs == [] then {} else {"bf.ready_gate": "demo-ready-\($id)"} end))};
  def marker($name; $key; $id): {id: "demo-\($name)-\($id)", status: "open", metadata: {"bf.run_id": "demo-run", ($key): "demo-\($id)"}};
  [unit("left"; []; "true"), unit("right"; []; "false"), unit("total"; ["left", "right"]; "false"), unit("page"; ["total"]; "false"),
   (("left", "right", "total") | marker("pass"; "bf.success_for"; .)), (("total", "page") | marker("ready"; "bf.ready_for"; .)),
   {id: "demo-units", issue_type: "convoy", status: "open", metadata: {},
    dependencies: [("left", "right", "total", "page") | {id: "demo-\(.)", dependency_type: "tracks"}]},
   {id: "demo-build", status: "open", metadata: {"gc.kind": "workflow", "gc.formula_name": "bulletfarm-integrate"}},
   {id: "demo-run", title: "Feature: demo", status: "open", issue_type: "convoy", metadata: {"bf.flow": "full", "bf.rig": "demo",
    "bf.mode": "manual", "bf.phase": "implementing", "bf.spec_dir": "specs/demo", "bf.target": "main", "bf.start_commit": $start,
    "bf.crew_policy": "specialists", "bf.unit_convoy": "demo-units", "bf.build_workflow": "demo-build", "bf.plan_generation": "1"}}]
  | INDEX(.id)' > "$BF_FIXTURE_DB"
