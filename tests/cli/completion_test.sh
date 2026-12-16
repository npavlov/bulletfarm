. "$(dirname "$0")/../helpers.sh"
t_scratch
bf="$T_ROOT/bin/bulletfarm"
"$bf" completion bash > "$T_SCRATCH/bash" || exit 1
"$bf" completion zsh > "$T_SCRATCH/zsh" || exit 1
t_status 'Bash completion parses' 0 /bin/bash -n "$T_SCRATCH/bash"
t_contains 'help shows the line for Bash' 'eval "$(bulletfarm completion bash)"' "$("$bf" completion --help)"
t_status 'that line loads the completion, also in Bash 3.2' 0 /bin/bash -c '
  PATH="$1:$PATH"; eval "$(bulletfarm completion bash)"; complete -p bulletfarm
' check "$T_ROOT/bin"
t_status 'current installed verb after global flags' 0 /bin/bash -c '
  source "$1"
  COMP_WORDS=("$2" --rig sample dis); COMP_CWORD=3; _bulletfarm_complete
  [ "${COMPREPLY[*]}" = dispatch ]
' check "$T_SCRATCH/bash" "$bf"
t_status 'Bash offers declared dispatch flow values' 0 /bin/bash -c '
  source "$1"; COMP_WORDS=("$2" dispatch --flow d); COMP_CWORD=3
  _bulletfarm_complete; [ "${COMPREPLY[*]}" = direct ]
' check "$T_SCRATCH/bash" "$bf"
mkdir -p "$T_SCRATCH/city with spaces"
t_status 'Bash directory completion preserves spaces' 0 /bin/bash -c '
  source "$1"; cd "$3" || exit 1
  COMP_WORDS=("$2" --city "city w"); COMP_CWORD=2
  _bulletfarm_complete; [ "${COMPREPLY[0]}" = "city with spaces" ]
' check "$T_SCRATCH/bash" "$bf" "$T_SCRATCH"
if command -v zsh >/dev/null 2>&1; then
  t_status 'Zsh installs the generated hook and completes subcommands' 0 zsh -f -c '
    compdef() { [[ "$1" == _bulletfarm_complete && "$2" == bulletfarm ]]; }
    compadd() { print -l -- ${(P)2}; }
    source "$1" || exit 1
    words=("$2" --city sample env "sta"); CURRENT=5; PREFIX=sta
    [[ "$(_bulletfarm_complete)" == $'\''start\nstatus'\'' ]]
  ' check "$T_SCRATCH/zsh" "$bf"
fi
t_status 'unknown shell returns usage status' 2 "$bf" completion unknown
t_done
