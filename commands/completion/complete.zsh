_bulletfarm_complete() {
  local choices
  choices="$("${words[1]}" completion candidates -- "${(@)words[2,CURRENT]}")" || return
  case "$choices" in
    @directories|@files)
      [[ "$PREFIX" == --*=* ]] && compset -P '*='
      if [[ "$choices" == @directories ]]; then _files -/; else _files; fi
      ;;
    *)
      local -a matches
      matches=("${(@f)choices}")
      [[ -n "$choices" ]] && compadd -a matches
      ;;
  esac
}
compdef _bulletfarm_complete bulletfarm
