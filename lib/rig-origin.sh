# shellcheck shell=bash
# Read the fetch URL of origin. Keep credentials out of the returned values.
bf_rig_origin() {
  local url rest authority path
  BF_ORIGIN_HOST="" BF_ORIGIN_REPO="" BF_ORIGIN_FORGE=""
  url="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 0
  case "$url" in
    https://*|http://*|ssh://*|git://*)
      rest="${url#*://}"; authority="${rest%%/*}"
      [ "$rest" != "$authority" ] || return 0
      path="${rest#*/}"
      authority="${authority##*@}"
      case "$url" in ssh://*|git://*) authority="${authority%%:*}" ;; esac ;;
    *://*) return 0 ;;
    *:*)
      authority="${url%%:*}"; path="${url#*:}"; path="${path#/}"
      authority="${authority##*@}" ;;
    *) return 0 ;;
  esac
  [[ "$authority" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ ]] || return 0
  BF_ORIGIN_HOST="$(printf '%s' "$authority" | tr '[:upper:]' '[:lower:]')"
  case "${BF_ORIGIN_HOST%%:*}" in
    github.com|github.*) BF_ORIGIN_FORGE=github ;;
    *gitlab*) BF_ORIGIN_FORGE=gitlab ;;
  esac
  path="${path%%\?*}"; path="${path%%\#*}"; path="${path%/}"; path="${path%.git}"
  if [[ "$path" =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$ ]]; then BF_ORIGIN_REPO="$path"; fi
}
