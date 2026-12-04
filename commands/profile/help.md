Review the rig's project profile.

  bulletfarm profile show [--json]
  bulletfarm profile edit [--file PATH]
  bulletfarm profile verify [--json]
  bulletfarm profile approve
  bulletfarm profile discover

Show displays the current candidate and the verification results from the
same profile bytes. Edit opens $VISUAL or $EDITOR, or imports --file into
the draft. Verify runs the candidate commands in a disposable worktree.
Approve installs those exact verified bytes in the rig's .bulletfarm/profile.toml.
Commit that file in the project to make it available to future run worktrees.
Discover queues the setup scout on the city's selected rig.

Use --city and --rig to select a rig. Setup queues discovery when the rig has
a commit and no existing profile. Start the city to let the scout run.
