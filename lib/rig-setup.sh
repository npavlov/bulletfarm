# shellcheck shell=bash
# Shared registration of new and previously detached rig repositories.
. "$(dirname "${BASH_SOURCE[0]}")/beads.sh"

# bf_register_rig CITY NAME PATH BRANCH [PREFIX]
bf_register_rig() {
  local city="$1" name="$2" rig="$3" branch="$4" prefix="${5:-}"
  local args=(--name "$name")
  [ -z "$branch" ] || args+=(--default-branch "$branch")
  if [ -f "$rig/.beads/metadata.json" ] && [ -f "$rig/.beads/config.yaml" ]; then
    # bd can keep the prefix only in its store. gc adopt also needs it in
    # the YAML config. Use the actual store prefix when restoring a binding.
    local cfg="$rig/.beads/config.yaml" stored_prefix
    if ! grep -Eq '^issue[-_]prefix[[:space:]]*:' "$cfg"; then
      stored_prefix="$(BEADS_DIR="$rig/.beads" bd -C "$rig" config get issue_prefix)" || return 1
      [[ "$stored_prefix" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { bf_err "invalid stored issue prefix"; return 1; }
      printf '\nissue-prefix: "%s"\n' "$stored_prefix" >> "$cfg" || return 1
    fi
    args+=(--adopt)
  elif [ -n "$prefix" ]; then
    args+=(--prefix "$prefix")
  fi
  [ ! -L "$rig/.gitignore" ] || { bf_err "rig .gitignore is a symbolic link: $rig/.gitignore"; return 1; }
  "${GC_BIN:-gc}" --city "$city" rig add "$rig" "${args[@]}" || return 1
  bf_store_pin "$rig" || return 1
  # gc versions differ in which runtime directories they add. Preserve the rig's
  # existing ignore rules and add any missing root entries.
  local ignore="$rig/.gitignore" entry
  for entry in .gc/ .claude/ .agents/; do
    if [ -f "$ignore" ] && grep -Fxq -e "$entry" -e "/$entry" "$ignore" \
        && git -C "$rig" check-ignore -q --no-index -- "$entry"; then
      continue
    fi
    if [ -s "$ignore" ] && [ -n "$(tail -c 1 "$ignore")" ]; then printf '\n' >> "$ignore"; fi
    printf '/%s\n' "$entry" >> "$ignore"
  done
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
