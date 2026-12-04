# Correctness review

Trace the affected behavior from a caller to the changed implementation. Check the documented contract, valid boundary cases, error propagation and defaults. Compare the changed path with a working sibling or an existing test. Report the first point at which the actual result differs from the expected behavior.
