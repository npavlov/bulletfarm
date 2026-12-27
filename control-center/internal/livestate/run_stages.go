package livestate

import (
	"fmt"
	"strconv"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// Run lifecycle stages are derived from the metadata the pack records on the
// run convoy and its unit beads. They never infer progress from inactivity:
// a stage is done only when a later recorded phase or artifact proves it.

const (
	stageDone    = apigen.RunStageStateDone
	stageCurrent = apigen.RunStageStateCurrent
	stageWaiting = apigen.RunStageStateWaiting
	stageBlocked = apigen.RunStageStateBlocked
	stageFailed  = apigen.RunStageStateFailed
	stagePending = apigen.RunStageStatePending
	stageSkipped = apigen.RunStageStateSkipped
)

// stagePlan holds a track's stages in order. Stages before `at` are done,
// the stage at `at` takes `state`, later stages are pending. Stages marked
// skipped up front stay skipped. `at == len(stages)` means every stage is done.
type stagePlan struct {
	stages []apigen.RunStage
	at     int
	state  apigen.RunStageState
	note   string
}

func (p stagePlan) resolve() []apigen.RunStage {
	at := p.at
	for at < len(p.stages) && p.stages[at].State == stageSkipped {
		at++
	}
	for i := range p.stages {
		stage := &p.stages[i]
		if stage.State == stageSkipped {
			continue
		}
		switch {
		case i < at:
			stage.State = stageDone
		case i == at:
			stage.State = p.state
			if p.note != "" {
				stage.Detail = joinDetail(stage.Detail, p.note)
			}
		default:
			stage.State = stagePending
		}
	}
	return p.stages
}

func joinDetail(detail, note string) string {
	if detail == "" {
		return note
	}
	return detail + ", " + note
}

func runStages(detail *apigen.RunDetail, root runBead, related []runBead) []apigen.RunStage {
	var stages []apigen.RunStage
	switch detail.Run.Kind {
	case "feature":
		if root.Meta["bf.flow"] == "direct" {
			stages = directStages(detail, root)
		} else {
			stages = fullStages(detail, root, related)
		}
	case "qa":
		stages = qaStages(detail, root)
	case "review":
		stages = reviewStages(detail, root)
	default:
		return nil
	}
	if failure := detail.NextAction.Failure; failure != nil && detail.Run.Status != "closed" {
		failStage(stages, failure)
	}
	for i := range stages {
		if stages[i].State == stageSkipped {
			continue
		}
		if stages[i].State != stagePending && stages[i].StartedAt == "" {
			stages[i].StartedAt = root.Created
		}
		break
	}
	return stages
}

// questionsStage reports the clarifying-questions step that opens both
// feature flows. It is skipped unless the operator asked for questions.
func questionsStage(meta beadFields) (apigen.RunStage, bool) {
	stage := apigen.RunStage{Id: "questions", Label: "Questions"}
	if meta["bf.questions"] != "ask" {
		stage.State, stage.Detail = stageSkipped, "not requested"
		return stage, false
	}
	if count := meta["bf.questions_count"]; count != "" && count != "0" {
		stage.Detail = count + " asked"
	}
	switch meta["bf.questions_state"] {
	case "", "waiting":
		// Not settled: clarify has not finished, or its questions wait for
		// answers. Nothing after the questions has started.
		return stage, true
	case "none":
		stage.Detail = "none asked"
	}
	return stage, false
}

func draftStage(meta beadFields, finished bool, closed string) apigen.RunStage {
	stage := apigen.RunStage{Id: "draft", Label: "Draft"}
	number := meta["bf.pr_number"]
	switch {
	case finished && number != "":
		stage.Detail = "#" + number
	case finished:
		stage.Detail = "opened"
	case number != "":
		stage.Detail = "update #" + number
	}
	if finished {
		stage.FinishedAt = closed
		if round := abortedRound(meta); round != "" {
			stage.Detail = joinDetail(stage.Detail, strings.ToLower(round[:1])+round[1:])
		}
	}
	return stage
}

// terminalState maps a stopped run phase to the state of the stage it
// stopped in. An aborted run keeps the failed unit that blocked it.
func terminalState(phase string, meta beadFields) (apigen.RunStageState, string, bool) {
	switch {
	case phase == "aborted" || meta["bf.abort_requested"] == "true":
		if unit := meta["bf.blocked_unit"]; unit != "" {
			return stageFailed, "unit " + unit + " failed, aborted", true
		}
		return stageFailed, "aborted", true
	case phase == "failed":
		return stageFailed, "failed", true
	case phase == "blocked" || meta["bf.blocked_unit"] != "":
		note := "blocked"
		if unit := meta["bf.blocked_unit"]; unit != "" {
			note = "unit " + unit + " failed"
		}
		return stageBlocked, note, true
	}
	return "", "", false
}

func pendingGateNote(detail *apigen.RunDetail) string {
	if detail.Run.Status == "closed" {
		return ""
	}
	for _, gate := range detail.Gates {
		if gate.ControlId != "" {
			return fmt.Sprintf("gate %s, attempt %d", gate.Step, gate.Attempt)
		}
	}
	return ""
}

const (
	fullQuestions = iota
	fullDesign
	fullReview
	fullApproval
	fullImplement
	fullTest
	fullIntegrate
	fullDraft
	fullFinished
)

// unitProgress counts the planned units of the current generation from
// their recorded beads: a unit is implemented once its Hand's verified head
// is recorded (or the unit closed), and tested once its Tester closed it. A
// unit recorded failed, or skipped behind one, is neither, even after abort
// closed its bead (lib/unit-failure.rb records both).
type unitProgress struct {
	total, implemented, testers, tested int
	started                             string
}

func countUnits(units []apigen.Unit, related []runBead) unitProgress {
	rows := make(map[string]runBead, len(related))
	for _, row := range related {
		rows[row.ID] = row
	}
	var p unitProgress
	for _, unit := range units {
		row, ok := rows[unit.Id]
		if !ok || row.Meta["bf.unit_paths"] == "" {
			continue
		}
		phase := row.Meta["bf.phase"]
		closed := row.Status == "closed" && phase != "failed" && phase != "skipped"
		p.total++
		if closed || (row.Meta["bf.hand_head"] != "" && phase != "skipped") {
			p.implemented++
		}
		if unit.Tester != nil && *unit.Tester {
			p.testers++
			if closed {
				p.tested++
			}
		}
		if row.Created != "" && (p.started == "" || row.Created < p.started) {
			p.started = row.Created
		}
	}
	return p
}

func (p unitProgress) position() int {
	switch {
	case p.total == 0 || p.implemented < p.total:
		return fullImplement
	case p.tested < p.testers:
		return fullTest
	default:
		return fullIntegrate
	}
}

func fullStages(detail *apigen.RunDetail, root runBead, related []runBead) []apigen.RunStage {
	meta := root.Meta
	phase := meta["bf.phase"]
	questions, asking := questionsStage(meta)
	units := countUnits(detail.Units, related)

	design := apigen.RunStage{Id: "design", Label: "Design"}
	if generation, err := strconv.Atoi(meta["bf.plan_generation"]); err == nil && generation > 0 {
		design.Detail = fmt.Sprintf("revision %d", generation)
	}
	review := apigen.RunStage{Id: "design_review", Label: "Design review"}
	approval := apigen.RunStage{Id: "approval", Label: "Approval"}
	if meta["bf.mode"] != "manual" {
		approval.State, approval.Detail = stageSkipped, "automatic"
	}
	implement := apigen.RunStage{Id: "implement", Label: "Implement", StartedAt: units.started}
	test := apigen.RunStage{Id: "test", Label: "Test"}
	if units.total > 0 {
		implement.Detail = fmt.Sprintf("%d/%d units", units.implemented, units.total)
		if units.testers == 0 {
			test.State, test.Detail = stageSkipped, "no Tester"
		} else {
			test.Detail = fmt.Sprintf("%d/%d units", units.tested, units.testers)
		}
	}
	integrate := apigen.RunStage{Id: "integrate", Label: "Integrate"}
	light := lightRound(meta) && phase != "draft"
	if light {
		implement.Detail = "one agent"
		test.State, test.Detail = stageSkipped, "light rework"
		integrate.State, integrate.Detail = stageSkipped, "light rework"
	}

	early := fullDesign
	if asking {
		early = fullQuestions
	}
	plan := stagePlan{state: stageCurrent}
	switch phase {
	case "", "preparing", "queuing", "planning", "replanning":
		plan.at = early
		if phase == "preparing" || phase == "queuing" {
			plan.note = phase
		}
	case "awaiting_answers":
		plan.at, plan.state = fullQuestions, stageWaiting
	case "reviewing":
		plan.at = fullReview
	case "awaiting_approval":
		plan.at, plan.state = fullApproval, stageWaiting
	case "approved":
		plan.at = fullImplement
	case "implementing", "testing":
		plan.at = units.position()
	case "rework_queuing":
		plan.at = fullImplement
		if raw := meta["bf.rework_units"]; !light && (raw == "" || raw == "[]") {
			plan.at = early
		}
		plan.note = "rework queued"
	case "updating":
		plan.at, plan.note = fullIntegrate, "updating from "+firstNonempty(meta["bf.target"], "the target branch")
	case "draft":
		plan.at = fullFinished
	default:
		plan.at = inferFullPosition(meta, early, units)
	}
	if state, note, stopped := terminalState(phase, meta); stopped && plan.at != fullFinished {
		plan.state, plan.note = state, note
	} else if plan.state == stageCurrent {
		if note := pendingGateNote(detail); note != "" {
			plan.note = joinDetail(plan.note, note)
		}
	}
	plan.stages = []apigen.RunStage{questions, design, review, approval, implement, test, integrate,
		draftStage(meta, plan.at == fullFinished, root.Closed)}
	stages := plan.resolve()
	// Dispatch records plan generation 1 before the Architect writes anything:
	// a design not started yet has no revision to name.
	if stages[fullDesign].State == stagePending {
		stages[fullDesign].Detail = ""
	}
	return stages
}

// inferFullPosition places a stopped full-flow run at the last stage its
// recorded artifacts prove it reached.
func inferFullPosition(meta beadFields, early int, units unitProgress) int {
	switch {
	case early == fullQuestions:
		return early
	case meta["bf.unit_convoy"] != "" || meta["bf.build_workflow"] != "" || units.total > 0:
		return units.position()
	case meta["bf.design_sha256"] != "":
		return fullImplement
	case meta["bf.approval_id"] != "":
		return fullApproval
	case meta["bf.review_workflow"] != "":
		return fullReview
	default:
		return early
	}
}

const (
	directQuestions = iota
	directImplement
	directTest
	directDraft
	directFinished
)

func directStages(detail *apigen.RunDetail, root runBead) []apigen.RunStage {
	meta := root.Meta
	phase := meta["bf.phase"]
	questions, asking := questionsStage(meta)
	tester := meta["bf.tester"] == "true"
	implement := apigen.RunStage{Id: "implement", Label: "Implement"}
	test := apigen.RunStage{Id: "test", Label: "Test"}
	if !tester {
		test.State, test.Detail = stageSkipped, "no Tester"
	}
	early := directImplement
	if asking {
		early = directQuestions
	}
	plan := stagePlan{state: stageCurrent}
	switch phase {
	case "", "preparing", "queuing", "implementing":
		plan.at = early
		if phase == "preparing" || phase == "queuing" {
			plan.note = phase
		}
	case "awaiting_answers":
		plan.at, plan.state = directQuestions, stageWaiting
	case "testing":
		plan.at = directTest
	case "rework_queuing":
		plan.at, plan.note = directImplement, "rework queued"
	case "updating":
		plan.at, plan.note = directDraft, "updating from "+firstNonempty(meta["bf.target"], "the target branch")
	case "draft":
		plan.at = directFinished
	default:
		plan.at = inferDirectPosition(meta, early, tester)
	}
	if state, note, stopped := terminalState(phase, meta); stopped && plan.at != directFinished {
		plan.state, plan.note = state, note
	} else if plan.state == stageCurrent {
		if note := pendingGateNote(detail); note != "" {
			plan.note = joinDetail(plan.note, note)
		}
	}
	plan.stages = []apigen.RunStage{questions, implement, test, draftStage(meta, plan.at == directFinished, root.Closed)}
	return plan.resolve()
}

func inferDirectPosition(meta beadFields, early int, tester bool) int {
	switch {
	case early == directQuestions:
		return early
	case meta["bf.solo_head"] != "" && tester:
		return directTest
	case meta["bf.solo_head"] != "":
		return directDraft
	case meta["bf.build_workflow"] != "":
		return directImplement
	default:
		return early
	}
}

func qaStages(detail *apigen.RunDetail, root runBead) []apigen.RunStage {
	meta := root.Meta
	qa := apigen.ManualQAReport{}
	if detail.Qa != nil {
		qa = *detail.Qa
	}
	planned := meta["bf.qa_plan"] != "" || len(qa.Plan) > 0
	reported := meta["bf.qa_report"] != ""
	plan := apigen.RunStage{Id: "plan", Label: "Plan"}
	if len(qa.Plan) > 0 {
		plan.Detail = fmt.Sprintf("%d scenarios", len(qa.Plan))
	}
	exercise := apigen.RunStage{Id: "exercise", Label: "Exercise"}
	report := apigen.RunStage{Id: "report", Label: "Report"}
	if len(qa.Criteria) > 0 {
		counts := map[string]int{}
		for _, c := range qa.Criteria {
			counts[string(c.Result)]++
		}
		report.Detail = fmt.Sprintf("%d passed, %d failed", counts["pass"], counts["fail"])
		if n := counts["untested"]; n > 0 {
			report.Detail += fmt.Sprintf(", %d untested", n)
		}
	}
	reached := 0
	if planned {
		reached = 1
	}
	if reported {
		reached = 2
	}
	p := stagePlan{state: stageCurrent}
	switch qa.State {
	case "preparing":
		p.at, p.note = 0, "preparing preview"
	case "running":
		p.at = min(reached, 1)
	case "done":
		p.at = 3
		report.FinishedAt = root.Closed
	case "blocked":
		p.at, p.state, p.note = reached, stageBlocked, "blocked"
	case "aborted":
		p.at, p.state, p.note = reached, stageFailed, "aborted"
	default:
		p.at = reached
	}
	p.stages = []apigen.RunStage{plan, exercise, report}
	return p.resolve()
}

func reviewStages(detail *apigen.RunDetail, root runBead) []apigen.RunStage {
	meta := root.Meta
	type group struct{ total, closed int }
	var groups [3]group
	lanes := group{}
	for _, unit := range detail.Units {
		i := -1
		switch unit.Type {
		case "triage", "lane":
			i = 0
		case "final":
			i = 1
		case "publish":
			i = 2
		}
		if i < 0 {
			continue
		}
		done := unit.Status == "closed" || unit.Status == "tombstone"
		groups[i].total++
		if done {
			groups[i].closed++
		}
		if unit.Type == "lane" {
			lanes.total++
			if done {
				lanes.closed++
			}
		}
	}
	review := apigen.ReviewRun{}
	if detail.Review != nil {
		review = *detail.Review
	}
	laneStage := apigen.RunStage{Id: "lanes", Label: "Review lanes"}
	switch {
	case lanes.total > 0:
		laneStage.Detail = fmt.Sprintf("%d/%d lanes", lanes.closed, lanes.total)
	case len(review.Lanes) > 0:
		laneStage.Detail = fmt.Sprintf("%d lanes", len(review.Lanes))
	}
	final := apigen.RunStage{Id: "final_review", Label: "Final review"}
	if n := len(review.Findings); n > 0 {
		final.Detail = fmt.Sprintf("%d verified findings", n)
	}
	publish := apigen.RunStage{Id: "publish", Label: "Publish"}
	if posted := review.Posted; posted != nil {
		publish.Detail = "report only"
		if *posted {
			publish.Detail = "posted"
		}
	}
	p := stagePlan{state: stageCurrent, at: 0}
	for p.at < len(groups) && groups[p.at].total > 0 && groups[p.at].closed == groups[p.at].total {
		p.at++
	}
	switch outcome := meta["bf.review_outcome"]; outcome {
	case "":
	case "pass":
		p.at = 3
		publish.FinishedAt = firstNonempty(meta["bf.review_finished_at"], root.Closed)
	case "cancel", "canceled":
		p.state, p.note = stageFailed, "cancelled"
	default:
		p.state, p.note = stageFailed, "failed"
	}
	if p.at > 2 && p.state != stageCurrent {
		p.at = 2
	}
	p.stages = []apigen.RunStage{laneStage, final, publish}
	return p.resolve()
}
