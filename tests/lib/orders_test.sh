# Contract: lib/orders.sh — the review order format (docs/orders.md).
#   - the shipped examples and the syntax fixture are valid, and read back
#     with every default filled in;
#   - the examples in docs/orders.md are the fixture files, word for word;
#   - each rule refuses a bad value with a message naming file, line and key;
#   - syntax outside the TOML subset is refused, never guessed at;
#   - exit 1 is invalid, exit 2 is cannot run;
#   - a directory may not hold two orders for one repository;
#   - when gc is installed, gc reads the same files the same way.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/orders.sh"

t_scratch
S="$T_SCRATCH"
FX="$T_ROOT/tests/fixtures/orders"
SF="$FX/review-github-acme-storefront.toml"
BL="$FX/review-gitlab-acme-billing.toml"
SX="$FX/syntax/review-gitlab-acme-tools-syntax.toml"

# --- the fixtures are valid -----------------------------------------------------
t_status "storefront example" 0 bf_order_validate "$SF"
t_status "billing example" 0 bf_order_validate "$BL"
t_status "every syntax form" 0 bf_order_validate "$SX"
t_status "several files at once" 0 bf_order_validate "$SF" "$BL" "$SX"
t_status "the fixtures directory" 0 bf_order_validate_dir "$FX"

# --- normalized JSON ----------------------------------------------------------
json() { bf_order_json "$1" | jq -cS "${2:-.}"; }

t_eq "billing: defaults filled in" \
  "$(jq -cS . <<EOF
{"name":"review-gitlab-acme-billing","file":"$BL",
 "description":"Code Review: review new merge requests of acme/billing (GitLab)",
 "enabled":false,"interval":"15m","interval_seconds":900,"timeout":"",
 "forge":"gitlab","host":"gitlab.com","repository":"acme/billing",
 "mode":"report","rig":"","reviewed_label":"ai-reviewed",
 "filters":{"authors":["dana-dev","erik-dev"],"labels_include":["ready-for-review"],"labels_exclude":[],
            "target_branches":["develop"],"paths":[],"skip_drafts":true,"max_changed_lines":0},
 "caps":{"max_reviews_per_sweep":3,"max_parallel_reviews":1,"max_inline_comments":5,"pause_after_failures":3}}
EOF
)" "$(json "$BL")"

t_eq "storefront: GitHub host default" '"github.com"' "$(json "$SF" .host)"
t_eq "storefront: enabled" 'true' "$(json "$SF" .enabled)"
t_eq "storefront: filters as written" \
  '{"authors":[],"labels_exclude":["no-ai-review","dependencies"],"labels_include":[],"max_changed_lines":1500,"paths":["src/*","web/*"],"skip_drafts":true,"target_branches":["main","release/*"]}' \
  "$(json "$SF" .filters)"

# Every TOML form the subset allows, read exactly.
t_eq "literal string kept verbatim" '"Code Review: \"quoted\" \\no escape in a literal string"' "$(json "$SX" .description)"
t_eq "\\u escape decoded" '"bot: reviewed ✓"' "$(json "$SX" .reviewed_label)"
t_eq "multi-line list with comments and a trailing comma" '["renovate[bot]","dana.dev","erik_dev"]' "$(json "$SX" .filters.authors)"
t_eq "globs kept as written" '["src/*.go","docs/**","web/app/[a-z]?.ts"]' "$(json "$SX" .filters.paths)"
t_eq "hours and minutes" '5400' "$(json "$SX" .interval_seconds)"
t_eq "explicit host with port" '"git.example.com:8443"' "$(json "$SX" .host)"
t_eq "subgroups on GitLab" '"acme/platform/tools"' "$(json "$SX" .repository)"
t_eq "zero caps allowed where 0 means none" '{"max_inline_comments":0,"max_parallel_reviews":10,"max_reviews_per_sweep":50,"pause_after_failures":0}' "$(json "$SX" .caps)"
t_eq "CRLF read" '"post"' "$(json "$SX" .mode)"

