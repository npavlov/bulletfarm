# Contract: lib/local-paths.rb. What a gate writes to the forge names no place
# on this machine: the home, the city, the rig's checkout, worktrees and
# temporary directories become placeholders, wherever they stand in the text.
# The same text goes out on GitHub and GitLab, and the files it was made from
# keep the real one. Every path here is invented.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
unset BULLETFARM_CITY_DIR GC_CITY_PATH GC_CITY BF_RIG_DIR BULLETFARM_RIG_DIR GC_RIG_ROOT BF_WORKTREE_BASE BULLETFARM_WORKTREE_BASE
export HOME=/Users/sam.doe TMPDIR=/var/folders/ab/c1_d2/T/
city="$S/farm/cities/acme"
mkdir -p "$city/.gc" "$city/worktrees/widgets"
touch "$city/city.toml"
printf '[[rig]]\nname = "widgets"\npath = "/Volumes/Work Disk/widgets"\n[[rig]]\nname = "api"\npath = '"'/srv/code/api'"'\n[other]\npath = "/usr/bin"\n' > "$city/.gc/site.toml"
git config --file "$city/.gc/bulletfarm.conf" rig.api.worktreeBase /srv/trees
export GC_CITY_PATH="$city"
hide() { printf '%s' "$1" | ruby --disable-gems "$T_ROOT/lib/local-paths.rb" text; }
hidden() { t_eq "$1" "$3" "$(hide "$2")"; }

hidden 'home in a command' '/Users/sam.doe/bin/check.sh --all' '~/bin/check.sh --all'
hidden 'inside a longer command' 'CONFIG=/Users/sam.doe/c.toml run --out="/Users/sam.doe/o" -I/Users/sam.doe/inc && cd '"'/Users/sam.doe'"'; ls' \
  'CONFIG=~/c.toml run --out="~/o" -I~/inc && cd '"'~'"'; ls'
hidden 'at the end of a sentence' 'It lives in /Users/sam.doe. Then' 'It lives in ~. Then'
hidden 'in a URL' 'file:///Users/sam.doe/a http://127.0.0.1:5173/@fs/Users/sam.doe/b' 'file:~/a http://127.0.0.1:5173/@fs~/b'
hidden 'escaped' 'sed s/\/Users\/sam\.doe\/x/y/' 'sed s~\/x/y/'
hidden 'a harness scratch directory' '/private/tmp/agent-501/-Users-sam-doe-widgets/x' '{tmp}/agent-501/~-widgets/x'
hidden 'another account' '/Users/sam.doe2/x /Users/sam/x' '/Users/sam.doe2/x /Users/sam/x'
hidden 'the city' "cat $city/.gc/log" 'cat {city}/.gc/log'
hidden 'a run worktree' "$city/worktrees/widgets/demo-run/run/src/a.py:3" '{worktree}/src/a.py:3'
hidden 'a unit worktree' "($city/worktrees/widgets/demo-run/units/io)" '({worktree})'
hidden 'a configured worktree base' '/srv/trees/demo-run/run/a /srv/trees' '{worktree}/a {worktrees}'
hidden 'the checkout, quoted' '"/Volumes/Work Disk/widgets/a"' '"{repository}/a"'
hidden 'the checkout, shell-escaped' 'cat /Volumes/Work\ Disk/widgets/a' 'cat {repository}/a'
hidden 'every rig of the city' '/srv/code/api/a' '{repository}/a'
hidden 'temporary directories' '/var/folders/ab/c1_d2/T/x /private/var/folders/ab/c1_d2/T/y /tmp/z' '{tmp}/x {tmp}/y {tmp}/z'
hidden 'what is not local stays' 'src/tmp/a /usr/bin/env https://example.org/tmp/x /home/app/server /tmp' 'src/tmp/a /usr/bin/env https://example.org/tmp/x /home/app/server /tmp'
hidden 'characters beyond ASCII stay' 'é /Users/sam.doe/ü' 'é ~/ü'
t_eq 'a home of one component' '~/a /var/root/a' "$(HOME=/root hide '/root/a /var/root/a')"
t_eq 'a gate runs with HOME set to the city' '{city}/a' "$(unset GC_CITY_PATH; HOME="$city" hide "$city/a")"
t_eq 'the account that runs the gate, whatever HOME is' '~/x' "$(HOME="$city" hide "$(ruby --disable-gems -retc -e 'puts Etc.getpwuid.dir')/x")"

