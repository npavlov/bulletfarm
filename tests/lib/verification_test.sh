# Contract: lib/verification.rb. The Verification section of a draft PR/MR is
# replaced without changing a byte outside it, wherever it sits and whether or
# not its markers survived; and each acceptance criterion is verified only
# when every test or command a receipt names for it passed, else left to
# Manual QA with the reason, or not recorded when no receipt names anything.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
cat > "$S/splice.rb" <<'RUBY'
require ARGV[0]
print Verification.splice(File.binread(ARGV[1]).force_encoding('UTF-8'), File.binread(ARGV[2]).force_encoding('UTF-8'))
RUBY
cat > "$S/section.rb" <<'RUBY'
require ARGV[0]
print Verification.section(JSON.parse(File.read(ARGV[1])))
RUBY
cat > "$S/criteria.rb" <<'RUBY'
require ARGV[0]
input = JSON.parse(File.read(ARGV[1]), symbolize_names: true)
receipts = input[:receipts].map { |r| r.merge(receipt: JSON.parse(JSON.generate(r[:receipt]))) }
puts JSON.generate(Verification.criteria(input[:planned], receipts, input[:commands]))
RUBY
lib="$T_ROOT/lib/verification.rb"
splice() { ruby --disable-gems "$S/splice.rb" "$lib" "$1" "$S/new.md" > "$2"; }
record() {
  jq -n --arg head "$1" '{head: $head, commands: [{name: "test", command: "./scripts/check", final: false, advisory: false, result: "passed", exit_code: 0}],
    criteria: [{criterion: "Totals are exported", state: "verified", verified_by: [{role: "tester", command: "test", tests: ["TestTotals"]}]}], manual_qa: []}' > "$S/record.json"
  ruby --disable-gems "$S/section.rb" "$lib" "$S/record.json"
}
record 1111111111111111 > "$S/old.md"
record 2222222222222222 > "$S/new.md"
# expect NAME — splicing $S/in gives exactly $S/want, and again changes nothing.
expect() {
  splice "$S/in" "$S/out"
  t_status "$1" 0 cmp "$S/want" "$S/out"
  splice "$S/out" "$S/again"
  t_status "$1: a second refresh changes nothing" 0 cmp "$S/out" "$S/again"
}

# --- where the section is -----------------------------------------------------
printf 'What changed.  \n\n' > "$S/before"
printf '\n## Notes from review\n\n- keep \tthis  \n\n\n<details>é</details>' > "$S/after"
cat "$S/before" "$S/old.md" > "$S/in"; cat "$S/before" "$S/new.md" > "$S/want"
expect 'the section is last'
cat "$S/before" "$S/old.md" "$S/after" > "$S/in"; cat "$S/before" "$S/new.md" "$S/after" > "$S/want"
expect 'the section is in the middle'
cat "$S/old.md" "$S/after" > "$S/in"; cat "$S/new.md" "$S/after" > "$S/want"
expect 'the section is first'
{ cat "$S/before"; printf '%s' "$(cat "$S/old.md")"; } > "$S/in"; { cat "$S/before"; printf '%s' "$(cat "$S/new.md")"; } > "$S/want"
expect 'the forge trimmed the last newline'
cp -f "$S/before" "$S/in"; { cat "$S/before"; printf '\n'; cat "$S/new.md"; } > "$S/want"
expect 'a description without the section gets one at its end'
printf 'One line' > "$S/in"; { printf 'One line\n\n'; cat "$S/new.md"; } > "$S/want"
expect 'a description without a final newline'
: > "$S/in"; cp -f "$S/new.md" "$S/want"
expect 'an empty description'
for part in before old.md after new.md; do awk '{ printf "%s\r\n", $0 }' "$S/$part" > "$S/crlf-$part"; done
cat "$S/crlf-before" "$S/crlf-old.md" "$S/crlf-after" > "$S/in"; cat "$S/crlf-before" "$S/crlf-new.md" "$S/crlf-after" > "$S/want"
expect 'a description edited in the forge web form (CRLF)'

