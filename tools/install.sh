#!/usr/bin/env bash
# tools/install.sh [--prefix DIR] — install Bullet Farm under DIR (default
# ~/.local), with bulletfarm and bulletfarm-cc in DIR/bin.
#
# From a checkout it builds a private copy first. From an unpacked release
# archive, which holds bin/bulletfarm-cc and no control-center/ sources, it
# installs what is there and needs no build tools.
set -euo pipefail
source_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=tools/pack-files.sh
. "$source_dir/tools/pack-files.sh"
prefix="${HOME}/.local"
case "$#" in
  0) ;;
  2) if [ "$1" = --prefix ] && [ -n "$2" ]; then prefix="$2"; else echo "usage: tools/install.sh [--prefix DIR]" >&2; exit 2; fi ;;
  *) echo "usage: tools/install.sh [--prefix DIR]" >&2; exit 2 ;;
esac
prebuilt=0 tools="go node pnpm make ruby git"
if [ ! -d "$source_dir/control-center" ] && [ -f "$source_dir/bin/bulletfarm-cc" ]; then
  prebuilt=1 tools=ruby
  "$source_dir/bin/bulletfarm-cc" version >/dev/null 2>&1 || {
    echo "install: $source_dir/bin/bulletfarm-cc does not run on this machine ($(uname -s) $(uname -m)): download the archive for this system; on macOS see docs/install.md about quarantined downloads" >&2; exit 1;
  }
fi
for tool in $tools; do
  command -v "$tool" >/dev/null || { echo "install: install $tool and retry" >&2; exit 1; }
done
mkdir -p "$prefix"
prefix="$(cd "$prefix" && pwd -P)"
root="$prefix/libexec/bulletfarm"
mkdir -p "$root" "$prefix/bin"
previous=""
if [ -x "$root/current/bin/bulletfarm" ]; then previous="$("$root/current/bin/bulletfarm" --version | sed 's/ (.*//')" || true; fi
for name in bulletfarm bulletfarm-cc; do
  link="$prefix/bin/$name"
  if [ -e "$link" ] || [ -L "$link" ]; then
    [ -L "$link" ] && [ "$(readlink "$link")" = "../libexec/bulletfarm/current/bin/$name" ] || {
      echo "install: existing $link belongs to another installation" >&2; exit 1;
    }
  fi
done
build="$(mktemp -d "${TMPDIR:-/tmp}/bf-install.XXXXXX")"
stage="$(mktemp -d "$root/build.XXXXXX")"
cleanup() {
  rm -rf "$build"
  if [ -n "$stage" ]; then rm -rf "$stage"; fi
}
trap cleanup EXIT
if [ "$prebuilt" -eq 0 ]; then
  # Build in a clean tree: local node_modules, generated bundles and ignored
  # files are excluded from the dependency and bundle directories.
  mkdir -p "$build/control-center"
  cp -f "$source_dir/pack.toml" "$build/pack.toml"
  cp -Rf "$source_dir/brand" "$build/brand"
  for item in api cmd internal web go.mod go.sum Makefile; do
    case "$item" in
      web|internal)
        (cd "$source_dir/control-center" && tar --exclude=node_modules --exclude=dist -cf - "$item") | (cd "$build/control-center" && tar -xf -) ;;
      *) cp -Rf "$source_dir/control-center/$item" "$build/control-center/" ;;
    esac
  done
  mkdir -p "$build/control-center/internal/webui/dist"
  (cd "$build/control-center/web" && pnpm install --frozen-lockfile && pnpm build)
  # The private copy is no Git checkout, so name the commit it came from.
  commit="" dirty=""
  if [ -e "$source_dir/.git" ]; then
    commit="$(git -C "$source_dir" rev-parse HEAD)"
    case "$(git -C "$source_dir" describe --always --dirty --exclude='*')" in *-dirty) dirty="+dirty" ;; esac
  fi
  make -C "$build/control-center" build COMMIT="$commit" DIRTY="$dirty"
fi
for item in $BF_PACK_FILES; do
  [ -e "$source_dir/$item" ] || continue
  mkdir -p "$(dirname "$stage/$item")"
  cp -Rf "$source_dir/$item" "$stage/$item"
done
if [ "$prebuilt" -eq 0 ]; then
  cp -f "$build/control-center/bin/bulletfarm-cc" "$stage/bin/"
elif [ -f "$source_dir/THIRD_PARTY_NOTICES.md" ]; then
  cp -f "$source_dir/THIRD_PARTY_NOTICES.md" "$stage/"
fi
"$stage/bin/bulletfarm" --help >/dev/null
"$stage/bin/bulletfarm-cc" version >/dev/null

chmod 755 "$stage"
# Publish a complete build through one atomic pointer. City configs can
# still reference an earlier build by its absolute path.
ruby - "$prefix" "$stage" <<'RUBY'
prefix, stage = ARGV
root = File.dirname(stage)
%w[bulletfarm bulletfarm-cc].each do |name|
  link = File.join(prefix, "bin", name)
  target = "../libexec/bulletfarm/current/bin/#{name}"
  begin
    File.symlink(target, link)
  rescue Errno::EEXIST
    raise unless File.symlink?(link) && File.readlink(link) == target
  end
end
pointer = File.join(root, ".current-#{Process.pid}")
begin
  File.symlink(File.basename(stage), pointer)
  File.rename(pointer, File.join(root, "current"))
ensure
  File.unlink(pointer) if File.symlink?(pointer)
end
RUBY
stage=""
printf 'Installed %s in %s/bin. Run bulletfarm doctor to check the host.\n' \
  "$("$prefix/bin/bulletfarm" --version | sed 's/ (.*//')" "$prefix"
if [ -n "$previous" ]; then
  cat <<EOF

It replaces $previous. The commands and gates of every city that follows this
installation use the new version from now on; the agents of a running city do
when it reloads. For each city, once its runs have finished:
  bulletfarm --city CITY upgrade-city
EOF
fi
