package livestate

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestQADetailIncludesPinnedPlanAndVerifiedResults(t *testing.T) {
	city := t.TempDir()
	dir := filepath.Join(city, ".gc", "bulletfarm", "receipts", "qa-one")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	const head = "0123456789012345678901234567890123456789"
	plan := []byte(`{"source_run_id":"feature-one","run_id":"qa-one","head_sha":"` + head + `","scenarios":[{"id":"saved-value","criterion":"Shows the saved value.","driver":"http","action":"GET /item","expected":"The saved value is returned."}]}`)
	path := filepath.Join(dir, "plan.json")
	if err := os.WriteFile(path, plan, 0o600); err != nil {
		t.Fatal(err)
	}
	digest := sha256.Sum256(plan)
	report := `{"source_run_id":"feature-one","run_id":"qa-one","head_sha":"` + head + `","summary":"One criterion passed.","criteria":[{"scenario_id":"saved-value","criterion":"Shows the saved value.","result":"pass","action":"GET /item","evidence":"Response contained the saved value.","interaction_ids":["0123456789abcdef01234567"]}]}`
	root := runBead{ID: "qa-one", Meta: beadFields{
		"bf.qa_source": "feature-one", "bf.qa_head": head, "bf.qa_state": "done",
		"bf.qa_plan": path, "bf.qa_plan_sha256": hex.EncodeToString(digest[:]), "bf.qa_report": report,
	}}
	detail := apigen.RunDetail{Run: apigen.Run{Id: "qa-one", Kind: "qa"}}
	if err := (&Client{CityDir: city, Rig: "demo"}).setQADetail(&detail, root); err != nil {
		t.Fatal(err)
	}
	if detail.Qa.SourceRunId != "feature-one" || detail.Qa.HeadSha != head || detail.PublishedHead != head || len(detail.Qa.Plan) != 1 || len(detail.Qa.Criteria) != 1 {
		t.Fatalf("QA detail = %+v", detail.Qa)
	}
	if detail.Qa.Plan[0].Id != "saved-value" || detail.Qa.Criteria[0].Result != "pass" || detail.Qa.Criteria[0].Evidence == "" {
		t.Fatalf("QA evidence = %+v", detail.Qa)
	}
	if detail.Qa.RecordProblem != "" {
		t.Fatalf("a complete record has no problem: %q", detail.Qa.RecordProblem)
	}
}

// An older-format QA record (a state this version does not know, no tested
// revision, a report naming another revision) still opens the run. The
// unknown state reads as such, the unverifiable report is left out, and the
// problem is named precisely rather than reported as a Gas City failure.
func TestQADetailDegradesOnMalformedRecord(t *testing.T) {
	report := `{"source_run_id":"feature-one","run_id":"qa-old","head_sha":"0123456789012345678901234567890123456789","summary":"All passed.","criteria":[]}`
	root := runBead{ID: "qa-old", Meta: beadFields{"bf.qa_source": "feature-one", "bf.qa_state": "passed", "bf.qa_report": report}}
	detail := apigen.RunDetail{Run: apigen.Run{Id: "qa-old", Kind: "qa"}}
	if err := (&Client{}).setQADetail(&detail, root); err != nil {
		t.Fatalf("a malformed record must not fail the run: %v", err)
	}
	qa := detail.Qa
	if qa == nil || qa.State != apigen.ManualQAReportStateUnknown || qa.Summary == "All passed." || qa.Criteria != nil {
		t.Fatalf("QA detail = %+v", qa)
	}
	for _, want := range []string{`QA run qa-old`, `"passed" (bf.qa_state)`, "no tested revision (bf.qa_head)", "report identity or revision differs"} {
		if !strings.Contains(qa.RecordProblem, want) {
			t.Fatalf("record problem %q lacks %q", qa.RecordProblem, want)
		}
	}

	bad := runBead{ID: "qa-bad", Meta: beadFields{"bf.qa_source": "feature-one", "bf.qa_state": "done", "bf.qa_head": "0123456789012345678901234567890123456789", "bf.qa_report": "{"}}
	detail = apigen.RunDetail{Run: apigen.Run{Id: "qa-bad", Kind: "qa"}}
	if err := (&Client{}).setQADetail(&detail, bad); err != nil || detail.Qa.State != "done" || !strings.Contains(detail.Qa.RecordProblem, "QA report (bf.qa_report) cannot be read") {
		t.Fatalf("unparsable report: err=%v detail=%+v", err, detail.Qa)
	}
}