# --- what a person wrote near it ----------------------------------------------
printf '### My check on staging\n\nWorks with `make x`.\n' > "$S/person"
{ cat "$S/before"; sed '$d' "$S/old.md"; cat "$S/person"; printf '%s\n' '<!-- /bulletfarm-verification -->'; cat "$S/after"; } > "$S/in"
{ cat "$S/before" "$S/new.md"; printf '\n'; cat "$S/person" "$S/after"; } > "$S/want"
expect 'a heading added inside the section moves below it with its text'
printf '## Verification\n\nOn staging.\n' > "$S/person"
{ sed '$d' "$S/old.md"; cat "$S/person"; printf '%s\n' '<!-- /bulletfarm-verification -->'; } > "$S/in"
{ cat "$S/new.md"; printf '\n'; cat "$S/person"; } > "$S/want"
expect 'even one with the same words as the section'"'"'s'
printf '## Verification\n\nI ran this on my laptop.\n\n' > "$S/own-heading"
cat "$S/own-heading" "$S/old.md" "$S/after" > "$S/in"; cat "$S/own-heading" "$S/new.md" "$S/after" > "$S/want"
expect 'a person'"'"'s own Verification heading is not the section'
cp -f "$S/own-heading" "$S/in"; { cat "$S/own-heading"; printf '\n'; cat "$S/new.md"; } > "$S/want"
expect 'nor is it when the section is missing'
{ printf '```\n'; cat "$S/old.md"; printf '```\n\n'; } > "$S/quoted"
cat "$S/quoted" "$S/old.md" "$S/after" > "$S/in"; cat "$S/quoted" "$S/new.md" "$S/after" > "$S/want"
expect 'a section quoted in a code block is left alone'
{ cat "$S/before"; printf '```\nnever closed\n\n'; cat "$S/old.md"; } > "$S/in"
{ cat "$S/before"; printf '```\nnever closed\n\n'; cat "$S/new.md"; } > "$S/want"
expect 'an unclosed code block does not hide the section'

# --- without its markers --------------------------------------------------------
{ cat "$S/before"; sed '$d' "$S/old.md"; printf 'Typed right below.\n'; cat "$S/after"; } > "$S/in"
{ cat "$S/before" "$S/new.md"; printf '\nTyped right below.\n'; cat "$S/after"; } > "$S/want"
splice "$S/in" "$S/out"
t_status 'the end marker was deleted: text after the last gate line stays' 0 cmp "$S/want" "$S/out"
cat > "$S/unmarked" <<'OLD'
## Verification

The final gate ran these commands on 111111111111 before opening this draft:

- Passed: `test` — `./scripts/check`
- Skipped: `final_checks.contract` — The API contract (`./scripts/contract`) (advisory; prerequisite `./ready` failed (exit 1))

Left to Manual QA: these final checks did not pass on this revision.

- `final_checks.contract` — The API contract
OLD
{ cat "$S/before" "$S/unmarked"; printf -- '- Verified: by me, on staging\n'; cat "$S/after"; } > "$S/in"
{ cat "$S/before" "$S/new.md"; printf -- '- Verified: by me, on staging\n'; cat "$S/after"; } > "$S/want"
expect 'a section written before the markers existed'

# --- the section's text ---------------------------------------------------------
t_contains 'names what verified a criterion' '- Verified: Totals are exported — by `test`: `TestTotals` (Tester)' "$(cat "$S/new.md")"
jq '.criteria = [{criterion: "Hidden <!-- text\n## Heading", unit: "api", state: "manual_qa", reason: "needs\na browser"},
  {criterion: "Old one", state: "not_recorded"}]' "$S/record.json" > "$S/odd.json"
odd="$(ruby --disable-gems "$S/section.rb" "$lib" "$S/odd.json")"
t_contains 'a criterion stays one line and cannot open a comment' '- Left to Manual QA: Hidden &lt;!-- text ## Heading (unit `api`) — needs a browser' "$odd"
t_contains 'an unmapped criterion says so' '- Not recorded: Old one' "$odd"

