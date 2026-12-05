# Browser observations are bound to one planned scenario and attempt. This is
# an offline recorder contract; it does not claim to execute Playwright MCP.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
dir="$city/.gc/bulletfarm/receipts/demo-qa"
mkdir -p "$dir"
printf '%s\n' '{"criteria":["Saving shows the saved value."]}' > "$dir/criteria.json"
action='Click Save and inspect the saved-value notification'
jq -n --arg action "$action" '{scenarios:[{id:"keyboard-save",criterion:"Saving shows the saved value.",driver:"browser",action:$action,expected:"The notification contains the saved value."}]}' > "$dir/plan.json"
ruby --disable-gems -rbase64 -e 'File.binwrite(ARGV.fetch(0), Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))' "$T_SCRATCH/source.png"

record() {
  ruby --disable-gems -r "$T_ROOT/commands/qa/browser.rb" -e '
    class Preview
      def status
        {"state"=>"running", "url"=>"http://127.0.0.1:43117"}
      end
    end
    puts JSON.generate(QABrowserObservation.run(*ARGV))
  ' "$@"
}

t_status 'planned browser observation and screenshot are recorded' 0 \
  record "$city" demo demo-qa keyboard-save demo-step 3 "$action" 'The notification contains Fixture.' "$T_SCRATCH/source.png"
printf '%s\n' "$T_OUT" > "$T_SCRATCH/result.json"
t_status 'scenario, bead, attempt, action and preview are bound' 0 jq -e \
  --arg action "$action" '.scenario_id=="keyboard-save" and .bead_id=="demo-step" and .attempt==3 and .action==$action and .origin=="http://127.0.0.1:43117"' "$T_SCRATCH/result.json"
t_status 'agent observation and Playwright artifact have distinct sources' 0 jq -e \
  '.observation_source=="agent-attestation" and .screenshot.source=="playwright-mcp-artifact"' "$T_SCRATCH/result.json"
evidence="$(jq -r '.screenshot.path' "$T_SCRATCH/result.json")"
t_status 'screenshot is copied into QA evidence storage' 0 test -f "$dir/$evidence"
t_eq 'stored screenshot retains its digest' "$(shasum -a 256 "$T_SCRATCH/source.png" | cut -d' ' -f1)" "$(jq -r '.screenshot.sha256' "$T_SCRATCH/result.json")"
t_eq 'recorded digest matches the copied artifact' "$(shasum -a 256 "$dir/$evidence" | cut -d' ' -f1)" "$(jq -r '.screenshot.sha256' "$T_SCRATCH/result.json")"
t_status 'interaction trace contains the same bound evidence' 0 jq -e \
  --slurpfile result "$T_SCRATCH/result.json" '. == $result[0]' "$dir/interactions.jsonl"

before="$(wc -l < "$dir/interactions.jsonl")"
t_status 'a different browser action is refused' 1 \
  record "$city" demo demo-qa keyboard-save demo-step 3 'Click Cancel' 'No notification appeared.' "$T_SCRATCH/source.png"
t_contains 'action mismatch explains the planning violation' 'planned scenario and action' "$T_OUT"
t_status 'an unplanned browser scenario is refused' 1 \
  record "$city" demo demo-qa another-scenario demo-step 3 "$action" 'The notification contains Fixture.'
t_eq 'refused evidence is not appended to the trace' "$before" "$(wc -l < "$dir/interactions.jsonl")"

t_done
