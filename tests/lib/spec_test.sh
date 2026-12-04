. "$(dirname "$0")/../helpers.sh"
t_scratch
rig="$T_SCRATCH/rig"; tree="$T_SCRATCH/tree"
git init -q "$rig"
mkdir -p "$rig/specs/report" "$rig/notes"
printf 'A feature\n' > "$rig/specs/report/source.md"
printf '\000\001' > "$rig/specs/report/sample.img"
printf 'Ordering matters.\n' > "$rig/notes/ordering.md"
git -C "$rig" add . && git -C "$rig" -c user.name=Example -c user.email=fixture@example.invalid commit -qm Seed
git -C "$rig" worktree add -qb bulletfarm/run-demo "$tree"
resolve() {
  ruby --disable-gems -r "$T_ROOT/lib/spec.rb" -e 'spec=RunSpec.new(ARGV[0],ARGV[2],"HEAD"); spec.prepare(ARGV[1],ARGV[3]); puts spec.directory(ARGV[3])' "$rig" "$tree" "$1" "${2:-demo}"
}
t_status 'existing spec directory' 0 resolve specs/report
t_eq 'original folder preserved' specs/report "$T_OUT"
t_status 'standalone Markdown file' 0 resolve notes/ordering.md
t_eq 'one-file folder in run commit' 'Ordering matters.' "$(git -C "$tree" show HEAD:specs/demo/ordering.md)"
t_status 'source link without a fetch' 0 resolve https://example.invalid/issues/4 demo-link
t_eq 'link committed into assigned worktree' 'https://example.invalid/issues/4' "$(git -C "$tree" show HEAD:specs/demo-link/source.md)"
for url in https://github.com/example/widgets/issues/4 https://gitlab.com/example/widgets/-/issues/4; do
  host="${url#https://}"; host="${host%%.*}"
  t_status "$host issue is a local spec reference" 0 resolve "$url" "$host-example"
  t_eq "$host source preserves the exact URL" "$url" "$(git -C "$tree" show "HEAD:specs/$host-example/source.md")"
done
t_status 'safe retry' 0 resolve https://example.invalid/issues/4 demo-link
t_status 'detect collision when previous link differs' 1 resolve https://example.invalid/issues/5 demo-link
t_status 'outside the rig' 1 resolve ../outside
t_status 'missing spec' 1 resolve specs/absent
t_status 'standalone image needs a folder' 1 resolve specs/report/sample.img
t_status 'prevent embedded credentials' 1 resolve https://user:token@example.invalid/private
t_eq 'rig checkout still clean' '' "$(git -C "$rig" status --porcelain)"
t_done
