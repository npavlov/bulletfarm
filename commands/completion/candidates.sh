#!/usr/bin/env bash
# Each candidate is a literal word. Filesystem suggestions stay in the
# interactive shell so filenames with spaces get its normal quoting.
set -u
commands="$(cd "$(dirname "$0")/.." && pwd -P)"
verb=""; nested=""; value=""; positional=0
while [ "$#" -gt 1 ]; do
  word="$1"; shift
  if [ -n "$value" ]; then value=""; continue; fi
  if [ "$positional" = 0 ]; then case "$word" in
    --) positional=1; continue ;;
    --*=*) continue ;;
    --city|--rig|--file|--rig-path|--worktree-base|--flow|--mode|--group|--forge|--harness|--operator|--reason|--note|--snapshot|--comment|--unit|--run|--order|--repo|--host|--name|--rig-name|--default-branch|--resume|--if-sha256|--settings|--state|--open)
      value="$word"; continue ;;
    -*) continue ;;
  esac; fi
  if [ -z "$verb" ]; then verb="$word"; elif [ -z "$nested" ]; then nested="$word"; fi
done
cur="$1"; prefix=""
if [ "$positional" = 0 ] && [[ "$cur" == --*=* ]]; then value="${cur%%=*}"; prefix="$value="; cur="${cur#*=}"; fi
emit() { local word; for word in "$@"; do [[ "$word" == "$cur"* ]] && printf '%s\n' "$prefix$word"; done; return 0; }
verbs() {
  local d
  for d in "$commands"/*/; do
    [ -f "$d/command.toml" ] && [ -f "$d/run.sh" ] && basename "$d"
  done
}
case "$value" in
  --city|--rig|--rig-path|--worktree-base) echo @directories; exit ;;
  --file) echo @files; exit ;;
  --flow) emit full direct; exit ;;
  --mode) emit manual automatic; exit ;;
  --state) [ "$verb" != agents ] || emit active asleep suspended start-pending creating draining failed-create archived quarantined closed all; exit ;;
  --group) emit day track role model run unit; exit ;;
  --forge) emit github gitlab; exit ;;
  --harness) emit claude codex; exit ;;
  --open) [ "$verb" != terminal ] || emit shell claude codex ide; exit ;;
  ?*) exit 0 ;;
esac
if [ "$positional" = 0 ] && [[ "$cur" == -* ]]; then
  {
    printf '%s\n' --city --rig --help
    if [ -z "$verb" ] || { [[ "$verb" =~ ^[a-z][a-z0-9-]*$ ]] && [ -f "$commands/$verb/command.toml" ]; }; then
      if [ -z "$verb" ]; then printf '%s\n' --json --version; else
        grep -Eo -- '--[a-z][a-z0-9-]*' "$commands/$verb/help.md"
        grep -Eq '^json[[:space:]]*=[[:space:]]*true' "$commands/$verb/command.toml" && printf '%s\n' --json
      fi
    fi
  } | sort -u | while IFS= read -r flag; do emit "$flag"; done
  exit 0
fi
if [ -z "$verb" ] || [ "$verb" = help ]; then
  verbs | while IFS= read -r item; do emit "$item"; done
  [ -n "$verb" ] || emit help
  exit 0
fi
if [ -z "$nested" ]; then
  case "$verb" in
    budget) emit show set inherit ;;
    completion) emit bash zsh ;;
    db) emit backup reset ;;
    devices) emit list revoke ;;
    env) emit start status stop ;;
    network) emit status local lan ;;
    agents) emit list show stop attach ;;
    order) emit list scheduled create edit enable disable remove ;;
    prices) emit list published confirm set ;;
    profile) emit show edit verify approve discover ;;
    qa) emit reports ;;
    rig) emit list add remove ;;
    worktree) emit list-stale clean-stale ;;
    dispatch) echo @files ;;
  esac
elif [ "$verb" = budget ] && [ "$nested" = set ]; then emit run day witness
elif [ "$verb" = rig ] && [ "$nested" = add ]; then echo @directories
elif [ "$verb" = db ] && [ "$nested" = backup ]; then echo @files
fi
