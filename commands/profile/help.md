Review the rig's project profile.

  bulletfarm profile show [--json]
  bulletfarm profile edit [--file PATH] [--if-sha256 DIGEST] [--json]
  bulletfarm profile verify [--background] [--json]
  bulletfarm profile approve [--if-sha256 DIGEST] [--json]
  bulletfarm profile discover [--json]

Show displays the current candidate and the verification results from the
same profile bytes. Edit opens $VISUAL or $EDITOR, or imports --file into
the draft. Verify runs the candidate commands in a disposable worktree;
with --background it returns at once and show follows it. The commands run in
the environment of a gate: HOME is the city, and programs come from the PATH the
city records for its gates, to which verify adds the PATH of your shell. Approve installs
those exact verified bytes in the rig's .bulletfarm/profile.toml. Commit
that file in the project to make it available to future run worktrees.
Show, verify and approve warn when a command names a path of this machine: it is
published with that file and fails elsewhere. They refuse nothing for it.
Approval applies to runs dispatched afterwards: a run in progress keeps
the profile it started with, recorded on the run at dispatch.
Discover queues the setup scout on the city's selected rig; the scout
spends tokens.

--if-sha256 refuses an edit or approval when the displayed profile no
longer has that digest (profile_sha256 in show --json). With --json, edit,
approve, discover and verify --background print the same document as
show --json, with a message.

Use --city and --rig to select a rig. Setup queues discovery when the rig has
a commit and no existing profile. Start the city to let the scout run.
