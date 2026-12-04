    bulletfarm --city CITY --rig RIG agents list [--state STATE] [--json]
    bulletfarm --city CITY --rig RIG agents show SESSION [--json]
    bulletfarm --city CITY --rig RIG agents stop SESSION [--json]
    bulletfarm --city CITY --rig RIG agents attach SESSION

The list defaults to all states. Use --state active, asleep, suspended or
closed to narrow it, or use another native lifecycle state.

Use the durable session ID from the list. Show includes the agent's current
assignment when available. Stop suspends that session in Gas City. Attach
opens its existing live tmux session read-only on the host. Detach with the
tmux prefix and d. The local panel opens a separate host terminal window.
