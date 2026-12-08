# Contract: operator surfaces say Code Review without breaking legacy identifiers.
. "$(dirname "$0")/../helpers.sh"
cd "$T_ROOT" || exit 1

operator_text="$(cat commands/review/help.md commands/review/command.toml \
  commands/review-history/help.md commands/review-history/command.toml \
  commands/review-sweep/help.md commands/review-sweep/command.toml \
  commands/order/help.md commands/order/command.toml \
  control-center/internal/mcpserver/server.go control-center/api/openapi.yaml \
  control-center/web/src/screens/ReviewHistory.tsx \
  control-center/web/src/screens/CodeReviewWizard.tsx \
  control-center/web/src/screens/AutomationRules.tsx \
  control-center/web/src/screens/ReviewPauseBanners.tsx)"
t_not_contains 'former display name is absent from operator surfaces' 'Witness' "$operator_text"
t_contains 'one-off CLI names Code Review' 'immediate Code Review' "$(cat commands/review/help.md)"
t_contains 'manual MCP action names Code Review' 'manual Code Review' "$(cat control-center/internal/mcpserver/server.go)"
t_contains 'review history uses the product name' 'Completed Code Review reviews' "$(cat control-center/web/src/screens/ReviewHistory.tsx)"
t_contains 'generated asset has the product accessibility label' 'aria-label="Code Review"><title>Code Review</title>' "$(cat brand/icon-witness.svg)"
t_contains 'legacy bookmark remains compatible' '[/^witness(' "$(cat control-center/web/src/routes.ts)"
t_contains 'legacy budget identifier remains compatible' 'run|day|witness' "$(cat commands/budget/help.md)"
t_status 'generated brand assets are current' 0 python3 -c \
  'import runpy, pathlib; ns=runpy.run_path("brand/generate.py"); p=pathlib.Path("brand"); assert all((p/n).read_text()==c for n,c in ns["build"]().items())'
t_done
