# Contract: lib/criteria.rb. A criterion the operator changed holds in its new
# text everywhere, its original stays recorded, and a receipt that reports the
# old text or leaves the changed criterion out is refused.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
changes='[{"original":"Read a value","changed":"Read two values","round":1,"at":"2026-01-02T03:04:05Z"},
  {"original":"Read two values","changed":"Read three values","round":3,"at":"2026-01-03T03:04:05Z"}]'
criteria() { ruby --disable-gems -e 'require ARGV[0]; meta = {Criteria::KEY => ARGV[1]}; changes = Criteria.changes(meta); print eval(ARGV[2])' "$T_ROOT/lib/criteria.rb" "$changes" "$1" 2>&1; }

t_eq 'a run without changes has none' 0 "$(criteria 'Criteria.changes({}).size')"
t_eq 'the original leads to the latest text' 'Read three values' "$(criteria 'Criteria.current(changes, "Read a value")')"
t_eq 'whatever its spacing' 'Read three values' "$(criteria 'Criteria.current(changes, " Read  a value ")')"
t_eq 'another criterion stays' 'Write a value' "$(criteria 'Criteria.current(changes, "Write a value")')"
t_eq 'one changed criterion reads one way' 'Read three values' "$(criteria 'Criteria.changed_texts(changes).join("|")')"
t_eq 'a round has its own pairs' 'Read two values>Read three values' "$(criteria 'Criteria.pairs(meta, "3").map { |p| p.join(">") }.join("|")')"

report() { criteria "Criteria.problem(changes, {'acceptance' => [{'criterion' => '$1'}]}).to_s"; }
t_eq 'the new text is accepted' '' "$(report 'Read three values')"
t_contains 'the old one is refused with the new one' 'verify and report it as "Read three values"' "$(report 'Read a value')"
t_contains 'a missing one is named' 'does not report the changed criterion "Read three values"' "$(report 'Write a value')"
# In a variable: bash 3.2 expands braces inside nested quotes.
both='Criteria.without_replaced(changes, {"acceptance" => [{"criterion" => "Read a value"}, {"criterion" => "Write a value"}]})["acceptance"].map { |a| a["criterion"] }.join("|")'
t_eq 'evidence of the old text is dropped' 'Write a value' "$(criteria "$both")"

known="[{'criterion' => 'Read a value', 'unit' => 'io'}, {'criterion' => 'Show it', 'unit' => 'view'}]"
check() { criteria "begin; Criteria.check([$1], $known, $2).inspect; rescue RuntimeError => e; e.message; end"; }
t_eq 'a known criterion takes the recorded spelling' '[["Read a value", "Read both"]]' "$(check "['Read  a value', ' Read both ']" '[]')"
t_contains 'a unit that is not selected keeps its criteria' 'belongs to unit view, which this rework does not select' "$(check "['Show it', 'Show both']" "['io']")"
t_contains 'two criteria never read the same' 'another acceptance criterion already reads' "$(check "['Show it', 'Read a value']" '[]')"
t_contains 'one change per criterion' 'changed twice' "$(check "['Show it', 'A'], ['Show it', 'B']" '[]')"

file="$(criteria 'Criteria.render(changes)')"
t_contains 'the file has each original' '> Read a value' "$file"
t_contains 'and each new text' '> Read three values' "$file"
t_contains 'with the rework that changed it' 'rework 3 (2026-01-03T03:04:05Z)' "$file"
t_done
