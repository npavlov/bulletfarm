package livestate

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

var artifactRigName = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]*$`)

// Review intakes are Witness beads rather than native convoys. Resolve one
// only after convoy lookup has established that this is not a native run.
func (c *Client) getReviewRun(ctx context.Context, id string, projection runProjection) (apigen.RunDetail, error) {
	rows, err := c.runBeads(ctx, "--id", id)
	if err != nil {
		return apigen.RunDetail{}, err
	}
	if len(rows) != 1 || rows[0].ID != id {
		return apigen.RunDetail{}, ErrNotFound
	}
	return c.reviewRun(ctx, rows[0], projection)
}

// reviewIntake names the review a Code Review workflow root belongs to: gc
// cooks the review (bulletfarm-review) with the intake in review_bead and its
// lanes (bulletfarm-review-lanes) with it in intake_id. Older clients printed
// the root's ID as if it were the run.
func reviewIntake(row runBead) string {
	if row.Meta["gc.kind"] != "workflow" || !strings.HasPrefix(row.Meta["gc.formula_name"], "bulletfarm-review") {
		return ""
	}
	if id := row.Meta["gc.var.review_bead"]; id != "" {
		return id
	}
	return row.Meta["gc.var.intake_id"]
}

// reviewRun builds a review intake's detail from its already read bead. The
// ID of a review's workflow root opens the review it belongs to.
func (c *Client) reviewRun(ctx context.Context, root runBead, projection runProjection) (apigen.RunDetail, error) {
	if root.Meta["bf.review_watch"] == "" {
		intake := reviewIntake(root)
		if intake == "" || intake == root.ID {
			return apigen.RunDetail{}, ErrNotFound
		}
		rows, err := c.runBeads(ctx, "--id", intake)
		if err != nil {
			return apigen.RunDetail{}, err
		}
		if len(rows) != 1 || rows[0].ID != intake || rows[0].Meta["bf.review_watch"] == "" {
			return apigen.RunDetail{}, ErrNotFound
		}
		root = rows[0]
	}
	var records []runBead
	if projection == runUnitsOnly {
		if err := c.settleReviews(ctx, []*runBead{&root}); err != nil {
			return apigen.RunDetail{}, err
		}
	} else {
		// The review's records also say how its workflow ended.
		var err error
		if records, err = c.readRecords(ctx, []runBead{root}); err != nil {
			return apigen.RunDetail{}, err
		}
		settleFrom(unsettledReviews([]*runBead{&root}), records)
	}
	run := (featureConvoy{runBead: root}).summary(nil)
	applyRunType(&run, featureConvoy{runBead: root})
	detail := apigen.RunDetail{Run: run, Units: []apigen.Unit{}}
	if err := c.enrichFromRoot(ctx, &detail, projection, &root, records); err != nil {
		return apigen.RunDetail{}, err
	}
	if projection != runUnitsOnly {
		c.setReviewedFeature(ctx, detail.Review, root.Meta)
	}
	return detail, nil
}

func (c *Client) setTypeSpecificDetail(detail *apigen.RunDetail, root runBead) error {
	switch detail.Run.Kind {
	case "qa":
		return c.setQADetail(detail, root)
	case "review":
		return c.setReviewDetail(detail, root)
	default:
		return nil
	}
}

// setQADetail reads a QA run's record. A record that is incomplete or in an
// older format still opens the run: an unknown state reads as "unknown", a
// part that fails its checks is left out, and RecordProblem names what is
// wrong. None of these is a Gas City failure.
func (c *Client) setQADetail(detail *apigen.RunDetail, root runBead) error {
	m := root.Meta
	var problems []string
	state := apigen.ManualQAReportState(m["bf.qa_state"])
	if !state.Valid() || state == apigen.ManualQAReportStateUnknown {
		if state == "" {
			problems = append(problems, "no QA state (bf.qa_state) is recorded")
		} else {
			problems = append(problems, fmt.Sprintf("its QA state %q (bf.qa_state) is not a known state", string(state)))
		}
		state = apigen.ManualQAReportStateUnknown
	}
	qa := apigen.ManualQAReport{
		SourceRunId:    m["bf.qa_source"],
		QaRunId:        root.ID,
		HeadSha:        m["bf.qa_head"],
		State:          state,
		Summary:        m["bf.qa_message"],
		AutomationName: m["bf.qa_order"],
		ChangeUrl:      m["bf.qa_change_url"],
	}
	if qa.HeadSha == "" {
		problems = append(problems, "no tested revision (bf.qa_head) is recorded")
	}
	qa.ChangeNumber, _ = strconv.Atoi(m["bf.qa_change_number"])
	if raw := m["bf.qa_report"]; raw != "" {
		if err := qaReport(&qa, raw, root.ID); err != nil {
			problems = append(problems, fmt.Sprintf("its QA report (bf.qa_report) cannot be read (%v)", err))
		}
	}
	if path := m["bf.qa_plan"]; path != "" && m["bf.qa_plan_sha256"] != "" && c.CityDir != "" && runName.MatchString(root.ID) {
		dir := filepath.Join(c.CityDir, ".gc", "bulletfarm", "receipts", root.ID)
		if err := qaPlan(&qa, path, dir, m["bf.qa_plan_sha256"], root.ID); err != nil {
			problems = append(problems, fmt.Sprintf("its QA plan cannot be read (%v)", err))
		}
	}
	if len(problems) > 0 {
		qa.RecordProblem = fmt.Sprintf("The record of QA run %s is incomplete: %s.", root.ID, strings.Join(problems, "; "))
	}
	detail.Qa = &qa
	detail.PublishedHead = qa.HeadSha
	return nil
}

// qaReport adds a QA run's recorded report. Nothing is added unless the
// report parses and names this run, its source and its revision.
func qaReport(qa *apigen.ManualQAReport, raw, id string) error {
	var report struct {
		SourceRunID   string          `json:"source_run_id"`
		RunID         string          `json:"run_id"`
		HeadSHA       string          `json:"head_sha"`
		Summary       string          `json:"summary"`
		BlockedReason string          `json:"blocked_reason"`
		Criteria      json.RawMessage `json:"criteria"`
	}
	if err := json.Unmarshal([]byte(raw), &report); err != nil {
		return err
	}
	if report.SourceRunID != qa.SourceRunId || report.RunID != id || report.HeadSHA != qa.HeadSha {
		return errors.New("report identity or revision differs from its run")
	}
	read := apigen.ManualQAReport{}
	if len(report.Criteria) > 0 && string(report.Criteria) != "null" {
		if err := json.Unmarshal(report.Criteria, &read.Criteria); err != nil {
			return fmt.Errorf("criteria: %w", err)
		}
	}
	qa.Criteria = read.Criteria
	qa.Summary = report.Summary
	qa.BlockedReason = report.BlockedReason
	return nil
}

// qaPlan adds a QA run's validated plan when its file is the recorded one.
func qaPlan(qa *apigen.ManualQAReport, path, dir, sum, id string) error {
	raw, found, err := readRunArtifact(path, dir)
	if err != nil || !found {
		return err
	}
	digest := sha256.Sum256(raw)
	if !strings.EqualFold(hex.EncodeToString(digest[:]), sum) {
		return errors.New("validated plan digest differs from the recorded digest")
	}
	var plan struct {
		SourceRunID string          `json:"source_run_id"`
		RunID       string          `json:"run_id"`
		HeadSHA     string          `json:"head_sha"`
		Scenarios   json.RawMessage `json:"scenarios"`
	}
	if err := json.Unmarshal(raw, &plan); err != nil {
		return err
	}
	if plan.SourceRunID != qa.SourceRunId || plan.RunID != id || plan.HeadSHA != qa.HeadSha {
		return errors.New("plan identity or revision differs from its run")
	}
	read := apigen.ManualQAReport{}
	if len(plan.Scenarios) > 0 && string(plan.Scenarios) != "null" {
		if err := json.Unmarshal(plan.Scenarios, &read.Plan); err != nil {
			return fmt.Errorf("scenarios: %w", err)
		}
	}
	qa.Plan = read.Plan
	return nil
}

func (c *Client) setReviewDetail(detail *apigen.RunDetail, root runBead) error {
	m := root.Meta
	forge := apigen.ReviewRunForge(m["bf.forge"])
	if forge != "github" && forge != "gitlab" {
		return asUpstream("Code Review", fmt.Errorf("unknown forge %q", forge))
	}
	review := apigen.ReviewRun{
		OrderName:  m["bf.order_name"],
		Forge:      forge,
		Host:       m["bf.host"],
		Repository: m["bf.repository"],
		ChangeUrl:  reviewChangeURL(m),
		HeadSha:    m["bf.head_sha"],
		Verdict:    m["bf.verdict"],
		Lanes:      []string{},
		Findings:   []apigen.ReviewFinding{},
	}
	if reviewFailed(m) {
		review.FailureReason = m["bf.review_failure"]
	}
	review.ChangeNumber, _ = strconv.Atoi(m["bf.change_number"])
	if raw := m["bf.posted"]; raw == "true" || raw == "false" {
		posted := raw == "true"
		review.Posted = &posted
	}
	switch m["bf.review_scope"] {
	case "changes":
		review.Coverage, review.PreviousRunId, review.PreviousHeadSha = "changes", m["bf.previous_review"], m["bf.previous_head"]
	case "full":
		review.Coverage, review.CoverageReason = "full", m["bf.review_scope_reason"]
	}
	if raw := m["bf.review_lanes"]; raw != "" {
		if err := json.Unmarshal([]byte(raw), &review.Lanes); err != nil {
			return asUpstream("Code Review lanes", err)
		}
		if review.Lanes == nil {
			review.Lanes = []string{}
		}
	}
	findings, fixed, err := c.verifiedReviewFindings(root)
	if err != nil {
		return err
	}
	review.Findings, review.FixedFindings = findings, fixed
	detail.Review = &review
	return nil
}

// reportFinding is a finding as the review's gate records it. One of the
// earlier review has no path, which only differs from file for a removed line
// of a renamed file.
type reportFinding struct {
	Path         string `json:"path"`
	File         string `json:"file"`
	Side         string `json:"side"`
	Line         int    `json:"line"`
	Severity     string `json:"severity"`
	Confidence   string `json:"confidence"`
	Claim        string `json:"claim"`
	Impact       string `json:"impact"`
	Evidence     string `json:"evidence"`
	SuggestedFix string `json:"suggested_fix"`
	State        string `json:"state"`
}

func (f reportFinding) read() (apigen.ReviewFinding, error) {
	finding := apigen.ReviewFinding{Path: f.Path, Side: apigen.ReviewFindingSide(f.Side), Line: f.Line, Severity: f.Severity,
		Confidence: f.Confidence, Claim: f.Claim, Impact: f.Impact, Evidence: f.Evidence, SuggestedFix: f.SuggestedFix}
	if finding.Path == "" {
		finding.Path = f.File
	}
	if state := apigen.ReviewFindingFollowUp(f.State); state.Valid() {
		finding.FollowUp = state
	}
	if finding.Path == "" || finding.Line < 1 || !finding.Side.Valid() || finding.Severity == "" || finding.Claim == "" || finding.Evidence == "" {
		return finding, errors.New("the report has an incomplete finding")
	}
	return finding, nil
}

// verifiedReviewFindings returns the review's findings and the earlier ones it
// found fixed.
func (c *Client) verifiedReviewFindings(root runBead) (findings, fixed []apigen.ReviewFinding, err error) {
	findings = []apigen.ReviewFinding{}
	if c.CityDir == "" || !artifactRigName.MatchString(c.Rig) || !runName.MatchString(root.ID) {
		return findings, nil, nil
	}
	dir := filepath.Join(c.CityDir, ".gc", "bulletfarm", "reviews", c.Rig, root.ID)
	raw, found, err := readRunArtifact(filepath.Join(dir, "report.json"), dir)
	if err != nil {
		return nil, nil, asUpstream("Code Review report", err)
	}
	if !found || len(raw) == 0 {
		return findings, nil, nil
	}
	var report struct {
		HeadSHA string `json:"head_sha"`
		// Every finding in full. Comments holds only those within the inline
		// limit; a report written before findings was added has just comments.
		Findings []reportFinding `json:"findings"`
		Fixed    []reportFinding `json:"fixed"`
		Comments []struct {
			Path string `json:"path"`
			Side string `json:"side"`
			Line int    `json:"line"`
			Body string `json:"body"`
		} `json:"comments"`
	}
	if err := json.Unmarshal(raw, &report); err != nil {
		return nil, nil, asUpstream("Code Review report", err)
	}
	if report.HeadSHA == "" || report.HeadSHA != root.Meta["bf.head_sha"] {
		return nil, nil, asUpstream("Code Review report", errors.New("published report revision differs from the intake"))
	}
	if report.Findings != nil {
		for _, f := range report.Findings {
			finding, err := f.read()
			if err != nil {
				return nil, nil, asUpstream("Code Review finding", err)
			}
			findings = append(findings, finding)
		}
		for _, f := range report.Fixed {
			finding, err := f.read()
			if err != nil {
				return nil, nil, asUpstream("Code Review finding", err)
			}
			fixed = append(fixed, finding)
		}
		return findings, fixed, nil
	}
	for _, comment := range report.Comments {
		finding, err := parsePublishedFinding(comment.Path, comment.Side, comment.Line, comment.Body)
		if err != nil {
			return nil, nil, asUpstream("Code Review finding", err)
		}
		findings = append(findings, finding)
	}
	return findings, nil, nil
}

func parsePublishedFinding(path, side string, line int, body string) (apigen.ReviewFinding, error) {
	finding := apigen.ReviewFinding{Path: path, Side: apigen.ReviewFindingSide(side), Line: line, Confidence: "high"}
	if path == "" || line < 1 || (side != "old" && side != "new") {
		return finding, errors.New("invalid published finding location")
	}
	claimAndImpact, rest, ok := strings.Cut(body, "\n\nEvidence: ")
	if !ok {
		return finding, errors.New("published finding has no evidence section")
	}
	impactAndClaim, suggested, ok := strings.Cut(rest, "\n\nSuggested fix: ")
	if !ok || suggested == "" {
		return finding, errors.New("published finding has no suggested fix")
	}
	claimBlock, impact, ok := strings.Cut(claimAndImpact, "\n\nImpact: ")
	if !ok {
		return finding, errors.New("published finding has no impact section")
	}
	severity, claim, ok := strings.Cut(claimBlock, ": ")
	severity = strings.ToLower(severity)
	if !ok || claim == "" || (severity != "critical" && severity != "high" && severity != "medium") {
		return finding, errors.New("published finding does not meet the verified publication format")
	}
	finding.Severity = severity
	finding.Claim = claim
	finding.Impact = impact
	finding.Evidence = impactAndClaim
	finding.SuggestedFix = suggested
	return finding, nil
}

// Artifacts are optional views of already validated receipts. Their final path
// must be the exact regular file in the expected run directory; neither the
// file nor a parent directory may redirect the read through a symlink.
func readRunArtifact(path, expectedDir string) ([]byte, bool, error) {
	if filepath.Clean(path) != filepath.Join(expectedDir, filepath.Base(path)) {
		return nil, false, errors.New("artifact path differs from its run directory")
	}
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	if !info.Mode().IsRegular() || info.Mode()&os.ModeSymlink != 0 {
		return nil, false, errors.New("artifact is not a regular non-symlink file")
	}
	actualDir, err := filepath.EvalSymlinks(filepath.Dir(path))
	if err != nil {
		return nil, false, err
	}
	expectedRealDir, err := filepath.EvalSymlinks(expectedDir)
	if err != nil || actualDir != expectedRealDir {
		return nil, false, errors.New("artifact directory differs from its recorded location")
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, false, err
	}
	defer file.Close()
	raw, err := io.ReadAll(io.LimitReader(file, 1024*1024+1))
	if err != nil {
		return nil, false, err
	}
	if len(raw) > 1024*1024 {
		return nil, false, errors.New("artifact exceeds 1 MiB")
	}
	return raw, true, nil
}

func setTrackUnits(detail *apigen.RunDetail, rows []runBead) {
	if detail.Run.Kind != "qa" && detail.Run.Kind != "review" {
		return
	}
	units := make([]apigen.Unit, 0, len(rows))
	// A checked step is two beads with the same fields: its control, closed once
	// the gate has decided, and each attempt an agent works on. The step is one
	// row: the control, held by whoever holds its latest attempt.
	controls, latest := map[string]bool{}, map[string]runBead{}
	for _, row := range rows {
		if row.Meta["gc.kind"] == "ralph" {
			controls[row.ID] = true
		}
		step := row.Meta["gc.logical_bead_id"]
		if last, seen := latest[step]; step != "" && (!seen || last.Created < row.Created) {
			latest[step] = row
		}
	}
	for _, row := range rows {
		m := row.Meta
		if controls[m["gc.logical_bead_id"]] {
			continue
		}
		id := m["bf.unit_id"]
		// gc copies its members' fields onto a closed scope body: no work of its own.
		if id == "" || m["gc.kind"] == "scope" || (detail.Run.Kind == "review" && m["bf.review_phase"] == "") ||
			(detail.Run.Kind == "qa" && m["bf.role"] != "qa-planner" && m["bf.role"] != "manual-qa") {
			continue
		}
		status := firstNonempty(m["bf.phase"], row.Status)
		units = append(units, apigen.Unit{
			Id: row.ID, RunId: detail.Run.Id, Title: row.Title, Status: status,
			Type: firstNonempty(m["bf.review_phase"], m["bf.role"]), Assignee: firstNonempty(row.Assignee, latest[row.ID].Assignee),
		})
	}
	if len(units) == 0 {
		return
	}
	sort.Slice(units, func(i, j int) bool {
		if units[i].Title != units[j].Title {
			return units[i].Title < units[j].Title
		}
		return units[i].Id < units[j].Id
	})
	detail.Units = units
	detail.Run.UnitIds = nil
	detail.Run.Progress = apigen.Progress{Total: len(units)}
	for _, unit := range units {
		detail.Run.UnitIds = append(detail.Run.UnitIds, unit.Id)
		if unit.Status == "closed" || unit.Status == "tombstone" {
			detail.Run.Progress.Closed++
		}
	}
}
