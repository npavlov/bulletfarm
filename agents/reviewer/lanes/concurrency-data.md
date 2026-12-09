# Concurrency data review

Trace overlapping calls, retries and interruptions through the changed state transitions. Identify what is shared, where ownership changes, and how a partial write is recovered. For a finding, describe a concrete ordering of legitimate operations that yields a lost update, inconsistent state, or unintended duplicate effect.

For a message or request that a sender retries, read the sender's retry policy and check that the receiver tolerates every repeat and reordering that policy allows, including a retry after the receiver committed but before the sender saw the answer.
