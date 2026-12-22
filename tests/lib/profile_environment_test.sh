. "$(dirname "$0")/../helpers.sh"
t_scratch
# Verification runs the commands as this city's gates do.
export BULLETFARM_CITY_DIR="$T_SCRATCH/verify-city"
mkdir -p "$BULLETFARM_CITY_DIR" && : > "$BULLETFARM_CITY_DIR/city.toml"
p="$T_SCRATCH/profile.toml"
cat > "$p" <<'PROFILE'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
start = "true"
stop = "true"
[environment]
health = "test -d \"$BF_ENV_DATA\" && test -n \"$BF_ENV_PORT\""
url = "http://127.0.0.1:{port}/preview"
PROFILE
t_status "isolated preview profile" 0 /bin/bash "$T_ROOT/lib/profile.sh" validate "$p"
sed 's/127.0.0.1/example.org/' "$p" > "$p.bad"
t_status "reject an external preview URL" 1 /bin/bash "$T_ROOT/lib/profile.sh" validate "$p.bad"
sed '/^stop =/d' "$p" > "$p.bad"
t_status "require a matching stop command" 1 /bin/bash "$T_ROOT/lib/profile.sh" validate "$p.bad"
r="$T_SCRATCH/rig"
git init -q "$r"
git -C "$r" -c user.name=Example -c user.email=dev@example.org commit --allow-empty -qm initial
t_status "verify health with an isolated data dir and port" 0 /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$T_SCRATCH/report"
# The server answers some time after start: health is asked again. Dependencies
# are installed once, before everything else.
cat > "$p" <<'PROFILE'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
stop = "true"
start = "sleep 1.5 && touch \"$BF_ENV_DATA/ready\" && sleep 30"
test = "test -f ../installed"
install = "echo x >> ../installed"
[environment]
health = "test -f \"$BF_ENV_DATA/ready\""
url = "http://127.0.0.1:{port}/preview"
PROFILE
t_status "verify waits for a slow start" 0 /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$T_SCRATCH/slow"
t_eq "install runs first" "install,test,start,environment.health,stop" "$(jq -r '[.commands[].name]|join(",")' "$T_SCRATCH/slow")"
sed 's/^start = .*/start = "sleep 1.2; exit 4"/' "$p" > "$p.bad"
t_status "a start command that fails ends the waiting" 1 /bin/bash "$T_ROOT/lib/profile.sh" verify "$p.bad" "$r" "$T_SCRATCH/slow"
t_contains "health is what failed" "environment.health failed" "$(jq -r .failure "$T_SCRATCH/slow")"
t_eq "verification order" "start,environment.health,stop" "$(jq -r '[.commands[].name]|join(",")' "$T_SCRATCH/report")"
t_done