# The smallest valid order: everything else is a default.
mkdir -p "$S/min"
MIN="$S/min/review-github-example-org-widgets.toml"
cat > "$MIN" <<'EOF'
[order]
trigger = "cooldown"
interval = "5m"
exec = "gc bulletfarm review-sweep review-github-example-org-widgets"

[review]
forge = "github"
repository = "example-org/widgets"
EOF
t_status "minimal order" 0 bf_order_validate "$MIN"
t_eq "minimal: defaults" \
  '{"caps":{"max_inline_comments":5,"max_parallel_reviews":2,"max_reviews_per_sweep":5,"pause_after_failures":3},"description":"","enabled":true,"filters":{"authors":[],"labels_exclude":[],"labels_include":[],"max_changed_lines":0,"paths":[],"skip_drafts":true,"target_branches":[]},"mode":"report","reviewed_label":"ai-reviewed","rig":"","timeout":""}' \
  "$(json "$MIN" 'del(.name, .file, .forge, .repository, .host, .interval, .interval_seconds)')"
mkdir -p "$S/own"
printf '%s\n' '[review.caps]' 'max_inline_comments = 20' | cat "$MIN" - > "$S/own/${MIN##*/}"
t_eq "an order that sets its own inline limit keeps it" 20 "$(json "$S/own/${MIN##*/}" .caps.max_inline_comments)"
t_eq "exec line helper" "gc bulletfarm review-sweep review-x" "$(bf_order_exec review-x)"
t_eq "order name from the file" "review-github-acme-storefront" "$(bf_order_name "$SF")"

# --- the docs show the fixtures -----------------------------------------------
# docs/orders.md marks each example with <!-- example: FILE --> before its block.
doc_example() {
  awk -v want="<!-- example: $1 -->" '
    $0 == want { found = 1; next }
    found && /^```toml$/ { inblock = 1; next }
    inblock && /^```$/ { exit }
    inblock { print }' "$T_ROOT/docs/orders.md"
}
for f in review-github-acme-storefront.toml review-gitlab-acme-billing.toml; do
  t_eq "docs/orders.md shows $f as it is" "$(cat "$FX/$f")" "$(doc_example "$f")"
done
t_contains "docs name the sweep verb" "gc bulletfarm $BF_ORDER_SWEEP_VERB <name>" "$(cat "$T_ROOT/docs/orders.md")"

# --- rules: one bad value at a time --------------------------------------------
# bad NAME SED_EXPR NEEDLE — the storefront example with one change must be
# refused (exit 1) with NEEDLE in the message.
n=0
bad() {
  local name="$1" expr="$2" needle="$3" dir
  n=$((n + 1))
  dir="$S/bad/$n"
  mkdir -p "$dir"
  sed "$expr" "$SF" > "$dir/review-github-acme-storefront.toml"
  t_status "refuses $name" 1 bf_order_validate "$dir/review-github-acme-storefront.toml"
  t_contains "says why: $name" "$needle" "$T_OUT"
}

bad "a cron trigger" 's/^trigger = .*/trigger = "cron"/' ':6: [order] trigger must be "cooldown"'
bad "no trigger" '/^trigger = /d' '[order] trigger is required'
bad "no interval" '/^interval = /d' '[order] interval is required'
bad "an interval below 1m" 's/^interval = .*/interval = "30s"/' '[order] interval must be between 1m and 24h, got "30s"'
bad "an interval above 24h" 's/^interval = .*/interval = "25h"/' '[order] interval must be between 1m and 24h'
bad "an interval without a unit" 's/^interval = .*/interval = "300"/' '[order] interval must be a duration like'
bad "an interval with a fraction" 's/^interval = .*/interval = "1.5h"/' '[order] interval must be a duration like'
bad "units out of order" 's/^interval = .*/interval = "5m1h"/' '[order] interval must be a duration like'
bad "an interval as a number" 's/^interval = .*/interval = 300/' '[order] interval must be a "string"'
bad "a bad timeout" '/^interval = /a\
timeout = "2 hours"' '[order] timeout must be a duration like'
bad "a timeout above 1h" '/^interval = /a\
timeout = "2h"' '[order] timeout must be between 10s and 1h'
bad "exec of another order" 's/^exec = .*/exec = "gc bulletfarm review-sweep review-other"/' \
  '[order] exec must be "gc bulletfarm review-sweep review-github-acme-storefront"'
bad "a formula order" 's/^exec = .*/formula = "mol-review"/' '[order] formula: unknown key; [order] takes description, trigger, interval, exec, enabled, timeout'
bad "a pool" '/^exec = /a\
pool = "worker"' '[order] pool: unknown key'
bad "gc env" '/^enabled = /a\
[order.env]\
A = "b"' 'unknown table [order.env]'
bad "enabled as a string" 's/^enabled = .*/enabled = "yes"/' '[order] enabled must be true or false'
bad "no [review]" '/^\[review\]$/,$d' '[review] is missing'
bad "no forge" '/^forge = /d' '[review] forge is required'
bad "no repository" '/^repository = /d' '[review] repository is required'
bad "an unknown forge" 's/^forge = .*/forge = "bitbucket"/' '[review] forge must be "github" or "gitlab", got "bitbucket"'
bad "a repository URL" 's|^repository = .*|repository = "https://github.com/acme/storefront"|' '[review] repository must be owner/name'
bad "a .git suffix" 's|^repository = .*|repository = "acme/storefront.git"|' 'without .git'
bad "no owner" 's|^repository = .*|repository = "storefront"|' '[review] repository must be owner/name'
bad "a dot-dot part" 's|^repository = .*|repository = "acme/.."|' '[review] repository must be owner/name'
bad "subgroups on GitHub" 's|^repository = .*|repository = "acme/web/storefront"|' '[review] repository on GitHub is owner/name'
bad "a host URL" '/^forge = /a\
host = "https://ghe.example.com/api"' 'host is a host name, not a URL: write "ghe.example.com"'
bad "a bad host" '/^forge = /a\
host = "ghe example"' '[review] host must be a host name'
bad "an unknown mode" 's/^mode = .*/mode = "comment"/' '[review] mode must be "post"'
bad "a bad rig name" '/^mode = /a\
rig = "my rig"' '[review] rig must be a rig name'
bad "a label with a comma" '/^mode = /a\
reviewed_label = "ai,reviewed"' '[review] reviewed_label must be 1 to 50 characters'
bad "an empty label" '/^mode = /a\
reviewed_label = ""' '[review] reviewed_label must be 1 to 50 characters'
bad "an unknown review key" '/^mode = /a\
post = true' '[review] post: unknown key; [review] takes forge, repository, host, mode, rig, reviewed_label'
bad "an author with a space" 's/^authors = .*/authors = ["alice dev"]/' '[review.filters] authors: "alice dev" is not a user name'
bad "an author twice" 's/^authors = .*/authors = ["alice", "Alice"]/' '[review.filters] authors: "alice" is listed twice'
bad "an empty entry" 's/^authors = .*/authors = [""]/' '[review.filters] authors: entries must not be empty'
bad "a padded entry" 's/^target_branches = .*/target_branches = [" main"]/' 'entries must not be empty or start or end with a space'
bad "a label with a comma" 's/^labels_exclude = .*/labels_exclude = ["a,b"]/' '[review.filters] labels_exclude: "a,b" contains a comma'
bad "a label included and excluded" 's/^labels_include = .*/labels_include = ["Dependencies"]/' '[review.filters] label "dependencies" is both included and excluded'
bad "a branch with a space" 's/^target_branches = .*/target_branches = ["release x"]/' '[review.filters] target_branches: "release x" contains a space'
bad "an absolute path glob" 's|^paths = .*|paths = ["/src/*"]|' '[review.filters] paths: "/src/*" must be relative'
bad "a ./ path glob" 's|^paths = .*|paths = ["./src/*"]|' '[review.filters] paths: "./src/*" must be relative'
bad "a list as a string" 's/^paths = .*/paths = "src\/*"/' '[review.filters] paths must be a list of "strings"'
bad "skip_drafts as a number" 's/^skip_drafts = .*/skip_drafts = 1/' '[review.filters] skip_drafts must be true or false'
bad "negative max_changed_lines" 's/^max_changed_lines = .*/max_changed_lines = -1/' '[review.filters] max_changed_lines must be between 0 and 1000000, got -1'
bad "an unknown filter" '/^skip_drafts = /a\
exclude_authors = ["bot"]' '[review.filters] exclude_authors: unknown key'
bad "zero reviews per sweep" 's/^max_reviews_per_sweep = .*/max_reviews_per_sweep = 0/' '[review.caps] max_reviews_per_sweep must be between 1 and 50, got 0'
bad "too many parallel reviews" 's/^max_parallel_reviews = .*/max_parallel_reviews = 11/' '[review.caps] max_parallel_reviews must be between 1 and 10, got 11'
bad "too many inline comments" 's/^max_inline_comments = .*/max_inline_comments = 101/' '[review.caps] max_inline_comments must be between 0 and 100'
bad "a cap as a string" 's/^pause_after_failures = .*/pause_after_failures = "3"/' '[review.caps] pause_after_failures must be a whole number'
bad "an unknown table" '$a\
[review.budget]\
tokens = 1' 'unknown table [review.budget]'
bad "a key outside any table" '1i\
forge = "github"' ':1: forge is outside any table'

# Every problem is reported in one pass, in line order.
mkdir -p "$S/many"
sed -e 's/^interval = .*/interval = "1s"/' -e 's/^forge = .*/forge = "x"/' -e 's/^max_parallel_reviews = .*/max_parallel_reviews = 0/' \
  "$SF" > "$S/many/review-github-acme-storefront.toml"
t_status "several problems" 1 bf_order_validate "$S/many/review-github-acme-storefront.toml"
t_eq "one line per problem, in line order" "7 12 27" \
  "$(printf '%s\n' "$T_OUT" | sed -n 's/^[^:]*:\([0-9]*\):.*/\1/p' | tr '\n' ' ' | sed 's/ $//')"

# --- file names -------------------------------------------------------------------
name_bad() {
  local file="$1" needle="$2"
  mkdir -p "$(dirname "$file")"
  cp -f "$SF" "$file"
  t_status "refuses the file name $(basename "$file")" 1 bf_order_validate "$file"
  t_contains "says why: $(basename "$file")" "$needle" "$T_OUT"
}
name_bad "$S/names/storefront.toml" 'a review order file is named review-<name>.toml'
name_bad "$S/names/review-Acme.toml" 'must be review- then lowercase letters'
name_bad "$S/names/review-acme-.toml" 'not ending in -'
name_bad "$S/names/review-acme.order.toml" 'must be review- then lowercase letters'
name_bad "$S/names/review-acme.yaml" 'an order file name ends in .toml'
A57="$(printf 'a%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57)"
name_bad "$S/names/review-${A57}a.toml" 'at most 64 characters'
mkdir -p "$S/names/ok"
sed "s/review-sweep review-github-acme-storefront/review-sweep review-$A57/" "$SF" > "$S/names/ok/review-$A57.toml"
t_status "a name of exactly 64 characters" 0 bf_order_validate "$S/names/ok/review-$A57.toml"

# --- syntax outside the subset ----------------------------------------------------
# syn NAME CONTENT NEEDLE — a file holding CONTENT is refused at the line in NEEDLE.
syn() {
  local name="$1" content="$2" needle="$3"
  n=$((n + 1))
  mkdir -p "$S/syn/$n"
  printf '%s\n' "$content" > "$S/syn/$n/review-x.toml"
  t_status "syntax: refuses $name" 1 bf_order_validate "$S/syn/$n/review-x.toml"
  t_contains "syntax: says why: $name" "$needle" "$T_OUT"
}
syn "an unquoted string" '[review]
forge = github' ':2: unquoted text github: strings need quotes, e.g. "github"'
syn "an unclosed string" 'x = "abc' ':1: string is never closed'
syn "an unclosed literal" "x = 'abc" ':1: string is never closed'
syn "a bad escape" 'x = "a\qb"' ':1: bad escape \q'
syn "a \\U escape" 'x = "\U0001F600"' ':1: \U escapes are not supported'
syn "a surrogate \\u escape" 'x = "\uD800"' ':1: bad \u escape'
syn "a short \\u escape" 'x = "\u12"' ':1: bad \u escape'
syn "a multi-line string" 'x = """a"""' ':1: multi-line strings'
syn "a multi-line literal" "x = '''a'''" ':1: multi-line strings'
syn "a dotted key" 'review.forge = "github"' ':1: dotted keys are not used'
syn "a quoted key" '"forge" = "github"' ':1: quoted keys are not used'
syn "a float" 'x = 1.5' ':1: unsupported value 1.5'
syn "a leading zero" 'x = 007' ':1: unsupported value 007'
syn "an underscore number" 'x = 1_000' ':1: unsupported value 1_000'
syn "a date" 'x = 2026-12-04' ':1: unsupported value 2026-12-04'
syn "an inline table" 'x = { a = 1 }' ':1: inline tables'
syn "a list of numbers" 'x = [1, 2]' ':1: arrays in review orders hold strings only'
syn "a nested list" 'x = [["a"]]' ':1: nested arrays'
syn "a list without commas" 'x = ["a" "b"]' ':1: expected , or ] in the array'
syn "an unclosed list" 'x = ["a",
"b"' ':1: array is never closed'
syn "an array of tables" '[[order]]' ':1: arrays of tables'
syn "a bad header" '[order' ':1: bad table header'
syn "a header with spaces inside" '[review . filters]' ':1: bad table header'
syn "text after a value" 'x = "a" b' ':1: unexpected text after the value: b'
syn "a missing value" 'x =' ':1: missing value after ='
syn "a missing =" 'x "a"' ':1: expected = after x'
syn "a key set twice" '[order]
x = "a"
x = "b"' ':3: x is set twice in [order] (first on line 2)'
syn "a table twice" '[order]
[review]
[order]' ':3: table [order] appears twice (first on line 1)'
syn "a table that is a key" 'x = "a"
[x]' ':2: [x] is already a key (line 1)'
syn "a control character" "$(printf 'x = "a\001b"')" ':1: control character in a string'
syn "an empty file" '' '[order] is missing'

# --- exit 2: cannot run -----------------------------------------------------------
t_status "no file given" 2 bf_order_validate
t_status "a missing file" 2 bf_order_validate "$S/nope/review-x.toml"
t_contains "says it is missing" "no such order file" "$T_OUT"
t_status "a directory" 2 bf_order_validate "$FX"
t_contains "says it is a directory" "is a directory" "$T_OUT"
t_status "the worst code wins" 2 bf_order_validate "$SF" "$S/many/review-github-acme-storefront.toml" "$S/nope/review-x.toml"
mkdir -p "$S/nojq"
nojq() { PATH="$S/nojq" bf_order_validate "$@"; }
t_status "no jq" 2 nojq "$SF"
t_contains "says jq is missing" "jq not found" "$T_OUT"

# --- a directory of orders ---------------------------------------------------------
mkdir -p "$S/dir"
cp -f "$SF" "$BL" "$S/dir/"
printf 'this is not toml [\n' > "$S/dir/someone-elses-order.toml"
printf 'notes\n' > "$S/dir/README"
t_status "other files are not ours" 0 bf_order_validate_dir "$S/dir"

# The same repository again, spelled differently and with the default host
# written out, under another name.
sed -e 's/review-github-acme-storefront/review-github-acme-storefront-2/' \
    -e 's|^repository = .*|repository = "ACME/Storefront"|' \
    -e '/^forge = /a\
host = "github.com"' "$SF" > "$S/dir/review-github-acme-storefront-2.toml"
t_status "the new file alone is valid" 0 bf_order_validate "$S/dir/review-github-acme-storefront-2.toml"
t_status "one repository, two orders" 1 bf_order_validate_dir "$S/dir"
t_contains "names the repository" "github github.com/acme/storefront is watched by more than one order" "$T_OUT"
t_contains "names both files" "review-github-acme-storefront-2.toml" "$T_OUT"
rm -f "$S/dir/review-github-acme-storefront-2.toml"

# The same repository on another host is another repository.
sed -e 's/review-github-acme-storefront/review-github-acme-storefront-ghe/' \
    -e '/^forge = /a\
host = "ghe.example.com"' "$SF" > "$S/dir/review-github-acme-storefront-ghe.toml"
t_status "same repository, other host" 0 bf_order_validate_dir "$S/dir"

cp -f "$S/many/review-github-acme-storefront.toml" "$S/dir/review-github-acme-storefront.toml"
t_status "one invalid order fails the directory" 1 bf_order_validate_dir "$S/dir"
t_status "no orders directory yet" 0 bf_order_validate_dir "$S/none"
t_status "a file is not a directory" 2 bf_order_validate_dir "$SF"
t_status "no directory given" 2 bf_order_validate_dir

# --- as a command ------------------------------------------------------------------
CMD="$T_ROOT/lib/orders.sh"
t_status "command: validate" 0 "$BASH" "$CMD" validate "$SF" "$BL"
t_contains "command: says valid" "$SF: valid" "$T_OUT"
t_status "command: invalid" 1 "$BASH" "$CMD" validate "$S/many/review-github-acme-storefront.toml"
t_status "command: json" 0 "$BASH" "$CMD" json "$BL"
t_eq "command: json is the same" "$(json "$BL")" "$(printf '%s' "$T_OUT" | jq -cS .)"
t_status "command: validate-dir" 0 "$BASH" "$CMD" validate-dir "$FX"
t_status "command: no operation" 2 "$BASH" "$CMD"
t_status "command: unknown operation" 2 "$BASH" "$CMD" frobnicate
t_status "command: validate without files" 2 "$BASH" "$CMD" validate

# --- gc reads the same files the same way ---------------------------------------------
# A render-only city with the fixtures in its orders/, all switched on (gc
# leaves disabled orders out of its list). Skipped when gc is not installed.
if command -v gc >/dev/null 2>&1 && [ "${BF_TEST_GC:-1}" != 0 ]; then
  mkdir -p "$S/rig"
  git -C "$S/rig" init -q
  t_status "render a city" 0 "$BASH" "$T_ROOT/city/create.sh" --render-only --city "$S/city" --rig-name demo --rig-path "$S/rig"
  O="$S/city/orders"
  mkdir -p "$O"
  for f in "$SF" "$BL" "$SX"; do
    sed 's/^enabled = false/enabled = true/' "$f" > "$O/$(basename "$f")"
  done
  t_status "our check passes on the city" 0 bf_order_validate_dir "$O"
  gc_list="$(gc order list --json --city "$S/city" 2>/dev/null)"
  for f in "$O"/review-*.toml; do
    name="$(bf_order_name "$f")"
    ours="$(bf_order_json "$f" | jq -cS '{name, description, interval, exec: ("gc bulletfarm review-sweep " + .name), trigger: "cooldown", type: "exec"}')"
    theirs="$(printf '%s' "$gc_list" | jq -cS --arg n "$name" '.orders[] | select(.name == $n) | {name, description, interval, exec, trigger, type}')"
    t_eq "gc reads $name as we do" "$ours" "$theirs"
  done

  # The hazard docs/orders.md warns about: one file gc cannot parse hides them all.
  printf '[order]\ninterval = "5m\n' > "$O/broken.toml"
  t_eq "gc drops every order when one file does not parse" "0" \
    "$(gc order list --json --city "$S/city" 2>/dev/null | jq '[.orders[]? | select(.name | startswith("review-"))] | length' 2>/dev/null || echo 0)"
fi

t_done
