# Contract: tools/release.sh — refuses a dirty checkout, a version mismatch and
# a failed identity scan; builds four archives that hold the pack, the CLI and
# the control center with its web UI, never the placeholder; building publishes
# nothing; publishing is a separate command that needs --yes. And
# tools/install.sh installs such an archive without build tools.
# go, node, pnpm and gh are fakes; the repository, its origin and every install
# prefix are scratch directories.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH" R="$T_SCRATCH/repo" O="$T_SCRATCH/origin.git"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset BF_FORBIDDEN BF_FORBIDDEN_FILE GC_PACK_DIR
V="$(sed -n 's/^version = "\(.*\)"/\1/p' "$T_ROOT/pack.toml")"

# --- the repository: the real pack and scripts, a small control center ----------
mkdir -p "$R" "$S/bin"
(cd "$T_ROOT" && git ls-files -co --exclude-standard -- pack.toml agents bin city commands formulas lib orders \
  template-fragments docs tools LICENSE CHANGELOG.md README.md Formula brand .gitignore \
  control-center/Makefile control-center/.gitignore control-center/api control-center/internal/webui/dist \
  | tar -cf - -T -) | tar -xf - -C "$R"
mkdir -p "$R/control-center/web/node_modules/left-pad" "$R/control-center/cmd/bulletfarm-cc"
printf 'package main\n' > "$R/control-center/cmd/bulletfarm-cc/main.go"
printf 'node_modules/\ndist/\n' > "$R/control-center/web/.gitignore"
printf '{}\n' > "$R/control-center/web/package.json"
# Between releases the changelog opens with "Unreleased"; a release names it.
sed "s/^## Unreleased\$/## $V - 2026-01-01/" "$T_ROOT/CHANGELOG.md" > "$R/CHANGELOG.md"
g() { git -C "$R" "$@"; }
g init -q -b main
g config user.name Fixture
g config user.email fixture@example.invalid
commit() { g add -A && g commit -q -m "$1"; }
commit "Seed"
git init -q --bare "$O"
g remote add origin "$O"
g push -q origin main

# --- fakes ----------------------------------------------------------------------
mkdir -p "$S/goroot" "$S/modules/widget" "$S/modules/gadget"
echo "Go license" > "$S/goroot/LICENSE"
echo "Widget license" > "$S/modules/widget/LICENSE"
cat > "$S/bin/pnpm" <<STUB
#!/bin/bash
case "\$1" in
  build)
    [ ! -e "$S/no-web" ] || exit 0
    mkdir -p dist/assets
    echo '<div id="root"></div><script src="./assets/index-Fake123.js"></script>' > dist/index.html
    echo 'app()' > dist/assets/index-Fake123.js ;;
  licenses) printf '{"MIT":[{"name":"gadget","versions":["2.0.0"],"paths":["$S/modules/gadget"],"license":"MIT"}]}\n' ;;
esac
STUB
printf '#!/bin/bash\n' > "$S/bin/node" # only looked for, never run
# The "binary" is a script that answers version and serves the embedded page.
cat > "$S/bin/go" <<STUB
#!/bin/bash
case "\$1" in
  env) case "\$2" in GOROOT) echo "$S/goroot" ;; *) echo go1.99 ;; esac ;;
  list) printf 'example.org/widget\tv1.0.0\t$S/modules/widget\n' ;;
  version) sed -n 's/^# build //p' "\$3" ;;
  build)
    out="" version="" commit=""
    while [ \$# -gt 0 ]; do
      case "\$1" in
        -o) out="\$2" ;;
        *version.Version=*) version="\${1#*version.Version=}"; version="\${version%% *}"
          commit="\${1#*version.Commit=}"; commit="\${commit%% *}" ;;
      esac
      shift
    done
    mkdir -p "\$(dirname "\$out")"
    {
      echo '#!/bin/bash'
      echo "# build GOOS=\$GOOS"; echo "# build GOARCH=\$GOARCH"; echo "# build CGO_ENABLED=\$CGO_ENABLED"
      echo "# commit \$commit"
      (cd internal/webui && find dist -type f) | sed 's/^/# embedded /'
      [ ! -e "$S/leak" ] || echo "# \$HOME/src/main.go"
      echo "version='\$version' commit='\$commit'"
      cat "$S/fake-cc"
    } > "\$out"
    chmod +x "\$out" ;;
