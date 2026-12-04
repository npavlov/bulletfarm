# Contract: tools/identity-scan.sh — fails on denylisted strings (from
# BF_FORBIDDEN or a gitignored .identity-denylist) and on secret-shaped text,
# in tracked files, commit messages and commit identities; never prints the
# matched text in CI; passes with a note when no list is configured.
# Every secret below is assembled at run time, so this file trips no scanner.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH"
SCAN="$T_ROOT/tools/identity-scan.sh"
R="$S/repo"

mkdir -p "$R"
git -C "$R" init -q
g() { git -C "$R" -c user.name=Tester -c user.email=tester@example.com -c commit.gpgsign=false "$@"; }
commit() { g add -A && g commit -q -m "$1"; }
# scan [VAR=value...] -- [ARGS...] — run in the repo, outside CI unless asked.
scan() {
  local envs=""
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs="$envs $1"; shift; done
  [ $# -gt 0 ] && shift
  # shellcheck disable=SC2086
  (cd "$R" && env -u CI -u GITHUB_ACTIONS -u BF_FORBIDDEN -u BF_FORBIDDEN_FILE $envs "$BASH" "$SCAN" "$@")
}

printf 'A widget shop.\nContact: ops@example.com, git@example.org:shop/widget.git\n' > "$R/README.md"
printf '.identity-denylist\n' > "$R/.gitignore"
commit "Start the widget shop"

# Clean, no list: passes and says only the generic checks ran.
t_status "clean tree" 0 scan --
t_contains "notes the missing list" "only the generic checks ran" "$T_OUT"
t_status "clean in GitHub Actions" 0 scan GITHUB_ACTIONS=true --
t_contains "notice annotation" "::notice title=identity-scan::" "$T_OUT"

# A denylisted name in a file, from BF_FORBIDDEN.
printf 'Built for Globex Widgets.\n' > "$R/NOTES.md"
commit "Add notes"
t_status "denylist hit" 1 scan BF_FORBIDDEN=globex --
t_contains "names file and line" "NOTES.md:1" "$T_OUT"
t_contains "names the entry, not the word" "denylist BF_FORBIDDEN #1" "$T_OUT"
t_contains "shows the line locally" "Built for Globex" "$T_OUT"
t_status "denylist hit in CI" 1 scan CI=true BF_FORBIDDEN=globex --
t_not_contains "CI log has no matched text" "Globex" "$T_OUT"
t_status "masked in GitHub Actions" 1 scan GITHUB_ACTIONS=true BF_FORBIDDEN=globex --
t_contains "mask command" "::add-mask::globex" "$T_OUT"
t_contains "error annotation" "::error file=NOTES.md,line=1::" "$T_OUT"
t_not_contains "annotation has no matched text" "Globex" "$(printf '%s\n' "$T_OUT" | grep -v '^::add-mask::')"

# The gitignored file; comments, blanks and regex entries.
printf '# names\n\n  initech  \nre:glo+bex w\n' > "$R/.identity-denylist"
t_status "denylist file" 1 scan --
t_contains "regex entry" "denylist .identity-denylist #2" "$T_OUT"
t_not_contains "blank and comment lines are not entries" ".identity-denylist #3" "$T_OUT"
t_status "explicit list file" 1 scan BF_FORBIDDEN_FILE="$R/.identity-denylist" --
t_status "missing list file" 2 scan BF_FORBIDDEN_FILE="$S/none" --
g add -f .identity-denylist
t_status "tracked list refused" 2 scan --
t_contains "says why" "must never be committed" "$T_OUT"
g rm -q --cached .identity-denylist
rm -f "$R/.identity-denylist" "$R/NOTES.md"
commit "Drop notes"

# Generic checks, always on.
pk="-----BEGIN OPENSSH PRIV""ATE KEY-----"
gh="gh""p_$(printf '%036d' 7)"
aws="AKI""A$(printf '%016d' 7)"
mail="jane.doe@""mailhost.net"
for pair in "key.txt:$pk" "gh.txt:token = $gh" "aws.txt:id=$aws" "mail.txt:write to $mail"; do
  printf '%s\n' "${pair#*:}" > "$R/${pair%%:*}"
done
commit "Add secrets"
t_status "generic hits" 1 scan --
t_contains "private key" "key.txt:1  [private-key]" "$T_OUT"
t_contains "github token" "gh.txt:1  [github-token]" "$T_OUT"
t_contains "aws key" "aws.txt:1  [aws-access-key]" "$T_OUT"
t_contains "email" "mail.txt:1  [email]" "$T_OUT"
t_not_contains "example address allowed" "README.md" "$T_OUT"
t_contains "four findings" "4 finding(s)" "$T_OUT"
t_status "redacted" 1 scan -- --redact
t_not_contains "no token printed" "$gh" "$T_OUT"

# --tree scans a revision, not the working tree.
rm -f "$R"/key.txt "$R"/gh.txt "$R"/aws.txt "$R"/mail.txt
t_status "working tree is clean" 0 scan -- --no-messages
t_status "HEAD still has them" 1 scan -- --no-messages --tree HEAD
t_contains "path without the revision" "key.txt:1  [private-key]" "$T_OUT"
commit "Remove secrets"
base="$(g rev-parse HEAD)"

# Commit messages and identities, in a range.
printf 'x\n' > "$R/a.txt"; commit "Port the Initech exporter"
printf 'y\n' > "$R/b.txt"; g add -A
g -c user.email=dev@initech.example commit -q -m "Tidy"
printf 'z\n' > "$R/c.txt"; commit "Mail $mail about it"
head="$(g rev-parse HEAD)"
t_status "messages in range" 1 scan BF_FORBIDDEN=initech -- --range "$base..$head"
t_contains "message line" "message line 1  [denylist BF_FORBIDDEN #1]" "$T_OUT"
t_contains "author" "author  [denylist BF_FORBIDDEN #1]" "$T_OUT"
t_contains "email in a message" "message line 1  [email]" "$T_OUT"
t_contains "three commits" "3 commit(s)" "$T_OUT"
t_status "range before them is clean" 0 scan BF_FORBIDDEN=initech -- --range "$base~1..$base"
t_status "no messages" 0 scan BF_FORBIDDEN=initech -- --no-messages
t_status "unpushed commits by default" 1 scan BF_FORBIDDEN=initech --
t_status "bad range" 2 scan -- --range nope..HEAD

# Pre-push: ref lines on stdin; a deletion is skipped.
zero=0000000000000000000000000000000000000000
prepush() { printf '%s\n' "$1" | scan BF_FORBIDDEN=initech -- --pre-push origin https://example.com/shop.git; }
t_status "pre-push range" 1 prepush "refs/heads/main $head refs/heads/main $base"
t_contains "pre-push scans the pushed tree" "tracked files at $head" "$T_OUT"
t_status "pre-push delete" 0 prepush "(delete) $zero refs/heads/old $base"

t_status "unknown flag" 2 scan -- --frobnicate

t_done
