    bulletfarm doctor [--city DIR] [--rig NAME] [--json]

Check the local tools, Dolt's author identity (gc needs one to create a
store) and the selected harness and forge, without starting an agent. Each failed check includes a suggested fix. Before creating a
city, the defaults are Claude Code and GitHub. BULLETFARM_FORGE selects
github or gitlab. With a city the doctor uses its provider and rig settings, and checks the
Bullet Farm pack the city names (city-pack).
Run preflight for the city's stores, bindings and worktree checks.
