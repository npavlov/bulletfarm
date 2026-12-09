# shellcheck shell=bash
# Forge credentials as gates see them: can the publication gate push the run
# branch and call the forge?
#
# Gas City runs a gate's exec check with HOME set to the city directory and
# only PATH, TMPDIR and the GC_* and BEADS_* variables passed on. Git there
# reads no global configuration, so a global credential helper (the system
# keychain, `gh auth setup-git`) does not apply, and gh and glab find their
# login only through the directory lib/forge-env.sh exports. What works: the
# forge CLI as the rig's own git credential helper for an https origin, with a
# CLI login readable from a file or a token in the city's forge env file; or
# an ssh push URL with a key in ssh-agent. See docs/forge.md, "Push
# credentials".
#
#   bf_push_auth_failure TEXT        true when git's output is an authentication
#                                    refusal (lib/pipeline-final.rb matches the
#                                    same messages)
#   bf_push_failure_line TEXT        the line of git's output worth reporting:
#                                    an authentication message, else the first
#                                    fatal: or error: line, else the last line
#   bf_rig_push_url_host RIG         the host of origin's https push URL
#   bf_rig_credential_helper FORGE   the forge CLI's git credential helper
#   bf_rig_credentials_ready RIG HOST FORGE
#                                    true when the rig's own configuration asks
#                                    only that helper for HOST
#   bf_rig_credentials_configure RIG HOST FORGE
#                                    make it the rig's only helper for HOST
#   bf_rig_credentials_advice RIG FORGE ENV_FILE
#                                    how to give gates working credentials
#   bf_gate_sandbox CITY CMD...      run CMD in the environment gc gives a gate
#   bf_rig_push_probe RIG FORGE CONFIG_DIR ENV_FILE
#                                    a dry-run push of the rig's HEAD to origin
#   bf_forge_auth_probe CLI HOST FORGE CONFIG_DIR ENV_FILE
#                                    the forge CLI's auth status
#
# Run as a command, `rig-credentials.sh push-probe RIG FORGE CONFIG_DIR
# ENV_FILE` and `rig-credentials.sh auth-status CLI HOST FORGE CONFIG_DIR
# ENV_FILE` print the probe's output and exit with its status; preflight runs
# them in bf_gate_sandbox.

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=lib/forge-env.sh
. "$(dirname "${BASH_SOURCE[0]}")/forge-env.sh"

BF_PUSH_AUTH_PATTERN='authentication failed|invalid username or (password|token)|could not read (username|password)|terminal prompts disabled|password authentication is not supported|http basic: access denied|permission denied \(publickey|returned error: 40[13]|permission to [^ ]+ denied|bad credentials|not allowed to push'
BF_PUSH_PROBE_REF='refs/heads/bulletfarm/preflight-check'

bf_push_auth_failure() {
  printf '%s\n' "$1" | grep -Eiq -e "$BF_PUSH_AUTH_PATTERN"
}

# Credentials in a URL never reach the output.
bf_push_failure_line() {
  local line
  line="$(printf '%s\n' "$1" | grep -Ei -e "$BF_PUSH_AUTH_PATTERN" | head -n 1)"
  [ -n "$line" ] || line="$(printf '%s\n' "$1" | grep -E '^(fatal|error):' | head -n 1)"
  [ -n "$line" ] || line="$(printf '%s\n' "$1" | grep -v '^[[:space:]]*$' | tail -n 1)"
  printf '%s\n' "$line" | sed -E 's#://[^/@[:space:]]*@#://#g; s/[[:space:]]+$//'
}

bf_rig_push_url_host() {
  local url
  url="$(git -C "$1" remote get-url --push origin 2>/dev/null)" || return 1
  [[ "$url" =~ ^https?://([^/@]*@)?([A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?)(/|$) ]] || return 1
  printf '%s\n' "${BASH_REMATCH[2]}" | tr '[:upper:]' '[:lower:]'
}

bf_rig_credential_helper() {
  case "$1" in
    github) printf '%s\n' '!gh auth git-credential' ;;
    gitlab) printf '%s\n' '!glab auth git-credential' ;;
    *) return 1 ;;
  esac
}

# Git asks every matching helper in configuration order; an empty value drops
# the ones before it. Only the rig's own configuration counts: a gate reads no
# global one. With an empty value first, the operator's shell also asks only
# the forge CLI, so a stale keychain token there cannot hide the difference.
bf_rig_credentials_ready() {
  local rig="$1" host="$2" helper values
  helper="$(bf_rig_credential_helper "$3")" || return 1
  values="$(git -C "$rig" config --local --get-all "credential.https://$host.helper" 2>/dev/null)" || return 1
  [ "$(printf '%s\n' "$values" | tail -n 1)" = "$helper" ] && printf '%s\n' "$values" | grep -qx ''
}

bf_rig_credentials_configure() {
  local rig="$1" key="credential.https://$2.helper" helper
  helper="$(bf_rig_credential_helper "$3")" || return 1
  git -C "$rig" config --local --unset-all "$key" 2>/dev/null
  git -C "$rig" config --local "$key" '' &&
    git -C "$rig" config --local --add "$key" "$helper"
}

