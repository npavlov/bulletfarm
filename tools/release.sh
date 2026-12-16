#!/usr/bin/env bash
# tools/release.sh — build, check and publish a release on one machine, with
# no CI. The procedure around it: docs/release.md.
#
#   tools/release.sh check             may this commit be released?
#   tools/release.sh build --out DIR   check, then build the archives for macOS
#                                      and Linux (arm64, amd64), their checksums
#                                      and verify them; DIR must be new or empty
#   tools/release.sh verify DIR        check archives built from this commit
#   tools/release.sh formula DIR       write the stable release into
#                                      Formula/bulletfarm.rb from DIR's checksums
#   tools/release.sh publish DIR       verify, then print what publishing would
#                                      do. Only with --yes does it push the tag
#                                      and create a DRAFT GitHub release.
#
# check refuses a checkout with uncommitted or untracked files, a version that
# differs between pack.toml, the HTTP contract and CHANGELOG.md, a version that
# was already tagged on another commit, and a failed identity scan of the files
# and of every commit message and author. publish also refuses an undated
# changelog entry, a commit that is not origin's main, and a scan without a
# list of forbidden names (--no-denylist accepts the generic checks alone).
#
# build, check, verify and formula never write outside this machine.
#
# Exit 0 done, 1 refused or failed, 2 bad usage.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"
# shellcheck source=tools/pack-files.sh
. "$ROOT/tools/pack-files.sh"

TARGETS="darwin/arm64 darwin/amd64 linux/amd64 linux/arm64"
REPO_URL="https://github.com/npavlov/bulletfarm"

say() { printf '==> %s\n' "$*"; }
refuse() { printf 'release: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,/^$/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; }
bad_usage() { printf 'release: %s\n\n' "$*" >&2; usage >&2; exit 2; }
need() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || refuse "$tool is not on PATH"
  done
}
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

VERSION="$(GC_PACK_DIR="$ROOT" bf_pack_version)" || refuse "pack.toml has no version"
CHECKSUMS="bulletfarm-$VERSION-checksums.txt"
archive_name() { printf 'bulletfarm-%s-%s-%s' "$VERSION" "${1%/*}" "${1#*/}"; }

WORK=""
SERVER_PID=""
cleanup() {
  [ -z "$SERVER_PID" ] || kill "$SERVER_PID" 2>/dev/null || true
  # Go's module files are read-only; make them removable first.
  if [ -n "$WORK" ]; then chmod -R u+w "$WORK" 2>/dev/null || true; rm -rf "$WORK"; fi
}
trap cleanup EXIT
work_dir() {
  [ -n "$WORK" ] || WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/bf-release.XXXXXX")" && pwd -P)"
}

# --- check ------------------------------------------------------------------------

changelog_heading() { grep -m 1 '^## ' "$ROOT/CHANGELOG.md" 2>/dev/null || true; }

DENYLIST_ENTRIES=0
check() {
  local dirty api heading tagged out
  need git
  [ "$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" = "$ROOT" ] || refuse "$ROOT is not a Git checkout"
  dirty="$(git -C "$ROOT" status --porcelain=v1 --untracked-files=all)"
  [ -z "$dirty" ] || refuse "the checkout has uncommitted or untracked files; a release is built from a commit:
$dirty"
  COMMIT="$(git -C "$ROOT" rev-parse HEAD)"

  printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$' \
    || refuse "pack.toml's version '$VERSION' is not X.Y.Z or X.Y.Z-suffix"
  api="$(sed -n '/^info:/,/^[^ ]*:/s/^  version: *"\{0,1\}\([^" ]*\).*/\1/p' "$ROOT/control-center/api/openapi.yaml" | head -n 1)"
  [ "$api" = "$VERSION" ] || refuse "version mismatch: pack.toml says $VERSION, control-center/api/openapi.yaml says ${api:-nothing}"
  heading="$(changelog_heading)"
  case "$heading" in
    "## $VERSION"|"## $VERSION "*) ;;
    *) refuse "version mismatch: pack.toml says $VERSION, the first entry of CHANGELOG.md is '${heading:-missing}'" ;;
  esac
  if tagged="$(git -C "$ROOT" rev-parse -q --verify "refs/tags/v$VERSION^{commit}")" && [ "$tagged" != "$COMMIT" ]; then
    refuse "v$VERSION is already tagged on $tagged: raise the version in pack.toml"
  fi
  for tagged in $(git -C "$ROOT" tag --points-at HEAD 'v[0-9]*'); do
    [ "$tagged" = "v$VERSION" ] || refuse "version mismatch: this commit is tagged $tagged, pack.toml says $VERSION"
  done

  say "identity scan: tracked files and every commit message and author"
  out="$(cd "$ROOT" && tools/identity-scan.sh --all-history --redact 2>&1)" || refuse "the identity scan failed:
$out"
  printf '%s\n' "$out"
  DENYLIST_ENTRIES="$(printf '%s\n' "$out" | sed -n 's/.*denylist entries: \([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  say "ready to build: $VERSION at $COMMIT"
}

