#!/usr/bin/env bash
# Build a private copy of this checkout, then publish its binaries together.
set -euo pipefail
source_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
prefix="${HOME}/.local"
case "$#" in
  0) ;;
  2) if [ "$1" = --prefix ] && [ -n "$2" ]; then prefix="$2"; else echo "usage: tools/install.sh [--prefix DIR]" >&2; exit 2; fi ;;
  *) echo "usage: tools/install.sh [--prefix DIR]" >&2; exit 2 ;;
esac
for tool in go node pnpm make ruby git; do
  command -v "$tool" >/dev/null || { echo "install: install $tool and retry" >&2; exit 1; }
done
mkdir -p "$prefix"
prefix="$(cd "$prefix" && pwd -P)"
root="$prefix/libexec/bulletfarm"
mkdir -p "$root" "$prefix/bin"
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
# Build in a clean tree: local node_modules, generated bundles and ignored
# files are excluded from the dependency and bundle directories.
mkdir -p "$build/control-center"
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
make -C "$build/control-center" build
for item in pack.toml agents bin city commands formulas lib orders template-fragments; do
  if [ -e "$source_dir/$item" ]; then cp -Rf "$source_dir/$item" "$stage/"; fi
done
cp -f "$build/control-center/bin/bulletfarm-cc" "$stage/bin/"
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
printf 'Installed in %s/bin. Run bulletfarm doctor to check the host.\n' "$prefix"
