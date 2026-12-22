# Running the control center as a service

The control center (`bulletfarm-cc`) can run as a per-user service, so it
starts when you log in and comes back if it crashes. It runs as you, on the
same machine as `gc`, because it needs your tmux, your worktrees and your
harness logins. There is no system-wide (root) service.

| Platform | Service manager | Unit file | Log file |
|---|---|---|---|
| macOS | launchd LaunchAgent, label `io.github.npavlov.bulletfarm-cc` | `~/Library/LaunchAgents/io.github.npavlov.bulletfarm-cc.plist` | `~/Library/Logs/bulletfarm/bulletfarm-cc.log` |
| Linux | systemd user unit `bulletfarm-cc.service` | `$XDG_CONFIG_HOME/systemd/user/bulletfarm-cc.service` (default `~/.config/...`) | `$XDG_STATE_HOME/bulletfarm/bulletfarm-cc.log` (default `~/.local/state/...`) |

There is one control center per user. Installing again with other flags
replaces the service; it does not add a second one.

## Commands

```bash
bulletfarm-cc service install [-dry-run] [serve flags]
bulletfarm-cc service status [-json]
bulletfarm-cc service restart
bulletfarm-cc service logs          # prints the log file's path
bulletfarm-cc service uninstall [-dry-run]
```

`install` takes the same flags as `bulletfarm-cc serve` (`-city`, `-listen`,
`-rig`, `-gc`, `-db`, `-log-level`, ...) and with the same defaults: without
`-city` it searches upward from the current directory for the city. `-dev` is
refused, because dev mode needs a running Vite server.

```bash
cd ~/cities/demo
bulletfarm-cc service install
bulletfarm-cc service status
tail -f "$(bulletfarm-cc service logs)"
```

`-dry-run` prints the unit file and the launchctl or systemctl commands that
would run, and changes nothing.

### What install records

- **The binary**: the absolute path of the `bulletfarm-cc` you ran. Install
  refuses a binary in a temporary directory (`/tmp`, `$TMPDIR`,
  `/var/folders`, ...) or one built by `go run`, because the system deletes
  those. Put the binary somewhere permanent first (e.g. `~/.local/bin`). After
  moving or replacing it, run install again from the new place. A symlink is
  recorded as the symlink, so a package manager's upgrade keeps working.
- **The configuration**: every serve setting is written into the unit as a
  flag, including the ones that came from `BULLETFARM_*` environment variables
  at install time. The service does not read those variables later.
- **The city** is the service's working directory.
- **The environment**: `PATH`, plus `HOME`, `LANG`, `LC_ALL`, `GC_HOME` and
  `TMUX_TMPDIR` when they are set. Nothing else is copied.

### PATH

The control center runs `gc`, which runs `bd`, `tmux` and the harness CLIs
(`claude`, and later `codex`). A service does not get your shell's PATH:
launchd starts agents with `/usr/bin:/bin:/usr/sbin:/sbin`, and a systemd user
service gets the user manager's PATH. So install copies the PATH of the shell
you run it in into the unit, and warns when `gc`, `bd` or `tmux` cannot be
found on it. Harness CLIs are not checked: make sure the one your city uses is
on that PATH too.

