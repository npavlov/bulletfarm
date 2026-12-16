. "$(dirname "$0")/../helpers.sh"
# The CLI's words for a run are the panel's: runWords.test.ts reads the same cases.
cases="$T_ROOT/tests/fixtures/panel-words/runs.json"
while IFS=$'\t' read -r name want got; do
  t_eq "$name" "$want" "$got"
done < <(jq -r -L "$T_ROOT/lib" 'include "panel-words";
  .[] | (.run | rw_phase(.; null)) as $phase
  | [.name, "\(.state) / \(.waitingFor)", "\($phase | rw_word) / \(rw_waiting(.run; $phase))"] | @tsv' "$cases")
t_eq 'every case was read' "$(jq length "$cases")" "$T_COUNT"
t_done
