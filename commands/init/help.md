Set up a new city and its first rig. Run `bulletfarm init` and answer the
prompts. Use `--city DIR` to select the new city's directory and `--rig PATH`
to select the repository. Review the summary and enter yes to create the
city and bind the rig. Entering no or ending input cancels setup.

The worktree base must be outside the rig. The default branch, worktree
base, forge, repository and run mode are saved per rig in the city's
.gc/bulletfarm.conf. The default harness is in city.toml.
