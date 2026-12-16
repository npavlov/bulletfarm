. "$(dirname "$0")/../helpers.sh"
t_scratch
cd "$T_SCRATCH" || exit 1
mkdir bin
for tool in gc bd dolt tmux git jq ruby claude gh glab; do
  cat > "bin/$tool" <<'FAKE'
#!/bin/sh
if [ "$1" = config ]; then [ -z "${BF_TEST_NO_IDENTITY:-}" ] && echo Demo; exit; fi
if [ "$1" = auth ]; then [ -z "${BF_TEST_NO_AUTH:-}" ]; exit; fi
case "${0##*/}" in bd) echo "bd ${BF_TEST_BD:-1.3.4}" ;; *) echo 'tool 9.1.1' ;; esac
FAKE
  chmod +x "bin/$tool"
done
doctor() { PATH="$T_SCRATCH/bin:$PATH" /bin/bash "$T_ROOT/commands/doctor/run.sh" "$@"; }
unset GC_BIN GC_CITY GC_CITY_PATH BULLETFARM_CITY_DIR BULLETFARM_RIG BULLETFARM_RIG_DIR BULLETFARM_FORGE
t_status "diagnose without a city" 0 doctor --json
t_eq "ready" true "$(jq -r '.ready' <<< "$T_OUT")"
BF_TEST_BD=1.1.0 BF_TEST_NO_AUTH=1 t_status "reports all failed checks" 1 doctor --json
t_eq "old bd and both logins need fixes" 3 "$(jq '[.checks[]|select((.ok|not) and (.fix|length)>0)]|length' <<< "$T_OUT")"
BF_TEST_NO_IDENTITY=1 t_status "Dolt without an author identity" 1 doctor --json
t_eq "names the check and the command" true \
  "$(jq '.checks[]|select(.name=="dolt-identity")|(.ok|not) and (.fix|contains("dolt config --global --add user.email"))' <<< "$T_OUT")"
t_status "bad city" 2 doctor --city "$T_SCRATCH/missing"
t_done
