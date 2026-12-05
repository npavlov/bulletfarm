# bulletfarm qa-sweep

```
bulletfarm qa-sweep qa-NAME
```

Run one sweep of an enabled QA order. The first observation establishes state;
a change already ready for review is not dispatched. A previously observed
draft becoming ready starts Manual QA for the matching finished feature at its
pinned published revision. Repeat delivery for the same change and revision is
deduplicated. Disabled orders do not contact the forge.
