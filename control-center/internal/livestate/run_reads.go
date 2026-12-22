package livestate

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"slices"
	"time"

	"golang.org/x/sync/errgroup"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// With a rig selected, runs are read from its bead store with a fixed number
// of bd queries however many runs are open. `gc convoy list` and
// `gc convoy status` answer the same questions, but compute progress with
// queries per convoy: on gc 1.5.1 a list of 50 convoys takes about 20 seconds
// and one status more than a second.

// decodeRows reads a `bd list --json` result. bd prints a plain array, except
// with --skip-labels, where the rows come wrapped as {"issues": [...]}.
func decodeRows[T any](out []byte) ([]T, error) {
	out = bytes.TrimSpace(out)
	if len(out) > 0 && out[0] == '{' {
		var page struct {
			Issues *[]T `json:"issues"`
		}
		if err := json.Unmarshal(out, &page); err != nil {
			return nil, err
		}
		if page.Issues == nil {
			return nil, errors.New("bd list: no issues in the result")
		}
		return *page.Issues, nil
	}
	var rows []T
	if err := json.Unmarshal(out, &rows); err != nil {
		return nil, err
	}
	return rows, nil
}

// rigRuns lists the rig's open convoys and active review intakes, then reads
// them all in one batch show. The two lists are read concurrently.
func (c *Client) rigRuns(ctx context.Context) ([]apigen.Run, []featureConvoy, error) {
	var convoyList, reviewList []byte
	lists, listCtx := errgroup.WithContext(ctx)
	lists.Go(func() error {
		// gc convoy list includes ephemeral convoys; so does this.
		args := append(c.rigArgs(), "bd", "list", "--type", "convoy", "--include-ephemeral", "--brief", "--skip-labels", "--limit", "0", "--json")
		out, err := c.run(listCtx, "gc bd list", args...)
		convoyList = out
		return err
	})
	lists.Go(func() error {
		args := append(c.rigArgs(), "bd", "list", "--has-metadata-key", "bf.review_watch", "--brief", "--limit", "0", "--json")
		out, err := c.run(listCtx, "gc bd list", args...)
		reviewList = out
		return err
	})
	if err := lists.Wait(); err != nil {
		return nil, nil, err
	}
	convoys, err := decodeRows[runBead](convoyList)
	if err != nil {
		return nil, nil, asUpstream("gc bd list", err)
	}
	runs := make([]apigen.Run, 0, len(convoys))
	for _, row := range convoys {
		runs = append(runs, apigen.Run{Id: row.ID, Title: row.Title, Status: row.Status})
	}
	return c.addRunMetadata(ctx, runs, reviewList)
}

// showChunk is the fewest ids a parallel show is given; showChunks the most
// shows that run at once, and showMax the most ids one show is given, to
// bound its command line.
const (
	showChunk  = 16
	showChunks = 4
	showMax    = 128
)

// showRuns reads beads with their convoy members, in the order of ids. bd
// shows ids one after another, so a long list is split into a few shows that
// run concurrently.
func (c *Client) showRuns(ctx context.Context, ids []string) ([]featureConvoy, error) {
	size := min(max(showChunk, (len(ids)+showChunks-1)/showChunks), showMax)
	batches := slices.Collect(slices.Chunk(ids, size))
	results := make([][]featureConvoy, len(batches))
	shows, showCtx := errgroup.WithContext(ctx)
	shows.SetLimit(showChunks)
	for i, batch := range batches {
		shows.Go(func() error {
			args := append(c.rigArgs(), "bd", "show", "--include-dependents", "--json")
			for _, id := range batch {
				args = append(args, "--id="+id)
			}
			data, err := c.run(showCtx, "gc bd show", args...)
			if err != nil {
				return err
			}
			if err := json.Unmarshal(data, &results[i]); err != nil {
				return asUpstream("gc bd show", err)
			}
			return nil
		})
	}
	if err := shows.Wait(); err != nil {
		return nil, err
	}
	return slices.Concat(results...), nil
}

// showRun reads one bead with its convoy members, or ErrNotFound.
func (c *Client) showRun(ctx context.Context, id string) (featureConvoy, error) {
	args := append(c.rigArgs(), "bd", "show", "--include-dependents", "--json", "--id="+id)
	out, err := c.run(ctx, "gc bd show", args...)
	if err != nil {
		return featureConvoy{}, notFoundOr(err)
	}
	var rows []featureConvoy
	if err := json.Unmarshal(out, &rows); err != nil {
		return featureConvoy{}, asUpstream("gc bd show", err)
	}
	for _, row := range rows {
		if row.ID == id {
			return row, nil
		}
	}
	return featureConvoy{}, ErrNotFound
}

