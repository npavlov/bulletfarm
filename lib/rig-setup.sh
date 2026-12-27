# shellcheck shell=bash
# Shared registration of new and previously detached rig repositories.
#
# Setup must not change what the rig's git repository tracks: gc keeps the rig's
# bead store in <rig>/.beads and rewrites its files, and the `bd init` that
# `gc rig add` runs commits .beads/ to the rig's current branch unless git
# ignores it. See docs/decisions/rig-store.md.
#
#   bf_rig_guard RIG          refuse the pack's own repository and a rig whose
#                             tracked .beads/ cannot be kept apart
#   bf_rig_exclude_store RIG  ignore RIG/.beads/ in the clone's info/exclude, and
#                             take the files git tracks there out of the checkout
#   bf_city_name CITY         the name gc gives the city
#   bf_rig_name_guard CITY-NAME RIG-NAME   refuse a rig named like its city
#   bf_rig_store_remotes CITY RIG-NAME   the Dolt remotes of the rig's store
#   bf_register_rig ...       gc rig add, then pin the store and ignore gc's files
. "$(dirname "${BASH_SOURCE[0]}")/beads.sh"

# In a city from the start of its creation until its first rig is bound:
# setup starts such a city over instead of refusing it.
#
#   bf_setup_unfinished CITY  true when setup may start CITY over. Never a city
#                             that was started (gc's controller.lock): someone
#                             finished and used it without Bullet Farm's setup.
BF_SETUP_MARKER=.gc/bulletfarm/setup-unfinished
bf_setup_unfinished() { [ -f "$1/$BF_SETUP_MARKER" ] && [ ! -e "$1/.gc/controller.lock" ]; }

BF_RIG_SETUP_PACK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# bf_git_common_dir DIR — the physical path of the git directory shared by every
# worktree of DIR's repository. Fails when DIR is not in a git work tree.
bf_git_common_dir() {
  local dir
  dir="$(git -C "$1" rev-parse --git-common-dir 2>/dev/null)" || return 1
  case "$dir" in /*) ;; *) dir="$1/$dir" ;; esac
  (cd -P -- "$dir" 2>/dev/null && pwd -P)
}

# bf_rig_guard RIG — refuse a rig whose tracked files setup would change.
bf_rig_guard() {
  local rig="$1" pack_git rig_git tracked count shared problem
  if pack_git="$(bf_git_common_dir "$BF_RIG_SETUP_PACK")" \
      && rig_git="$(bf_git_common_dir "$rig")" && [ "$pack_git" = "$rig_git" ]; then
    bf_err "the rig is the Bullet Farm pack's own repository ($rig); bind another repository (for a trial, a scratch one: git init /tmp/demo-rig)"
    return 1
  fi
  tracked="$(bf_rig_tracked_beads "$rig")"
  if [ -n "$tracked" ] && ! bf_rig_beads_hidden "$rig"; then
    problem="$(bf_rig_hide_problem "$rig")"
    # Setup hides the project's files; what they say does not concern the store.
    [ -n "$problem" ] || return 0
    count="$(printf '%s\n' "$tracked" | wc -l | tr -d ' ')"
    bf_err "the rig tracks .beads/ in git: $rig ($count files, e.g. $(printf '%s\n' "$tracked" | head -n 1))"
    bf_err "gc keeps the rig's bead store in <rig>/.beads, and setup cannot take the project's files out of its way: $problem"
    bf_err "bind a separate clone of the repository, used by nothing else; see docs/decisions/rig-store.md"
    return 1
  fi
  shared="$(bf_store_sync_remote "$rig")"
  # A store Bullet Farm set up is pinned; one left by a setup that stopped
  # half-way still names the empty stand-in of bf_rig_add_isolated.
  case "$shared" in */bf-no-origin.*) shared="" ;; esac
  if [ -n "$shared" ] && ! bf_store_pinned "$rig"; then
    bf_err "$rig/.beads is the project's own Beads database, shared through a remote (sync.remote in its config.yaml); Bullet Farm would work in it"
    bf_err "bind a separate clone of the repository instead; see docs/decisions/rig-store.md"
    return 1
  fi
}

