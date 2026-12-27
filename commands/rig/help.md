Manage the city's registered repositories.

  bulletfarm rig list [--json]
  bulletfarm rig add PATH [--name NAME] [--repo NAMESPACE/PROJECT] [--yes]
  bulletfarm rig remove NAME

Add uses the same rig settings, prompts and environment variables as init:
--name (or --rig-name), --default-branch, --worktree-base, --forge, --host,
--repo and --mode, each defaulting as init describes. A worktree base under a
temporary directory needs --allow-temporary, as in init. With --yes it applies
them without prompting. Existing cities already have a default harness. Add
adopts a detached rig's existing bead store. Like init, add takes a
separate clone of a project that tracks .beads/ in git and refuses a checkout
whose tracked .beads/ is in use. Remove accepts the rig name or an
explicit --rig selector and detaches the binding and the rig's settings in
.gc/bulletfarm.conf. The checkout, bead store and worktrees stay on disk.
Only list supports --json.

The control center's Settings › Rigs and its MCP tools (list_rigs, add_rig,
remove_rig) run these same commands; the control center serves one rig,
chosen when it starts (`bulletfarm-cc serve -rig NAME`).