If you install a tool somewhere new or change PATH in your shell profile, run
`bulletfarm-cc service install` again from a shell that has the new PATH. If
nothing else changed it rewrites the unit and restarts the service; if PATH
is the same it reports that nothing changed. The project's own tools must be on
it as well when profiles are verified from the panel or MCP
([the environment of a gate](profile.md#the-environment-of-a-gate)).

### Idempotence

Install with the same binary, flags and environment while the service is
running changes nothing. Anything different rewrites the unit and restarts the
service. Install then waits until the service has been running for a second
(up to 20 seconds) and exits 1 if it is not, pointing at the log: a taken port
or a missing city shows there.

Uninstall stops the service and removes the unit; running it when nothing is
installed is not an error. The log file is kept.

## Network access

The control center listens on `127.0.0.1:7788` by default. To change the
address for the next start, open **Settings › Access** at `/#/settings/access`
on the control center or run `bulletfarm network lan`. Both show the current
and next address. LAN selects `0.0.0.0:7788`, which makes the listener
reachable on every IPv4 interface. Requests from other devices require a paired-device token. To return to loopback, use `bulletfarm network
local`. Restart the service to apply either change.

The city keeps the choice in `.gc/bulletfarm/network`. The `-listen` flag
overrides `BULLETFARM_CC_LISTEN`, which overrides the city setting. The
default `-listen city` follows the saved choice. For a service installed
with a fixed address (including older installations), reinstall it with
`-listen city` to manage the setting from the panel and CLI.

Once listening, the control center records its loopback address in the city,
`.gc/bulletfarm/control-center.json`, and removes it when it stops. The
operator CLI reaches the control center of the city it is given through that
record and checks the city the service reports before sending anything, so
two cities on one host each need their own control center on its own port
(for example `bulletfarm-cc serve -city /path/to/other-city -listen
127.0.0.1:7799`). See "Calling the control center" in [the CLI guide](cli.md).

### Pair another device

With LAN listening active, run `bulletfarm pair` or open **Network settings**
and choose **Pair a device**. Scan the QR code on the second device or open
the link there. The link is valid for five minutes and works once. Issuing a
new link or restarting the service invalidates the outstanding invitation.
Opening it stores a device cookie and takes the browser to the control center.
The service stores a hash of the credential. Use a trusted local network for
the built-in HTTP listener.

The link uses the configured listen host. For a wildcard listener it selects
a LAN interface, preferring a private IPv4 address. On a host with several
networks, start the service with `-listen <LAN-IP>:7788` to select the
interface reachable from the device.

### Find the control center by name

With LAN access enabled, the service advertises `bulletfarm.local` on the
local network. macOS uses its built-in `dns-sd`; Linux uses
`avahi-publish-address` from Avahi with the Avahi daemon running. Devices need
multicast DNS support on the same network. If another host owns the name or
the publisher is unavailable, the IP-based pairing link still works.

To use the name, open `http://bulletfarm.local:7788/pair#CODE` on the second
device with the one-time code from the panel or CLI. Use the advertised port
if you configured a different one. Return to the same hostname afterwards
because browsers scope the device cookie to the host used for pairing.

### Manage paired devices

Open **Paired devices** under **Network settings**, or run `bulletfarm devices`,
to see the active registrations, when each device paired and when it last
connected. A device paired in a browser is named after its browser and system
(`Safari on iPhone`); a second one alike gets a number (`Safari on iPhone (2)`).
A client that pairs through the API can send its own name. Use **Revoke** in the panel or `bulletfarm devices revoke ID`
in the CLI to invalidate its cookie and bearer token and disconnect its
open event streams. The device needs a new pairing link to reconnect.

## Connect an MCP client

Choose the Streamable HTTP transport and enter
`http://127.0.0.1:7788/mcp` on the machine running the control center.
On a paired device, use the LAN address and send its token in the
`Authorization: Bearer <device-token>` header. Clients which share the
paired browser's cookie can use that cookie instead.

Use `tools/list` to discover the operations available on the running
version. They use the same handlers as the HTTP API. For example,
`list_review_orders` shows configured Code Review watches and
`set_review_order_enabled` accepts an order name and an `enabled` boolean.

### Claude Code and Codex on the host

With the control center running, register its local HTTP endpoint with
the client you use:

```bash
claude mcp add --transport http bulletfarm http://127.0.0.1:7788/mcp
codex mcp add bulletfarm --url http://127.0.0.1:7788/mcp
```

Open `/mcp` inside the client and look for `bulletfarm`. Ask it to call
`get_health` to check the connection without changing the city.

### Claude Code and Codex on another device

On the host, create a fresh invitation with `bulletfarm pair`. On the
client device, set `BULLETFARM_URL` to the origin in the invitation link.
Run these commands in Bash and paste the code when prompted. The exchange
registers a separate device named **MCP client** and places its credential
in the current shell environment.

```bash
export BULLETFARM_URL=http://bulletfarm.local:7788
read -r -s -p 'Pairing code: ' pair_code
printf '\n'
BULLETFARM_DEVICE_TOKEN=$(
  printf '%s' "$pair_code" | jq -Rs '{code: ., name: "MCP client"}' |
    curl --fail --silent --show-error --cookie-jar - \
      -H 'Content-Type: application/json' --data-binary @- \
      "$BULLETFARM_URL/api/v1/pairings/exchange" |
    awk '$6 == "bulletfarm_device" {print $7}'
)
unset pair_code
export BULLETFARM_DEVICE_TOKEN
```

Register the endpoint for your client and launch it from the same
environment. The single quotes in the Claude command store a reference
to the variable in its local configuration. Codex reads the named
environment variable when connecting.

```bash
claude mcp add --transport http bulletfarm "$BULLETFARM_URL/mcp" \
  --header 'Authorization: Bearer ${BULLETFARM_DEVICE_TOKEN}'
codex mcp add bulletfarm --url "$BULLETFARM_URL/mcp" \
  --bearer-token-env-var BULLETFARM_DEVICE_TOKEN
```

After a shell restart, load the device token from your credential store
before starting the client, or create a new invitation. Revoke **MCP
client** under **Paired devices** to end its access. See the
[Claude Code MCP guide](https://code.claude.com/docs/en/mcp) and
[Codex MCP guide](https://developers.openai.com/codex/mcp) for client
configuration scopes and settings.

## Exit status

| Code | Meaning |
|---|---|
| 0 | Done. For `status`: installed and running. |
| 1 | A step failed, or the service did not start. For `status`: not installed, or not running. |
| 2 | Cannot run: bad flags, unsupported platform, launchctl or systemctl missing or unreachable, or install refused (temporary binary, empty PATH, `-dev`). |

`status -json` prints the same fields the panel and MCP use: `installed`,
`loaded`, `running`, `pid`, `state`, `lastExit`, `unitPath`, `logPath`,
`program`, `args`, `cityDir`, `listen`, `url`.

## Behaviour on each platform

**macOS.** The agent is loaded with `launchctl bootstrap gui/<uid>` and
removed with `launchctl bootout`; `restart` is `launchctl kickstart -k`. It
starts at login (`RunAtLoad`) and is restarted when it exits with an error,
but not after a clean stop (`KeepAlive` / `SuccessfulExit = false`). launchd
does not restart a job within 10 seconds of its last start, so a restart can
take up to 10 seconds. If the label was disabled with `launchctl disable`,
install enables it again. macOS may show a "background item added"
notification the first time.

**Linux.** The unit is enabled (`WantedBy=default.target`) and started with
`systemctl --user`, and restarted on failure. A user service runs while you
are logged in; to keep it running after logout and start it at boot, enable
lingering once: `loginctl enable-linger "$USER"`. Logging to a file needs
systemd 240 or newer (`StandardOutput=append:`).

**On both**, stopping the service stops only the control center itself
(`AbandonProcessGroup` on macOS, `KillMode=process` on Linux). tmux servers and
gc processes it started belong to the city and keep running.

## Logs

Authenticated requests carry the single administrator principal `admin`.
Requests that change state are logged at info level with the principal,
authentication method, and device id when present. The public exchange of a
pairing invitation has no account identity until the code is redeemed.
Request logs omit query strings, credentials and request bodies.

Standard output and error go to the log file above, appended. Nothing rotates
it yet; truncate it by hand if it grows (`: > "$(bulletfarm-cc service logs)"`).
For more detail, install with `-log-level debug`; for machine-readable lines,
`-log-format json`.

## Code

`control-center/internal/service` holds the logic: where files go, the unit
file rendering and the command plans are pure functions with golden-file tests
(`internal/service/testdata`, rewritten with `go test ./internal/service
-update`). launchctl and systemctl run behind the `Runner` interface; tests use
`service.Fake`, which simulates both service managers, and never touch the
real launchd or systemd or the real home directory.

### Recorded history

At startup and once a minute the control center reads convoys and closed
beads through `gc bd list` in the configured store. A closed build workflow
with a final outcome identifies its run via `gc.input_convoy_id`. A closed
Bullet Farm convoy also qualifies. The importer skips synthetic subconvoys,
records finished tracked units and reads the review gate's verdict from the
closed review intake bead. The intake carries the order name, forge,
repository, change number and head SHA; the gate supplies the verdict,
findings count and whether it posted findings.

A pass updates SQLite in one transaction keyed by the source bead IDs.
Re-reading the same source leaves one historical record per ID. A failed
read or write preserves the previous import. Device credentials and token
usage have their own sources and are left alone by this importer.

### Database maintenance

`bulletfarm --city CITY db backup DESTINATION` writes a consistent SQLite
snapshot to a new local file with owner-only permissions. The snapshot
includes device registrations. `bulletfarm --city CITY db reset` clears
derived history and usage rows in one transaction. The service can keep
running during either operation. Reset preserves paired devices and the
source records in gc, beads and harness transcripts. Only installed
importers can recreate the corresponding derived rows.

The panel's **Health** workspace (`/#/health/storage`, with **Back up
database** in its header and **Reset derived history** on its Maintenance tab)
and MCP tools `back_up_database` and `reset_derived_history` use the same
store. The former `/#/settings/maintenance` bookmark opens
`/#/health/maintenance`; there is no second Maintenance destination. Panel and MCP backups go into an owner-private `backups/`
directory beside the active database. The response names the completed host
file. Resetting history from the panel requires confirmation.

`bulletfarm health --json`, the Health workspace and MCP `get_health` return the
same read model. It reports the main database and live WAL sizes, schema and
journal state, and table/index allocations from SQLite `dbstat` when the driver
supports it. Runtime artifacts, session artifacts, the service log and backups
are measured separately. A missing directory is an empty artifact group; a
permission, symlink or read failure is explicitly unavailable and is never
presented as a healthy zero.

Health records at most one derived size sample per hour, retains samples for 30
days, and compares the oldest retained sample with the latest. Growth appears
only after two samples at different times. A partial read is not recorded as a
zero-valued sample. History reset preserves these bounded samples, paired
devices and live gc/beads state. Derived history and service logs have no
automatic deletion; their manual maintenance policy is shown alongside the
backup count, backup bytes and latest backup timestamp.

### Harness usage

The importer selects Claude Code and Codex sessions whose gc template belongs
to the Bullet Farm pack. It obtains each transcript path from gc and stores the
response ID, model, timestamp and token categories. Session ID and response ID
identify an observation across imports. Codex per-response records and older
per-turn deltas, including compressed rollouts, are described in
[Guzzoline usage accounting](guzzoline.md).

Claims identify the active assignment by session ID and claim time through
closure. The importer attaches the run, unit, attempt and recorded tier for a
unique matching assignment. Usage outside an identifiable assignment is
retained with empty attribution fields. Only accounting fields enter SQLite.
