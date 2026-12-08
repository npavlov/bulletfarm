Manage the city's registered repositories.

  bulletfarm rig list [--json]
  bulletfarm rig add PATH [--name NAME] [--repo NAMESPACE/PROJECT] [--yes]
  bulletfarm rig remove NAME

Add uses the same rig settings, prompts and environment variables as init.
Existing cities already have a default harness. Add adopts a detached rig's
existing bead store. Like init, add refuses a repository that tracks .beads/
in git. Remove accepts the rig name or an explicit --rig
selector and detaches the binding. The checkout, bead store and worktrees
stay on disk. Only list supports --json.
