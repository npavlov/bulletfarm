# bulletfarm qa-order

Configure a city AI Manual QA automation. Each `qa-*.toml` order watches one
GitHub repository or GitLab project. An enabled order starts QA only when a
previously observed draft change becomes ready for review.

```
bulletfarm qa-order list [--json]
bulletfarm qa-order create qa-NAME --forge github|gitlab --repository OWNER/NAME
bulletfarm qa-order create qa-NAME --settings JSON
bulletfarm qa-order create qa-NAME --file FILE
bulletfarm qa-order edit qa-NAME --settings JSON
bulletfarm qa-order edit qa-NAME --file FILE
bulletfarm qa-order enable qa-NAME
bulletfarm qa-order disable qa-NAME
bulletfarm qa-order remove qa-NAME
```

Settings contain `forge`, `repository`, optional `host`, `rig`, `description`,
`interval`, and `timeout`. Creation always saves the automation disabled; edits
preserve its enabled state. Changes are validated with every other QA order,
then atomically renamed into the city's `orders/` directory.

The same repository may have one Code Review order and one QA order. Duplicate
QA watches for the same forge, host and repository are rejected.