func TestReviewRunFallbackExposesOnlyVerifiedPublication(t *testing.T) {
	f := gcexec.NewFake()
	const head = "abcdefabcdefabcdefabcdefabcdefabcdefabcd"
	root := `{"id":"review-one","title":"Review example/widgets !7","status":"closed","updated_at":"2026-01-03T04:05:06Z","metadata":{"bf.review_watch":"gitlab/gitlab.com/example/widgets","bf.order_name":"review-widgets","bf.forge":"gitlab","bf.host":"gitlab.com","bf.repository":"example/widgets","bf.change_number":7,"bf.head_sha":"` + head + `","bf.review_outcome":"pass","bf.verdict":"changes_requested","bf.posted":false,"bf.review_lanes":"[\"correctness\"]","bf.workflow_id":"review-workflow"}}`
	list := "--rig demo bd list --all --include-ephemeral --include-gates --limit 0 --json "
	// A review intake is a bead, not a convoy: one show reads it.
	f.Set("--rig demo bd show --include-dependents --json --id=review-one", "["+root+"]")
	f.Set(list+"--metadata-field bf.run_id=review-one", `[{"id":"triage","title":"Select lanes","status":"closed","metadata":{"bf.run_id":"review-one","bf.unit_id":"triage","bf.review_phase":"triage"}}]`)
	f.Set(list+"--metadata-field gc.root_bead_id=review-workflow", "[]")
	city := t.TempDir()
	dir := filepath.Join(city, ".gc", "bulletfarm", "reviews", "demo", "review-one")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	report := `{"head_sha":"` + head + `","summary":{"body":"verified"},"comments":[{"path":"service.go","side":"new","line":12,"body":"High: Retry limit is ignored.\n\nImpact: Requests can loop.\n\nEvidence: The retry branch returns without checking the counter.\n\nSuggested fix: Check the counter before retrying."}]}`
	if err := os.WriteFile(filepath.Join(dir, "report.json"), []byte(report), 0o600); err != nil {
		t.Fatal(err)
	}
	detail, err := (&Client{Runner: f, Rig: "demo", CityDir: city}).GetRun(context.Background(), "review-one")
	if err != nil {
		t.Fatal(err)
	}
	if detail.Run.Kind != "review" || detail.Run.SourceUrl != "https://gitlab.com/example/widgets/-/merge_requests/7" || detail.Review.ChangeNumber != 7 || detail.Review.HeadSha != head {
		t.Fatalf("review detail = %+v", detail)
	}
	if len(detail.Units) != 1 || detail.Run.Progress.Closed != 1 || len(detail.Review.Findings) != 1 {
		t.Fatalf("review progress or findings = %+v", detail)
	}
	finding := detail.Review.Findings[0]
	if finding.Claim != "Retry limit is ignored." || finding.Severity != "high" || finding.Confidence != "high" || finding.Impact != "Requests can loop." || finding.Evidence != "The retry branch returns without checking the counter." || finding.SuggestedFix != "Check the counter before retrying." {
		t.Fatalf("finding = %+v", finding)
	}
	if detail.Review.Posted == nil || *detail.Review.Posted || detail.NextAction.State != "completed" {
		t.Fatalf("review result = %+v next = %+v", detail.Review, detail.NextAction)
	}
}

