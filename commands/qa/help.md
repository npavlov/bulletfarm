    bulletfarm --city CITY --rig RIG qa RUN [--json]
    bulletfarm --city CITY --rig RIG qa reports RUN [--json]

Start a separate hands-on check of a finished feature's published commit.
A concurrent request reuses its active QA run. After completion, another
request starts a new check. A finished QA run of the same revision that is
still open (done or blocked) is closed once the new start passes its checks;
the answer names both runs (`closedQaRunId` in JSON). A start refused by its checks records nothing.
One that fails after recording its QA run names it: run qa again to retry
it, or abort it with bulletfarm abort QA_RUN. Reports lists each QA run and its observations. A run whose record is incomplete or in
an older format is still listed: an unknown state reads as `unknown`, parts that cannot be
read are left out, and `recordProblem` says what is wrong.
