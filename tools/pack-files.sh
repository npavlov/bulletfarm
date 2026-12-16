# shellcheck shell=bash
# tools/pack-files.sh — what an installed Bullet Farm consists of, relative to
# the repository root. tools/install.sh copies these paths and tools/release.sh
# puts them in every release archive; bin/bulletfarm-cc, the built control
# center, joins them in both. A path that does not exist yet is skipped.
#
# docs/ is part of the pack at run time: agent prompts read guides from it
# ({{ .ConfigDir }}/docs/...). tests/pack/layout_test.sh checks that every path
# a prompt names this way is covered here.
BF_PACK_FILES="pack.toml agents bin city commands formulas lib orders template-fragments docs
LICENSE CHANGELOG.md README.md tools/install.sh tools/pack-files.sh"
