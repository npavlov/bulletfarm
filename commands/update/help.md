    bulletfarm --city CITY --rig RIG update RUN [--check] [--json]

Merge the latest target branch into a finished run whose PR or MR is still
open, check the result and publish it to the same change. This also brings in
a project profile approved since the run started, once it is committed on the
target branch.

A clean merge needs no agent and spends no tokens. When paths conflict, the
Integrator (full flow) or Solo (direct flow) resolves the merge, which spends
tokens. The profile's checks and final checks run on the merged revision
before anything is pushed; the push adds commits and never rewrites the
branch. The run keeps its recorded starting commit.

An open run, an aborted one and one whose change is merged or closed are
refused with the reason. When the merged revision fails its checks, the change
keeps its published revision and `bulletfarm resume RUN` continues: after a
repair committed by hand in the run worktree the gate runs again with no
agent, otherwise the agent repairs the merge.

--check changes nothing. It fetches the target branch and says how many commits
the run is behind, which files both sides change, the base the verification
belongs to, what an update does to the profile, and whether an update and a
local build can start. When origin cannot be read, how far behind is unknown,
with the reason.
