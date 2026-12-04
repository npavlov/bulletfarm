# A unit gets the rules for its own paths, including files it will create.
. "$(dirname "$0")/../helpers.sh"
t_scratch
cd "$T_SCRATCH" || exit 1
git init -q
mkdir -p app/deep docs .cursor/rules .github/instructions
echo base > AGENTS.md
echo nested > app/AGENTS.md
echo prose > docs/AGENTS.md
echo review > REVIEW.md
touch app/deep/part.rb
printf '%s\n' '---' 'globs: "**/*.{rb,yml}"' '---' shape > .cursor/rules/files.mdc
printf '%s\n' '---' 'applyTo: "**"' 'excludeAgent: "code-review"' '---' private > .github/instructions/work.instructions.md
git add .
. "$T_ROOT/lib/rules.sh"
sources() { bf_rules_select "$PWD" "$@" | jq -r '.[].source'; }
t_eq 'no assigned paths includes only global implementation instructions' \
  "$(printf '%s\n' AGENTS.md .github/instructions/work.instructions.md)" "$(sources implement)"
t_eq 'review excludes implementation-only rules' \
  "$(printf '%s\n' AGENTS.md REVIEW.md docs/AGENTS.md)" "$(sources review docs/new.txt)"
found="$(sources implement 'app/**')"
t_contains 'nested source through unit glob' app/AGENTS.md "$found"
t_contains 'rule glob intersects a tracked unit path' .cursor/rules/files.mdc "$found"
t_not_contains 'sibling stays out of unit' docs/AGENTS.md "$found"
new="$(sources implement area/future/config.yml)"
t_contains 'new file matches recursive brace rule' .cursor/rules/files.mdc "$new"
t_not_contains 'new file outside nested directory' app/AGENTS.md "$new"
t_status 'outside path refused' 1 bf_rules_select "$PWD" implement ../app
t_status 'unknown audience refused' 1 bf_rules_select "$PWD" all docs
t_done
