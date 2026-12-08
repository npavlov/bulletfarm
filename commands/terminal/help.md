    bulletfarm --city CITY --rig RIG terminal RUN [--open shell|claude|codex|ide] [--json]

Open or attach to a plain tmux session in the run's assigned worktree.
From inside tmux the current client switches to that session.

--open shell, claude or codex first opens a new window in the session: a
shell, or the harness program (the `command` of the harness in the city's
providers.toml, else its name; no model is chosen). A harness window keeps
a shell after the harness exits. --open ide opens a desktop IDE on the
worktree folder instead of attaching: BULLETFARM_IDE names the program,
otherwise antigravity, then code.

--json prepares the session (and the window) without attaching and prints
its name, worktree and tmux socket. The local panel uses it before showing
the session in its browser tab, and --desktop to open a host terminal
window. Terminal data reaches only the local panel on this machine, over a
loopback connection; it is never served to another device and has no MCP
tool.
