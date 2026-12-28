package livestate

import (
	"context"
	"encoding/json"
	"fmt"
	"slices"
	"sort"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// addRunMetadata resolves the selected rig's convoys and adds active Witness
// intake beads (reviewList, the `bd list` output rigRuns reads), which are
// runs even though they are not native convoys. The batch show supplies both
// metadata and live membership for progress counts; its rows are returned
// with the runs, and so are the runs' records: one more read, which failed
// steps, open gates, ended reviews, stages and held steps all come from.
func (c *Client) addRunMetadata(ctx context.Context, runs []apigen.Run, reviewList []byte) ([]apigen.Run, []featureConvoy, []runBead, error) {
	var reviews []struct {
		runBead
		Dependencies []struct {
			Type   string
			Target string `json:"depends_on_id"`
		}
	}
	if err := json.Unmarshal(reviewList, &reviews); err != nil {
		return nil, nil, nil, asUpstream("gc bd list", err)
	}

	tracked := map[string][]string{}
	byID := make(map[string]apigen.Run, len(runs)+len(reviews))
	ids := make([]string, 0, len(runs)+len(reviews))
	for _, run := range runs {
		byID[run.Id] = run
		ids = append(ids, run.Id)
	}
	for _, review := range reviews {
		if review.Status == "closed" || review.Meta["bf.review_watch"] == "" || byID[review.ID].Id != "" {
			continue
		}
		byID[review.ID] = apigen.Run{Id: review.ID}
		ids = append(ids, review.ID)
		for _, edge := range review.Dependencies {
			if edge.Type == "tracks" {
				tracked[review.ID] = append(tracked[review.ID], edge.Target)
			}
		}
	}
	sort.Strings(ids)
	ids = slices.Compact(ids)
	found := map[string]bool{}
	shown, err := c.showRuns(ctx, ids)
	if err != nil {
		return nil, nil, nil, err
	}
	internal := internalConvoys(shown)
	var roots []runBead
	intakes := make([]*runBead, 0, len(shown))
	for i := range shown {
		row := &shown[i].runBead
		if row.Status == "closed" || internal[row.ID] || runKind(row.Meta) == "legacy" {
			continue
		}
		roots = append(roots, *row)
		intakes = append(intakes, row)
	}
	records, err := c.readRecords(ctx, roots)
	if err != nil {
		return nil, nil, nil, err
	}
	settleFrom(unsettledReviews(intakes), records)
	for _, row := range shown {
		if row.Status == "closed" || internal[row.ID] {
			delete(byID, row.ID)
			found[row.ID] = true
			continue
		}
		run := row.summary(tracked[row.ID])
		applyRunType(&run, row)
		byID[row.ID] = run
		found[row.ID] = true
	}
	addListFailures(shown, byID, records)
	gates := listOpenGates(shown, byID, records)
	for _, row := range shown {
		if found := gates[row.ID]; len(found) > 0 {
			run := byID[row.ID]
			addPendingGate(&run.NextAction, run, row.Meta, firstPendingGate(found))
			addUnsettledGate(&run.NextAction, run, firstUnsettledGate(found))
			byID[row.ID] = run
		}
	}
	outRuns := make([]apigen.Run, 0, len(byID))
	for id, run := range byID {
		if found[id] && run.Status == "closed" {
			continue
		}
		outRuns = append(outRuns, run)
	}
	return outRuns, shown, records, nil
}

// listStages derives a listed run's stages with the run detail's own
// derivation (runStages), from what the list has read: the root bead, the
// convoy's members, the failed step and pending gate in its next action, and
// the run's unit records (related, keyed bf.unit_id). Gate output, the QA
// plan and the review report are not read, so a stage's qualifier can be
// shorter than in the detail; its state is the same. nil for a legacy run
// or one whose recorded metadata the detail would refuse.
func listStages(run apigen.Run, row featureConvoy, related []runBead) []apigen.RunStage {
	if run.Kind == "" || run.Kind == "legacy" {
		return nil
	}
	root := row.runBead
	detail := apigen.RunDetail{Run: run, NextAction: run.NextAction}
	if row.Type == "convoy" {
		detail.Units = row.units()
	}
	if gate := run.NextAction.PendingGate; gate != nil {
		detail.Gates = []apigen.RunGate{*gate}
	}
	// A client without a city reads no report or plan file.
	var metadataOnly Client
	if metadataOnly.setTypeSpecificDetail(&detail, root) != nil {
		return nil
	}
	setPlannedUnits(&detail, related, root.Meta["bf.rework_generation"])
	setTrackUnits(&detail, related)
	return runStages(&detail, root, related)
}

// addListStages sets the stages of the listed runs. related holds each run's
// unit records by run id.
func addListStages(runs []apigen.Run, shown []featureConvoy, related map[string][]runBead) {
	rows := make(map[string]featureConvoy, len(shown))
	for _, row := range shown {
		rows[row.ID] = row
	}
	for i := range runs {
		if row, ok := rows[runs[i].Id]; ok {
			runs[i].Stages = listStages(runs[i], row, related[runs[i].Id])
		}
	}
}

// addListActivity names who works on what, or what each listed run waits for
// when no session holds a step, from the run's records and held steps (by run id):
// the run detail's own derivation (setRunNextAction), so the list, the detail
// and the CLI say the same.
func addListActivity(runs []apigen.Run, related map[string][]runBead, held map[string][]heldStep) {
	for i := range runs {
		run := &runs[i]
		if awaitsAgent(*run) {
			addActivity(&run.NextAction, *run, related[run.Id], held[run.Id])
		}
	}
}

func applyRunType(run *apigen.Run, row featureConvoy) {
	meta := row.Meta
	run.CreatedAt = row.Created
	// Dispatch records the target branch as bf.target; gc's own convoy
	// target field stays the fallback for runs recorded without it.
	if target := meta["bf.target"]; target != "" {
		run.Target = target
	}
	switch runKind(meta) {
	case "feature":
		run.Kind = "feature"
		run.Flow = meta["bf.flow"]
		run.Phase = meta["bf.phase"]
		run.PublishedHead = meta["bf.published_head"]
		run.LightRework = row.Status != "closed" && lightRound(meta)
		run.Source = firstNonempty(meta["bf.spec_ref"], meta["bf.spec_dir"])
		if strings.HasPrefix(run.Source, "https://") || strings.HasPrefix(run.Source, "http://") {
			run.SourceUrl = run.Source
		}
	case "qa":
		run.Kind = "qa"
		run.SourceRunId = meta["bf.qa_source"]
		run.Source = "Feature " + firstNonempty(qaFeatureTitle(row.Title), run.SourceRunId)
	case "review":
		run.Kind = "review"
		run.OrderName = meta["bf.order_name"]
		run.Source = strings.TrimSpace(meta["bf.repository"] + " " + changeSymbol(meta["bf.forge"]) + meta["bf.change_number"])
		run.SourceUrl = reviewChangeURL(meta)
	default:
		run.Kind = "legacy"
		if run.Source == "" {
			run.Source = "Run metadata unavailable"
		}
	}
	run.NextAction = recordedNextAction(*run, row.runBead)
}

// qaFeatureTitle is the tested feature's title in a QA run's title, which the
// pack writes as "Manual QA: <the feature's title>": "csv-export" from
// "Manual QA: Feature: csv-export". Empty when the title has no QA prefix.
func qaFeatureTitle(title string) string {
	rest, found := strings.TrimSpace(title), false
	for {
		lower := strings.ToLower(rest)
		cut := ""
		for _, prefix := range []string{"ai manual qa:", "manual qa:", "feature:"} {
			if strings.HasPrefix(lower, prefix) {
				cut = prefix
				break
			}
		}
		if cut == "" {
			break
		}
		found = found || cut != "feature:"
		rest = strings.TrimSpace(rest[len(cut):])
	}
	if !found {
		return ""
	}
	return rest
}

func firstNonempty(values ...string) string {
	for _, value := range values {
		if value != "" {
			return value
		}
	}
	return ""
}

func changeSymbol(forge string) string {
	if forge == "gitlab" {
		return "!"
	}
	return "#"
}

func reviewChangeURL(meta beadFields) string {
	host, repository, number := meta["bf.host"], meta["bf.repository"], meta["bf.change_number"]
	if host == "" || repository == "" || number == "" {
		return ""
	}
	path := "pull"
	if meta["bf.forge"] == "gitlab" {
		path = "-/merge_requests"
	}
	return fmt.Sprintf("https://%s/%s/%s/%s", host, strings.Trim(repository, "/"), path, number)
}