# bf_city_name CITY — workspace_name in the city's site.toml, else its
# directory's name, as gc resolves it.
bf_city_name() {
  local name=""
  [ ! -f "$1/.gc/site.toml" ] ||
    name="$(sed -n 's/^workspace_name[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$1/.gc/site.toml" | head -n 1)"
  printf '%s\n' "${name:-$(basename "$1")}"
}

# bf_rig_name_guard CITY-NAME RIG-NAME — gc keeps the city's own store under the
# city's name and drops a rig store of the same name when it looks for work
# (gc 1.5.3, rigBeadStores), so no agent of such a rig ever starts.
bf_rig_name_guard() {
  [ "$1" = "$2" ] || return 0
  bf_err "the rig and the city are both named '$1', and gc starts no agent for a rig named like its city"
  return 1
}

# bf_rig_exclude_store RIG — add RIG/.beads/ to the clone's .git/info/exclude,
# which git never tracks. Idempotent.
bf_rig_exclude_store() {
  local prefix
  if [ -n "$(bf_rig_tracked_beads "$1")" ]; then bf_rig_hide_beads "$1" || return 1; fi
  prefix="$(git -C "$1" rev-parse --show-prefix)" || return 1
  bf_rig_exclude "$1" "/${prefix}.beads/" 'the gc rig bead store is local to this clone'
}

# bf_rig_exclude RIG ENTRY REASON — add ENTRY to the clone's info/exclude, which
# every linked worktree shares.
bf_rig_exclude() {
  local rig="$1" entry="$2" exclude
  exclude="$(git -C "$rig" rev-parse --git-path info/exclude)" || return 1
  case "$exclude" in /*) ;; *) exclude="$rig/$exclude" ;; esac
  if [ -f "$exclude" ] && grep -Fxq -e "$entry" "$exclude"; then
    return 0
  fi
  mkdir -p "$(dirname "$exclude")" || return 1
  if [ -s "$exclude" ] && [ -n "$(tail -c 1 "$exclude")" ]; then printf '\n' >> "$exclude"; fi
  printf '# Bullet Farm: %s\n%s\n' "$3" "$entry" >> "$exclude"
}

# bf_rig_restore_index RIG HEAD-BEFORE STAGED-BEFORE — after gc rig add, fail if
# the rig's HEAD moved, and unstage what bd init staged for its (refused) commit.
# In a rig with no commits there is no HEAD to reset to, so the path leaves the
# index. gc appends to .gitignore after bd init staged it, and git rm --cached
# refuses an entry that differs from both the file and HEAD unless forced; with
# --cached, -f still leaves the working tree alone.
bf_rig_restore_index() {
  local rig="$1" head_before="$2" staged_before="$3" head_after path
  head_after="$(git -C "$rig" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null || true)"
  if [ "$head_after" != "$head_before" ]; then
    bf_err "gc rig add committed to the rig's current branch in $rig (HEAD ${head_before:-unborn} -> $head_after); inspect it with: git -C '$rig' log -1 --stat"
    return 1
  fi
  git -C "$rig" diff --cached --name-only 2>/dev/null | while IFS= read -r path; do
    [ -n "$path" ] || continue
    if printf '%s\n' "$staged_before" | grep -Fxq -e "$path"; then continue; fi
    if [ -n "$head_after" ]; then
      git -C "$rig" reset -q -- "$path" || exit 1
    else
      git -C "$rig" rm --cached -f -q -- "$path" || exit 1
    fi
  done
}

# bf_rig_add_isolated RIG COMMAND... — run gc rig add so that the store it creates
# is the rig's own. bd init (1.3.4) looks at the git origin: when it holds a
# Beads database (refs/dolt/data) the new store becomes a clone of it, and in any
# case origin becomes the store's remote. For this command only, git reads the
# origin's address as an empty repository; the rig's git config is not touched.
bf_rig_add_isolated() {
  local rig="$1" origin empty n rc=0; shift
  origin="$(git -C "$rig" config --get remote.origin.url 2>/dev/null || true)"
  [ -n "$origin" ] || { BD_DOLT_LOCAL_ONLY=true "$@"; return; }
  empty="$(mktemp -d "${TMPDIR:-/tmp}/bf-no-origin.XXXXXX")" || return 1
  git init -q --bare "$empty" || { rm -rf "$empty"; return 1; }
  n="${GIT_CONFIG_COUNT:-0}"
  env BD_DOLT_LOCAL_ONLY=true GIT_CONFIG_COUNT="$((n + 1))" \
    "GIT_CONFIG_KEY_$n=url.$empty.insteadOf" "GIT_CONFIG_VALUE_$n=$origin" "$@" || rc=$?
  rm -rf "$empty"
  return "$rc"
}

# bf_rig_store_remotes CITY RIG-NAME — print "NAME URL" per Dolt remote of the
# rig's store. bd sync and bd dolt push write the store's issues there. Fails
# when the store cannot be asked.
bf_rig_store_remotes() {
  local json
  json="$("${GC_BIN:-gc}" --city "$1" bd --rig "$2" sql --json 'select name, url from dolt_remotes' 2>/dev/null </dev/null)" || return 1
  [ -n "$json" ] || return 0
  printf '%s' "$json" | jq -r '.[]? | "\(.name) \(.url)"' 2>/dev/null
}

# bf_rig_drop_stand_in CITY RIG-NAME — bd init made the empty stand-in of
# bf_rig_add_isolated the store's remote (gc 1.5.3 does not hand it
# BD_DOLT_LOCAL_ONLY). Remove it; any other remote stays for the caller to see.
bf_rig_drop_stand_in() {
  local remote url
  while read -r remote url; do
    case "$url" in */bf-no-origin.*) ;; *) continue ;; esac
    "${GC_BIN:-gc}" --city "$1" bd --rig "$2" sql "call dolt_remote('remove','$remote')" >/dev/null 2>&1 </dev/null || return 1
  done <<EOF
