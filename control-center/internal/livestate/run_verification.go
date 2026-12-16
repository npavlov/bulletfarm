package livestate

import (
	"encoding/json"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// runVerification reads what the final gate recorded on the run
// (bf.verification, lib/pipeline-final.rb): the commands it ran on the run
// branch with their results, what verified each acceptance criterion and the
// scenarios left to Manual QA. A record that does not parse, or names no
// revision, is not shown.
func runVerification(raw string) *apigen.RunVerificationRecord {
	if raw == "" {
		return nil
	}
	var record struct {
		Head       string `json:"head"`
		RecordedAt string `json:"recorded_at"`
		Commands   []struct {
			Name     string `json:"name"`
			Command  string `json:"command"`
			Final    bool   `json:"final"`
			Advisory bool   `json:"advisory"`
			Verifies string `json:"verifies"`
			Result   string `json:"result"`
			ExitCode *int   `json:"exit_code"`
			Reason   string `json:"reason"`
		} `json:"commands"`
		Criteria []struct {
			Criterion  string `json:"criterion"`
			Unit       string `json:"unit"`
			State      string `json:"state"`
			Reason     string `json:"reason"`
			VerifiedBy []struct {
				Role    string   `json:"role"`
				Command string   `json:"command"`
				Tests   []string `json:"tests"`
			} `json:"verified_by"`
		} `json:"criteria"`
		ManualQA []struct {
			Criterion string `json:"criterion"`
			Reason    string `json:"reason"`
		} `json:"manual_qa"`
	}
	if err := json.Unmarshal([]byte(raw), &record); err != nil || record.Head == "" {
		return nil
	}
	out := apigen.RunVerificationRecord{
		Head:       record.Head,
		RecordedAt: record.RecordedAt,
		Commands:   []apigen.RunVerifiedCommand{},
		ManualQa:   []apigen.RunManualQaItem{},
	}
	for _, c := range record.Commands {
		result := apigen.RunVerifiedCommandCheckResult(c.Result)
		if c.Name == "" || !result.Valid() {
			continue
		}
		out.Commands = append(out.Commands, apigen.RunVerifiedCommand{
			Name: c.Name, Command: c.Command, Final: c.Final, Advisory: c.Advisory, Verifies: c.Verifies,
			CheckResult: result, ExitCode: c.ExitCode, Reason: c.Reason,
		})
	}
	for _, c := range record.Criteria {
		state := apigen.RunCriterionCriterionState(c.State)
		if c.Criterion == "" {
			continue
		}
		// Verified needs something that verified it.
		if !state.Valid() || (state == apigen.Verified && len(c.VerifiedBy) == 0) {
			state = apigen.NotRecorded
		}
		item := apigen.RunCriterion{Criterion: c.Criterion, Unit: c.Unit, CriterionState: state, Reason: c.Reason}
		if state == apigen.Verified {
			for _, v := range c.VerifiedBy {
				item.VerifiedBy = append(item.VerifiedBy, apigen.RunCriterionCheck{Role: v.Role, Command: v.Command, Tests: v.Tests})
			}
		}
		out.Criteria = append(out.Criteria, item)
	}
	for _, item := range record.ManualQA {
		if item.Criterion != "" {
			out.ManualQa = append(out.ManualQa, apigen.RunManualQaItem{Criterion: item.Criterion, Reason: item.Reason})
		}
	}
	return &out
}