# --- build ------------------------------------------------------------------------

# export_source DIR — the commit's files, without anything ignored or local.
export_source() {
  mkdir -p "$1"
  git -C "$ROOT" archive --format=tar HEAD | tar -xf - -C "$1"
}

# copy_pack SOURCE DEST — the files an installed pack consists of.
copy_pack() {
  local item
  for item in $BF_PACK_FILES; do
    [ -e "$1/$item" ] || continue
    mkdir -p "$(dirname "$2/$item")"
    cp -Rf "$1/$item" "$2/$item"
  done
}

# license_files DIR — its license and notice files.
license_files() {
  find "$1" -maxdepth 1 -type f \( -iname 'licen[sc]e*' -o -iname 'copying*' -o -iname 'notice*' \) | LC_ALL=C sort
}

# notice TITLE DIR [FALLBACK] — one component's license texts. Without a
# license file, FALLBACK; without either, the release stops.
notice() {
  local file files
  files="$(license_files "$2")"
  [ -n "$files" ] || [ -n "${3:-}" ] || refuse "no license file for $1 in $2"
  printf '\n## %s\n' "$1"
  [ -n "$files" ] || printf '\n%s\n' "$3"
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    printf '\n```text\n'
    tr -d '\r' < "$file"
    printf '\n```\n'
  done <<FILES
$files
FILES
}

# third_party_notices SOURCE — licenses of what bulletfarm-cc links and embeds.
third_party_notices() {
  local cc="$1/control-center" os goroot path version dir name license
  printf '# Third-party notices\n\nbin/bulletfarm-cc contains the following components.\n'
  goroot="$(go env GOROOT)"
  [ -n "$(license_files "$goroot")" ] || goroot="$(dirname "$goroot")" # Homebrew keeps it one level up
  notice "Go standard library and runtime ($(go env GOVERSION))" "$goroot"
  (cd "$cc" && for os in darwin linux; do
    GOOS="$os" CGO_ENABLED=0 go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}}{{"\t"}}{{.Version}}{{"\t"}}{{.Dir}}{{end}}{{end}}' ./cmd/bulletfarm-cc
  done) | LC_ALL=C sort -u > "$WORK/modules"
  while IFS="$(printf '\t')" read -r path version dir; do
    [ -n "$path" ] || continue
    notice "$path $version" "$dir"
  done < "$WORK/modules"
  (cd "$cc/web" && pnpm licenses list --prod --json) > "$WORK/licenses.json"
  jq -r '[.[][]] | sort_by(.name)[] | . as $p | range(0; .paths | length)
    | [$p.name, $p.versions[.] // "", $p.paths[.], $p.license] | @tsv' "$WORK/licenses.json" > "$WORK/packages"
  while IFS="$(printf '\t')" read -r name version dir license; do
    [ -n "$name" ] || continue
    notice "$name $version" "$dir" "License: $license"
  done < "$WORK/packages"
}

