# Spec: notes command for an invented CLI

Add a `notes` subcommand that stores short notes on disk and serves them over
HTTP. (An invented example project; only the plan section matters here.)

## Plan

Written by the architect into this same file. One line per unit; one line in
total means a single model implements the whole spec.

```roster
# id     | title                                   | needs
storage  | Store notes as files under --notes-dir  |
handlers | Serve notes over HTTP                   | storage
cli      | Add the --notes-dir flag                |
```
