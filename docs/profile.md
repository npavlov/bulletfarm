# Project profile

The rig keeps its build and verification instructions in
`.bulletfarm/profile.toml`. Store it with the project so that a worktree
sees the profile for the revision it checks. The profile lists the project's
languages, names areas of the repository and records the commands the
project uses. Each rig supplies its own commands.

```toml
schema = 1
languages = ["Go", "Markdown"]

[surfaces]
service = ["service/**", "checks/service/**"]
manual = ["manual/**"]

[commands]
build = "./scripts/build"
test = "./scripts/check --all"
lint = "./scripts/inspect"
```

| Field | Value |
|---|---|
| `schema` | Integer format version. The current version is 1. |
| `languages` | A list of distinct, nonempty language names. Use an empty list for a rig without source languages. |
| `[surfaces]` | At least one named area. Each bare key names an area and maps to a nonempty list of distinct paths or globs relative to the repository root. For example, `service/**` covers files beneath `service/`. |
| `[commands]` | Shell command strings run from the worktree root. Supported keys are `build`, `test`, `lint`, `typecheck`, `format`, `start` and `stop`. Omit operations the rig does not provide. Keep the table even if it is empty. |

Use bare keys, table headers, quoted strings and arrays of quoted strings.
The reader accepts comments, single- or double-quoted strings, multiline
arrays and trailing commas in arrays. It reports duplicate definitions,
unknown keys, unsupported versions and invalid values. Surface paths may
contain spaces and wildcards. Absolute paths, empty path components and
`.` or `..` components are invalid.

From the pack checkout, run the schema checker or print the parsed profile:

```bash
bash lib/profile.sh validate /path/to/rig/.bulletfarm/profile.toml
bash lib/profile.sh json /path/to/rig/.bulletfarm/profile.toml
```

The shell functions `bf_profile_validate FILE` and `bf_profile_json FILE`
provide the same operations to gates and setup commands. Both return 0 on
success, 1 for an invalid profile and 2 when the file is unavailable or
the checker cannot run. Reading a profile leaves every command as data.
