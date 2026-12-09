    bulletfarm --city CITY --rig RIG env start|stop|status RUN [--json]

Start checks the run's confirmed project profile and waits until the local
build is healthy. Status shows the host URL and the latest log lines.
Stop releases the port and removes the preview's temporary data.

Run the control center for the selected city and rig. The CLI finds it through
the address it records in the city; BULLETFARM_API_URL selects another one.