esac
STUB
cat > "$S/fake-cc" <<'STUB'
case "$1" in
  version) echo "bulletfarm-cc $version (${commit:0:12}) go1.99" ;;
  serve)
    while [ $# -gt 0 ]; do [ "$1" = -listen ] && port="${2##*:}"; shift; done
    exec ruby --disable-gems -rsocket -e '
      server = TCPServer.new("127.0.0.1", ARGV[0].to_i)
      loop do
        client = server.accept
        path = client.gets.to_s.split[1]
        body = path == "/" ? %q(<script src="./assets/index-Fake123.js"></script>) : "app()"
        client.write "HTTP/1.1 200 OK\r\nContent-Length: #{body.size}\r\nConnection: close\r\n\r\n#{body}"
        client.close
      end' "$port" ;;
esac
STUB
cat > "$S/bin/gh" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$S/gh.calls"
while [ \$# -gt 0 ]; do [ "\$1" = --notes-file ] && cp -f "\$2" "$S/notes"; shift; done
STUB
chmod +x "$S/bin/"*
release() { env PATH="$S/bin:$PATH" "$BASH" "$R/tools/release.sh" "$@"; }

# --- usage ----------------------------------------------------------------------
t_status "no command" 2 release
t_status "unknown command" 2 release ship
t_status "build needs --out" 2 release build
t_status "publish needs a directory" 2 release publish
t_status "help" 0 release --help
t_contains "help lists the commands" "tools/release.sh publish DIR" "$T_OUT"

# --- check ----------------------------------------------------------------------
t_status "a clean commit may be released" 0 release check
t_contains "names version and commit" "ready to build: $V at $(g rev-parse HEAD)" "$T_OUT"
t_contains "says that no name list was used" "denylist entries: 0" "$T_OUT"

touch "$R/stray.txt"
t_status "untracked file" 1 release check
t_contains "names it" "stray.txt" "$T_OUT"
rm -f "$R/stray.txt"
echo "# edit" >> "$R/pack.toml"
t_status "uncommitted change" 1 release build --out "$S/dirty"
t_contains "says why" "uncommitted or untracked files" "$T_OUT"
t_eq "nothing was built" "" "$(ls "$S/dirty" 2>/dev/null)"
g checkout -q pack.toml

mismatch() { # mismatch NAME NEEDLE — commit the edit, expect a refusal, undo it
  commit "$1"
  t_status "$1" 1 release check
  t_contains "$1: says so" "version mismatch" "$T_OUT"
  t_contains "$1: names the place" "$2" "$T_OUT"
  g reset -q --hard HEAD~1
}
sed "s/^  version: .*/  version: 9.9.9/" "$R/control-center/api/openapi.yaml" > "$S/edit" && cp -f "$S/edit" "$R/control-center/api/openapi.yaml"
mismatch "contract version differs" "openapi.yaml says 9.9.9"
sed "s/^version = .*/version = \"9.9.9\"/" "$R/pack.toml" > "$S/edit" && cp -f "$S/edit" "$R/pack.toml"
sed "s/^  version: .*/  version: 9.9.9/" "$R/control-center/api/openapi.yaml" > "$S/edit" && cp -f "$S/edit" "$R/control-center/api/openapi.yaml"
mismatch "changelog lacks the version" "CHANGELOG.md"
g tag v0.0.1
t_status "commit tagged with another version" 1 release check
t_contains "names the tag" "tagged v0.0.1" "$T_OUT"
g tag -d v0.0.1 >/dev/null

echo "Built for Initech." > "$R/docs/note.md"
commit "Add a note"
g tag "v$V" HEAD~1
t_status "version already released from another commit" 1 release check
t_contains "asks for a new version" "already tagged" "$T_OUT"
g tag -d "v$V" >/dev/null
t_status "forbidden name" 1 env BF_FORBIDDEN=initech PATH="$S/bin:$PATH" "$BASH" "$R/tools/release.sh" build --out "$S/named"
t_contains "the scan stops it" "the identity scan failed" "$T_OUT"
t_contains "names the place" "docs/note.md:1" "$T_OUT"
t_not_contains "does not print the name" "Built for" "$T_OUT"
t_eq "nothing was built for it" "" "$(ls "$S/named" 2>/dev/null)"
g reset -q --hard HEAD~1

# --- build ----------------------------------------------------------------------
mkdir -p "$S/full" && touch "$S/full/file"
t_status "output directory in use" 1 release build --out "$S/full"
t_status "output inside the checkout" 1 release build --out "$R/out"
t_eq "leaves no directory behind" "no" "$([ -e "$R/out" ] && echo yes || echo no)"

t_status "build" 0 release build --out "$S/out"
t_contains "says nothing was published" "nothing was published" "$T_OUT"
t_contains "installs and runs the archive for this machine" "verifying bulletfarm-$V-linux-arm64" "$T_OUT"
t_not_contains "this machine has an archive" "none was installed and run" "$T_OUT"
t_eq "four archives and their checksums" \
  "bulletfarm-$V-checksums.txt bulletfarm-$V-darwin-amd64.tar.gz bulletfarm-$V-darwin-arm64.tar.gz bulletfarm-$V-linux-amd64.tar.gz bulletfarm-$V-linux-arm64.tar.gz" \
  "$(ls "$S/out" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
t_eq "no tag" "" "$(g tag)"
t_eq "nothing pushed" "" "$(git -C "$O" for-each-ref --format='%(refname)' refs/tags)"
t_eq "gh was not called" "no" "$([ -e "$S/gh.calls" ] && echo yes || echo no)"
t_eq "the checkout is unchanged" "" "$(g status --porcelain)"

N="bulletfarm-$V-linux-amd64"
mkdir -p "$S/unpacked" && tar -xzf "$S/out/$N.tar.gz" -C "$S/unpacked"
A="$S/unpacked/$N"
for f in pack.toml bin/bulletfarm bin/bulletfarm-cc city/create.sh commands/dispatch/run.sh lib/common.sh \
  docs/profile.md tools/install.sh LICENSE CHANGELOG.md README.md THIRD_PARTY_NOTICES.md; do
  t_eq "archive holds $f" "yes" "$([ -s "$A/$f" ] && echo yes)"
done
for f in control-center tests .beads .github AGENTS.md; do
  t_eq "archive leaves out $f" "no" "$([ -e "$A/$f" ] && echo yes || echo no)"
done
t_contains "notices: Go module" "Widget license" "$(cat "$A/THIRD_PARTY_NOTICES.md")"
t_contains "notices: npm package without a license file" "License: MIT" "$(cat "$A/THIRD_PARTY_NOTICES.md")"
t_eq "every entry is owned by root, not by who built it" "0" "$(tar -tvzf "$S/out/$N.tar.gz" | grep -vc root)"

t_status "the same commit again" 0 release build --out "$S/again"
t_eq "gives the same checksums" "$(cat "$S/out/"*checksums.txt)" "$(cat "$S/again/"*checksums.txt)"

touch "$S/no-web"
t_status "no web build" 1 release build --out "$S/placeholder"
t_contains "refuses the placeholder page" "placeholder page" "$T_OUT"
t_eq "no archive without the UI" "" "$(ls "$S/placeholder")"
rm -f "$S/no-web"
touch "$S/leak"
t_status "a path of the build machine" 1 release build --out "$S/leaked"
t_contains "names the file" "home directory: bin/bulletfarm-cc" "$T_OUT"
rm -f "$S/leak"

# --- verify ---------------------------------------------------------------------
t_status "verify" 0 release verify "$S/out"
cp -Rf "$S/out" "$S/broken"
echo x >> "$S/broken/$N.tar.gz"
t_status "changed archive" 1 release verify "$S/broken"
t_contains "names it" "checksum mismatch for $N.tar.gz" "$T_OUT"
# An archive whose checksum is right but whose pack is not the commit's.
echo "# changed" >> "$A/lib/common.sh"
tar -czf "$S/broken/$N.tar.gz" -C "$S/unpacked" "$N"
sum="$( (sha256sum "$S/broken/$N.tar.gz" 2>/dev/null || shasum -a 256 "$S/broken/$N.tar.gz") | cut -d' ' -f1)"
awk -v f="$N.tar.gz" -v s="$sum" '{ print ($2 == f ? s : $1) "  " $2 }' "$S/out/bulletfarm-$V-checksums.txt" > "$S/broken/bulletfarm-$V-checksums.txt"
t_status "archive that is not the commit" 1 release verify "$S/broken"
t_contains "shows the difference" "common.sh" "$T_OUT"

# --- install from an archive ------------------------------------------------------
rm -rf "$S/unpacked" && mkdir -p "$S/unpacked" "$S/ruby" "$S/home"
tar -xzf "$S/out/$N.tar.gz" -C "$S/unpacked"
ln -s "$(command -v ruby)" "$S/ruby/ruby"
install_archive() { env -i HOME="$S/home" PATH="$S/ruby:/usr/bin:/bin" "$BASH" "$A/tools/install.sh" "$@"; }
t_status "installs without go, node or pnpm" 0 install_archive --prefix "$S/prefix"
t_contains "says which version" "Installed bulletfarm $V in $S/prefix/bin" "$T_OUT"
t_not_contains "a first installation has no cities to move" "upgrade-city" "$T_OUT"
t_status "installs over an earlier version" 0 install_archive --prefix "$S/prefix"
t_contains "says what it does to cities" "It replaces bulletfarm $V. The commands and gates of every city" "$T_OUT"
t_contains "and what to run for each" "bulletfarm --city CITY upgrade-city" "$T_OUT"
rm -rf "$S/unpacked"
t_status "installed CLI" 0 env -i PATH=/usr/bin:/bin "$S/prefix/bin/bulletfarm" --version
t_contains "its version" "bulletfarm $V ($S/prefix/libexec/bulletfarm/build." "$T_OUT"
t_status "installed control center" 0 "$S/prefix/bin/bulletfarm-cc" version
t_contains "its version and commit" "bulletfarm-cc $V ($(g rev-parse HEAD | cut -c1-12))" "$T_OUT"
t_eq "guides that agent prompts read are installed" "yes" "$([ -s "$S/prefix/libexec/bulletfarm/current/docs/design.md" ] && echo yes)"

# --- formula --------------------------------------------------------------------
t_status "formula" 0 release formula "$S/out"
t_status "formula parses" 0 ruby -c "$R/Formula/bulletfarm.rb"
cat > "$S/brew.rb" <<'RUBY'
# The part of Homebrew's formula language the file uses: prints the stable URL
# and checksum for one system.
class Formula
  def self.method_missing(name, *args)
    puts "#{name} #{args.first}" if %i[url sha256 version].include?(name)
  end
  def self.respond_to_missing?(*)
    true
  end
  def self.head; end
  def self.test; end
  { on_macos: "darwin", on_linux: "linux", on_arm: "arm64", on_intel: "amd64" }.each do |name, value|
    define_singleton_method(name) { |&block| block.call if ENV["SYSTEM"].split("/").include?(value) }
  end
end
load ARGV[0]
RUBY
for system in darwin/arm64 darwin/amd64 linux/amd64 linux/arm64; do
  f="bulletfarm-$V-${system%/*}-${system#*/}.tar.gz"
  t_eq "formula for $system" "version $V
url https://github.com/npavlov/bulletfarm/releases/download/v$V/$f
sha256 $(awk -v f="$f" '$2 == f { print $1 }' "$S/out/bulletfarm-$V-checksums.txt")" \
    "$(SYSTEM="$system" ruby "$S/brew.rb" "$R/Formula/bulletfarm.rb" | grep -E '^(version|url|sha256) ')"
done
t_status "formula again" 0 release formula "$S/out"
t_eq "replaces the block, adds no second one" "1" "$(grep -c '^  version ' "$R/Formula/bulletfarm.rb")"
g checkout -q Formula

# --- publish --------------------------------------------------------------------
sed "s/^## $V.*/## $V - Unreleased/" "$R/CHANGELOG.md" > "$S/edit" && cp -f "$S/edit" "$R/CHANGELOG.md"
g diff --quiet || commit "Reopen the entry"
t_status "build with an undated entry" 0 release build --out "$S/undated"
t_status "undated changelog entry" 1 release publish "$S/undated" --yes
t_contains "asks for the date" "date the changelog entry" "$T_OUT"
sed "s/^## $V.*/## $V - 2030-01-02/" "$R/CHANGELOG.md" > "$S/edit" && cp -f "$S/edit" "$R/CHANGELOG.md"
commit "Date the entry"
t_status "archives of another commit" 1 release publish "$S/undated" --yes
t_status "build the release commit" 0 release build --out "$S/final"
t_status "no list of forbidden names" 1 release publish "$S/final" --yes
t_contains "says how to write one" ".identity-denylist" "$T_OUT"
printf 'initech\n' > "$R/.identity-denylist"
t_status "commit not on origin's main" 1 release publish "$S/final" --yes
t_contains "asks to push it" "push the release commit first" "$T_OUT"
g push -q origin main
t_status "without --yes" 0 release publish "$S/final"
t_contains "shows the tag" "git push origin refs/tags/v$V" "$T_OUT"
t_contains "says nothing happened" "nothing was published" "$T_OUT"
t_eq "no tag was made" "" "$(g tag)$(git -C "$O" for-each-ref refs/tags)"
t_eq "gh is still untouched" "no" "$([ -e "$S/gh.calls" ] && echo yes || echo no)"
t_status "with --yes" 0 release publish "$S/final" --yes
t_eq "the tag names the commit, on origin" "$(g rev-parse HEAD)" "$(git -C "$O" rev-parse "v$V^{commit}")"
t_contains "a draft release" "release create v$V --draft --verify-tag" "$(cat "$S/gh.calls")"
t_contains "with the archives" "bulletfarm-$V-linux-arm64.tar.gz" "$(cat "$S/gh.calls")"
t_contains "with the checksums" "bulletfarm-$V-checksums.txt" "$(cat "$S/gh.calls")"
t_not_contains "notes without the heading" "## $V" "$(cat "$S/notes")"
t_contains "notes are the changelog entry" "$(awk '/^## /{n++; next} n==1 && NF {print; exit}' "$R/CHANGELOG.md")" "$(cat "$S/notes")"
t_status "a second time" 1 release publish "$S/final" --yes
t_contains "the tag exists" "already has the tag" "$T_OUT"

t_done