# pack_archive NAME STAMP OUT — stage/NAME as a reproducible .tar.gz: sorted
# names, the commit's time, no owner, no macOS metadata.
pack_archive() {
  local name="$1" stamp="$2" out="$3"
  chmod -R u=rwX,go=rX "$WORK/stage/$name"
  find "$WORK/stage/$name" -exec env TZ=UTC touch -h -t "$stamp" {} +
  (
    cd "$WORK/stage"
    find "$name" | LC_ALL=C sort > "$WORK/names"
    if tar --version 2>/dev/null | grep -q bsdtar; then
      COPYFILE_DISABLE=1 tar --format ustar --uid 0 --gid 0 --uname root --gname root -n -cf "$WORK/$name.tar" -T "$WORK/names"
    else
      tar --format=ustar --owner=root:0 --group=root:0 --no-recursion -cf "$WORK/$name.tar" -T "$WORK/names"
    fi
  )
  gzip -n -9 -c "$WORK/$name.tar" > "$out/$name.tar.gz"
  rm -f "$WORK/$name.tar"
}

build() {
  local out="" target name src cc stamp date
  while [ $# -gt 0 ]; do
    case "$1" in
      --out) [ $# -ge 2 ] && [ -n "$2" ] || bad_usage "--out needs a directory"; out="$2"; shift ;;
      *) bad_usage "unknown argument: $1" ;;
    esac
    shift
  done
  [ -n "$out" ] || bad_usage "build needs --out DIR"
  [ ! -e "$out" ] || { [ -d "$out" ] && [ -z "$(ls -A "$out")" ]; } || refuse "$out exists and is not an empty directory"
  check
  need go node pnpm make ruby jq curl tar gzip
  mkdir -p "$out"
  out="$(cd "$out" && pwd -P)"
  case "$out/" in "$ROOT"/*) rmdir "$out"; refuse "--out must be outside the checkout" ;; esac

  work_dir
  src="$WORK/src" cc="$WORK/src/control-center"
  export_source "$src"
  stamp="$(TZ=UTC git -C "$ROOT" log -1 --format=%cd --date=format-local:%Y%m%d%H%M.%S)"
  date="$(TZ=UTC git -C "$ROOT" log -1 --format=%cd --date=format-local:%Y-%m-%dT%H:%M:%SZ)"

  say "building the web UI"
  (cd "$cc/web" && CI=true pnpm install --frozen-lockfile && pnpm build)
  [ -f "$cc/web/dist/index.html" ] || refuse "the web build left no dist/index.html; the binary would serve the placeholder page"
  third_party_notices "$src" > "$WORK/THIRD_PARTY_NOTICES.md"

  mkdir -p "$WORK/out"
  for target in $TARGETS; do
    name="$(archive_name "$target")"
    say "building $name"
    rm -f "$cc/bin/bulletfarm-cc"
    GOOS="${target%/*}" GOARCH="${target#*/}" make -C "$cc" build VERSION="$VERSION" COMMIT="$COMMIT" DATE="$date"
    mkdir -p "$WORK/stage/$name"
    copy_pack "$src" "$WORK/stage/$name"
    cp -f "$cc/bin/bulletfarm-cc" "$WORK/stage/$name/bin/"
    cp -f "$WORK/THIRD_PARTY_NOTICES.md" "$WORK/stage/$name/"
    pack_archive "$name" "$stamp" "$WORK/out"
    (cd "$WORK/out" && printf '%s  %s\n' "$(sha256 "$name.tar.gz")" "$name.tar.gz") >> "$WORK/out/$CHECKSUMS"
  done
  verify_dir "$WORK/out"
  cp -f "$WORK/out/"* "$out/"
  say "built and verified in $out (nothing was published):"
  cat "$out/$CHECKSUMS"
}

# --- verify -----------------------------------------------------------------------

executables() { (cd "$1" && find . -type f -perm -100 | LC_ALL=C sort); }

