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
// intake beads, which are runs even though they are not native convoys. The
// batch show supplies both metadata and live membership for progress counts.
func (c *Client) addRunMetadata(ctx context.Context, runs []apigen.Run) ([]apigen.Run, error) {
	var reviews []struct {
		runBead
		Dependencies []struct {
			Type   string
			Target string `json:"depends_on_id"`
		}
	}
	args := append(c.rigArgs(), "bd", "list", "--has-metadata-key", "bf.review_watch", "--brief", "--limit", "0", "--json")
	out, err := c.run(ctx, "gc bd list", args...)
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(out, &reviews); err != nil {
		return nil, asUpstream("gc bd list", err)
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
	var rows []featureConvoy
	for batch := range slices.Chunk(ids, 128) {
		args := append(c.rigArgs(), "bd", "show", "--include-dependents", "--json")
		for _, id := range batch {
			args = append(args, "--id="+id)
		}
		data, err := c.run(ctx, "gc bd show", args...)
		if err != nil {
			return nil, err
		}
		var details []featureConvoy
		if err := json.Unmarshal(data, &details); err != nil {
			return nil, asUpstream("gc bd show", err)
		}
		rows = append(rows, details...)
	}
	internal := internalConvoys(rows)
	for _, row := range rows {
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
	if err := c.addListFailures(ctx, rows, byID); err != nil {
		return nil, err
	}
	outRuns := make([]apigen.Run, 0, len(byID))
	for id, run := range byID {
		if found[id] && run.Status == "closed" {
			continue
		}
		outRuns = append(outRuns, run)
	}
	return outRuns, nil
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
		run.PublishedHead = meta["bf.published_head"]
		run.Source = firstNonempty(meta["bf.spec_ref"], meta["bf.spec_dir"])
		if strings.HasPrefix(run.Source, "https://") || strings.HasPrefix(run.Source, "http://") {
			run.SourceUrl = run.Source
		}
	case "qa":
		run.Kind = "qa"
		run.SourceRunId = meta["bf.qa_source"]
		run.Source = "Feature " + run.SourceRunId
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
