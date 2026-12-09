bulletfarm network [status|local|lan] [--json]

Show the running control center's current and next listen addresses.
local selects loopback. lan makes the service listen on all IPv4 interfaces
on port 7788 after restart. Remote requests require device pairing. An explicit startup address takes
precedence. The control center is the one serving the selected city (--city).
