# Migrations schema review

Compare the old and new persisted or serialized representation, the migration path and each affected reader and writer. Consider records already in use, mixed-version operation and interrupted upgrades. Identify a supported starting state, the transition and the field or invariant that stops a reader or writer from working.

List each invariant the change states for stored data, such as a final or irreversible state, an append-only record, uniqueness or ownership. Find where it is enforced. When only application code enforces it while the store already enforces comparable invariants, or another writer (a sibling code path, a second service, a maintenance job) can reach the same rows, report the write that would break it and the constraint or guard that would stop it.
