# Migrations schema review

Compare the old and new persisted or serialized representation, the migration path and each affected reader and writer. Consider records already in use, mixed-version operation and interrupted upgrades. Identify a supported starting state, the transition and the field or invariant that stops a reader or writer from working.