// getRigRun reads one run: its root bead and members in one show, then what
// the projection needs. A bead that is not a convoy can only be a review
// intake, as when `gc convoy status` does not find it.
func (c *Client) getRigRun(ctx context.Context, id string, projection runProjection) (apigen.RunDetail, error) {
	row, err := c.showRun(ctx, id)
	if err != nil {
		return apigen.RunDetail{}, err
	}
	if row.Type != "convoy" {
		if projection == runUnitsOnly {
			return apigen.RunDetail{}, ErrNotFound
		}
		return c.reviewRun(ctx, row.runBead, projection)
	}
	detail := apigen.RunDetail{Run: row.summary(nil), Units: row.units()}
	if err := c.enrichFromRoot(ctx, &detail, projection, &row.runBead); err != nil {
		return apigen.RunDetail{}, err
	}
	return detail, nil
}

// unitRecords reads the records of the given open runs that carry key, in
// one query limited to records created since the oldest of those runs, and
// groups them by bf.run_id. It reads nothing for no runs.
func (c *Client) unitRecords(ctx context.Context, rows []featureConvoy, key string) (map[string][]runBead, error) {
	if len(rows) == 0 {
		return nil, nil
	}
	open := make(map[string]bool, len(rows))
	var oldest time.Time
	dated := true
	for _, row := range rows {
		open[row.ID] = true
		created, err := time.Parse(time.RFC3339, row.Created)
		if err != nil {
			dated = false
		} else if oldest.IsZero() || created.Before(oldest) {
			oldest = created
		}
	}
	filters := []string{"--has-metadata-key", key, "--brief", "--skip-labels"}
	if dated {
		filters = append(filters, "--created-after", oldest.Add(-unitWindow).UTC().Format(time.RFC3339))
	}
	related, err := c.runBeads(ctx, filters...)
	if err != nil {
		return nil, err
	}
	byRun := map[string][]runBead{}
	for _, row := range related {
		if id := row.Meta["bf.run_id"]; open[id] {
			byRun[id] = append(byRun[id], row)
		}
	}
	return byRun, nil
}

// unitWindow is how long before its run a unit record may be dated, to
// allow for clocks that disagree.
const unitWindow = time.Hour

// RunsAndUnits reads the open runs and the units of every native run, for
// the event stream. GetRunUnits per run would start two gc processes for each
// open run on every poll; with a rig selected this reads the runs as ListRuns
// does and then every run's unit records in one query, limited to records
// created since the oldest open run.
func (c *Client) RunsAndUnits(ctx context.Context) ([]apigen.Run, []apigen.Unit, error) {
	if c.Rig == "" {
		runs, err := c.ListRuns(ctx)
		if err != nil {
			return nil, nil, err
		}
		var units []apigen.Unit
		for _, run := range runs {
			list, err := c.GetRunUnits(ctx, run.Id)
			if errors.Is(err, ErrNotFound) {
				continue // closed between the two reads
			}
			if err != nil {
				return nil, nil, err
			}
			units = append(units, list...)
		}
		return runs, units, nil
	}
	runs, shown, err := c.rigRuns(ctx)
	if err != nil {
		return nil, nil, err
	}
	runs = finishRuns(runs)
	open := make(map[string]bool, len(runs))
	for _, run := range runs {
		open[run.Id] = true
	}
	var listed, roots []featureConvoy
	for _, row := range shown {
		if !open[row.ID] {
			continue
		}
		listed = append(listed, row)
		// Review intakes are not convoys and, as before, have no units here.
		if row.Type == "convoy" {
			roots = append(roots, row)
		}
	}
	byRun, held, err := c.listRecords(ctx, runs, listed)
	if err != nil {
		return nil, nil, err
	}
	// The stream's runs carry the stages and next action the list shows, so
	// a change of either is a run change.
	addListStages(runs, shown, byRun)
	addListActivity(runs, byRun, held)
	c.applyGateOutages(runs)
	c.applyListHalt(ctx, runs)
	var units []apigen.Unit
	for _, row := range roots {
		detail := apigen.RunDetail{Run: row.summary(nil), Units: row.units()}
		root := row.runBead
		done, err := c.prepareDetail(&detail, &root)
		if err != nil {
			return nil, nil, err
		}
		if !done {
			setPlannedUnits(&detail, byRun[row.ID], root.Meta["bf.rework_generation"])
			setTrackUnits(&detail, byRun[row.ID])
		}
		units = append(units, detail.Units...)
	}
	return runs, units, nil
}