$(bf_rig_store_remotes "$1" "$2")
EOF
}

# bf_register_rig CITY NAME PATH BRANCH [PREFIX]
bf_register_rig() {
  local city="$1" name="$2" rig="$3" branch="$4" prefix="${5:-}"
  local args=(--name "$name") head_before staged_before adopted=0
  [ -z "$branch" ] || args+=(--default-branch "$branch")
  local ignore="$rig/.gitignore" entry ignore_clean=0
  bf_rig_name_guard "$(bf_city_name "$city")" "$name" || return 1
  bf_rig_guard "$rig" || return 1
  [ ! -L "$ignore" ] || { bf_err "rig .gitignore is a symbolic link: $ignore"; return 1; }
  # bd init (run by gc rig add) stages .beads/ and .gitignore and commits them
  # unless git ignores .beads/. Ignore it locally first, then put the index back.
  bf_rig_exclude_store "$rig" || return 1
  if [ -f "$rig/.beads/metadata.json" ] && [ -f "$rig/.beads/config.yaml" ]; then
    # A store keeps its prefix: gc adopt needs it in the YAML config (bd can keep
    # it only in its store) and on the command line, where gc otherwise derives
    # one from the rig's name and refuses a store that has another.
    local cfg="$rig/.beads/config.yaml" stored_prefix
    stored_prefix="$(BEADS_DIR="$rig/.beads" bd -C "$rig" config get issue_prefix)" || return 1
    [[ "$stored_prefix" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { bf_err "invalid stored issue prefix"; return 1; }
    if ! grep -Eq '^issue[-_]prefix[[:space:]]*:' "$cfg"; then
      printf '\nissue-prefix: "%s"\n' "$stored_prefix" >> "$cfg" || return 1
    fi
    [ -z "$prefix" ] || [ "$prefix" = "$stored_prefix" ] ||
      printf '==> keeping the prefix %s of the existing rig store\n' "$stored_prefix"
    args+=(--adopt --prefix "$stored_prefix")
    adopted=1
  elif [ -n "$prefix" ]; then
    args+=(--prefix "$prefix")
  fi
  if bf_rig_beads_hidden "$rig" && [ -z "$(git -C "$rig" status --porcelain -- .gitignore)" ]; then ignore_clean=1; fi
  head_before="$(git -C "$rig" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null || true)"
  staged_before="$(git -C "$rig" diff --cached --name-only 2>/dev/null || true)"
  bf_rig_add_isolated "$rig" "${GC_BIN:-gc}" --city "$city" rig add "$rig" "${args[@]}" || return 1
  bf_rig_restore_index "$rig" "$head_before" "$staged_before" || return 1
  bf_rig_drop_stand_in "$city" "$name" || { bf_err "could not remove the placeholder Dolt remote from the store in $rig/.beads"; return 1; }
  # A store kept from an earlier setup may have one (0.1.0 left it): preflight
  # reports that. A new store must not.
  if [ "$adopted" -eq 0 ] && [ -n "$(bf_rig_store_remotes "$city" "$name")" ]; then
    bf_err "the rig's new bead store in $rig/.beads has a Dolt remote, so it may share the issues of another project; inspect it before using this city: ${GC_BIN:-gc} --city '$city' bd --rig '$name' sql 'select name, url from dolt_remotes'"
    return 1
  fi
  bf_store_drop_sync_remote "$rig" || { bf_err "could not remove sync.remote from $rig/.beads/config.yaml"; return 1; }
  bf_store_pin "$rig" || return 1
  if [ "$ignore_clean" -eq 1 ]; then
    # Such a rig works on a branch the project itself uses, whose .gitignore has
    # no place for the entries of gc and bd: they become local to this clone like
    # the store, whose own rule covers what they say about .beads/.
    if [ -f "$ignore" ]; then
      while IFS= read -r entry; do
        case "$entry" in ''|'#'*|'!'*|.beads/*|/.beads/*) continue ;; esac
        git -C "$rig" show HEAD:.gitignore 2>/dev/null | grep -Fxq -e "$entry" && continue
        bf_rig_exclude "$rig" "$entry" 'gc and bd keep files of their own here' || return 1
      done < "$ignore"
    fi
    if [ -n "$(git -C "$rig" ls-files -- .gitignore)" ]; then git -C "$rig" checkout -q -- .gitignore || return 1
    else rm -f "$ignore"; fi
    # An adopted store gets no new entries, so name what is always there.
    for entry in .gc/ .claude/ .agents/ .beads.gate.lock; do
      bf_rig_exclude "$rig" "/$entry" 'gc and bd keep files of their own here' || return 1
    done
    rm -f "$city/$BF_SETUP_MARKER"
    return
  fi
  # gc versions differ in which runtime directories they add. Preserve the rig's
  # existing ignore rules and add any missing root entries.
  for entry in .gc/ .claude/ .agents/; do
    if [ -f "$ignore" ] && grep -Fxq -e "$entry" -e "/$entry" "$ignore" \
        && git -C "$rig" check-ignore -q --no-index -- "$entry"; then
      continue
    fi
    if [ -s "$ignore" ] && [ -n "$(tail -c 1 "$ignore")" ]; then printf '\n' >> "$ignore"; fi
    printf '/%s\n' "$entry" >> "$ignore"
  done
  rm -f "$city/$BF_SETUP_MARKER"
}

# Show the proposed profile at setup. A city with a fresh repository can
# queue discovery after its first commit with the same public verb.
bf_setup_profile() {
  local city="$1" name="$2" rig="$3"
  local cli=("$PACK_DIR/bin/bulletfarm" --city "$city" --rig "$name" profile)
  if [ ! -f "$rig/.bulletfarm/profile.toml" ] && git -C "$rig" rev-parse --verify 'HEAD^{commit}' >/dev/null 2>&1; then
    "${cli[@]}" discover || return 1
  fi
  "${cli[@]}" show
}
