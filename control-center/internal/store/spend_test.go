package store

import (
	"context"
	"errors"
	"path/filepath"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestUsageGroupsAndDrillDown(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	_, err = s.DB.Exec(`INSERT INTO runs(id,title) VALUES ('r','Example'); INSERT INTO units(id,run_id,step_ref) VALUES ('u','r','build');
		INSERT INTO token_usage(session_id,source_ref,run_id,unit_id,model,role,input_tokens,occurred_at) VALUES
		('s','1','r','u','known','implementer',8,'2026-01-01'), ('s','2','w','rev','known','reviewer',3,'2026-01-02'),
		('s','3','w','triage','known','',10,'2026-01-02'),('s','4','','','unknown','',1,'2026-01-02')`)
	if err != nil {
		t.Fatal(err)
	}
	prices := []apigen.ModelPrice{{Model: "known", Input: "0.5", Output: "0", CacheRead: "0", CacheWrite: "0"}}
	for _, tc := range []struct {
		group, run, key, label string
		tokens                 int64
		count                  int
	}{
		{"run", "", "w", "w", 13, 3}, {"unit", "r", "u", "build", 8, 1}, {"day", "", "2026-01-01", "2026-01-01", 8, 2},
		{"track", "", "Code Review", "Code Review", 13, 3}, {"role", "", "", "Unattributed", 11, 3}, {"model", "", "known", "known", 21, 2},
	} {
		rows, err := s.Usage(ctx, tc.group, UsageFilter{Run: tc.run}, prices)
		if err != nil || len(rows) != tc.count || rows[0].Key != tc.key || rows[0].Label != tc.label || rows[0].Tokens != tc.tokens {
			t.Errorf("%s: %+v %v", tc.group, rows, err)
		}
		if tc.group == "run" && len(rows) == 3 && (rows[0].Track != "Code Review" || rows[0].CostMicrousd == nil || *rows[0].CostMicrousd != 7 || rows[2].CostMicrousd != nil || rows[2].Unpriced != 1) {
			t.Errorf("ranked runs: %+v", rows)
		}
	}
	if _, err := s.Usage(ctx, "unit", UsageFilter{}, nil); !errors.Is(err, ErrUsageGroup) {
		t.Fatal(err)
	}
}

func TestUsageClassifiesSpecialistAndManualQARoles(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	defer s.Close()
	_, err := s.DB.Exec(`INSERT INTO token_usage(session_id,source_ref,run_id,model,role,input_tokens,occurred_at) VALUES
		('s','design','orphan-design','known','design-reviewer',1,'2026-01-01'),
		('s','security','orphan-security','known','security',2,'2026-01-01'),
		('s','plan','orphan-qa-plan','known','qa-planner',4,'2026-01-01'),
		('s','qa','orphan-qa','known','manual-qa',8,'2026-01-01')`)
	if err != nil {
		t.Fatal(err)
	}
	groups, err := s.Usage(ctx, "track", UsageFilter{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]int64{}
	for _, group := range groups {
		got[group.Key] = group.Tokens
	}
	if got["Pipeline"] != 3 || got["Manual QA"] != 12 || got["Unattributed"] != 0 {
		t.Fatalf("specialist and QA tracks: %+v", groups)
	}
}
