# Contract: a run collects tracked instructions and their imports from its worktree.
. "$(dirname "$0")/../helpers.sh"
t_scratch
rig="$T_SCRATCH/rig"
bundle="$T_SCRATCH/rules.json"
git init -q "$rig" || exit 1
cd "$rig" || exit 1
mkdir -p .github .claude/rules .codex .gemini .cursor/rules area/fallback docs
printf '%s\n' 'Use the contribution guide.' > .github/CONTRIBUTING.md
printf '%s\n' 'Lower-priority contribution guide.' > docs/CONTRIBUTING.md
printf '%s\n' 'Superseded instructions.' > AGENTS.md
printf '%s\n' 'Current root instructions.' > AGENTS.override.md
printf '%s\n' 'Nested instructions.' > area/AGENTS.md
printf '%s\n' 'Use @docs/first.md then continue.' > CLAUDE.md
printf '%s\n' 'First section.' '@second.md' > docs/first.md
printf '%s\n' 'Second section.' > docs/second.md
printf '%s\n' 'Private instructions.' > CLAUDE.local.md
printf '%s\n' 'Review the names.' > REVIEW.md
printf '%s\n' '---' 'paths:' '  - "*.md"' '---' 'Check spelling.' > .claude/rules/prose.md
printf '%s\n' '---' 'alwaysApply: false' 'description: Naming conventions' '---' 'Long naming rules.' > .cursor/rules/names.mdc
printf '%s\n' '---' 'alwaysApply: false' '---' 'Manual rule.' > .cursor/rules/manual.mdc
printf '%s\n' 'Excluded instructions.' > .claude/rules/excluded.md
printf '%s\n' '{"claudeMdExcludes":["**/excluded.md"]}' > .claude/settings.json
printf '%s\n' 'project_doc_fallback_filenames = ["FALLBACK.md"]' > .codex/config.toml
printf '%s\n' 'Fallback instructions.' > area/fallback/FALLBACK.md
printf '%s\n' '{"context":{"fileName":["CUSTOM.md","GEMINI.md"]}}' > .gemini/settings.json
printf '%s\n' 'Custom instructions.' > CUSTOM.md
printf '%s\n' 'read:' '  - docs/notes.md' > .aider.conf.yml
printf '%s\n' 'Additional notes.' > docs/notes.md
printf '%s\n' 'External instructions.' > "$T_SCRATCH/outside.md"
ln -s "$T_SCRATCH/outside.md" .claude/rules/outside.md
cat > GEMINI.md <<'RULE'
Examples in code stay literal: `@./docs/sample.md`.
Follow @./docs/loop.md and keep @./docs/missing.md for the reader.
RULE
printf '%s\n' 'Example body.' > docs/sample.md
printf '%s\n' 'Loop body.' '@../GEMINI.md' > docs/loop.md
git add . || exit 1
printf '%s\n' 'Untracked instructions.' > .claude/rules/untracked.md

/bin/bash "$T_ROOT/lib/rules.sh" "$rig" > "$bundle" || exit 1
check() { t_status "$1" 0 jq -e "$2" "$bundle"; }

check 'the chosen contribution guide comes first' '.[0].source == ".github/CONTRIBUTING.md"'
check 'the override supersedes the default' 'any(.[]; .source == "AGENTS.override.md" and .scope == "always") and all(.[]; .source != "AGENTS.md")'
check 'nested rules stay scoped' 'any(.[]; .source == "area/AGENTS.md" and .scope == ["area/**"])'
check 'Claude imports expand in place with provenance' 'any(.[]; .source == "CLAUDE.md" and .imports == ["docs/first.md","docs/second.md"] and (.text | test("Use First section.\\s+Second section. then continue.")))'
check 'cyclic imports terminate and code spans stay literal' 'any(.[]; .source == "GEMINI.md" and .imports == ["docs/loop.md"] and (.text | contains("Loop body.")) and (.text | contains("@./docs/sample.md")) and (.text | contains("@./docs/missing.md")))'
check 'Claude globs are normalized' 'any(.[]; .source == ".claude/rules/prose.md" and .scope == ["**/*.md"] and .text == "Check spelling.")'
check 'description-only rule has an index entry' 'any(.[]; .activation == "description" and .description == "Naming conventions")'
check 'review instructions have a review audience' 'any(.[]; .source == "REVIEW.md" and .audience == "review")'
check 'committed settings add discovery paths' 'any(.[]; .harness == "aider" and .source == "docs/notes.md") and any(.[]; .harness == "gemini" and .source == "CUSTOM.md") and any(.[]; .harness == "codex" and .source == "area/fallback/FALLBACK.md")'
check 'omitted files contribute no instructions' 'all(.[]; .text | test("Lower-priority|Superseded|Private instructions|Manual rule|Excluded instructions|Untracked instructions|External instructions") | not)'
check 'records have ordered positions, hashes, and byte counts' 'to_entries | all(.[]; .key == .value.order and (.value.sha256 | test("^[0-9a-f]{64}$")) and .value.bytes == (.value.text | utf8bytelength))'
/bin/bash "$T_ROOT/lib/rules.sh" "$rig" > "$T_SCRATCH/again.json" || exit 1
t_status 'repeated collection is deterministic' 0 cmp "$bundle" "$T_SCRATCH/again.json"
t_done
