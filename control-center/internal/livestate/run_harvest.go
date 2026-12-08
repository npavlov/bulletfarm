package livestate

import (
	"context"
	"encoding/json"
	"sort"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// ListFinishedRuns returns the Harvest: closed Feature, AI Manual QA and Code
// Review runs, newest first. gc's internal convoys and runs without run
// metadata are not listed.
func (c *Client) ListFinishedRuns(ctx context.Context) ([]apigen.Run, error) {
	if c.Rig != "" {
		return c.rigFinishedRuns(ctx)
	}
	var city struct {
		Rigs []struct {
			Name string
			HQ   bool
		}
	}
	if err := c.runJSON(ctx, "gc rig list", &city, "rig", "list", "--json"); err != nil {
		return nil, err
	}
	runs := []apigen.Run{}
	for _, rig := range city.Rigs {
		if rig.HQ {
			continue
		}
		client := Client{Runner: c.Runner, Rig: rig.Name}
		rigRuns, err := client.rigFinishedRuns(ctx)
		if err != nil {
			return nil, err
		}
		runs = append(runs, rigRuns...)
	}
	sortFinished(runs)
	return runs, nil
}

// rigFinishedRuns reads the rig's closed run convoys (features and QA record
// bf.rig) and its closed review intakes, which are task beads.
func (c *Client) rigFinishedRuns(ctx context.Context) ([]apigen.Run, error) {
	query := func(filters ...string) []string {
		args := append(c.rigArgs(), "bd", "list", "--all", "--status", "closed")
		return append(append(args, filters...), "--brief", "--limit", "0", "--json")
	}
	queries := [][]string{
		query("--type", "convoy", "--metadata-field", "bf.rig="+c.Rig),
		query("--has-metadata-key", "bf.review_watch"),
	}
	runs := []apigen.Run{}
	seen := map[string]bool{}
	for _, args := range queries {
		out, err := c.run(ctx, "gc bd list", args...)
		if err != nil {
			return nil, err
		}
		var rows []featureConvoy
		if err := json.Unmarshal(out, &rows); err != nil {
			return nil, asUpstream("gc bd list", err)
		}
		for _, row := range rows {
			if row.Status != "closed" || seen[row.ID] || runKind(row.Meta) == "legacy" || row.Meta["gc.synthetic"] == "true" {
				continue
			}
			if row.Meta["bf.rig"] != "" && row.Meta["bf.rig"] != c.Rig {
				continue
			}
			seen[row.ID] = true
			run := apigen.Run{Id: row.ID, Title: row.Title, Status: row.Status, Owner: row.Meta["convoy.owner"], Target: row.Meta["target"]}
			for _, label := range row.Labels {
				if label == "owned" {
					run.Owned = true
				}
			}
			applyRunType(&run, row)
			runs = append(runs, run)
		}
	}
	sortFinished(runs)
	return runs, nil
}

// sortFinished puts the most recently finished run first.
func sortFinished(runs []apigen.Run) {
	sort.SliceStable(runs, func(i, j int) bool {
		a, b := runs[i].NextAction.LastTransitionAt, runs[j].NextAction.LastTransitionAt
		if a != b {
			return a > b
		}
		return runs[i].Id < runs[j].Id
	})
}
