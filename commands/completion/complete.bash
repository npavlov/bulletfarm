_bulletfarm_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}" candidate prefix="" fragment
  local choices
  choices="$("${COMP_WORDS[0]}" completion candidates -- "${COMP_WORDS[@]:1:COMP_CWORD}")" || return
  COMPREPLY=()
  case "$choices" in
    @directories|@files)
      fragment="$cur"
      if [[ "$cur" == --*=* ]]; then prefix="${cur%%=*}="; fragment="${cur#*=}"; fi
      local kind=file
      [ "$choices" = @files ] || kind=directory
      while IFS= read -r candidate; do COMPREPLY+=("$prefix$candidate"); done < <(compgen -A "$kind" -- "$fragment")
      type compopt >/dev/null 2>&1 && compopt -o filenames 2>/dev/null
      ;;
    *)
      while IFS= read -r candidate; do
        [ -z "$candidate" ] || COMPREPLY+=("$candidate")
      done <<< "$choices"
      ;;
  esac
  return 0
}
complete -F _bulletfarm_complete bulletfarm
