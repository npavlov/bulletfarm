bulletfarm network [status|local|lan] [--json]

Show the running control center's current and next listen addresses.
local selects loopback. lan makes the service listen on all IPv4 interfaces
on port 7788 after restart. Remote requests require device pairing and are
refused until pairing is available. An explicit startup address takes
precedence. Set BULLETFARM_API_URL for a service on another loopback port.
