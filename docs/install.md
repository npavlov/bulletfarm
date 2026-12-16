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

Install the new version the same way. The commands switch to it at once.
Then, for each city:

1. **Move the city to the new pack.** A city names the pack by path in its
   `pack.toml`, so its agents and gates keep the version it was created with.
   Let its runs finish, then set `source` under `[imports.bulletfarm]` to the
   directory `bulletfarm --version` prints in parentheses.
2. **Check and restart.** Run `bulletfarm --city CITY preflight`, then
   `gc restart CITY`.
3. **Restart the control center.** If it runs as a service, run
   `bulletfarm-cc service restart`. A newer control center upgrades the
   city's database when it starts; an older one refuses an upgraded database.
   To be able to go back, first run `bulletfarm --city CITY db backup FILE`.

With Homebrew, do this right after `brew upgrade`: Homebrew deletes older
versions, and a city that still names one cannot start its agents.

Earlier versions stay in `PREFIX/libexec/bulletfarm/build.*`. Delete one when
no city names it.

## Remove

Stop what runs first: `bulletfarm-cc service uninstall` and `gc stop CITY` for
each city. Then delete `PREFIX/bin/bulletfarm`, `PREFIX/bin/bulletfarm-cc` and
`PREFIX/libexec/bulletfarm`, or run `brew uninstall bulletfarm`. Cities and
repositories are left as they are.
