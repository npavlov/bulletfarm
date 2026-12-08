package livestate

import (
	"regexp"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// internalConvoyTitle matches the convoys the pipeline creates for a run's
// units ("Units for <run>[, rework N]") and its specialist lanes ("Crew for
// <run>: <role>, <tested|untested>, N"); commands/abort/abort.rb reads them
// the same way.
var internalConvoyTitle = regexp.MustCompile(`^(?:Units for [a-z0-9][a-z0-9-]*(?:, rework \d+)?|Crew for [a-z0-9][a-z0-9-]*: (?:backend|frontend|fullstack|security), (?:tested|untested), \d+)$`)

// internalConvoys returns the convoys among rows that gc or the pipeline
// created as bookkeeping for a run: formula input convoys, a run's unit
// convoy and its crew lanes. They are never runs an operator started.
func internalConvoys(rows []featureConvoy) map[string]bool {
	internal := map[string]bool{}
	for _, row := range rows {
		if id := row.Meta["bf.unit_convoy"]; id != "" {
			internal[id] = true
		}
	}
	for _, row := range rows {
		if runKind(row.Meta) != "legacy" {
			delete(internal, row.ID)
			continue
		}
		if row.Meta["gc.synthetic"] == "true" || row.Meta["bf.run_id"] != "" || internalConvoyTitle.MatchString(row.Title) {
			internal[row.ID] = true
		}
	}
	return internal
}

// runKind names the run track its metadata records.
func runKind(meta beadFields) apigen.RunKind {
	switch {
	case meta["bf.flow"] == "full" || meta["bf.flow"] == "direct":
		return "feature"
	case meta["bf.qa_source"] != "":
		return "qa"
	case meta["bf.review_watch"] != "":
		return "review"
	default:
		return "legacy"
	}
}
