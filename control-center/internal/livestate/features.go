package livestate

import (
	"context"
	"encoding/json"
	"slices"
	"sort"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// Read feature roots in the selected rig. The list includes raw tracks edges,
// including edges whose targets can no longer be resolved.
func (c *Client) rigFeatures(ctx context.Context, includeCompleted ...bool) ([]apigen.Run, error) {
	completed := len(includeCompleted) > 0 && includeCompleted[0]
	var roots []struct {
		runBead
		Dependencies []struct {
			Type   string
			Target string `json:"depends_on_id"`
		}
	}
	args := append(c.rigArgs(), "bd", "list")
	if completed {
		args = append(args, "--all")
	}
	args = append(args, "--type", "convoy", "--metadata-field", "bf.rig="+c.Rig, "--has-metadata-key", "bf.flow", "--brief", "--limit", "0", "--json")
	out, err := c.run(ctx, "gc bd list", args...)
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(out, &roots); err != nil {
		return nil, asUpstream("gc bd list", err)
	}
	tracked := map[string][]string{}
	var ids []string
	for _, root := range roots {
		if root.Meta["bf.rig"] != c.Rig || (root.Meta["bf.flow"] != "full" && root.Meta["bf.flow"] != "direct") || (root.Status == "closed" && !completed) {
			continue
		}
		ids = append(ids, root.ID)
		for _, edge := range root.Dependencies {
			if edge.Type == "tracks" {
				tracked[root.ID] = append(tracked[root.ID], edge.Target)
			}
		}
	}

	sort.Strings(ids)
	runs := make([]apigen.Run, 0, len(ids))
	// Bound the command line when a rig has many active features.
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
		for _, row := range details {
			if row.Status != "closed" || completed {
				run := row.summary(tracked[row.ID])
				run.PublishedHead = row.Meta["bf.published_head"]
				runs = append(runs, run)
			}
		}
	}
	sort.Slice(runs, func(i, j int) bool { return runs[i].Id < runs[j].Id })
	return runs, nil
}

type convoyMember struct {
	ID       string
	Status   string
	Created  time.Time `json:"created_at"`
	Relation string    `json:"dependency_type"`
}

type featureConvoy struct {
	runBead
	Labels       []string
	Dependencies []convoyMember
	Dependents   []convoyMember
}

// gc 1.5.1 counts tracks and legacy parent-child membership once per target,
// in creation order (then ID). A dangling track is visible with unknown status.
func (c featureConvoy) summary(tracked []string) apigen.Run {
	run := apigen.Run{Id: c.ID, Title: c.Title, Status: c.Status, Owned: slices.Contains(c.Labels, "owned"), Owner: c.Meta["convoy.owner"], Target: c.Meta["target"]}
	members := map[string]convoyMember{}
	for _, id := range tracked {
		members[id] = convoyMember{ID: id}
	}
	for _, member := range c.Dependents {
		if member.Relation == "parent-child" {
			members[member.ID] = member
		}
	}
	for _, member := range c.Dependencies {
		if member.Relation == "tracks" {
			members[member.ID] = member
		}
	}
	for _, member := range members {
		run.UnitIds = append(run.UnitIds, member.ID)
		if member.Status == "closed" || member.Status == "tombstone" {
			run.Progress.Closed++
		}
	}
	sort.Slice(run.UnitIds, func(i, j int) bool {
		a, b := members[run.UnitIds[i]], members[run.UnitIds[j]]
		if a.Created.Equal(b.Created) {
			return a.ID < b.ID
		}
		return a.Created.Before(b.Created)
	})
	run.Progress.Total = len(members)
	return run
}
