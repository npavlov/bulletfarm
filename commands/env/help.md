    bulletfarm --city CITY --rig RIG env start|stop|status RUN [--json]

Start checks the run's confirmed project profile and waits until the local
build is healthy. Status shows the host URL and the latest log lines.
Stop releases the port and removes the preview's temporary data.

Run the control center for the selected city and rig. Set BULLETFARM_API_URL
to its loopback HTTP origin when it uses another port.