# verify_binary FILE TARGET — right platform, this commit, the real web UI.
verify_binary() {
  local file="$1" os="${2%/*}" arch="${2#*/}" info want
  info="$(go version -m "$file")" || refuse "$2: bulletfarm-cc is not a Go binary"
  for want in "GOOS=$os" "GOARCH=$arch" "CGO_ENABLED=0"; do
    case "$info" in *"$want"*) ;; *) refuse "$2: bulletfarm-cc was not built with $want" ;; esac
  done
  LC_ALL=C grep -aFq -e "$COMMIT" "$file" || refuse "$2: bulletfarm-cc was not built from $COMMIT"
  LC_ALL=C grep -aFq -e "dist/index.html" "$file" && LC_ALL=C grep -aEq -e 'dist/assets/index-[A-Za-z0-9_-]+\.js' "$file" \
    || refuse "$2: bulletfarm-cc has no embedded web UI (it would serve the placeholder page)"
}

# clean COMMAND... — run it as a new user would: an empty HOME, the installed
# bin directory first on PATH, nothing else from this environment.
clean() { env -i HOME="$WORK/home" TMPDIR="$WORK" PATH="$WORK/prefix/bin:$PATH" "$@"; }

# verify_installed ARCHIVE-DIR — install it into an empty prefix under a new
# HOME, run the CLI, create a city and ask the control center for its pages.
verify_installed() {
  local prefix="$WORK/prefix" port page asset i
  mkdir -p "$WORK/home" "$prefix" "$WORK/rig"
  clean "$BASH" "$1/tools/install.sh" --prefix "$prefix" >/dev/null || refuse "the archive does not install"
  [ "$(clean bulletfarm --version | cut -d' ' -f1,2)" = "bulletfarm $VERSION" ] || refuse "the installed bulletfarm does not report $VERSION"
  clean bulletfarm-cc version | grep -Fq "bulletfarm-cc $VERSION (" || refuse "the installed bulletfarm-cc does not report $VERSION"
  clean bulletfarm completion bash | "$BASH" -n || refuse "the installed shell completion does not parse"
  git init -q "$WORK/rig"
  clean "$prefix/libexec/bulletfarm/current/city/create.sh" --render-only --city "$WORK/city" \
    --rig-name demo --rig-path "$WORK/rig" >/dev/null || refuse "the installed pack cannot render a city"
  port="$(ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1", 0) { |s| puts s.addr[1] }')"
  # No gc: this checks the pages only, and must not reach a live city.
  (exec env -i HOME="$WORK/home" TMPDIR="$WORK" PATH="$prefix/bin:$PATH" \
    bulletfarm-cc serve -city "$WORK/city" -rig demo -gc "$WORK/no-gc" -listen "127.0.0.1:$port") > "$WORK/server.log" 2>&1 &
  SERVER_PID=$!
  page=""
  i=0
  while [ "$i" -lt 100 ]; do
    page="$(curl -fsS --max-time 2 "http://127.0.0.1:$port/" 2>/dev/null)" && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    i=$((i + 1))
    sleep 0.1
  done
  [ -n "$page" ] || refuse "the installed control center did not answer:
$(cat "$WORK/server.log")"
  asset="$(printf '%s\n' "$page" | grep -Eo 'assets/index-[A-Za-z0-9_-]+\.js' | head -n 1)" || true
  [ -n "$asset" ] || refuse "the installed control center serves the placeholder page"
  curl -fsS --max-time 10 -o "$WORK/asset.js" "http://127.0.0.1:$port/$asset" && [ -s "$WORK/asset.js" ] \
    || refuse "the installed control center does not serve $asset"
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
}

