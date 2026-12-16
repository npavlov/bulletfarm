# Correctness review

Trace the affected behavior from a caller to the changed implementation. Check the documented contract, valid boundary cases, error propagation and defaults. Compare the changed path with a working sibling or an existing test. Report the first point at which the actual result differs from the expected behavior.

When the change adds logic the codebase already has, such as a validation, a calculation or a state mapping, compare the two. Report the copy only when they already disagree, or when you can name a supported case in which changing one alone gives a wrong result. Cite both locations and suggest the existing code to call. Similar-looking code without such a consequence is not a finding.

## Contracts between components

Review every entry in the triage `contracts` list, and any other producer or consumer of a message or API that the diff adds or changes. The caller to trace is the other component, so read both ends.

1. List each outcome the receiving end can produce: success, a duplicate or replayed delivery, invalid input, an unknown or unsupported message type or version, a conflict, a failed dependency, and every fallback, default or catch-all branch. Note the status code, error code or result each one returns.
2. Find how the sending end classifies each of those results: done, retry later, give up (park, dead-letter, drop) or report to its own caller. Read its retry policy and its limits.
3. Decide for each outcome whether retrying can change it. Report a mismatch:
   - a failure that is the same on every attempt (invalid content, an unknown type, a rejected constraint, a branch the code cannot handle) answered with a result the sender retries, so the delivery repeats until a limit or forever and later work may wait behind it;
   - a temporary failure answered with a result the sender treats as final, so the delivery is lost or needs a person;
   - an unknown type or field silently accepted, dropped or reported as success;
   - a repeated delivery that is not idempotent at the receiver;
   - a result that contradicts the documented contract or the sibling paths that handle the same kind of failure.

Cite the receiver's branch and the sender's classification of its result. The impact is what happens to the delivery and to the work behind it.