# --- A warning names the paths instead, whole and once (lib/profile-paths.rb).
paths() { ruby --disable-gems -r "$T_ROOT/lib/local-paths.rb" -e 'puts LocalPaths.find(ARGV[0], LocalPaths.places(ARGV[1], nil, nil))' "$1" "$city"; }
named() { t_eq "$1" "$3" "$(paths "$2" | paste -s -d '|' -)"; }
named 'a program' '/Users/sam.doe/tools/gen --all' '/Users/sam.doe/tools/gen'
named 'in a list, a flag and quotes' 'PATH=/Users/sam.doe/bin:/usr/bin gen --in="/srv/code/api/a" && /Users/sam.doe/bin/x; /Users/sam.doe/bin/x' \
  '/Users/sam.doe/bin|/Users/sam.doe/bin/x|/srv/code/api/a'
named 'the checkout, shell-escaped' 'cat /Volumes/Work\ Disk/widgets/a\ b' '/Volumes/Work\ Disk/widgets/a\ b'
named 'nothing of the project or the system' './scripts/check src/a.py > /dev/null && /usr/bin/env tool --out /tmp/x' ''

# --- Everything the interface writes, on both forges.
. "$T_ROOT/lib/forge.sh"
export TMPDIR="$S" BF_FAKE_DIR BF_FAKE_STATE="$S/state" BF_FAKE_SCENARIO=
mkdir -p "$S/bin"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$S/bin/gh"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$S/bin/glab"
PATH="$S/bin:$PATH"
printf 'Ran `/Users/sam.doe/bin/check %s/x`.\n' "$city" > "$S/body.md"
jq -n '{summary: {key: "s", body: "See /Users/sam.doe/notes"}, comments: [
  {path: "src/client/fetch.js", line: 15, side: "new", key: "a", body: "Fails in /Users/sam.doe/x; writes /tmp/session"},
  {path: "src/client/fetch.js", line: 40, side: "new", key: "b", body: "Outside the diff: /Users/sam.doe/y"}]}' > "$S/review.json"
cp -f "$S/review.json" "$S/review.before"
for forge in github gitlab; do
  repo=example-org/widgets; [ "$forge" = github ] || repo=example-group/tools/widgets
  BF_FAKE_DIR="$T_ROOT/tests/fixtures/forge/$forge"
  bf_forge_use "$forge" "$repo"
  rm -rf "$S/state"; mkdir -p "$S/state"
  t_status "[$forge] open a draft" 0 bf_forge_open_draft feature/retry-docs 'Fix /Users/sam.doe/x' "$S/body.md" main
  t_status "[$forge] post a review" 0 bf_forge_post_review 7 "$S/review.json"
  sent="$(cat "$S"/state/body.*.json)"
  t_not_contains "[$forge] nothing names the user" sam.doe "$sent"
  t_not_contains "[$forge] nor the city" "$city" "$sent"
  t_contains "[$forge] the draft says what ran" 'Ran `~/bin/check {city}/x`.' "$sent"
  t_contains "[$forge] so does its title" 'Fix ~/x' "$sent"
  t_contains "[$forge] a finding keeps the /tmp of the code it quotes" 'Fails in ~/x; writes /tmp/session' "$sent"
  t_contains "[$forge] an unanchored finding" 'Outside the diff: ~/y' "$sent"
  t_contains "[$forge] the summary" 'See ~/notes' "$sent"
done
t_status 'the local review keeps the real text' 0 cmp "$S/review.before" "$S/review.json"
t_done