bf_rig_credentials_advice() {
  local rig="$1" forge="$2" env_file="$3" host helper cli token
  if host="$(bf_rig_push_url_host "$rig")"; then
    helper="$(bf_rig_credential_helper "$forge")" || {
      printf "configure a credential helper for https://%s in the rig's own git configuration that works without a terminal\n" "$host"; return; }
    cli="${helper#!}"; cli="${cli%% *}"
    token=GH_TOKEN
    [ "$cli" = gh ] || token=GITLAB_TOKEN
    printf "gates run with HOME set to the city, so they read no global git configuration and no keychain login"
    if ! bf_rig_credentials_ready "$rig" "$host" "$forge"; then
      printf "; make %s the rig's git credentials for %s: git -C '%s' config credential.https://%s.helper '' && git -C '%s' config --add credential.https://%s.helper '%s'" \
        "$cli" "$host" "$rig" "$host" "$rig" "$host" "$helper"
    fi
    printf "; give %s a login it can read from a file" "$cli"
    [ "$cli" != gh ] || printf ' (gh auth login --insecure-storage --hostname %s)' "$host"
    printf ' or put %s=<token> in %s (chmod 600); or push over ssh with a key in ssh-agent\n' "$token" "$env_file"
  else
    printf "origin's push URL is not https: gates push over ssh without a terminal, so the key must come from ssh-agent or be named in ~/.ssh/config without a passphrase\n"
  fi
}

# bf_gate_sandbox CITY CMD... — run CMD with the environment Gas City gives a
# gate's exec check: HOME is the city; PATH, TMPDIR and every GC_* and BEADS_*
# variable pass; nothing else does (no terminal prompt either).
bf_gate_sandbox() {
  local city="$1" name pass=()
  shift
  for name in $(compgen -e); do
    case "$name" in GC_*|BEADS_*) pass+=("$name=${!name}") ;; esac
  done
  env -i PATH="$PATH" HOME="$city" TMPDIR="${TMPDIR:-/tmp}" ${pass[@]+"${pass[@]}"} "$@" </dev/null
}

# _bf_probe_env FORGE CONFIG_DIR ENV_FILE — in a subshell: what lib/forge.sh
# and the publication gate apply. Exits 97 when the forge env file is unsafe.
_bf_probe_env() {
  bf_forge_env_apply "$1" "$2" "$3" || { printf '%s\n' "$BF_FORGE_ENV_ERROR"; exit 97; }
  export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never
}

# bf_rig_push_probe RIG FORGE CONFIG_DIR ENV_FILE — push the rig's HEAD to
# BF_PUSH_PROBE_REF on origin with --dry-run: git authenticates for the push
# and writes nothing. Git's output is left in BF_PUSH_OUTPUT. Returns git's
# status, 3 when the rig has no commit, 4 when it has no origin remote, 97
# when the forge env file is unsafe.
bf_rig_push_probe() {
  local rig="$1" forge="$2" config_dir="$3" env_file="$4" head
  BF_PUSH_OUTPUT=""
  head="$(git -C "$rig" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)" || return 3
  git -C "$rig" remote get-url --push origin >/dev/null 2>&1 || return 4
  BF_PUSH_OUTPUT="$(
    _bf_probe_env "$forge" "$config_dir" "$env_file"
    if [ -z "${GIT_SSH_COMMAND:-}${GIT_SSH:-}" ] && [ -z "$(git -C "$rig" config core.sshCommand 2>/dev/null)" ]; then
      export GIT_SSH_COMMAND='ssh -o BatchMode=yes'
    fi
    exec git -C "$rig" -c http.lowSpeedLimit=1 -c http.lowSpeedTime=30 \
      push --dry-run --quiet origin "$head:$BF_PUSH_PROBE_REF" 2>&1 </dev/null
  )"
}

# bf_forge_auth_probe CLI HOST FORGE CONFIG_DIR ENV_FILE — `CLI auth status`,
# for HOST when given; its output in BF_AUTH_OUTPUT.
bf_forge_auth_probe() {
  local cli="$1" host="$2"
  BF_AUTH_OUTPUT="$(
    _bf_probe_env "$3" "$4" "$5"
    if [ -n "$host" ]; then exec "$cli" auth status --hostname "$host" 2>&1 </dev/null; fi
    exec "$cli" auth status 2>&1 </dev/null
  )"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    push-probe)
      [ "$#" = 5 ] || { bf_err "usage: $0 push-probe RIG FORGE CONFIG_DIR ENV_FILE"; exit 2; }
      bf_rig_push_probe "$2" "$3" "$4" "$5"; rc=$?
      [ -z "$BF_PUSH_OUTPUT" ] || printf '%s\n' "$BF_PUSH_OUTPUT"
      exit "$rc" ;;
    auth-status)
      [ "$#" = 6 ] || { bf_err "usage: $0 auth-status CLI HOST FORGE CONFIG_DIR ENV_FILE"; exit 2; }
      bf_forge_auth_probe "$2" "$3" "$4" "$5" "$6"; rc=$?
      [ -z "$BF_AUTH_OUTPUT" ] || printf '%s\n' "$BF_AUTH_OUTPUT"
      exit "$rc" ;;
    *) bf_err "usage: $0 push-probe|auth-status ..."; exit 2 ;;
  esac
fi
