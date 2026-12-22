package livestate

import (
	"context"
	"time"
)

// A run's records (its units, the steps and roots of its workflows, its gate
// verdicts) are one read of the rig's store, picked apart in memory. Every bd
// query starts a gc and a bd process, about 0.4 CPU seconds, and one that
// filters on metadata scans the same beads: asking once per workflow and unit
// cost a run's detail 18 processes of each and grew with the run.

// unitWindow is how long before its run a record may be dated, and how long
// after the last change of a closed run, to allow for clocks that disagree.
const unitWindow = time.Hour

// readRecords reads every bead of the store that can belong to one of the
// given runs, open or closed: those created since the oldest of the runs and,
// when all of them are closed, before the last one's end. A run without a
// readable creation time leaves the read unlimited.
func (c *Client) readRecords(ctx context.Context, roots []runBead) ([]runBead, error) {
	if len(roots) == 0 {
		return nil, nil
	}
	filters := []string{"--brief", "--skip-labels"}
	if oldest, dated := oldestCreated(roots); dated {
		filters = append(filters, "--created-after", oldest.Add(-unitWindow).UTC().Format(time.RFC3339))
	}
	if last, closed := lastEnd(roots); closed {
		filters = append(filters, "--created-before", last.Add(unitWindow).UTC().Format(time.RFC3339))
	}
	return c.runBeads(ctx, filters...)
}

// oldestCreated is the earliest creation time of the rows, and whether every
// one of them has a readable one.
func oldestCreated(rows []runBead) (time.Time, bool) {
	var oldest time.Time
	for _, row := range rows {
		created, err := time.Parse(time.RFC3339, row.Created)
		if err != nil {
			return time.Time{}, false
		}
		if oldest.IsZero() || created.Before(oldest) {
			oldest = created
		}
	}
	return oldest, !oldest.IsZero()
}

// lastEnd is when the last of the closed rows closed or was changed since;
// false when a row is open or its times cannot be read.
func lastEnd(rows []runBead) (time.Time, bool) {
	var last time.Time
	for _, row := range rows {
		closed, err := time.Parse(time.RFC3339, row.Closed)
		if err != nil || row.Status != "closed" {
			return time.Time{}, false
		}
		if updated, err := time.Parse(time.RFC3339, row.Updated); err == nil && updated.After(closed) {
			closed = updated
		}
		if closed.After(last) {
			last = closed
		}
	}
	return last, !last.IsZero()
}

// groupBy groups rows by the value of a metadata key; rows without it are
// left out.
func groupBy(rows []runBead, key string) map[string][]runBead {
	groups := map[string][]runBead{}
	for _, row := range rows {
		if value := row.Meta[key]; value != "" {
			groups[value] = append(groups[value], row)
		}
	}
	return groups
}
