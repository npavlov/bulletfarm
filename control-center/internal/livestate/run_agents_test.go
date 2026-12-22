package livestate

import (
	"context"
	"errors"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

type fakeAttempts []store.UsageAttempt

func (f fakeAttempts) RunAttempts(context.Context, string) ([]store.UsageAttempt, error) {
	return f, nil
}

const (
	claimsSince = "--rig app bd list --all --include-ephemeral --has-metadata-key gc.session_id --created-after 2026-01-02T02:04:05Z --brief --skip-labels --limit 0 --json"
	drainsSince = "--rig app bd list --all --include-ephemeral --has-metadata-key gc.drain_member_id --created-after 2026-01-02T02:04:05Z --brief --skip-labels --limit 0 --json"
)

// runAgentsFake fakes one run with its claimed steps and records.
func runAgentsFake(root, claims, drains, records string) *gcexec.Fake {
	f := gcexec.NewFake()
	id := root[strings.Index(root, `"id":"`)+6:]
	id = id[:strings.Index(id, `"`)]
	f.Set("--rig app bd show --include-dependents --json --id="+id, "["+root+"]")
	f.Set(claimsSince, `{"issues":[`+claims+`]}`)
	f.Set(drainsSince, `{"issues":[`+drains+`]}`)
	f.Set("--rig app bd list --all --include-ephemeral --metadata-field bf.run_id="+id+" --brief --skip-labels --limit 0 --json", `{"issues":[`+records+`]}`)
	f.Set("--rig app session list --state open --json", `{"ok":true,"sessions":[
		{"id":"hq-2b","template":"app/bulletfarm.security","state":"active","last_active":"2026-01-02T05:10:00Z"},
		{"id":"hq-4b","template":"app/bulletfarm.reviewer-security","state":"active","last_active":"2026-01-02T05:10:00Z"}]}`)
	return f
}

// A feature's agents: a drained unit's step names no run, another run's agent
// is left out, the gate's verdict is the result, and a step gc reaped comes
// from the usage history.
func TestRunAgentsListsOnlyThisRunsAgents(t *testing.T) {
	root := `{"id":"app-1","title":"Feature: checkout","status":"open","issue_type":"convoy","created_at":"2026-01-02T03:04:05Z","metadata":{"bf.flow":"full","bf.phase":"implementing"}}`
	claims := strings.Join([]string{
		`{"id":"c-plan","status":"closed","assignee":"hq-1","closed_at":"2026-01-02T04:00:00Z","metadata":{"gc.session_id":"hq-1","bf.run_id":"app-1","gc.step_id":"plan","gc.attempt":"1","gc.claimed_at":"2026-01-02T03:10:00Z","gc.run_target":"app/bulletfarm.architect","gc.outcome":"pass"}}`,
		`{"id":"c-one","status":"closed","assignee":"hq-2a","closed_at":"2026-01-02T04:40:00Z","metadata":{"gc.session_id":"hq-2a","gc.root_bead_id":"wf-unit","gc.step_id":"implement","gc.attempt":"1","gc.claimed_at":"2026-01-02T04:10:00Z","gc.run_target":"app/bulletfarm.security","gc.outcome":"pass"}}`,
		`{"id":"c-two","status":"in_progress","assignee":"hq-2b","metadata":{"gc.session_id":"hq-2b","gc.root_bead_id":"wf-unit","gc.step_id":"implement","gc.attempt":"2","gc.claimed_at":"2026-01-02T04:50:00Z","gc.run_target":"app/bulletfarm.security"}}`,
		`{"id":"x-run","status":"in_progress","assignee":"hq-9","metadata":{"gc.session_id":"hq-9","bf.run_id":"app-9","gc.step_id":"plan","gc.run_target":"app/bulletfarm.architect"}}`,
		`{"id":"x-unit","status":"in_progress","assignee":"hq-8","metadata":{"gc.session_id":"hq-8","gc.root_bead_id":"wf-other","gc.step_id":"implement","gc.run_target":"app/bulletfarm.backend"}}`,
		`{"id":"x-control","status":"in_progress","metadata":{"gc.session_id":"hq-7","gc.kind":"ralph","bf.run_id":"app-1","gc.step_id":"implement"}}`,
	}, ",")
	drains := `{"id":"wf-unit","status":"open","metadata":{"gc.drain_member_id":"u-1"}},{"id":"wf-other","status":"open","metadata":{"gc.drain_member_id":"u-9"}}`
	records := `{"id":"u-1","status":"open","metadata":{"bf.run_id":"app-1","bf.unit_id":"checkout-recovery"}},` +
		`{"id":"g-1","status":"closed","metadata":{"bf.run_id":"app-1","bf.kind":"gate_attempt","bf.gate_iteration":"c-one","bf.gate_exit":"1"}}`
	f := runAgentsFake(root, claims, drains, records)
	f.Set("bd list --all --include-ephemeral --limit 0 --type session --id hq-0,hq-1,hq-2a,hq-2b --json",
		`[{"id":"hq-2b","metadata":{"provider":"claude","command":"claude --model fixture-large --effort high"}}]`)
	at := func(s string) time.Time { v, _ := time.Parse(time.RFC3339, s); return v }
	client := &Client{Runner: f, Rig: "app", Attempts: fakeAttempts{
		{ID: "c-plan", SessionID: "hq-1", Role: "architect", ClaimedAt: at("2026-01-02T03:10:00Z")},
		{ID: "gone", SessionID: "hq-0", Role: "app/bulletfarm.solo", UnitID: "old", ClaimedAt: at("2026-01-02T03:05:00Z"), ClosedAt: at("2026-01-02T03:06:00Z")},
	}}
	list, err := client.RunAgents(context.Background(), "app-1")
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, a := range list.Agents {
		ids = append(ids, a.Id)
	}
	if !slices.Equal(ids, []string{"c-two", "c-one", "c-plan", "gone"}) || list.WaitingFor != "" {
		t.Fatalf("agents %v, waiting for %q", ids, list.WaitingFor)
	}
	now := list.Agents[0]
	if !now.Running || now.Role != "security" || now.UnitId != "checkout-recovery" || now.Step != "implement" || now.Attempt != 2 || now.State != "active" ||
		now.Model != "fixture-large" || now.ModelSource != apigen.SettingConfigured || now.Effort != "high" || now.StartedAt == nil || now.LastActiveAt == nil || now.FinishedAt != nil {
		t.Fatalf("running agent = %+v", now)
	}
	// The gate refused the attempt the agent itself closed as passed.
	if failed := list.Agents[1]; failed.Running || failed.Result != "fail" || failed.FinishedAt == nil || failed.UnitId != "checkout-recovery" {
		t.Fatalf("finished agent = %+v", failed)
	}
	if old := list.Agents[3]; old.Role != "solo" || old.UnitId != "old" || old.Step != "" || old.Result != "" || old.FinishedAt == nil {
		t.Fatalf("agent from the usage history = %+v", old)
	}
}

// A Code Review's steps name their run in bf.review_id.
func TestRunAgentsOfAReview(t *testing.T) {
	root := `{"id":"app-r","title":"Review example/widgets #7","status":"in_progress","issue_type":"task","created_at":"2026-01-02T03:04:05Z","metadata":{"bf.review_watch":"github/github.com/example/widgets"}}`
	claims := `{"id":"r-sec","status":"in_progress","assignee":"hq-4b","metadata":{"gc.session_id":"hq-4b","bf.review_id":"app-r","bf.unit_id":"security","gc.step_id":"security","gc.run_target":"app/bulletfarm.reviewer-security"}}`
	f := runAgentsFake(root, claims, "", "")
	f.Set("bd list --all --include-ephemeral --limit 0 --type session --id hq-4b --json", "[]")
	list, err := (&Client{Runner: f, Rig: "app"}).RunAgents(context.Background(), "app-r")
	if err != nil || len(list.Agents) != 1 || !list.Agents[0].Running || list.Agents[0].UnitId != "security" {
		t.Fatalf("review agents = %+v, %v", list, err)
	}
}

// With no agent at work the list says what the run waits for.
func TestRunAgentsSaysWhatAnIdleRunWaitsFor(t *testing.T) {
	root := `{"id":"app-2","title":"Feature: carts","status":"open","issue_type":"convoy","created_at":"2026-01-02T03:04:05Z","metadata":{"bf.flow":"full","bf.phase":"awaiting_approval"}}`
	f := runAgentsFake(root, "", "", "")
	f.Set(beadQuery+"--metadata-field bf.run_id=app-2", "[]")
	list, err := (&Client{Runner: f, Rig: "app"}).RunAgents(context.Background(), "app-2")
	if err != nil || len(list.Agents) != 0 || list.WaitingFor != "Operator approval of the reviewed design" {
		t.Fatalf("idle run = %+v, %v", list, err)
	}
	for _, call := range f.Calls() {
		if strings.Contains(call, "session list") {
			t.Fatalf("read sessions with no agent at work: %s", call)
		}
	}
	if _, err := (&Client{Runner: f, Rig: "app"}).RunAgents(context.Background(), "../x"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("bad run id: %v", err)
	}
}