# --- one result per criterion ---------------------------------------------------
jq -n '{
  planned: ["Mapped", "Failed at the gate", "Skipped final check", "Final check passed", "Reserved", "Nothing runnable", "Old receipt",
    "No receipt", "Only in the receipt", "Failed in the receipt", "Not met"] | map({unit: "api", criterion: .}),
  commands: [{name: "test", result: "passed", exit_code: 0}, {name: "lint", result: "failed", exit_code: 2},
    {name: "final_checks.database", result: "passed", exit_code: 0}, {name: "final_checks.contract", result: "skipped", reason: "no runtime"}],
  receipts: [
    {role: "backend", unit: "api", receipt: {commands: [{name: "test", exit_code: 0}, {name: "lint", exit_code: 0}, {name: "surface_commands.api.test", exit_code: 0}, {name: "slow", exit_code: 3}],
      acceptance: [
        {criterion: "Mapped", met: true, evidence: "e", commands: ["test"]},
        {criterion: "Failed at the gate", met: true, evidence: "e", commands: ["test", "lint"]},
        {criterion: "Skipped final check", met: true, evidence: "e", commands: ["test", "final_checks.contract"]},
        {criterion: "Reserved", met: true, evidence: "e", commands: ["test"]},
        {criterion: "Nothing runnable", met: true, evidence: "docs/x.md:3", commands: []},
        {criterion: "Old receipt", met: true, evidence: "TestOld"},
        {criterion: "Only in the receipt", met: true, evidence: "e", commands: ["surface_commands.api.test"], test_ids: ["TestApi"]},
        {criterion: "Failed in the receipt", met: true, evidence: "e", commands: ["slow"]},
        {criterion: "Not met", met: false, evidence: "e", commands: ["test"]}]}},
    {role: "tester", unit: "api", receipt: {commands: [{name: "test", exit_code: 0}],
      acceptance: [{criterion: "Mapped ", test_ids: ["TestMapped"], result: "pass", evidence: "e", commands: ["test"]}],
      manual_qa: [{criterion: "Reserved", reason: "needs a browser"}, {criterion: "Final check passed", reason: "needs a database", final_checks: ["final_checks.database"]}]}}]}' > "$S/criteria.json"
out="$(ruby --disable-gems "$S/criteria.rb" "$lib" "$S/criteria.json")"
of() { jq -r --arg c "$1" '.[] | select(.criterion == $c) | "\(.state)|\(.reason // ((.verified_by // []) | map("\(.role):\(.command):\((.tests // []) | join(","))") | join(" ")))"' <<< "$out"; }
t_eq 'one entry per criterion, in design order' 11 "$(jq length <<< "$out")"
t_eq 'every role that verified it' 'verified|backend:test: tester:test:TestMapped' "$(of Mapped)"
t_eq 'a command that failed at the final gate verifies nothing' 'manual_qa|lint failed (exit 2)' "$(of 'Failed at the gate')"
t_eq 'nor does a skipped final check' 'manual_qa|final_checks.contract was skipped: no runtime' "$(of 'Skipped final check')"
t_eq 'a final check that passed does' 'verified|tester:final_checks.database:' "$(of 'Final check passed')"
t_eq 'the Tester'"'"'s reservation wins over a Hand'"'"'s claim' 'manual_qa|needs a browser' "$(of Reserved)"
t_eq 'no command covers it' 'manual_qa|no test or command covers it; Backend reported: docs/x.md:3' "$(of 'Nothing runnable')"
t_eq 'a receipt without the mapping' 'not_recorded|' "$(of 'Old receipt')"
t_eq 'no receipt at all' 'not_recorded|' "$(of 'No receipt')"
t_eq 'a command the final gate did not run counts as reported' 'verified|backend:surface_commands.api.test:TestApi' "$(of 'Only in the receipt')"
t_eq 'and not when it was reported failed' 'manual_qa|slow failed (exit 3)' "$(of 'Failed in the receipt')"
t_eq 'a criterion reported as not met' 'manual_qa|Backend reported it as not met' "$(of 'Not met')"
t_done
