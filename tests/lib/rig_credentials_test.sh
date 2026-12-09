# Contract: lib/rig-credentials.sh and lib/forge-env.sh — the forge CLI's
# credential helper becomes the only one the rig's own git configuration asks
# for its push host; the city's forge env file is loaded only when it is safe;
# the CLI's configuration directory survives a gate's HOME; the gate sandbox
# passes only what gc passes; the dry-run push probe needs a commit and an
# origin; git's output is classified and reported without credentials.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/rig-credentials.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"
git init -q "$rig"
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
# gh auth setup-git's global values: a gate reads no global configuration.
git config --file "$GIT_CONFIG_GLOBAL" credential.https://github.com.helper ''
git config --file "$GIT_CONFIG_GLOBAL" --add credential.https://github.com.helper '!gh auth git-credential'

t_status "no origin: no push host" 1 bf_rig_push_url_host "$rig"
git -C "$rig" remote add origin git@github.com:example/widget.git
t_status "an ssh origin has no https push host" 1 bf_rig_push_url_host "$rig"
t_contains "ssh advice" "ssh-agent" "$(bf_rig_credentials_advice "$rig" github "$S/forge.env")"
git -C "$rig" remote set-url origin https://sample-user@Forge.Example.Invalid/example/widget.git
t_eq "host of the https push URL, without credentials" forge.example.invalid "$(bf_rig_push_url_host "$rig")"
git -C "$rig" remote set-url --push origin https://gitlab.example.org:8443/group/widget.git
t_eq "the push URL wins" gitlab.example.org:8443 "$(bf_rig_push_url_host "$rig")"
git -C "$rig" config --unset remote.origin.pushurl
git -C "$rig" remote set-url origin https://github.com/example/widget.git

t_status "global helpers do not count" 1 bf_rig_credentials_ready "$rig" github.com github
advice="$(bf_rig_credentials_advice "$rig" github "$S/forge.env")"
t_contains "https advice names the rig-local helper" "git -C '$rig' config --add credential.https://github.com.helper '!gh auth git-credential'" "$advice"
t_contains "a login gates can read" "gh auth login --insecure-storage --hostname github.com" "$advice"
t_contains "or the forge env file" "GH_TOKEN=<token> in $S/forge.env (chmod 600)" "$advice"
t_status "configure the rig-local helper" 0 bf_rig_credentials_configure "$rig" github.com github
t_eq "an empty value, then gh's helper, in the rig's own configuration" "$(printf '\n!gh auth git-credential')" \
  "$(git -C "$rig" config --local --get-all credential.https://github.com.helper)"
t_status "now ready" 0 bf_rig_credentials_ready "$rig" github.com github
t_not_contains "advice no longer repeats the helper" "config --add" "$(bf_rig_credentials_advice "$rig" github "$S/forge.env")"
t_status "configuring again keeps one pair" 0 bf_rig_credentials_configure "$rig" github.com github
t_eq "still two values" 2 "$(git -C "$rig" config --local --get-all credential.https://github.com.helper | wc -l | tr -d ' ')"
t_status "the GitLab helper is another one" 1 bf_rig_credentials_ready "$rig" github.com gitlab
t_eq "GitLab's helper" '!glab auth git-credential' "$(bf_rig_credential_helper gitlab)"
t_status "no helper for an unknown forge" 1 bf_rig_credential_helper other

out="$(printf 'remote: Invalid username or token.\nfatal: Authentication failed for %s\n' "'https://user:secret@forge.example.invalid/example/widget.git/'")"
t_status "authentication refusal" 0 bf_push_auth_failure "$out"
t_eq "reports the authentication line" 'remote: Invalid username or token.' "$(bf_push_failure_line "$out")"
t_eq "without credentials" "fatal: Authentication failed for 'https://forge.example.invalid/example/widget.git/'" \
  "$(bf_push_failure_line 'fatal: Authentication failed for '"'"'https://user:secret@forge.example.invalid/example/widget.git/'"'")"
for message in "fatal: could not read Username for 'https://github.com': terminal prompts disabled" \
    'remote: HTTP Basic: Access denied' 'git@github.com: Permission denied (publickey).' \
    "fatal: unable to access 'https://github.com/x/y.git/': The requested URL returned error: 403" \
    'remote: Permission to example/widget.git denied to someone.'; do
  t_status "authentication refusal: $message" 0 bf_push_auth_failure "$message"