verify_dir() {
  local dir="$1" target name want got expected unpacked host tested=0
  need go ruby curl tar gzip
  work_dir
  [ -f "$dir/$CHECKSUMS" ] || refuse "$dir has no $CHECKSUMS"
  [ "$(wc -l < "$dir/$CHECKSUMS" | tr -d ' ')" = "$(printf '%s\n' $TARGETS | wc -l | tr -d ' ')" ] \
    || refuse "$CHECKSUMS does not list exactly the release archives"
  expected="$WORK/expected"
  export_source "$WORK/verify-src"
  mkdir -p "$expected"
  copy_pack "$WORK/verify-src" "$expected"
  host="$(uname -s | tr '[:upper:]' '[:lower:]')/$(uname -m | sed 's/x86_64/amd64/; s/aarch64/arm64/')"
  for target in $TARGETS; do
    name="$(archive_name "$target")"
    say "verifying $name"
    [ -f "$dir/$name.tar.gz" ] || refuse "$dir has no $name.tar.gz"
    want="$(awk -v f="$name.tar.gz" '$2 == f { print $1 }' "$dir/$CHECKSUMS")"
    got="$(sha256 "$dir/$name.tar.gz")"
    [ "$want" = "$got" ] || refuse "checksum mismatch for $name.tar.gz (listed ${want:-none}, got $got)"
    unpacked="$WORK/unpacked/$name"
    mkdir -p "$unpacked"
    tar -xzf "$dir/$name.tar.gz" -C "$unpacked"
    [ "$(ls -A "$unpacked")" = "$name" ] || refuse "$name.tar.gz does not hold exactly one directory $name"
    unpacked="$unpacked/$name"
    verify_binary "$unpacked/bin/bulletfarm-cc" "$target"
    [ -s "$unpacked/THIRD_PARTY_NOTICES.md" ] || refuse "$target: THIRD_PARTY_NOTICES.md is missing"
    if [ "${#HOME}" -gt 1 ] && LC_ALL=C grep -rlF -e "$HOME/" "$unpacked" > "$WORK/leaks"; then
      refuse "$target: files name this machine's home directory: $(sed "s|^$unpacked/||" "$WORK/leaks" | tr '\n' ' ')"
    fi
    [ "$target" != "$host" ] || { verify_installed "$unpacked"; tested=1; }
    # What is left must be the commit's files, with their executable bits.
    rm -f "$unpacked/bin/bulletfarm-cc" "$unpacked/THIRD_PARTY_NOTICES.md"
    diff -r "$expected" "$unpacked" > "$WORK/diff" || refuse "$target: the archive differs from $COMMIT:
$(head -n 20 "$WORK/diff")"
    [ "$(executables "$expected")" = "$(executables "$unpacked")" ] || refuse "$target: executable bits differ from $COMMIT"
  done
  [ "$tested" = 1 ] || say "note: no archive matches this machine ($host); none was installed and run"
}

# --- formula ----------------------------------------------------------------------

