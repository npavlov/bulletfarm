# Releasing Bullet Farm

A release is built, checked and published from one machine with
`tools/release.sh`. It needs no CI. Building never publishes: publishing is a
separate command that changes nothing without `--yes`.

| Command | What it does | Writes outside this machine |
|---|---|---|
| `tools/release.sh check` | Says whether this commit may be released. | no |
| `tools/release.sh build --out DIR` | Runs `check`, builds the four archives and the checksums, verifies them, and puts them in `DIR`. | no |
| `tools/release.sh verify DIR` | Checks archives built earlier from this commit. | no |
| `tools/release.sh formula DIR` | Writes the version, download addresses and SHA-256 sums into `Formula/bulletfarm.rb`. | no |
| `tools/release.sh publish DIR` | Verifies, then prints what publishing would do. | only with `--yes` |

## The version

`version` in `pack.toml` is the only place the version is decided.
`bulletfarm --version` reads it, and the control center build
(`control-center/Makefile`) stamps it into `bulletfarm-cc version`, the Health
page and the MCP server; `+dirty` marks a build of a checkout with uncommitted
changes. Two files repeat it for their readers, and `check` refuses a
difference: `info.version` in `control-center/api/openapi.yaml` and the first
entry of `CHANGELOG.md`.

Versions are `X.Y.Z`. Before 1.0.0, raise Y when an operator has to do
something after upgrading (a changed command, setting or file format) and Z
otherwise. `X.Y.Z-rc1` makes a prerelease. The tag is `vX.Y.Z`.

## What is in an archive

`bulletfarm-X.Y.Z-OS-ARCH.tar.gz`, for macOS (`darwin`) and Linux, `arm64` and
`amd64`, holds one directory with:

- the pack and CLI: the paths in `tools/pack-files.sh`, which the source
  installer uses too;
- `bin/bulletfarm-cc` with the web UI embedded, built without cgo;
- `tools/install.sh`, which installs it without build tools;
- `THIRD_PARTY_NOTICES.md`: the licenses of every Go module and npm package
  in the binary, collected during the build. A component without a license
  stops the build.

`build` works on an export of the commit in a temporary directory, so nothing
ignored or local gets in. File times are the commit's; building a commit twice
with the same tools gives the same checksums.

`verify` checks each archive's checksum, that its files and executable bits
are the commit's, that the binary is for its system, built from this commit
and holds the web UI rather than the placeholder page, and that nothing names
your home directory. The archive for the machine it runs on is also installed
into an empty prefix with an empty `HOME`: it must report the version, render
a city and serve the web UI.

## Steps

1. **Prepare the commit.** Set the version in the three files above. Write the
   changelog entry for operators, with the real requirements and known limits,
   under `## X.Y.Z - YYYY-MM-DD`. `publish` refuses an entry without a date.
   For the first release, also drop the sentence in `README.md` that says no
   release exists yet.
2. **Write the list of forbidden names** in `.identity-denylist`
   ([format](ci.md#the-denylist-is-never-committed)). The identity scan
   cannot know an employer's or a host's name without it, and `publish`
   refuses to run without a list.
3. **Run the checks** in [Before a push](ci.md#before-a-push), all of them,
   including Linux and the pipeline with fixture workers.
4. **Push the commit** to `main`.
5. **Build:**

   ```bash
   tools/release.sh build --out ~/bulletfarm-release
   ```

6. **Try it on Linux** if Docker is available. This installs the archive and
   runs the CLI and the control center in a fresh container:

   ```bash
   docker run --rm -v ~/bulletfarm-release:/release:ro debian:stable-slim bash -c '
     set -e
     apt-get update -qq && apt-get install -y -qq ruby git curl >/dev/null
     tar -xzf /release/bulletfarm-*-linux-$(dpkg --print-architecture).tar.gz -C /tmp
     /tmp/bulletfarm-*/tools/install.sh --prefix /usr/local
     bulletfarm --version && bulletfarm-cc version
     git init -q /tmp/rig
     /usr/local/libexec/bulletfarm/current/city/create.sh --render-only --city /tmp/city --rig-name demo --rig-path /tmp/rig
     bulletfarm-cc serve -city /tmp/city -rig demo 2>/dev/null & sleep 3
     curl -fsS http://127.0.0.1:7788/ | grep "assets/index-"'
   ```

7. **See what publishing would do, then publish:**

   ```bash
   tools/release.sh publish ~/bulletfarm-release
   tools/release.sh publish ~/bulletfarm-release --yes
   ```

   With `--yes` it pushes the tag and creates a **draft** GitHub release with
   the archives, the checksums and the changelog entry. Nobody else sees the
   draft. Review it, then make it public:

   ```bash
   gh release edit vX.Y.Z --draft=false
   ```

8. **Update Homebrew**, after the release is public, because the formula
   downloads from it:

   ```bash
   tools/release.sh formula ~/bulletfarm-release
   ruby -c Formula/bulletfarm.rb
   git add Formula/bulletfarm.rb && git commit -m "Homebrew formula for X.Y.Z" && git push
   ```

   In the same commit, let `README.md` and `docs/install.md` offer
   `brew install npavlov/bulletfarm/bulletfarm` as the way to install with
   Homebrew. Then try it: `brew install npavlov/bulletfarm/bulletfarm && brew test
   npavlov/bulletfarm/bulletfarm`.

## When something is wrong

- **Before the release is public**: delete the draft and the tag
  (`gh release delete vX.Y.Z --cleanup-tag`, `git tag -d vX.Y.Z`), fix, and
  start again.
- **After it is public**: do not replace its files or move its tag; people and
  Homebrew hold its checksums. Publish a new version, and say in the broken
  release's notes which one to use.