done
out="$(printf "fatal: unable to access 'https://github.com/x/y.git/': Could not resolve host: github.com\n")"
t_status "a network failure is not an authentication refusal" 1 bf_push_auth_failure "$out"
t_eq "first fatal line" "fatal: unable to access 'https://github.com/x/y.git/': Could not resolve host: github.com" \
  "$(bf_push_failure_line "$(printf '%s\nPlease make sure\nand the repository exists.\n' "$out")")"

# The forge env file: safe files only, known keys only, values never reported.
file="$S/forge.env"
t_status "an absent file sets nothing" 0 bf_forge_env_load "$file"
printf '# gates\n\nGH_TOKEN="file-token"\r\nGITLAB_TOKEN=lab-token\n' > "$file"
chmod 640 "$file"
bf_forge_env_load "$file"
t_eq "a file the group can read is refused" "2 the forge env file $file is readable by other users; run: chmod 600 '$file'" "$? $BF_FORGE_ENV_ERROR"
chmod 600 "$file"
t_eq "tokens loaded, quotes and CR dropped" "file-token lab-token" "$(unset GH_TOKEN GITLAB_TOKEN; bf_forge_env_load "$file"; printf '%s %s' "$GH_TOKEN" "$GITLAB_TOKEN")"
printf 'PATH=/tmp\n' > "$file"
bf_forge_env_load "$file"
t_eq "unknown keys are refused" "2" "$?"
t_contains "naming the key and line" "line 1 names PATH" "$BF_FORGE_ENV_ERROR"
printf 'GH_TOKEN secret-value\n' > "$file"
bf_forge_env_load "$file"
t_not_contains "a malformed line's value is never reported" "secret-value" "$BF_FORGE_ENV_ERROR"
ln -s "$file" "$S/link.env"
bf_forge_env_load "$S/link.env"
t_eq "a symbolic link is refused" "2" "$?"

# The CLI's configuration directory: the setting, then the variable, then
# the default under the password database's home (a gate's HOME is the city).
t_eq "the setting wins" "$S/cfg" "$(GH_CONFIG_DIR=/elsewhere bf_forge_cli_config_dir github "$S/cfg")"
t_eq "then the variable" /elsewhere "$(GH_CONFIG_DIR=/elsewhere bf_forge_cli_config_dir github '')"
t_eq "then XDG_CONFIG_HOME" "$S/xdg/glab-cli" "$(unset GLAB_CONFIG_DIR; XDG_CONFIG_HOME="$S/xdg" bf_forge_cli_config_dir gitlab '')"
user_home="$(eval "printf '%s' ~$(id -un)")"
t_eq "then the user's home, not HOME" "$user_home/.config/gh" "$(unset GH_CONFIG_DIR XDG_CONFIG_HOME; HOME="$S" bf_forge_cli_config_dir github '')"

# The gate sandbox: HOME is the city; PATH, TMPDIR, GC_* and BEADS_* pass.
seen="$(GC_SEEN=gc BEADS_SEEN=beads OTHER_SEEN=other GH_TOKEN=shell bf_gate_sandbox "$S/city" /usr/bin/env | sort | tr '\n' ' ')"
t_contains "HOME is the city" "HOME=$S/city " "$seen"
t_contains "GC_ variables pass" "GC_SEEN=gc " "$seen"
t_contains "BEADS_ variables pass" "BEADS_SEEN=beads " "$seen"
t_not_contains "nothing else does" "OTHER_SEEN" "$seen"
t_not_contains "no shell token" "GH_TOKEN" "$seen"

# The probe: no commit, no origin, then a local bare repository accepts it.
git init -q "$S/empty"
bf_rig_push_probe "$S/empty" github '' ''
t_eq "no commit" 3 "$?"
git -C "$S/empty" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m Seed
bf_rig_push_probe "$S/empty" github '' ''
t_eq "no origin" 4 "$?"
git init -q --bare "$S/remote.git"
git -C "$S/empty" remote add origin "$S/remote.git"
bf_rig_push_probe "$S/empty" github '' ''
t_eq "a reachable origin accepts the dry run" 0 "$?"
t_eq "and nothing was written" "" "$(git --git-dir "$S/remote.git" for-each-ref)"
printf 'GH_TOKEN=x\n' > "$S/open.env"; chmod 644 "$S/open.env"
bf_rig_push_probe "$S/empty" github '' "$S/open.env"
t_eq "an unsafe forge env file stops the probe" 97 "$?"
t_done