formula() {
  local dir="$1"
  need ruby
  [ -f "$dir/$CHECKSUMS" ] || refuse "$dir has no $CHECKSUMS"
  ruby --disable-gems - "$ROOT/Formula/bulletfarm.rb" "$dir/$CHECKSUMS" "$VERSION" "$REPO_URL" <<'RUBY' || refuse "Formula/bulletfarm.rb was not changed"
path, checksums, version, repo = ARGV
sums = File.readlines(checksums).map { |line| line.split }.map { |sum, file| [file, sum] }.to_h
stable = ["  version \"#{version}\"\n"]
{ "darwin" => "macos", "linux" => "linux" }.each do |os, on_os|
  stable << "  on_#{on_os} do\n"
  { "arm64" => "arm", "amd64" => "intel" }.each do |arch, on_arch|
    file = "bulletfarm-#{version}-#{os}-#{arch}.tar.gz"
    sum = sums[file]
    abort "release: no SHA-256 for #{file} in #{checksums}" unless sum&.match?(/\A\h{64}\z/)
    stable << "    on_#{on_arch} do\n"
    stable << "      url \"#{repo}/releases/download/v#{version}/#{file}\"\n"
    stable << "      sha256 \"#{sum}\"\n"
    stable << "    end\n"
  end
  stable << "  end\n"
end
text = File.read(path)
block = /(^  # stable release: begin.*?\n).*?(^  # stable release: end\n)/m
abort "release: #{path} has no stable release block" unless text.match?(block)
File.write(path, text.sub(block) { "#{$1}#{stable.join}#{$2}" })
RUBY
  say "wrote $VERSION into Formula/bulletfarm.rb; commit it once the release is public"
}

# --- publish ----------------------------------------------------------------------

release_notes() { # the changelog's entry for this version, without its heading
  awk '/^## / { n++; next } n == 1' "$ROOT/CHANGELOG.md"
}

publish() {
  local dir="$1" yes="$2" no_denylist="$3" remote_main name files=()
  check
  verify_dir "$dir"
  need gh
  changelog_heading | grep -Eq '^## [^ ]+ - [0-9]{4}-[0-9]{2}-[0-9]{2}$' \
    || refuse "date the changelog entry first: '## $VERSION - YYYY-MM-DD', then build again from that commit"
  [ "${DENYLIST_ENTRIES:-0}" -gt 0 ] || [ "$no_denylist" = 1 ] \
    || refuse "the identity scan ran without a list of forbidden names: write .identity-denylist (docs/ci.md), or pass --no-denylist to accept the generic checks alone"
  git -C "$ROOT" config user.email >/dev/null \
    || refuse "git has no user.email: the tag would publish this machine's login and host name; set one (git config user.email), e.g. your GitHub noreply address"
  remote_main="$(git -C "$ROOT" ls-remote origin refs/heads/main | cut -f1)"
  [ "$remote_main" = "$COMMIT" ] || refuse "origin's main is ${remote_main:-missing}, not $COMMIT: push the release commit first"
  [ -z "$(git -C "$ROOT" ls-remote origin "refs/tags/v$VERSION")" ] || refuse "origin already has the tag v$VERSION"
  for name in $TARGETS; do files+=("$dir/$(archive_name "$name").tar.gz"); done
  files+=("$dir/$CHECKSUMS")

  say "publishing Bullet Farm $VERSION means:"
  printf '  git tag -a v%s %s\n  git push origin refs/tags/v%s\n  gh release create v%s --draft, with:\n' "$VERSION" "$COMMIT" "$VERSION" "$VERSION"
  printf '    %s\n' "${files[@]}"
  if [ "$yes" != 1 ]; then
    say "nothing was published; run it again with --yes to do this"
    return 0
  fi
  work_dir
  release_notes > "$WORK/notes.md"
  git -C "$ROOT" rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null \
    || git -C "$ROOT" tag -a "v$VERSION" -m "Bullet Farm $VERSION" "$COMMIT"
  git -C "$ROOT" push origin "refs/tags/v$VERSION"
  set -- --draft --verify-tag --title "Bullet Farm $VERSION" --notes-file "$WORK/notes.md"
  case "$VERSION" in *-*) set -- "$@" --prerelease ;; esac
  (cd "$ROOT" && gh release create "v$VERSION" "$@" "${files[@]}")
  say "the release is a draft: review it on GitHub, then: gh release edit v$VERSION --draft=false"
}

# --- arguments --------------------------------------------------------------------

[ $# -gt 0 ] || bad_usage "name a command"
command="$1"
shift
# A command's DIR, made absolute.
dir_arg() {
  [ $# -ge 1 ] && [ -n "$1" ] || bad_usage "$command needs the directory of a build"
  [ -d "$1" ] || refuse "$1 is not a directory"
  DIR="$(cd "$1" && pwd -P)"
}
case "$command" in
  check) [ $# -eq 0 ] || bad_usage "check takes no arguments"; check ;;
  build) build "$@" ;;
  verify)
    [ $# -eq 1 ] || bad_usage "verify needs the directory of a build"
    dir_arg "$1"; check; verify_dir "$DIR"; say "verified: $DIR" ;;
  formula)
    [ $# -eq 1 ] || bad_usage "formula needs the directory of a build"
    dir_arg "$1"; formula "$DIR" ;;
  publish)
    DIR="" yes=0 no_denylist=0
    for arg in "$@"; do
      case "$arg" in
        --yes) yes=1 ;;
        --no-denylist) no_denylist=1 ;;
        -*) bad_usage "unknown argument: $arg" ;;
        *) [ -z "$DIR" ] || bad_usage "publish takes one directory"; dir_arg "$arg" ;;
      esac
    done
    [ -n "$DIR" ] || bad_usage "publish needs the directory of a build"
    publish "$DIR" "$yes" "$no_denylist" ;;
  -h|--help|help) usage ;;
  *) bad_usage "unknown command: $command" ;;
esac
