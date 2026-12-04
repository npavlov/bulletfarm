# Real Git indexes built from invented per-harness layouts, also combined
# into a mixed rig to exercise precedence, cross-tool deduplication and scope.
. "$(dirname "$0")/../helpers.sh"
t_scratch
fixture="$T_ROOT/tests/fixtures/rules/layouts.json"
load="$T_ROOT/lib/rules.sh"
materialize() {
  ruby -rjson -rfileutils -e '
    layouts = JSON.parse(File.read(ARGV.fetch(0)))
    root, family = ARGV[1..2]
    groups = family == "combined" ? layouts.values : [layouts.fetch(family)]
    groups.each do |files|
      files.each do |path, body|
        target = File.join(root, path)
        FileUtils.mkdir_p(File.dirname(target))
        File.write(target, body + "\n")
      end
    end
  ' "$fixture" "$1" "$2" || return 1
  git -C "$1" init -q && git -C "$1" add -f .
}
bundle="$T_SCRATCH/out.json"
for family in $(jq -r 'keys[]' "$fixture"); do
  rig="$T_SCRATCH/$family"
  materialize "$rig" "$family" || exit 1
  "$load" "$rig" > "$bundle" || exit 1
  t_status "standalone $family layout" 0 jq -e --arg h "$family" 'any(.[]; .harness == $h)' "$bundle"
done

rig="$T_SCRATCH/combined"
materialize "$rig" combined || exit 1
# A tracked alias of another tracked rule, plus aliases which cannot be read.
ln -s AGENTS.md "$rig/AGENT.md"
echo 'Untracked target contents.' > "$rig/untracked.txt"
mkdir -p "$rig/links"
ln -s ../untracked.txt "$rig/links/AGENTS.md" || exit 1
ln -s ../../outside.txt "$rig/links/CLAUDE.md" || exit 1
echo 'Outside target contents.' > "$T_SCRATCH/outside.txt"
git -C "$rig" add AGENT.md links || exit 1
"$load" "$rig" > "$bundle" || exit 1
check() { t_status "$1" 0 jq -e "$2" "$bundle"; }
check 'conflict keeps general instruction before local override' \
  '([.[] | select(.text == "Use long branch names.") | .order] | first) < ([.[] | select(.source == "module/AGENT.md") | .order] | first)'
check 'matching text and real file emitted once across harnesses' \
  '([.[] | select(.text == "Use long branch names.")] | length) == 1'
check 'ignored names and alias destinations stay out' \
  'all(.[]; .text | test("Outside target|Untracked target|Personal text|Excluded command policy|Ignored tool file|Superseded text|Second fallback|Secondary guide") | not)'
check 'code and comments have their Markdown meaning' \
  'any(.[]; .source == "CLAUDE.md" and .imports == ["notes/outer.md","notes/inner note.md"] and (.text | contains("Imported note.")) and (.text | contains("@notes/code.md")) and (.text | contains("<!-- keep example -->")) and (.text | contains("internal comment") | not))'
check 'Claude globs preserve brace alternatives and root anchor' \
  'any(.[]; .source == "module/.claude/rules/doc.md" and .scope == ["module/**/*.md","module/**/*.txt","module/README"])'
check 'Gemini settings and its default file coexist' \
  'any(.[]; .source == "GEMINI.md") and any(.[]; .source == "module/CONTEXT.md" and .scope == ["module/**"] and .imports == ["notes/context.md"])'
check 'Cursor bare glob read; model indexes omit body' \
  'any(.[]; .source == ".cursor/rules/typed.mdc" and .scope == ["*.code"]) and all(.[] | select(.activation == "description"); .text == "")'
check 'Copilot import and review-only file' \
  'any(.[]; .source == ".github/copilot-instructions.md" and .imports == ["notes/shared.md"]) and any(.[]; .source == ".github/instructions/nested/review.instructions.md" and .audience == "review")'
check 'Kiro import honors inclusive line bounds' \
  'any(.[]; .source == ".kiro/steering/context.md" and .text == "Lines Use second.\nUse third." and .imports == ["notes/range.md"])'
check 'manual, replaced and disabled rules stay out' \
  'all(.[]; .text | test("Replaced global text|Manual rule|Manual text|Replaced Junie rule|Replaced playbook|Disabled rule") | not)'
"$load" --select "$rig" implement module/src/new.code > "$bundle" || exit 1
check 'new path inside nested Windsurf root receives its own glob' \
  'any(.[]; .source == "module/.devin/rules/source.md") and all(.[]; .source != ".cursor/rules/typed.mdc")'
"$load" --select "$rig" implement other/src/new.code > "$bundle" || exit 1
check 'same glob outside nested Windsurf root is excluded' \
  'all(.[]; .source != "module/.devin/rules/source.md")'
t_done
