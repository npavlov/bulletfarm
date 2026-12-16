# Install, upgrade, remove

Three ways to install, one result: `bulletfarm` and `bulletfarm-cc` on your
`PATH`, and the pack they belong to in `PREFIX/libexec/bulletfarm`.

| Way | Needs | Use it when |
|---|---|---|
| [Release archive](#from-a-release-archive) | Ruby | You want a released version and no build tools. |
| [Source](#from-source) | Go, Node.js, pnpm, make, Git, Ruby | You want the current `main`, or no release exists for your system. |
| [Homebrew](#with-homebrew) | Homebrew | You manage your tools with it. |

What a run needs on the machine (`gc`, `bd`, Claude Code, ...) is listed under
[Requirements](../README.md#requirements). `bulletfarm doctor` checks it.

## From a release archive

Releases are on the
[releases page](https://github.com/npavlov/bulletfarm/releases): one archive
per system and a checksums file. Set the version and your system, then
download, check and install:

```bash
VERSION=0.1.0
SYSTEM=darwin-arm64     # or darwin-amd64, linux-amd64, linux-arm64
NAME="bulletfarm-$VERSION-$SYSTEM"
BASE="https://github.com/npavlov/bulletfarm/releases/download/v$VERSION"

curl -fLO "$BASE/$NAME.tar.gz" -O "$BASE/bulletfarm-$VERSION-checksums.txt"
grep "$NAME" "bulletfarm-$VERSION-checksums.txt" | shasum -a 256 -c -   # Linux: sha256sum -c -
tar -xzf "$NAME.tar.gz"
"$NAME/tools/install.sh"                  # into ~/.local; --prefix DIR for another place
bulletfarm --version
```

The archive holds the whole pack, the CLI, the control center with its web UI
and the licenses of what it bundles. The installer copies it to
`~/.local/libexec/bulletfarm` and links the two commands in `~/.local/bin`;
the unpacked directory can be deleted afterwards. If `bulletfarm` is not
found, add `~/.local/bin` to your `PATH`. Tab completion:
[Shell completion](cli.md#shell-completion).

**macOS, downloaded with a browser.** The programs are not signed with an
Apple certificate or notarized, and macOS refuses to run a quarantined one.
Downloading with `curl` as above sets no quarantine. For a browser download,
check the checksum first, then clear the mark on the unpacked directory:

```bash
xattr -dr com.apple.quarantine "$NAME"
```

## From source

```bash
git clone --depth 1 https://github.com/npavlov/bulletfarm.git
./bulletfarm/tools/install.sh             # into ~/.local; --prefix DIR for another place
bulletfarm --version
```

The installer builds a private copy, so the checkout can be deleted
afterwards. Go's version is in `control-center/go.mod`; Node.js's and pnpm's
are in `control-center/web/package.json`.

## With Homebrew

```bash
brew tap npavlov/bulletfarm https://github.com/npavlov/bulletfarm.git
brew install npavlov/bulletfarm/bulletfarm          # the released version
brew install --HEAD npavlov/bulletfarm/bulletfarm   # or: the current main, built from source
```

The first form works once a release is published and recorded in
`Formula/bulletfarm.rb`.

## Upgrade

**Let runs finish first**, or abort them. An upgrade changes the gates of
runs in flight, and Homebrew also removes the old version while they may be
using it: a gate that is checking work at that moment fails its attempt.

Install the new version the same way. Then, for each city:

```bash
bulletfarm --city CITY upgrade-city      # --check only says what it would do
bulletfarm-cc service restart            # if its control center is a service
```

`upgrade-city` points the city at the installed pack, along with the gate
scripts of its earlier runs, has a running city reload it, and runs
preflight. It refuses while a run is in flight and names the run: agents
whose pack changes are restarted and lose the attempt they are on. `--force`
accepts that. The panel does the same under **Health → Readiness → Move to
installed version…**, and MCP with `upgrade_city`.

A newer control center upgrades the city's database when it starts; an older
one refuses an upgraded database. To be able to go back, first run
`bulletfarm --city CITY db backup FILE`.

**What a city names.** A city names its pack by path, `source` under
`[imports.bulletfarm]` in its `pack.toml`. Setup writes the path an upgrade
keeps: `PREFIX/libexec/bulletfarm/current`, or
`$(brew --prefix)/opt/bulletfarm/libexec/bulletfarm/current`. Such a city
follows an upgrade without `upgrade-city`: its commands and gates at once, its
agents when it reloads (`gc reload CITY`). A city created by an older setup
names one version's own directory instead. It stays on that version,
and once the directory is gone gc cannot load the city at all. `doctor` fails
on either as `city-pack`, with the command to run; `preflight` fails on the
second and warns about the first, in which runs still work. `upgrade-city`
repairs both.

`tools/install.sh` keeps earlier versions in
`PREFIX/libexec/bulletfarm/build.*`. Delete one when no city names it
(`upgrade-city --check`).

## Remove

Stop what runs first: `bulletfarm-cc service uninstall` and `gc stop CITY` for
each city. Then delete `PREFIX/bin/bulletfarm`, `PREFIX/bin/bulletfarm-cc` and
`PREFIX/libexec/bulletfarm`, or run `brew uninstall bulletfarm`. Cities and
repositories are left as they are.
