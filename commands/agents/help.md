    bulletfarm --city CITY --rig RIG agents list [--state STATE] [--json]
    bulletfarm --city CITY --rig RIG agents list --run RUN [--json]
    bulletfarm --city CITY --rig RIG agents show SESSION [--json]
    bulletfarm --city CITY --rig RIG agents stop SESSION [--json]
    bulletfarm --city CITY --rig RIG agents attach SESSION [--json]

The list defaults to all states. Use --state active, asleep, suspended or
closed to narrow it, or use another native lifecycle state.

With --run the list holds the agents of one run, whatever its type: one row
for each step an agent took, those running first, then the finished ones with
their time and result. When none is running it says what the run waits for.

Use the durable session ID from the list. Show includes the agent's current
assignment when available.

MODEL and EFFORT are what the session runs with, each marked with its
source: "recorded" is the latest value its transcript recorded (read by the
control center's usage import), "configured" the value of the command gc
launched it with, used until a response is recorded or when the control
center's database is not available. Stop suspends that session in Gas City. Attach
opens its existing live tmux session read-only on the host. Detach with the
tmux prefix and d. The local panel opens a separate host terminal window. With
--json nothing is attached: it prints the checked tmux session, which the
panel's read-only console reads.