// The forge gets the findings over the inline limit as one line each; the
// report's findings list keeps every one in full.
func TestReviewFindingsOverTheInlineLimitAreReadInFull(t *testing.T) {
	const head = "abcdefabcdefabcdefabcdefabcdefabcdefabcd"
	city := t.TempDir()
	dir := filepath.Join(city, ".gc", "bulletfarm", "reviews", "demo", "review-one")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	client := &Client{Rig: "demo", CityDir: city}
	root := runBead{ID: "review-one", Meta: beadFields{"bf.head_sha": head}}
	read := func(findings string) ([]apigen.ReviewFinding, []apigen.ReviewFinding, error) {
		report := `{"head_sha":"` + head + `","summary":{"body":"Findings:"},"comments":[],"findings":` + findings + `}`
		if err := os.WriteFile(filepath.Join(dir, "report.json"), []byte(report), 0o600); err != nil {
			t.Fatal(err)
		}
		return client.verifiedReviewFindings(root)
	}
	got, fixed, err := read(`[{"file":"service.go","path":"service.go","side":"new","line":12,"severity":"high","confidence":"high","claim":"Retry limit is ignored.","impact":"Requests can loop.","evidence":"No counter is read.","suggested_fix":"Check it.","state":"open"},
		{"file":"store.go","path":"store.go","side":"old","line":3,"severity":"medium","confidence":"high","claim":"The guard is gone.","impact":"A row repeats.","evidence":"Line 3 was removed.","suggested_fix":"Restore it."}]`)
	if err != nil || len(got) != 2 || len(fixed) != 0 {
		t.Fatalf("findings = %+v, fixed = %+v, %v", got, fixed, err)
	}
	if got[0].FollowUp != apigen.ReviewFindingFollowUpOpen {
		t.Fatalf("an earlier finding that remains = %+v", got[0])
	}
	want := apigen.ReviewFinding{Path: "store.go", Side: "old", Line: 3, Severity: "medium", Confidence: "high",
		Claim: "The guard is gone.", Impact: "A row repeats.", Evidence: "Line 3 was removed.", SuggestedFix: "Restore it."}
	if got[1] != want {
		t.Fatalf("finding = %+v, want %+v", got[1], want)
	}
	// The earlier review's findings that are gone, as its handoff has them.
	got, fixed, err = read(`[],"fixed":[{"file":"limit.go","side":"new","line":5,"severity":"high","confidence":"high","claim":"The limit is ignored.","impact":"Requests loop.","evidence":"Line 5.","suggested_fix":"Check it."}]`)
	if err != nil || len(got) != 0 || len(fixed) != 1 || fixed[0].Path != "limit.go" || fixed[0].Claim != "The limit is ignored." {
		t.Fatalf("a clean review = %+v, fixed = %+v, %v", got, fixed, err)
	}
	if _, _, err := read(`[{"path":"service.go","side":"new","line":0,"severity":"high","claim":"x","evidence":"y"}]`); err == nil {
		t.Fatal("a finding without a location was accepted")
	}
}

// A review says what it covers: the changes since an earlier review, or the
// whole change and why that was needed.
func TestReviewRunSaysWhatItCovers(t *testing.T) {
	cover := func(extra beadFields) *apigen.ReviewRun {
		meta := beadFields{"bf.forge": "github", "bf.head_sha": "abc", "bf.previous_review": "rv-1", "bf.previous_head": "def"}
		for key, value := range extra {
			meta[key] = value
		}
		var detail apigen.RunDetail
		if err := (&Client{}).setReviewDetail(&detail, runBead{ID: "rv-2", Meta: meta}); err != nil {
			t.Fatal(err)
		}
		return detail.Review
	}
	if got := cover(beadFields{"bf.review_scope": "changes"}); got.Coverage != "changes" || got.PreviousRunId != "rv-1" || got.PreviousHeadSha != "def" {
		t.Fatalf("changes = %+v", got)
	}
	reason := "the branch was rebased and its diff changed"
	if got := cover(beadFields{"bf.review_scope": "full", "bf.review_scope_reason": reason}); got.Coverage != "full" || got.CoverageReason != reason || got.PreviousRunId != "" {
		t.Fatalf("full = %+v", got)
	}
	if got := cover(nil); got.Coverage != "" || got.PreviousRunId != "" {
		t.Fatalf("before triage = %+v", got)
	}
}

