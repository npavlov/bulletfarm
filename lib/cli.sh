# shellcheck shell=bash
# lib/cli.sh — the argument convention every Bullet Farm verb follows, and the
# JSON helpers for read verbs. See docs/cli.md.
#
#   . lib/cli.sh
#   bf_cli_parse "$@" || exit 2
#   set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
#
# Recognised anywhere before a "--":
#   --city DIR, --city=DIR   export BULLETFARM_CITY_DIR=DIR (see lib/city-dir.sh)
#   --rig NAME, --rig=NAME   export BULLETFARM_RIG=NAME, unset BULLETFARM_RIG_DIR
#   --rig PATH               a value with a "/" (or "." or "..") is the rig's
#                            directory: export BULLETFARM_RIG_DIR=<absolute>,
#                            unset BULLETFARM_RIG; lib/rig-dir.sh finds the
#                            bound rig at that directory
#   --json                   BF_JSON=1
#   -h, --help               BF_HELP=1
# Everything else stays, in order, in the array BF_ARGS. "--" ends parsing; it
# is dropped and what follows is kept verbatim.
#
# Why anywhere: gc forwards its own global --city and --rig to a pack command
# as the command's first arguments (`gc --city C bulletfarm v x` runs
# `run.sh --city C x`), and bin/bulletfarm passes them the same way, so a verb
# behaves the same under both entry points. A flag beats the environment.

[ -n "${BF_CLI_SH:-}" ] && return 0
BF_CLI_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# _bf_cli_rig VALUE — apply a --rig value.
_bf_cli_rig() {
  local v="$1"
  case "$v" in
    ""|-*) bf_err "--rig needs a rig name or directory"; return 2 ;;
    */*|.|..)
      if [ ! -d "$v" ]; then
        bf_err "--rig directory does not exist: $v"
        return 2
      fi
      BULLETFARM_RIG_DIR="$(cd "$v" && pwd)"
      export BULLETFARM_RIG_DIR
      # A command-line path selects a registered rig. A plain environment
      # override may instead supply an explicit machine-local checkout.
      BF_CLI_RIG_PATH="$BULLETFARM_RIG_DIR"
      export BF_CLI_RIG_PATH
      unset BULLETFARM_RIG ;;
    *)
      BULLETFARM_RIG="$v"
      export BULLETFARM_RIG
      unset BULLETFARM_RIG_DIR BF_CLI_RIG_PATH ;;
  esac
}

# _bf_cli_city VALUE — apply a --city value.
_bf_cli_city() {
  case "$1" in
    ""|-*) bf_err "--city needs a directory"; return 2 ;;
  esac
  BULLETFARM_CITY_DIR="$1"
  export BULLETFARM_CITY_DIR
}

# bf_cli_parse ARGS... — sets BF_JSON, BF_HELP and BF_ARGS; exports the city
# and rig selection. Returns 2 on a malformed flag (the caller exits 2).
bf_cli_parse() {
  BF_JSON=0
  BF_HELP=0
  BF_ARGS=()
  local n=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --) shift
          while [ $# -gt 0 ]; do BF_ARGS[$n]="$1"; n=$((n + 1)); shift; done
          break ;;
      --json) BF_JSON=1 ;;
      -h|--help) BF_HELP=1 ;;
      --city=*) _bf_cli_city "${1#--city=}" || return 2 ;;
      --city) _bf_cli_city "${2:-}" || return 2; shift ;;
      --rig=*) _bf_cli_rig "${1#--rig=}" || return 2 ;;
      --rig) _bf_cli_rig "${2:-}" || return 2; shift ;;
      *) BF_ARGS[$n]="$1"; n=$((n + 1)) ;;
    esac
    shift
  done
  return 0
}

# bf_json_str TEXT — TEXT as a JSON string literal (quotes included).
bf_json_str() {
  printf '%s' "$1" | awk '
    BEGIN { ORS = ""; printf "\"" }
    {
      if (NR > 1) printf "\\n"
      gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, "\\r")
      printf "%s", $0
    }
    END { printf "\"" }'
}

# bf_json_bool VALUE — "true" for 1/true/yes, "false" otherwise.
bf_json_bool() {
  case "$1" in 1|true|yes) printf 'true' ;; *) printf 'false' ;; esac
}
