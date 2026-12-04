    bulletfarm --city CITY --rig RIG qa RUN [--json]
    bulletfarm --city CITY --rig RIG qa reports RUN [--json]

Start a separate hands-on check of a finished feature's published commit.
A concurrent request reuses its active QA run. After completion, another
request starts a new check. Reports lists each QA run and its observations.
