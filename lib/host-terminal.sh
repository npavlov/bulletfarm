# shellcheck shell=bash
# Open a native terminal with a fixed executable and argument vector.
bf_terminal_desktop() {
  local city="$1" scripts tempdir launcher emulator
  shift
  case "$(uname -s)" in
    Darwin)
      scripts="$city/.gc/bulletfarm/terminals"
      mkdir -p "$scripts" || return 1
      tempdir="$(mktemp -d "$scripts/open.XXXXXX")" || return 1
      launcher="$tempdir/attach.command"
      {
        printf '#!/bin/bash\nrm -f %q\nrmdir %q\nexec' "$launcher" "$tempdir"
        printf ' %q' "$@"
        printf '\n'
      } > "$launcher" && chmod 700 "$launcher" && open -a Terminal "$launcher" || {
        rm -f "$launcher"; rmdir "$tempdir"; return 1;
      } ;;
    Linux)
      if [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then bf_err 'terminal: no local graphical display; run the command in a host shell'; return 1; fi
      emulator="$(command -v x-terminal-emulator || command -v xterm)" || { bf_err 'terminal: install a local terminal emulator'; return 1; }
      "$emulator" -e "$@" </dev/null >/dev/null 2>&1 & ;;
    *) bf_err 'terminal: run the command in a host shell'; return 1 ;;
  esac
}