func TestReviewFallbackRejectsUnrelatedBead(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("convoy status feature-one --json", gcexec.Response{
		Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(`{"ok":false,"error":{"code":"not_found","message":"not found"}}`)},
	})
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --id feature-one", `[{"id":"feature-one","metadata":{"bf.flow":"direct"}}]`)
	_, err := (&Client{Runner: f}).GetRun(context.Background(), "feature-one")
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("want not found, got %v", err)
	}
}

// Rework moves bf.implementation_base to the published head. The run's base
// is still the target's commit it was dispatched from: the panel shows it as
// "target main @ commit", which the published head is not.
func TestReworkKeepsTheDispatchCommitAsBase(t *testing.T) {
	root := runBead{ID: "demo-1", Meta: beadFields{"bf.flow": "direct", "bf.target": "main", "bf.phase": "implementing",
		"bf.start_commit": "aaaa", "bf.implementation_base": "bbbb", "bf.rework_generation": "1"}}
	detail := apigen.RunDetail{Run: apigen.Run{Id: "demo-1"}}
	if _, err := (&Client{Rig: "demo"}).prepareDetail(&detail, &root); err != nil {
		t.Fatal(err)
	}
	if detail.BaseCommit != "aaaa" {
		t.Fatalf("base commit %q, want the dispatch commit", detail.BaseCommit)
	}
}

// gc closes a scope's body with its members' fields on it; it is not one of
// the steps an agent worked on.
func TestScopeBodyIsNoUnit(t *testing.T) {
	detail := apigen.RunDetail{Run: apigen.Run{Id: "demo-qa", Kind: "qa"}}
	setTrackUnits(&detail, []runBead{
		{ID: "plan", Title: "Plan", Status: "closed", Meta: beadFields{"bf.unit_id": "qa-plan", "bf.role": "qa-planner"}},
		{ID: "body", Title: "Settle", Status: "closed", Meta: beadFields{"bf.unit_id": "qa-plan", "bf.role": "qa-planner", "gc.kind": "scope"}},
	})
	if len(detail.Units) != 1 || detail.Units[0].Id != "plan" || detail.Run.Progress.Total != 1 {
		t.Fatalf("units = %+v", detail.Units)
	}
}

// A checked step and the attempts at it are one row.
func TestCheckedStepIsOneUnit(t *testing.T) {
	step := func(id, status, assignee, kind, control, created string) runBead {
		return runBead{ID: id, Title: "Plan", Status: status, Assignee: assignee, Created: created,
			Meta: beadFields{"bf.unit_id": "qa-plan", "bf.role": "qa-planner", "gc.kind": kind, "gc.logical_bead_id": control}}
	}
	detail := apigen.RunDetail{Run: apigen.Run{Id: "demo-qa", Kind: "qa"}}
	setTrackUnits(&detail, []runBead{
		step("second", "closed", "agent-2", "", "control", "2026-12-16T20:02:00Z"),
		step("first", "closed", "agent-1", "", "control", "2026-12-16T20:01:00Z"),
		step("control", "open", "", "ralph", "", "2026-12-16T20:00:00Z"),
	})
	if len(detail.Units) != 1 {
		t.Fatalf("units = %+v", detail.Units)
	}
	// Still open: the gate has not decided, although the agent is done.
	if u := detail.Units[0]; u.Id != "control" || u.Status != "open" || u.Assignee != "agent-2" {
		t.Fatalf("unit = %+v", u)
	}
}
